extends SceneTree

var game
var guide
var world
var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _advance(frames: int) -> void:
	for index in frames:
		await physics_frame


func _check(condition: bool, label: String) -> void:
	checks += 1
	print("PASS " if condition else "FAIL ", label)
	if not condition:
		failures += 1


func _press(keycode: int) -> void:
	var key := InputEventKey.new()
	key.keycode = keycode
	key.physical_keycode = keycode
	key.pressed = true
	root.push_input(key)
	await _advance(2)
	key.pressed = false
	root.push_input(key)
	await _advance(2)


func _type(text: String) -> void:
	await _press(KEY_ENTER)
	_check(game.ui.is_editing() and not guide.visible, "guide hidden while typing")
	game.ui._text_input.text = text
	game.ui._text_input.text_submitted.emit(text)
	await _advance(3)


func _face(position: Vector3) -> void:
	var camera: Camera3D = game.player.camera
	var direction := (position - camera.global_position).normalized()
	game.player.rotation.y = atan2(-direction.x, -direction.z)
	camera.rotation.x = asin(direction.y)
	await _advance(3)


func _passive_ui(node: Control) -> bool:
	if node.mouse_filter != Control.MOUSE_FILTER_IGNORE or node.focus_mode != Control.FOCUS_NONE:
		return false
	for child in node.get_children():
		if child is Control and not _passive_ui(child):
			return false
	return true


func _run() -> void:
	if "--no-service" not in OS.get_cmdline_user_args():
		push_error("Run the guide test with --no-service.")
		quit(3)
		return

	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	await _advance(20)
	if not game._ready_for_play or game.guide == null:
		_check(false, "classroom and guide load")
		quit(2)
		return

	game._in_focus = true
	guide = game.guide
	world = game.world
	_check(guide.visible and guide._card.visible and not guide._badge.visible, "guide starts expanded")
	_check(_passive_ui(guide), "guide does not consume mouse or keyboard focus")
	_check(guide._card.size.y < 300.0, "guide background fits its content")
	_check(guide._card.position.x == 16 and guide._card.position.y >= game.ui._student_panel.get_global_rect().end.y + 8 and guide._card.size.x <= 264.0, "guide uses a compact footprint below the pupil panel")
	_check(game.session.history.is_empty() and not game.voice.connected, "test isolated from service and saved history")
	_check("Enter" in guide._controls.text and "Пробел" not in guide._controls.text,
		"first lesson advertises only the available test input")
	await _check_talk_hints()
	game.session.history.append({"role": "teacher", "actor": "leo", "mode": "independent", "text": "Good morning.", "input": "text"})
	await _advance(2)
	_check(guide._step == guide.Step.GREET, "old history cannot complete a greeting")
	game.session._queued_turn = {"actor": "leo", "kind": "audio"}
	game.session._receive_turn({"actor": "leo", "uncertain": true, "transcript": "Hello."})
	_check(guide._step == guide.Step.GREET, "uncertain recognition does not complete a greeting")

	await _press(KEY_G)
	_check(not guide._card.visible and guide._badge.visible, "G collapses to a small badge")
	await _press(KEY_ESCAPE)
	_check(game.ui.is_menu() and not guide.visible, "menu hides the entire guide")
	await _press(KEY_ESCAPE)
	_check(guide.visible and guide._badge.visible, "collapsed state survives pause menu")
	paused = true
	await process_frame
	await process_frame
	_check(not guide.visible, "tree pause hides the guide")
	paused = false
	await _press(KEY_G)
	_check(guide.visible and guide._card.visible and not guide._badge.visible, "G reopens the card")

	await _press(KEY_BRACKETRIGHT)
	_check(guide._step == guide.Step.PRESENT and not guide._completed[guide.Step.GREET], "skip advances without marking a step done")
	await _press(KEY_BRACKETLEFT)
	_check(guide._step == guide.Step.GREET, "back revisits the skipped step")
	await _type("Nice to see you both.")
	_check(guide._step == guide.Step.PRESENT, "a new text submission advances the greeting")
	await _press(KEY_Q)
	await _press(KEY_P)
	_check(game.slides.active and guide._step == guide.Step.ASK, "a previous pupil question does not skip the new question step")
	_check("Q" in guide._controls.text and "задать вопрос" in guide._controls.text, "the slide prompt explains that Q asks the selected pupil to ask a question")
	await _press(KEY_TAB)
	await _press(KEY_Q)
	_check(guide._step == guide.Step.ANSWER and guide._question_actor == "max", "Q advances only once Max delivers his question")
	await _type("Leo, we are building a robot.")
	_check(guide._step == guide.Step.ANSWER, "responding to another pupil leaves the question open")
	await _type("Max, we need two wheels.")
	_check(guide._step == guide.Step.BOX, "answering Max advances the lesson")

	var blue_start: Vector3 = world.target_position("blue_box")
	var desk: Vector3 = world.place_position("teacher_desk", "blue_box")
	_check(desk.is_finite(), "teacher's desk has a spot for the box")
	world.release_item("blue_box", desk)
	await _advance(14)
	_check(guide._step == guide.Step.BOX and "]" in guide._body.text, "already placed box suggests a manual next step")
	game.session.pupil_action_finished.emit("max", {"verb": "place", "object": "blue_box", "target": "teacher_desk"}, false)
	_check(guide._step == guide.Step.BOX, "failed placement does not complete the step")
	world.release_item("blue_box", blue_start)
	game.session.pupil_action_finished.emit("max", {"verb": "place", "object": "blue_box", "target": "teacher_desk"}, true)
	_check(guide._step == guide.Step.BOX, "successful report still requires the box to be on the desk")
	await _type("Max, take the blue box and put it on my desk.")
	_check(guide._step == guide.Step.BOX and game.students.is_busy("max"), "issuing a command does not complete it")
	await _press(KEY_V)
	_check(game.students.is_busy("max") and guide.practice_context().words.is_empty(), "V does not interrupt an active pupil action")
	var held_seen := false
	var waiting_instruction_seen := false
	for index in 1500:
		if not game.students.is_busy("max"):
			break
		await _advance(1)
		if world.held_by("max") == "blue_box":
			held_seen = true
			waiting_instruction_seen = waiting_instruction_seen or "Дождись результата" in guide._body.text
	await _advance(3)
	_check(held_seen and waiting_instruction_seen, "guide recognizes an in-progress transfer")
	_check(guide._step == guide.Step.CUBE and world.target_position("blue_box").distance_to(desk) < 0.02, "actual pupil placement completes the box step")

	game.player.global_position = Vector3(-0.53, 0.04, 0.02)
	game.player.velocity = Vector3.ZERO
	await _advance(6)
	var cube: Vector3 = world.target_position("cube")
	await _face(cube + Vector3.UP * 0.03)
	_check(game.interaction.selected() == "cube", "teacher targets the cube")
	await _press(KEY_E)
	_check(guide._step == guide.Step.CUBE and world.held_by("teacher") == "cube", "picking the cube up alone is insufficient")
	var show_cube := InputEventMouseButton.new()
	show_cube.button_index = MOUSE_BUTTON_RIGHT
	show_cube.pressed = true
	root.push_input(show_cube)
	await _advance(3)
	show_cube.pressed = false
	root.push_input(show_cube)
	_check(guide._step == guide.Step.EXPLAIN, "showing the held cube advances the lesson")
	await _type("You can turn the sides.")
	_check(guide._step == guide.Step.FREE and guide._completed.count(true) == 7, "all seven steps lead to free practice")
	await _press(KEY_BRACKETLEFT)
	_check(guide._step == guide.Step.EXPLAIN and guide._completed[guide.Step.EXPLAIN], "completed steps can be revisited")
	await _press(KEY_BRACKETRIGHT)
	_check(guide._step == guide.Step.FREE and guide._progress.text == "7 из 7", "completion remains visible after navigation")
	await _press(KEY_V)
	var free: Dictionary = guide.practice_context()
	_check(free.completed and not free.mini and "Употреби эти слова" in free.prompt, "free practice sets a concrete goal when words are selected")
	if not free.words.is_empty():
		await _type(str(free.words.front()))
		_check(guide._words_used.has(free.words.front()) and guide.practice_context().turns == free.turns, "free practice can count target words without changing the prior exercise recap")
	await _practice_scenes()
	await _reopen_slide()
	print("TOTAL ", checks, " FAIL ", failures)
	game._shutdown_voice()
	quit(1 if failures else 0)


func _check_talk_hints() -> void:
	# Simulate HUD capabilities only. The session and voice service stay offline.
	game.ui.set_options({"ai": true, "voice": false})
	game.ui.set_status("leo", true, false, false, "", "disabled", false, false, "", false, true)
	await _advance(3)
	_check("Пробел" in guide._controls.text and "Enter" in guide._controls.text,
		"muting pupil speech leaves teacher voice available on the current card")
	guide.start_scene(5)
	await _advance(3)
	var practice: int = guide._practice_id
	_check("Tab" in guide._controls.text and "Пробел" in guide._controls.text,
		"handoff pairs the pupil selector with the available voice path")
	game.ui.set_status("leo", true, false, false, "", "disabled", false, false, "", false, false)
	await _advance(3)
	_check("Пробел" not in guide._controls.text and "Tab" in guide._controls.text and "Enter" in guide._controls.text
		and guide._practice_id == practice and guide._mini_turns == 0,
		"recognition loss refreshes the handoff card without restarting it")
	guide.start_course(0)
	await _advance(3)
	_check("Пробел" not in guide._controls.text and "Enter" in guide._controls.text,
		"the course uses text while recognition is unavailable")
	game.ui.set_status("leo", true, false, false, "", "disabled", false, false, "", false, true)
	await _advance(3)
	_check("Пробел" in guide._controls.text and guide.course.step == 0,
		"recognition returning refreshes an open course without advancing it")
	game.ui.set_options(game._options)
	game.ui.set_status("leo", false, false, false, "", "disabled", false, false, "", false, false)
	guide.start_scene(0)
	await _advance(3)


func _practice_scenes() -> void:
	var original: Dictionary = guide.practice_context()
	var saved_count: int = game.session.history.size()
	game.session.mark_hint_used()
	game.session._clarifications["leo"] = {"question": "Which one?"}
	await _press(KEY_L)
	_check(not game.session._has_hint and game.session._clarifications.is_empty() and game.session.get_context().history.is_empty(), "previous hints, questions and history stay out of the new exercise")
	_check(game.session.history.size() == saved_count, "switching exercises keeps the local lesson log")
	var hello: Dictionary = guide.practice_context()
	_check(hello.mini and hello.id != original.id and hello.turns.is_empty() and hello.recent_turns.is_empty(), "L starts a new mini-lesson with no older turns")
	_check(hello.words.is_empty() and not guide._word_report.visible, "words stay hidden until requested")
	_check(hello.prompt == guide._body.text, "lesson context includes the current instruction")
	await _press(KEY_BRACKETRIGHT)
	await _press(KEY_BRACKETRIGHT)
	_check(guide._mini_turns == 0 and not guide.practice_context().completed,
		"previewing both greeting prompts does not complete the warm-up")
	game.session._queued_turn = {"actor": "leo", "kind": "audio"}
	game.session._receive_turn({"actor": "leo", "uncertain": true, "transcript": "Hello."})
	_check(guide._mini_turns == 0 and guide.practice_context().turns.is_empty(), "recognition failure does not count in a mini-lesson")
	await _press(KEY_V)
	var words: Array = guide.practice_context().words
	_check(words.size() in [1, 2] and guide._word_report.visible and guide._words_used.is_empty(), "V shows and separately counts the practice words")
	if not words.is_empty():
		await _type(str(words.front()).to_upper() + "!")
		_check(guide._words_used.has(words.front()), "the accepted utterance records a word despite punctuation and case")
	else:
		await _type("Hello!")
	_check(guide._mini_turns == 1 and not guide.practice_context().completed, "a practice phrase advances the scene")
	await _press(KEY_V)
	_check(guide._words_used.is_empty() and guide.practice_context().id == hello.id, "changing practice words keeps the scene and clears word use")
	await _type("What are we doing today?")
	var completed: Dictionary = guide.practice_context()
	_check(completed.completed and guide._mini_turns == 2 and "B" in guide._controls.text, "two accepted phrases finish the scene and offer a recap")
	_check("V  Ещё раз со словами" in guide._footer.text, "the finished scene explains that V replays it with words")
	_check(completed.turns.size() >= 2 and completed.turns.back().role == "student", "mini-lesson includes the reply to its final phrase")
	await _type("Could you repeat that?")
	var after_practice: Dictionary = guide.practice_context()
	_check(after_practice.turns == completed.turns and after_practice.recent_turns.size() > completed.recent_turns.size(), "free practice adds recent context without altering the recap")
	game.session._queued_turn = {"actor": "leo", "kind": "audio"}
	await _press(KEY_V)
	_check(guide.practice_context().id == completed.id and not game.session._queued_turn.is_empty(), "replaying waits for a pending voice turn")
	game.session._queued_turn.clear()
	var pending_review := HTTPRequest.new()
	game.coach.add_child(pending_review)
	game.coach._request = pending_review
	await _press(KEY_V)
	_check(guide.practice_context().id == completed.id and game.coach._request == pending_review, "replaying keeps a pending review alive")
	game.coach._request = null
	pending_review.queue_free()
	var before_replay_count: int = game.session.history.size()
	game.session.mark_hint_used()
	await _press(KEY_V)
	var replay: Dictionary = guide.practice_context()
	_check(replay.mini and replay.lesson == completed.lesson and not replay.completed and replay.id != completed.id, "V starts a new run of the same mini-lesson")
	_check(replay.words != completed.words and guide._mini_turns == 0 and guide._words_used.is_empty(), "replay advances the word pair and resets progress")
	_check(replay.turns.is_empty() and replay.recent_turns.is_empty() and not game.session._has_hint and game.session.history.size() == before_replay_count, "replay clears lesson context while keeping the local log")
	if not replay.words.is_empty():
		await _type(str(replay.words.front()))
		_check(guide._words_used.has(replay.words.front()) and guide._mini_turns == 1, "the new pair can be used in the restarted lesson")
	await _press(KEY_L)
	_check(guide._heading.text == "Синяя коробка" and guide.practice_context().turns.is_empty(), "L opens the box scene and clears the recap")
	_check(guide.practice_context().words.is_empty(), "the next scene starts without shown words")
	_check(guide._box_on_teacher_desk() and "парту" in guide._body.text and "E" in guide._body.text,
		"the previous delivery stays in place and the card explains how to prepare another run")
	await _press(KEY_BRACKETRIGHT)
	await _press(KEY_BRACKETRIGHT)
	_check(not guide.practice_context().completed and guide._mini_turns == 0,
		"navigation cannot award the box delivery or follow-up")
	await _press(KEY_L)
	_check(guide._heading.text == "Кубик", "L opens the cube scene")
	await _press(KEY_BRACKETRIGHT)
	_check(guide._mini_step == 1 and guide._mini_turns == 0, "skipping a mini step does not count as a phrase")
	await _press(KEY_BRACKETRIGHT)
	_check(not guide.practice_context().completed and guide._mini_turns == 0, "previewing cube instructions cannot earn either step")
	await _press(KEY_L)
	_check(guide._heading.text == "Проветри класс", "L opens the window scene")
	await _press(KEY_L)
	_check(guide._heading.text == "Передай дальше" and guide.practice_context().words.is_empty(), "L opens the paired scene with no revealed words")
	await _press(KEY_L)
	_check(not guide.practice_context().mini and guide._step == guide.Step.GREET, "L returns to a fresh first lesson")


func _reopen_slide() -> void:
	if game.slides.active:
		await _press(KEY_P)
	await _type("Hello!")
	await _press(KEY_X)
	_check(game.slides.enlarged and guide._step == guide.Step.ASK, "X opens the picture for the first lesson")
	await _press(KEY_P)
	_check(not game.slides.active and guide.visible and "P" in guide._controls.text and "снова" in guide._body.text,
		"closing the picture tells the teacher how to restore the presentation")
	await _press(KEY_Q)
	var general: String = game.session.history.back().text
	_check(general != game.slides.context().question and guide._step == guide.Step.ASK
		and not guide._completed[guide.Step.ASK] and guide._question_actor.is_empty(),
		"a general pupil question while the slides are off earns no slide credit")
	await _press(KEY_P)
	_check(game.slides.active and guide._step == guide.Step.ASK and "Q" in guide._controls.text,
		"reopening restores the slide instruction without advancing it")
	game.session._remember("student", general, "leo", "question")
	_check(guide._step == guide.Step.ASK, "a late general reply cannot count after reopening the slide")
	await _press(KEY_TAB)
	await _press(KEY_X)
	game.slides.point_at(Vector2(0.13, 0.62))
	game.slides.set_analysis(game.slides.context().index, "A tire.", "Where does this wheel go?")
	await _press(KEY_Q)
	_check(game.slides.enlarged and game.session.history.back().text == "Where does this wheel go?"
		and guide._step == guide.Step.ANSWER and guide._question_actor == game.session.active_student,
		"Q about a marked detail on the enlarged picture advances to answering that pupil")
