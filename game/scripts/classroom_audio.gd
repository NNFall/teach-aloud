extends Node

# Short mono sounds, generated once in memory. All spatialisation is done by
# the scene listener, including when the workshop switches cameras.
const RATE := 24000
const BENCH_EVENTS := ["battery", "route", "start", "pause", "finish", "reset", "speed"]
const REPEAT_MS := 75

var _game
var _enabled := true
var _running := false
var _last_slide := 0
var _last_played: Dictionary = {}
var _clips: Dictionary = {}
var _players: Array[AudioStreamPlayer3D] = []
var _motor: AudioStreamPlayer3D


func setup(game) -> void:
	if _game != null:
		return
	_game = game
	_clips = Synth.new().render()
	process_priority = 1 # Follow the rover after its pose has been updated.
	set_process(false)
	# Two concurrent sounds at most. Never steal the voice player's bus or
	# alter master volume to duck effects.
	for i in 2:
		var player := AudioStreamPlayer3D.new()
		player.name = "Foley%d" % i
		player.unit_size = 2.7
		player.max_db = 0.0
		player.panning_strength = 0.65
		add_child(player)
		_players.append(player)
	_last_slide = game.slides.context()["index"]
	game.slides.changed.connect(_slide_changed)
	game.world.item_placed.connect(_item_placed)
	game.world.opening_changed.connect(_opening_changed)
	game.interaction.event_happened.connect(_interaction)
	game.session.pupil_action_finished.connect(_pupil_action)
	game.voice.recording_started.connect(_silence)
	game.voice.speech_started.connect(_silence.unbind(1))


func set_enabled(value: bool) -> void:
	_enabled = value
	if not value:
		_silence()


func _silence() -> void:
	set_process(false)
	for player in _players:
		player.stop()


func _slide_changed(index: int, total: int, _title: String) -> void:
	var changed := index != _last_slide
	_last_slide = index
	if changed and _game.slides.active and index > 0 and index <= total:
		_play("slide", _game.world.target_position("laptop"))


func _interaction(event: Dictionary) -> void:
	if event.get("ok", false) and event.get("verb") == "turn" and event.get("object") == "cube":
		_play("cube", _game.world.target_position("cube"))


func _pupil_action(_actor: String, action: Dictionary, success: bool) -> void:
	if success and action.get("verb") == "turn" and action.get("object") == "cube":
		_play("cube", _game.world.target_position("cube"))


func _item_placed(id: String, pos: Vector3) -> void:
	if id in ["red_box", "blue_box"]:
		_play("box", pos)


func _opening_changed(id: String, opened: bool) -> void:
	if id in ["door", "window"]:
		_play(id + ("_open" if opened else "_close"), _game.world.target_position(id))


func bench_event(event: String) -> void:
	if event not in BENCH_EVENTS:
		return
	if (event == "start" and _running) or (event in ["pause", "finish"] and not _running):
		return
	if event in ["start", "pause", "finish", "reset"]:
		_running = event == "start"
		# A quick stop/reset must also stop the short spin-up sample.
		for player in _players:
			if player.stream == _clips["start"] or player.stream == _clips["finish"]:
				player.stop()
	_play(event, _bench_position(event))


func _bench_position(event: String) -> Vector3:
	var demo = _game.robot_demo
	var table = demo.table
	if event in ["start", "finish"]:
		return table.rover.to_global(Vector3(0, 0.05, 0))
	if event == "battery":
		return table._cell.global_position
	var key := event
	if event == "route":
		key = demo.run.route
	elif event == "pause" or (event == "reset" and table._press.has("start") and not table._press.has("reset")):
		key = "start"
	return table._buttons[key].global_position


func _process(_delta: float) -> void:
	if not _motor.playing or _motor.stream not in [_clips.start, _clips.finish]:
		set_process(false)
		return
	_motor.global_position = _bench_position("start")


func _play(cue: String, pos: Vector3) -> void:
	if not _enabled or not pos.is_finite() or _game.voice.recording or _game.voice.playing_speech():
		return
	var now := Time.get_ticks_msec()
	if now - int(_last_played.get(cue, -REPEAT_MS)) < REPEAT_MS:
		return
	var source: AudioStreamPlayer3D
	for player in _players:
		if not player.playing:
			source = player
			break
		# A rapid battery / route / start sequence can fill both players.
		# The motor takes priority over a lingering button click.
		if cue in ["start", "finish"] and player.stream in [_clips.battery, _clips.route, _clips.speed, _clips.pause, _clips.reset]:
			source = player
	if source != null:
		source.global_position = pos
		source.stream = _clips[cue]
		source.play()
		if cue in ["start", "finish"]:
			_motor = source
			set_process(true)
		_last_played[cue] = now


class Synth:
	var clips: Dictionary = {}
	var samples := PackedFloat32Array()
	var noise := RandomNumberGenerator.new()

	func render() -> Dictionary:
		noise.seed = 25713
		_begin(0.095)
		_tap(0.0, 1140, 0.006, 0.52)
		_tap(0.011, 465, 0.005, 0.23)
		_tap(0.026, 730, 0.010, 1.0)
		_tap(0.033, 1590, 0.004, 0.33)
		_tap(0.044, 565, 0.007, 0.20)
		_save("cube", -23)
		_button("slide", 955, -25)
		_begin(0.25)
		# Low tabletop resonance, then the lighter second edge of the box.
		_tap(0.0, 126, 0.031, 1.0)
		_tap(0.003, 351, 0.018, 0.43)
		_tap(0.026, 195, 0.022, 0.57)
		_tap(0.042, 542, 0.009, 0.11)
		_rub(0.0, 0.075, 0.42)
		_save("box", -19)
		# The latch lands near the end of the actual 680 / 600 ms tweens.
		_begin(0.51)
		_tap(0.0, 453, 0.013, 0.8)
		_tap(0.019, 1185, 0.011, 0.39)
		_tap(0.057, 198, 0.025, 1.0)
		_tap(0.093, 631, 0.008, 0.30)
		_rub(0.068, 0.42, 0.15)
		_save("door_open", -21)
		_begin(0.81)
		_rub(0.08, 0.54, 0.12)
		_tap(0.615, 125, 0.031, 1.0)
		_tap(0.628, 214, 0.024, 0.59)
		_tap(0.663, 526, 0.012, 0.64)
		_tap(0.69, 865, 0.007, 0.24)
		_save("door_close", -20)
		_begin(0.37)
		_tap(0.0, 787, 0.012, 0.88)
		_tap(0.013, 1231, 0.006, 0.29)
		_tap(0.057, 468, 0.017, 1.0)
		_rub(0.03, 0.27, 0.18)
		_save("window_open", -23)
		_begin(0.70)
		_rub(0.14, 0.42, 0.15)
		_tap(0.55, 287, 0.020, 1.0)
		_tap(0.59, 842, 0.011, 0.81)
		_save("window_close", -22)
		_begin(0.16)
		_rub(0.0, 0.079, 0.52)
		_tap(0.066, 387, 0.014, 0.64)
		_tap(0.085, 815, 0.009, 1.0)
		_save("battery", -22)
		_button("route", 680, -24)
		_button("speed", 818, -25)
		_button("reset", 436, -23)
		_button("pause", 550, -23)
		_motor(true)
		_motor(false)
		return clips

	func _button(id: String, hz: float, peak_db: float) -> void:
		_begin(0.083)
		_tap(0.0, hz, 0.008, 1.0)
		_tap(0.034, hz * 1.23, 0.006, 0.51)
		_save(id, peak_db)

	func _motor(start: bool) -> void:
		_begin(0.39 if start else 0.26)
		if start:
			_tap(0.0, 512, 0.008, 1.0)
		else:
			_tap(0.185, 324, 0.012, 0.62)
		var phase := 0.0
		var rpm_noise := 0.0
		var brushes := 0.0
		_rub(0.0, float(samples.size()) / RATE, 0.16)
		for i in samples.size():
			var u := float(i) / samples.size()
			var drive := smoothstep(0.04, 0.49, u) if start else 1.0 - smoothstep(0.1, 0.84, u)
			brushes = lerpf(brushes, noise.randf_range(-1, 1), 0.35)
			rpm_noise = lerpf(rpm_noise, brushes, 0.035)
			phase += TAU * (173.0 + drive * 55.0 + rpm_noise * 87.0) / RATE
			var wheel := 0.42 * sin(phase) + 0.28 * sin(phase * 2.0) + 0.22 * sin(phase * 5.0)
			var gears := (brushes - rpm_noise) * (1.72 + 0.81 * sin(phase * 1.27))
			var envelope := smoothstep(0.0, 0.13, u) * (1.0 - smoothstep(0.47, 1.0, u))
			samples[i] += 0.24 * envelope * (wheel + gears) * (1.0 + 0.43 * sin(phase / 6.0))
		_save("start" if start else "finish", -23 if start else -25)

	func _begin(seconds: float) -> void:
		samples.resize(roundi(RATE * seconds))
		samples.fill(0.0)

	# Damped inharmonic modes with a noisy contact transient. Higher modes
	# die first so that a tap has a rounded body instead of a sustained note.
	func _tap(offset: float, hz: float, decay: float, level: float) -> void:
		var first := roundi(offset * RATE)
		var length := mini(roundi(RATE * decay * 7.0), samples.size() - first)
		var hardness := smoothstep(115, 690, hz)
		var grain_filter := lerpf(0.19, 0.48, hardness)
		var resonance := lerpf(0.64, 0.21, hardness)
		var grain := 0.0
		var contact := 0.0
		var bass := 0.0
		for i in length:
			var t := float(i) / RATE
			var phase := TAU * hz * t
			var env := exp(-t / decay)
			grain = lerpf(grain, noise.randf_range(-1, 1), grain_filter)
			contact = lerpf(contact, grain, 0.59)
			bass = lerpf(bass, contact, 0.044)
			var body := sin(phase) + env * (0.46 * sin(phase * 1.73) + 0.27 * sin(phase * 3.89))
			var impact := (contact - bass) * 1.86 * env
			samples[first + i] += level * smoothstep(0.0, 0.00055, t) * env * (resonance * body + impact)

	# Soft band-limited friction of a seal, hinge or sliding plastic clip.
	func _rub(offset: float, duration: float, level: float) -> void:
		var first := roundi(offset * RATE)
		var length := mini(roundi(duration * RATE), samples.size() - first)
		var low := 0.0
		var high := 0.0
		for i in length:
			var u := float(i) / length
			high = lerpf(high, noise.randf_range(-1.0, 1.0), 0.21)
			low = lerpf(low, high, 0.06)
			var pressure := 0.72 + 0.18 * sin(11 * u) + 0.10 * cos(29 * u)
			samples[first + i] += level * pressure * sin(PI * u) * (high - low)

	func _save(id: String, peak_db: float) -> void:
		var peak := 0.0
		for sample in samples:
			peak = maxf(peak, absf(sample))
		var gain := 32767.0 * db_to_linear(peak_db) / maxf(peak, 0.0001)
		var bytes := PackedByteArray()
		bytes.resize(samples.size() * 2)
		for i in samples.size():
			var tail := smoothstep(0.0, 0.005 * RATE, samples.size() - 1 - i)
			bytes.encode_s16(i * 2, roundi(samples[i] * gain * tail))
		var clip := AudioStreamWAV.new()
		clip.format = AudioStreamWAV.FORMAT_16_BITS
		clip.mix_rate = RATE
		clip.data = bytes
		clips[id] = clip
