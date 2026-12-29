extends Control

const PAPER := Color(0.985, 0.975, 0.935, 0.98)
const INK := Color(0.12, 0.22, 0.19)
const GREEN := Color(0.14, 0.40, 0.30)
const MUTED := Color(0.31, 0.39, 0.35)
const LINE := Color(0.80, 0.84, 0.76)
const TURN_LIMIT := 12
const RESPONSE_LIMIT := 12288
const REVIEW_MODES := ["independent", "with_hint", "cloud", "voice", "text", "typed"]
const CARD_GAP := 7

var _game
var _request: HTTPRequest
var _mode := ""
var _run_id := -1
var _selection: Variant = []
var _hint_prompt := ""
var _mark_hint_on_show := false
var _card: PanelContainer
var _header: HBoxContainer
var _heading: Label
var _close_button: Button
var _scroll: ScrollContainer
var _content: VBoxContainer
var _hint_words_label: Label
var _hint_words_selected := false
var _bold: FontVariation
var _word_pattern := RegEx.new()
var _unprintable_pattern := RegEx.new()


func setup(game: Node) -> void:
	_game = game
	name = "Coach"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_ALWAYS
	_word_pattern.compile("^[a-z]+(?:[-'][a-z]+)*(?: [a-z]+(?:[-'][a-z]+)*){0,2}$")
	_unprintable_pattern.compile("[\\p{C}\\p{Z}]")
	_build_card()
	hide()
	get_viewport().size_changed.connect(_resize)
	_game.session.turn_recorded.connect(_turn_recorded)
	_game.ui.option.connect(_option_changed)
	_resize()


func hint() -> void:
	_toggle("hint")


func review() -> void:
	_toggle("review")


func visible_bounds() -> Rect2:
	return _card.get_global_rect() if is_instance_valid(_card) and _card.is_visible_in_tree() else Rect2()


func _process(_delta: float) -> void:
	if _mode.is_empty():
		return
	if not _request_is_current():
		_close()
		return
	_sync_visibility()


func _toggle(mode: String) -> void:
	var closing := mode == _mode
	_close()
	if closing:
		return
	if not _ai_enabled():
		_game.ui.notify("Включи ИИ в настройках, чтобы обратиться к помощнику.")
		return
	var context := _practice_context()
	var lesson := _line(context.get("lesson"), 220)
	var prompt := ""
	if mode == "hint":
		prompt = _line(context.get("prompt"), 150)
		if not prompt.is_empty():
			lesson = _line((lesson + " " + prompt).strip_edges(), 220)
	var words := _words(context.get("words"))
	var finished_mini := mode == "review" and bool(context.get("mini", false)) and bool(context.get("completed", false))
	var selected_turns: Variant = context.get("turns") if finished_mini else context.get("recent_turns", context.get("turns"))
	var turns := _turns(selected_turns)
	var examples: Array[String] = []
	var hinted := 0
	for turn: Dictionary in turns:
		if turn["role"] == "teacher" and turn["mode"] in REVIEW_MODES and not turn.get("uncertain", false):
			examples.push_back(turn["text"])
			if turn["mode"] == "with_hint":
				hinted += 1
	if mode == "review":
		if examples.is_empty():
			_game.ui.notify("Скажи или напиши пару фраз ученикам, чтобы получить разбор.")
			return
		if not bool(context.get("completed", false)) and examples.size() < 2:
			_game.ui.notify("Скажи или напиши ещё одну фразу, чтобы получить разбор.")
			return
	elif lesson.is_empty() and turns.is_empty():
		_game.ui.notify("Выбери урок или начни разговор с учеником, чтобы получить подсказку.")
		return
	if lesson.is_empty():
		lesson = "Разговор на уроке робототехники."
	var voice = _game.voice
	if _game._test_mode or voice._base_url.is_empty() or voice._blocked or voice._closing:
		_game.ui.notify("Помощнику нужно подключение к серверу игры.")
		return
	_mode = mode
	_run_id = int(context.get("id", -1))
	_selection = context.get("words", [])
	_hint_prompt = prompt
	_show_loading()
	var request := HTTPRequest.new()
	request.timeout = 40.0
	request.max_redirects = 0
	request.body_size_limit = RESPONSE_LIMIT
	add_child(request)
	_request = request
	request.request_completed.connect(_request_completed.bind(request, words, examples, hinted), CONNECT_ONE_SHOT)
	var payload := {"mode": mode, "lesson": lesson, "words": words, "turns": turns, "scene": _scene_context()}
	if _send_request(request, payload) != OK:
		_report_failure("Не удалось связаться с помощником. Попробуй ещё раз.")


func _send_request(request: HTTPRequest, payload: Dictionary) -> Error:
	var voice = _game.voice
	return request.request(voice._base_url + "/coach", voice._headers(true), HTTPClient.METHOD_POST, JSON.stringify(payload))


func _practice_context() -> Dictionary:
	return _game.guide.practice_context()


func _ai_enabled() -> bool:
	return bool(_game._options.get("ai", false))


func _request_is_current() -> bool:
	var context := _practice_context()
	return (_ai_enabled() and context.get("id", -1) == _run_id and context.get("words", []) == _selection
		and (_mode != "hint" or _line(context.get("prompt"), 150) == _hint_prompt))


func _scene_context() -> Dictionary:
	var at_bench: bool = _game.session.has_method("in_demo") and _game.session.in_demo()
	var slide: Dictionary = {} if at_bench else _game.slides.context()
	var title := _line(slide.get("title"), 84) if slide.get("active", false) else ""
	return {
		"holding": _line(_game.world.held_by("teacher"), 48),
		"pointed": "robot_lab" if at_bench else _line(_game.interaction.pointed, 48),
		"slide": title,
		"active_student": _line(_game.session.active_student, 8),
		"showing": bool(_game.interaction.showing),
	}


func _words(entries: Variant) -> Array[String]:
	var result: Array[String] = []
	if not entries is Array and not entries is PackedStringArray:
		return result
	for entry: Variant in entries:
		var word := _line(entry, 64).to_lower().replace("’", "'")
		if word.length() <= 28 and not result.has(word) and _word_pattern.search(word) != null:
			result.push_back(word)
		if result.size() == 2:
			break
	return result


func _turns(entries: Variant) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not entries is Array:
		return result
	for entry: Variant in entries:
		if not entry is Dictionary:
			continue
		var role := _line(entry.get("role"), 12)
		var actor := _line(entry.get("actor"), 8)
		var text := _line(entry.get("text"), 340)
		if role not in ["teacher", "student"] or actor not in ["leo", "max"] or text.is_empty():
			continue
		var row := {"role": role, "text": text, "actor": actor, "mode": _line(entry.get("mode"), 24)}
		if entry.get("uncertain") == true:
			row["uncertain"] = true
		result.push_back(row)
		if result.size() > TURN_LIMIT:
			result.pop_front()
	return result


func _line(value: Variant, max_chars: int) -> String:
	if not value is String:
		return ""
	return _unprintable_pattern.sub(value, " ", true).strip_edges().left(max_chars)


func _request_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray,
		request: HTTPRequest, words: Array[String], examples: Array[String], hinted: int) -> void:
	if request != _request:
		return
	_request = null
	request.queue_free()
	if not _request_is_current():
		_close()
		return
	if result == HTTPRequest.RESULT_TIMEOUT:
		_report_failure("Помощник не ответил вовремя. Попробуй ещё раз.")
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200 or body.size() > RESPONSE_LIMIT:
		_report_failure("Помощник сейчас недоступен. Попробуй чуть позже.")
		return
	var data: Variant = JSON.parse_string(body.get_string_from_utf8())
	if not data is Dictionary or data.get("ok") != true or data.get("source") != "cloud" or data.get("mode") != _mode:
		_report_failure("Не удалось прочитать ответ помощника.")
		return
	var shown := _show_hint(data, words) if _mode == "hint" else _show_review(data, examples, hinted)
	if not shown:
		_report_failure("Помощник не подготовил ответ. Попробуй ещё раз.")


func _turn_recorded(row: Dictionary) -> void:
	if _mode == "hint" and row.get("role") in ["teacher", "student"] and not _line(row.get("text"), 340).is_empty():
		_close()


func _option_changed(key: String, value: Variant) -> void:
	if key == "ai" and not bool(value):
		_close()


func _report_failure(message: String) -> void:
	_close()
	_game.ui.notify(message, 4.0)


func _close() -> void:
	_mode = ""
	_run_id = -1
	_selection = []
	_hint_prompt = ""
	_mark_hint_on_show = false
	if is_instance_valid(_request):
		var request := _request
		_request = null
		request.cancel_request()
		request.queue_free()
	hide()


func _sync_visibility() -> void:
	visible = not (get_tree().paused or _game.ui.is_menu() or _game.ui.is_editing() or _game._import_dialog or not _game._in_focus)
	if visible and is_instance_valid(_hint_words_label):
		_sync_hint_words()
	if _mark_hint_on_show and _card.is_visible_in_tree():
		_mark_hint_on_show = false
		_game.session.mark_hint_used()


func _show_loading() -> void:
	_heading.text = "Подсказка" if _mode == "hint" else "Разбор урока"
	_close_button.text = "H" if _mode == "hint" else "B"
	_close_button.tooltip_text = "Закрыть · " + _close_button.text
	_clear_content()
	_content.add_child(_label("Помощник готовит ответ…", 14, MUTED, 1))
	_fit_card()
	_sync_visibility()


func _show_hint(data: Dictionary, requested: Array[String]) -> bool:
	var clue := _line(data.get("clue"), 240)
	if clue.is_empty():
		return false
	_clear_content()
	_content.add_child(_label(clue, 16, INK, 5))
	var words := _words(data.get("words")) if requested.is_empty() else requested
	if not words.is_empty():
		_hint_words_selected = not requested.is_empty()
		_hint_words_label = _label("Слова  ·  " + "  ·  ".join(words), 13, GREEN, 2)
		_content.add_child(_hint_words_label)
		_sync_hint_words()
	_fit_card()
	_mark_hint_on_show = true
	_sync_visibility()
	return true


func _sync_hint_words() -> void:
	var guide := _game.guide as Node
	var guide_card := guide.get_node_or_null("FirstLessonCard") as Control if guide != null else null
	var hidden: bool = _practice_context().get("hidden_words", false)
	_hint_words_label.visible = hidden or not (_hint_words_selected and guide_card != null and guide_card.is_visible_in_tree())


func _show_review(data: Dictionary, examples: Array[String], hinted: int) -> bool:
	var praise := _line(data.get("praise"), 120)
	var advice := _line(data.get("advice"), 180)
	var example := _line(data.get("example"), 340)
	var correction := _line(data.get("correction"), 340)
	var has_example := not example.is_empty() and examples.has(example) and not correction.is_empty()
	if praise.is_empty() and advice.is_empty() and not has_example:
		return false
	_clear_content()
	var score := "Самостоятельно %d · С подсказкой %d" % [examples.size() - hinted, hinted]
	_content.add_child(_label(score, 13, GREEN, 2, true))
	if not praise.is_empty():
		_content.add_child(_label(praise, 15, INK, 2))
	if has_example:
		_section("ТВОЯ ФРАЗА", example)
		_section("КАК СКАЗАТЬ ТОЧНЕЕ", correction)
	if not advice.is_empty():
		_section("СЛЕДУЮЩИЙ ШАГ", advice)
	_content.add_child(_label("L  Выбрать урок", 12, MUTED, 1))
	_fit_card()
	return true


func _section(caption: String, text: String) -> void:
	var section := VBoxContainer.new()
	section.mouse_filter = Control.MOUSE_FILTER_IGNORE
	section.add_theme_constant_override("separation", 2)
	section.add_child(_label(caption, 11, GREEN, 1))
	section.add_child(_label(text, 14, INK, -1))
	_content.add_child(section)


func _clear_content() -> void:
	_hint_words_label = null
	_hint_words_selected = false
	_scroll.scroll_vertical = 0
	for node in _content.get_children():
		_content.remove_child(node)
		node.queue_free()


func _build_card() -> void:
	_bold = FontVariation.new()
	_bold.base_font = ThemeDB.fallback_font
	_bold.variation_embolden = 0.38
	_card = PanelContainer.new()
	_card.name = "CoachCard"
	_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var surface := _paper(PAPER, 10)
	surface.set_border_width_all(1)
	surface.border_color = LINE
	surface.set_content_margin_all(10.0)
	surface.shadow_color = Color(0.12, 0.18, 0.15, 0.18)
	surface.shadow_size = 3
	surface.shadow_offset = Vector2(0, 2)
	_card.add_theme_stylebox_override("panel", surface)
	add_child(_card)
	var rows := VBoxContainer.new()
	rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_theme_constant_override("separation", CARD_GAP)
	_card.add_child(rows)
	_header = HBoxContainer.new()
	_header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_child(_header)
	var title := VBoxContainer.new()
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_constant_override("separation", 1)
	_header.add_child(title)
	title.add_child(_label("УЧИТЕЛЮ", 10, GREEN, 1, true))
	_heading = _label("", 20, INK, 1, true)
	title.add_child(_heading)
	_close_button = Button.new()
	_close_button.focus_mode = Control.FOCUS_NONE
	_close_button.custom_minimum_size = Vector2(34, 30)
	_close_button.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_close_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_close_button.add_theme_font_size_override("font_size", 13)
	for color_name in ["font_color", "font_hover_color", "font_pressed_color"]:
		_close_button.add_theme_color_override(color_name, GREEN)
	_close_button.add_theme_stylebox_override("normal", _paper(Color(0.89, 0.92, 0.85), 7))
	_close_button.add_theme_stylebox_override("hover", _paper(Color(0.81, 0.89, 0.80), 7))
	_close_button.add_theme_stylebox_override("pressed", _paper(Color(0.77, 0.85, 0.76), 7))
	_close_button.pressed.connect(_close)
	_header.add_child(_close_button)
	var divider := ColorRect.new()
	divider.color = LINE
	divider.custom_minimum_size.y = 1.0
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_child(divider)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE
	_scroll.follow_focus = false
	rows.add_child(_scroll)
	_content = VBoxContainer.new()
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 6)
	_scroll.add_child(_content)
	_content.minimum_size_changed.connect(_fit_card)
	_header.minimum_size_changed.connect(_fit_card)


func _label(text: String, font_size: int, color: Color, lines: int, bold := false) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if lines > 0:
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_WORD_ELLIPSIS
		label.max_lines_visible = lines
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	if bold:
		label.add_theme_font_override("font", _bold)
	return label


func _paper(color: Color, radius: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(radius)
	return style


func _resize() -> void:
	var viewport_size := get_viewport_rect().size
	var width := clampf(roundf(viewport_size.x * 0.205), 232.0, 264.0)
	_card.position = Vector2(viewport_size.x - width - 18.0, 88.0)
	_card.custom_minimum_size.x = width
	_fit_card()


func _fit_card() -> void:
	var padding := _card.get_theme_stylebox("panel").get_minimum_size().y
	var chrome := _header.get_combined_minimum_size().y + padding + CARD_GAP * 2 + 1.0
	var available := maxf(40.0, get_viewport_rect().size.y - 174.0 - _card.position.y - chrome)
	var body_height := ceilf(minf(available, _content.get_combined_minimum_size().y))
	_scroll.custom_minimum_size.y = body_height
	var target := Vector2(_card.custom_minimum_size.x, chrome + body_height)
	if _card.size != target:
		_card.set_deferred("size", target)
