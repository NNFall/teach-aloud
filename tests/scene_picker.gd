extends SceneTree

# Direct routes to classroom exercises, without resetting course progress.
# Godot --headless --audio-driver Dummy --path game --script ../tests/scene_picker.gd -- --no-service

var game
var demo
var hud
var checks := 0
var failures := 0


func _initialize() -> void:
	if DisplayServer.get_name() != "headless" or "--no-service" not in OS.get_cmdline_user_args():
		printerr("The exercise picker test requires --headless and --no-service.")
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
	var menu = game.course_map
	var picker = menu._picker
	var guide = game.guide
	await _frames(8)
	await _press(KEY_M)
	_check(menu.visible and not picker.visible and game.player.locked, "M opens the course by default")
	await _press(KEY_L)
	_check(picker.visible and picker.cards.size() == guide.MINI_LESSONS.size() + 1 and not menu._route.visible, "L offers direct scene choices, including assembly")
	for i in guide.MINI_LESSONS.size():
		var entry: Dictionary = guide.MINI_LESSONS[i]
		_check(picker.cards[i].heading.text == entry.title and picker.EXERCISES[i][0] == entry.topic,
			"list entry %s follows the actual scene order" % entry.topic)
	var scale := root.content_scale_size
	root.content_scale_size = Vector2i.ZERO
	for size in [Vector2i(960, 540), Vector2i(1024, 768), Vector2i(1280, 720), Vector2i(1920, 800)]:
		root.size = size
		await _frames(4)
		_check(not menu._heading.get_global_rect().intersects(menu._switch.get_global_rect()) or
			menu._heading.get_global_rect().position.x + menu._heading.get_minimum_size().x < menu._switch.get_global_rect().position.x,
			"the title clears the switch at %s" % size)
		for card: Dictionary in picker.cards:
			var area: Rect2 = card.button.get_global_rect()
			_check(root.get_visible_rect().encloses(area) and area.encloses(card.frame.get_global_rect())
				and area.encloses(card.hint.get_global_rect()) and card.hint.get_line_count() == 1
				and card.frame.get_child(0).texture.get_width() > 0
				and not card.heading.get_global_rect().intersects(card.status.get_global_rect()),
				"art, heading and caption fit %s at %s" % [card.button.name, size])
	root.content_scale_size = scale
	root.size = Vector2i(1280,720)
	await _press(KEY_DOWN)
	await _press(KEY_RIGHT)
	await _press(KEY_ENTER)
	_check(not menu.visible and guide._lesson_index == 5 and not game.player.locked, "keyboard opens the handoff directly")
	game._command("scenes")
	await _frames(5)
	_check(menu.visible and picker.visible and picker.choice == 4, "pause shortcut returns to the current scene")
	await _click(picker.cards[0].button.get_global_rect().get_center())
	_check(not menu.visible and guide._lesson_index == 1 and not guide.course.active(), "a click on the picture opens the selected exercise")
	game.session.submit_text("Hello, Leo.")
	await _frames(5)
	var before: Dictionary = guide.practice_context()
	_check(guide._mini_turns == 1, "the current scene has one confirmed attempt")
	await _press(KEY_M)
	await _click(menu._switch.get_global_rect().get_center())
	_check(picker.visible and picker.cards[0].status.text == "1 из 2", "current exercise keeps its correct count")
	await _press(KEY_ENTER)
	_check(guide.practice_context().run_id == before.run_id and guide._mini_turns == 1, "resuming is not a restart")
	game.open_course_map(true)
	await _frames(3)
	await _click(picker.cards[5].button.get_global_rect().get_center())
	await _frames(30)
	_check(not menu.visible and game.robot_demo.assembly.active, "the lab picture opens the real assembly table")
	await _press(KEY_2)
	await _press(KEY_E)
	await _frames(55)
	await _press(KEY_Z)
	await _frames(6)
	_check(guide.practice_context().run_id == before.run_id and guide._mini_turns == 1, "lab detour leaves the conversation in place")
	game.open_course_map(true)
	await _frames(4)
	_check(picker.cards[5].status.text == "1 из 4", "real installed count is shown in the picker")
	await _press(KEY_L)
	_check(not picker.visible and menu.visible and menu._route.visible, "back to the map")
	await _press(KEY_ESCAPE)
	_check(not menu.visible and not game.player.locked, "dismissal returns control to the teacher")
	game._shutdown_voice()
	print("QA_RESULT failures=%d checks=%d" % [failures, checks])
	quit(1 if failures else 0)
