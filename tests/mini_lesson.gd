extends SceneTree

# Godot --headless --audio-driver Dummy --path game --script ../tests/mini_lesson.gd -- --no-service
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
	guide = game.guide
	lesson = game.session
	world = game.world
	game.classroom_audio.set_enabled(false)
	game._shortcut(KEY_L)
	game._shortcut(KEY_L)
	_check(guide._heading.text == "Синяя коробка" and guide._mini_turns == 0, "L selects the delivery scene")
	lesson.submit_text("Hello!")
	lesson.submit_text("How are you?")
	_check(not guide.practice_context().completed and guide._mini_step == 0 and guide._mini_turns == 0,
		"two unrelated phrases do not advance the task")
	_check(guide.practice_context().turns.size() == 4, "the recap still includes attempts and replies")
	lesson._queued_turn = {"actor": "leo", "kind": "audio"}
	lesson._receive_turn({"actor": "leo", "transcript": "Bring it.", "uncertain": true})
	_check(guide.practice_context().turns.size() == 4, "unreliable recognition stays out of the recap")
	var place := {"verb": "place", "object": "blue_box", "target": "teacher_desk"}
	var start: Vector3 = world.target_position("blue_box")
	var desk: Vector3 = world.place_position("teacher_desk", "blue_box")
	world.claim("blue_box", "teacher")
	game.interaction._emit("take", "blue_box")
	_check("Поставь" in guide._body.text and "парту" in guide._body.text, "the teacher gets a setup step while holding the box")
	world.release_item("blue_box", desk)
	game.interaction._emit("place", "blue_box", "teacher_desk")
	lesson.pupil_action_finished.emit("leo", place, true)
	_check(guide._mini_step == 0 and "уже на столе" in guide._body.text,
		"manual placement plus a stale successful event cannot replace a request")
	world.release_item("blue_box", start)
	await _advance(16)
	_check("Попроси" in guide._body.text, "the ordinary request returns when the box leaves the desk")
	lesson.submit_text("Leo, take the box and put it on my desk.")
	_check(lesson.history.back().text == "Which one?" and guide._mini_step == 0 and "Уточни" in guide._body.text,
		"a real clarification asks for more detail without marking delivery")
	lesson.submit_text("The blue one.")
	_check(game.students.is_busy("leo") and guide._mini_step == 0, "short clarification starts the real walk")
	lesson.pupil_action_finished.emit("leo", place, true)
	_check(guide._mini_step == 0, "a success event before the box reaches the desk is insufficient")
	var carrying := false
	for frame in 1500:
		if not game.students.is_busy("leo"):
			break
		await physics_frame
		if not carrying and world.held_by("leo") == "blue_box" and "несёт" in guide._body.text:
			carrying = true
			lesson.submit_text("Max, how are you?")
			_check(guide._mini_step == 0, "a conversation with Max cannot advance or cancel Leo's delivery")
	await _advance(4)
	_check(carrying and guide._box_on_teacher_desk() and guide._mini_step == 1
		and guide._mini_turns == 1 and "Лео" in guide._body.text, "only physical delivery opens the question for Leo")
	game._shortcut(KEY_BRACKETRIGHT)
	_check(not guide.practice_context().completed, "manual skip cannot answer the follow-up")
	lesson.submit_text("Max, where did you put it?")
	lesson.submit_text("Leo, thanks.")
	lesson.submit_text("Do you like music?")
	lesson.submit_text("What time is it?")
	_check(guide._mini_step == 1 and not guide.practice_context().completed,
		"wrong pupil, praise and an unrelated question do not finish the run")
	_check(guide._about_delivery("Too heavy?") and guide._about_delivery("Where?")
		and guide._about_delivery("Was it easy to carry?"), "short situational alternatives count as delivery topics")
	lesson.submit_text("Where did you put it")
	var recap: Dictionary = guide.practice_context()
	_check(recap.completed and guide._mini_turns == 2 and recap.turns.back().role == "student",
		"an unpunctuated A2 question about the delivery finishes with the pupil's answer")
	game._shortcut(KEY_V)
	_check(not guide.practice_context().completed and guide._mini_turns == 0 and guide.practice_context().id != recap.id
		and guide._box_on_teacher_desk() and "парту" in guide._body.text,
		"V starts fresh without silently moving the delivered box")
	await _cube_lesson()
	print("QA_RESULT failures=%d checks=%d" % [failures, checks])
	game._shutdown_voice()
	quit(1 if failures else 0)


func _show_cube() -> void:
	var button := InputEventMouseButton.new()
	button.button_index = MOUSE_BUTTON_RIGHT
	button.pressed = true
	root.push_input(button)
	await _advance(3)
	button.pressed = false
	root.push_input(button)
	await _advance(2)


func _cube_lesson() -> void:
	game._shortcut(KEY_L)
	game._in_focus = true
	lesson.submit_text("A cube.")
	lesson.submit_text("It turns.")
	_check(guide._heading.text == "Кубик" and "нажми E" in guide._body.text
		and guide._mini_turns == 0, "two descriptions alone cannot demonstrate a cube")
	game.player.global_position = Vector3(-0.53, 0.04, 0.02)
	game.player.velocity = Vector3.ZERO
	await _advance(6)
	var camera: Camera3D = game.player.camera
	var direction: Vector3 = (world.target_position("cube") + Vector3.UP * 0.03 - camera.global_position).normalized()
	game.player.rotation.y = atan2(-direction.x, -direction.z)
	camera.rotation.x = asin(direction.y)
	await _advance(4)
	game._shortcut(KEY_E)
	_check(world.held_by("teacher") == "cube" and "ПКМ" in guide._body.text,
		"real E pickup reveals the show action without giving an English answer")
	lesson.submit_text("It's a puzzle.")
	game.interaction._emit("show", "cube")
	_check(guide._mini_turns == 0, "a phrase plus a spurious show event does not replace the right button")
	game._shortcut(KEY_T)
	await _show_cube()
	_check(guide._mini_turns == 1 and not guide.practice_context().completed,
		"a short description followed by an actual show can earn the first step")
	await _advance(40)
	_check(not guide._cube_demonstrated and "Нажми T" in guide._body.text,
		"a layer already turning before the second task cannot count twice")
	game.interaction.rotate_held(Vector2(50, 20))
	lesson.submit_text("I turned it.")
	_check(not guide.practice_context().completed, "whole-object rotation is not a layer turn")
	game._shortcut(KEY_T)
	await _advance(8)
	game.interaction._emit("turn", "cube")
	_check(game.interaction._cube_turn.is_running() and not guide.practice_context().completed,
		"an explanation during movement still waits for the physical turn")
	await _advance(35)
	var recap: Dictionary = guide.practice_context()
	_check(recap.completed and guide._mini_turns == 2 and "B" in guide._controls.text,
		"a completed quarter turn finishes the spoken demonstration")
	game._shortcut(KEY_BRACKETLEFT)
	lesson.submit_text("Thanks.")
	_check(guide.practice_context().completed and guide.practice_context().turns == recap.turns,
		"reading a completed step does not reopen or overwrite its recap")
	game._shortcut(KEY_V)
	_check(guide.practice_context().id != recap.id and guide._mini_turns == 0 and "ПКМ" in guide._body.text,
		"replay with an already held cube needs a fresh show and fresh speech")
	await _show_cube()
	lesson.submit_text("Good morning.")
	_check(guide._mini_turns == 0 and "Назови" in guide._body.text,
		"showing a cube and an unrelated greeting leave the explanation outstanding")
	lesson.submit_text("A cube.")
	game._shortcut(KEY_T)
	await _advance(40)
	_check(guide._mini_turns == 1 and "Скажи" in guide._body.text, "the settled layer can precede its own explanation")
	lesson._queued_turn = {"actor": "leo", "kind": "audio"}
	lesson._receive_turn({"actor": "leo", "transcript": "The top.", "uncertain": true})
	_check(not guide.practice_context().completed, "uncertain speech cannot explain a turn")
	lesson.submit_text("The top.")
	_check(guide.practice_context().completed and guide.practice_context().turns.back().role == "student",
		"an elliptical A2 answer after turning works and keeps the final reply")
