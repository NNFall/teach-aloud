extends SceneTree

var game
const EXPECTED_CHECKS := 17

var misses := 0
var checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if "--no-service" not in OS.get_cmdline_user_args():
		quit(2)
		return
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	await _advance(20)
	_expect(game._ready_for_play, "Loaded classroom")
	if not game._ready_for_play:
		quit(1)
		return
	game._in_focus = true
	game._sync_mouse()
	var world = game.world
	var session = game.session
	var blue: Vector3 = world.target_position("blue_box")
	await _position_teacher(Vector3(-0.49, 0.02, 2.71), blue + Vector3.UP * 0.10)
	_expect(game.interaction.selected() == "blue_box", "Ray sees blue box")
	await _press(KEY_E)
	_expect(world.held_by("teacher") == "blue_box", "Teacher took the box")
	var old_transform: Transform3D = world.items["blue_box"]["node"].global_transform
	game.interaction.rotate_held(Vector2(50, -20))
	await _advance(20)
	_expect(not world.items["blue_box"]["node"].global_basis.is_equal_approx(old_transform.basis), "Box rotates in teacher hand")
	var right := InputEventMouseButton.new()
	right.button_index = MOUSE_BUTTON_RIGHT
	right.pressed = true
	root.push_input(right)
	await _advance(20)
	_expect(game.interaction.showing and session.get_context()["showing"], "Show gesture reaches lesson context")
	right.pressed = false
	root.push_input(right)
	await _advance(4)
	session.submit_text("Leo, take the blue box.")
	await _advance(10)
	_expect(world.held_by("teacher") == "blue_box" and not game.students.is_busy("leo"), "Pupil cannot take a box already held by teacher")
	# Use the normal stand action without adding a spoken attempt to this lesson.
	game.students.execute("leo", [{"verb": "stand"}])
	await _wait_for_pupil("leo")
	var pupil = game.students.actors["leo"]
	var leo: Vector3 = pupil.occupancy_position()
	await _position_teacher(leo + Vector3(0.7, 0.02, 0.15), leo + Vector3(0.0, 0.99, 0.0))
	_expect(pupil.is_standing() and game.interaction.selected() == "leo", "Ray sees Leo after he stands")
	await _press(KEY_E)
	_expect(world.held_by("teacher").is_empty() and world.held_by("leo") == "blue_box", "Transfer from teacher to pupil")
	var corner: Vector3 = world.target_position("corner_1")
	await _position_teacher(Vector3(-3.79, 0.02, -2.94), corner + Vector3.UP * 0.025)
	var left := InputEventMouseButton.new()
	left.button_index = MOUSE_BUTTON_LEFT
	left.pressed = true
	root.push_input(left)
	await _advance(4)
	_expect(game.interaction.pointed == "corner_1" and game.interaction._point_marker.visible, "Mouse points to the visible classroom corner")
	session.submit_text("Leo, put the box in this corner.")
	await _wait_for_pupil("leo")
	_expect(world.held_by("leo").is_empty() and world.target_position("blue_box").distance_to(corner) < 0.24, "Pupil places box in pointed corner")
	_expect(session.lesson_attempts().size() == 2, "Current lesson counts only actual attempts")
	if world.is_openable("door"):
		var door: Vector3 = world.target_position("door")
		await _position_teacher(Vector3(2.42, 0.02, -3.55), door)
		_expect(game.interaction.selected() == "door", "Openable door is in the physical ray")
		await _press(KEY_E)
		await _advance(48)
		_expect(world._door_open and absf(world._door.rotation.y) > 1.4, "Door swings open on E")
		await _position_teacher(Vector3(0.55, 0.02, -0.22), Vector3(3.0, 1.0, -4.1))
		session.submit_text("Max, close the door.")
		await _wait_for_pupil("max")
		await _advance(46)
		_expect(not world._door_open and absf(world._door.rotation.y) < 0.05, "Max approaches and closes the door")
	if world.is_openable("window"):
		var open_target: Vector3 = world.target_position("window")
		var approach: Vector3 = world.target_position("approach_window")
		await _position_teacher(approach + Vector3(0.58, 0.02, 0.05), open_target + Vector3(0, -0.15, 0))
		_expect(game.interaction.selected() == "window", "Operable classroom window is in the ray")
		await _press(KEY_E)
		await _advance(46)
		_expect(world._window_open and absf(world._window.rotation.z) > 0.2, "Window tilts open on E")
		session.submit_text("Max, close the window.")
		await _wait_for_pupil("max")
		await _advance(45)
		_expect(not world._window_open and absf(world._window.rotation.z) < 0.05, "Max approaches and closes the window")
	game._shutdown_voice()
	print("TOTAL %d of %d checks, %d failed" % [checks, EXPECTED_CHECKS, misses])
	quit(0 if misses == 0 and checks == EXPECTED_CHECKS else 1)


func _position_teacher(position: Vector3, focus: Vector3) -> void:
	game.player.global_position = position
	game.player.velocity = Vector3.ZERO
	await _advance(4)
	var aim: Vector3 = game.player.camera.global_position.direction_to(focus)
	game.player.rotation.y = atan2(-aim.x, -aim.z)
	game.player.camera.rotation.x = asin(aim.y)
	await _advance(4)


func _advance(frames: int) -> void:
	for index in frames:
		await physics_frame


func _wait_for_pupil(actor: String) -> void:
	await _advance(10)
	for index in 1550:
		if not game.students.is_busy(actor):
			return
		await physics_frame


func _press(keycode: int) -> void:
	var key := InputEventKey.new()
	key.physical_keycode = keycode
	key.keycode = keycode
	key.pressed = true
	root.push_input(key)
	await _advance(2)
	key.pressed = false
	root.push_input(key)
	await _advance(2)


func _expect(condition: bool, description: String) -> void:
	checks += 1
	print("PASS " if condition else "FAIL ", description)
	if not condition:
		misses += 1
