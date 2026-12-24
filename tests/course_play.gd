extends SceneTree

var game
var course
var guide
var course_map
var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if DisplayServer.get_name() != "headless" or "--no-service" not in OS.get_cmdline_user_args():
		push_error("Run the course test with --headless and --no-service.")
		quit(3)
		return

	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	await _advance(20)
	if not game._ready_for_play or game.guide == null or game.course_map == null:
		_check(false, "classroom and course map load")
		quit(2)
		return

	game._in_focus = true
	guide = game.guide
	course = guide.course
	course_map = game.course_map
	_check(not course.profile.storage and not game.voice.connected and game.session.history.is_empty(),
		"test scene starts with an empty in-memory profile, without the service")
	await _play_first_two_lessons()
	await _practice_d24()
	await _revealed_free_words()
	await _scene_action_lessons()
	await _deliver_box()
	print("TOTAL ", checks, " FAIL ", failures)
	game._shutdown_voice()
	quit(1 if failures else 0)


func _play_first_two_lessons() -> void:
	await _press(KEY_M)
	_check(course_map.visible and game.player.locked and not course.active(), "M opens the modal in the classroom")
	await _check_modal_movement()
	_check(not _visible_text(course_map).to_lower().contains("hello"), "first lesson preview contains no English answer")
	await _press(KEY_RIGHT)
	_check(course_map._choice == 1 and course_map._launch.disabled and course_map._lesson_note.text.ends_with("1"),
		"locked lesson can be previewed and names the previous lesson")
	await _press(KEY_ENTER)
	_check(course_map.visible and not course.active() and not game.ui.is_editing(), "Enter on a locked lesson cannot skip or open text input")
	await _press(KEY_ESCAPE)
	_check(not course_map.visible and not game.ui.is_menu() and not game.player.locked, "Esc returns from the map to the classroom")
	await _press(KEY_M)
	await _press(KEY_ENTER)
	_check(not course_map.visible and not game.player.locked and course.index == 0 and course.step == 0,
		"M and Enter start only the first lesson and restore classroom controls")
	_check(guide.practice_context().hidden_words and not _visible_text(guide).to_lower().contains("hello"),
		"active lesson keeps the answer out of the visible guide")
	_check(not guide.exposed_practice_word("Hello"), "free-practice exposure does not replace course hint tracking")
	var opening_context: Dictionary = game.session.get_context()
	_check(opening_context.practice_words.is_empty() and opening_context.practice_goal == guide._body.text,
		"student context supplies the Russian instruction without the English target")

	await _press(KEY_BRACKETRIGHT)
	await _press(KEY_N)
	_check(course.index == 0 and course.step == 0 and course.unlocked() == 0, "neither N nor free-practice navigation skips an unfinished lesson")
	game.session._queued_turn = {"actor": "leo", "kind": "audio"}
	game.voice.turn_received.emit({"actor": "leo", "uncertain": true, "transcript": "Hello"})
	_check(course.step == 0 and course.profile.attempts == 0 and not course.used_hint, "uncertain recognition does not count")
	_check(game.session.history.back().role == "recognition", "uncertain recognition is logged separately")
	await _press(KEY_V)
	_check(course.step == 0 and course.revealed and course.used_hint and guide._word_report.visible
		and guide._word_report.text.contains("hello"), "V reveals the target and marks a hint without advancing")
	await _type("Hello, Leo!")
	_check(course.finished() and course.unlocked() == 1 and course.profile.completed.get("hello") == "with_hint",
		"accepted greeting completes only the first lesson with help")

	course.profile.words = {"window": 2, "battery": 3}
	await _press(KEY_M)
	_check(course_map._choice == 1 and course_map._progress.text.contains("1 из 12"), "map returns to the newly unlocked lesson")
	await _press(KEY_ESCAPE)
	await _press(KEY_N)
	_check(course.index == 1 and course.step == 0 and not course.revealed and not course.used_hint and not course_map.visible,
		"N starts the next available lesson and clears the previous hint")
	await _press(KEY_M)
	_check(course_map._launch.text == "Продолжить", "unfinished lesson is offered as a continuation")
	await _press(KEY_ENTER)
	var attempts: int = course.profile.attempts
	var history_size: int = game.session.history.size()
	game.session._queued_turn = {"kind": "audio", "actor": "leo"}
	game.session._receive_turn({"transcript": "Window ...", "incomplete": true,
		"speech": "Could you finish that?", "actions": []})
	_check(course.step == 0 and course.profile.attempts == attempts and not course.used_hint,
		"incomplete audio cannot count even when the fragment contains the target")
	var new_rows: Array = game.session.history.slice(history_size)
	_check(new_rows.any(func(row: Dictionary) -> bool: return row.role == "recognition")
		and new_rows.all(func(row: Dictionary) -> bool: return row.role != "teacher"),
		"incomplete audio is recorded as recognition, not an accepted teacher turn")
	await _type("Triangle.")
	_check(course.step == 0 and course.unlocked() == 1, "unrelated recognized words do not unlock another lesson")
	await _type("Window.")
	_check(course.finished() and course.unlocked() == 2 and course.profile.completed.get("window") == "independent",
		"second lesson records independent use separately from the prior assisted result")


func _practice_d24() -> void:
	await _press(KEY_M)
	_check(course_map.visible and not course_map._review_button.disabled and course_map._review_count.text.contains("2"),
		"map offers two eligible words from the in-memory D24 fixture")
	_check(not _visible_text(course_map).to_lower().contains("battery"), "D24 preview keeps the English target hidden")
	course_map._review_button.grab_focus()
	await _press(KEY_ENTER)
	_check(course.is_review() and not course_map.visible and course.repeat_task.get("word") == "battery",
		"review launches a separate D24 exercise and selects the new word")
	_check(guide._word_report.text.contains("батарейка") and not _visible_text(guide).to_lower().contains("battery"),
		"D24 guide gives a Russian cue before showing the English word")
	var review_context: Dictionary = game.session.get_context()
	_check(review_context.practice_words.is_empty() and review_context.practice_goal == guide._body.text,
		"student context keeps the D24 target hidden as well")
	await _type("Battery.")
	var battery: Dictionary = course.profile.records.get("battery", {})
	_check(course.finished() and battery.get("solo") == 1 and battery.get("scene") == 1 and course.unlocked() == 2,
		"D24 answer records independent recall and rotates its scenario without advancing the route")
	await _press(KEY_L)
	_check(not course.active() and not course_map.visible and guide.visible, "L exits D24 to free classroom practice")


func _revealed_free_words() -> void:
	_check(not guide.exposed_practice_word("Any questions?"), "unrevealed words do not count as exposed")
	await _press(KEY_V)
	_check(guide.exposed_practice_word("Any questions?") and guide.exposed_practice_word("TODAY!"),
		"V exposure recognizes the shown words and their common forms")
	_check(not guide.exposed_practice_word("Good morning."), "a phrase without the shown words is not attributed to V")
	await _type("Questions?")
	_check(game.session.lesson_attempts().back().get("mode") == "with_hint", "using a word shown by V is recorded as assisted")
	await _press(KEY_G)
	_check(guide.exposed_practice_word("Any questions?"), "collapsing the guide does not undo an earlier exposure")
	await _press(KEY_G)
	await _press(KEY_V)
	_check(guide.exposed_practice_word("TODAY!") and guide.exposed_practice_word("The answer."),
		"changing the shown pair retains words already revealed in this scene")
	await _type("Good morning.")
	_check(game.session.lesson_attempts().back().get("mode") == "independent", "a phrase without exposed words stays independent")


func _scene_action_lessons() -> void:
	var world = game.world
	course.profile.completed["door"] = "independent"
	_check(guide.start_course(3), "lesson 4 starts in the actual classroom")
	_check(not guide.exposed_practice_word("today"), "changing lessons clears the previous scene's shown words")
	_check(not world._window_open, "the window initially needs opening")
	await _type("Please don't open the window.")
	_check(not course.finished() and not world._window_open and not course._spoken, "a negated request does not start or complete lesson 4")
	await _type("Leo, please open the window.")
	_check(not course.finished(), "lesson 4 waits while Leo approaches the window")
	await _wait_pupil("leo")
	_check(not course.finished() and world._window_motion.is_running(), "lesson 4 also waits for the opening animation")
	await _wait_course_step(1)
	_check(course.finished() and world._window_open, "Leo opens the actual window before lesson 4 completes")
	await _advance(50)
	_check(guide.start_course(3), "completed lesson 4 can be replayed")
	await _advance(3)
	_check("Окно уже открыто" in guide._controls.text, "an already-open window gives preparation instructions")
	await _type("Leo, please open the window.")
	await _wait_pupil("leo")
	_check(not course.finished() and world._window_open, "an already-open window and a no-op do not count")
	game.player.global_position = Vector3(-3.2, 0.02, -0.05)
	game.player.rotation.y = PI * 0.5
	game.player.camera.rotation.x = 0.0
	await _advance(5)
	_check(game.interaction.selected() == "window", "teacher can aim at the actual window")
	await _press(KEY_E)
	_check(not world._window_open, "E lets the teacher prepare the window without an automatic reset")
	await _advance(50)
	game.player.global_position = Vector3(0.0, 0.04, 4.75)
	await _type("Leo, please open the window.")
	await _wait_pupil("leo")
	await _wait_course_step(1)
	_check(course.finished() and world._window_open, "the replay completes after the prepared window is opened")
	await _advance(50)
	_check(guide.start_course(3), "lesson 4 can be replayed for a changed scene")
	game.player.global_position = Vector3(-3.2, 0.02, -0.05)
	game.player.rotation.y = PI * 0.5
	game.player.camera.rotation.x = 0.0
	await _advance(5)
	await _press(KEY_E)
	await _advance(50)
	game.player.global_position = Vector3(0.0, 0.04, 4.75)
	game.students.actors["leo"].global_position = Vector3(2.0, 0.01, 3.8)
	await _type("Leo, please open the window.")
	_check(game.students.is_busy("leo"), "Leo is still approaching when the scene changes")
	game.player.global_position = Vector3(-3.2, 0.02, -0.05)
	game.player.rotation.y = PI * 0.5
	game.player.camera.rotation.x = 0.0
	await _advance(5)
	await _press(KEY_E)
	await _advance(50)
	game.player.global_position = Vector3(0.0, 0.04, 4.75)
	await _wait_pupil("leo")
	await _advance(5)
	_check(not course.finished() and not course._spoken and "Окно уже открыто" in guide._controls.text,
		"a teacher opening the window mid-request cannot credit Leo's no-op, and preparation is offered")
	_check(guide.start_course(3), "the unfinished lesson can continue with a simulated clarification")
	game.player.global_position = Vector3(-3.2, 0.02, -0.05)
	game.player.rotation.y = PI * 0.5
	game.player.camera.rotation.x = 0.0
	await _advance(5)
	await _press(KEY_E)
	await _advance(50)
	game.player.global_position = Vector3(0.0, 0.04, 4.75)
	game.session._remember("teacher", "Please open it.", "leo", "independent", "text")
	game.session._remember("student", "Which one?", "leo", "test")
	game.session._remember("teacher", "The window.", "leo", "independent", "text")
	_check(course._spoken and not course.finished(), "a simulated pupil clarification combines both parts and still waits for action")
	game.session._respond("leo", "Okay.", [{"verb": "open", "object": "window", "target": ""}], "test")
	await _wait_pupil("leo")
	await _wait_course_step(1)
	_check(course.finished() and world._window_open, "the clarified request completes only after the actual window opens")
	await _advance(50)

	for id in ["blue", "battery", "plan"]:
		course.profile.completed[id] = "independent"
	_check(guide.start_course(7), "lesson 8 starts in the actual classroom")
	await _advance(3)
	_check(not world._door_open and "Дверь уже закрыта" in guide._controls.text, "an already-closed door gives preparation instructions")
	await _type("Please don't close the door.")
	_check(course.step == 0 and not course._spoken and not world._door_open, "a negated request does not complete lesson 8")
	await _type("Leo, please close the door.")
	await _wait_pupil("leo")
	_check(course.step == 0 and not world._door_open, "an already-closed door and a no-op do not count")
	game.player.global_position = Vector3(3.4, 0.02, -3.1)
	game.player.rotation.y = 0.0
	game.player.camera.rotation.x = deg_to_rad(-18.0)
	await _advance(5)
	_check(game.interaction.selected() == "door", "teacher can aim at the actual door")
	await _press(KEY_E)
	_check(world._door_open, "E lets the teacher prepare the door without an automatic reset")
	await _advance(55)
	game.player.global_position = Vector3(0.0, 0.04, 4.75)
	await _type("Leo, please close the door.")
	_check(course.step == 0, "lesson 8 waits while Leo approaches the door")
	await _wait_pupil("leo")
	_check(course.step == 0 and world._door_motion.is_running(), "lesson 8 also waits for the closing animation")
	await _wait_course_step(1)
	_check(course.step == 1 and not world._door_open, "Leo closes the actual door before the next question")
	await _type("Is the door closed?")
	_check(course.finished(), "a question about the closed door completes lesson 8")


func _wait_pupil(actor: String) -> void:
	for frame in 1500:
		if not game.students.is_busy(actor):
			break
		await physics_frame
	await _advance(4)


func _wait_course_step(step: int) -> void:
	for frame in 120:
		if course.step >= step:
			break
		await physics_frame
	await _advance(2)


func _deliver_box() -> void:
	for index in range(2, 9):
		course.profile.completed[course.LESSONS[index].id] = "independent"
	await _press(KEY_M)
	await _press(KEY_ENTER)
	_check(course.index == 9 and course.step == 0, "the fixture unlocks and starts lesson 10 through the map")
	var world = game.world
	var desk: Vector3 = world.place_position("teacher_desk", "blue_box")
	var red_start: Vector3 = world.target_position("red_box")
	_check(desk.is_finite() and world.target_position("blue_box").distance_to(desk) > 0.1,
		"the blue box starts away from its destination")
	await _type("Max, I need a blue box.")
	_check(course.step == 1, "describing the blue box advances to the delivery request")
	await _type("Max, take the blue box and put it on my desk.")
	_check(course.step == 1 and game.students.is_busy("max"), "the request starts a pupil action and waits for placement")
	var held := false
	for frame in 1500:
		if not game.students.is_busy("max"):
			break
		await physics_frame
		held = held or world.held_by("max") == "blue_box"
	await _advance(4)
	_check(held and world.target_position("blue_box").distance_to(desk) < 0.02
		and world.target_position("red_box").distance_to(red_start) < 0.02, "Max carries the blue box to the desk; the red box stays put")
	_check(course.step == 2, "the actual placement advances the lesson to its final utterance")
	await _type("The box is on the desk.")
	_check(course.finished() and course.unlocked() == 10 and course.profile.completed.get("delivery") == "independent",
		"describing the result completes lesson 10")


func _advance(frames: int) -> void:
	for frame in frames:
		await physics_frame


func _check_modal_movement() -> void:
	var before: Vector3 = game.player.global_position
	var event := InputEventKey.new()
	event.keycode = KEY_W
	event.physical_keycode = KEY_W
	event.pressed = true
	Input.parse_input_event(event)
	await _advance(20)
	var held := Input.is_physical_key_pressed(KEY_W)
	var after: Vector3 = game.player.global_position
	event.pressed = false
	Input.parse_input_event(event)
	_check(held and game.player.locked and Vector2(after.x - before.x, after.z - before.z).length() < 0.005,
		"holding W while the map is open cannot move the teacher")


func _press(keycode: int) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = true
	root.push_input(event)
	await _advance(2)
	event.pressed = false
	root.push_input(event)
	await _advance(2)


func _type(text: String) -> void:
	await _press(KEY_ENTER)
	if not game.ui.is_editing():
		_check(false, "Enter opens text input for: " + text)
		return
	game.ui._text_input.text = text
	game.ui._text_input.text_submitted.emit(text)
	await _advance(3)


func _visible_text(control: Control) -> String:
	if not control.is_visible_in_tree():
		return ""
	var caption := ""
	if control is Label or control is Button:
		caption = control.text + "\n"
	for child in control.get_children():
		if child is Control:
			caption += _visible_text(child)
	return caption


func _check(condition: bool, label: String) -> void:
	checks += 1
	print("PASS " if condition else "FAIL ", label)
	if not condition:
		failures += 1
