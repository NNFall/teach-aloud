extends SceneTree

var game
var player
var checks := 0
var failures := 0
var blocked: Array[String] = []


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
	await _advance(20)
	if not game._ready_for_play:
		push_error("Classroom unavailable")
		quit(2)
		return
	game._in_focus = true
	game._sync_mouse()
	player = game.player
	player.seat_blocked.connect(func(message: String): blocked.append(message))

	# Start at the normal classroom entrance. Never position the player on
	# the chair, which would overlap both the chair and desk during recovery.
	await _walk(KEY_W, -1.32)
	await _press(KEY_F)
	_check(not player.seated and not player._transitioning, "F cannot jump through the front of the desk")
	await _walk(KEY_D, 1.96)
	await _walk(KEY_W, -3.71)
	await _walk(KEY_A, 0.94)
	await _sit_and_return("right")
	await _walk(KEY_D, 1.96)
	await _walk(KEY_S, -1.32)

	# Follow the inner edge of the fifth desk through the narrow left aisle.
	var aisle: float = (game.world.box_for("desk_5").end.x + game.world.box_for("teacher_desk").position.x) * 0.5
	await _walk(KEY_A, aisle)
	await _walk(KEY_W, -3.71)
	await _walk(KEY_D, -0.26)
	await _sit_and_return("left")
	_check(blocked.is_empty(), "both routes avoid blocked seat transitions")
	game._shutdown_voice()
	print("TEACHER SEAT ", checks, " checks, ", failures, " failed")
	quit(1 if failures else 0)


func _walk(code: Key, target: float) -> void:
	var axis := Vector3.AXIS_X if code == KEY_A or code == KEY_D else Vector3.AXIS_Z
	var sign_value := -1.0 if code == KEY_W or code == KEY_A else 1.0
	_key(code, true)
	for frame in 240:
		await physics_frame
		var distance: float = (target - player.global_position[axis]) * sign_value
		var speed: float = player.velocity[axis]
		var stop_distance: float = speed * speed / (2.0 * player.STOP_ACCELERATION)
		# The key release is applied on the next input tick.
		if distance <= stop_distance + absf(speed) / Engine.physics_ticks_per_second:
			break
	_key(code, false)
	await _advance(20)
	_check(absf(player.global_position[axis] - target) < 0.08 and player.is_on_floor(),
		"walk %s toward %.2f, reached %s" % [OS.get_keycode_string(code), target, player.global_position])


func _sit_and_return(side: String) -> void:
	var start: Vector3 = player.global_position
	var heading: Basis = player.camera.global_basis
	await _press(KEY_F)
	_check(player._transitioning and not player.seated, side + " seat starts with a smooth turn")
	await _advance(52)
	var seat: Vector3 = game._seat
	_check(player.seated and player.global_position.distance_to(seat) < 0.015
		and absf(player.camera.position.y - player.SEATED_EYE) < 0.01,
		side + " reaches the seat at seated eye height")
	var forward: Vector3 = -player.camera.global_basis.z
	var faces_class := true
	for pupil in game.students.actors.values():
		var eyes: Vector3 = pupil.eyes_transform().origin
		faces_class = faces_class and forward.dot(player.camera.global_position.direction_to(eyes)) > 0.78
	_check(faces_class, side + " faces both pupils")
	_check(game.interaction.selected() == "laptop" and game.interaction._in_reach(),
		side + " can aim at the laptop immediately")
	await _press(KEY_E)
	_check(game.slides.active, side + " operates the laptop with E")
	_check(game.slides.point_from_camera(player.camera) and game.slides.pointer_visible(),
		side + " centre ray hits the displayed picture, not the laptop bezel")
	game.slides.point_at(Vector2.INF)
	await _press(KEY_E)
	_check(not game.slides.active, side + " closes the presentation with E")
	player._apply_mouse_look(Vector2(70, 32))
	await _press(KEY_F)
	await _advance(52)
	_check(not player.seated and not player._transitioning and player.is_on_floor()
		and player.global_position.distance_to(start) < 0.02 and player._chair_exceptions.is_empty(),
		side + " returns to free floor and restores chair collision")
	_check(player.camera.global_basis.is_equal_approx(heading)
		and absf(player.camera.position.y - player.STANDING_EYE) < 0.01,
		side + " restores original view and standing height")


func _key(code: Key, pressed: bool) -> void:
	var input := InputEventKey.new()
	input.physical_keycode = code
	input.keycode = code
	input.pressed = pressed
	Input.parse_input_event(input)


func _press(code: Key) -> void:
	_key(code, true)
	await _advance(2)
	_key(code, false)
	await _advance(2)


func _advance(count: int) -> void:
	for frame in count:
		await physics_frame


func _check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
	print("PASS " if value else "FAIL ", label)
