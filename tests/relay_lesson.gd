extends SceneTree

# Godot --headless --audio-driver Dummy --fixed-fps 60 --path game --script ../tests/relay_lesson.gd -- --no-service
var game
var guide
var lesson
var world
var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1


func _advance(frames: int) -> void:
	for frame in frames:
		await physics_frame


func _wait_both() -> void:
	for frame in 1800:
		if lesson._plans.is_empty() and not game.students.is_busy("leo") and not game.students.is_busy("max"):
			return
		await physics_frame
	_check(false, "pupils timed out")


func _server(actor: String, text: String, speech: String, actions: Array = []) -> void:
	# Replay the response contract through the normal voice path, with no service.
	lesson._queued_turn = {"actor": actor, "kind": "audio"}
	lesson._receive_turn({"actor": actor, "transcript": text, "speech": speech, "actions": actions})


func _run() -> void:
	if "--no-service" not in OS.get_cmdline_user_args() or AudioServer.get_driver_name() != "Dummy":
		quit(3)
		return
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	await _advance(20)
	if not game._ready_for_play:
		quit(2)
		return
	game._in_focus = true
	game.classroom_audio.set_enabled(false)
	guide = game.guide
	lesson = game.session
	world = game.world
	for step in 5:
		game._shortcut(KEY_L)
	_check(guide._heading.text == "Передай дальше" and guide._mini_prompts().size() == 3
		and guide.practice_context().words.is_empty() and not guide._word_report.visible,
		"fifth L scene hides English until requested")
	game._shortcut(KEY_BRACKETRIGHT)
	game._shortcut(KEY_TAB)
	await _advance(16)
	_check(guide._mini_step == 0 and lesson.active_student == "max" and "Макса" in guide._body.text,
		"Tab changes the proposed sender, brackets cannot pass an unearned step")
	game._shortcut(KEY_Q)
	lesson.submit_text("Good morning.")
	lesson.submit_text("Who has the blue box?")
	_check(guide._mini_turns == 0 and lesson.history.back().text == "No one is holding it.",
		"Q, greetings and a premature question are not a handoff")
	var red: Vector3 = world.target_position("red_box")
	world.claim("red_box", "max")
	lesson.submit_text("Leo, give the blue box to Max.")
	await _wait_both()
	_check(guide._mini_turns == 0 and "заняты руки" in guide._body.text and world.held_by("leo").is_empty(),
		"occupied hands prevent a pass and give the teacher a recovery cue")
	world.release_item("red_box", red)
	lesson.submit_text("Leo, pass the box to Max.")
	_check(guide._mini_turns == 0 and "Уточни" in guide._body.text, "an ambiguous order needs a follow-up")
	lesson.submit_text("The blue one.")
	_check(game.students.is_busy("leo") and guide._mini_turns == 0, "a short clarification starts a walk without earning a pass")
	game.students.handed_over.emit("leo", "max", "red_box")
	game.students.handed_over.emit("leo", "max", "blue_box")
	_check(guide._mini_turns == 0, "the wrong item and a premature contact are both rejected")
	await _wait_both()
	_check(guide._mini_turns == 1 and world.held_by("max") == "blue_box" and world.held_by("leo").is_empty(),
		"Leo physically gives the blue box to Max")
	if guide._mini_turns == 1:
		_probe_answers()
		await _question_and_place()
	if guide.practice_context().completed:
		await _reverse()
	_check(guide.practice_context().completed, "the reverse run completed")
	game._shortcut(KEY_L)
	_check(not guide.practice_context().mini and guide._step == guide.Step.GREET, "L leaves the relay")
	for step in 5:
		game._shortcut(KEY_L)
	lesson.submit_text("Leo, pass the red box to Max.")
	await _wait_both()
	_check(world.held_by("max") == "red_box" and guide._mini_turns == 0 and "заняты руки" in guide._body.text,
		"a real red-box handoff still leaves the blue-box task outstanding")
	game._shutdown_voice()
	print("QA_RESULT failures=%d checks=%d" % [failures, checks])
	quit(1 if failures else 0)


func _probe_answers() -> void:
	# Check several alternative wordings against this exact handoff without
	# advancing the actual run or giving the next learner a prewritten line.
	var probe = guide.RELAY.new(game)
	probe._receiver = "max"
	for sample in [
		["leo", "Leo, who's got it?", "Max has it."],
		["leo", "Who holds the box?", "Max does."],
		["leo", "Does Max have the blue one?", "Max has the blue box."],
		["max", "Where's the blue box?", "I'm holding it."],
		["max", "What are you holding?", "I'm holding a blue box."],
		["max", "Do you have the blue box?", "Yes, I do."],
	]:
		probe.teacher(1, sample[0], sample[1])
		_check(probe.reply(sample[0], sample[2], "cloud"), "supported question: " + sample[1])
	var data: Dictionary = lesson.get_context()
	data["active_student"] = "max"
	_check(lesson._test_commands.parse("Do you have the blue box?", data).reply == "Yes, I have it."
		and lesson._test_commands.parse("Do you have the red box?", data).reply == "No, I don't.",
		"the offline fixture distinguishes the held box by colour")
	var placement := {"verb": "place", "object": "blue_box", "target": "teacher_desk"}
	probe.teacher(2, "max", "Don't put it on the desk.")
	_check(not probe.action_finished("max", placement, true), "a negative request does not authorize placement")
	probe.teacher(2, "max", "Please put it on the desk.", true)
	_check(not probe.action_finished("max", placement, true), "an already delivered box cannot earn a fresh placement")


func _question_and_place() -> void:
	game._shortcut(KEY_Q)
	lesson.submit_text("Who is holding the red box?")
	lesson.submit_text("What do you have?")
	_server("leo", "Do you like the blue box?", "Max has it.")
	_server("leo", "Who has it?", "I have it.")
	_server("leo", "Who has it?", "Max has the motor.")
	_server("leo", "Who has it?", "Max has no box.")
	_server("leo", "Who holds the box?", "Max has a red box.")
	_server("leo", "Who has the blue box?", "Which one?")
	_server("leo", "Who has the blue box?", "Okay.")
	_check(guide._mini_turns == 1, "Q, unrelated talk, the wrong holder, clarification and acknowledgment cannot answer")
	lesson._remember("teacher", "Who has the blue box?", "leo", "independent", "voice")
	lesson._remember("student", "I have it.", "max", "cloud")
	lesson._remember("student", "Max has it.", "leo", "question")
	lesson._remember("student", "Max has it.", "leo", "repeat")
	_check(guide._mini_turns == 1 and "Дождись ответа" in guide._body.text,
		"another student, Q and a replay do not answer for Leo")
	lesson._remember("student", "I don't know.", "leo", "cloud")
	lesson._queued_turn = {"actor": "leo", "kind": "audio"}
	lesson._receive_turn({"transcript": "Who has the blue box?", "uncertain": true})
	lesson._remember("student", "Max has it.", "leo", "cloud")
	_check(guide._mini_turns == 1, "uncertain recognition does not arm a question")
	lesson.submit_text("Who has the blue box?")
	_check(guide._mini_turns == 2 and lesson.history.back().text == "Max has it." and "Макса" in guide._body.text,
		"the sender can identify the actual receiver")
	lesson.submit_text("Leo, put the blue box on my desk.")
	await _wait_both()
	_check(guide._mini_turns == 2 and world.held_by("max") == "blue_box", "the sender cannot finish the recipient's task")
	game._shortcut(KEY_TAB)
	_check(lesson.active_student == "max", "Tab selects the recipient")
	lesson.submit_text("Put it on desk four.")
	await _wait_both()
	_check(guide._mini_turns == 2 and world.held_by("max").is_empty() and not guide._box_on_teacher_desk()
		and "снова взять" in guide._body.text, "delivery to the wrong desk offers a way back")
	lesson.submit_text("Pick up the blue box.")
	await _wait_both()
	_check(world.held_by("max") == "blue_box" and guide._mini_turns == 2,
		"the same recipient can recover without repeating the handover")
	lesson.submit_text("Put it on my desk.")
	lesson.pupil_action_finished.emit("max", {"verb": "place", "object": "blue_box", "target": "teacher_desk"}, true)
	_check(not guide.practice_context().completed and game.students.is_busy("max"),
		"a premature finish signal does not replace physical placement or cancel the real job")
	await _wait_both()
	var recap: Dictionary = guide.practice_context()
	_check(recap.completed and guide._box_on_teacher_desk() and guide._mini_turns == 3
		and "B" in guide._controls.text and recap.turns.back().role == "student",
		"the actual recipient delivered to the teacher's desk and the recap has the reply")


func _reverse() -> void:
	var run_id: int = guide.practice_context().id
	lesson._select_practice_pool(["to pass", "hold", "other"])
	game._shortcut(KEY_V)
	_check(guide.practice_context().id != run_id and guide._mini_turns == 0 and guide._box_on_teacher_desk()
		and guide.practice_context().words == ["pass", "hold"], "V starts a new run with D24 words and leaves the box in place")
	# E receives a deterministic hit instead of depending on screen coordinates.
	var start: Vector3 = game.player.global_position
	for id in ["blue_box", "max"]:
		var point: Vector3 = world.target_position(id)
		game.player.global_position = Vector3(point.x, 0.04, point.z + 1.0)
		game.interaction.hit = {"id": id, "position": point}
		game._shortcut(KEY_E)
		if id == "blue_box":
			_check(world.held_by("teacher") == id and "E" in guide._body.text, "teacher pickup offers an E setup")
	game.player.global_position = start
	game.player.velocity = Vector3.ZERO
	_check(world.held_by("max") == "blue_box" and guide._mini_turns == 0 and "Макса" in guide._body.text,
		"the teacher's handoff is preparation only")
	for step in guide.MINI_LESSONS.size() + 1:
		game._shortcut(KEY_L)
	_check(guide._heading.text == "Передай дальше" and guide.practice_context().words.is_empty()
		and world.held_by("max") == "blue_box" and "Макса" in guide._body.text,
		"opening a new scene keeps the box in Max's hands and clears the old hints")
	game._shortcut(KEY_V)
	game._shortcut(KEY_TAB)
	await _advance(15)
	_check(lesson.active_student == "leo" and "Макса" in guide._body.text,
		"an already-held box fixes the suggested sender regardless of Tab")
	_server("max", "Max, pass it to Leo.", "Okay.", [{"verb": "give", "object": "blue_box", "target": "leo"}])
	_check(guide._mini_turns == 0 and game.students.is_busy("max") and guide.practice_context().turns.front().mode == "with_hint",
		"server acknowledgment and hinted speech are tracked separately from the transfer")
	await _wait_both()
	_check(guide._mini_turns == 1 and world.held_by("leo") == "blue_box", "Max can start with the box already in his hands")
	_server("leo", "Who's holding it now?", "I have it.")
	_check(guide._mini_turns == 2 and "Лео" in guide._body.text and guide._words_used.has("hold"),
		"the new holder can answer in first person and holding counts toward hold")
	lesson.submit_text("Leo, put it on desk four.")
	await _wait_both()
	_check(guide._mini_turns == 2 and world.held_by("leo").is_empty() and not guide._box_on_teacher_desk(),
		"the reverse run can also recover from a wrong desk")
	var placement := {"verb": "place", "object": "blue_box", "target": "teacher_desk"}
	var pickup := {"verb": "take", "object": "blue_box", "target": ""}
	_server("leo", "Take the blue box and put it on my desk.", "Okay.", [pickup, placement])
	_check(not guide.practice_context().completed, "cloud agreement does not imply placement")
	await _wait_both()
	_check(guide.practice_context().completed and guide._box_on_teacher_desk(), "a single request can recover the box and deliver it")
	var recap: Dictionary = guide.practice_context()
	game._shortcut(KEY_BRACKETLEFT)
	lesson.submit_text("Thanks.")
	_check(guide.practice_context().completed and guide.practice_context().turns == recap.turns,
		"browsing a finished step leaves the earned relay and recap intact")
