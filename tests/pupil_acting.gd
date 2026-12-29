extends SceneTree

# The real classroom, including chair offsets, the slide quad and teacher's grip.
# No speech playback, recording or service is required.
const PUPIL = preload("res://scripts/pupil.gd")

var game
var checks := 0
var failures := 0


func _initialize() -> void:
	if "--no-service" not in OS.get_cmdline_user_args():
		quit(2)
		return
	_run.call_deferred()


func _run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	if not game._ready_for_play:
		quit(2)
		return
	game._in_focus = true
	game._options.questions = false
	game.slides.set_active(false)
	game.player.global_position = Vector3(0, 0.01, -1.65)
	await _frames(65)
	var leo: PUPIL = game.students.actors.leo
	var max_pupil: PUPIL = game.students.actors.max
	await _turn(max_pupil, leo)
	await _turn(leo, max_pupil)
	await _display(leo, max_pupil)
	await _stand_and_listen(leo, max_pupil)
	await _show_prop(leo, max_pupil)
	game._shutdown_voice()
	print("PUPIL ACTING: %d checks, %d failed" % [checks, failures])
	quit(0 if failures == 0 else 1)


func _turn(speaker: PUPIL, listener: PUPIL) -> void:
	var seat := listener.occupancy_position()
	var forward := listener.global_basis.z
	var head := _joint(listener, "Head")
	var previous := head.global_basis.z
	var peak := 0.0
	var desk := game.world.box_for("desk_3" if speaker.pupil_id == "leo" else "desk_4") as AABB
	var clear := true
	var palm := _joint(speaker, "GripR")
	game.students.set_hand(speaker.pupil_id, true)
	for i in 42:
		await physics_frame
		peak = maxf(peak, previous.angle_to(head.global_basis.z))
		previous = head.global_basis.z
		clear = clear and _above_or_beside(palm, desk)
	_check(palm.global_position.y > speaker.eyes_transform().origin.y, "volunteer raises a visible palm")
	_check(_looks_at(listener, speaker.eyes_transform().origin), "listener notices their classmate across the aisle")
	_check(peak < 0.14 and absf(_joint(listener, "Body").rotation.y) > 0.36, "smooth head turn with shoulder follow-through")
	_check(listener.occupancy_position().is_equal_approx(seat) and listener.global_basis.z.is_equal_approx(forward),
		"turning to listen does not rotate the chair exit or move the pupil")
	game.students.set_hand(speaker.pupil_id, false)
	game.students.set_speaking(speaker.pupil_id, true)
	for i in 36:
		await physics_frame
		clear = clear and _above_or_beside(palm, desk)
	_check(clear, "raised hand clears the desktop on the way up and back")
	_check(_looks_at(listener, speaker.eyes_transform().origin), "listener follows the reply after the raised hand drops")
	_check(_looks_at(speaker, game.player.camera.global_position), "speaker turns back towards the teacher")
	_check(not _joint(listener, "MouthOpen").visible, "a listener never mimes the other pupil's speech")
	game.students.set_speaking(speaker.pupil_id, false)


func _above_or_beside(palm: Node3D, desk: AABB) -> bool:
	var point := palm.global_position
	return absf(point.y - desk.end.y) > 0.055 or point.z > desk.end.z + 0.018


func _stand_and_listen(leo: PUPIL, max_pupil: PUPIL) -> void:
	game.students.execute("leo", [{"verb": "stand"}])
	await _frames(80)
	var feet := leo.global_position
	game.students.set_speaking("max", true)
	await _frames(70)
	_check(leo.is_standing() and _looks_at(leo, max_pupil.eyes_transform().origin)
		and leo.global_position.distance_to(feet) < 0.01, "listener in the aisle can turn in place")
	game.students.set_speaking("max", false)
	game.students.execute("leo", [{"verb": "sit"}])
	await _frames(145)
	_check(leo.is_seated(), "listener can return to the same seat")
	game.students.set_speaking("max", true)
	await _frames(55)
	_check(_looks_at(leo, max_pupil.eyes_transform().origin), "the previous chair approach does not lock the shoulders")
	game.students.set_speaking("max", false)


func _display(leo: PUPIL, max_pupil: PUPIL) -> void:
	game.slides.set_active(true)
	var centre: Vector3 = game.world.target_position("board")
	game.slides.point_at(Vector2(0.08, 0.08))
	await _frames(72)
	var marker: Vector3 = game.slides.board_focus(centre)
	_check(marker.x < centre.x - 0.7 and marker.y > centre.y + 0.35, "pointer is mapped onto the correct screen quadrant")
	for pupil in [leo, max_pupil]:
		_check(pupil._focus.is_equal_approx(marker) and _looks_at(pupil, marker), "both pupils return to the marked slide")
	game.robot_demo.focus(true)
	game.robot_demo.show_on_board()
	await _frames(45)
	_check(leo._focus.is_equal_approx(centre) and max_pupil._focus.is_equal_approx(centre),
		"a broadcast replaces the previous slide pointer")
	game.robot_demo.end_broadcast()
	game.slides.set_active(false)


func _show_prop(leo: PUPIL, max_pupil: PUPIL) -> void:
	game.player.global_position = Vector3(0.32, 0.01, -3.72)
	game.player.rotation.y = PI
	_check(game.world.claim("cube", "teacher"), "teacher has a cube")
	await _frames(25)
	game.interaction.set_showing(true)
	game.interaction.rotate_held(Vector2(130, 48))
	await _frames(50)
	var item: Dictionary = game.world.items.cube
	var centre: Vector3 = item.node.global_transform * (Vector3.UP * item.size.y * 0.5)
	for pupil in [leo, max_pupil]:
		_check(pupil._focus.distance_to(centre) < 0.005 and _looks_at(pupil, centre),
			"pupils follow the centre of the teacher's rotated object from the back row")
	game.students.execute("leo", [{"verb": "point", "object": "wheel"}])
	await _frames(12)
	_check(leo._focus.distance_to(game.world.target_position("wheel")) < 0.2,
		"an explicit pointing gesture keeps its own target")
	game.interaction.set_showing(false)


func _joint(pupil: PUPIL, tag: String) -> Node3D:
	return pupil.find_child(tag, true, false) as Node3D


func _looks_at(pupil: PUPIL, target: Vector3) -> bool:
	var eyes := pupil.eyes_transform()
	return eyes.basis.z.dot(eyes.origin.direction_to(target)) > 0.953


func _frames(count: int) -> void:
	for i in count:
		await physics_frame


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("PUPIL ACTING FAIL: ", label)
