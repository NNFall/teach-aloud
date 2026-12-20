extends SceneTree

class Fixture extends "res://scripts/line_feedback.gd":
	var requests: Array[Dictionary] = []
	var delivered: Array[String] = []

	func _enabled() -> bool:
		return bool(_game._options.get("line_feedback", true))

	func _send(_transport: HTTPRequest, payload: Dictionary) -> Error:
		requests.push_back(payload.duplicate(true))
		return OK

	func _display(data: Variant) -> bool:
		var accepted := super._display(data)
		if accepted:
			delivered.append(data.original)
		return accepted

	func finish(text: String, source := "cloud") -> void:
		var data := {"ok": true, "source": source, "mode": "line",
			"original": text, "correction": text, "changed": false, "advice": ""}
		_request.request_completed.emit(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), JSON.stringify(data).to_utf8_buffer())


var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1


func run() -> void:
	if "--no-service" not in OS.get_cmdline_user_args():
		quit(3)
		return
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	await process_frame
	game._in_focus = true
	check(not game.line_feedback._enabled(), "offline demo cannot request a review")
	game._options["line_feedback"] = false
	game.ui.set_options(game._options)
	check(not game.ui._feedback_toggle.button_pressed, "checkbox reflects saved setting")
	game.line_feedback.card.free()
	game.line_feedback.free()
	var control := Fixture.new()
	game.add_child(control)
	game.line_feedback = control
	control.setup(game)
	game.ui._feedback_toggle.button_pressed = true
	check(game._options["line_feedback"], "setting enables private feedback independently of subtitles")
	game.session._remember("recognition", "Not clear.", "leo", "uncertain", "voice")
	game.session._remember("student", "Hello.", "leo", "cloud")
	check(control.requests.is_empty(), "never grade unrecognized audio or pupils")
	game.session._remember("teacher", "Hello, class!", "leo", "independent", "voice")
	var first := control.requests.front() as Dictionary
	check(first.text == "Hello, class!" and first.turns.size() == 1 and first.turns[0].role == "student", "current turn is separate from previous context")
	check(first.size() == 5 and not first.has("audio") and not first.has("words") and not first.scene.has("image"), "minimal text payload")
	for index in 6:
		game.session._remember("teacher", "Line number %d." % index, "max", "with_hint", "text")
	check(control.requests.size() == 1, "at most one private check in progress")
	control.finish("Hello, class!")
	check(control.delivered.is_empty() and control.requests.size() == 2, "obsolete results give way to the newest turn")
	check(control.requests[1].turns.size() == 4 and control.requests[1].text == "Line number 5.", "only recent context and latest text are checked")
	control.finish("Line number 5.")
	check(control.delivered == ["Line number 5."] and control._time_left > 0.0, "fresh cloud feedback is shown")
	game.session._remember("teacher", "Test.", "max", "independent", "voice")
	game.session._remember("recognition", "Unclear.", "max", "uncertain", "voice")
	control.finish("Test.")
	check(control.delivered.size() == 1 and control._time_left == 0.0, "no stale review for uncertain speech")
	game.session._remember("teacher", "Hi!", "max", "independent", "text")
	control.finish("Hi!", "not_cloud")
	check(control.delivered.size() == 1, "unexpected origin cannot populate a card")
	game.session._remember("teacher", "Again.", "max", "independent", "text")
	game.session.begin_practice()
	check(control._request == null and control._pending.is_empty(), "new exercise cancels old feedback")
	game.session._remember("teacher", "Hi again.", "max", "independent", "text")
	game.ui._feedback_toggle.button_pressed = false
	check(control._request == null and not control._enabled(), "disabling feedback cancels pending requests")
	check(not game.ui.has_speech_text() and not game._options.subtitles, "coach never reveals the pupil's subtitles")
	game._shutdown_voice()
	print("QA_RESULT failures=", failures)
	quit(0 if failures == 0 else 1)
