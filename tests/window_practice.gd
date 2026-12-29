extends SceneTree

# Godot --headless --audio-driver Dummy --path game --script ../tests/window_practice.gd -- --no-service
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


func _teacher_toggle() -> void:
	game.player.global_position = Vector3(-3.2, 0.02, -0.05)
	game.player.rotation.y = PI * 0.5
	game.player.camera.rotation.x = 0.0
	await _advance(5)
	_check(game.interaction.selected() == "window", "the teacher can aim at the window")
	game._shortcut(KEY_E)
	await _advance(55)
	game.player.global_position = Vector3(0.0, 0.04, 4.75)
	await _advance(3)


func _wait_plan(actor: String) -> void:
	for frame in 1300:
		if not game.students.is_busy(actor) and not lesson._plans.has(actor):
			return
		await physics_frame
	_check(false, "pupil plan timed out")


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
	await _teacher_toggle()
	for step in 4:
		game._shortcut(KEY_L)
	_check(guide._heading.text == "Проветри класс" and guide._mini_prompts().size() == 3
		and guide.practice_context().words.is_empty(), "the fourth L scene starts with three hidden-answer tasks")
	_check(world._window_open and "уже открыто" in guide._body.text and "E" in guide._body.text,
		"an open window stays put and the card gives a setup instruction")
	lesson.submit_text("Leo, please open the window.")
	await _wait_plan("leo")
	_check(guide._mini_turns == 0, "a successful no-op is not a new opening")
	await _teacher_toggle()
	_check(not world._window_open and guide._mini_turns == 0 and "Попроси" in guide._body.text,
		"manual preparation restores the request without earning it")
	lesson.submit_text("Hello!")
	lesson.submit_text("What is your name?")
	lesson.submit_text("Please don't open the window.")
	_check(not world._window_open and guide._mini_turns == 0, "small talk and a negative instruction cannot earn an action")
	lesson.submit_text("Leo, open the window.")
	_check(guide._mini_turns == 0, "a request alone is not an opening")
	for frame in 1000:
		if world.opening_in_motion("window"):
			break
		await physics_frame
	_check(world.opening_in_motion("window") and guide._mini_turns == 0, "the hinge must finish moving")
	await _wait_plan("leo")
	_check(world._window_open and guide._mini_turns == 1 and game.window_station.facts().draft,
		"the physical opening earns one step and starts a draft")
	game._shortcut(KEY_Z)
	_check(lesson.in_demo(), "the robot bench can be visited between tasks")
	lesson.submit_text("Are you cold?")
	game._shortcut(KEY_Z)
	_check(not lesson.in_demo() and guide._mini_turns == 1, "an aside at the bench is isolated")
	lesson.submit_text("Do you like robots?")
	lesson.submit_text("It is cold.")
	_check(guide._mini_turns == 1, "neither an unrelated question nor a statement is sufficient")
	lesson._remember("teacher", "How is the air?", "leo", "independent", "voice")
	_check(guide._mini_turns == 1 and "Дождись ответа" in guide._body.text, "the air question waits for its reply")
	lesson._remember("student", "A bit cold.", "max", "cloud")
	lesson._remember("student", "Are you cold?", "leo", "question")
	lesson._remember("student", "Could you say that again?", "leo", "cloud")
	_check(guide._mini_turns == 1, "another pupil, Q and a request to repeat cannot supply the answer")
	lesson.submit_text("Can you feel a breeze?")
	_check(guide._mini_turns == 2 and lesson.history.back().text == "I feel a breeze.",
		"a direct question about the breeze counts even without the word air")
	await _teacher_toggle()
	_check(not world._window_open and guide._mini_turns == 2 and "открой" in guide._body.text,
		"teacher closure earns nothing and explains how to set up the final request")
	lesson.submit_text("Leo, close the window.")
	await _wait_plan("leo")
	_check(not guide.practice_context().completed, "already closed cannot finish the scene")
	await _teacher_toggle()
	lesson.submit_text("Max, please close the window.")
	_check(not guide.practice_context().completed and game.students.is_busy("max"), "the last request waits for Max")
	await _wait_plan("max")
	_check(not world._window_open and lesson._last_teacher_event.get("actor") == "max"
		and lesson._last_teacher_event.get("ok", false), "Max closes the window even with Leo still beside it")
	var recap: Dictionary = guide.practice_context()
	_check(recap.completed and guide._mini_turns == 3 and not world._window_open and not game.window_station.facts().draft
		and "B" in guide._controls.text and recap.turns.back().role == "student", "real closure ends the draft and preserves a recap")
	game._shortcut(KEY_V)
	_check(guide._mini_turns == 0 and guide.practice_context().id != recap.id
		and guide.practice_context().words == lesson.practice_pair("window", 0), "V offers window words and restarts the practice")
	for step in 3:
		game._shortcut(KEY_BRACKETRIGHT)
	_check(guide._mini_turns == 0 and not guide.practice_context().completed,
		"previewing all three prompts cannot finish the window practice")
	lesson.submit_text("Leo, please open the window.")
	await _wait_plan("leo")
	_check(guide._mini_turns == 1 and guide.practice_context().turns.front().mode == "with_hint",
		"the fresh request uses a revealed topic word")
	var degrees: int = game.window_station.facts().temperature_c
	lesson.submit_text("What's the temperature?")
	_check(guide._mini_turns == 2 and lesson.history.back().text == "It's %d degrees." % degrees,
		"the pupil answers with the actual current thermometer reading")
	lesson.submit_text("Leo, close the window.")
	await _wait_plan("leo")
	_check(guide.practice_context().completed and not world._window_open, "one pupil can complete the entire replay")
	game._shortcut(KEY_L)
	_check(guide._heading.text == "Передай дальше" and guide._mini_turns == 0,
		"the paired practice starts fresh after the window lesson")
	game._shortcut(KEY_L)
	_check(not guide.practice_context().mini and guide._step == guide.Step.GREET, "L cycles back to the first lesson")
	game._shutdown_voice()
	print("QA_RESULT failures=%d checks=%d" % [failures, checks])
	quit(1 if failures else 0)
