extends SceneTree


class FixtureVoice extends "res://scripts/voice.gd":
	var endpoints: Array[String] = []

	func _post(kind: String, endpoint: String, _body: Dictionary, _timeout: float) -> void:
		endpoints.push_back(endpoint)
		_operation_kind = kind
		busy = true

	func complete(data: Dictionary) -> void:
		data.merge({"ok": true, "source": "cloud"})
		_on_operation_completed(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), JSON.stringify(data).to_utf8_buffer())


class InMemoryLesson extends "res://scripts/session.gd":
	func _load_history() -> void:
		pass

	func _remember(role: String, text: String, actor: String, mode: String, input: String = "") -> void:
		_test_mode = true
		super._remember(role, text, actor, mode, input)
		_test_mode = false


var failures: int = 0


func _initialize() -> void:
	run.call_deferred()


func check(condition: bool, message: String) -> void:
	print(("PASS " if condition else "FAIL ") + message)
	if not condition:
		failures += 1


func wait_until(condition: Callable, timeout: float = 6.0) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while Time.get_ticks_msec() < deadline and not condition.call():
		await create_timer(0.03).timeout
	return condition.call()


func press(code: int) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = true
	root.push_input(event)
	await process_frame
	event.pressed = false
	root.push_input(event)
	await process_frame


func click(button: Button) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = button.get_global_rect().get_center()
	event.global_position = event.position
	event.pressed = true
	root.push_input(event, true)
	await process_frame
	event.pressed = false
	root.push_input(event, true)
	await process_frame


func wav_fixture(voice: Node, audible: bool = true) -> String:
	var frames := PackedVector2Array()
	frames.resize(14400)
	if audible:
		for i in frames.size():
			var sample := 0.25 * sin(i * TAU * 440.0 / 24000.0)
			frames[i] = Vector2(sample, sample)
	var chunks: Array[PackedVector2Array] = [frames]
	return Marshalls.raw_to_base64(voice._encode_wav(chunks, 24000)["bytes"])


func run() -> void:
	if "--no-service" not in OS.get_cmdline_user_args():
		printerr("Pass --no-service to keep the scene isolated from the real service and user files.")
		quit(3)
		return
	var scene: Node = load("res://main.tscn").instantiate()
	root.add_child(scene)
	current_scene = scene
	if not scene._ready_for_play:
		quit(2)
		return
	scene._in_focus = true
	var hud: Node = scene.ui
	check(is_equal_approx(float(scene._options["speed"]), 1.0), "new settings use normal speech speed")
	check(is_equal_approx(hud._speed_slider.min_value, 0.25) and is_equal_approx(hud._speed_slider.max_value, 1.5), "speech speed control covers the supported range")
	hud.set_options({"speed": 0.95})
	check(is_equal_approx(hud._speed_slider.value, 0.95) and hud._speed_value.text == "0,95×", "an existing 0.95 speed remains available")
	hud.set_options(scene._options)
	await process_frame
	check(hud._status_label.text == "Жду реплику", "idle status does not imply microphone recording")
	check(hud._student_label.text.contains("Лео") and hud._student_label.text.contains("Tab"), "selection identifies the next student and the switch key")
	scene.interaction.hit = {"id": "max", "position": scene.player.camera.global_position + Vector3.FORWARD}
	scene._shortcut(KEY_E)
	check(scene.session.active_student == "max", "E explicitly selects the pupil in reach")
	scene._shortcut(KEY_TAB)
	check(scene.session.active_student == "leo", "Tab switches the next pupil")
	await press(KEY_P)
	await press(KEY_Q)
	check(hud.has_speech_text() and hud._speech_label.text.ends_with("?"), "demo displays the question without audio")
	check(hud._repeat_button.disabled and not hud._reply_text_button.disabled, "demo has text controls, no unheard audio to repeat")
	await press(KEY_P)

	scene.session.free()
	scene.voice.free()
	var voice := FixtureVoice.new()
	scene.voice = voice
	scene.add_child(voice)
	voice._ensure_io()
	var audio := wav_fixture(voice)
	voice.connected = true
	voice.can_speak = true
	var lesson := InMemoryLesson.new()
	scene.session = lesson
	scene.add_child(lesson)
	scene._options["ai"] = true
	scene._options["voice"] = true
	hud.set_options(scene._options)
	lesson.setup({"world": scene.world, "player": scene.player, "students": scene.students,
		"slides": scene.slides, "ui": hud, "voice": voice, "interaction": scene.interaction}, scene._options)

	await press(KEY_ENTER)
	check(hud.is_editing(), "Enter opens the regular text dialog")
	hud._text_input.text_submitted.emit("Max, take the blue box.")
	check(voice.endpoints == ["/turn"], "text dialog submits a turn")
	check(await wait_until(func() -> bool: return hud._status_label.text == "ИИ думает…"), "pending model response is identified as thinking")
	await press(KEY_TAB)
	check(lesson.active_student == "leo", "Tab selects Leo while Max's request is in flight")
	voice.complete({"actor": "max", "speech": "I've got the blue box.", "actions": [
		{"verb": "take", "object": "blue_box", "target": ""},
	]})
	check(await wait_until(func() -> bool: return voice.endpoints.has("/speak"), 15.0), "physical pickup finishes before its confirmation")
	check(scene.world.held_by("max") == "blue_box", "Max picked up the right box")
	check(not hud.has_speech_text() and hud._speech_label.text.is_empty(), "typed turn stays hidden while speech prepares")
	voice.complete({"audio": audio})
	check(voice.playing_speech() and not hud.has_speech_text(), "an audible typed reply starts with text hidden")
	var original: AudioStream = voice._speech_player.stream
	await process_frame
	await process_frame
	check(hud._status_label.text == "Ученик говорит" and hud._speaker_label.text == "Сейчас говорит: Макс", "live playback identifies its actual speaker separately from the status")
	check(lesson.active_student == "leo" and hud._student_label.text.contains("Лео"), "Max's answer leaves Leo selected for the next turn")
	check(await wait_until(func() -> bool: return voice.last_spoken_actor() == "max"), "Max's line reaches the end of playback")

	await press(KEY_TAB)
	check(lesson.active_student == "max", "Tab switches the next addressee to Max")
	await press(KEY_TAB)
	check(lesson.active_student == "leo", "Tab switches away from the speaker")
	check(hud._student_label.text.contains("Лео"), "selection shows Leo for the next turn")
	await press(KEY_K)
	check(hud.has_speech_text() and hud._speech_name.text == "МАКС", "K reveals the global last reply with the speaker's name")
	await press(KEY_K)
	check(not hud.has_speech_text() and not bool(scene._options["subtitles"]), "K hides the text without changing automatic subtitles")
	var history_count: int = lesson.history.size()
	var attempt_count: int = lesson.lesson_attempts().size()
	await press(KEY_J)
	check(voice._speech_player.stream == original and voice._speech_player.playing and voice._playing_actor == "max", "J plays Max's original audio after Tab")
	check(hud._status_label.text == "Повтор записи" and hud._speaker_label.text == "Повтор: Макс", "replay credits Max while Leo is selected")
	check(lesson.active_student == "leo" and hud._student_label.text.contains("Лео"), "replay does not change the selected student")
	check(await wait_until(func() -> bool: return not voice.playing_speech()), "local replay reaches the end")
	check(await wait_until(func() -> bool: return hud._status_label.text == "Жду реплику" and not hud._speaker_label.visible), "idle status returns when the replay ends")
	await press(KEY_C)
	check(scene._cursor_released and hud._listening_panel.visible, "C grants access to the listening buttons")
	check(root.get_visible_rect().encloses(hud._listening_panel.get_global_rect()), "the listening panel fits the viewport")
	await click(hud._repeat_button)
	check(voice._speech_player.playing and voice._playing_actor == "max", "the repeat button works by mouse")
	await click(hud._reply_text_button)
	check(hud.has_speech_text(), "the text button works by mouse")
	check(voice.endpoints == ["/turn", "/speak"] and lesson.history.size() == history_count
		and lesson.lesson_attempts().size() == attempt_count and scene.world.held_by("max") == "blue_box",
		"replay and text controls leave requests, history, attempts, and actions alone")
	check(await wait_until(func() -> bool: return not voice.playing_speech()), "mouse replay reaches the end")
	await press(KEY_C)

	await press(KEY_P)
	# Looking at a different pupil must not silently change the addressee of Q.
	scene.interaction.hit = {"id": "max", "position": scene.player.camera.global_position + Vector3.FORWARD}
	scene._shortcut(KEY_Q)
	check(voice.endpoints.back() == "/slide", "Q requests a question about the current slide")
	check(lesson.active_student == "leo" and str(lesson._slide_request.get("actor")) == "leo", "Q asks the selected pupil even while looking at the other one")
	voice.complete({"description": "A robot.", "question": "What does this robot do?"})
	check(voice.endpoints.back() == "/speak" and hud._speech_label.text.is_empty(), "new slide question hides the previously revealed text")
	voice.complete({"audio": audio})
	check(not hud.has_speech_text(), "slide question lands without a spoiler")
	check(await wait_until(func() -> bool: return voice.last_spoken_actor() == "leo"), "the slide question becomes the latest audio")

	scene._options["subtitles"] = true
	lesson._queued_turn = {"kind": "audio", "actor": "leo"}
	voice._post("turn", "/turn", {}, 1.0)
	voice.complete({"transcript": "Hello, Leo.", "speech": "Hello, teacher.", "actor": "leo", "actions": []})
	check(not hud.has_speech_text(), "automatic subtitles wait for the voice")
	voice.complete({"audio": audio})
	check(hud.has_speech_text() and hud._speech_label.text == "Hello, teacher.", "automatic subtitles appear with a spoken turn")
	check(await wait_until(func() -> bool: return not voice.playing_speech()), "the spoken turn plays fully")

	scene._options["subtitles"] = false
	lesson._deliver("max", "I have a question.", "cloud")
	voice.complete({"audio": wav_fixture(voice, false)})
	check(hud.has_speech_text() and hud._speech_label.text == "I have a question.", "a silent WAV falls back to readable text")
	check(voice.last_spoken_actor() == "leo", "unheard audio leaves the previous replay intact")

	var ack_start: int = voice.endpoints.size()
	lesson._respond("max", "Okay.", [{"verb": "place", "object": "blue_box", "target": "teacher_desk"}], "cloud")
	check(scene.students.is_busy("max") and voice.endpoints.size() == ack_start + 1 and voice.endpoints.back() == "/speak",
		"acknowledgment is requested when a walk starts")
	voice.complete({"audio": audio})
	check(await wait_until(func() -> bool: return not scene.students.is_busy("max") and not voice.playing_speech(), 16.0),
		"pupil finishes carrying the box after the acknowledgment")
	check(voice.endpoints.size() == ack_start + 1 and scene.world.held_by("max") == "", "no duplicate after delivery")

	# Repeating a clarification mustn't turn "Which one?" into the command
	# to clarify, resend a physical action or consume the learner's hint.
	lesson.active_student = "leo"
	lesson.submit_text("Leo, bring me a box.")
	voice.complete({"actor": "leo", "actions": [], "speech": "Which one?"})
	voice.complete({"audio": audio})
	check(await wait_until(func() -> bool: return not voice.playing_speech()), "the clarification plays in full")
	var clarification_audio: AudioStream = voice._speech_player.stream
	var pending: Dictionary = lesson.get_context().pending.duplicate()
	var context_rows: Array = lesson.get_context().history.duplicate()
	var counted: int = lesson.lesson_attempts().size()
	check(pending.get("request") == "Leo, bring me a box.", "the original command is pending")
	lesson.mark_hint_used()
	for source in ["voice", "text", "voice"]:
		var calls: int = voice.endpoints.size()
		if source == "voice":
			lesson._queued_turn = {"kind": "audio", "actor": "leo"}
			voice._post("turn", "/turn", {}, 1.0)
		else:
			lesson.submit_text("One more time.")
		voice.complete({"transcript": "One more time.", "actor": "leo", "speech": "Which one?", "actions": [], "repeat_previous": true})
		check(voice.endpoints.size() == calls + 1 and voice._speech_player.stream == clarification_audio and voice.playing_speech(), "exact repeat reuses the matched recording")
		check(await wait_until(func() -> bool: return not voice.playing_speech()), "clarification replay finishes")
		check(lesson.get_context().pending == pending and lesson.get_context().history == context_rows, "repetition preserves which box to clarify")
		check(lesson._has_hint and lesson.lesson_attempts().size() == counted and lesson.history.back().mode == "repeat", "no score for replay, hint preserved")
	lesson._queued_turn = {"kind": "audio", "actor": "leo"}
	lesson._receive_turn({"transcript": "Repeat.", "speech": "Which one?", "actor": "max", "actions": [], "repeat_previous": true})
	check(not voice.playing_speech() and not voice.busy and lesson.get_context().pending == pending, "a different actor cannot borrow the previous line")
	lesson._queued_turn = {"kind": "audio", "actor": "leo"}
	lesson._receive_turn({"transcript": "Repeat.", "speech": "Which one?", "actor": "leo", "actions": [{"verb": "take", "object": "red_box", "target": ""}], "repeat_previous": true})
	check(not scene.students.is_busy("leo") and not voice.busy and lesson.get_context().pending == pending, "a replay never reissues instructions")
	lesson.submit_text("The red one.")
	voice.failed.emit("turn", "Fixture unavailable.")
	voice._reset_operation()
	check(lesson.lesson_attempts().size() == counted and lesson._has_hint, "a failed text request neither advances practice nor consumes the hint")
	scene._options["voice"] = false
	var endpoint_count := voice.endpoints.size()
	lesson._deliver("leo", "What's next?", "cloud")
	check(hud.has_speech_text() and hud._speech_label.text == "What's next?" and voice.endpoints.size() == endpoint_count,
		"text-only dialogue shows the reply and skips speech synthesis")
	print("QA_RESULT failures=", failures)
	scene._shutdown_voice()
	quit(0 if failures == 0 else 1)
