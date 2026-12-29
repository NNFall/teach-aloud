extends SceneTree

# Integration only. robot_run.gd covers the rover's motion and wheel travel.
# Godot --headless --audio-driver Dummy --path game --script ../tests/robot_demo.gd -- --no-service

var game
var demo
var hud
var checks := 0
var failures := 0


func _initialize() -> void:
	if DisplayServer.get_name() != "headless" or "--no-service" not in OS.get_cmdline_user_args():
		printerr("The robot demo test requires --headless and --no-service.")
		quit(3)
		return
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
	print("PASS " if ok else "FAIL ", label)


func _frames(count := 3) -> void:
	for i in count:
		await process_frame


func _press(code: int) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.physical_keycode = code
	key.pressed = true
	root.push_input(key)
	await process_frame
	key.pressed = false
	root.push_input(key)
	await _frames(2)


func _click(point: Vector2) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	# Deliver real window pixels, including the game's canvas scale. Input
	# routing must undo that scale exactly once before picking the table.
	click.position = (root.get_final_transform() * point).round()
	click.global_position = click.position
	click.pressed = true
	root.push_input(click)
	await process_frame
	click.pressed = false
	root.push_input(click)
	await _frames(2)


func _type(text: String) -> void:
	await _press(KEY_ENTER)
	if not hud.is_editing():
		_check(false, "Enter opens the text field")
		return
	hud._text_input.text = text
	await _press(KEY_ENTER)


func _run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	if not game._ready_for_play or not is_instance_valid(game.robot_demo):
		printerr("The classroom and robot table must load.")
		quit(2)
		return
	game._in_focus = true
	# The separate classroom_audio suite exercises the effect players.
	game.classroom_audio.set_enabled(false)
	hud = game.ui
	demo = game.robot_demo
	await _frames(8)
	var home: Transform3D = demo.table.rover.transform
	_check(not game.voice.connected and not game.guide.course.profile.storage and game.session.history.is_empty(),
		"offline classroom has an empty in-memory profile")
	await _entry_guards()
	await _lesson_detour()
	await _open_from_menu()
	if demo.active:
		await _projected_controls()
		await _camera_and_keys()
	await _walk_up(home)
	game._shutdown_voice()
	print("QA_RESULT failures=%d checks=%d" % [failures, checks])
	quit(1 if failures else 0)


func _entry_guards() -> void:
	var pos: Vector3 = game.world.items["cube"].node.global_position
	_check(game.world.claim("cube", "teacher"), "the teacher picks up a real classroom prop")
	await _press(KEY_Z)
	_check(not demo.active and game.world.held_by("teacher") == "cube" and not game.player.locked,
		"Z cannot switch cameras while the teacher has an item")
	game.world.release_item("cube", pos)
	game.voice.recording_trigger = "synthetic"
	game.voice.recording = true
	await _press(KEY_Z)
	_check(not demo.active and game.voice.recording, "an ongoing recording blocks entry without cancelling the turn")
	game.voice.cancel_recording()


func _lesson_detour() -> void:
	await _press(KEY_M)
	await _press(KEY_ENTER)
	await _press(KEY_P)
	await _type("Take the box.")
	var course = game.guide.course
	var context: Dictionary = game.session.get_context().duplicate(true)
	var attempts: int = course.profile.attempts
	var pose: Transform3D = game.player.camera.global_transform
	_check(course.index == 0 and not course.finished() and not context.pending.is_empty() and context.slide.active,
		"fixture has an unfinished greeting, a slide and an unresolved box request")
	await _press(KEY_Z)
	_check(demo.active and game.player.locked and root.get_camera_3d() == demo.camera and demo._card.visible
		and not game.guide.visible and not hud._crosshair.visible, "Z isolates the table and freezes classroom movement")
	if not demo.active:
		return
	var lab: Dictionary = game.session.get_context()
	_check(lab.selected == "robot_lab" and lab.robot_demo == demo.scene_facts() and not lab.slide.active
		and lab.history.is_empty() and lab.pending.is_empty() and lab.practice_goal == demo.cue(),
		"the lab receives current rover facts without slide, pending object or lesson dialogue")
	game.voice.recording_trigger = "synthetic"
	game.voice.recording = true
	await _press(KEY_ESCAPE)
	_check(demo.active and game.voice.recording and not hud.is_menu(), "Esc cannot abandon a recording at the table")
	game.voice.cancel_recording()
	for key in [KEY_M, KEY_N, KEY_L]:
		await _press(key)
	_check(demo.active and not game.course_map.visible and game.slides.active and course.index == 0,
		"map and lesson shortcuts do not escape the lab")
	await _press(KEY_ENTER)
	await _press(KEY_E)
	await _press(KEY_ESCAPE)
	_check(demo.active and not hud.is_editing() and not demo.run.battery, "typing E and Esc only affect the editor")
	await _questions()
	await _press(KEY_V)
	_check(demo._words.text.contains("battery") and not game.guide.practice_context().hidden_words
		and not course.revealed and not course.used_hint, "V reveals only the lab hint")
	await _type("It needs a battery.")
	_check(demo._count == 1 and game.session.lesson_attempts().back().mode == "with_hint",
		"a hinted answer counts once at the table")
	await _press(KEY_V)
	game.session._queued_turn = {"kind": "audio", "actor": "leo"}
	game.voice.turn_received.emit({"transcript": "Battery.", "speech": "Okay.", "actions": []})
	_check(demo._count == 2 and game.session.lesson_attempts().back().mode == "with_hint"
		and game.session.lesson_attempts().back().input == "voice" and not demo._words.text.contains("battery"),
		"closing V does not make a previously revealed word independent in a voice turn")
	game.session._queued_turn = {"kind": "audio", "actor": "leo"}
	game.voice.turn_received.emit({"uncertain": true, "transcript": "Hello."})
	_check(demo._count == 2 and game.session.history.back().role == "recognition",
		"a failed recognition stays in history but never counts as a teacher answer")
	await _type("Hello, Leo!")
	_check(demo._count == 3 and game.session.lesson_attempts().back().mode == "independent"
		and not course.finished() and course.profile.attempts == attempts and course.unlocked() == 0,
		"a correct course answer spoken in the lab cannot complete the suspended lesson")
	var history: Array = game.session.history.duplicate(true)
	await _press(KEY_ESCAPE)
	var restored: Dictionary = game.session.get_context()
	_check(not demo.active and root.get_camera_3d() == game.player.camera and not game.player.locked
		and game.player.camera.global_transform.is_equal_approx(pose) and game.guide.visible and not hud.is_menu(),
		"Esc returns to the same teacher viewpoint and controls")
	_check(restored.history == context.history and restored.pending == context.pending and restored.slide == context.slide
		and restored.practice_goal == context.practice_goal and game.session.history == history and not hud.has_speech_text(),
		"lesson context is restored separately from the retained full conversation")
	await _type("Hello, Leo!")
	_check(course.finished() and course.profile.completed.get("hello") == "independent",
		"the resumed lesson still accepts its answer without a lab hint")


func _questions() -> void:
	await _press(KEY_TAB)
	await _press(KEY_Q)
	var question: String = hud._speech_label.text
	_check(hud.has_speech_text() and question == "What does it need?" and hud._speech_name.text == "МАКС"
		and demo._count == 0, "Q asks the selected pupil about the unpowered robot, not the active slide")
	var history_size: int = game.session.history.size()
	await _press(KEY_K)
	_check(not hud.has_speech_text(), "K hides the text-only question")
	await _press(KEY_TAB)
	await _press(KEY_K)
	_check(hud._speech_label.text == question and hud._speech_name.text == "МАКС", "K keeps the original speaker after Tab")
	await _press(KEY_J)
	_check(not game.voice.playing_speech() and hud._repeat_button.disabled, "J cannot replay a text-only answer")
	# Supply a local, two-second WAV fixture. No microphone or service is started.
	var audio := AudioStreamWAV.new()
	audio.format = AudioStreamWAV.FORMAT_16_BITS
	audio.mix_rate = 8000
	var samples := PackedByteArray()
	samples.resize(32000)
	audio.data = samples
	game.voice._ensure_io()
	game.voice._cache_spoken_line(audio, "max", question, 1.0)
	game._options.voice = true
	await _press(KEY_J)
	_check(game.voice.is_replay() and game.voice.current_speaker() == "max" and game.session.active_student == "leo"
		and game.session.history.size() == history_size and demo._count == 0,
		"J plays a cached line without another attempt, history entry or pupil change")
	game.voice.stop_audio()
	game._options.voice = false


func _open_from_menu() -> void:
	await _press(KEY_ESCAPE)
	var demo_button: Button
	var history_button: Button
	for button: Button in hud._pages.pause.find_children("*", "Button", true, false):
		if button.text == "Полигон робота":
			demo_button = button
		elif button.text == "История занятия":
			history_button = button
	if history_button != null:
		await _click(history_button.get_global_rect().get_center())
	_check(hud._current_page == "history" and hud._history_body.text.contains("Take the box.")
		and hud._history_body.text.contains("It needs a battery."), "classroom and lab lines appear together in the visible history")
	if hud._current_page == "history":
		await _press(KEY_ESCAPE)
	if demo_button != null:
		await _click(demo_button.get_global_rect().get_center())
	_check(demo.active and not hud.is_menu() and demo._count == 0 and demo.practice_context().turns.is_empty()
		and not demo.exposed_word("battery"), "the pause menu opens a fresh lab conversation")


func _screen(world: Vector3) -> Vector2:
	# Use the rendered camera transform (including h_offset) and perspective
	# matrix, independently of the ray and plane math used to pick a control.
	var camera: Camera3D = demo.camera
	var local := camera.get_camera_transform().affine_inverse() * world
	var clip := camera.get_camera_projection() * Vector4(local.x, local.y, local.z, 1.0)
	return (Vector2.ONE + Vector2(clip.x, -clip.y) / clip.w) * 0.5 * root.get_visible_rect().size


func _button(id: String) -> Vector2:
	return _screen(demo.table._labels[id].global_position)


func _projected_controls() -> void:
	var table = demo.table
	var original_scale := root.content_scale_size
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(960, 540)
	await _frames(5)
	var card: Rect2 = demo._card.get_global_rect()
	_check(root.get_visible_rect().encloses(card) and not card.intersects(hud._hints_center.get_global_rect()),
		"the lab instructions clear the key strip even at native 960 x 540")
	root.content_scale_size = original_scale
	for size in [Vector2i(960, 540), Vector2i(1920, 1080), Vector2i(1024, 768), Vector2i(1920, 800), Vector2i(1280, 720)]:
		root.size = size
		await _frames(5)
		var misses := []
		for id in ["battery", "left", "straight", "right", "speed", "start", "reset"]:
			var point := _button(id)
			if not root.get_visible_rect().has_point(point) or table.hit(demo.camera, point) != id:
				misses.append(id)
		_check(not is_zero_approx(demo.camera.h_offset) and misses.is_empty(), "offset camera %s, missed labels %s" % [size, misses])
		for route in ["left", "right", "straight"]:
			var goal := _screen(table._leds[route].global_position)
			await _click(goal)
			_check(demo.run.route == route, "%s click the %s target at %s" % [size, route, (root.get_final_transform() * goal).round()])
		for route in ["right", "left", "straight"]:
			await _click(_button(route))
			_check(demo.run.route == route, "%s route key %s" % [size, route])
	await _click(_button("battery"))
	_check(demo.run.battery and table._cell.visible, "the battery key updates the physical cell")
	await _click(_screen(table._cell.global_position))
	_check(not demo.run.battery and not table._cell.visible, "the battery tray is also clickable")
	await _press(KEY_E)
	await _click(_button("left"))
	await _click(_button("speed"))
	_check(demo.run.battery and demo.run.route == "left" and demo.run.fast, "E, route and speed address the same console")
	await _click(_button("start"))
	_check(demo.run.state == "running" and game.session.get_context().robot_demo.lamp == "green", "the projected start key updates dialogue facts")
	await _click(_button("start"))
	_check(demo.run.state == "paused" and table._labels.start.text == "Дальше", "the same key pauses and changes its caption")
	await _click(_button("reset"))
	_check(demo.run.state == "ready" and table.returning > 0, "the reset key starts the return animation")
	await create_timer(.7).timeout


func _camera_and_keys() -> void:
	var wide: Transform3D = demo.camera.get_camera_transform()
	var fov: float = demo.camera.fov
	await _press(KEY_C)
	await create_timer(.7).timeout
	_check(demo._inspect and demo.camera.fov < fov and not game._cursor_released
		and not demo.camera.get_camera_transform().is_equal_approx(wide), "C moves in without toggling classroom capture")
	await _click(demo._view_button.get_global_rect().get_center())
	await create_timer(.7).timeout
	_check(not demo._inspect and demo.camera.get_camera_transform().is_equal_approx(wide), "the view button restores the offset camera")
	await _click(_screen(demo.table.rover.to_global(Vector3(0, .05, 0))))
	_check(demo._inspect, "clicking the actual rover zooms in")
	await _press(KEY_C)
	await create_timer(.7).timeout
	await _press(KEY_3)
	_check(demo.run.route == "right", "3 selects the yellow lane")
	await _press(KEY_2)
	_check(demo.run.route == "straight", "2 selects the blue lane")
	await _press(KEY_LEFT)
	_check(demo.run.route == "left", "the left arrow changes the route")
	await _press(KEY_LEFT)
	await _press(KEY_1)
	_check(demo.run.route == "left", "1 selects the red lane")
	await _press(KEY_RIGHT)
	await _press(KEY_DOWN)
	_check(demo.run.route == "straight" and not demo.run.fast and demo._blend == 0.0, "route and speed keys work after leaving close-up")
	await _press(KEY_UP)
	await _press(KEY_Q)
	_check(hud._speech_label.text == "What colour is the light?" and demo._count == 0,
		"Q follows the running state, without creating an answer")
	game.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	await _press(KEY_UP)
	_check(demo.active and demo.run.state == "paused" and game.player.locked,
		"focus loss pauses the experiment and ignores keyboard input")
	game.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
	await _press(KEY_UP)
	_check(demo.run.state == "running", "returning focus allows an explicit resume")
	await _press(KEY_Z)
	_check(not demo.active and demo.run.state == "paused" and not game.player.locked, "Z exits and pauses a moving robot")


func _walk_up(home: Transform3D) -> void:
	var table: AABB = game.world.box_for("robot_lab")
	var point := table.get_center()
	point.y = table.end.y
	game.player.global_position = Vector3(point.x, .04, table.position.z - .7)
	game.player.velocity = Vector3.ZERO
	for i in 4:
		await physics_frame
	game.player.camera.look_at(point)
	await _frames()
	_check(game.interaction.selected() == "robot_lab" and hud._prompt_center.visible
		and hud._prompt_label.text.contains("E") and hud._prompt_label.text.to_lower().contains("полигон"),
		"the real classroom ray identifies the nearby tabletop")
	await _press(KEY_E)
	_check(demo.active and demo.run.state == "paused" and not demo._inspect, "E opens the same paused table in wide view")
	await _press(KEY_R)
	_check(demo.run.state == "ready" and demo.table.returning > 0, "R resets the experiment after re-entry")
	await _press(KEY_ESCAPE)
	_check(not demo.active and not hud.is_menu(), "Esc exits directly from the walk-up view")
	await create_timer(.75).timeout
	_check(demo.table.returning <= 0.0 and demo.table.rover.transform.is_equal_approx(home),
		"immediate Esc after R leaves the classroom rover on the table at its starting pose")
