extends SceneTree

# Exercise real loopback WebSocket framing. HTTP fallbacks are captured in memory.
class Client extends "res://scripts/voice.gd":
	var posts: Array[Dictionary] = []

	func _request_health() -> void:
		pass

	func _send_operation() -> void:
		posts.append(JSON.parse_string(_operation_json))
		_reset_operation()


class Fixture extends Node:
	var listener := TCPServer.new()
	var peer: WebSocketPeer
	var advertised: Variant = true
	var commit_limit: Variant = null
	var announced := false
	var commits: Array[Dictionary] = []
	var cancels := 0
	var drop_commit := false

	func _process(_delta: float) -> void:
		if listener.is_connection_available():
			peer = WebSocketPeer.new()
			peer.inbound_buffer_size = 1152 * 1024
			peer.accept_stream(listener.take_connection())
			announced = false
		if peer == null:
			return
		peer.poll()
		if peer.get_ready_state() != WebSocketPeer.STATE_OPEN:
			return
		if not announced:
			var ready := {"type": "ready", "rate": 24000}
			if advertised != null:
				ready["slide_image"] = advertised
			if commit_limit != null:
				ready["max_slide_commit_bytes"] = commit_limit
			peer.send_text(JSON.stringify(ready))
			announced = true
		while peer.get_available_packet_count() > 0:
			var packet := peer.get_packet()
			if not peer.was_string_packet():
				continue
			var event: Dictionary = JSON.parse_string(packet.get_string_from_utf8())
			if event.type == "cancel":
				cancels += 1
			if event.type == "commit":
				commits.append(event)
				if drop_commit:
					peer.close()
					return
				peer.send_text(JSON.stringify({"type": "turn", "data": {"ok": true, "source": "cloud", "actions": [], "speech": "Okay."}}))


var failures := 0
var server := Fixture.new()
var voice := Client.new()
var pcm := PackedByteArray()
var scene := {"slide": {"active": true, "index": 1}}


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok:
		failures += 1


func _until(check: Callable) -> bool:
	var deadline := Time.get_ticks_msec() + 3000
	while not check.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	return check.call()


func _image(side: int) -> String:
	var pixels := PackedByteArray()
	pixels.resize(side * side * 3)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in pixels.size():
		pixels[i] = rng.randi() & 255
	var picture := Image.create_from_data(side, side, false, Image.FORMAT_RGB8, pixels)
	return Marshalls.raw_to_base64(picture.save_png_to_buffer())


func _turn(image: String, context: Dictionary) -> void:
	voice.begin_recording()
	voice.feed_recording_pcm16(pcm)
	voice.end_recording(context, image)


func _run() -> void:
	if server.listener.listen(0, "127.0.0.1") != OK:
		quit(1)
		return
	root.add_child(server)
	root.add_child(voice)
	voice.connected = true
	voice._base_url = "http://127.0.0.1:%d" % server.listener.get_local_port()
	voice._live_available = true
	pcm.resize(12000)
	pcm.fill(44)
	if await _until(voice.is_live_ready):
		await _test_turns()
	else:
		_check(false, "loopback connection becomes ready")
	voice.shutdown()
	server.listener.stop()
	print("QA_RESULT failures=%d" % failures)
	quit(failures)


func _test_turns() -> void:
	var image := _image(176)
	_check(image.length() > 65536 and image.length() < 128 * 1024, "fixture crosses the old outbound limit")
	_turn(image, scene)
	_check(await _until(func() -> bool: return not voice.busy) and server.commits.size() == 1 and server.commits[0].slide_image == image and voice.posts.is_empty(), "negotiated slide and PCM share a single live turn")
	_check(voice._live_commit.is_empty(), "the accepted picture is released")
	_turn("", scene)
	_check(await _until(func() -> bool: return not voice.busy) and server.commits.size() == 2 and not server.commits[1].has("slide_image"), "ordinary turns cannot inherit the last picture")
	var large := _image(210)
	_turn(large, scene)
	_check(await _until(func() -> bool: return server.cancels == 1) and voice.posts.size() == 1 and voice.posts[0].slide_image == large, "an oversized image uses HTTP after cancelling the open recording")
	var wide := scene.duplicate(true)
	wide["note"] = "я".repeat(4096)
	_turn(image, wide)
	_check(await _until(func() -> bool: return server.cancels == 2) and voice.posts.size() == 2 and voice.posts[1].context.note == wide.note, "the size limit counts UTF-8 bytes of the full commit")
	server.drop_commit = true
	_turn(image, scene)
	_check(await _until(func() -> bool: return voice.posts.size() == 3) and voice.posts[2].slide_image == image and Marshalls.base64_to_raw(voice.posts[2].audio).slice(44) == pcm, "post-commit disconnect recovers the original PCM and slide together")
	_check(voice._live_commit.is_empty(), "fallback releases the live message")
	server.drop_commit = false
	server.commit_limit = 1048576
	for flag: Variant in [null, "true", false]:
		server.advertised = flag
		voice._retire_live()
		voice._live_retry_at = 0
		var before := voice.posts.size()
		_check(await _until(voice.is_live_ready), "a new connection negotiates its own capabilities")
		_turn(image, scene)
		_check(voice.posts.size() == before + 1 and voice.posts.back().slide_image == image and server.commits.size() == 3, "missing or non-true flags keep slide turns on HTTP")
	server.advertised = true
	voice._retire_live()
	voice._live_retry_at = 0
	_check(await _until(voice.is_live_ready), "a compatible client reconnects")
	var picture := _image(382)
	_check(picture.length() > 500000 and picture.length() < 1048576, "slide resembles a large embedded PPTX picture")
	var posts_before := voice.posts.size()
	_turn(picture, scene)
	_check(await _until(func() -> bool: return not voice.busy) and server.commits.size() == 4 and server.commits.back().slide_image == picture and voice.posts.size() == posts_before, "a negotiated 1 MiB commit carries the complete PNG over WebSocket")
	var exact := {"type": "commit", "context": scene, "slide_image": picture, "pad": ""}
	exact.pad = "a".repeat(1048576 - JSON.stringify(exact).to_utf8_buffer().size())
	_check(voice._live.can_send_slide(exact), "the negotiated limit is inclusive")
	exact.pad += "я"
	_check(not voice._live.can_send_slide(exact), "the full encoded message must fit within 1 MiB")
	for limit: Variant in [null, "1048576", true, 0, -1, 1048575.5, 1048577]:
		server.commit_limit = limit
		voice._retire_live()
		voice._live_retry_at = 0
		if not await _until(voice.is_live_ready):
			_check(false, "legacy limit reconnect")
			return
		_check(voice._live.can_send_slide({"slide_image": image}) and not voice._live.can_send_slide({"slide_image": large}), "missing or invalid limit restores 128 KiB on reconnect (%s)" % str(limit))
	_turn(picture, scene)
	_check(voice.posts.size() == posts_before + 1 and voice.posts.back().slide_image == picture, "fallback keeps the full PNG after reconnect")
	var before := voice.posts.size()
	_turn(image, scene)
	voice.cancel_service_requests()
	_check(voice._live_commit.is_empty() and not voice.busy and voice.posts.size() == before, "cancellation releases the pending slide without an HTTP request")
