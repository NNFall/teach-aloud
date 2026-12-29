extends SceneTree

# Godot --headless --audio-driver Dummy --path game --script ../tests/classroom_audio.gd -- --no-service
const AUDIO := preload("res://scripts/classroom_audio.gd")
var game
var sound
var failures := 0
var checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
	print("PASS " if ok else "FAIL ", label)


func _run() -> void:
	if "--no-service" not in OS.get_cmdline_user_args() or AudioServer.get_driver_name() != "Dummy":
		printerr("Use --audio-driver Dummy and --no-service.")
		quit(2)
		return
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	if not game._ready_for_play or not is_instance_valid(game.robot_demo):
		quit(2)
		return
	sound = game.classroom_audio
	if sound == null or sound.get_script() != AUDIO:
		printerr("Classroom audio is missing from the game scene.")
		quit(2)
		return
	_check(_playing() == 0, "Opening the classroom makes no sound")
	_levels()
	_test_slides()
	await _test_objects()
	await _test_openings()
	_test_bench()
	_test_demo_positions()
	_test_voice()
	await _test_release()
	print("QA_RESULT failures=%d checks=%d" % [failures, checks])
	quit(1 if failures else 0)


func _test_release() -> void:
	_clear()
	sound._play("door_close", game.world.target_position("door"))
	# A spatial playback is scheduled on the next physics tick.
	await physics_frame
	await physics_frame
	var source: AudioStreamPlayer3D = sound._players[0]
	_check(source.playing, "Scene teardown starts with a playing spatial clip")
	if not source.playing:
		return
	var clip: WeakRef = weakref(source.stream)
	var playback: WeakRef = weakref(source.get_stream_playback())
	game._shutdown_voice()
	game.queue_free()
	# Dummy mixes on a separate clock even when --fixed-fps accelerates the
	# game. Check real object lifetime, not a fixed number of simulated frames.
	var start := Time.get_ticks_msec()
	while (clip.get_ref() != null or playback.get_ref() != null) and Time.get_ticks_msec() - start < 1500:
		await process_frame
	print("Spatial playback retired in %d ms" % (Time.get_ticks_msec() - start))
	_check(clip.get_ref() == null and playback.get_ref() == null, "Scene releases both PCM and active playback")


func _levels() -> void:
	var hashes: Array[int] = []
	for cue: String in sound._clips:
		var clip: AudioStreamWAV = sound._clips[cue]
		var bytes := clip.data
		var peak := 0
		var sum_sq := 0.0
		for i in range(0, bytes.size(), 2):
			var sample := bytes.decode_s16(i)
			peak = maxi(peak, absi(sample))
			sum_sq += float(sample) * sample
		var peak_db := linear_to_db(float(peak) / 32768.0)
		var rms_db := linear_to_db(sqrt(2.0 * sum_sq / bytes.size()) / 32768.0)
		print("CLIP %s %.0f ms peak=%.1f dBFS rms=%.1f dBFS" % [cue, 1000 * clip.get_length(), peak_db, rms_db])
		_check(clip.format == AudioStreamWAV.FORMAT_16_BITS and clip.mix_rate == AUDIO.RATE
			and not clip.stereo and clip.loop_mode == AudioStreamWAV.LOOP_DISABLED
			and clip.get_length() > 0.04 and clip.get_length() < 0.85
			and bytes.decode_s16(0) == 0 and bytes.decode_s16(bytes.size() - 2) == 0
			and peak_db <= -18.0 and rms_db <= -28.0 and rms_db > -50.0
			and hash(bytes) not in hashes, cue + " has quiet, distinct, finite PCM with silent boundaries")
		hashes.append(hash(bytes))
	_check(hashes.size() == 14, "All fourteen effects were built")


func _playing(cue := "") -> int:
	var count := 0
	for player: AudioStreamPlayer3D in sound._players:
		if player.playing and (cue.is_empty() or player.stream == sound._clips[cue]):
			count += 1
	return count


func _clear() -> void:
	sound._silence()
	sound._last_played.clear()


func _test_slides() -> void:
	game.slides.set_active(true)
	game.slides.step(-1)
	_check(_playing() == 0, "No false click on activation or first-slide boundary")
	game.slides.step(1)
	_check(_playing("slide") == 1, "Visible slide change clicks once")
	_clear()
	game.slides._emit_current()
	game.slides.set_active(false)
	game.slides.step(-1)
	_check(_playing() == 0, "Duplicate or hidden slide updates are silent")


func _test_objects() -> void:
	game.interaction._emit("turn", "cube", "", false)
	game.interaction._emit("point", "cube")
	game.session.pupil_action_finished.emit("max", {"verb": "turn", "object": "cube"}, false)
	_check(_playing() == 0, "Failed turns and pointing stay silent")
	game.interaction._emit("turn", "cube")
	game.interaction._emit("turn", "cube")
	_check(_playing("cube") == 1, "Duplicate cube contact is filtered")
	_clear()
	var initial: Vector3 = game.world.target_position("cube")
	game.world.claim("cube", "teacher")
	game.interaction.turn_cube()
	_check(_playing() == 0, "No premature click before the cube layer settles")
	await create_timer(0.65).timeout
	_check(sound._last_played.has("cube"), "Completed physical cube turn produces the contact")
	_clear()
	game.world.transfer_item("cube", "teacher", "leo")
	game.session.submit_text("Leo, turn the cube.")
	await create_timer(0.60).timeout
	_check(sound._last_played.has("cube"), "A pupil turning the cube in response to a command also clicks")
	game.world.release_item("cube", initial)
	_clear()
	for id in ["red_box", "blue_box"]:
		var point: Vector3 = game.world.target_position(id)
		game.world.release_item(id, point)
		_check(_playing() == 0, "Repositioning an unheld box stays silent")
		game.world.claim(id, "leo" if id == "red_box" else "teacher")
		game.world.release_item(id, point)
		game.interaction._emit("place", id, "teacher_desk")
		_check(_playing("box") == 1 and sound._players[0].global_position.is_equal_approx(point),
			"One world-space impact per actual placement of " + id)
		_clear()


func _test_openings() -> void:
	for id in ["door", "window"]:
		_check(game.world.set_open(id, true) and _playing(id + "_open") == 1,
			"Opening " + id + " sounds at the start of the motion")
		_clear()
		_check(not game.world.set_open(id, false) and _playing() == 0, "Blocked " + id + " motion stays silent")
		for i in 48:
			await physics_frame
		_check(game.world.set_open(id, true) and _playing() == 0, "Already open " + id + " stays silent")
		_check(game.world.set_open(id, false) and _playing(id + "_close") == 1,
			"Closing " + id + " uses its own latch sound")
		_clear()


func _test_bench() -> void:
	sound.bench_event("other")
	sound.bench_event("pause")
	sound.bench_event("finish")
	_check(_playing() == 0, "Idle and unknown robot events are silent")
	for event in ["battery", "route", "speed", "reset"]:
		sound.bench_event(event)
		sound.bench_event(event)
		_check(_playing(event) == 1, "One contact on " + event)
		_clear()
	sound.bench_event("start")
	sound._last_played.clear()
	sound.bench_event("start")
	_check(_playing("start") == 1, "Running motor cannot restart until stopped")
	var source: Vector3 = game.robot_demo.table.rover.to_global(Vector3(0, 0.05, 0))
	_check(sound._players[0].global_position.is_equal_approx(source), "Motor sound comes from the chassis")
	sound.bench_event("pause")
	_check(_playing("start") == 0 and _playing("pause") == 1, "Pause immediately cuts spin-up")
	_clear()
	sound.bench_event("start")
	sound.bench_event("finish")
	_check(_playing("start") == 0 and _playing("finish") == 1, "Motor coasts down at finish")
	_clear()
	sound.bench_event("start")
	sound.bench_event("reset")
	_check(_playing("start") == 0 and _playing("reset") == 1, "Reset stops motor")
	_clear()
	sound.bench_event("battery")
	sound.bench_event("route")
	sound.bench_event("start")
	_check(_playing("start") == 1 and _playing() <= 2, "Fast setup clicks do not mask the motor")
	sound.bench_event("reset")
	_clear()


func _test_demo_positions() -> void:
	var demo = game.robot_demo
	var table = demo.table
	game._in_focus = true
	demo.focus(true)
	demo.control("battery")
	_check(_playing("battery") == 1 and sound._players[0].global_position.is_equal_approx(table._cell.global_position),
		"Battery clicks at the actual tray on the rotated table")
	_clear()
	demo.control("right")
	_check(_playing("route") == 1 and sound._players[0].global_position.is_equal_approx(table._buttons.right.global_position),
		"Route control clicks at the selected button")
	_clear()
	demo.control("right")
	_check(_playing() == 0, "Selecting the current route produces no click")
	demo.control("start")
	var start: Vector3 = table.rover.global_position
	demo._change_view()
	demo._process(0.75)
	sound._process(0.75)
	_check(root.get_camera_3d() == demo.camera and start.distance_to(table.rover.global_position) > 0.04
		and sound._motor.global_position.is_equal_approx(table.rover.to_global(Vector3(0, 0.05, 0))),
		"Close camera hears the moving motor at its new position")
	demo.show_on_board()
	demo._process(12.0)
	sound._process(0.01)
	_check(demo.projecting and root.get_camera_3d() == game.player.camera and _playing("finish") == 1
		and sound._motor.global_position.is_equal_approx(table.rover.to_global(Vector3(0, 0.05, 0))),
		"Projected demo keeps the sound at the real finish rather than the centre of the desk")
	demo.end_broadcast()
	_clear()


func _test_voice() -> void:
	sound.bench_event("start")
	sound.bench_event("speed")
	sound.bench_event("route")
	_check(_playing() == 2, "At most two concurrent effects")
	# begin_recording enters the synthetic path. No capture devices or service
	# are initialised. Cancel before yielding a frame.
	game.voice.connected = true
	_check(game.voice.begin_recording() and _playing() == 0, "Recording cuts active sounds synchronously")
	sound.bench_event("battery")
	_check(_playing() == 0, "No new sounds while recording")
	game.voice.cancel_recording()
	game.voice.connected = false
	sound.bench_event("battery")
	_check(_playing("battery") == 1, "Fresh action works after recording")
	# Supply an in-memory replay directly to the real voice playback path.
	# Never call voice.setup(), which would also set up capture and network IO.
	game.voice._speech_player = AudioStreamPlayer.new()
	game.voice.add_child(game.voice._speech_player)
	_check(game.voice._play_stream(sound._clips["door_close"], "max", true), "Synthetic speech replay starts")
	_check(_playing() == 0, "Speech cuts active sounds synchronously")
	sound.bench_event("reset")
	_check(_playing() == 0, "No new sounds while speaking")
	game._option("effects", false)
	_check(game.voice._speech_player.playing, "Effects switch never mutes dialogue")
	game._option("effects", true)
	game.voice.stop_audio()
	_check(_playing() == 0, "No stale effects replay after speech")
	sound.bench_event("reset")
	_check(_playing("reset") == 1, "Fresh action works after speech")
	game._option("effects", false)
	game.interaction._emit("turn", "cube")
	_check(_playing() == 0, "User mute silences active and future sounds")
	game._option("effects", true)
	_check(_playing() == 0, "Unmute never resurrects old sounds")
	game.interaction._emit("turn", "cube")
	_check(_playing("cube") == 1, "New actions are audible after unmuting")
