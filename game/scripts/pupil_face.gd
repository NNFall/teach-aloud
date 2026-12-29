extends RefCounted

var emphasis := 0.0

var _eyes: Array[Node3D] = []
var _pupils: Array[Node3D] = []
var _brows: Array[Node3D] = []
var _lids: Array[Node3D] = []
var _closed_eyes: Array[Node3D] = []
var _rest: Dictionary = {}
var _mouth_open: Node3D
var _mouth_smile: Node3D
var _next_blink: float = 2.0
var _blink_start: float = -1.0
var _blink_count: int = 0
var _personality: float = 0.0
var _gaze := Vector2.ZERO
var _glance := Vector2.ZERO
var _next_glance := 0.0
var _expression: float = 0.0
var _mouth: float = 0.0
var _mouth_width: float = 0.0
var _playback: AudioStreamPlayer
var _live_speech: RefCounted
var _samples := PackedByteArray()
var _rate: int = 0
var _channels: int = 1
var _latency: float = 0.0


func setup(model: Node3D, second: bool) -> void:
	_personality = 1.0 if second else 0.0
	_next_blink = 1.8 + _personality * 1.25
	for side: String in ["L", "R"]:
		_eyes.append(_find(model, "Eye" + side))
		_pupils.append(_find(model, "Pupil" + side))
		_brows.append(_find(model, "Brow" + side))
		_lids.append(_find(model, "Lid" + side))
		var line := _find(model, "Blink" + side)
		_closed_eyes.append(line)
		if line != null:
			line.hide()
	_mouth_open = _find(model, "MouthOpen")
	_mouth_smile = _find(model, "MouthSmile")
	if _mouth_open != null:
		_mouth_open.hide()


func set_speech(playback: AudioStreamPlayer) -> void:
	_playback = playback
	_live_speech = null
	_samples.clear()
	if is_instance_valid(_playback):
		if _playback.has_meta("streamed_speech"):
			_live_speech = _playback.get_meta("streamed_speech")
			return
		var wave := _playback.stream as AudioStreamWAV
		if wave != null and wave.format == AudioStreamWAV.FORMAT_16_BITS:
			_samples = wave.data
			_rate = wave.mix_rate
			_channels = 2 if wave.stereo else 1
			_latency = AudioServer.get_output_latency()


func tick(delta: float, now: float, focus: Vector2, engaged: float) -> void:
	_update_mouth(delta)
	# Follow broad phrases for the brows and head. Only the mouth tracks
	# individual syllables, and silence never creates lip motion.
	emphasis = lerpf(emphasis, _mouth, 1.0 - exp(-8.0 * delta))
	_update_eyes(delta, now, focus, minf(1.0, engaged + emphasis * 0.35))


func _find(model: Node3D, tag: String) -> Node3D:
	var node := model.find_child(tag, true, false) as Node3D
	if node != null:
		_rest[node] = {"scale": node.scale, "position": node.position, "roll": node.rotation.z}
	return node


func _update_eyes(delta: float, now: float, focus: Vector2, engaged: float) -> void:
	if now >= _next_blink:
		_blink_start = now
		_blink_count += 1
		var variation := sin(float(_blink_count) * 1.87 + _personality * 2.3)
		_next_blink = now + 3.55 + variation * 1.13
	var blink_time := now - _blink_start
	var blink := 0.0
	if _blink_start >= 0.0 and blink_time <= 0.181:
		blink = smoothstep(0.0, 0.063, blink_time) * (1.0 - smoothstep(0.087, 0.181, blink_time))
	# Rest on one point for a moment, then make a tiny shared eye movement.
	# Use different deterministic rhythms so both pupils never move in sync.
	if now >= _next_glance:
		_glance = Vector2(sin(now * 7.83 + _personality), cos(now * 4.64 + _personality)) * 0.00064
		_next_glance = now + 0.70 + sin(now * 3.2 + _personality) * 0.24
	var target := (focus + _glance * (1.0 - engaged * 0.75)).clamp(
		Vector2(-0.0055, -0.0028), Vector2(0.0055, 0.0028))
	_gaze = _gaze.lerp(target, 1.0 - exp(-34.0 * delta))
	_expression = lerpf(_expression, engaged, 1.0 - exp(-8.0 * delta))

	for i in range(2):
		var line := _closed_eyes[i]
		if line != null:
			line.visible = blink >= 0.68
		var lid := _lids[i]
		if lid != null:
			var start: Vector3 = _rest[lid]["position"]
			lid.position = start + Vector3.UP * (_expression * 0.0015 - blink * 0.008)
		var eye := _eyes[i]
		if eye != null:
			var scale_at_rest: Vector3 = _rest[eye]["scale"]
			eye.scale = scale_at_rest * Vector3(1, lerpf(1.0 + _expression * 0.042, 0.018, blink), 1)
			eye.visible = blink < (0.68 if line != null else 0.982)
		var pupil := _pupils[i]
		if pupil != null:
			var start: Vector3 = _rest[pupil]["position"]
			pupil.position = start + Vector3(_gaze.x, _gaze.y, 0.0)
		var brow := _brows[i]
		if brow != null:
			var start: Vector3 = _rest[brow]["position"]
			var lift := _expression * (0.0065 if i == int(_personality) else 0.0042)
			brow.rotation.z = float(_rest[brow]["roll"]) + (0.066 if i == 0 else -0.066) * _expression
			brow.position = start + Vector3.UP * (lift - blink * 0.0015)


func _update_mouth(delta: float) -> void:
	if _mouth_open == null:
		return
	var shape := _sample_speech()
	var speed := 28.0 if shape.x > _mouth else 16.0
	_mouth = lerpf(_mouth, shape.x, 1.0 - exp(-speed * delta))
	_mouth_width = lerpf(_mouth_width, shape.y, 1.0 - exp(-17.0 * delta))

	var base: Vector3 = _rest[_mouth_open]["scale"]
	_mouth_open.scale = base * Vector3(lerpf(0.75, 1.20, _mouth_width), lerpf(1.0, 5.2, _mouth), 1.0)
	# Hysteresis stops the smile flashing between neighbouring syllables.
	_mouth_open.visible = _mouth > (0.064 if _mouth_open.visible else 0.105)
	if _mouth_smile != null:
		var smile: Vector3 = _rest[_mouth_smile]["scale"]
		_mouth_smile.scale = smile * Vector3(1.0 + _expression * 0.095, 0.82 + _expression * 0.27, 1.0)
		_mouth_smile.visible = not _mouth_open.visible


func _sample_speech() -> Vector2:
	if not is_instance_valid(_playback) or not _playback.playing:
		return Vector2.ZERO

	# Use the samples already going to the speakers. Pauses and muted text stay quiet.
	var samples: PackedByteArray = _samples
	var rate: int = _rate
	var channels: int = _channels
	var position: float = _playback.get_playback_position() + AudioServer.get_time_since_last_mix() - _latency
	if _live_speech != null:
		samples = _live_speech.pcm
		rate = _live_speech.rate
		channels = 1
		position = _live_speech.sample_position()
	if position < 0.0 or samples.is_empty():
		return Vector2.ZERO
	var center := int(position * rate)
	var frame_bytes := 2 * channels
	var start := maxi(0, center - int(rate * 0.007))
	var end := mini(floori(float(samples.size()) / frame_bytes), center + int(rate * 0.010))
	var energy: float = 0.0
	var change: float = 0.0
	var previous: float = 0.0
	var count: int = 0
	for frame in range(start, end, 4):
		var offset := frame * frame_bytes
		var sample := float(samples.decode_s16(offset)) / 32768.0
		if channels == 2:
			sample = (sample + float(samples.decode_s16(offset + 2)) / 32768.0) * 0.5
		energy += sample * sample
		change += absf(sample - previous)
		previous = sample
		count += 1
	if count == 0:
		return Vector2.ZERO
	var rms := sqrt(energy / count)
	var opening := clampf((rms - 0.015) * 5.5, 0.0, 1.0)
	var spreading := clampf(change / (float(count) * maxf(rms, 0.02)), 0.0, 1.0)
	return Vector2(opening, spreading)
