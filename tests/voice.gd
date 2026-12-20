extends SceneTree

class PreconnectFixture extends "res://scripts/voice.gd":
	var first_result: int = HTTPRequest.RESULT_SUCCESS
	var connection_attempts: int = 0


	func _send_operation() -> void:
		connection_attempts += 1
		if connection_attempts == 1:
			_on_operation_completed(first_result, 0, PackedStringArray(), PackedByteArray())
		else:
			super._send_operation()


class MockServer extends Node:

	var listener: TCPServer = TCPServer.new()
	var clients: Array[Dictionary] = []
	var port: int = 0
	var token: String = ""
	var paths: Array[String] = []
	var received_audio: Dictionary = {}
	var last_speed: float = 1.0
	var stream_requested: bool = false
	var has_key: bool = true
	var supports_line_feedback: bool = false
	var blocked: bool = false
	var redirect_port: int = 0
	var fixture_audio: String = ""
	var response_source: String = "cloud"
	var turn_payloads: Dictionary = {}
	var slide_payloads: Dictionary = {}


	func start(value: int) -> bool:
		port = value
		return listener.listen(port, "127.0.0.1") == OK


	func _process(_delta: float) -> void:
		while listener.is_connection_available():
			var stream: StreamPeerTCP = listener.take_connection()
			clients.append({"peer": stream, "buffer": PackedByteArray(), "done": false, "close_at": 0})
		for client: Dictionary in clients:
			var peer: StreamPeerTCP = client["peer"]
			peer.poll()
			if bool(client["done"]):
				if client.has("reply_at") and Time.get_ticks_msec() >= int(client["reply_at"]):
					client.erase("reply_at")
					if peer.get_status() == StreamPeerTCP.STATUS_CONNECTED:
						_reply(client, 409, {"ok": false, "error": "The game voice service is busy."})
				if int(client["close_at"]) > 0 and Time.get_ticks_msec() >= int(client["close_at"]):
					peer.disconnect_from_host()
				continue
			var available: int = peer.get_available_bytes()
			if available > 0:
				var packet: Array = peer.get_data(available)
				if int(packet[0]) == OK:
					var buffer: PackedByteArray = client["buffer"]
					buffer.append_array(packet[1])
					client["buffer"] = buffer
					_read_request(client)
		clients = clients.filter(func(client: Dictionary) -> bool: return (client["peer"] as StreamPeerTCP).get_status() != StreamPeerTCP.STATUS_NONE)


	func _read_request(client: Dictionary) -> void:
		var bytes: PackedByteArray = client["buffer"]
		var delimiter: int = -1
		for i in maxi(0, bytes.size() - 3):
			if bytes[i] == 13 and bytes[i+1] == 10 and bytes[i+2] == 13 and bytes[i+3] == 10:
				delimiter = i
				break
		if delimiter < 0:
			return
		var header: String = bytes.slice(0, delimiter).get_string_from_ascii()
		var lines: PackedStringArray = header.split("\r\n")
		if lines.is_empty():
			return
		var fields: PackedStringArray = lines[0].split(" ")
		if fields.size() < 2:
			return
		var length: int = 0
		var auth: String = ""
		for line: String in lines:
			if line.to_lower().begins_with("content-length:"):
				length = int(line.get_slice(":", 1).strip_edges())
			if line.to_lower().begins_with("x-leo-token:"):
				auth = line.get_slice(":", 1).strip_edges()
		if bytes.size() < delimiter + 4 + length:
			return
		client["done"] = true
		var path: String = fields[1]
		paths.append(path)
		if auth != token:
			_reply(client, 401, {"ok":false})
			return
		var body: Dictionary = {}
		if length > 0:
			var parsed: Variant = JSON.parse_string(bytes.slice(delimiter + 4, delimiter + 4 + length).get_string_from_utf8())
			if parsed is Dictionary:
				body = parsed
		match path:
			"/health":
				var health: Dictionary = {"ok":true,"has_key":has_key,"mode":"cloud","source":"cloud","cloud_status":"unchecked","blocked":blocked,"error":""}
				if supports_line_feedback:
					health["line_feedback"] = true
				_reply(client, 200, health)
			"/turn":
				var phrase: String = str(body.get("text", ""))
				var attempt: int = _remember_request(turn_payloads, phrase, body)
				if (phrase == "busy once" and attempt == 1) or phrase in ["busy persistent", "cancel retry", "shutdown retry"]:
					_reply(client, 409, {"ok": false, "error": "The game voice service is busy."})
				elif phrase == "busy denied":
					_reply(client, 409, {"ok": false, "blocked": true, "error": "The game voice service is busy."})
				elif phrase == "unrelated conflict":
					_reply(client, 409, {"ok": false, "error": "Conflicting parameters."})
				elif phrase == "late busy":
					client["reply_at"] = Time.get_ticks_msec() + 200
				elif phrase == "upstream failure":
					_reply(client, 503, {"ok": false, "error": "Service temporarily unavailable."})
				elif phrase == "redirect":
					_reply(client, 302, {"ok":false}, "http://127.0.0.1:%d/steal" % redirect_port)
				elif str(body.get("text", "")) == "blocked":
					blocked = true
					_reply(client, 502, {"ok":false,"error":"OpenAI недоступен из текущего региона подключения."})
				elif str(body.get("text", "")) == "timeout":
					client["close_at"] = Time.get_ticks_msec() + 2000
				else:
					if body.has("audio"):
						var raw: PackedByteArray = Marshalls.base64_to_raw(str(body["audio"]))
						if raw.size() >= 44:
							received_audio = {"riff":raw.slice(0,4).get_string_from_ascii(), "rate":raw.decode_u32(24), "channels":raw.decode_u16(22), "bits":raw.decode_u16(34)}
					_reply(client, 200, {"ok":true,"actor":"leo","speech":"Okay.","actions":[],"transcript":str(body.get("text","SYNTHETIC AUDIO")),"uncertain":false,"source":response_source})
			"/speak":
				last_speed = float(body.get("speed", 1.0))
				stream_requested = body.has("stream")
				_reply(client, 200, {"ok":true,"source":"cloud","audio":fixture_audio})
			"/slide":
				var image: String = str(body.get("image", ""))
				var attempt: int = _remember_request(slide_payloads, image, body)
				if image == "busy once" and attempt == 1:
					_reply(client, 409, {"ok": false, "error": "The game voice service is busy."})
				else:
					_reply(client, 200, {"ok":true,"source":"cloud","description":"Sample slide.","question":"What is this?"})
			_:
				_reply(client, 404, {"ok":false})


	func _remember_request(requests: Dictionary, key: String, data: Dictionary) -> int:
		var bodies: Array = requests.get(key, [])
		bodies.append(data)
		requests[key] = bodies
		return bodies.size()


	func _reply(client: Dictionary, code: int, data: Dictionary, location: String = "") -> void:
		var peer: StreamPeerTCP = client["peer"]
		var payload: PackedByteArray = JSON.stringify(data).to_utf8_buffer()
		var reason: String = "OK" if code == 200 else "Error"
		var header: String = "HTTP/1.1 %d %s\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n" % [code, reason, payload.size()]
		if not location.is_empty():
			header += "Location: " + location + "\r\n"
		header += "\r\n"
		peer.put_data(header.to_utf8_buffer())
		peer.put_data(payload)
		peer.disconnect_from_host()


	func stop() -> void:
		for client: Dictionary in clients:
			(client["peer"] as StreamPeerTCP).disconnect_from_host()
		listener.stop()

class TLSMock extends Node:

	var listener: TCPServer = TCPServer.new()
	var options: TLSOptions
	var peers: Array[StreamPeerTLS] = []
	var accepted: int = 0
	var received: int = 0

	func start(port: int) -> bool:
		var crypto: Crypto = Crypto.new()
		var key: CryptoKey = crypto.generate_rsa(2048)
		var cert: X509Certificate = crypto.generate_self_signed_certificate(key, "CN=127.0.0.1")
		if key == null or cert == null:
			return false
		options = TLSOptions.server(key, cert)
		return listener.listen(port, "127.0.0.1") == OK

	func _process(_delta: float) -> void:
		while listener.is_connection_available():
			var tcp: StreamPeerTCP = listener.take_connection()
			var peer: StreamPeerTLS = StreamPeerTLS.new()
			if peer.accept_stream(tcp, options) == OK:
				peers.append(peer)
				accepted += 1
		for peer: StreamPeerTLS in peers:
			if peer.get_status() in [StreamPeerTLS.STATUS_CONNECTED, StreamPeerTLS.STATUS_HANDSHAKING]:
				peer.poll()
			if peer.get_status() == StreamPeerTLS.STATUS_CONNECTED:
				received += peer.get_available_bytes()

	func stop() -> void:
		for peer: StreamPeerTLS in peers:
			peer.disconnect_from_stream()
		listener.stop()

var failures: Array[String] = []
var turns: Array[Dictionary] = []
var analyses: Array[Dictionary] = []
var errors: Array[Dictionary] = []
var speech_events: Array[String] = []
var availability_events: Array[Dictionary] = []
var retries: Array[String] = []


func _initialize() -> void:
	# The test never reads the user's OpenAI key or saved connection file.
	OS.unset_environment("OPENAI_API_KEY")
	Input.use_accumulated_input = false
	call_deferred("_run")


func check(condition: bool, message: String) -> void:
	if condition:
		print("PASS ", message)
	else:
		failures.append(message)
		printerr("FAIL ", message)


func wait_until(predicate: Callable, seconds: float = 6.0) -> bool:
	var deadline: int = Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if bool(predicate.call()):
			return true
		await create_timer(0.04).timeout
	return bool(predicate.call())


func key(pressed: bool) -> void:
	var ev: InputEventKey = InputEventKey.new()
	ev.keycode = KEY_SPACE
	ev.physical_keycode = KEY_SPACE
	ev.unicode = 32
	ev.window_id = 0
	ev.pressed = pressed
	Input.parse_input_event(ev)


func mouse(pressed: bool) -> void:
	var ev: InputEventMouseButton = InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = pressed
	Input.parse_input_event(ev)


func feed(voice: Node, rounds: int = 12) -> bool:
	var generator: AudioStreamGenerator = AudioStreamGenerator.new()
	generator.mix_rate = AudioServer.get_mix_rate()
	generator.buffer_length = 0.5
	voice._mic_player.stream = generator
	key(true)
	voice.start_recording()
	if not voice.recording:
		key(false)
		return false
	await create_timer(0.04).timeout
	var playback: AudioStreamGeneratorPlayback = voice._mic_player.get_stream_playback()
	if playback == null:
		key(false)
		return false
	var phase: int = 0
	for round_no in rounds:
		var available: int = mini(playback.get_frames_available(), 2500)
		var frames: PackedVector2Array = PackedVector2Array()
		frames.resize(available)
		for i in available:
			var sample: float = sin(float(phase) * TAU * 440.0 / generator.mix_rate) * 0.2
			frames[i] = Vector2(sample, sample)
			phase += 1
		if available > 0:
			playback.push_buffer(frames)
		await create_timer(0.05).timeout
	return true


func make_voice(voice: Node) -> Node:
	root.add_child(voice)
	voice.turn_received.connect(func(data: Dictionary) -> void: turns.append(data))
	voice.analysis_received.connect(func(data: Dictionary) -> void: analyses.append(data))
	voice.failed.connect(func(kind: String, message: String) -> void: errors.append({"kind":kind,"message":message}))
	voice.availability.connect(func(ok: bool, info: String) -> void: availability_events.append({"ok":ok,"info":info}))
	voice.retrying.connect(func(kind: String, attempt: int) -> void: retries.append("%s:%d" % [kind, attempt]))
	voice.speech_started.connect(func(actor: String) -> void: speech_events.append("start:" + actor))
	voice.speech_ended.connect(func(actor: String) -> void: speech_events.append("end:" + actor))
	return voice


func _test_operation_retries(voice: Node, mock: MockServer) -> void:
	var turn_count: int = turns.size()
	var retry_count: int = retries.size()
	var original_context: Dictionary = {"active_student": "leo"}
	voice.send_text("busy once", original_context)
	check(await wait_until(func() -> bool: return retries.size() == retry_count + 1), "temporary turn conflict schedules one retry")
	check(voice.busy and retries[-1] == "turn:1", "turn remains busy and announces the first retry")
	original_context["active_student"] = "max"
	check(await wait_until(func() -> bool: return turns.size() == turn_count + 1), "turn succeeds after the server was busy")
	var turn_attempts: Array = mock.turn_payloads["busy once"]
	check(turn_attempts.size() == 2 and turn_attempts[0] == turn_attempts[1] and turn_attempts[1]["context"]["active_student"] == "leo", "turn retry sends the original payload and delivers one answer")

	var slide_count: int = analyses.size()
	retry_count = retries.size()
	voice.analyze_slide("busy once", 19)
	check(await wait_until(func() -> bool: return analyses.size() == slide_count + 1), "slide succeeds after the server was busy")
	var slide_attempts: Array = mock.slide_payloads["busy once"]
	check(slide_attempts.size() == 2 and slide_attempts[0] == slide_attempts[1] and analyses[-1]["index"] == 19, "slide retry preserves both the image and the page index")
	check(retries.size() == retry_count + 1 and retries[-1] == "slide:1", "slide emits one retry signal")

	var error_count: int = errors.size()
	retry_count = retries.size()
	voice.send_text("busy persistent", {})
	check(await wait_until(func() -> bool: return errors.size() > error_count), "persistent busy response eventually reports failure")
	check(not voice.busy and mock.turn_payloads["busy persistent"].size() == 2 and retries.size() == retry_count + 1, "persistent conflicts exhaust the single retry")
	for phrase: String in ["upstream failure", "unrelated conflict"]:
		error_count = errors.size()
		retry_count = retries.size()
		voice.send_text(phrase, {})
		check(await wait_until(func() -> bool: return errors.size() > error_count and voice.connected), "failure reported for " + phrase)
		check(mock.turn_payloads[phrase].size() == 1 and retries.size() == retry_count, "there is no retry for " + phrase)

	retry_count = retries.size()
	voice.send_text("cancel retry", {})
	check(await wait_until(func() -> bool: return retries.size() == retry_count + 1), "cancel check reaches the retry delay")
	voice.cancel_service_requests()
	turn_count = turns.size()
	voice.send_text("after cancellation", {})
	check(await wait_until(func() -> bool: return turns.size() == turn_count + 1), "client can send a new turn immediately after cancellation")
	await create_timer(0.55).timeout
	check(mock.turn_payloads["cancel retry"].size() == 1 and turns.size() == turn_count + 1, "cancellation drops the scheduled retry")

	retry_count = retries.size()
	turn_count = turns.size()
	voice.send_text("late busy", {})
	check(await wait_until(func() -> bool: return mock.turn_payloads.has("late busy")), "in-flight request reached the local server")
	voice.cancel_service_requests()
	voice.send_text("after in-flight cancellation", {})
	check(await wait_until(func() -> bool: return turns.size() == turn_count + 1), "a new turn succeeds while the server finishes an earlier cancelled one")
	await create_timer(0.55).timeout
	check(turns[-1]["transcript"] == "after in-flight cancellation" and turns.size() == turn_count + 1 and retries.size() == retry_count, "a late response cannot leak into a new turn after disabling AI")

	for result: int in [HTTPRequest.RESULT_CANT_CONNECT, HTTPRequest.RESULT_CANT_RESOLVE]:
		var fixture: PreconnectFixture = PreconnectFixture.new()
		fixture.first_result = result
		make_voice(fixture)
		fixture.setup()
		check(await wait_until(func() -> bool: return fixture.connected), "synthetic pre-connect failure uses an authenticated fixture")
		var phrase: String = "preconnect failure %d" % result
		turn_count = turns.size()
		retry_count = retries.size()
		fixture.send_text(phrase, {})
		check(retries.size() == retry_count + 1 and fixture.busy and not mock.turn_payloads.has(phrase), "pre-connect failure schedules a retry before any request is sent")
		check(await wait_until(func() -> bool: return turns.size() == turn_count + 1), "client recovers when the connection can be established on retry")
		check(fixture.connection_attempts == 2 and mock.turn_payloads[phrase].size() == 1 and retries.size() == retry_count + 1, "only the successful connection delivers a request")
		fixture.shutdown()
		fixture.queue_free()


func _run() -> void:
	var voice_script: Script = load("res://scripts/voice.gd")
	if voice_script == null:
		quit(2)
		return
	var probe: Node = make_voice(voice_script.new())
	check(probe._validated_url("https://example.org:8443") == "https://example.org:8443", "HTTPS with explicit port is accepted")
	check(not probe._validated_url("https://example.org/api/").is_empty(), "HTTPS with path prefix is accepted")
	check(not probe._validated_url("http://127.0.0.1:52213").is_empty(), "loopback HTTP is accepted for tests")
	check(probe._validated_url("http://example.org").is_empty() and probe._validated_url("http://localhost:52213").is_empty() and probe._validated_url("http://127.0.0.1.evil/steal").is_empty(), "non-loopback plaintext HTTP is rejected")
	check(probe._validated_url("https://user:pass@example.org/").is_empty() and probe._validated_url("https://example.org/?token=x").is_empty(), "credentials and query strings in URLs are rejected")
	OS.set_environment("TEACH_ALOUD_SERVER_URL", "http://127.0.0.1:52213")
	OS.unset_environment("TEACH_ALOUD_SESSION_TOKEN")
	probe.setup()
	check(not probe.connected and availability_events.size() == 1, "incomplete connection config reports once")
	probe.shutdown()
	probe.queue_free()
	availability_events.clear()
	var mock: MockServer = MockServer.new()
	var other: MockServer = MockServer.new()
	var ephemeral_token: String = Crypto.new().generate_random_bytes(32).hex_encode()
	mock.token = ephemeral_token
	other.token = ephemeral_token
	root.add_child(mock)
	root.add_child(other)
	var port: int = 52351
	var other_ok: bool = false
	while port < 52400:
		if mock.start(port):
			other_ok = other.start(port + 1)
			if other_ok:
				break
			mock.stop()
		port += 3
	check(port < 52400 and other_ok, "loopback mock endpoints start in the same Godot process")
	mock.redirect_port = port + 1
	OS.set_environment("TEACH_ALOUD_SERVER_URL", "http://127.0.0.1:%d" % port)
	OS.set_environment("TEACH_ALOUD_SESSION_TOKEN", ephemeral_token)
	var voice: Node = make_voice(voice_script.new())
	var fixture: PackedVector2Array = PackedVector2Array()
	fixture.resize(24000)
	for i in fixture.size():
		var sample: float = 0.1 * sin(float(i) * TAU * 440.0 / 24000.0)
		fixture[i] = Vector2(sample,sample)
	var chunks: Array[PackedVector2Array] = [fixture]
	var wav: PackedByteArray = voice._encode_wav(chunks, 24000)["bytes"]
	mock.fixture_audio = Marshalls.raw_to_base64(wav)
	voice.setup()
	check(await wait_until(func() -> bool: return voice.connected), "remote service health is authenticated and reachable")
	check(voice.cloud_status == "unchecked", "health does not claim that OpenAI has been verified")
	check(not voice.line_feedback_available, "older server does not advertise line feedback")
	mock.supports_line_feedback = true
	voice._request_health()
	check(await wait_until(func() -> bool: return voice.line_feedback_available), "health exposes a server's line feedback capability")
	mock.supports_line_feedback = false
	voice._request_health()
	check(await wait_until(func() -> bool: return not voice.line_feedback_available), "capability is updated when the server no longer advertises it")
	check(voice._health_request.max_redirects == 0 and voice._operation_request.max_redirects == 0, "automatic redirects are disabled")
	var devices: Dictionary = voice.get_audio_devices()
	check((devices["inputs"] as PackedStringArray)[0] == "Default" and (devices["outputs"] as PackedStringArray)[0] == "Default", "input and output lists expose system default")
	check(voice.set_input_device("Default") and voice.set_output_device("Default"), "system default devices are selectable")
	check(not voice.set_input_device("QA missing device"), "missing input device is rejected")
	errors.clear()
	voice.start_recording()
	check(not voice.recording and not voice._mic_player.playing, "recording cannot start without held input")
	check(await feed(voice), "synthetic input starts while Space is held")
	check(voice._recorded_frames > 0, "synthetic signal is captured without echo")
	voice.finish_recording({"active_student":"leo"})
	check(voice.recording and not mock.paths.has("/turn"), "still-held Space cannot prematurely send audio")
	key(false)
	voice.finish_recording({"active_student":"leo"})
	check(await wait_until(func() -> bool: return turns.size() == 1), "releasing Space sends audio to /turn")
	check(str(mock.received_audio.get("riff","")) == "RIFF" and int(mock.received_audio.get("channels",0)) == 1 and int(mock.received_audio.get("bits",0)) == 16, "uploaded recording is mono PCM16 WAV")
	check(not mock.paths.has("/transcribe"), "no local transcription endpoint is used")
	check(voice.cloud_status == "available", "successful cloud turn confirms availability")
	mouse(true)
	voice._mic_player.stream = AudioStreamGenerator.new()
	voice.start_recording(true)
	check(voice.recording and voice.recording_trigger == "pointer", "HUD pointer hold can start recording")
	voice.cancel_recording()
	mouse(false)
	var count_before: int = mock.paths.count("/turn")
	await create_timer(0.1).timeout
	check(mock.paths.count("/turn") == count_before, "cancelled pointer recording is not sent")
	key(true)
	voice._mic_player.stream = AudioStreamGenerator.new()
	voice.start_recording()
	voice._input_device = "Simulated disconnected input"
	voice._handle_device_changes(PackedStringArray(["Default", "Simulated disconnected input"]), PackedStringArray(["Default"]), PackedStringArray(["Default"]))
	check(not voice.recording and voice._input_device == "Default", "disconnecting selected microphone cancels recording and selects default")
	key(false)
	voice._output_device = "Simulated disconnected output"
	voice._handle_device_changes(PackedStringArray(["Default"]), PackedStringArray(["Default"]), PackedStringArray(["Default"]))
	check(voice._output_device == "Default", "disconnecting output selects default")
	errors.clear()
	voice.send_text("hello", {})
	check(await wait_until(func() -> bool: return turns.size() == 2), "text uses remote turn endpoint")
	voice.analyze_slide("mock-image", 7)
	check(await wait_until(func() -> bool: return analyses.size() == 1), "slide analysis response arrives")
	check(analyses.size() == 1 and int(analyses[0].get("index",0)) == 7, "slide response retains index")
	voice.speak("leo", "first", 1.4)
	check(await wait_until(func() -> bool: return speech_events.has("start:leo")), "first pupil voice starts")
	check(is_equal_approx(mock.last_speed, 1.4) and not mock.stream_requested, "legacy server receives the selected 1.4 speed and no streaming flag")
	voice.speak("max", "second", 0.95)
	check(await wait_until(func() -> bool: return speech_events.has("start:max")), "second pupil voice starts")
	check(speech_events.find("end:leo") >= 0 and speech_events.find("end:leo") < speech_events.find("start:max"), "pupil voices never overlap")
	check(voice.last_spoken_actor().is_empty(), "interrupted or pending audio is not cached as heard")
	check(is_equal_approx(mock.last_speed, 0.95), "a saved 0.95 speed reaches the legacy server unchanged")
	check(await wait_until(func() -> bool: return voice.last_spoken_actor() == "max"), "completed audio is cached with its speaker")
	var speak_count: int = mock.paths.count("/speak")
	var speech_stream: AudioStream = voice._speech_player.stream
	check(voice.replay_last() and voice._speech_player.playing, "cached audio starts playing again")
	check(voice._speech_player.stream == speech_stream and voice._speech_player.get_playback_position() < 0.15, "replay restarts the full original stream")
	check(await wait_until(func() -> bool: return speech_events.count("end:max") == 2), "cached audio plays to completion again")
	check(mock.paths.count("/speak") == speak_count and speech_events.count("start:max") == 2, "replay keeps the speaker without requesting speech")
	voice.stop_audio()
	await _test_operation_retries(voice, mock)
	var error_count: int = errors.size()
	var previous_retries: int = retries.size()
	voice._turn_timeout = 0.25
	voice.send_text("timeout", {})
	check(await wait_until(func() -> bool: return errors.size() > error_count, 4.0), "request timeout is reported")
	check(not voice.busy, "timeout releases busy state")
	await create_timer(0.55).timeout
	check(retries.size() == previous_retries and mock.turn_payloads["timeout"].size() == 1, "read timeout after accepting a turn is never retried")
	voice._turn_timeout = 65.0
	var before_block: int = mock.paths.count("/turn")
	voice.send_text("blocked", {})
	check(await wait_until(func() -> bool: return voice._blocked, 4.0), "provider region denial blocks further requests")
	voice.send_text("another", {})
	voice._health_elapsed = 100.0
	await create_timer(0.2).timeout
	check(mock.paths.count("/turn") == before_block + 1, "blocked client never repeats the provider request")
	voice.shutdown()
	voice.queue_free()
	check(not mock.paths.has("/shutdown"), "leaving the game does not shut down the remote server")
	mock.blocked = false
	var blocked_retry_voice: Node = make_voice(voice_script.new())
	blocked_retry_voice.setup()
	check(await wait_until(func() -> bool: return blocked_retry_voice.connected), "fresh client starts for blocked retry check")
	previous_retries = retries.size()
	blocked_retry_voice.send_text("busy denied", {})
	check(await wait_until(func() -> bool: return blocked_retry_voice._blocked), "403-style block in a 409 reply is recognized")
	check(retries.size() == previous_retries and mock.turn_payloads["busy denied"].size() == 1, "an access block never schedules a turn retry")
	blocked_retry_voice.shutdown()
	blocked_retry_voice.queue_free()
	var shutdown_retry_voice: Node = make_voice(voice_script.new())
	shutdown_retry_voice.setup()
	check(await wait_until(func() -> bool: return shutdown_retry_voice.connected), "fresh client starts for closing check")
	previous_retries = retries.size()
	shutdown_retry_voice.send_text("shutdown retry", {})
	check(await wait_until(func() -> bool: return retries.size() == previous_retries + 1), "closing check reaches the retry delay")
	shutdown_retry_voice.shutdown()
	await create_timer(0.55).timeout
	check(mock.turn_payloads["shutdown retry"].size() == 1 and not shutdown_retry_voice.busy, "shutdown discards the scheduled turn")
	shutdown_retry_voice.queue_free()
	var redirect_voice: Node = make_voice(voice_script.new())
	redirect_voice.setup()
	check(await wait_until(func() -> bool: return redirect_voice.connected), "fresh connection starts for redirect check")
	redirect_voice.send_text("redirect", {})
	check(await wait_until(func() -> bool: return redirect_voice._blocked), "redirect is rejected")
	await create_timer(0.1).timeout
	check(other.paths.is_empty(), "redirect target never receives a request or token")
	redirect_voice.shutdown()
	redirect_voice.queue_free()
	mock.has_key = false
	var no_key: Node = make_voice(voice_script.new())
	no_key.setup()
	check(await wait_until(func() -> bool: return no_key._blocked), "missing server API key is reported without a cloud request")
	var no_key_count: int = mock.paths.count("/turn")
	no_key.send_text("must not send", {})
	await create_timer(0.1).timeout
	check(mock.paths.count("/turn") == no_key_count, "no turn is sent when server has no OpenAI key")
	no_key.shutdown()
	no_key.queue_free()
	mock.has_key = true
	mock.response_source = "offline"
	var wrong_source: Node = make_voice(voice_script.new())
	wrong_source.setup()
	check(await wait_until(func() -> bool: return wrong_source.connected), "cloud handshake starts before source check")
	var prior_turns: int = turns.size()
	wrong_source.send_text("unexpected source", {})
	check(await wait_until(func() -> bool: return wrong_source._blocked), "non-cloud response is rejected")
	check(turns.size() == prior_turns, "non-cloud response is never presented as OpenAI")
	wrong_source.shutdown()
	wrong_source.queue_free()
	var tls_server: TLSMock = TLSMock.new()
	root.add_child(tls_server)
	var tls_port: int = port + 2
	var tls_ready: bool = false
	while tls_port < port + 20 and not tls_ready:
		tls_ready = tls_server.start(tls_port)
		if not tls_ready:
			tls_port += 1
	check(tls_ready, "self-signed TLS test server starts")
	if tls_ready:
		OS.set_environment("TEACH_ALOUD_SERVER_URL", "https://127.0.0.1:%d" % tls_port)
		var tls_voice: Node = make_voice(voice_script.new())
		var previous_availability: int = availability_events.size()
		tls_voice.setup()
		check(await wait_until(func() -> bool: return availability_events.size() > previous_availability, 8.0), "invalid TLS certificate produces an availability error")
		check(not tls_voice.connected and tls_server.received == 0, "self-signed TLS is rejected before the token can be sent")
		tls_voice.shutdown()
		tls_voice.queue_free()

		OS.set_environment("TEACH_ALOUD_SERVER_URL", "http://127.0.0.1:%d" % port)
		var streaming_tls: Node = make_voice(voice_script.new())
		streaming_tls.setup()
		check(await wait_until(func() -> bool: return streaming_tls.connected), "loopback auth is established for streaming TLS check")
		streaming_tls._base_url = "https://127.0.0.1:%d" % tls_port
		streaming_tls._speech_stream_available = true
		var tls_accepted: int = tls_server.accepted
		var streaming_errors: int = errors.size()
		streaming_tls.speak("leo", "Reject the untrusted test certificate.")
		check(await wait_until(func() -> bool: return errors.size() > streaming_errors, 8.0), "streaming reports a self-signed TLS failure")
		await create_timer(0.45).timeout
		check(tls_server.received == 0 and tls_server.accepted == tls_accepted + 1, "streaming does not transmit the token or retry an untrusted certificate")
		streaming_tls.shutdown()
		streaming_tls.queue_free()
	tls_server.stop()
	mock.stop()
	other.stop()
	OS.unset_environment("TEACH_ALOUD_SERVER_URL")
	OS.unset_environment("TEACH_ALOUD_SESSION_TOKEN")
	print("QA_RESULT failures=", failures.size())
	quit(0 if failures.is_empty() else 1)
