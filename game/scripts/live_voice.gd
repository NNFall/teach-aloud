extends RefCounted

const RATE := 24000
const PACKET_BYTES := 3840
const DEFAULT_COMMIT_BYTES := 128 * 1024
const MAX_COMMIT_BYTES := 1024 * 1024
const HANDSHAKE_MS := 5000
const PING_MS := 20000
const PONG_MS := 10000

var _peer: WebSocketPeer
var _ready := false
var _slide_image := false
var _slide_commit_bytes := DEFAULT_COMMIT_BYTES
var _ready_deadline := 0
var _ping_at := 0
var _pong_deadline := 0


func open(base_url: String, headers: PackedStringArray) -> bool:
	close()
	var endpoint := ""
	var tls: TLSOptions
	# The caller has validated the configured origin. Preserve any proxy path.
	if base_url.begins_with("https://"):
		endpoint = "wss://" + base_url.substr(8) + "/live"
		tls = TLSOptions.client()
	elif base_url == "http://127.0.0.1" or base_url.begins_with("http://127.0.0.1:") or base_url.begins_with("http://127.0.0.1/"):
		endpoint = "ws://" + base_url.substr(7) + "/live"
	else:
		return false
	_peer = WebSocketPeer.new()
	var requested := headers.duplicate()
	requested.append("X-Teach-Aloud-Slide: 1")
	_peer.handshake_headers = requested
	_peer.inbound_buffer_size = 1048576
	# Leave room for the last PCM packets and framing ahead of the commit.
	_peer.outbound_buffer_size = MAX_COMMIT_BYTES + 128 * 1024
	if _peer.connect_to_url(endpoint, tls) != OK:
		close()
		return false
	_ready_deadline = Time.get_ticks_msec() + HANDSHAKE_MS
	return true


func poll(keepalive: bool) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	if _peer == null:
		return events
	_peer.poll()
	var now := Time.get_ticks_msec()
	while _peer.get_available_packet_count() > 0:
		var packet := _peer.get_packet()
		if not _peer.was_string_packet():
			close()
			break
		var event: Variant = JSON.parse_string(packet.get_string_from_utf8())
		if not event is Dictionary:
			close()
			break
		match event.get("type"):
			"ready":
				if _ready or event.get("rate") != RATE:
					close()
					break
				_ready = true
				var slides: Variant = event.get("slide_image", false)
				_slide_image = slides is bool and slides
				var limit: Variant = event.get("max_slide_commit_bytes")
				if _slide_image and (limit is int or limit is float) and limit > 0 and limit <= MAX_COMMIT_BYTES and limit == int(limit):
					_slide_commit_bytes = int(limit)
				_ping_at = now + PING_MS
				_peer.handshake_headers = PackedStringArray()
			"pong":
				_pong_deadline = 0
			_:
				events.append(event)
	if _peer == null:
		return events
	var state := _peer.get_ready_state()
	if not keepalive:
		# The server processes commands in order and can be busy with the provider.
		_pong_deadline = 0
	if state == WebSocketPeer.STATE_CLOSED or (not _ready and now >= _ready_deadline) or (_pong_deadline != 0 and now >= _pong_deadline):
		close()
	elif keepalive and is_ready() and now >= _ping_at:
		if send({"type": "ping"}):
			_ping_at = now + PING_MS
			_pong_deadline = now + PONG_MS
		else:
			close()
	return events


func is_ready() -> bool:
	return _ready and _peer != null and _peer.get_ready_state() == WebSocketPeer.STATE_OPEN


func can_send_slide(commit: Dictionary) -> bool:
	if not _slide_image or str(commit.slide_image).length() > _slide_commit_bytes:
		return false
	# The limit covers the complete UTF-8 message, not just the base64 data.
	return JSON.stringify(commit).to_utf8_buffer().size() <= _slide_commit_bytes


func is_opening_or_open() -> bool:
	return _peer != null and _peer.get_ready_state() in [WebSocketPeer.STATE_CONNECTING, WebSocketPeer.STATE_OPEN]


func send(event: Dictionary) -> bool:
	return is_ready() and _peer.send_text(JSON.stringify(event)) == OK


func send_pcm(pcm: PackedByteArray) -> bool:
	return is_ready() and _peer.send(pcm, WebSocketPeer.WRITE_MODE_BINARY) == OK


func close() -> void:
	if _peer != null:
		_peer.close()
		_peer = null
	_ready = false
	_slide_image = false
	_slide_commit_bytes = DEFAULT_COMMIT_BYTES
	_pong_deadline = 0
