extends SceneTree

# End-to-end keyboard test of the active classroom, without microphone access.

var game
var demo
var hud
var checks := 0
var failures := 0


func _initialize() -> void:
	if DisplayServer.get_name() != "headless" or "--no-service" not in OS.get_cmdline_user_args():
		printerr("The classroom presentation test requires --headless and --no-service.")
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


func _run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	game._in_focus = true
	game.classroom_audio.set_enabled(false)
	hud = game.ui
	demo = game.robot_demo
	await _frames(8)
	var floor_request = game.floor_requests
	var original = game.session.active_student
	var original_page = game.slides.image_base64()
	_check(original_page == "", "no slide exposed before P")
	await _press(KEY_P)
	game.voice.recording = true
	floor_request.tick(7.0)
	_check(floor_request.actor == "", "a recording is never interrupted by a volunteer")
	game.voice.recording = false
	floor_request.tick(6.0)
	_check(floor_request.actor == original, "the current pupil volunteers on a slide")
	_check(hud._volunteer == original and "Q" in hud._student_label.text, "who raised a hand and how to listen")
	_check(game.students.actors[original]._hand_until > 0, "raise the physical hand")
	_check(game.session.history.is_empty() and not game.session.busy(), "no automatic calls or conversation")
	await _press(KEY_TAB)
	_check(floor_request.actor.is_empty() and hud._volunteer.is_empty(), "Tab takes precedence")
	_check(game.students.actors[original]._hand_until == 0, "old hand lowered")
	floor_request.tick(12.0)
	_check(floor_request.actor.is_empty(), "skipping doesn't cause a second interruption")
	await _press(KEY_RIGHT)
	game._option("questions", false)
	floor_request.tick(7.0)
	_check(floor_request.actor == "", "questions can be disabled")
	game._option("questions", true)
	floor_request.tick(6.0)
	_check(floor_request.actor == "max", "Max volunteers on the next slide")
	await _press(KEY_Q)
	_check(game.session.history.size() == 1 and game.session.history.back().actor == "max", "Q requests one real slide question")
	_check(floor_request.actor == "" and hud._volunteer == "", "invitation is cleared")
	var second: String = game.slides.image_base64()
	var saved: Array = game.session._current_lesson.duplicate(true)
	var question: Dictionary = game.session._latest_reply.duplicate()
	var clip := AudioStreamWAV.new()
	game.voice._cache_spoken_line(clip, "max", question.text, 1.0)
	var old_deck: int = game.slides.deck_revision
	var old_camera = game.player.camera
	_check(not second.is_empty(), "second diagram loaded")
	await _press(KEY_Z)
	_check(game.session._latest_reply.is_empty() and game.voice.last_spoken_actor().is_empty(), "the lab starts without a stale replay")
	await _press(KEY_E)
	await _press(KEY_LEFT)
	await _press(KEY_P)
	_check(demo.projecting and not demo.active and old_camera.is_current(), "project the desk while resuming first person")
	_check(game.session.in_demo() and not game.guide.visible, "course remains suspended")
	_check(game.slides._broadcast != null and game.slides._front_material.albedo_texture == demo._document_camera.get_texture(), "single feed on laptop and board")
	for surface in game.slides._surfaces:
		_check(surface.front.visible and surface.backing.visible, "screen visible")
		_check(not surface.front.get_layer_mask_value(demo._document_camera.BENCH_LAYER), "no feedback loop")
	var facts = game.session.get_context()
	_check(facts.robot_demo.route == "left" and not facts.slide.active, "the model sees the experiment, no stale slide")
	await _press(KEY_UP)
	_check(demo.run.state == "running", "teacher can start from the classroom")
	var at: Vector2 = demo.run.point
	game.voice.recording = true
	demo._process(9.0)
	_check(demo.run.point == at and demo.run.lamp() == "green", "hold the moving robot while the teacher speaks")
	_check(game.session.get_context().robot_demo.motion == "forward", "recording keeps the original motion and light")
	game.voice.recording = false
	await _press(KEY_ENTER)
	at = demo.run.point
	demo._process(10)
	_check(demo.run.point == at and demo.run.lamp() == "green" and hud.is_editing(), "typing also holds the live frame")
	await _press(KEY_ESCAPE)
	demo._process(.05)
	_check(demo.run.point != at, "closing the input resumes the live frame")
	await _press(KEY_ESCAPE)
	at = demo.run.point
	demo._process(18)
	_check(demo.run.state == "running" and demo.run.point == at and demo.run.lamp() == "green" and hud.is_menu(), "menu freezes the experiment without changing its state")
	await _press(KEY_ESCAPE)
	demo._process(.05)
	_check(demo.run.state == "running" and demo.run.point != at, "menu exit resumes the same trial")
	demo.run.advance(10)
	await _frames(4)
	_check(demo.run.state == "finished" and game.session.get_context().robot_demo.turned, "left turn completed")
	floor_request.tick(6.0)
	_check(hud._volunteer == "max", "pupil waits to ask about the trial")
	await _press(KEY_Q)
	_check(game.session.history.size() == 2 and game.session.history.back().text == demo.practice_question(), "Q uses the robot, not a hidden slide")
	await _press(KEY_TAB)
	game.voice._cache_spoken_line(AudioStreamWAV.new(), "leo", "Robot?", 0.9)
	await _press(KEY_Z)
	_check(demo.active and demo.projecting, "inspect a live broadcast without ending it")
	await _press(KEY_R)
	await _press(KEY_ESCAPE)
	_check(demo.projecting and not demo.active and demo.run.state=="ready", "return to the displayed experiment")
	await _press(KEY_P)
	_check(not demo.projecting and not game.session.in_demo() and game.guide.visible, "resume course")
	_check(game.slides.deck_revision == old_deck and second == game.slides.image_base64(), "same slide restored pixel for pixel")
	_check(saved == game.session._current_lesson, "restore earlier dialogue")
	_check(game.session.active_student == "max" and game.session._latest_reply == question, "return to the pupil who asked the question")
	_check(game.voice.last_spoken_actor() == "max" and game.voice._last_spoken_audio == clip, "J again uses the lesson audio")
	await _press(KEY_K)
	_check(hud.has_speech_text() and question.text in hud._speech_label.text, "K reveals the classroom line")
	await _press(KEY_K)
	_check(demo._document_camera.render_target_update_mode == SubViewport.UPDATE_DISABLED, "no live camera rendering once hidden")
	await _press(KEY_P)
	await _press(KEY_Z)
	await _press(KEY_P)
	_check(demo.projecting, "project without starting slides")
	await _press(KEY_M)
	_check(game.course_map.visible and not demo.projecting and not game.session.in_demo(), "lesson map never shares a running experiment")
	await _press(KEY_ESCAPE)
	_check(not game.slides.active and game.slides._broadcast == null, "previously disabled board stays off")
	print("QA_RESULT failures=%d checks=%d" % [failures, checks])
	game.queue_free()
	await _frames(3)
	quit(1 if failures else 0)
