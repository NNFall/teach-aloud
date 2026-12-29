extends RefCounted

const BODY_LIMIT: int = 16777216
const HTTP_CHUNKS_PER_POLL := 8
const HTTP_READ_BUDGET := 65536
const PREBUFFER_SECONDS: float = 0.08
const AUDIO_BUFFER_SECONDS: float = 0.4

var response_code: int = 0
var result: int = HTTPRequest.RESULT_SUCCESS
var error_data: Variant = null
var source_mismatch: bool = false
var finished: bool = false
var succeeded: bool = false
var rate: int = 0
var pcm: PackedByteArray = PackedByteArray()

var _http: HTTPClient
var _path: String
var _headers: PackedStringArray
var _payload: String
var _request_sent: bool = false
var _received_headers: bool = false
var _content_length: int = -1
var _bytes_received: int = 0
var _body: PackedByteArray = PackedByteArray()
var _line_cursor: int = 0
var _deadline: int = 0
var _has_signal: bool = false

var _playback: AudioStreamGeneratorPlayback
var _capacity: int = 0
var _submitted: int = 0
var _drain_after: int = 0
var _last_buffered_at: int = 0
var _output_latency: float = 0.0


static func _endpoint(url: String) -> Dictionary:
	# The caller has validated the configured origin. Requests remain bound to it.
	var tls: bool = url.begins_with("https://")
	var address: String = url.substr(8 if tls else 7)
	var path_start: int = address.find("/")
	var authority: String = address if path_start == -1 else address.left(path_start)
	var path := "/speak" if path_start == -1 else address.substr(path_start) + "/speak"
	var host: String = authority.get_slice(":", 0)
	var port_part: String = authority.get_slice(":", 1) if authority.contains(":") else ""
	if authority.begins_with("["):
		var bracket: int = authority.find("]")
		host = authority.substr(1, bracket - 1)
		port_part = authority.substr(bracket + 1).trim_prefix(":")
	var port: int = int(port_part) if not port_part.is_empty() else (443 if tls else 80)
	return {"tls": tls, "authority": authority, "path": path, "host": host, "port": port}


func request(url: String, headers: PackedStringArray, body: Dictionary, timeout: float) -> void:
	var endpoint := _endpoint(url)
	_path = endpoint.path
	_headers = headers.duplicate()
	_headers.append("Host: " + endpoint.authority)
	_headers.append("Accept: application/x-ndjson")
	_headers.append("Accept-Encoding: identity")
	_payload = JSON.stringify(body)
	begin_events(timeout)
	_http = HTTPClient.new()
	_http.read_chunk_size = HTTP_READ_BUDGET
	if _http.connect_to_host(endpoint.host, endpoint.port, TLSOptions.client() if endpoint.tls else null) != OK:
		_fail(HTTPRequest.RESULT_CANT_CONNECT)


func poll() -> void:
	if finished or _deadline == 0:
		return
	if Time.get_ticks_msec() >= _deadline:
		_fail(HTTPRequest.RESULT_TIMEOUT)
		return
	if _http == null:
		return

	var poll_error: int = _http.poll()
	var status: int = _http.get_status()
	if status == HTTPClient.STATUS_CONNECTED and not _request_sent:
		_request_sent = true
		if _http.request(HTTPClient.METHOD_POST, _path, _headers, _payload) != OK:
			_fail(HTTPRequest.RESULT_CONNECTION_ERROR)
		_headers.clear()
		_payload = ""
		return

	if not _received_headers and _http.has_response():
		_received_headers = true
		response_code = _http.get_response_code()
		_content_length = _http.get_response_body_length()
		var headers: Dictionary = _http.get_response_headers_as_dictionary()
		if response_code == 200:
			var content_type: String = ""
			for name: String in headers:
				if name.to_lower() == "content-type":
					content_type = str(headers[name]).get_slice(";", 0).strip_edges().to_lower()
			if content_type != "application/x-ndjson":
				_fail(HTTPRequest.RESULT_REQUEST_FAILED)
				return
		elif response_code >= 200 and response_code < 400:
			_fail()
			return

	if status == HTTPClient.STATUS_BODY:
		# A proxy can deliver many short audio chunks together. Catch up
		# without waiting for more bytes or monopolizing the render frame.
		var before := _bytes_received
		for _index in HTTP_CHUNKS_PER_POLL:
			var chunk := _http.read_response_body_chunk()
			if not chunk.is_empty():
				_consume(chunk)
				if finished:
					return
			var next_status := _http.get_status()
			if next_status == HTTPClient.STATUS_CONNECTED or (_content_length >= 0 and _bytes_received >= _content_length):
				_finish_body()
				return
			if chunk.is_empty() or next_status != HTTPClient.STATUS_BODY or _bytes_received - before >= HTTP_READ_BUDGET:
				break
		return
	if status == HTTPClient.STATUS_CONNECTED and _received_headers:
		_finish_body()
		return
	if poll_error == OK:
		return
	match status:
		HTTPClient.STATUS_CANT_RESOLVE:
			_fail(HTTPRequest.RESULT_CANT_RESOLVE)
		HTTPClient.STATUS_CANT_CONNECT:
			_fail(HTTPRequest.RESULT_CANT_CONNECT)
		HTTPClient.STATUS_TLS_HANDSHAKE_ERROR:
			_fail(HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR)
		_:
			_fail(HTTPRequest.RESULT_CONNECTION_ERROR)


func _finish_body() -> void:
	# A complete HTTP body without a terminal NDJSON event is a protocol error.
	_fail(HTTPRequest.RESULT_REQUEST_FAILED if response_code == 200 else HTTPRequest.RESULT_SUCCESS)


func begin_events(timeout: float) -> void:
	_deadline = Time.get_ticks_msec() + int(timeout * 1000.0)


func accept_event(data: Dictionary) -> void:
	if not finished:
		_consume_event(data)


func _consume(chunk: PackedByteArray) -> void:
	_bytes_received += chunk.size()
	if _bytes_received > BODY_LIMIT:
		_fail(HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED)
		return
	_body.append_array(chunk)
	if response_code != 200:
		return
	var beginning: int = 0
	while true:
		var end: int = _body.find(10, _line_cursor)
		if end == -1:
			_line_cursor = _body.size() - beginning
			if beginning > 0:
				_body = _body.slice(beginning)
			return
		var text: String = _body.slice(beginning, end).get_string_from_utf8().strip_edges()
		if not text.is_empty():
			_consume_event(JSON.parse_string(text))
			if finished:
				return
		beginning = end + 1
		_line_cursor = beginning


func _consume_event(data: Variant) -> void:
	if not data is Dictionary:
		_fail(HTTPRequest.RESULT_REQUEST_FAILED)
		return
	match data.get("type"):
		"start":
			if str(data.get("source", "")) != "cloud":
				source_mismatch = true
				_fail()
				return
			var sample_rate: Variant = data.get("rate")
			if rate != 0 or not (sample_rate is float or sample_rate is int) or sample_rate < 8000 or sample_rate > 48000 or sample_rate != floor(sample_rate):
				_fail(HTTPRequest.RESULT_REQUEST_FAILED)
				return
			rate = int(sample_rate)
		"audio":
			var encoded: Variant = data.get("delta")
			if rate == 0 or not encoded is String or encoded.is_empty():
				_fail(HTTPRequest.RESULT_REQUEST_FAILED)
				return
			var chunk: PackedByteArray = Marshalls.base64_to_raw(encoded)
			if chunk.is_empty():
				_fail(HTTPRequest.RESULT_REQUEST_FAILED)
				return
			if pcm.size() + chunk.size() > BODY_LIMIT:
				_fail(HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED)
				return
			pcm.append_array(chunk)
			if not _has_signal:
				_has_signal = chunk.count(0) < chunk.size()
		"done":
			if rate == 0 or not _has_signal or pcm.size() % 2 != 0:
				_fail(HTTPRequest.RESULT_REQUEST_FAILED)
				return
			succeeded = true
			finished = true
			close()
		"error":
			error_data = data
			if _http == null:
				response_code = str(data.get("code", data.get("status", 0))).to_int()
			_fail()
		_:
			_fail(HTTPRequest.RESULT_REQUEST_FAILED)


func _fail(reason: int = HTTPRequest.RESULT_SUCCESS) -> void:
	result = reason
	finished = true
	if response_code != 0 and response_code != 200 and not _body.is_empty():
		error_data = JSON.parse_string(_body.get_string_from_utf8())
	close()


func close() -> void:
	if _http != null:
		_http.close()
		_http = null
	_body.clear()
	_headers.clear()
	_payload = ""


func ready_to_play() -> bool:
	return _has_signal and (succeeded or pcm.size() >= int(rate * PREBUFFER_SECONDS) * 2)


func start_playback(player: AudioStreamPlayer) -> bool:
	var generator: AudioStreamGenerator = AudioStreamGenerator.new()
	generator.mix_rate_mode = AudioStreamGenerator.MIX_RATE_CUSTOM
	generator.mix_rate = float(rate)
	generator.buffer_length = AUDIO_BUFFER_SECONDS
	player.stream = generator
	player.play()
	_playback = player.get_stream_playback() as AudioStreamGeneratorPlayback
	if _playback == null:
		player.stop()
		return false
	_capacity = _playback.get_frames_available()
	_output_latency = AudioServer.get_output_latency()
	player.set_meta("streamed_speech", self)
	pump_audio()
	return true


func pump_audio() -> void:
	var free_frames: int = _playback.get_frames_available()
	if free_frames < _capacity:
		_last_buffered_at = Time.get_ticks_msec()
	var frames: int = mini(free_frames, (pcm.size() - _submitted) >> 1)
	if frames <= 0:
		return
	var buffer: PackedVector2Array = PackedVector2Array()
	buffer.resize(frames)
	for index: int in frames:
		var sample: float = pcm.decode_s16(_submitted + index * 2) / 32768.0
		buffer[index] = Vector2(sample, sample)
	if _playback.push_buffer(buffer):
		_submitted += frames * 2
		_last_buffered_at = Time.get_ticks_msec()


func sample_position() -> float:
	var queued_frames: int = _capacity - _playback.get_frames_available()
	if queued_frames == 0 and Time.get_ticks_msec() - _last_buffered_at > maxi(30, int(_output_latency * 1000.0)):
		return -1.0
	var mixed_frames: int = (_submitted >> 1) - queued_frames
	return float(mixed_frames) / rate + AudioServer.get_time_since_last_mix() - _output_latency


func drained() -> bool:
	if not succeeded or _submitted != pcm.size() or _playback.get_frames_available() < _capacity:
		return false
	if _drain_after == 0:
		# The final frames have left the generator, but may be in the output mix.
		var tail: float = maxf(0.06, AudioServer.get_output_latency() + AudioServer.get_time_to_next_mix())
		_drain_after = Time.get_ticks_msec() + ceili(tail * 1000.0)
	return Time.get_ticks_msec() >= _drain_after


func length() -> float:
	return float(pcm.size()) / (2.0 * rate) if rate > 0 else 0.0


func replay_audio() -> AudioStreamWAV:
	var wav: AudioStreamWAV = AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.data = pcm
	return wav
