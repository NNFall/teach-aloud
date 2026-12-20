extends Node

# The private coach works from accepted text. It never requests microphone access
# and cannot submit a teacher turn, choose a pupil, or execute a classroom action.
const CARD := preload("res://scripts/line_card.gd")
const DISPLAY_SECONDS := 22.0
const MAX_CHARS := 340
const MAX_RESPONSE := 12288

var card: Control
var _game
var _request: HTTPRequest
var _pending: Dictionary = {}
var _serial := 0
var _time_left := 0.0
var _notice_at := -60000


func setup(game: Node) -> void:
	_game = game
	name = "FeedbackController"
	card = CARD.new()
	card.name = "LineCard"
	_game.ui.add_child(card)
	card.setup(_game)
	_game.session.turn_recorded.connect(_turn)
	_game.session.practice_started.connect(reset)
	_game.ui.option.connect(_option_changed)


func _enabled() -> bool:
	var voice = _game.voice
	return (not _game._test_mode and bool(_game._options.get("ai", false))
		and bool(_game._options.get("line_feedback", true))
		and voice.connected and not voice._closing and not voice._blocked
		and voice.get("line_feedback_available") == true)


func _option_changed(key: String, value: Variant) -> void:
	if key in ["ai", "line_feedback"] and not bool(value):
		reset()


func _process(delta: float) -> void:
	if _time_left > 0.0 and card.is_visible_in_tree() and not _game.ui.is_menu() and _game._in_focus:
		_time_left -= delta
		if _time_left <= 0.0:
			card.clear_result()


func reset() -> void:
	_serial += 1
	_pending.clear()
	_time_left = 0.0
	if is_instance_valid(card):
		card.clear_result()
	if is_instance_valid(_request):
		_request.cancel_request()
		_request.queue_free()
		_request = null


func _turn(row: Dictionary) -> void:
	if row.get("role") not in ["teacher", "recognition"]:
		return
	_serial += 1
	_pending.clear()
	_time_left = 0.0
	card.clear_result()
	if (row.get("role") != "teacher" or row.get("mode") not in ["independent", "with_hint"]
			or row.get("input") not in ["voice", "text"] or row.get("uncertain", false) or not _enabled()):
		return
	var text := str(row.get("text", "")).strip_edges()
	if text.is_empty() or text.length() > MAX_CHARS:
		return
	var context: Dictionary = _game.guide.practice_context()
	var turns: Array = _game.coach._turns(context.get("recent_turns", []))
	# Guide receives the signal first. Keep exactly one copy of this phrase.
	if not turns.is_empty() and turns.back().role == "teacher":
		turns.pop_back()
	_pending = {
		"mode": "line", "text": _game.coach._line(text, MAX_CHARS),
		"lesson": _game.coach._line(context.get("lesson"), 220),
		"turns": turns.slice(maxi(0, turns.size() - 4)), "scene": _game.coach._scene_context(),
	}
	_dispatch()


func _dispatch() -> void:
	if is_instance_valid(_request) or _pending.is_empty():
		return
	if not _enabled():
		_pending.clear()
		return
	var payload := _pending
	_pending = {}
	var request := HTTPRequest.new()
	request.timeout = 36.0
	request.max_redirects = 0
	request.body_size_limit = MAX_RESPONSE
	add_child(request)
	_request = request
	request.request_completed.connect(_finished.bind(request, _serial), CONNECT_ONE_SHOT)
	if _send(request, payload) != OK:
		_request = null
		request.queue_free()
		_unavailable()


func _send(request: HTTPRequest, payload: Dictionary) -> Error:
	return _game.coach._send_request(request, payload)


func _finished(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray,
		request: HTTPRequest, serial: int) -> void:
	if request != _request:
		return
	_request = null
	request.queue_free()
	if serial != _serial or not _enabled():
		_dispatch()
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200 or body.size() > MAX_RESPONSE:
		_unavailable()
		return
	var json := JSON.new()
	if json.parse(body.get_string_from_utf8()) != OK or not _display(json.data):
		_unavailable()


func _display(data: Variant) -> bool:
	if not data is Dictionary or data.get("mode") != "line" or data.get("source") != "cloud" or data.get("ok") != true:
		return false
	if data.get("skip", false) == true:
		return true
	var original: String = _game.coach._line(data.get("original"), MAX_CHARS)
	var correction: String = _game.coach._line(data.get("correction"), MAX_CHARS)
	var advice: String = _game.coach._line(data.get("advice"), 160)
	if original.is_empty() or correction.is_empty() or not data.get("changed") is bool:
		return false
	card.show_result(original, correction, advice, data.changed)
	_time_left = DISPLAY_SECONDS
	return true


func _unavailable() -> void:
	if Time.get_ticks_msec() - _notice_at >= 60000:
		_notice_at = Time.get_ticks_msec()
		_game.ui.notify("Разбор фразы недоступен. Урок можно продолжить.", 3.0)
