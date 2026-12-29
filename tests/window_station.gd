extends SceneTree

# Godot --headless --audio-driver Dummy --path game --script ../tests/window_station.gd -- --no-service
var game
var station
var face: StandardMaterial3D
var checks := 0
var failures := 0


func _initialize() -> void:
	if "--no-service" not in OS.get_cmdline_user_args() or AudioServer.get_driver_name() != "Dummy":
		printerr("Run with --audio-driver Dummy and --no-service.")
		quit(2)
		return
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
	print("PASS " if ok else "FAIL ", label)


func _run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	if not game._ready_for_play or not is_instance_valid(game.window_station):
		printerr("Window station is unavailable.")
		quit(2)
		return
	station = game.window_station
	game.classroom_audio.set_enabled(false)
	face = station.get_node("DegreesCelsius").material_override
	var atlas := face.albedo_texture
	game._in_focus = true
	await physics_frame
	var initial := {"temperature_c": 23, "draft": false}
	_check(station.facts() == initial and not station.is_processing(), "idle at 23 degrees with closed window")
	_check(game.session.get_context().get("room_air") == initial, "lesson receives initial reading")
	_check(station.find_children("*", "CollisionObject3D", true, false).is_empty(),
		"no colliders or interaction targets on the instrument")
	_check(station.find_children("*", "Timer", true, false).is_empty()
		and station.find_children("*", "AudioStreamPlayer3D", true, false).is_empty(),
		"no timers or added sound sources")
	station.setup(game)
	_check(station.get_child_count() == 3, "one case, one display, one double streamer mesh")
	game.world.opening_changed.emit("door", true)
	_check(station.facts() == initial and not station.is_processing(), "a door event cannot cause a window draft")

	_check(game.world.set_open("window", true), "real window opens")
	_check(station.facts() == {"temperature_c": 23, "draft": true} and station.is_processing(),
		"draft starts immediately, temperature changes gradually")
	game._in_focus = false
	_check_hold("loss of focus")
	# Let the actual opening animation finish while the thermometer is paused.
	for i in 60:
		await physics_frame
	game._in_focus = true
	_check(not game.world.opening_in_motion("window") and station.facts().temperature_c == 23,
		"no deferred cooling after focus returns")
	game.ui.set_menu(true)
	_check_hold("settings menu")
	game.ui.set_menu(false)
	game.ui.begin_text()
	_check_hold("text entry", true)
	game.ui.close_text()
	# Simulate the input state without starting microphone capture.
	game.voice.recording = true
	_check_hold("speech input", true)
	game.voice.recording = false
	_answer(true)

	_sweep(true)
	var flutter: Vector2 = station._wind.get_shader_parameter("breeze")
	station._process(0.2)
	_check(flutter.y > 0.99 and station._wind.get_shader_parameter("breeze") != flutter,
		"streamers keep moving at the cold limit")
	_check(game.world.set_open("window", false), "real window closes")
	_check(station.facts() == {"temperature_c": 17, "draft": false},
		"draft stops immediately without resetting the temperature")
	_sweep(false)
	_check(not station.is_processing() and station._wind.get_shader_parameter("breeze") == Vector2.ZERO,
		"warm, still and no per-frame processing")
	_check(face.albedo_texture == atlas, "display reuses the same texture throughout the cycle")
	game._shutdown_voice()
	game.queue_free()
	await process_frame
	await process_frame
	print("WINDOW_STATION checks=%d failures=%d" % [checks, failures])
	quit(1 if failures else 0)


func _check_hold(reason: String, flutter := false) -> void:
	var before: Dictionary = station.facts()
	var temperature: float = station._temperature
	var phase: float = station._phase
	station._process(6.0)
	_check(station.facts() == before and game.session.get_context().room_air == before
		and station._temperature == temperature, reason + " holds the reading")
	_check((station._phase != phase) == flutter, reason + (" keeps the paper moving" if flutter else " keeps the paper still"))


func _answer(cooling: bool) -> void:
	var direction := "cooling" if cooling else "warming"
	game.session._queued_turn = {"kind": "text", "actor": "leo"}
	_check_hold("waiting for an answer while " + direction, cooling)
	game.session._queued_turn.clear()
	game.voice._playing_actor = "leo"
	_check_hold("spoken answer while " + direction, cooling)
	game.voice._playing_actor = ""


func _sweep(cooling: bool) -> void:
	# Feed the real process callback controlled, short steps to measure elapsed
	# lesson time without making each test invocation take half a minute.
	var expected := [23, 22, 21, 20, 19, 18, 17] if cooling else [17, 18, 19, 20, 21, 22, 23]
	var sequence: Array[int] = [station.facts().temperature_c]
	var reached := 0.0
	var consistent := true
	var fades := true
	for tick in range(1, 181):
		if not cooling and tick == 42:
			_answer(false)
		if station.is_processing():
			station._process(0.1)
		var air: Dictionary = station.facts()
		var value: int = air.temperature_c
		if sequence.back() != value:
			sequence.append(value)
			if value == expected.back():
				reached = tick * 0.1
			consistent = consistent and game.session.get_context().get("room_air") == air
		consistent = consistent and air.size() == 2 and air.temperature_c is int and air.draft is bool
		consistent = consistent and air.draft == cooling and roundi(face.uv1_offset.y * 7.0) + 17 == value
		if not cooling and tick in [3, 15]:
			var wind: Vector2 = station._wind.get_shader_parameter("breeze")
			fades = fades and (wind.y > 0.0 and wind.y < 1.0 if tick == 3 else wind.y == 0.0)
	_check(sequence == expected, "monotonic sequence with both limits %s" % [sequence])
	_check(reached >= 12.0 and reached <= 18.0, "last degree reached in %.1f seconds" % reached)
	_check(consistent, "screen and lesson agree on each integer temperature and draft")
	if not cooling:
		_check(fades, "paper settles gently before the room finishes warming")
