extends SceneTree

const RATE := 24000
var failures := 0
var turns: Array[String] = []
var starts: Array[String] = []
var errors: Array[String] = []


class BeginProbe extends "res://scripts/live_voice.gd":
	var ready := false
	var messages: Array[Dictionary] = []

	func is_ready() -> bool:
		return ready

	func send(event: Dictionary) -> bool:
		messages.append(event.duplicate())
		return true


func _test_speech_settings() -> void:
	var voice: Node = load("res://scripts/voice.gd").new()
	var channel := BeginProbe.new()
	voice.connected = true
	voice._live = channel
	voice.set_next_speech_settings("max", 0.85)
	voice.begin_recording()
	_check(channel.messages.is_empty(), "speech settings do not cause any request before ready")
	channel.ready = true
	voice._try_live_recording()
	_check(channel.messages == [{"type": "begin", "actor": "max", "speed": 0.85}], "late begin sends just the selected voice and speed")
	voice.cancel_recording()
	voice.begin_recording()
	_check(channel.messages.back() == {"type": "begin"}, "a new recording does not inherit old settings")
	voice.cancel_recording()
	voice.set_next_speech_settings("leo", 1.0)
	voice.begin_recording()
	_check(channel.messages.back() == {"type": "begin", "actor": "leo", "speed": 1.0}, "a ready channel sends the next pupil's settings")
	voice.cancel_recording()
	for pair: Array in [["", 1.0], ["other", 0.8], ["leo", 1.51], ["leo", NAN]]:
		voice.set_next_speech_settings(pair[0], pair[1])
		voice.begin_recording()
		_check(channel.messages.back() == {"type": "begin"}, "disabled or invalid settings keep the old begin payload")
		voice.cancel_recording()
	voice.begin_recording()
	var sent := channel.messages.size()
	voice._live_hold_deadline = Time.get_ticks_msec() - 1
	voice._try_live_recording()
	voice._try_live_recording()
	_check(voice.recording and channel.messages.size() == sent + 1 and channel.messages.back() == {"type": "cancel"}, "a stalled capture cannot keep or reopen the server slot after the hold deadline")
	voice.cancel_recording()
	voice.shutdown()
	voice.free()


func _initialize() -> void:
	call_deferred("_run")


func _test_countdown() -> void:
	var voice: Node = load("res://scripts/voice.gd").new()
	voice.connected = true
	_check(voice.record_remaining() == -1, "idle recording has no countdown")
	voice.begin_recording()
	_check(voice.record_remaining() == 30, "recording starts with thirty seconds")
	voice.feed_recording_pcm16(_tone(RATE - 1))
	_check(voice.record_remaining() == 30, "a partial first second rounds up")
	voice.feed_recording_pcm16(_tone(1))
	_check(voice.record_remaining() == 29, "one second of captured samples advances the countdown")
	voice.feed_recording_pcm16(_tone(29 * RATE - 1))
	_check(voice.record_remaining() == 1, "the last sample still belongs to the final second")
	voice.feed_recording_pcm16(_tone(1))
	_check(voice.record_remaining() == 0 and voice.recording, "exactly 30 seconds are valid and await release")
	voice.cancel_recording()
	_check(voice.record_remaining() == -1, "cancellation clears the countdown")
	var messages: Array[String] = []
	voice.failed.connect(func(kind: String, message: String) -> void: messages.append(kind + " " + message))
	for rate: int in [44100, 48000]:
		voice._begin_pcm_stream("space", rate)
		voice._recorded_frames = 30 * rate - 1
		voice._accept_capture(PackedVector2Array([Vector2(0.6, 0.6), Vector2(0.004, 0.004)]))
		_check(voice.recording and voice.record_remaining() == 0, "capture at %d Hz tolerates room noise past the edge" % rate)
		voice._accept_capture(PackedVector2Array([Vector2(-0.2, -0.2)]))
		_check(not voice.recording and voice.record_remaining() == -1 and messages.back().begins_with("mic Запись длиннее 30 секунд"), "audible capture past the edge cancels at %d Hz" % rate)
	_check(messages.size() == 2, "one microphone notice per overflow and no turn failure")
	voice.shutdown()
	voice.free()


func _check(condition: bool, message: String) -> void:
	print(("PASS " if condition else "FAIL ") + message)
	if not condition:
		failures += 1


func _until(predicate: Callable) -> bool:
	var deadline := Time.get_ticks_msec() + 4000
	while not predicate.call() and Time.get_ticks_msec() < deadline:
		await create_timer(0.01).timeout
	return predicate.call()


func _tone(samples: int) -> PackedByteArray:
	var pcm := PackedByteArray()
	pcm.resize(samples * 2)
	for i in samples:
		pcm.encode_s16(i * 2, (i % 31003) + 1)
	return pcm


# Reuse the loopback fixture. No microphone, provider or saved connection.
func _run() -> void:
	_test_speech_settings()
	_test_countdown()
	var fixture: Script = load(get_script().resource_path.get_base_dir().path_join("live_voice.gd"))
	if fixture == null:
		quit(1)
		return
	var server: Node = fixture.MockServer.new()
	if server.listener.listen(0, "127.0.0.1") != OK:
		quit(1)
		return
	root.add_child(server)
	OS.set_environment("TEACH_ALOUD_SERVER_URL", "http://127.0.0.1:%d/gateway" % server.listener.get_local_port())
	OS.set_environment("TEACH_ALOUD_SESSION_TOKEN", fixture.TOKEN)
	var voice: Node = load("res://scripts/voice.gd").new()
	root.add_child(voice)
	voice.turn_received.connect(func(data: Dictionary) -> void: turns.append(data.transcript))
	voice.speech_started.connect(func(actor: String) -> void: starts.append(actor))
	voice.failed.connect(func(kind: String, _message: String) -> void: errors.append(kind))
	voice.setup()
	if not await _until(func() -> bool: return voice.connected):
		_check(false, "loopback health")
	else:
		await _test_startup(voice, server)
	voice.shutdown()
	server.listener.stop()
	print("QA_RESULT failures=%d" % failures)
	quit(failures)


func _test_startup(voice: Node, server: Node) -> void:
	var long_pcm := _tone(30 * RATE)
	var limit := long_pcm
	var tail := _tone(12347)
	_check(voice.begin_recording() and not voice.is_live_ready(), "recording starts before WebSocket readiness")
	voice.feed_recording_pcm16(long_pcm)
	server.advertise_live = true
	voice._request_health()
	if not await _until(func() -> bool: return server.received_pcm.size() > 0):
		_check(false, "late ready begins uploading the buffered recording before release")
		return
	_check(server.begins == 1 and server.commits.is_empty() and server.received_pcm.size() < limit.size(), "late ready streams bounded bursts without early commit")
	voice.end_recording({"marker": 1})
	_check(voice.busy and not voice.recording and voice._live_upload, "release waits for the remaining backlog")
	voice.cancel_recording()
	_check(voice._live_upload and voice._voice_release_ms > 0, "a late button cancellation cannot strand an already submitted turn")
	_check(await _until(func() -> bool: return turns == ["wss"]), "backlog finishes using the authenticated socket")
	_check(server.received_pcm == limit and server.packet_sizes.max() <= 3840 and server.commits == [{"marker": 1.0}] and server.http_turns.is_empty(), "the 30-second limit, bytes and context are preserved exactly once")

	server.response_pcm = _tone(480)
	voice.speak("leo", "Okay.", 0.8)
	_check(await _until(func() -> bool: return voice._voice_first_pcm_ms > 0), "the first short packet is timed before prebuffer completion")
	_check(starts.is_empty(), "a 20 ms packet does not start playback")
	await create_timer(0.06).timeout
	server.send({"type": "audio", "delta": Marshalls.raw_to_base64(_tone(3600))})
	server.send({"type": "done"})
	_check(await _until(func() -> bool: return starts == ["leo"]), "later audio starts the player once")
	var stats: Dictionary = voice.last_voice_latency
	if stats.is_empty():
		_check(false, "latency metrics are available at playback")
		return
	_check(stats.turn_transport == "wss" and stats.speech_transport == "wss" and stats.release_to_turn_ms <= stats.release_to_first_pcm_ms and stats.release_to_first_pcm_ms < stats.release_to_speech_started_ms and stats.release_to_speech_started_ms <= stats.release_to_output_estimate_ms, "first PCM, playback and estimated output are ordered")
	_check(await _until(func() -> bool: return not voice.busy), "completed stream drains")
	_check(voice.replay_last() and voice.last_voice_latency == stats, "manual replay does not overwrite the measurement")

	voice.begin_recording()
	voice.feed_recording_pcm16(long_pcm)
	voice.cancel_recording()
	voice.begin_recording()
	voice.feed_recording_pcm16(tail)
	voice.end_recording({"marker": 2})
	_check(await _until(func() -> bool: return turns.size() == 2), "an immediate restart after cancellation succeeds")
	_check(server.received_pcm == tail and server.cancels == 1 and server.begins == 3 and server.commits.size() == 2, "cancellation cannot leak earlier queued samples into a short turn")

	voice.speak("max", "Okay.")
	_check(await _until(func() -> bool: return voice._voice_first_pcm_ms > 0), "interruption fixture reaches prebuffer")
	_check(voice.begin_recording() and voice._voice_first_pcm_ms == 0 and voice._voice_turn_ms == 0, "interruption clears the old measurement")
	voice.feed_recording_pcm16(tail.slice(0, 11002))
	voice._live_retry_at = 0
	_check(await _until(func() -> bool: return server.begins == 4), "a new ready event can take over during the next recording")
	voice.feed_recording_pcm16(tail.slice(11002))
	voice.end_recording({"marker": 3})
	_check(await _until(func() -> bool: return turns.size() == 3) and server.received_pcm == tail, "late streaming joins pre-ready and subsequent PCM at an unaligned packet boundary")
	_check(starts == ["leo", "leo"] and voice.last_voice_latency == stats, "the interrupted answer never starts or publishes stale timing")

	voice.begin_recording()
	voice.feed_recording_pcm16(long_pcm)
	voice.end_recording({"marker": 4})
	server.drop()
	_check(await _until(func() -> bool: return turns.size() == 4), "a dropped socket during backlog drain recovers over HTTP")
	var wav := Marshalls.base64_to_raw(str(server.http_turns.back().audio)) if not server.http_turns.is_empty() else PackedByteArray()
	_check(server.http_turns.size() == 1 and wav.slice(44) == limit and server.http_turns.back().context.marker == 4 and server.commits.size() == 3, "recovery delivers one complete WAV and no partial commit")
	voice._live_retry_at = 0
	_check(await _until(func() -> bool: return voice.is_live_ready()), "the next recording reconnects after fallback")
	voice.begin_recording()
	voice.feed_recording_pcm16(long_pcm)
	voice.end_recording({"marker": 5})
	voice.cancel_service_requests()
	_check(not voice.busy and not voice._live_upload and voice._live_turn_pcm.is_empty() and voice._voice_release_ms == 0, "service cancellation during backlog drain releases audio and timing")
	voice._live_retry_at = 0
	voice.begin_recording()
	voice.feed_recording_pcm16(tail)
	_check(await _until(func() -> bool: return voice._live_upload), "ready can join a recording immediately after service cancellation")
	voice.end_recording({"marker": 6})
	_check(await _until(func() -> bool: return turns.size() == 5) and server.commits.size() == 4 and server.commits.back().marker == 6 and server.received_pcm == tail and server.http_turns.size() == 1, "the cancelled backlog does not leak into the next turn or HTTP")
	_check(errors.is_empty(), "no spurious failures")
	await _test_overflow(voice, server, limit)


func _test_overflow(voice: Node, server: Node, limit: PackedByteArray) -> void:
	var commits: int = server.commits.size()
	var posts: int = server.http_turns.size()
	var cancels: int = server.cancels
	var heard: int = turns.size()
	var loud := PackedByteArray([0, 32])
	var quiet := PackedByteArray()
	quiet.resize(RATE * 2)
	quiet.encode_s16(0, -180)
	voice.begin_recording()
	voice.feed_recording_pcm16(limit)
	voice.feed_recording_pcm16(loud)
	voice.end_recording({})
	_check(await _until(func() -> bool: return server.cancels == cancels + 1), "audible overrun cancels the uncommitted remote recording")
	_check(not voice.recording and not voice.busy and errors == ["mic"] and server.commits.size() == commits and server.http_turns.size() == posts, "release after cancellation sends no partial turn")
	voice.begin_recording()
	voice.feed_recording_pcm16(limit)
	voice.feed_recording_pcm16(quiet)
	_check(await _until(func() -> bool: return server.cancels == cancels + 2), "a held pause releases the server slot without committing")
	_check(voice.recording and voice.record_remaining() == 0 and not voice._live_upload and voice._recorded_pcm == limit, "a long quiet hold keeps valid samples locally")
	voice.feed_recording_pcm16(loud)
	voice.end_recording({})
	_check(errors == ["mic", "mic"] and server.http_turns.size() == posts and turns.size() == heard, "speech resuming after the grace period still cancels the truncated command")
	var short_phrase := _tone(RATE)
	short_phrase.resize(30 * RATE * 2)
	voice.begin_recording()
	voice.feed_recording_pcm16(short_phrase)
	voice.feed_recording_pcm16(quiet)
	voice.feed_recording_pcm16(quiet)
	_check(await _until(func() -> bool: return server.cancels == cancels + 3), "repeated silence causes a single cancellation")
	voice.end_recording({"marker": 7})
	_check(await _until(func() -> bool: return turns.size() == heard + 1), "release after a long pause submits the complete short phrase")
	var wav := Marshalls.base64_to_raw(str(server.http_turns.back().audio))
	_check(wav.slice(44) == short_phrase and server.http_turns.size() == posts + 1 and server.commits.size() == commits and errors == ["mic", "mic"], "the retained phrase is sent once with no clipped continuation")
	voice._retire_live()
	voice.begin_recording()
	var excess := limit.duplicate()
	excess.append_array(loud)
	voice.feed_recording_pcm16(excess)
	voice.end_recording({})
	await create_timer(0.08).timeout
	_check(errors == ["mic", "mic", "mic"] and server.http_turns.size() == posts + 1 and not voice.busy, "single-chunk overflow is never sent on HTTP")
	voice._begin_pcm_stream("space", 48000)
	voice._capture_discarded = voice._capture.get_discarded_frames() - 1
	voice.finish_recording({})
	_check(errors == ["mic", "mic", "mic", "mic"] and not voice.recording and not voice.busy, "a capture overrun at release cancels once without submitting incomplete audio")
