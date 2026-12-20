extends SceneTree

class MockServer extends Node:

	var listener: TCPServer = TCPServer.new()
	var clients: Array[Dictionary] = []
	var port: int = 0
	var token: String = ""
	var paths: Array[String] = []
	var received_audio: Dictionary = {}
	var last_speed: float = 1.0
	var has_key: bool = true
	var blocked: bool = false
	var redirect_port: int = 0
	var fixture_audio: String = ""
	var response_source: String = "cloud"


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
				_reply(client, 200, {"ok":true,"has_key":has_key,"mode":"cloud","source":"cloud","cloud_status":"unchecked","blocked":blocked,"error":""})
			"/turn":
				if str(body.get("text", "")) == "redirect":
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
				_reply(client, 200, {"ok":true,"source":"cloud","audio":fixture_audio})
			"/slide":
				_reply(client, 200, {"ok":true,"source":"cloud","description":"Sample slide.","question":"What is this?"})
			_:
				_reply(client, 404, {"ok":false})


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


func make_voice(script: Script) -> Node:
	var voice: Node = script.new()
	root.add_child(voice)
	voice.turn_received.connect(func(data: Dictionary) -> void: turns.append(data))
	voice.analysis_received.connect(func(data: Dictionary) -> void: analyses.append(data))
	voice.failed.connect(func(kind: String, message: String) -> void: errors.append({"kind":kind,"message":message}))
	voice.availability.connect(func(ok: bool, info: String) -> void: availability_events.append({"ok":ok,"info":info}))
	voice.speech_started.connect(func(actor: String) -> void: speech_events.append("start:" + actor))
	voice.speech_ended.connect(func(actor: String) -> void: speech_events.append("end:" + actor))
	return voice


func _run() -> void:
	var voice_script: Script = load("res://scripts/voice.gd")
	if voice_script == null:
		quit(2)
		return
	var probe: Node = make_voice(voice_script)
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
	var voice: Node = make_voice(voice_script)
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
	voice.speak("max", "second", 0.7)
	check(await wait_until(func() -> bool: return speech_events.has("start:max")), "second pupil voice starts")
	check(speech_events.find("end:leo") >= 0 and speech_events.find("end:leo") < speech_events.find("start:max"), "pupil voices never overlap")
	check(voice.last_spoken_actor().is_empty(), "interrupted or pending audio is not cached as heard")
	check(mock.last_speed <= 0.85, "voice remains slow")
	check(await wait_until(func() -> bool: return voice.last_spoken_actor() == "max"), "completed audio is cached with its speaker")
	var speak_count: int = mock.paths.count("/speak")
	var speech_stream: AudioStream = voice._speech_player.stream
	check(voice.replay_last() and voice._speech_player.playing, "cached audio starts playing again")
	check(voice._speech_player.stream == speech_stream and voice._speech_player.get_playback_position() < 0.15, "replay restarts the full original stream")
	check(await wait_until(func() -> bool: return speech_events.count("end:max") == 2), "cached audio plays to completion again")
	check(mock.paths.count("/speak") == speak_count and speech_events.count("start:max") == 2, "replay keeps the speaker without requesting speech")
	voice.stop_audio()
	var error_count: int = errors.size()
	voice._turn_timeout = 0.25
	voice.send_text("timeout", {})
	check(await wait_until(func() -> bool: return errors.size() > error_count, 4.0), "request timeout is reported")
	check(not voice.busy, "timeout releases busy state")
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
	var redirect_voice: Node = make_voice(voice_script)
	redirect_voice.setup()
	check(await wait_until(func() -> bool: return redirect_voice.connected), "fresh connection starts for redirect check")
	redirect_voice.send_text("redirect", {})
	check(await wait_until(func() -> bool: return redirect_voice._blocked), "redirect is rejected")
	await create_timer(0.1).timeout
	check(other.paths.is_empty(), "redirect target never receives a request or token")
	redirect_voice.shutdown()
	redirect_voice.queue_free()
	mock.has_key = false
	var no_key: Node = make_voice(voice_script)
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
	var wrong_source: Node = make_voice(voice_script)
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
		var tls_voice: Node = make_voice(voice_script)
		var previous_availability: int = availability_events.size()
		tls_voice.setup()
		check(await wait_until(func() -> bool: return availability_events.size() > previous_availability, 8.0), "invalid TLS certificate produces an availability error")
		check(not tls_voice.connected and tls_server.received == 0, "self-signed TLS is rejected before the token can be sent")
		tls_voice.shutdown()
		tls_voice.queue_free()
	tls_server.stop()
	mock.stop()
	other.stop()
	OS.unset_environment("TEACH_ALOUD_SERVER_URL")
	OS.unset_environment("TEACH_ALOUD_SESSION_TOKEN")
	print("QA_RESULT failures=", failures.size())
	quit(0 if failures.is_empty() else 1)
