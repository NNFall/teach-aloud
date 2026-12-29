extends SceneTree

# Exercise the real HUD, including the short layout without canvas upscaling.
var game
var demo
var line
var failures := 0


func _initialize() -> void:
	if "--no-service" not in OS.get_cmdline_user_args() or DisplayServer.get_name() != "headless":
		quit(3)
		return
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1


func _frames() -> void:
	for i in 5:
		await process_frame


func _clear_of_rover(rect: Rect2) -> bool:
	for mesh: MeshInstance3D in demo.table.rover.find_children("*", "MeshInstance3D", true, false):
		if not mesh.is_visible_in_tree():
			continue
		var box := mesh.get_aabb()
		var bounds := Rect2(demo.camera.unproject_position(mesh.to_global(box.position)), Vector2.ZERO)
		for i in 8:
			bounds = bounds.expand(demo.camera.unproject_position(mesh.to_global(box.get_endpoint(i))))
		if rect.intersects(bounds):
			return false
	return true


func _layout(label: String) -> void:
	var rect: Rect2 = line.visible_bounds()
	var clear := rect.has_area() and root.get_visible_rect().encloses(rect)
	for panel: Control in [demo._card, game.ui._top_panel, game.ui._student_panel, game.ui._speech_panel,
			game.ui._hints_center, game.ui._listening_panel, demo._view_button, demo._assembly_button, demo._project]:
		if panel.is_visible_in_tree() and panel.get_global_rect().intersects(rect):
			clear = false
	_check(clear, label + ": feedback clears the controls and captions")
	if demo.active:
		_check(_clear_of_rover(rect), label + ": no overlap with the rover or loose parts")


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	game._in_focus = true
	game.classroom_audio.set_enabled(false)
	demo = game.robot_demo
	line = game.line_feedback.card
	game._shortcut(KEY_Z)
	game._shortcut(KEY_X)
	game._shortcut(KEY_4)
	demo._process(.5)
	game.ui.say("leo", "Which wheel?", 0)
	line.show_result("Leo, please attach left wheel.", "Leo, please attach the left wheel.",
		"Уточни, какое колесо нужно поставить.", true)
	for size in [Vector2i(1280, 720), Vector2i(1024, 768), Vector2i(960, 540)]:
		root.size = size
		await _frames()
		_layout("tray %s" % size)
	_check(line._correction.size.y >= line._correction.get_content_height(),
		"the compact layout shows both lines of the correction")
	game._shortcut(KEY_E)
	demo._process(.31)
	line._process(0.0)
	_check(demo.assembly.busy() and _clear_of_rover(line.visible_bounds()), "moving wheel stays unobstructed")
	demo._process(.6)
	await _frames()
	_layout("wheel installed")
	game._shortcut(KEY_P)
	await _frames()
	_layout("board")
	game._shortcut(KEY_Z)
	game._shortcut(KEY_X)
	demo._process(.5)
	await _frames()
	_layout("track")
	demo.control("right")
	demo.control("battery")
	demo.control("start")
	demo.run.advance(10.0)
	await _frames()
	_check(demo.run.state == "finished", "drive reached the right goal")
	_layout("right goal")
	game._shutdown_voice()
	print("QA_RESULT failures=", failures)
	quit(1 if failures else 0)
