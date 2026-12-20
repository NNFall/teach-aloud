extends Node

# Remote transport only: the OpenAI API key belongs on the server.
signal availability(ok: bool, info: String)
signal turn_received(data: Dictionary)
signal analysis_received(data: Dictionary)
signal speech_started(actor: String)
signal speech_ended(actor: String)
signal failed(kind: String, message: String)
signal retrying(kind: String, attempt: int)
signal audio_devices_changed(inputs: PackedStringArray, outputs: PackedStringArray)

const SPEECH_STREAM := preload("res://scripts/speech_stream.gd")
const SPEECH_RETRY_DELAY_MS: int = 350
const OPERATION_RETRY_DELAY_MS: int = 450
const MAX_RECORD_SECONDS: float = 30.0
const MIN_RECORD_SECONDS: float = 0.20
const MAX_IMAGE_CHARS: int = 4194304
const HEALTH_INTERVAL: float = 10.0
const DEVICE_INTERVAL: float = 1.5
const DEFAULT_DEVICE: String = "Default"

var connected: bool = false
var recording: bool = false
var recording_trigger: String = ""
var busy: bool = false
var can_record: bool = false
var can_speak: bool = false
var can_dialogue: bool = false
var line_feedback_available: bool = false
var cloud_status: String = "unchecked"
var active_backend: String = "cloud"

var _base_url: String = ""
var _session_token: String = ""
var _health_request: HTTPRequest
var _operation_request: HTTPRequest
var _mic_player: AudioStreamPlayer
var _speech_player: AudioStreamPlayer
var _capture: AudioEffectCapture
var _capture_bus: String = ""
var _silent_bus: String = ""
var _capture_ready: bool = false
var _initialized: bool = false
var _closing: bool = false
var _blocked: bool = false
var _health_inflight: bool = false
var _health_elapsed: float = HEALTH_INTERVAL
var _devices_elapsed: float = 0.0
var _last_availability: String = ""
var _input_devices: PackedStringArray = PackedStringArray()
var _output_devices: PackedStringArray = PackedStringArray()
var _input_device: String = DEFAULT_DEVICE
var _output_device: String = DEFAULT_DEVICE
var _capture_no_frames: float = 0.0
var _operation_kind: String = ""
var _operation_endpoint: String = ""
var _operation_json: String = ""
var _operation_timeout: float = 0.0
var _operation_retried: bool = false
var _operation_retry_at: int = 0
var _speech_actor: String = ""
var _speech_stream_available: bool = false
var _speech_uses_stream: bool = false
var _speech_stream: SPEECH_STREAM
var _speech_payload: Dictionary = {}
var _speech_attempt: int = 0
var _speech_retry_at: int = 0
var _playing_actor: String = ""
var _playing_replay: bool = false
var _last_spoken_actor: String = ""
var _last_spoken_audio: AudioStreamWAV
var _discard_speech: bool = false
var _pending_turn: Dictionary = {}
var _slide_index: int = 0
var _recorded_chunks: Array[PackedVector2Array] = []
var _recorded_frames: int = 0
var _recording_limit_reached: bool = false
var _record_rate: int = 0
var _turn_timeout: float = 65.0
var _speech_timeout: float = 45.0
var _slide_timeout: float = 45.0


func setup() -> void:
	if _initialized:
		return
	_initialized = true
	_closing = false
	_ensure_io()
	get_audio_devices()
	var configuration: Dictionary = _read_connection()
	var error: String = str(configuration.get("error", ""))
	if not error.is_empty():
		_report_availability(false, error)
		return
	_base_url = str(configuration.get("url", ""))
	_session_token = str(configuration.get("token", ""))
	_request_health()


func _read_connection() -> Dictionary:
	var url: String = OS.get_environment("TEACH_ALOUD_SERVER_URL").strip_edges()
	var token: String = OS.get_environment("TEACH_ALOUD_SESSION_TOKEN").strip_edges()
	if url.is_empty() and token.is_empty():
		if not FileAccess.file_exists("user://connection.json"):
			return {"error": "Удалённый сервер не настроен. Можно осматривать кабинет; для общения укажите адрес и токен."}
		var file: FileAccess = FileAccess.open("user://connection.json", FileAccess.READ)
		if file == null:
			return {"error": "Не удалось прочитать настройки подключения к серверу."}
		var json: JSON = JSON.new()
		var parse_result: int = json.parse(file.get_as_text())
		file.close()
		if parse_result != OK or not json.data is Dictionary:
			return {"error": "Настройки подключения к серверу заполнены неверно."}
		url = str(json.data.get("url", "")).strip_edges()
		token = str(json.data.get("token", "")).strip_edges()
	if url.is_empty() or token.is_empty():
		return {"error": "Для подключения нужны и адрес удалённого сервера, и токен."}
	var safe_url: String = _validated_url(url)
	if safe_url.is_empty():
		return {"error": "Адрес сервера должен использовать HTTPS. HTTP разрешён только для 127.0.0.1."}
	if token.length() > 256:
		return {"error": "Токен подключения заполнен неверно."}
	for i in token.length():
		if token.unicode_at(i) < 33 or token.unicode_at(i) > 126:
			return {"error": "Токен подключения заполнен неверно."}
	return {"url": safe_url, "token": token}


func _validated_url(value: String) -> String:
	var url: String = value.strip_edges()
	if url.contains("\\") or url.contains("?") or url.contains("#") or url.contains("@"):
		return ""
	var pattern: RegEx = RegEx.new()
	var expr: String = "^(?i:https)://(\\[[0-9a-fA-F:.]+\\]|[a-zA-Z0-9.-]+)(?::([0-9]{1,5}))?(/[^\\s]*)?$"
	if pattern.compile(expr) != OK:
		return ""
	var match_https: RegExMatch = pattern.search(url)
	if match_https != null:
		var port: String = match_https.get_string(2)
		if not port.is_empty() and (int(port) < 1 or int(port) > 65535):
			return ""
		url = "https://" + url.substr(8)
	else:
		var local: RegEx = RegEx.new()
		if local.compile("^http://127\\.0\\.0\\.1(?::([0-9]{1,5}))?(/[^\\s]*)?$") != OK:
			return ""
		var match_local: RegExMatch = local.search(url)
		if match_local == null:
			return ""
		var port: String = match_local.get_string(1)
		if not port.is_empty() and (int(port) < 1 or int(port) > 65535):
			return ""
	while url.ends_with("/"):
		url = url.trim_suffix("/")
	return url


func _ensure_io() -> void:
	if _health_request == null:
		_health_request = HTTPRequest.new()
		_health_request.timeout = 5.0
		_health_request.max_redirects = 0
		add_child(_health_request)
		_health_request.request_completed.connect(_on_health_completed)
	_ensure_operation_request()
	if _speech_player == null:
		_speech_player = AudioStreamPlayer.new()
		add_child(_speech_player)
		_speech_player.finished.connect(_on_speech_finished)
	if _capture_ready:
		return
	_silent_bus = "LeoSilent_%s" % get_instance_id()
	_capture_bus = "LeoCapture_%s" % get_instance_id()
	AudioServer.add_bus(AudioServer.bus_count)
	var silent_index: int = AudioServer.bus_count - 1
	AudioServer.set_bus_name(silent_index, _silent_bus)
	AudioServer.set_bus_mute(silent_index, true)
	AudioServer.add_bus(AudioServer.bus_count)
	var capture_index: int = AudioServer.bus_count - 1
	AudioServer.set_bus_name(capture_index, _capture_bus)
	AudioServer.set_bus_send(capture_index, _silent_bus)
	_capture = AudioEffectCapture.new()
	_capture.buffer_length = 1.0
	AudioServer.add_bus_effect(capture_index, _capture)
	_mic_player = AudioStreamPlayer.new()
	_mic_player.bus = _capture_bus
	_mic_player.stream = AudioStreamMicrophone.new()
	add_child(_mic_player)
	_capture_ready = true


func _ensure_operation_request() -> void:
	if _operation_request != null:
		return
	_operation_request = HTTPRequest.new()
	_operation_request.max_redirects = 0
	_operation_request.body_size_limit = 16777216
	add_child(_operation_request)
	_operation_request.request_completed.connect(_on_operation_completed)


func get_audio_devices() -> Dictionary:
	var inputs: PackedStringArray = AudioServer.get_input_device_list()
	var outputs: PackedStringArray = AudioServer.get_output_device_list()
	if inputs.has(DEFAULT_DEVICE):
		inputs.remove_at(inputs.find(DEFAULT_DEVICE))
	inputs.insert(0, DEFAULT_DEVICE)
	if outputs.has(DEFAULT_DEVICE):
		outputs.remove_at(outputs.find(DEFAULT_DEVICE))
	outputs.insert(0, DEFAULT_DEVICE)
	if inputs != _input_devices or outputs != _output_devices:
		_input_devices = inputs
		_output_devices = outputs
		audio_devices_changed.emit(inputs, outputs)
	return {"inputs": inputs, "outputs": outputs, "input": _input_device, "output": _output_device}


func set_input_device(device: String) -> bool:
	var devices: Dictionary = get_audio_devices()
	if not (devices["inputs"] as PackedStringArray).has(device):
		failed.emit("mic", "Выбранный микрофон недоступен. Обновите список устройств.")
		return false
	if recording:
		cancel_recording()
		failed.emit("mic", "Запись отменена при смене микрофона.")
	AudioServer.input_device = device
	if AudioServer.input_device != device:
		failed.emit("mic", "Не удалось выбрать микрофон. Проверьте устройство.")
		return false
	_input_device = device
	return true


func set_output_device(device: String) -> bool:
	var devices: Dictionary = get_audio_devices()
	if not (devices["outputs"] as PackedStringArray).has(device):
		failed.emit("speak", "Выбранное устройство воспроизведения недоступно. Обновите список.")
		return false
	stop_audio()
	AudioServer.output_device = device
	if AudioServer.output_device != device:
		failed.emit("speak", "Не удалось выбрать устройство воспроизведения.")
		return false
	_output_device = device
	return true


func _check_devices() -> void:
	var old_inputs: PackedStringArray = _input_devices.duplicate()
	var devices: Dictionary = get_audio_devices()
	_handle_device_changes(old_inputs, devices["inputs"], devices["outputs"])


func _handle_device_changes(old_inputs: PackedStringArray, inputs: PackedStringArray, outputs: PackedStringArray) -> void:
	if _input_device != DEFAULT_DEVICE and not inputs.has(_input_device):
		if recording:
			cancel_recording()
		AudioServer.input_device = DEFAULT_DEVICE
		_input_device = DEFAULT_DEVICE
		failed.emit("mic", "Микрофон отключён. Выбрано системное устройство по умолчанию.")
		audio_devices_changed.emit(inputs, outputs)
	elif recording and _input_device == DEFAULT_DEVICE and old_inputs != inputs:
		cancel_recording()
		failed.emit("mic", "Список микрофонов изменился; запись отменена. Проверьте устройство и повторите.")
	if _output_device != DEFAULT_DEVICE and not outputs.has(_output_device):
		failed.emit("speak", "Устройство воспроизведения отключено. Выбрано системное устройство по умолчанию.")
		stop_audio()
		AudioServer.output_device = DEFAULT_DEVICE
		_output_device = DEFAULT_DEVICE
		audio_devices_changed.emit(inputs, outputs)


func _process(delta: float) -> void:
	if _closing:
		return
	if recording:
		var still_held: bool = Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) if recording_trigger == "pointer" else (Input.is_physical_key_pressed(KEY_SPACE) or Input.is_key_pressed(KEY_SPACE))
		if not still_held:
			cancel_recording()
			failed.emit("mic", "Запись отменена: кнопка больше не удерживается.")
		else:
			_drain_capture()
			_capture_no_frames += delta
			if _recorded_frames == 0 and _capture_no_frames > 2.0:
				cancel_recording()
				failed.emit("mic", "Микрофон не передаёт звук. Проверьте устройство и разрешения.")
	_devices_elapsed += delta
	if _devices_elapsed >= DEVICE_INTERVAL:
		_devices_elapsed = 0.0
		_check_devices()
	_process_speech()
	_process_operation_retry()
	if _base_url.is_empty() or _blocked:
		return
	_health_elapsed += delta
	if not _health_inflight and _health_elapsed >= HEALTH_INTERVAL:
		_request_health()


func _headers(json_body: bool = false) -> PackedStringArray:
	var headers: PackedStringArray = PackedStringArray(["X-Leo-Token: " + _session_token])
	if json_body:
		headers.append("Content-Type: application/json")
	return headers


func _request_health() -> void:
	if _closing or _blocked or _base_url.is_empty() or _health_inflight:
		return
	_health_elapsed = 0.0
	var error: int = _health_request.request(_base_url + "/health", _headers(), HTTPClient.METHOD_GET)
	if error == OK:
		_health_inflight = true
	else:
		_report_availability(false, "Не удалось связаться с удалённым сервером.")


func _on_health_completed(result: int, code: int, _headers_received: PackedStringArray, body: PackedByteArray) -> void:
	_health_inflight = false
	if _closing or _blocked:
		return
	if code in [301, 302, 303, 307, 308] or result == HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED:
		_block_service("Сервер перенаправил подключение. В целях защиты токена переход отклонён.")
		return
	if code in [401, 403, 429]:
		_block_service("Сервер отклонил подключение. Проверьте токен и доступ к сервису.")
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200 or body.is_empty():
		_report_availability(false, "Удалённый сервер недоступен. Можно продолжить осматривать кабинет.")
		return
	var json: JSON = JSON.new()
	if json.parse(body.get_string_from_utf8()) != OK or not json.data is Dictionary or not bool(json.data.get("ok", false)):
		_report_availability(false, "Удалённый сервер вернул непонятный ответ.")
		return
	var data: Dictionary = json.data
	if str(data.get("mode", "")) != "cloud" or str(data.get("source", "")) != "cloud":
		_block_service("Сервер не подтвердил требуемый облачный режим.")
		return
	cloud_status = str(data.get("cloud_status", "unchecked"))
	if not bool(data.get("has_key", false)):
		_block_service("На сервере не настроен ключ OpenAI. Общение пока недоступно.")
		return
	if bool(data.get("blocked", false)):
		_block_service(_safe_server_error(code, data))
		return
	_speech_stream_available = data.get("speech_stream", false) == true
	line_feedback_available = data.get("line_feedback", false) == true
	if cloud_status == "available":
		_report_availability(true, "OpenAI подключён; доступ подтверждён ответом.")
	elif cloud_status == "unavailable":
		_report_availability(true, "Сервер доступен, но предыдущий запрос к OpenAI завершился ошибкой.")
	else:
		_report_availability(true, "Сервер подключён; доступ к OpenAI ещё не проверен.")
	_dispatch_pending_turn()


func _block_service(message: String) -> void:
	_blocked = true
	if recording:
		cancel_recording()
		failed.emit("mic", message)
	var denied_kind: String = _operation_kind
	if denied_kind in ["turn", "slide"]:
		_cancel_operation()
		failed.emit(denied_kind, message)
	elif denied_kind == "speak" and not _discard_speech:
		failed.emit("speak", message)
		stop_audio()
	var had_pending_turn: bool = not _pending_turn.is_empty()
	_pending_turn.clear()
	_report_availability(false, message)
	if had_pending_turn:
		failed.emit("turn", message)


func _report_availability(ok: bool, info: String) -> void:
	connected = ok and not _blocked
	can_record = connected
	can_speak = connected
	can_dialogue = connected
	var marker: String = str(connected) + ":" + info
	if marker != _last_availability:
		_last_availability = marker
		availability.emit(connected, info)


func send_text(text: String, context: Dictionary, image: String = "") -> void:
	var cleaned: String = text.strip_edges()
	if cleaned.is_empty():
		failed.emit("turn", "Введите фразу перед отправкой.")
		return
	if cleaned.length() > 1000:
		failed.emit("turn", "Фраза слишком длинная; разделите её на части.")
		return
	if not connected:
		failed.emit("turn", "Сервер ИИ недоступен. Проверьте подключение.")
		return
	if image.length() > MAX_IMAGE_CHARS:
		failed.emit("turn", "Изображение слишком большое для отправки.")
		return
	if recording:
		cancel_recording()
	stop_audio()
	var body: Dictionary = {"text": cleaned, "context": context}
	if not image.is_empty():
		body["slide_image"] = image
	_submit_or_queue_turn(body)


func start_recording(pointer: bool = false) -> void:
	if recording:
		return
	# Pointer mode is called only by the HUD microphone button; both triggers must remain held.
	var held: bool = Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) if pointer else (Input.is_physical_key_pressed(KEY_SPACE) or Input.is_key_pressed(KEY_SPACE))
	if not held:
		return
	if not connected:
		failed.emit("mic", "Голосовой сервер недоступен. Проверьте подключение.")
		return
	if not _capture_ready or not bool(ProjectSettings.get_setting("audio/driver/enable_input", false)):
		failed.emit("mic", "Ввод с микрофона не включён. Проверьте настройки звука.")
		return
	if busy and _operation_kind != "speak":
		failed.emit("mic", "Дождитесь завершения предыдущего запроса.")
		return
	if not _pending_turn.is_empty():
		failed.emit("mic", "Предыдущая реплика ещё отправляется.")
		return
	stop_audio()
	_recorded_chunks.clear()
	_recorded_frames = 0
	_recording_limit_reached = false
	_capture_no_frames = 0.0
	_record_rate = int(AudioServer.get_mix_rate())
	if _record_rate < 8000:
		failed.emit("mic", "Микрофон недоступен. Проверьте устройство и разрешения.")
		return
	_capture.clear_buffer()
	recording_trigger = "pointer" if pointer else "space"
	recording = true
	_mic_player.play()


func _drain_capture() -> void:
	if not recording or _capture == null:
		return
	var available: int = _capture.get_frames_available()
	if available <= 0:
		return
	var limit: int = int(MAX_RECORD_SECONDS * _record_rate)
	var allowed: int = mini(available, maxi(0, limit - _recorded_frames))
	if allowed > 0:
		var chunk: PackedVector2Array = _capture.get_buffer(allowed)
		_recorded_chunks.append(chunk)
		_recorded_frames += chunk.size()
	if _recorded_frames >= limit and not _recording_limit_reached:
		_recording_limit_reached = true
		_mic_player.stop()
		_capture.clear_buffer()
		failed.emit("mic", "Достигнут предел записи — 30 секунд. Отпустите кнопку, чтобы отправить фразу.")


func finish_recording(context: Dictionary, image: String = "") -> void:
	if not recording:
		return
	var still_held: bool = Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) if recording_trigger == "pointer" else (Input.is_physical_key_pressed(KEY_SPACE) or Input.is_key_pressed(KEY_SPACE))
	if still_held:
		return
	_drain_capture()
	recording = false
	recording_trigger = ""
	_mic_player.stop()
	_capture.clear_buffer()
	if image.length() > MAX_IMAGE_CHARS:
		_clear_recording()
		failed.emit("mic", "Изображение слишком большое. Попробуйте без него.")
		return
	if _recorded_frames < int(MIN_RECORD_SECONDS * _record_rate):
		_clear_recording()
		failed.emit("mic", "Запись слишком короткая или пустая. Удерживайте кнопку во время фразы.")
		return
	var encoded: Dictionary = _encode_wav(_recorded_chunks, _record_rate)
	_clear_recording()
	if not bool(encoded.get("audible", false)):
		failed.emit("mic", "Микрофон не передал звук. Проверьте разрешение и устройство.")
		return
	var audio: PackedByteArray = encoded.get("bytes", PackedByteArray())
	if audio.is_empty():
		failed.emit("mic", "Не удалось подготовить запись. Попробуйте ещё раз.")
		return
	var body: Dictionary = {"audio": Marshalls.raw_to_base64(audio), "context": context}
	if not image.is_empty():
		body["slide_image"] = image
	_submit_or_queue_turn(body)


func cancel_recording() -> void:
	if _mic_player != null:
		_mic_player.stop()
	if _capture != null:
		_capture.clear_buffer()
	recording = false
	recording_trigger = ""
	_clear_recording()


func _clear_recording() -> void:
	_recorded_chunks.clear()
	_recorded_frames = 0
	_recording_limit_reached = false


func _submit_or_queue_turn(body: Dictionary) -> void:
	if busy:
		if _operation_kind == "speak" and _pending_turn.is_empty():
			_pending_turn = body
			_discard_speech = true
			return
		failed.emit("turn", "Предыдущий запрос ещё выполняется. Попробуйте ещё раз.")
		return
	_post("turn", "/turn", body, _turn_timeout)


func speak(actor: String, text: String, speed: float = 1.0) -> void:
	stop_audio()
	if actor.is_empty() or text.strip_edges().is_empty() or recording:
		return
	if not connected or _closing or _blocked:
		failed.emit("speak", "Озвучивание недоступно. Реплика показана текстом.")
		return
	if busy:
		failed.emit("speak", "Озвучивание пока занято предыдущим запросом.")
		return
	_speech_actor = actor
	_discard_speech = false
	_speech_uses_stream = _speech_stream_available
	_speech_payload = {"actor": actor, "text": text, "speed": clampf(speed, 0.25, 1.5)}
	if _speech_uses_stream:
		_speech_payload["stream"] = true
	_start_speech_request()


func _start_speech_request() -> void:
	_speech_retry_at = 0
	if _speech_uses_stream:
		_operation_kind = "speak"
		busy = true
		_speech_stream = SPEECH_STREAM.new()
		_speech_stream.request(_base_url, _headers(true), _speech_payload, _speech_timeout)
	else:
		_post("speak", "/speak", _speech_payload, _speech_timeout)


func _process_speech() -> void:
	if _speech_retry_at != 0 and Time.get_ticks_msec() >= _speech_retry_at:
		if _blocked or not connected:
			_on_speech_failure(0, null, HTTPRequest.RESULT_CONNECTION_ERROR)
			return
		_start_speech_request()

	var stream: SPEECH_STREAM = _speech_stream
	if stream == null:
		return
	stream.poll()
	if stream.finished and not stream.succeeded:
		_on_speech_failure(stream.response_code, stream.error_data, stream.result, stream.source_mismatch)
		return
	if _playing_actor.is_empty():
		if not stream.ready_to_play():
			return
		if not stream.start_playback(_speech_player):
			_on_speech_failure(200, null, HTTPRequest.RESULT_REQUEST_FAILED)
			return
		_playing_actor = _speech_actor
		speech_started.emit(_playing_actor)
		return
	stream.pump_audio()
	if stream.drained():
		_last_spoken_actor = _playing_actor
		_last_spoken_audio = stream.replay_audio()
		_reset_speech_request()
		_end_playback()
		_confirm_cloud_response()


func _reset_speech_request() -> void:
	if _speech_stream != null:
		_speech_stream.close()
		_speech_stream = null
	_speech_actor = ""
	_speech_payload.clear()
	_speech_uses_stream = false
	_speech_retry_at = 0
	_speech_attempt = 0
	_discard_speech = false
	if _operation_kind == "speak":
		_reset_operation()


func stop_audio() -> void:
	if _operation_kind == "speak":
		if _speech_stream != null or _speech_retry_at != 0:
			_reset_speech_request()
		else:
			# The shared legacy HTTP request can still return before a queued turn.
			_discard_speech = true
	_end_playback()


func _end_playback() -> void:
	if not _playing_actor.is_empty():
		_speech_player.stop()
		_speech_player.remove_meta("streamed_speech")
		var actor: String = _playing_actor
		_playing_actor = ""
		_playing_replay = false
		speech_ended.emit(actor)


func _on_speech_finished() -> void:
	if _speech_stream != null:
		return
	var actor: String = _playing_actor
	var replaying: bool = _playing_replay
	_playing_actor = ""
	_playing_replay = false
	if not actor.is_empty():
		if not replaying:
			_last_spoken_actor = actor
			_last_spoken_audio = _speech_player.stream as AudioStreamWAV
		speech_ended.emit(actor)


func last_spoken_actor() -> String:
	return _last_spoken_actor


func playing_speech() -> bool:
	return not _playing_actor.is_empty()


func current_speaker() -> String:
	return _playing_actor


func speech_player(actor: String) -> AudioStreamPlayer:
	return _speech_player if not actor.is_empty() and actor == _playing_actor else null


func is_replay() -> bool:
	return _playing_replay


func speech_length() -> float:
	if _speech_stream != null:
		return _speech_stream.length()
	return _speech_player.stream.get_length() if _speech_player != null and _speech_player.stream != null else 0.0


func replay_last() -> bool:
	if _closing or recording or busy or _last_spoken_audio == null:
		return false
	if not _playing_actor.is_empty() and not _playing_replay:
		return false
	return _play_stream(_last_spoken_audio, _last_spoken_actor, true)


func analyze_slide(image: String, index: int) -> void:
	if image.is_empty() or image.length() > MAX_IMAGE_CHARS:
		failed.emit("slide", "Не удалось подготовить изображение слайда.")
		return
	if not connected:
		failed.emit("slide", "Анализ слайда недоступен без подключения к серверу.")
		return
	if busy or recording:
		failed.emit("slide", "Дождитесь завершения предыдущего действия.")
		return
	_slide_index = index
	_post("slide", "/slide", {"image": image}, _slide_timeout)


func _post(kind: String, endpoint: String, body: Dictionary, timeout: float) -> void:
	if _closing or _blocked or not connected:
		if kind == "speak":
			_reset_speech_request()
		failed.emit(kind, "Сервер ИИ недоступен. Проверьте подключение.")
		return
	_operation_kind = kind
	_operation_endpoint = endpoint
	_operation_json = JSON.stringify(body)
	_operation_timeout = timeout
	_operation_retried = false
	busy = true
	_send_operation()


func _send_operation() -> void:
	_operation_retry_at = 0
	_ensure_operation_request()
	_operation_request.timeout = _operation_timeout
	var error: int = _operation_request.request(_base_url + _operation_endpoint, _headers(true), HTTPClient.METHOD_POST, _operation_json)
	if error == OK:
		return
	var result: int = HTTPRequest.RESULT_REQUEST_FAILED
	match error:
		ERR_CANT_CONNECT: result = HTTPRequest.RESULT_CANT_CONNECT
		ERR_CANT_RESOLVE: result = HTTPRequest.RESULT_CANT_RESOLVE
	if _operation_kind == "speak":
		_reset_operation()
		_on_speech_failure(0, null, result)
	else:
		_on_operation_failure(0, null, result)


func _process_operation_retry() -> void:
	if _operation_retry_at == 0 or Time.get_ticks_msec() < _operation_retry_at:
		return
	if _blocked or not connected:
		_on_operation_failure(0, null, HTTPRequest.RESULT_CANT_CONNECT)
	else:
		_send_operation()


func _reset_operation() -> void:
	_operation_kind = ""
	_operation_endpoint = ""
	_operation_json = ""
	_operation_timeout = 0.0
	_operation_retry_at = 0
	_operation_retried = false
	busy = false


func _cancel_operation() -> void:
	if _operation_request != null:
		# A deferred completion from the retired request must never reach the next operation.
		_operation_request.request_completed.disconnect(_on_operation_completed)
		_operation_request.cancel_request()
		_operation_request.queue_free()
		_operation_request = null
	_reset_operation()


func cancel_service_requests() -> void:
	cancel_recording()
	_pending_turn.clear()
	_reset_speech_request()
	_cancel_operation()
	_end_playback()


func _on_operation_completed(result: int, code: int, _headers_received: PackedStringArray, body: PackedByteArray) -> void:
	if _closing or _operation_kind.is_empty() or _operation_retry_at != 0:
		return
	var kind: String = _operation_kind
	var parsed: Variant = null
	if result == HTTPRequest.RESULT_SUCCESS and not body.is_empty():
		var json: JSON = JSON.new()
		if json.parse(body.get_string_from_utf8()) == OK:
			parsed = json.data
	if result != HTTPRequest.RESULT_SUCCESS or code < 200 or code >= 300 or not parsed is Dictionary or not bool(parsed.get("ok", false)):
		if kind == "speak":
			_reset_operation()
			_on_speech_failure(code, parsed, result)
		else:
			_on_operation_failure(code, parsed, result)
		return
	_reset_operation()
	var data: Dictionary = parsed
	if str(data.get("source", "")) != "cloud":
		if kind == "speak":
			_on_speech_failure(code, parsed, result, true)
			return
		var source_error: String = "Ответ сервера не подтверждает облачный режим."
		_block_service(source_error)
		failed.emit(kind, source_error)
		return
	_confirm_cloud_response()
	match kind:
		"turn":
			if not data.get("actions", []) is Array or not data.get("speech", "") is String:
				failed.emit("turn", "Сервер вернул непонятный ответ.")
			else:
				turn_received.emit(data)
		"speak":
			var actor: String = _speech_actor
			var discarded: bool = _discard_speech or recording or _blocked
			_reset_speech_request()
			if not discarded:
				var bytes: PackedByteArray = Marshalls.base64_to_raw(str(data.get("audio", "")))
				if not _play_wav(bytes, actor):
					failed.emit("speak", "Не удалось воспроизвести ответ. Реплика показана текстом.")
		"slide":
			data["index"] = _slide_index
			analysis_received.emit(data)
	_dispatch_pending_turn()


func _on_operation_failure(code: int, data: Variant, result: int) -> void:
	var kind: String = _operation_kind
	var blocked: bool = _is_blocked_error(code, data, result)
	if kind in ["turn", "slide"] and not _operation_retried and connected and not _blocked and not blocked and _can_retry_operation(code, data, result):
		_operation_retried = true
		_operation_retry_at = Time.get_ticks_msec() + OPERATION_RETRY_DELAY_MS
		retrying.emit(kind, 1)
		return

	_reset_operation()
	var message: String = _safe_server_error(code, data, result)
	if blocked:
		_block_service(message)
	elif code >= 500:
		_recheck_service(message)
	failed.emit(kind, message)
	_dispatch_pending_turn()


func _can_retry_operation(code: int, data: Variant, result: int) -> bool:
	# A read error can arrive after the service accepted the original POST.
	if code == 0:
		return result in [HTTPRequest.RESULT_CANT_CONNECT, HTTPRequest.RESULT_CANT_RESOLVE]
	return code == 409 and result == HTTPRequest.RESULT_SUCCESS and data is Dictionary \
		and not bool(data.get("ok", false)) and str(data.get("error", "")).to_lower().contains("busy")


func _on_speech_failure(code: int, data: Variant, result: int, source_mismatch: bool = false) -> void:
	var blocked: bool = source_mismatch or _is_blocked_error(code, data, result)
	var discarded: bool = _discard_speech or _closing
	if not blocked and not discarded and connected and not _blocked and _playing_actor.is_empty() and _speech_attempt == 0 and _can_retry_speech(code, data, result):
		if _speech_stream != null:
			_speech_stream.close()
			_speech_stream = null
		_speech_attempt = 1
		_speech_retry_at = Time.get_ticks_msec() + SPEECH_RETRY_DELAY_MS
		_operation_kind = "speak"
		busy = true
		retrying.emit("speak", _speech_attempt)
		return

	var message: String = _safe_server_error(code, data, result)
	if source_mismatch:
		message = "Ответ сервера не подтверждает облачный режим."
	elif code == 200 and result == HTTPRequest.RESULT_REQUEST_FAILED:
		message = "Не удалось воспроизвести ответ. Реплика показана текстом."
	_reset_speech_request()
	if blocked:
		_block_service(message)
	elif code >= 500:
		_recheck_service(message)
	if not discarded:
		failed.emit("speak", message)
	_end_playback()
	_dispatch_pending_turn()


func _can_retry_speech(code: int, data: Variant, result: int) -> bool:
	if code in [409, 503]:
		return result == HTTPRequest.RESULT_SUCCESS and data is Dictionary
	if code != 0 and code != 200:
		return false
	return result in [HTTPRequest.RESULT_CANT_CONNECT, HTTPRequest.RESULT_CANT_RESOLVE, HTTPRequest.RESULT_CONNECTION_ERROR, HTTPRequest.RESULT_NO_RESPONSE, HTTPRequest.RESULT_TIMEOUT]


func _confirm_cloud_response() -> void:
	cloud_status = "available"
	_report_availability(true, "OpenAI подключён; доступ подтверждён ответом.")


func _recheck_service(message: String) -> void:
	# Verify the server's sticky block before allowing any new request.
	_report_availability(false, message)
	if _health_inflight:
		_health_request.cancel_request()
		_health_inflight = false
	_request_health()


func _dispatch_pending_turn() -> void:
	if _closing or _blocked or _pending_turn.is_empty() or busy or not connected:
		return
	var next: Dictionary = _pending_turn
	_pending_turn = {}
	_post("turn", "/turn", next, _turn_timeout)


func _is_blocked_error(code: int, data: Variant, result: int) -> bool:
	if code in [301, 302, 303, 307, 308, 401, 403, 429] or result == HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED:
		return true
	if data is Dictionary:
		if bool(data.get("blocked", false)):
			return true
		var detail: String = str(data.get("error", "")).to_lower()
		return detail.contains("region") or detail.contains("регион") or detail.contains("api key") or detail.contains("ключ openai") or detail.contains("quota") or detail.contains("квот") or detail.contains("restricted") or detail.contains("forbidden") or detail.contains("unauthorized") or detail.contains("access denied")
	return false


func _safe_server_error(code: int, data: Variant, result: int = HTTPRequest.RESULT_SUCCESS) -> String:
	if code in [301, 302, 303, 307, 308] or result == HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED:
		return "Сервер перенаправил запрос. В целях защиты токена переход отклонён."
	if result == HTTPRequest.RESULT_TIMEOUT:
		return "Сервер не ответил вовремя. Повторите попытку позже."
	if result != HTTPRequest.RESULT_SUCCESS:
		return "Нет связи с сервером. Проверьте подключение."
	if code in [401, 403]:
		return "Сервер отклонил подключение. Проверьте токен и доступ к сервису."
	if code == 429:
		return "Сервис временно ограничил запросы. Повторите попытку позже."
	if code == 413:
		return "Запись или изображение слишком большие. Сократите запись или уменьшите изображение."
	if data is Dictionary:
		var detail: String = str(data.get("error", "")).to_lower()
		if detail.contains("region") or detail.contains("регион") or detail.contains("restricted"):
			return "Облачный ИИ OpenAI недоступен из текущего региона подключения."
		if detail.contains("key") or detail.contains("ключ"):
			return "Ключ OpenAI на сервере отсутствует или не принят."
		if detail.contains("quota") or detail.contains("квот"):
			return "Достигнут лимит OpenAI. Проверьте доступ и оплату на сервере."
		if detail.contains("timed out"):
			return "Сервер не ответил вовремя. Попробуйте позже."
	return "Сервер ИИ не смог выполнить запрос. Попробуйте позже."


func _encode_wav(chunks: Array[PackedVector2Array], input_rate: int) -> Dictionary:
	if input_rate < 8000 or chunks.is_empty():
		return {"audible": false, "bytes": PackedByteArray()}
	var total: int = 0
	for chunk: PackedVector2Array in chunks:
		total += chunk.size()
	var output_rate: int = mini(input_rate, 48000)
	var step: float = float(input_rate) / float(output_rate)
	var samples: int = ceili(float(total) / step)
	var pcm: PackedByteArray = PackedByteArray()
	pcm.resize(44 + samples * 2)
	_write_ascii(pcm, 0, "RIFF")
	pcm.encode_u32(4, 36 + samples * 2)
	_write_ascii(pcm, 8, "WAVEfmt ")
	pcm.encode_u32(16, 16)
	pcm.encode_u16(20, 1)
	pcm.encode_u16(22, 1)
	pcm.encode_u32(24, output_rate)
	pcm.encode_u32(28, output_rate * 2)
	pcm.encode_u16(32, 2)
	pcm.encode_u16(34, 16)
	_write_ascii(pcm, 36, "data")
	pcm.encode_u32(40, samples * 2)
	var source_index: int = 0
	var next_source: float = 0.0
	var output_index: int = 0
	var peak: float = 0.0
	for chunk: PackedVector2Array in chunks:
		for frame: Vector2 in chunk:
			if source_index >= int(next_source) and output_index < samples:
				var mono: float = clampf((frame.x + frame.y) * 0.5, -1.0, 1.0)
				peak = maxf(peak, absf(mono))
				pcm.encode_s16(44 + output_index * 2, int(round(mono * 32767.0)))
				output_index += 1
				next_source += step
			source_index += 1
	if output_index != samples:
		pcm.resize(44 + output_index * 2)
		pcm.encode_u32(4, 36 + output_index * 2)
		pcm.encode_u32(40, output_index * 2)
	return {"audible": peak > 0.0001, "bytes": pcm}


func _write_ascii(target: PackedByteArray, offset: int, value: String) -> void:
	var bytes: PackedByteArray = value.to_ascii_buffer()
	for i in bytes.size():
		target[offset + i] = bytes[i]


func _play_wav(bytes: PackedByteArray, actor: String) -> bool:
	if bytes.size() < 44 or bytes.slice(0, 4).get_string_from_ascii() != "RIFF" or bytes.slice(8, 12).get_string_from_ascii() != "WAVE":
		return false
	var index: int = 12
	var channels: int = 0
	var sample_rate: int = 0
	var format: int = 0
	var bits: int = 0
	var samples: PackedByteArray = PackedByteArray()
	while index + 8 <= bytes.size():
		var chunk_id: String = bytes.slice(index, index + 4).get_string_from_ascii()
		var length: int = int(bytes.decode_u32(index + 4))
		var start: int = index + 8
		if length < 0 or length > bytes.size() - start:
			return false
		if chunk_id == "fmt " and length >= 16:
			format = bytes.decode_u16(start)
			channels = bytes.decode_u16(start + 2)
			sample_rate = int(bytes.decode_u32(start + 4))
			bits = bytes.decode_u16(start + 14)
		elif chunk_id == "data":
			samples = bytes.slice(start, start + length)
		index = start + length + (length % 2)
	if format != 1 or bits != 16 or channels not in [1, 2] or sample_rate < 8000 or sample_rate > 48000:
		return false
	if samples.is_empty() or samples.size() % (2 * channels) != 0 or samples.count(0) == samples.size():
		return false
	var stream: AudioStreamWAV = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = sample_rate
	stream.stereo = channels == 2
	stream.data = samples
	return _play_stream(stream, actor, false)


func _play_stream(stream: AudioStreamWAV, actor: String, replaying: bool) -> bool:
	if _speech_player == null:
		return false
	stop_audio()
	_speech_player.stream = stream
	_playing_actor = actor
	_playing_replay = replaying
	_speech_player.play()
	if not _speech_player.playing:
		_playing_actor = ""
		_playing_replay = false
		return false
	speech_started.emit(actor)
	return true



func shutdown() -> void:
	if _closing:
		return
	_closing = true
	cancel_service_requests()
	_last_spoken_actor = ""
	_last_spoken_audio = null
	if _health_request != null:
		_health_request.cancel_request()
	connected = false
	can_record = false
	can_speak = false
	can_dialogue = false
	_session_token = ""
	_base_url = ""
	if _capture_ready:
		var capture_index: int = AudioServer.get_bus_index(_capture_bus)
		if capture_index >= 0:
			AudioServer.remove_bus(capture_index)
		var silent_index: int = AudioServer.get_bus_index(_silent_bus)
		if silent_index >= 0:
			AudioServer.remove_bus(silent_index)
		_capture_ready = false


func _exit_tree() -> void:
	shutdown()
