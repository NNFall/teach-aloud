extends Control

enum Step { GREET, PRESENT, ASK, ANSWER, BOX, CUBE, EXPLAIN, FREE }

const PAPER := Color(0.985, 0.975, 0.935, 0.98)
const INK := Color(0.12, 0.22, 0.19)
const MUTED := Color(0.31, 0.39, 0.35)
const GREEN := Color(0.14, 0.40, 0.30)
const LINE := Color(0.83, 0.86, 0.78)
const SPEAK := "Пробел — держать и говорить.\nEnter — написать."

const STEPS := [
	["Поздоровайся", "Скажи пару слов по-английски всему классу.", SPEAK],
	["Открой презентацию", "Посмотри, с чего начинается урок.", "P — включить слайды."],
	["Вопрос ученика", "Послушай вопрос по слайду.", "Tab — выбрать ученика.\nQ — попросить его задать вопрос."],
	["Ответь своими словами", "Достаточно одной фразы по-английски.", "Пробел / Enter — ответ.\nJ — повтор. K — текст. H — подсказка."],
	["Дай поручение", "Попроси перенести синюю коробку на учительский стол. Дождись результата.", SPEAK],
	["Покажи кубик", "Кубик лежит на парте. Возьми его и повернись к ученикам.", "E — взять. Зажми ПКМ, чтобы показать."],
	["Объясни предмет", "Скажи, что это за предмет или как им пользоваться.", SPEAK],
]

const MINI_LESSONS := [
	{
		"title": "Начало урока",
		"topic": "hello",
		"lesson": "Поприветствуй ученика и спроси, чем вы сегодня займётесь.",
		"prompts": [
			["Поздоровайся", "Скажи пару слов по-английски выбранному ученику."],
			["Начни разговор", "Спроси ученика, чем вы сегодня займётесь."],
		],
	},
	{
		"title": "Синяя коробка",
		"topic": "box",
		"lesson": "Попроси ученика перенести синюю коробку и задай вопрос о поручении.",
		"prompts": [
			["Дай поручение", "Попроси ученика перенести синюю коробку на учительский стол."],
			["Задай вопрос", "Дождись результата. Спроси, куда ученик поставил коробку или нужна ли ему помощь."],
		],
	},
	{
		"title": "Кубик",
		"topic": "cube",
		"lesson": "Покажи ученику кубик и объясни, что можно повернуть.",
		"prompts": [
			["Покажи кубик", "Возьми его на E и зажми ПКМ. Скажи, что это за предмет."],
			["Объясни поворот", "Поверни грань на T и скажи, что сделал."],
		],
	},
]

var _game
var _step := Step.GREET
var _completed: Array[bool] = [false, false, false, false, false, false, false]
var _collapsed := false
var _question_actor := ""
var _box_poll := 0.0
var _lesson_index := 0
var _mini_step := 0
var _mini_turns := 0
var _practice_id := 0
var _practice_turns: Array[Dictionary] = []
var _recent_turns: Array[Dictionary] = []
var _awaiting_last_reply := false
var _word_offset := 0
var _words: Array[String] = []
var _words_used: Dictionary = {}
var _word_separators := RegEx.new()
var _card: PanelContainer
var _badge: PanelContainer
var _heading: Label
var _title: Label
var _progress: Label
var _body: Label
var _controls: Label
var _word_report: Label
var _footer: Label
var _segments: Array[Panel] = []
var _bold: FontVariation


func setup(game: Node) -> void:
	_game = game
	name = "FirstLessonGuide"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_ALWAYS
	_practice_id = Time.get_ticks_usec()
	_word_separators.compile("[^a-z0-9]+")
	_build()
	_game.session.turn_recorded.connect(_turn_recorded)
	_game.session.pupil_action_finished.connect(_pupil_action_finished)
	_game.interaction.event_happened.connect(_interaction_event)
	get_viewport().size_changed.connect(_resize)
	_resize()
	_render()


func toggle() -> void:
	_collapsed = not _collapsed
	_card.visible = not _collapsed
	_badge.visible = _collapsed


func previous_step() -> void:
	if _lesson_index != 0:
		_mini_step = maxi(_mini_step - 1, 0)
		_render()
		return
	_open_step(maxi(_step - 1, Step.GREET))


func next_step() -> void:
	if _lesson_index != 0:
		_mini_step = mini(_mini_step + 1, _mini_prompts().size())
		_render()
		return
	_open_step(mini(_step + 1, Step.FREE))


func cycle_lesson() -> void:
	if not _can_change_practice():
		return
	_lesson_index = (_lesson_index + 1) % (MINI_LESSONS.size() + 1)
	_step = Step.GREET
	_completed.fill(false)
	_question_actor = ""
	_word_offset = 0
	_reset_practice()
	_reveal_card()


func _can_change_practice() -> bool:
	if _game.voice.recording or _game.voice.busy or _game.voice.playing_speech() or _game.session.busy() or not _game.session._replies.is_empty():
		_game.ui.notify("Дождись конца текущей реплики или действия.")
		return false
	if is_instance_valid(_game.coach) and is_instance_valid(_game.coach._request):
		_game.ui.notify("Дождись ответа помощника.")
		return false
	for actor: String in _game.students.actors:
		if _game.students.is_busy(actor):
			_game.ui.notify("Дождись, пока ученик закончит действие.")
			return false
	return true


func _reset_practice() -> void:
	_mini_step = 0
	_mini_turns = 0
	_practice_id = Time.get_ticks_usec()
	_practice_turns.clear()
	_recent_turns.clear()
	_awaiting_last_reply = false
	_words.clear()
	_words_used.clear()
	_game.session.begin_practice()


func pick_words() -> void:
	var replay := _lesson_index != 0 and _practice_finished()
	if not _can_change_practice():
		return
	var topic: String = "lesson" if _lesson_index == 0 else MINI_LESSONS[_lesson_index - 1]["topic"]
	var picked: Array = _game.session.practice_pair(topic, _word_offset).slice(0, 2)
	if picked.is_empty():
		_game.ui.notify("Для этой темы нет тренировочных слов.")
		return
	if replay:
		_reset_practice()
	elif picked == _words:
		_reveal_card()
		return
	_word_offset += 1
	_words.assign(picked)
	_words_used.clear()
	_game.session.set_practice_words(_words)
	_reveal_card()


func practice_context() -> Dictionary:
	var lesson: String = "Первый урок. Приветствие, ответ ученику, поручение с коробкой и объяснение про кубик."
	if _lesson_index != 0:
		lesson = MINI_LESSONS[_lesson_index - 1]["lesson"]
	return {
		"lesson": lesson, "prompt": _body.text, "words": _words.duplicate(),
		"turns": _practice_turns.duplicate(true), "recent_turns": _recent_turns.duplicate(true),
		"id": _practice_id, "run_id": _practice_id, "completed": _practice_finished(), "mini": _lesson_index != 0,
	}


func _practice_finished() -> bool:
	return _step == Step.FREE if _lesson_index == 0 else _mini_step >= _mini_prompts().size()


func _mini_prompts() -> Array:
	return MINI_LESSONS[_lesson_index - 1]["prompts"]


func _reveal_card() -> void:
	if _collapsed:
		toggle()
	_render()


func _process(delta: float) -> void:
	if _game == null:
		return
	visible = not (get_tree().paused or _game.ui.is_menu() or _game.ui.is_editing() or _game._import_dialog)
	if _lesson_index != 0:
		return
	match _step:
		Step.PRESENT:
			if not _completed[Step.PRESENT] and _game.slides.active and int(_game.slides.context()["total"]) > 0:
				_complete_step()
		Step.BOX:
			_box_poll -= delta
			if _box_poll <= 0.0:
				_box_poll = 0.2
				_refresh_instruction()
		Step.CUBE, Step.EXPLAIN:
			_refresh_instruction()


func _turn_recorded(row: Dictionary) -> void:
	var text := str(row.get("text", "")).strip_edges()
	if text.is_empty():
		return
	var role := str(row.get("role", ""))
	var actor := str(row.get("actor", ""))
	var accepted_teacher: bool = role == "teacher" and row.get("input") in ["text", "voice"] and row.get("mode") != "uncertain"
	if accepted_teacher or role == "student":
		_add_turn(_recent_turns, row)
	var finished := _practice_finished()
	if accepted_teacher:
		_awaiting_last_reply = not finished
		if not finished:
			_add_turn(_practice_turns, row)
		if not finished or _lesson_index == 0:
			_count_words(text)
	elif role == "student" and (not finished or _awaiting_last_reply):
		_add_turn(_practice_turns, row)
		_awaiting_last_reply = false
	if _lesson_index != 0:
		if accepted_teacher and not finished:
			_mini_turns += 1
			next_step()
		return
	if _step == Step.ASK and role == "student" and row.get("mode") == "question":
		_question_actor = actor
		_complete_step()
	elif accepted_teacher:
		match _step:
			Step.GREET, Step.EXPLAIN:
				_complete_step()
			Step.ANSWER:
				if _question_actor.is_empty() or actor == _question_actor:
					_complete_step()


func _add_turn(turns: Array[Dictionary], row: Dictionary) -> void:
	turns.push_back(row.duplicate(true))
	if turns.size() > 12:
		turns.pop_front()


func _count_words(text: String) -> void:
	if _words.is_empty():
		return
	var phrase := " " + _word_separators.sub(text.to_lower(), " ", true) + " "
	for word in _words:
		var normalized := _word_separators.sub(word.to_lower(), " ", true).strip_edges()
		if not normalized.is_empty() and (" " + normalized + " ") in phrase:
			_words_used[word] = true
	_render_words()


func _pupil_action_finished(actor: String, action: Dictionary, success: bool) -> void:
	if _lesson_index != 0 or _step != Step.BOX or not success or not _game.students.actors.has(actor):
		return
	if action.get("verb") == "place" and action.get("object") == "blue_box" and action.get("target") == "teacher_desk" and _box_on_teacher_desk():
		_complete_step()


func _interaction_event(event: Dictionary) -> void:
	if _lesson_index == 0 and _step == Step.CUBE and event.get("actor") == "teacher" and event.get("verb") == "show" and event.get("object") == "cube" and event.get("ok", false):
		if _game.world.held_by("teacher") == "cube":
			_complete_step()


func _open_step(index: int) -> void:
	_step = index as Step
	_render()


func _complete_step() -> void:
	if _completed[_step]:
		return
	_completed[_step] = true
	_open_step(_step + 1)


func _box_on_teacher_desk() -> bool:
	for item: Dictionary in _game.world.describe_items():
		if item["id"] == "blue_box":
			return item["holder"] == "" and item["surface"] == "teacher_desk"
	return false


func _build() -> void:
	_bold = FontVariation.new()
	_bold.base_font = ThemeDB.fallback_font
	_bold.variation_embolden = 0.38

	_card = _paper_panel()
	_card.name = "FirstLessonCard"
	var rows := VBoxContainer.new()
	rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_theme_constant_override("separation", 6)
	_card.add_child(rows)

	var header := HBoxContainer.new()
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_child(header)
	_heading = _label("Первый урок", 14, GREEN, true)
	_heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_heading)
	_progress = _label("", 13, MUTED)
	header.add_child(_progress)

	var track := HBoxContainer.new()
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.add_theme_constant_override("separation", 4)
	rows.add_child(track)
	for index in STEPS.size():
		var segment := Panel.new()
		segment.mouse_filter = Control.MOUSE_FILTER_IGNORE
		segment.custom_minimum_size.y = 4
		segment.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		track.add_child(segment)
		_segments.push_back(segment)

	_title = _label("", 19, INK, true)
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rows.add_child(_title)
	_body = _label("", 15, INK)
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rows.add_child(_body)
	_controls = _label("", 13, GREEN)
	_controls.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rows.add_child(_controls)

	_word_report = _label("", 13, GREEN, true)
	_word_report.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rows.add_child(_word_report)

	var divider := ColorRect.new()
	divider.color = LINE
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	divider.custom_minimum_size.y = 1
	rows.add_child(divider)
	_footer = _label("", 12, MUTED)
	_footer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rows.add_child(_footer)
	_card.minimum_size_changed.connect(_fit_card)

	_badge = _paper_panel()
	_badge.name = "FirstLessonBadge"
	_badge.add_child(_label("G   Открыть урок", 13, GREEN, true))
	_badge.hide()


func _paper_panel() -> PanelContainer:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := _rounded(PAPER, 9)
	style.set_border_width_all(1)
	style.border_color = Color(0.74, 0.79, 0.69, 0.94)
	style.content_margin_left = 11
	style.content_margin_right = 11
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	style.shadow_color = Color(0.12, 0.18, 0.15, 0.18)
	style.shadow_size = 3
	style.shadow_offset = Vector2(0, 2)
	panel.add_theme_stylebox_override("panel", style)
	add_child(panel)
	return panel


func _rounded(tint: Color, radius: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = tint
	style.set_corner_radius_all(radius)
	return style


func _label(text: String, font_size: int, tint: Color, bold := false) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", tint)
	if bold:
		label.add_theme_font_override("font", _bold)
	return label


func _resize() -> void:
	var viewport_width := get_viewport_rect().size.x
	var top_left := Vector2(14, 168)
	_card.position = top_left
	_badge.position = top_left
	_card.custom_minimum_size.x = clampf(viewport_width * 0.27, 216.0, 264.0)
	_fit_card()


func _fit_card() -> void:
	_card.set_deferred("size", Vector2(_card.custom_minimum_size.x, 0))


func _render() -> void:
	if _lesson_index != 0:
		_render_mini_lesson()
		return
	var finished := _practice_finished()
	_heading.text = "Первый урок"
	_progress.text = "%d из %d" % [_completed.count(true), STEPS.size()] if finished else "%d / %d" % [_step + 1, STEPS.size()]
	_title.text = "Свободный урок" if finished else STEPS[_step][0]
	for index in _segments.size():
		_segments[index].show()
		var tint := GREEN if _completed[index] else LINE
		if index == _step and not _completed[index]:
			tint = Color(0.62, 0.74, 0.62)
		_segments[index].add_theme_stylebox_override("panel", _rounded(tint, 2))
	_render_footer()
	_render_words()
	_refresh_instruction()


func _render_mini_lesson() -> void:
	var prompts := _mini_prompts()
	var finished := _practice_finished()
	_heading.text = MINI_LESSONS[_lesson_index - 1]["title"]
	_progress.text = "Реплики %d / %d" % [_mini_turns, prompts.size()]
	if _mini_turns > prompts.size():
		_progress.text = "Реплики %d" % _mini_turns
	_title.text = "Сценка окончена" if finished else prompts[_mini_step][0]
	_body.text = "Попробуй спросить ученика о другом предмете." if finished else prompts[_mini_step][1]
	_controls.text = "B — разобрать реплики." if finished else SPEAK
	_controls.show()
	for index in _segments.size():
		_segments[index].visible = index < prompts.size()
		if index >= prompts.size():
			continue
		var tint := GREEN if index < _mini_turns else LINE
		if index == _mini_step and index >= _mini_turns:
			tint = Color(0.62, 0.74, 0.62)
		_segments[index].add_theme_stylebox_override("panel", _rounded(tint, 2))
	_render_footer()
	_render_words()
	_fit_card()


func _render_words() -> void:
	_word_report.visible = not _words.is_empty()
	if _word_report.visible:
		_word_report.text = "Слова %d / %d   ·   %s" % [_words_used.size(), _words.size(), "  ·  ".join(_words)]


func _render_footer() -> void:
	var navigation := "G  Свернуть    [  Назад    ]  Дальше"
	if _practice_finished():
		navigation = "G  Свернуть    [  К шагам"
	var words_key := "V  Слова" if _words.is_empty() else "V  Сменить слова"
	if _lesson_index != 0 and _practice_finished():
		words_key = "V  Ещё раз со словами"
	_footer.text = navigation + "\nL  Другой урок    " + words_key


func _refresh_instruction() -> void:
	var text := ""
	var keys := ""
	if _step == Step.FREE:
		text = "Спроси ученика о другом предмете или дай ему новое поручение."
		if not _words.is_empty():
			text = "Употреби эти слова в новом вопросе или поручении."
		keys = "B — разобрать реплики."
	else:
		text = STEPS[_step][1]
		keys = STEPS[_step][2]
	match _step:
		Step.ANSWER:
			match _question_actor:
				"leo": text = "Ответь Лео одной фразой по-английски."
				"max": text = "Ответь Максу одной фразой по-английски."
		Step.BOX:
			var holder: String = _game.world.items.get("blue_box", {}).get("holder", "")
			if holder == "teacher":
				text = "Положи коробку на свободное место клавишей E и дай поручение."
			elif not holder.is_empty():
				if _game.students.is_busy(holder):
					text = "Коробка у ученика. Дождись результата."
					keys = ""
				else:
					text = "Коробка у ученика. Попроси его поставить её на учительский стол."
			elif _box_on_teacher_desk() and not _completed[Step.BOX]:
				text = "Коробка уже на столе. Переставь её для поручения или нажми ]."
		Step.CUBE:
			if _game.world.held_by("teacher") == "cube":
				text = "Кубик у тебя. Повернись к ученикам."
				keys = "Зажми ПКМ, чтобы показать."
		Step.EXPLAIN:
			if _game.world.held_by("teacher") == "cube":
				text = "Скажи, что это за кубик или как с ним играть."
	if _body.text != text or _controls.text != keys:
		_body.text = text
		_controls.text = keys
		_controls.visible = not keys.is_empty()
		_fit_card()
