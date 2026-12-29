extends SceneTree

# Contextual help must leave the active lesson, enlarged slide or experiment intact.

var game
var hud
var checks := 0
var failures := 0


func _initialize() -> void:
	if DisplayServer.get_name() != "headless" or "--no-service" not in OS.get_cmdline_user_args():
		printerr("The slide view test requires --headless and --no-service.")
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


func _run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	game._in_focus = true
	game.classroom_audio.set_enabled(false)
	hud = game.ui
	await _frames(8)
	await _press(KEY_F1)
	_check(_section("classroom") and game.player.locked, "F1 opens classroom help")
	await _press(KEY_ESCAPE)
	_check(not hud.is_menu() and not game.player.locked, "Escape returns to the room in one press")
	await _press(KEY_ESCAPE)
	await _press(KEY_F1)
	_check(_section("classroom") and not game._quick_help, "help opened from pause")
	await _press(KEY_F1)
	_check(hud.is_menu() and hud._current_page == "pause", "return to pause")
	await _press(KEY_ESCAPE)
	await _press(KEY_ENTER)
	hud._text_input.text = "My draft"
	await _press(KEY_F1)
	_check(hud.is_editing() and hud._text_input.text == "My draft" and not hud.is_menu(), "preserve draft")
	await _press(KEY_ESCAPE)
	game.voice.recording_trigger = "synthetic"
	game.voice.recording = true
	await _press(KEY_F1)
	_check(game.voice.recording and not hud.is_menu(), "F1 cannot cut a live turn short")
	game.voice.cancel_recording()
	await _press(KEY_L)
	await _press(KEY_F1)
	_check(_section("lesson"), "lesson shortcuts for a practice scene")
	await _press(KEY_F1)
	await _press(KEY_X)
	var view = game.slide_view
	var frame: Rect2 = view._screen.get_global_rect()
	await _click(frame.position + Vector2(.48, .55) * frame.size)
	var marker: String = game.slides.image_base64()
	await _press(KEY_F1)
	_check(_section("slides"), "slides help has priority")
	await _click(hud._controls_tabs.robot.get_global_rect().get_center())
	_check(_section("robot"), "help can be navigated above a slide")
	await _press(KEY_RIGHT)
	await _press(KEY_ESCAPE)
	_check(view.visible and game.slides.enlarged and game.slides.pointer_visible() and marker == game.slides.image_base64(), "return to the same slide with the same mark")
	await _press(KEY_P)
	await _press(KEY_Z)
	await _press(KEY_E)
	await _press(KEY_UP)
	await _press(KEY_F1)
	_check(_section("robot") and game.robot_demo.active, "bench help")
	await _press(KEY_E)
	await _press(KEY_ESCAPE)
	_check(game.robot_demo.active and game.robot_demo.run.state == "running" and not hud.is_menu(), "help leaves motor running")
	await _press(KEY_P)
	await _press(KEY_F1)
	_check(_section("robot") and game.robot_demo.projecting, "robot help during projection")
	await _press(KEY_F1)
	_check(game.robot_demo.projecting and not hud.is_menu() and not game.player.locked, "return to live projection")
	await _press(KEY_P)
	await _press(KEY_M)
	await _press(KEY_F1)
	_check(game.course_map.visible and not game._quick_help, "course map owns its own shortcuts")
	print("QA_RESULT failures=%d checks=%d" % [failures, checks])
	game.queue_free()
	await _frames(3)
	quit(1 if failures else 0)


func _section(section: String) -> bool:
	return hud.is_menu() and hud._current_page == "controls" and hud._controls_sections[section].is_visible_in_tree()
