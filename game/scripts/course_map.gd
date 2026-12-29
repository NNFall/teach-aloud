extends Control

signal dismissed
signal selected(index: int)
signal review_requested
signal scene_selected(index: int)

const CHAPTER_SIZE := 3
const CHAPTERS := 4
const LESSONS := CHAPTER_SIZE * CHAPTERS
const PAPER := Color("f9f6eb")
const WHITE_PAPER := Color("fffdf6")
const INK := Color("20352c")
const MUTED := Color("566258")
const GREEN := Color("295744")
const RULE := Color("e4dfcf")
const TRACK := Color("c4c0af")
const AMBER := Color("865525")
const HONEY := Color("f3e4c4")

var _data: Dictionary = {}
var _choice := 0
var _current := -1
var _bold: FontVariation
var _serif: SystemFont
var _shell: Panel
var _heading: Label
var _close: Button
var _progress: Label
var _progress_track: HBoxContainer
var _ticks: Array[Panel] = []
var _header_rule: ColorRect
var _route: Panel
var _route_lines: Control
var _chapter_titles: Array[Label] = []
var _chapter_subtitles: Array[Label] = []
var _nodes: Array[Dictionary] = []
var _centers: PackedVector2Array = []
var _route_inset := 0.0
var _detail: Panel
var _lesson_number: Label
var _lesson_title: Label
var _lesson_description: Label
var _lesson_note: Label
var _launch: Button
var _review: Panel
var _review_heading: Label
var _review_count: Label
var _review_description: Label
var _review_button: Button
var _matched: Label
var _footer: Control
var _shortcuts: Label
var _switch: Button
var _picker := preload("res://scripts/scene_picker.gd").new()


func setup() -> void:
	if is_instance_valid(_shell):
		return
	name = "CourseMap"
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build()
	resized.connect(_layout)
	_layout()
	hide()


func present(data: Dictionary) -> void:
	_data = data
	_current = int(_data.get("active", -1))
	_choice = clampi(int(_data.get("focus", 0)), 0, LESSONS - 1)
	if _current < 0 and not _lesson(_choice).get("done", false) and not _lesson(_choice).get("locked", false):
		_current = _choice
	if _current < 0:
		for index in LESSONS:
			var lesson := _lesson(index)
			if not lesson.get("locked", false) and not lesson.get("done", false):
				_current = index
				break
	_refresh()
	show()
	_layout()
	_show_scenes(false)


func _show_scenes(enabled: bool) -> void:
	for control in [_route, _detail, _review, _footer, _progress, _progress_track]:
		control.visible = not enabled
	_picker.visible = enabled
	_heading.text = "Сценки в классе" if enabled else "Карта занятий"
	_switch.text = "L    Карта занятий" if enabled else "L    Выбрать сценку"
	if enabled:
		_picker.enter(_data.get("scene", {}), int(_data.get("assembled", 0)))
	else:
		_nodes[_choice]["button"].grab_focus()


func handle_key(key: int) -> bool:
	if not visible:
		return false
	if key == KEY_L:
		_show_scenes(not _picker.visible)
		return true
	if key in [KEY_ENTER, KEY_KP_ENTER] and get_viewport().gui_get_focus_owner() == _switch:
		_show_scenes(not _picker.visible)
		return true
	if _picker.visible and key not in [KEY_M, KEY_ESCAPE]:
		if key in [KEY_ENTER, KEY_KP_ENTER] and get_viewport().gui_get_focus_owner() == _close:
			dismissed.emit()
			return true
		return _picker.navigate(key)
	var column := _visual_column(_choice)
	var row := _choice / CHAPTER_SIZE
	match key:
		KEY_M, KEY_ESCAPE:
			dismissed.emit()
		KEY_LEFT:
			_choose(_at_column(row, column - 1))
		KEY_RIGHT:
			_choose(_at_column(row, column + 1))
		KEY_UP:
			_choose(_at_column(row - 1, column))
		KEY_DOWN:
			_choose(_at_column(row + 1, column))
		KEY_ENTER, KEY_KP_ENTER:
			var owner := get_viewport().gui_get_focus_owner()
			if owner == _close:
				dismissed.emit()
			elif owner == _review_button:
				_request_review()
			else:
				_launch_lesson()
		_:
			return false
	return true


func _build() -> void:
	_bold = FontVariation.new()
	_bold.base_font = ThemeDB.fallback_font
	_bold.variation_embolden = 0.34
	_serif = SystemFont.new()
	_serif.font_names = PackedStringArray(["Georgia", "Noto Serif", "DejaVu Serif"])
	_serif.font_weight = 700

	var backdrop := ColorRect.new()
	backdrop.color = Color(0.055, 0.10, 0.084, 0.72)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(backdrop)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_shell = _panel(self, PAPER, 23, Color("e9e1cd"))
	var shell_style := _shell.get_theme_stylebox("panel") as StyleBoxFlat
	shell_style.shadow_color = Color(0.035, 0.065, 0.048, 0.36)
	shell_style.shadow_size = 18
	shell_style.shadow_offset = Vector2(0, 7)
	_heading = _label(_shell, "Карта занятий", 38, INK)
	_heading.add_theme_font_override("font", _serif)
	_progress = _label(_shell, "", 15, GREEN, true)
	_progress_track = HBoxContainer.new()
	_progress_track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_progress_track.add_theme_constant_override("separation", 3)
	_shell.add_child(_progress_track)
	for index in LESSONS:
		var tick := _panel(_progress_track, RULE, 3)
		tick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_ticks.append(tick)
	_close = _button(_shell, "В класс  ×", false)
	_close.tooltip_text = "Закрыть карту · Esc / M"
	_close.pressed.connect(func() -> void: dismissed.emit())
	_switch = _button(_shell, "L    Выбрать сценку", false)
	_switch.pressed.connect(func() -> void: _show_scenes(not _picker.visible))
	_header_rule = ColorRect.new()
	_header_rule.color = RULE
	_header_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shell.add_child(_header_rule)

	_route = _panel(_shell, WHITE_PAPER, 15, RULE)
	_route_lines = Control.new()
	_route_lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_route.add_child(_route_lines)
	_route_lines.draw.connect(_draw_route)
	for row in CHAPTERS:
		var title := _label(_route, "", 17, INK, true)
		title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		title.max_lines_visible = 2
		_chapter_titles.append(title)
		var subtitle := _label(_route, "", 13, MUTED)
		subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		subtitle.max_lines_visible = 2
		_chapter_subtitles.append(subtitle)
	for index in LESSONS:
		_build_node(index)

	_detail = _panel(_shell, WHITE_PAPER, 15, RULE)
	_lesson_number = _label(_detail, "", 14, GREEN, true)
	_lesson_title = _label(_detail, "", 26, INK, true)
	_lesson_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lesson_title.max_lines_visible = 2
	_lesson_description = _label(_detail, "", 16, INK)
	_lesson_description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lesson_description.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_lesson_note = _label(_detail, "", 13, MUTED)
	_launch = _button(_detail, "", true)
	_launch.pressed.connect(_launch_lesson)

	_review = _panel(_shell, Color("f4ead6"), 15, Color("e6d9bb"))
	_review_heading = _label(_review, "Повторение D24", 19, INK, true)
	_review_count = _label(_review, "", 13, AMBER, true)
	_review_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_review_description = _label(_review, "", 15, INK)
	_review_description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_review_description.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_review_description.max_lines_visible = 3
	_review_button = _button(_review, "", false)
	_review_button.pressed.connect(_request_review)
	_matched = _label(_review, "", 13, MUTED)
	_matched.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT

	_footer = Control.new()
	_footer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shell.add_child(_footer)
	_legend("Пройдено", GREEN, 0)
	_legend("Текущее", Color("b57d3d"), 115)
	_legend("Закрыто", TRACK, 219)
	_shortcuts = _label(_footer, "← ↑ ↓ →  Выбрать     Enter  Подтвердить", 13, MUTED)
	_shell.add_child(_picker)
	_picker.setup(self)
	_picker.chosen.connect(scene_selected.emit)
	_picker.hide()
	_shortcuts.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT


func _build_node(index: int) -> void:
	var button := Button.new()
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	button.add_theme_stylebox_override("hover", _style(Color(0.88, 0.89, 0.81, 0.37), 9))
	button.add_theme_stylebox_override("pressed", _style(Color(0.80, 0.85, 0.77, 0.42), 9))
	button.add_theme_stylebox_override("focus", _style(Color.TRANSPARENT, 9, Color("95652e"), 1))
	button.focus_entered.connect(_choose.bind(index, false))
	button.pressed.connect(_choose.bind(index, false))
	_route.add_child(button)
	var circle := _panel(button, HONEY, 24)
	var number := _label(circle, str(index + 1), 17, INK, true)
	number.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	number.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var title := _label(button, "", 14, INK)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.max_lines_visible = 2
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_nodes.append({"button": button, "circle": circle, "number": number, "title": title})


func _legend(text: String, tint: Color, x: float) -> void:
	var dot := _panel(_footer, tint, 6)
	_box(dot, x, 11, 8, 8)
	_box(_label(_footer, text, 13, MUTED), x + 17, 0, 94, 30)


func _layout() -> void:
	var width := minf(1148, size.x - 42)
	var height := minf(626, size.y - 30)
	var compact := width < 1000 or height < 558
	var margin := 22.0 if compact else 28.0
	var header := 77.0 if compact else 88.0
	var gutter := 14.0 if compact else 18.0
	_box(_shell, (size.x - width) / 2, (size.y - height) / 2, width, height)
	_heading.add_theme_font_size_override("font_size", 34 if compact else 39)
	_box(_heading, margin, 13, width / 2, header - 24)
	_box(_switch, margin + (316 if compact else 371), (header - 44) / 2, 187, 38)
	_box(_picker, margin, header, width - margin * 2, height - header)
	_picker.layout(_picker.size.x, _picker.size.y, compact)
	_box(_close, width - margin - 105, (header - 44) / 2, 105, 38)
	_box(_progress, width - margin - 294, (header - 52) / 2, 165, 24)
	_box(_progress_track, _progress.position.x, _progress.position.y + 31, 160, 5)
	_box(_header_rule, margin, header - 6, width - 2 * margin, 1)

	var right_width := clampf(width * 0.323, 282, 346)
	var route_width := width - 2 * margin - gutter - right_width
	var body_height := height - header - 38
	_box(_route, margin, header, route_width, body_height)
	_box(_route_lines, 0, 0, route_width, body_height)
	_layout_route(route_width, body_height, compact)

	var column_x := margin + route_width + gutter
	var detail_height := maxf(241.0, body_height * 0.59)
	var review_height := body_height - detail_height - gutter
	_box(_detail, column_x, header, right_width, detail_height)
	_box(_review, column_x, header + detail_height + gutter, right_width, review_height)
	_layout_detail(right_width, detail_height, compact)
	_layout_review(right_width, review_height, compact)
	_box(_footer, margin + 2, height - 33, width - 2 * margin - 4, 30)
	_box(_shortcuts, _footer.size.x - 364, 0, 364, 30)


func _layout_route(width: float, height: float, compact: bool) -> void:
	var row_height := height / CHAPTERS
	var radius := 18.0 if compact else 21.0
	_route_inset = clampf(width * 0.28, 145, 183)
	var column_width := (width - _route_inset - 26) / CHAPTER_SIZE
	_centers.resize(LESSONS)
	for row in CHAPTERS:
		var row_top := row * row_height
		var title := _chapter_titles[row]
		var subtitle := _chapter_subtitles[row]
		title.add_theme_font_size_override("font_size", 15 if compact else 17)
		_box(title, 17, row_top + 9, _route_inset - 23, row_height * 0.49)
		_box(subtitle, 17, row_top + row_height * 0.51, _route_inset - 27, row_height * 0.36)
		for step in CHAPTER_SIZE:
			var index := row * CHAPTER_SIZE + step
			var x := _route_inset + 11 + _visual_column(index) * column_width
			var node_height := 2 * radius + 48
			var y := row_top + (row_height - node_height) / 2.0
			var node := _nodes[index]
			_box(node["button"], x + 2, y, column_width - 4, node_height)
			_box(node["circle"], (column_width - 4) / 2 - radius, 3, 2 * radius, 2 * radius)
			_box(node["title"], 3, 2 * radius + 6, column_width - 10, 42)
			_centers[index] = Vector2(x + column_width / 2, y + 3 + radius)
	_route_lines.queue_redraw()


func _layout_detail(width: float, height: float, compact: bool) -> void:
	var pad := 17.0 if compact else 21.0
	var content := width - 2 * pad
	var title_size := 22 if compact else 26
	while title_size > 18 and _bold.get_string_size(_lesson_title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, title_size).x > content:
		title_size -= 1
	_lesson_title.add_theme_font_size_override("font_size", title_size)
	_box(_lesson_number, pad, 12, content, 22)
	_box(_lesson_title, pad, 33, content, 34)
	var description_top := 70.0 if _lesson_title.get_line_count() <= 1 else 87.0
	var note_top := height - 75
	var description_height := note_top - description_top - 3
	_box(_lesson_description, pad, description_top, content, description_height)
	_fit_body(_lesson_description, 15 if compact else 16, description_height)
	_box(_lesson_note, pad, note_top, content, 22)
	_box(_launch, pad, height - 49, content, 35)


func _layout_review(width: float, height: float, compact: bool) -> void:
	var pad := 17.0 if compact else 21.0
	var content := width - 2 * pad
	_box(_review_heading, pad, 9, content, 26)
	_box(_review_count, width - pad - 85, 10, 85, 24)
	var description_top := 36.0 if compact else 40.0
	var description_height := height - 44 - description_top
	_box(_review_description, pad, description_top, content, description_height)
	_fit_body(_review_description, 15, description_height)
	_box(_review_button, pad, height - 42, 166 if compact else 179, 32)
	_box(_matched, width - pad - 85, height - 42, 85, 32)


func _fit_body(label: Label, font_size: int, height: float) -> void:
	label.add_theme_font_size_override("font_size", font_size)
	while font_size > 14 and label.get_line_count() * label.get_line_height() > height:
		font_size -= 1
		label.add_theme_font_size_override("font_size", font_size)


func _draw_route() -> void:
	if _centers.size() != LESSONS:
		return
	var row_height := _route.size.y / CHAPTERS
	for row in range(1, CHAPTERS):
		var y := row * row_height
		_route_lines.draw_line(Vector2(15, y), Vector2(_route_inset - 8, y), RULE, 1.0, true)
	for index in range(LESSONS - 1):
		var from := _centers[index]
		var to := _centers[index + 1]
		var completed: bool = _lesson(index).get("done", false)
		if (index + 1) % CHAPTER_SIZE != 0:
			_draw_link(from, to, completed)
			continue
		var elbow_x := _route.size.x - 13 if _visual_column(index) == CHAPTER_SIZE - 1 else _route_inset + 5
		var elbow_top := Vector2(elbow_x, from.y)
		var elbow_bottom := Vector2(elbow_x, to.y)
		_draw_link(from, elbow_top, completed)
		_draw_link(elbow_top, elbow_bottom, completed)
		_draw_link(elbow_bottom, to, completed)


func _draw_link(from: Vector2, to: Vector2, completed: bool) -> void:
	if completed:
		_route_lines.draw_line(from, to, Color("75917a"), 2.0, true)
	else:
		_route_lines.draw_dashed_line(from, to, TRACK, 2.0, 4.0, true, true)


func _refresh() -> void:
	var total := clampi(int(_data.get("total_done", 0)), 0, LESSONS)
	_progress.text = "Пройдено %d из %d" % [total, LESSONS]
	for index in LESSONS:
		_ticks[index].add_theme_stylebox_override("panel", _style(GREEN if index < total else RULE, 3))
	var chapter_data: Array = _data.get("chapters", [])
	for row in CHAPTERS:
		var chapter: Dictionary = chapter_data[row] if row < chapter_data.size() else {}
		_chapter_titles[row].text = str(chapter.get("title", "Ступень %d" % (row + 1)))
		_chapter_subtitles[row].text = str(chapter.get("subtitle", ""))

	var review_active: bool = _data.get("review_active", false)
	var review_count := maxi(0, int(_data.get("review_count", 0)))
	_review_count.text = "%d доступно" % review_count
	_review_description.text = str(_data.get("review_text", "")).strip_edges()
	if _review_description.text.is_empty():
		_review_description.text = "Употреби знакомые слова в другой ситуации."
	_review_button.text = "Продолжить" if review_active else "Начать повторение"
	_review_button.disabled = not bool(_data.get("review_enabled", false)) and not review_active
	var matched := maxi(0, int(_data.get("matched", 0)))
	if matched == 0 and _review_button.disabled:
		_review_description.text = "Импортируй словарь D24 в меню Esc → История занятия."
	_matched.text = "Всего %d" % matched
	_matched.visible = matched > 0
	_render_choice()


func _render_choice() -> void:
	for index in LESSONS:
		_render_node(index)
	_route_lines.queue_redraw()
	var lesson := _lesson(_choice)
	var locked: bool = lesson.get("locked", true)
	var done: bool = lesson.get("done", false)
	var ongoing := int(_data.get("active", -1)) == _choice
	var turns := int(lesson.get("turns", 1))
	var state := ""
	if ongoing:
		state = " · в процессе"
	elif done:
		state = " · с подсказкой" if lesson.get("assisted", false) else " · пройдено"
	elif locked:
		state = " · закрыто"
	_lesson_number.text = "Занятие %d%s" % [_choice + 1, state]
	_lesson_title.text = str(lesson.get("title", ""))
	_lesson_description.text = str(lesson.get("description", ""))
	_lesson_note.text = "%d %s" % [turns, "реплика" if turns == 1 else "реплики"]
	if locked:
		_lesson_note.text = "Сначала пройди занятие %d" % _choice if _choice > 0 else "Занятие пока недоступно"
	_launch.disabled = locked
	_launch.text = "Продолжить" if ongoing else ("Повторить занятие" if done else "Начать занятие")
	_layout_detail(_detail.size.x, _detail.size.y, _shell.size.x < 1000 or _shell.size.y < 558)


func _render_node(index: int) -> void:
	var node := _nodes[index]
	var lesson := _lesson(index)
	var button: Button = node["button"]
	var circle: Panel = node["circle"]
	var number: Label = node["number"]
	var title: Label = node["title"]
	var title_text := str(lesson.get("title", ""))
	var locked: bool = lesson.get("locked", true)
	var completed: bool = lesson.get("done", false)
	var current := index == _current
	var circle_fill := Color("f0ede2")
	var circle_line := Color("d9d4c3")
	var number_color := MUTED
	var title_color := MUTED if locked else INK
	var state := "Закрыто" if locked else "Доступно"
	if current:
		circle_fill = HONEY
		circle_line = Color("b57d3d")
		number_color = AMBER
		state = "Текущее"
	elif completed:
		circle_fill = GREEN
		circle_line = GREEN
		number_color = WHITE_PAPER
		state = "Пройдено"
	elif not locked:
		circle_fill = Color("e3ecdf")
		circle_line = Color("acc1ab")
		number_color = GREEN
	button.accessibility_name = "%d. %s. %s" % [index + 1, title_text, state]
	button.tooltip_text = title_text + " · " + state
	var chosen := _choice == index
	var chosen_fill := Color(0.92, 0.85, 0.70, 0.31)
	var selection_style: StyleBox = _style(chosen_fill, 9, Color("ddcdaa"), 1) if chosen else StyleBoxEmpty.new()
	button.add_theme_stylebox_override("normal", selection_style)
	circle.add_theme_stylebox_override("panel", _style(circle_fill, 23, circle_line, 2 if current else 1))
	number.add_theme_color_override("font_color", number_color)
	title.text = title_text
	title.add_theme_color_override("font_color", title_color)
	title.add_theme_font_override("font", _bold if chosen or current else ThemeDB.fallback_font)


func _choose(index: int, grab_focus := true) -> void:
	if _choice != index:
		_choice = index
		_render_choice()
	if grab_focus:
		_nodes[index]["button"].grab_focus()


func _launch_lesson() -> void:
	if not _launch.disabled:
		selected.emit(_choice)


func _request_review() -> void:
	if not _review_button.disabled:
		review_requested.emit()


func _lesson(index: int) -> Dictionary:
	var lessons: Array = _data.get("lessons", [])
	return lessons[index] if index < lessons.size() else {}


func _visual_column(index: int) -> int:
	var column := index % CHAPTER_SIZE
	return column if (index / CHAPTER_SIZE) % 2 == 0 else CHAPTER_SIZE - column - 1


func _at_column(row: int, column: int) -> int:
	row = clampi(row, 0, CHAPTERS - 1)
	column = clampi(column, 0, CHAPTER_SIZE - 1)
	return row * CHAPTER_SIZE + (column if row % 2 == 0 else CHAPTER_SIZE - column - 1)


func _box(control: Control, x: float, y: float, width: float, height: float) -> void:
	control.position = Vector2(floorf(x), floorf(y))
	control.size = Vector2(maxf(width, 0), maxf(height, 0)).floor()


func _panel(parent: Node, tint: Color, radius: int, border := Color.TRANSPARENT) -> Panel:
	var panel := Panel.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_theme_stylebox_override("panel", _style(tint, radius, border))
	parent.add_child(panel)
	return panel


func _button(parent: Node, text: String, primary: bool) -> Button:
	var button := Button.new()
	button.text = text
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.add_theme_font_override("font", _bold)
	button.add_theme_font_size_override("font_size", 15)
	var normal := GREEN if primary else Color("fffdf6")
	var hover := Color("366850") if primary else Color("ecebdc")
	var ink := WHITE_PAPER if primary else GREEN
	for state in ["font_color", "font_focus_color", "font_hover_color", "font_pressed_color"]:
		button.add_theme_color_override(state, ink)
	button.add_theme_color_override("font_disabled_color", MUTED)
	button.add_theme_stylebox_override("normal", _style(normal, 8, normal if primary else Color("cdc9b2")))
	button.add_theme_stylebox_override("hover", _style(hover, 8))
	button.add_theme_stylebox_override("pressed", _style(Color("1c4534") if primary else HONEY, 8))
	button.add_theme_stylebox_override("disabled", _style(Color("eeebdf"), 8, RULE))
	button.add_theme_stylebox_override("focus", _style(Color.TRANSPARENT, 8, Color("95652e"), 2))
	parent.add_child(button)
	return button


func _label(parent: Node, text: String, font_size: int, tint: Color, bold := false) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", tint)
	if bold:
		label.add_theme_font_override("font", _bold)
	parent.add_child(label)
	return label


func _style(tint: Color, radius: int, border := Color.TRANSPARENT, thickness := 1) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = tint
	style.set_corner_radius_all(radius)
	if border != Color.TRANSPARENT:
		style.set_border_width_all(thickness)
		style.border_color = border
	style.anti_aliasing = true
	return style
