extends SceneTree

const RATE: int = 24000

class MockServer extends Node:

	var listener: TCPServer = TCPServer.new()
	var readers: Array[Dictionary] = []
	var speech_peer: StreamPeerTCP
	var token: String = "fixture-token"
	var requests: Array[Dictionary] = []
	var attempts: Dictionary = {}
	var turns: int = 0
	var followed_redirect: bool = false
	var tail_sent: bool = false
	var initial_pcm: PackedByteArray
	var tail_pcm: PackedByteArray


	func _process(_delta: float) -> void:
		while listener.is_connection_available():
			readers.append({"peer": listener.take_connection(), "bytes": PackedByteArray()})
		for index: int in range(readers.size() - 1, -1, -1):
			var reader: Dictionary = readers[index]
			var peer: StreamPeerTCP = reader["peer"]
			peer.poll()
			if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
				readers.remove_at(index)
				continue
			var available: int = peer.get_available_bytes()
			if available > 0:
				var received: Array = peer.get_data(available)
				if received[0] == OK and _read_request(reader, received[1]):
					readers.remove_at(index)


	func _read_request(reader: Dictionary, data: PackedByteArray) -> bool:
		var all: PackedByteArray = reader["bytes"]
		all.append_array(data)
		reader["bytes"] = all
		var text: String = all.get_string_from_utf8()
		var end: int = text.find("\r\n\r\n")
		if end < 0:
			return false

		var header: String = text.left(end)
		var headers: PackedStringArray = header.split("\r\n")
		var path: String = headers[0].get_slice(" ", 1)
		var length: int = 0
		var authorized: bool = false
		for line: String in headers:
			if line.to_lower().begins_with("content-length:"):
				length = int(line.get_slice(":", 1).strip_edges())
			if line.to_lower().begins_with("x-leo-token:"):
				authorized = line.get_slice(":", 1).strip_edges() == token
		if all.size() < end + 4 + length:
			return false

		var peer: StreamPeerTCP = reader["peer"]
		if path == "/redirect-target":
			followed_redirect = true
		if not authorized:
			_json(peer, 401, {"ok": false})
			return true
		match path:
			"/gateway/health":
				_json(peer, 200, {"ok": true, "source": "cloud", "mode": "cloud", "has_key": true, "speech_stream": true})
			"/gateway/speak":
				var payload: Dictionary = JSON.parse_string(text.substr(end + 4))
				_speak(peer, payload)
			"/gateway/turn":
				turns += 1
				_json(peer, 200, {"ok": true, "source": "cloud", "actions": [], "speech": ""})
			_:
				_json(peer, 404, {"ok": false})
		return true


	func _speak(peer: StreamPeerTCP, payload: Dictionary) -> void:
		requests.append(payload)
		var phrase: String = payload["text"]
		var attempt: int = int(attempts.get(phrase, 0)) + 1
		attempts[phrase] = attempt
		if (phrase == "conflict" and attempt == 1) or phrase == "cancel retry":
			_json(peer, 409, {"ok": false, "error": "Service is busy"})
		elif (phrase == "temporary" and attempt == 1) or phrase == "always temporary":
			_json(peer, 503, {"ok": false, "blocked": false, "error": "Try again"})
		elif phrase == "network" and attempt == 1:
			peer.disconnect_from_host()
		elif phrase == "502" or phrase == "504":
			_json(peer, int(phrase), {"ok": false, "error": "Upstream failure"})
		elif phrase == "access":
			_json(peer, 503, {"ok": false, "blocked": true, "error": "Access denied"})
		elif phrase == "redirect":
			var url: String = "http://127.0.0.1:%d/redirect-target" % listener.get_local_port()
			_json(peer, 302, {"ok": false}, "Location: " + url + "\r\n")
		else:
			tail_sent = false
			peer.put_data("HTTP/1.1 200 OK\r\nContent-Type: application/x-ndjson; charset=utf-8\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n".to_ascii_buffer())
			speech_peer = peer
			var origin: String = "local" if phrase == "bad source" else "cloud"
			_chunk(peer, _line({"type": "start", "source": origin, "rate": RATE}))
			var first: PackedByteArray = _audio_line(initial_pcm)
			var half: int = first.size() >> 1
			_chunk(peer, first.slice(0, half))
			_chunk(peer, first.slice(half))
			if phrase in ["network", "temporary", "conflict"]:
				complete()


	func _json(peer: StreamPeerTCP, code: int, data: Dictionary, extra_header: String = "") -> void:
		var payload: PackedByteArray = JSON.stringify(data).to_utf8_buffer()
		var header: String = "HTTP/1.1 %d Response\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n%s\r\n" % [code, payload.size(), extra_header]
		peer.put_data(header.to_utf8_buffer())
		peer.put_data(payload)
		peer.disconnect_from_host()


	func _line(data: Dictionary) -> PackedByteArray:
		return (JSON.stringify(data) + "\n").to_utf8_buffer()


	func _audio_line(pcm: PackedByteArray) -> PackedByteArray:
		return _line({"type": "audio", "delta": Marshalls.raw_to_base64(pcm)})


	func _chunk(peer: StreamPeerTCP, data: PackedByteArray) -> void:
		peer.put_data(("%x\r\n" % data.size()).to_ascii_buffer())
		peer.put_data(data)
		peer.put_data("\r\n".to_ascii_buffer())


	func complete(as_error: bool = false) -> void:
		if speech_peer == null:
			return
		var peer: StreamPeerTCP = speech_peer
		speech_peer = null
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			return
		if as_error:
			_chunk(peer, _line({"type": "error", "error": "Upstream failed during synthesis"}))
		else:
			_chunk(peer, _audio_line(tail_pcm))
			_chunk(peer, _line({"type": "done"}))
		peer.put_data("0\r\n\r\n".to_ascii_buffer())
		peer.disconnect_from_host()
		tail_sent = true


var failures: int = 0
var speech_events: Array[String] = []
var error_kinds: Array[String] = []
var retries: Array[int] = []
var turns_received: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	print(("PASS " if condition else "FAIL ") + message)
	if not condition:
		failures += 1


func _wait_until(predicate: Callable, seconds: float = 3.0) -> bool:
	var deadline: int = Time.get_ticks_msec() + int(seconds * 1000)
	while Time.get_ticks_msec() < deadline:
		if predicate.call():
			return true
		await create_timer(0.01).timeout
	return predicate.call()


func _tone(samples: int, frequency: float) -> PackedByteArray:
	var pcm: PackedByteArray = PackedByteArray()
	pcm.resize(samples * 2)
	for index: int in samples:
		pcm.encode_s16(index * 2, int(8000.0 * sin(TAU * frequency * index / RATE)))
	return pcm


func _voice() -> Node:
	var voice: Node = load("res://scripts/voice.gd").new()
	root.add_child(voice)
	voice.speech_started.connect(func(actor: String) -> void: speech_events.append("start:" + actor))
	voice.speech_ended.connect(func(actor: String) -> void: speech_events.append("end:" + actor))
	voice.failed.connect(func(kind: String, _message: String) -> void: error_kinds.append(kind))
	voice.retrying.connect(func(kind: String, attempt: int) -> void: retries.append(attempt if kind == "speak" else -1))
	voice.turn_received.connect(func(_data: Dictionary) -> void: turns_received += 1)
	voice.setup()
	return voice


func _run() -> void:
	var stream = preload("res://scripts/speech_stream.gd")
	var standard: Dictionary = stream._endpoint("https://voice.example.org/class")
	_check(standard.host == "voice.example.org" and standard.port == 443 and standard.path == "/class/speak" and standard.tls, "default HTTPS port and reverse-proxy prefix")
	_check(stream._endpoint("http://127.0.0.1").port == 80, "default loopback HTTP port")
	_check(stream._endpoint("https://[::1]:8443").port == 8443 and stream._endpoint("https://[::1]").host == "::1", "IPv6 with and without a port")
	var service: MockServer = MockServer.new()
	root.add_child(service)
	if service.listener.listen(0, "127.0.0.1") != OK:
		printerr("Could not start loopback server")
		quit(2)
		return
	service.initial_pcm = _tone(3600, 330.0)
	service.tail_pcm = _tone(2400, 495.0)
	OS.set_environment("TEACH_ALOUD_SERVER_URL", "http://127.0.0.1:%d/gateway" % service.listener.get_local_port())
	OS.set_environment("TEACH_ALOUD_SESSION_TOKEN", service.token)

	var voice: Node = _voice()
	_check(await _wait_until(func() -> bool: return voice.connected), "health enables the streaming path on an authenticated origin")
	voice.speak("leo", "first", 0.95)
	_check(await _wait_until(func() -> bool: return voice.playing_speech()), "first PCM starts dechunking into a live Godot generator")
	_check(await _wait_until(func() -> bool: return voice._speech_player.get_playback_position() > 0.03), "the audio mixer consumes frames before the server sends the tail")
	var face: RefCounted = load("res://scripts/pupil_face.gd").new()
	face.set_speech(voice.speech_player("leo"))
	_check(voice.speech_player("max") == null and await _wait_until(func() -> bool: return face._sample_speech().x > 0.02), "the active student's mouth is driven by the live audio samples")
	_check(not service.tail_sent and voice.last_spoken_actor().is_empty(), "the server has not finished and replay is not cached yet")
	_check(not service.requests.is_empty() and service.requests[0].get("stream") == true and is_equal_approx(float(service.requests[0]["speed"]), 0.95), "stream request preserves the configured 0.95 tempo")
	service.complete()
	_check(await _wait_until(func() -> bool: return voice.last_spoken_actor() == "leo"), "the spoken line becomes replayable after the generator drains")
	var replay: AudioStreamWAV = voice._last_spoken_audio
	_check(replay != null and replay.mix_rate == RATE and replay.data == service.initial_pcm + service.tail_pcm, "replay caches the exact merged PCM in a mono WAV")
	_check(voice.replay_last() and voice.is_replay(), "replaying starts the cached line through the original speaker")
	face.set_speech(voice.speech_player("leo"))
	_check(await _wait_until(func() -> bool: return face._sample_speech().x > 0.02), "the original WAV replay still drives mouth animation")
	_check(await _wait_until(func() -> bool: return speech_events.count("end:leo") == 2), "live speech and replay each emit a start and an end")
	_check(service.requests.size() == 1 and speech_events.count("start:leo") == 2 and service.turns == 0, "replay does not submit synthesis or actions")

	voice.speak("max", "cancelled")
	_check(await _wait_until(func() -> bool: return voice.playing_speech()), "second student starts a streaming line")
	voice.send_text("interrupt the line", {})
	_check(await _wait_until(func() -> bool: return turns_received == 1), "interrupting speech delivers exactly one requested turn")
	service.complete()
	await create_timer(0.15).timeout
	_check(speech_events.count("start:max") == 1 and speech_events.count("end:max") == 1 and service.turns == 1, "late PCM cannot continue an interrupted line or duplicate the turn")
	_check(voice._last_spoken_audio == replay and voice.last_spoken_actor() == "leo", "interrupted audio cannot overwrite the original replay")
	_check(is_equal_approx(float(service.requests[1]["speed"]), 1.0), "default speed reaches the server as 1.0")

	voice.speak("max", "partial failure")
	_check(await _wait_until(func() -> bool: return voice.playing_speech()), "partial failure scenario reaches actual playback")
	service.complete(true)
	_check(await _wait_until(func() -> bool: return not voice.busy), "an in-stream error ends playback")
	await create_timer(0.45).timeout
	_check(retries.is_empty() and service.attempts.get("partial failure") == 1 and voice._last_spoken_audio == replay, "an in-stream error leaves no replay and triggers no retry")

	voice.speak("max", "cut during playback")
	_check(await _wait_until(func() -> bool: return voice.playing_speech()), "transport-cut scenario reaches actual playback")
	service.speech_peer.disconnect_from_host()
	_check(await _wait_until(func() -> bool: return not voice.busy), "truncated HTTP response ends playback")
	await create_timer(0.45).timeout
	_check(retries.is_empty() and service.attempts.get("cut during playback") == 1 and voice._last_spoken_audio == replay, "network failure after playback cannot retry or replace the replay")

	for phrase: String in ["network", "temporary", "conflict"]:
		var retry_count: int = retries.size()
		var start_count: int = speech_events.count("start:leo")
		voice.speak("leo", phrase, 2.0)
		_check(await _wait_until(func() -> bool: return speech_events.count("start:leo") > start_count), "playback recovers from " + phrase + " before sound")
		_check(await _wait_until(func() -> bool: return not voice.busy), "recovered playback drains for " + phrase)
		_check(retries.size() == retry_count + 1 and retries[-1] == 1 and service.attempts.get(phrase) == 2, "one retry signal and one repeated request for " + phrase)
		_check(is_equal_approx(float(service.requests[-1]["speed"]), 1.5), "retry keeps the upper speed limit")

	var old_errors: int = error_kinds.size()
	var old_retries: int = retries.size()
	voice.speak("leo", "always temporary", 0.1)
	_check(await _wait_until(func() -> bool: return error_kinds.size() > old_errors and voice.connected), "persistent 503 fails after a health recheck")
	_check(retries.size() == old_retries + 1 and service.attempts.get("always temporary") == 2, "persistent failure exhausts the single retry")
	_check(is_equal_approx(float(service.requests[-1]["speed"]), 0.25), "speed lower bound reaches the server")

	for phrase: String in ["502", "504"]:
		old_errors = error_kinds.size()
		old_retries = retries.size()
		voice.speak("leo", phrase)
		_check(await _wait_until(func() -> bool: return error_kinds.size() > old_errors and voice.connected), "upstream failure reported for " + phrase)
		_check(retries.size() == old_retries and service.attempts.get(phrase) == 1, "upstream status is not retried by the client: " + phrase)

	old_retries = retries.size()
	voice.speak("leo", "cancel retry")
	_check(await _wait_until(func() -> bool: return retries.size() > old_retries), "temporary failure schedules a retry")
	voice.stop_audio()
	await create_timer(0.45).timeout
	_check(service.attempts.get("cancel retry") == 1 and not voice.busy, "cancellation prevents the scheduled request")

	old_retries = retries.size()
	voice.speak("leo", "access")
	_check(await _wait_until(func() -> bool: return voice._blocked), "access denial blocks the streaming transport")
	_check(retries.size() == old_retries and service.attempts.get("access") == 1, "blocked 503 cannot trigger a retry")
	voice.shutdown()
	voice.queue_free()

	voice = _voice()
	_check(await _wait_until(func() -> bool: return voice.connected), "new client has an independent handshake for redirect testing")
	voice.speak("leo", "redirect")
	_check(await _wait_until(func() -> bool: return voice._blocked), "streaming origin rejects redirects")
	_check(not service.followed_redirect and service.attempts.get("redirect") == 1, "no token or retry reaches the redirect target")
	voice.shutdown()
	voice.queue_free()

	voice = _voice()
	_check(await _wait_until(func() -> bool: return voice.connected), "new client has an independent handshake for source testing")
	voice.speak("leo", "bad source")
	_check(await _wait_until(func() -> bool: return voice._blocked) and not voice.playing_speech(), "stream playback requires cloud provenance")
	voice.shutdown()
	voice.queue_free()

	voice = _voice()
	_check(await _wait_until(func() -> bool: return voice.connected), "new client has an independent handshake for shutdown testing")
	voice.speak("leo", "quit mid-line")
	_check(await _wait_until(func() -> bool: return voice.playing_speech()), "shutdown scenario starts actual playback")
	var prior_endings: int = speech_events.count("end:leo")
	voice.shutdown()
	service.complete()
	await create_timer(0.15).timeout
	_check(not voice.busy and not voice.playing_speech() and voice.last_spoken_actor().is_empty() and speech_events.count("end:leo") == prior_endings + 1, "shutdown closes playback and late data cannot restore it")
	voice.queue_free()

	OS.unset_environment("TEACH_ALOUD_SERVER_URL")
	OS.unset_environment("TEACH_ALOUD_SESSION_TOKEN")
	service.listener.stop()
	print("QA_RESULT failures=", failures)
	quit(0 if failures == 0 else 1)
