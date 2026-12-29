extends SceneTree

# Tablet actions, language turns, attachment checks and real room transitions.
# Godot --headless --audio-driver Dummy --path game --script ../tests/robot_assembly.gd -- --no-service

var game
var demo
var hud
var checks := 0
var failures := 0


func _initialize() -> void:
	if DisplayServer.get_name() != "headless" or "--no-service" not in OS.get_cmdline_user_args():
		printerr("The assembly test requires --headless and --no-service.")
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
	if not game._ready_for_play:
		quit(2)
		return
	game._in_focus = true
	game.classroom_audio.set_enabled(false)
	hud = game.ui
	demo = game.robot_demo
	await _frames(8)
	var build = demo.assembly
	var s = game.session
	await _press(KEY_Z)
	await _press(KEY_1)
	await _press(KEY_X)
	await _frames(30)
	var initial: Dictionary = s.get_context()
	_check(initial.has("robot_assembly") and not initial.has("robot_demo") and initial.robot_assembly.installed == []
		and initial.selected == "robot_lab" and initial.robot_assembly.pointed == "" and not initial.robot_assembly.busy,
		"assembly is separate from route facts and classroom items")
	_check(demo.active and demo.table.parts.active and hud._assembly and build.active, "X opens the actual robot assembly bench")
	_check(not demo._words.text.contains("attach") and demo._prompt.text.contains("датчик"), "the first cue hides English")
	_check(s._validate_actions([_part("sensor")]), "sensor is available")
	_check(not s._validate_actions([_part("sensor", "remove")]) and not s._validate_actions([_part("cube")])
		and not s._validate_actions([_part("battery", "attach", "leo")]) and not s._validate_actions([_part("sensor"), _part("battery")])
		and not s._validate_actions([{"verb":"take", "object":"cube", "target":""}]), "reject a stale, unknown, chained or physical action")
	await _press(KEY_UP)
	_check(build.active and demo.run.state == "ready" and not demo.run.battery, "no test drive before assembly")
	var original_scale := root.content_scale_size
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(960, 540)
	await _frames(8)
	await _press(KEY_2)
	var card: Rect2 = demo._card.get_global_rect()
	_check(root.get_visible_rect().encloses(card) and not card.intersects(hud._hints_center.get_global_rect()),
		"assembly instructions do not cover the keys in a small window")
	root.content_scale_size = original_scale
	await _press(KEY_BACKSPACE)
	for size in [Vector2i(960, 540), Vector2i(1024, 768), Vector2i(1920, 800), Vector2i(1920, 1080), Vector2i(1280, 720)]:
		root.size = size
		await _frames(5)
		var sensor: Node3D = demo.table.parts._nodes.sensor
		var point: Vector2 = demo.camera.unproject_position(sensor.global_position)
		await _click(point)
		_check(s.get_context().robot_assembly.pointed == "sensor" and demo._view_button.visible, "point on real sensor at %s" % size)
		await _click(point)
		_check(build.pointed == "", "a second click unpins the sensor at %s" % size)
	await _press(KEY_2)
	await _press(KEY_V)
	_check(demo._words.text.contains("sensor") and demo.practice_context().words == ["attach", "sensor"], "V reveals a pair relevant to the selection")
	await _press(KEY_V)
	_check(s._attempt_mode("Please attach this sensor.") == "with_hint", "hiding V does not give unassisted credit")
	await _press(KEY_E)
	_check(build.busy() and build.installed == [] and not s._accept_input(), "manual attachment waits for the real animation")
	await _press(KEY_V)
	_check(not demo._shown, "a moving part cannot reveal changing hints")
	await _press(KEY_F1)
	await _frames(65)
	_check(hud.is_menu() and build.busy() and build.installed == [], "a help page freezes the attachment")
	await _press(KEY_ESCAPE)
	game._in_focus = false
	await _frames(55)
	_check(build.busy(), "loss of focus also freezes the attachment")
	game._in_focus = true
	await _press(KEY_ESCAPE)
	await _press(KEY_P)
	_check(build.active and demo.active and not demo.projecting, "no escape or broadcast during a move")
	await _frames(52)
	_check(build.installed == ["sensor"] and build.driver == "" and demo.table.parts.installed("sensor"), "teacher attached the real sensor")
	_receive("max", "Attach the wheel.", "Which wheel?", [])
	_check(s._clarifications.get("max", {}).get("question") == "Which wheel?" and build.installed == ["sensor"], "an ambiguous wheel causes no motion")
	_receive("max", "The left one.", "Okay.", [_part("left_wheel")])
	_check(build.driver == "max" and s._plans.has("max") and build.busy() and not build.installed.has("left_wheel"), "Max is the operator until the move settles")
	await _frames(60)
	var result: Dictionary = s.get_context().recent_event
	_check(result.get("ok", false) and result.get("verb") == "attach" and result.get("actor") == "max"
		and "left_wheel" in build.installed and not s._plans.has("max") and not s._clarifications.has("max"), "physical completion becomes a confirmed fact")
	_check(not s._validate_actions([_part("left_wheel")]), "do not reattach an installed part")
	_receive("leo", "Remove the left wheel.", "Okay.", [_part("left_wheel", "remove")])
	await _frames(60)
	_check(build.driver == "leo" and not build.installed.has("left_wheel") and build.installed == ["sensor"], "Leo can reverse the previous pupil's work")
	await _press(KEY_P)
	await _frames(4)
	_check(not demo.active and demo.projecting and s.assembling() and demo._document_camera.lens.projection == Camera3D.PROJECTION_PERSPECTIVE,
		"the document camera follows the cradle when showing the class")
	_receive("max", "Add the right wheel.", "Okay.", [_part("right_wheel")])
	await _frames(56)
	_check(build.installed.has("right_wheel") and s.get_context().robot_assembly.installed.size() == 2, "pupil can add a part from the broadcast view")
	await _press(KEY_Z)
	await _frames(5)
	_check(demo.table.parts._station._selected == "right_wheel", "the board remembers the same selected part after it settles")
	await _press(KEY_V)
	await _press(KEY_ESCAPE)
	_check(s._attempt_mode("Where is it now?") == "independent", "the track does not inherit a one-off hint from assembly")
	_check(demo.active and not build.active and demo.projecting and not s.get_context().has("robot_assembly")
		and demo._document_camera.lens.projection == Camera3D.PROJECTION_ORTHOGONAL, "Esc returns to the track, including on the board")
	_check(not s._validate_actions([_part("left_wheel")]) and not demo.run.battery, "a late tablet plan cannot change the test track")
	await _press(KEY_X)
	await _frames(32)
	_check(build.installed.size() == 2 and demo.table.parts.installed("sensor") and demo.table.parts.installed("right_wheel"), "partial build survives mode changes")
	s._clarifications[s.active_student] = {"request": "Attach a wheel.", "question": "Which wheel?"}
	for code in [KEY_3, KEY_4]:
		await _press(code)
		await _press(KEY_E)
		await _frames(51)
	_check(s._clarifications.is_empty() and s.get_context().recent_event.is_empty(), "a manual attachment retires outdated references")
	_check(build.ready() and demo._assembly_button.text.contains("заезд"), "all four parts unlock the trial")
	await _press(KEY_UP)
	await _frames(40)
	_check(not build.active and demo.run.battery and demo.run.state == "running" and demo.run.route == "left", "trial preserves the chosen lane")
	await _press(KEY_X)
	_check(not build.active, "X cannot interrupt a running drive")
	await _press(KEY_R)
	await _frames(45)
	await _press(KEY_Z)
	await _press(KEY_P)
	_check(not s.in_demo() and not hud._assembly and not build.active, "leaving the feed restores classroom actions")
	await _press(KEY_Z)
	await _press(KEY_X)
	await _frames(30)
	await _press(KEY_Z)
	await _press(KEY_Z)
	_check(demo.active and not build.active and is_zero_approx(build._blend) and demo.camera.position.y > 1.6, "reopening the bench does not replay a hidden transition")
	await _press(KEY_Z)
	s._clarifications[s.active_student] = {"question": "Who should I give it to?", "request": "Give the box."}
	_check(s._called_student("Max.") == "" and s._called_student("Max, open the window.") == "max"
		and s._called_student("Max passed the box to Leo.") == "", "recipient clarification and narration are not speaker switches")
	game._shutdown_voice()
	print("QA_RESULT failures=%d checks=%d" % [failures, checks])
	quit(1 if failures else 0)


func _part(id: String, verb := "attach", target := "") -> Dictionary:
	return {"verb": verb, "object": id, "target": target}


func _receive(actor: String, line: String, speech: String, actions: Array) -> void:
	game.session.active_student = actor
	game.session._queued_turn = {"kind": "text", "actor": actor, "text": line}
	game.session._receive_turn({"actor": actor, "speech": speech, "actions": actions})
