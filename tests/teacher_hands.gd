extends SceneTree

var game
var player
var interaction
var world
var camera: Camera3D
var checks := 0
var failures := 0


func _initialize() -> void:
	if "--no-service" not in OS.get_cmdline_user_args():
		quit(2)
		return
	_run.call_deferred()


func _run() -> void:
	root.size = Vector2i(1280, 720)
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	for i in 12:
		await physics_frame
	if not game._ready_for_play:
		push_error("Classroom unavailable")
		quit(2)
		return
	game.set_process(false)
	player = game.player
	player.set_physics_process(false)
	camera = player.camera
	interaction = game.interaction
	world = game.world
	for id in ["cube", "wheel", "board_chip", "motor", "blue_box", "red_box"]:
		await _exercise(id)
	await _window_sizes()
	await _handoff()
	if world.has_target("robot_lab"):
		interaction.hit = {"id": "robot_lab", "position": camera.global_position + Vector3.FORWARD}
		interaction._update_cues(true)
		_check(interaction.label("robot_lab") == "полигон робота" and interaction._cues.reticle_state == 2,
			"robot lab is named and highlighted in reach")
	game._shutdown_voice()
	print("TEACHER HANDS ", checks, " checks, ", failures, " failed")
	quit(1 if failures else 0)


func _exercise(id: String) -> void:
	var item: Dictionary = world.items[id]
	var node: Node3D = item.node
	var original: Vector3 = node.global_position
	var center: Vector3 = world.box_for(id).get_center()
	_look_from(center + Vector3(0.82, 0.60, 0.54), center)
	interaction.hit = {"id": id, "position": center}
	interaction.interact()
	await physics_frame
	_step(1)
	var hand := camera.get_node("HoldingHand") as Node3D
	_check(world.held_by("teacher") == id and node.global_position.distance_to(original) < 0.075,
		id + " pickup starts at the real prop")
	var peak_pickup := 0.0
	var previous := _bounds(item).get_center()
	for i in 36:
		_step(1)
		var point := _bounds(item).get_center()
		peak_pickup = maxf(peak_pickup, previous.distance_to(point))
		previous = point
	_check(peak_pickup < 54.0, id + " eased pickup avoids a last-frame jump")
	_check(hand.visible and _in_frame(item), id + " visible in carry pose")
	_check(hand.get_node("LeftHandParts").visible == id.ends_with("_box"), id + " uses the right number of hands")
	var rest := _bounds(item)
	interaction.set_showing(true)
	var peak_step := 0.0
	var last := rest.get_center()
	for i in 36:
		_step(1)
		var point := _bounds(item).get_center()
		peak_step = maxf(peak_step, point.distance_to(last))
		last = point
	var shown := _bounds(item)
	_check(shown.get_area() > rest.get_area() * 1.15 and shown.size.length() > 165.0 and peak_step < 34.0,
		id + " show enlarges gradually and keeps details readable")
	var leo: Vector3 = game.students.actors.leo.eyes_transform().origin
	_look_from(leo + Vector3(0.6, 0.46, 1.2), leo)
	_step(1)
	_check(_in_frame(item) and _bounds(item).get_center().distance_to(last) < 15.0,
		id + " follows a fast camera move without trailing")
	_step(36)
	var clear := true
	for i in 48:
		interaction.rotate_held(Vector2(15, 8))
		_step(1)
		clear = clear and _in_frame(item)
	_check(clear, id + " rotation leaves reticle and pupil clear")
	player.rotation.y += 0.54
	camera.rotation.x += 0.16
	_step(48)
	_check(_in_frame(item) and not _bounds(item).grow(28.0).has_point(camera.unproject_position(leo)),
		id + " moves aside when a pupil enters the lower right")
	_look_from(Vector3(4.03, 1.59, 0.7), Vector3(5, 1.59, 0.7))
	_step(36)
	var wall_bounds := _bounds(item)
	_check(_in_frame(item) and -camera.to_local(node.global_position).z < 0.14, id + " stays in front of wall trim")
	_look_from(Vector3(2.4, 1.59, 0.7), Vector3(5, 1.59, 0.7))
	_step(36)
	_check(_bounds(item).size.distance_to(wall_bounds.size) < 2.0, id + " has stable apparent size near a wall")
	world.release_item(id, original)
	_step(1)
	_check(not interaction.showing and not hand.visible and node.global_basis.is_equal_approx(Basis.IDENTITY),
		id + " release resets gesture and restores world size")


func _window_sizes() -> void:
	var original: Vector3 = world.target_position("blue_box")
	world.claim("blue_box", "teacher")
	await physics_frame
	for size in [Vector2i(1000, 1000), Vector2i(2560, 1080), Vector2i(1280, 720)]:
		root.size = size
		await process_frame
		interaction.set_showing(false)
		_step(36)
		var rest := _bounds(world.items.blue_box)
		interaction.set_showing(true)
		_step(36)
		var shown := _bounds(world.items.blue_box)
		_check(_in_frame(world.items.blue_box) and shown.get_area() > rest.get_area() * 1.15,
			"show enlarges the box in a %s window" % size)
	interaction.hit = {"id": "desk_1", "position": original}
	_look_from(original + Vector3(0.7, 0.76, 0.7), original)
	interaction.interact()
	_check(world.held_by("teacher").is_empty() and not interaction.showing
		and world.target_position("blue_box").distance_to(original) < 0.08
		and world.items.blue_box.node.global_basis.is_equal_approx(Basis.IDENTITY),
		"placing restores the box's real size on the worktop")


func _handoff() -> void:
	var original: Vector3 = world.target_position("cube")
	var leo: Vector3 = game.students.actors.leo.eyes_transform().origin
	_look_from(leo + Vector3(0.6, 0.46, 1.2), leo)
	world.claim("cube", "leo")
	await physics_frame
	for i in 30:
		await physics_frame
	world.transfer_item("cube", "leo", "teacher")
	_step(28)
	_check(_in_frame(world.items.cube) and not interaction.showing, "pupil hands cube to teacher")
	interaction.set_showing(true)
	_step(25)
	var top := 0
	var changed := 0
	var pieces: Dictionary = {}
	var mesh: Node3D = world.items.cube.mesh
	for piece: Node3D in mesh.find_children("Cubie_*", "Node3D", true, false):
		pieces[piece] = mesh.to_local(piece.global_position)
	interaction.turn_cube()
	await create_timer(0.65).timeout
	for piece: Node3D in pieces:
		if pieces[piece].y > 0.012:
			top += 1
		if mesh.to_local(piece.global_position).distance_to(pieces[piece]) > 0.001:
			changed += 1
	_check(top == 9 and changed == 8 and _in_frame(world.items.cube), "top layer turns around the fixed centre")
	interaction.hit = {"id": "leo", "position": leo}
	interaction.interact()
	_step(1)
	_check(world.held_by("leo") == "cube" and not interaction.showing and not camera.get_node("HoldingHand").visible,
		"passing to pupil ends the gesture even with RMB down")
	for i in 30:
		await physics_frame
	_look_from(camera.global_position, camera.global_position + Vector3.BACK)
	world.transfer_item("cube", "leo", "teacher")
	var clear := true
	for i in 26:
		_step(1)
		clear = clear and _bounds(world.items.cube).has_area()
	_check(clear and _in_frame(world.items.cube), "a pupil behind can hand over a prop without crossing the camera")
	world.release_item("cube", original)
	_step(1)


func _look_from(eye: Vector3, focus: Vector3) -> void:
	player.global_position = eye - camera.position
	var direction := eye.direction_to(focus)
	player.rotation.y = atan2(-direction.x, -direction.z)
	camera.rotation.x = asin(direction.y)


func _step(count: int) -> void:
	for i in count:
		interaction._update_hold(1.0 / 60.0)


func _bounds(item: Dictionary) -> Rect2:
	var size: Vector3 = item.size
	var box := AABB(Vector3(-size.x * 0.5, 0, -size.z * 0.5), size)
	var result := Rect2()
	for i in 8:
		var point: Vector3 = item.node.to_global(box.get_endpoint(i))
		if camera.to_local(point).z >= -camera.near:
			return Rect2()
		var screen := camera.unproject_position(point)
		result = Rect2(screen, Vector2.ZERO) if i == 0 else result.expand(screen)
	return result


func _in_frame(item: Dictionary) -> bool:
	var bounds := _bounds(item)
	var viewport := root.get_visible_rect().size
	return bounds.has_area() and bounds.position.x > viewport.x * 0.545 and bounds.end.x < viewport.x * 0.985 \
		and bounds.position.y > viewport.y * 0.12 and bounds.end.y < viewport.y * 0.855


func _check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
	print("PASS " if value else "FAIL ", label)
