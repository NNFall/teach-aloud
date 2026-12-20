extends RefCounted

var _eyes: Array[Node3D] = []
var _pupils: Array[Node3D] = []
var _brows: Array[Node3D] = []
var _rest: Dictionary = {}
var _mouth_open: Node3D
var _mouth_smile: Node3D
var _next_blink: float = 2.0
var _blink_start: float = -1.0
var _blink_count: int = 0
var _personality: float = 0.0
var _gaze := Vector2.ZERO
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
	_update_eyes(delta, now, focus, engaged)
	_update_mouth(delta)


func _find(model: Node3D, tag: String) -> Node3D:
	var node := model.find_child(tag, true, false) as Node3D
	if node != null:
		_rest[node] = {"scale": node.scale, "position": node.position}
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
	var idle := Vector2(sin(now * 1.63 + _personality), cos(now * 1.24 + _personality)) * 0.00042
	_gaze = _gaze.lerp(focus + idle, 1.0 - exp(-19.0 * delta))
	_expression = lerpf(_expression, engaged, 1.0 - exp(-8.0 * delta))

	for i in range(2):
		var eye := _eyes[i]
		if eye != null:
			var scale_at_rest: Vector3 = _rest[eye]["scale"]
			eye.scale = scale_at_rest * Vector3(1, lerpf(1.0, 0.018, blink), 1)
			eye.visible = blink < 0.982
		var pupil := _pupils[i]
		if pupil != null:
			var start: Vector3 = _rest[pupil]["position"]
			pupil.position = start + Vector3(_gaze.x, _gaze.y, 0.0)
		var brow := _brows[i]
		if brow != null:
			var start: Vector3 = _rest[brow]["position"]
			var lift := _expression * (0.0058 if i == 0 else 0.0040)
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
	_mouth_open.visible = _mouth > 0.10
	if _mouth_smile != null:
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
