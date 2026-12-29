extends SceneTree

const RATE := 24000
const TOKEN := "live-voice-fixture"


class MockServer extends Node:
	const WS_GUID := "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

	var listener := TCPServer.new()
	var readers: Array[Dictionary] = []
	var active: Dictionary = {}
	var advertise_live := false
	var authenticated_upgrades := 0
	var http_turns: Array[Dictionary] = []
	var http_speech := 0
	var begins := 0
	var cancels := 0
	var pings := 0
	var commits: Array[Dictionary] = []
	var spoken: Array[Dictionary] = []
	var packet_sizes: Array[int] = []
	var received_pcm := PackedByteArray()
	var response_pcm := PackedByteArray()
	var commit_mode := "answer"
	var redirect_upgrade := false
	var redirects_followed := 0

	func _process(_delta: float) -> void:
		while listener.is_connection_available():
			readers.append({"peer": listener.take_connection(), "buffer": PackedByteArray(), "live": false})
		for i in range(readers.size() - 1, -1, -1):
			var reader := readers[i]
			var peer: StreamPeerTCP = reader.peer
			peer.poll()
			if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
				readers.remove_at(i)
				continue
			var available := peer.get_available_bytes()
			if available == 0:
				continue
			var packet := peer.get_data(available)
			if packet[0] != OK:
				continue
			reader.buffer.append_array(packet[1])
			if reader.live:
				_read_frames(reader)
			else:
				_read_request(reader)

	func _read_request(reader: Dictionary) -> void:
		var bytes: PackedByteArray = reader.buffer
		var text := bytes.get_string_from_ascii()
		var end := text.find("\r\n\r\n")
		if end == -1:
			return
		var headers := text.left(end).split("\r\n")
		var path := headers[0].get_slice(" ", 1)
		var fields: Dictionary = {}
		for line in headers.slice(1):
			fields[line.get_slice(":", 0).to_lower()] = line.get_slice(":", 1).strip_edges()
		var length := int(fields.get("content-length", 0))
		if bytes.size() < end + 4 + length:
			return
		var peer: StreamPeerTCP = reader.peer
		if path == "/token-trap":
			redirects_followed += 1
		if fields.get("x-leo-token") != TOKEN:
			_json(peer, 401, {"ok": false})
			return
		match path:
			"/gateway/health":
				_json(peer, 200, {"ok": true, "source": "cloud", "mode": "cloud", "has_key": true, "live_voice": advertise_live})
			"/gateway/live":
				if redirect_upgrade:
					var location := "ws://127.0.0.1:%d/token-trap" % listener.get_local_port()
					peer.put_data(("HTTP/1.1 302 Found\r\nLocation: %s\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" % location).to_ascii_buffer())
					peer.disconnect_from_host()
					return
				var challenge := HashingContext.new()
				challenge.start(HashingContext.HASH_SHA1)
				challenge.update((str(fields.get("sec-websocket-key", "")) + WS_GUID).to_ascii_buffer())
				var accept := Marshalls.raw_to_base64(challenge.finish())
				peer.put_data(("HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Accept: %s\r\n\r\n" % accept).to_ascii_buffer())
				reader.buffer = bytes.slice(end + 4)
				reader.live = true
				active = reader
				authenticated_upgrades += 1
				send({"type": "ready", "rate": RATE})
			"/gateway/turn":
				var payload: Dictionary = JSON.parse_string(bytes.slice(end + 4).get_string_from_utf8())
				http_turns.append(payload)
				if payload.get("context", {}).get("reject", false):
					_json(peer, 409, {"ok": false, "error": "Service is busy"})
				else:
					_json(peer, 200, turn_result("http"))
			"/gateway/speak":
				http_speech += 1
				_json(peer, 500, {"ok": false})
			_:
				_json(peer, 404, {"ok": false})

	func _json(peer: StreamPeerTCP, code: int, data: Dictionary) -> void:
		var body := JSON.stringify(data).to_utf8_buffer()
		peer.put_data(("HTTP/1.1 %d Response\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % [code, body.size()]).to_ascii_buffer())
		peer.put_data(body)
		peer.disconnect_from_host()

	func _read_frames(reader: Dictionary) -> void:
		var bytes: PackedByteArray = reader.buffer
		while bytes.size() >= 6:
			var size := bytes[1] & 127
			var offset := 2
			if size == 126:
				size = (bytes[2] << 8) | bytes[3]
				offset = 4
			if bytes.size() < offset + 4 + size:
				break
			var kind := bytes[0] & 15
			var payload := bytes.slice(offset + 4, offset + 4 + size)
			for i in size:
				payload[i] ^= bytes[offset + i % 4]
			bytes = bytes.slice(offset + 4 + size)
			if kind == 8:
				(reader.peer as StreamPeerTCP).disconnect_from_host()
				break
			if kind == 2:
				packet_sizes.append(size)
				received_pcm.append_array(payload)
			elif kind == 1:
				_on_event(JSON.parse_string(payload.get_string_from_utf8()))
		reader.buffer = bytes

	func _on_event(event: Dictionary) -> void:
		match event.get("type"):
			"begin":
				begins += 1
				received_pcm = PackedByteArray()
			"ping":
				pings += 1
				send({"type": "pong"})
			"cancel":
				cancels += 1
			"commit":
				commits.append(event.context)
				match commit_mode:
					"answer":
						send({"type": "turn", "data": turn_result("wss")})
					"drop": drop()
					"blocked": send({"type": "error", "code": 429, "blocked": true, "error": "Denied"})
			"speak":
				spoken.append(event)
				send({"type": "start", "rate": RATE, "source": "cloud"})
				send({"type": "audio", "delta": Marshalls.raw_to_base64(response_pcm)})

	func send(event: Dictionary) -> void:
		if active.is_empty():
			return
		var peer: StreamPeerTCP = active.peer
		var payload := JSON.stringify(event).to_utf8_buffer()
		var frame := PackedByteArray([129, payload.size()]) if payload.size() < 126 else PackedByteArray([129, 126, payload.size() >> 8, payload.size() & 255])
		frame.append_array(payload)
		peer.put_data(frame)

	func drop() -> void:
		if not active.is_empty():
			(active.peer as StreamPeerTCP).disconnect_from_host()
			active = {}

	func turn_result(origin: String) -> Dictionary:
		return {"ok": true, "source": "cloud", "transcript": origin, "actions": [], "speech": "Okay."}


var failures := 0
var turns: Array[String] = []
var starts: Array[String] = []
var errors: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	print(("PASS " if condition else "FAIL ") + message)
	if not condition:
		failures += 1


func _until(predicate: Callable, seconds: float = 3.5) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000)
	while not predicate.call() and Time.get_ticks_msec() < deadline:
		await create_timer(0.01).timeout
	return predicate.call()


func _tone(samples: int) -> PackedByteArray:
	var pcm := PackedByteArray()
	pcm.resize(samples * 2)
	for i in samples:
		pcm.encode_s16(i * 2, int(8000.0 * sin(TAU * 330.0 * i / RATE)))
	return pcm


func _run() -> void:
	var server := MockServer.new()
	var pcm := _tone(7800)
	server.response_pcm = _tone(4800)
	if server.listener.listen(0, "127.0.0.1") != OK:
		quit(1)
		return
	root.add_child(server)
	OS.set_environment("TEACH_ALOUD_SERVER_URL", "http://127.0.0.1:%d/gateway" % server.listener.get_local_port())
	OS.set_environment("TEACH_ALOUD_SESSION_TOKEN", TOKEN)
	var voice: Node = load("res://scripts/voice.gd").new()
	root.add_child(voice)
	voice.turn_received.connect(func(data: Dictionary) -> void: turns.append(data.transcript))
	voice.speech_started.connect(func(actor: String) -> void: starts.append(actor))
	voice.failed.connect(func(kind: String, _message: String) -> void: errors.append(kind))
	for input_rate: int in [44100, 48000]:
		var capture := PackedVector2Array()
		capture.resize(int(input_rate * 0.25))
		capture.fill(Vector2(0.5, 0.5))
		voice._record_rate = input_rate
		voice._append_capture_pcm(capture.slice(0, 351))
		voice._append_capture_pcm(capture.slice(351))
		_check(voice._recorded_pcm.size() == RATE / 2 and voice._recorded_pcm.decode_s16(0) == 16384, "capture from %d Hz preserves duration and mono PCM across buffer boundaries" % input_rate)
		voice._clear_recording()
	voice.setup()
	_check(await _until(func() -> bool: return voice.connected), "fixture health is reachable")
	var full_recording := PackedByteArray()
	full_recording.resize(30 * RATE * 2 + 32)
	full_recording.encode_s16(0, 10000)
	voice.begin_recording()
	voice.feed_recording_pcm16(full_recording)
	voice.end_recording({})
	_check(await _until(func() -> bool: return turns == ["http"]) and server.authenticated_upgrades == 0, "legacy health keeps PCM on HTTP")
	var maximum_wav := Marshalls.base64_to_raw(str(server.http_turns.back().audio)) if not server.http_turns.is_empty() else PackedByteArray()
	_check(maximum_wav.size() == 44 + 30 * RATE * 2 and maximum_wav.decode_u32(40) == 30 * RATE * 2, "exactly 30 seconds are accepted and the excess is trimmed")

	server.advertise_live = true
	voice._request_health()
	if not await _until(func() -> bool: return voice.is_live_ready()):
		_check(false, "authenticated native WebSocket upgrade becomes ready")
		voice.shutdown()
		quit(1)
		return
	_check(server.authenticated_upgrades == 1, "reverse-proxy path and header reach the WebSocket server")
	voice._live._ping_at = Time.get_ticks_msec()
	_check(await _until(func() -> bool: return server.pings == 1 and voice._live._pong_deadline == 0), "keepalive ping receives a pong")
	_check(voice.begin_recording() and not voice._mic_player.playing, "synthetic PCM does not open the microphone")
	for offset in range(0, pcm.size(), 640):
		voice.feed_recording_pcm16(pcm.slice(offset, offset + 640))
	_check(await _until(func() -> bool: return server.received_pcm.size() >= 11520), "PCM reaches the server while the button is held")
	_check(starts.is_empty() and server.commits.is_empty() and turns.size() == 1, "nothing speaks or delivers a turn before release")
	voice.end_recording({"active_student": "leo"})
	_check(await _until(func() -> bool: return turns == ["http", "wss"]), "release commits one turn")
	_check(server.received_pcm == pcm and server.packet_sizes.max() <= 3840 and server.commits[0].active_student == "leo", "commit preserves PCM, packet size, and context")
	server.send({"type": "turn", "data": server.turn_result("duplicate")})
	voice.speak("leo", "Okay.", 0.8)
	_check(await _until(func() -> bool: return starts == ["leo"]), "same socket starts speech before the terminal event")
	server.send({"type": "done"})
	_check(await _until(func() -> bool: return voice.last_spoken_actor() == "leo"), "successful audio drains and becomes replayable")
	_check(server.http_speech == 0 and server.authenticated_upgrades == 1 and server.spoken.size() == 1 and turns.size() == 2, "no second request, connection, or action delivery")
	_check(not voice.play_cached_reply("max", "Okay.", 0.8) and not voice.play_cached_reply("leo", "Okay", 0.8) and not voice.play_cached_reply("leo", "Okay.", 0.95), "cache requires the same actor, text, and tempo")
	_check(voice.play_cached_reply("leo", "Okay.", 0.8) and not voice.is_replay(), "the matching cached reply plays as a normal reply")
	_check(await _until(func() -> bool: return not voice.playing_speech()) and starts == ["leo", "leo"] and server.spoken.size() == 1 and server.http_speech == 0, "a cached reply completes without a speech request")

	voice.begin_recording()
	voice.feed_recording_pcm16(pcm)
	voice.cancel_recording()
	_check(await _until(func() -> bool: return server.cancels == 1) and not voice.busy and server.commits.size() == 1, "cancellation sends no commit and leaves the socket ready")
	voice.begin_recording()
	voice.feed_recording_pcm16(pcm)
	_check(await _until(func() -> bool: return server.begins == 3), "next recording reuses the authenticated socket")
	server.drop()
	_check(await _until(func() -> bool: return not voice.is_live_ready()) and voice.recording, "pre-commit disconnect keeps the recording")
	voice.end_recording({"active_student": "max"})
	_check(await _until(func() -> bool: return turns.size() == 3), "pre-commit disconnect falls back to one HTTP turn")
	var wav := Marshalls.base64_to_raw(str(server.http_turns.back().audio))
	_check(wav.decode_u32(24) == RATE and wav.slice(44) == pcm and server.http_turns.back().context.active_student == "max", "fallback WAV carries the identical PCM and context")

	_check(await _until(func() -> bool: return voice.is_live_ready()), "client reconnects after a network failure")
	server.commit_mode = "drop"
	voice.begin_recording()
	voice.feed_recording_pcm16(pcm)
	voice.end_recording({"reject": true})
	_check(await _until(func() -> bool: return errors == ["turn"]), "post-commit disconnect can recover once through HTTP")
	await create_timer(0.6).timeout
	_check(server.http_turns.size() == 3 and turns.size() == 3, "recovery cannot retry the HTTP POST a second time")

	_check(await _until(func() -> bool: return voice.is_live_ready()), "socket opens for the cancellation check")
	server.commit_mode = "wait"
	voice.begin_recording()
	voice.feed_recording_pcm16(pcm)
	voice.end_recording({})
	_check(await _until(func() -> bool: return server.commits.size() == 3), "server receives a turn before service cancellation")
	server.send({"type": "turn", "data": server.turn_result("stale")})
	voice.cancel_service_requests()
	_check(await _until(func() -> bool: return voice.is_live_ready()) and turns.size() == 3 and not voice.busy, "queued response cannot escape cancellation")

	voice.speak("max", "Partial speech.")
	_check(await _until(func() -> bool: return starts == ["leo", "leo", "max"]), "partial line starts streaming")
	server.drop()
	_check(await _until(func() -> bool: return not voice.busy and not voice.playing_speech()), "disconnected audio stops")
	await create_timer(0.5).timeout
	_check(server.http_speech == 0 and starts.size() == 3 and voice.last_spoken_actor() == "leo" and not voice.play_cached_reply("max", "Partial speech.", 1.0), "a line that began playing is never repeated or cached after interruption")

	_check(await _until(func() -> bool: return voice.is_live_ready()), "socket opens for the image fallback check")
	voice.begin_recording()
	voice.feed_recording_pcm16(pcm)
	voice.end_recording({}, "slide-fixture")
	_check(await _until(func() -> bool: return turns.size() == 4) and server.http_turns.back().slide_image == "slide-fixture" and server.commits.size() == 3, "a slide image uses the existing HTTP turn and never commits live audio")

	var before_speech: int = server.spoken.size()
	var previous: Dictionary = voice.take_replay()
	voice.speak("leo", "Okay.", 0.8)
	_check(voice.playing_speech() and not voice.is_replay() and voice._speech_player.stream == previous.audio,
		"a new command reuses its pupil's completed confirmation even when the last line was cleared")
	_check(await _until(func() -> bool: return not voice.playing_speech()) and server.spoken.size() == before_speech,
		"same confirmation needs no extra cloud speech and remains replayable")
	for pair in [["leo", 0.95], ["max", 0.95]]:
		voice.speak(pair[0], "Okay.", pair[1])
		_check(await _until(func() -> bool: return voice.playing_speech()) and server.spoken.size() == before_speech + 1,
			"a different pupil or speed requests fresh audio")
		server.send({"type": "done"})
		_check(await _until(func() -> bool: return not voice.playing_speech()), "new confirmation completed")
		before_speech = server.spoken.size()
	_check(voice._confirmations.size() == 2, "one short confirmation per speaker")
	server.commit_mode = "blocked"
	voice.begin_recording()
	voice.feed_recording_pcm16(pcm)
	voice.end_recording({})
	_check(await _until(func() -> bool: return voice._blocked), "explicit service denial disables the client")
	_check(server.http_turns.size() == 4 and turns.size() == 4 and not voice.busy, "denied request never falls back to HTTP")
	voice.shutdown()
	_check(voice._confirmations.is_empty(), "session close clears both confirmations")

	server.commit_mode = "answer"
	var boundary_client: Node = load("res://scripts/voice.gd").new()
	root.add_child(boundary_client)
	boundary_client.turn_received.connect(func(data: Dictionary) -> void: turns.append(data.transcript))
	boundary_client.setup()
	var ready := await _until(func() -> bool: return boundary_client.is_live_ready())
	_check(ready, "socket opens for the 30-second upload")
	if ready:
		boundary_client.begin_recording()
		for offset in range(0, full_recording.size(), 38400):
			boundary_client.feed_recording_pcm16(full_recording.slice(offset, offset + 38400))
			await process_frame
		boundary_client.end_recording({})
		_check(await _until(func() -> bool: return turns.size() == 5) and turns.back() == "wss" and server.received_pcm.size() == 30 * RATE * 2, "live upload commits exactly 30 seconds of PCM")
	boundary_client.shutdown()

	server.redirect_upgrade = true
	var redirect_client: Node = load("res://scripts/voice.gd").new()
	root.add_child(redirect_client)
	redirect_client.setup()
	await _until(func() -> bool: return redirect_client._live_retry_at > 0)
	_check(not redirect_client.is_live_ready() and server.redirects_followed == 0, "native WebSocket upgrade refuses redirects")
	redirect_client.shutdown()
	server.listener.stop()
	print("QA_RESULT failures=%d" % failures)
	quit(failures)
