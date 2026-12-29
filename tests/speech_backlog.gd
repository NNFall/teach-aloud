extends SceneTree

# Supply a burst of 20 ms HTTP chunks, then withhold the tail. A client
# polling at 20 FPS must be able to catch up without waiting for "done".
const SPEECH_STREAM := preload("res://scripts/speech_stream.gd")
const HEADER := "HTTP/1.1 200 OK\r\nContent-Type: application/x-ndjson\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n"
const SAMPLES := 480
const CHUNKS := 24
var failures := 0
var listener := TCPServer.new()


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	print(("PASS " if condition else "FAIL ") + message)
	if not condition:
		failures += 1


func _connect_stream(stream: SPEECH_STREAM) -> StreamPeerTCP:
	stream.request("http://127.0.0.1:%d" % listener.get_local_port(), [], {}, 5.0)
	var peer: StreamPeerTCP
	var request := PackedByteArray()
	var deadline := Time.get_ticks_msec() + 2000
	while Time.get_ticks_msec() < deadline:
		stream.poll()
		if peer == null and listener.is_connection_available():
			peer = listener.take_connection()
		if peer != null:
			peer.poll()
			var available := peer.get_available_bytes()
			if available > 0:
				var data := peer.get_data(available)
				if data[0] != OK:
					break
				request.append_array(data[1])
				var text := request.get_string_from_ascii()
				if text.contains("\r\n\r\n{}"):
					return peer
		await process_frame
	_check(false, "loopback request arrived")
	return null


func _chunk(event: Dictionary) -> String:
	var line := JSON.stringify(event) + "\n"
	return "%x\r\n%s\r\n" % [line.length(), line]


func _run() -> void:
	if listener.listen(0, "127.0.0.1") != OK:
		quit(2)
		return
	var stream := SPEECH_STREAM.new()
	var peer := await _connect_stream(stream)
	if peer == null:
		quit(1)
		return
	var start := _chunk({"type": "start", "source": "cloud", "rate": 24000})
	var wire := HEADER + start
	var expected := PackedByteArray()
	for index in CHUNKS:
		var pcm := PackedByteArray()
		pcm.resize(SAMPLES * 2)
		pcm.fill(index + 1)
		expected.append_array(pcm)
		wire += _chunk({"type": "audio", "delta": Marshalls.raw_to_base64(pcm)})
	_check(peer.put_data(wire.to_ascii_buffer()) == OK, "queued a burst of short audio chunks")
	var polls := 0
	while polls < 40 and not stream.finished and stream.pcm.size() < expected.size():
		await create_timer(0.05).timeout
		stream.poll()
		if stream.rate > 0:
			polls += 1
			if polls == 1:
				_check(stream.pcm.size() < expected.size(), "a large burst leaves work for another frame")
			if polls == 2:
				_check(stream.ready_to_play() and not stream.finished, "prebuffer is ready within two body polls before done")
	print("BACKLOG body_polls=", polls, " pcm_bytes=", stream.pcm.size())
	_check(polls <= 6 and stream.pcm == expected, "drains 480 ms of PCM in at most six 50 ms polls with exact sample order")
	stream.poll()
	_check(not stream.finished and stream.pcm == expected, "empty nonblocking read keeps the stream open")
	var done := _chunk({"type": "done"}) + "0\r\n\r\n"
	peer.put_data(done.to_ascii_buffer())
	for index in 60:
		await process_frame
		stream.poll()
		if stream.finished:
			break
	_check(stream.succeeded and stream.replay_audio().data == expected, "done closes the stream with the exact replay")
	peer.disconnect_from_host()

	stream = SPEECH_STREAM.new()
	peer = await _connect_stream(stream)
	if peer == null:
		quit(1)
		return
	peer.put_data((HEADER + start + _chunk({"type": "error", "blocked": true}) + done).to_ascii_buffer())
	for index in 60:
		await process_frame
		stream.poll()
		if stream.finished:
			break
	_check(stream.finished and not stream.succeeded and stream.error_data is Dictionary and stream.error_data.get("blocked") == true,
		"a terminal error wins over subsequent events in the same burst")
	peer.disconnect_from_host()
	listener.stop()
	print("QA_RESULT failures=", failures)
	quit(0 if failures == 0 else 1)
