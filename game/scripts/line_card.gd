extends Control

const PAPER := Color(0.985, 0.975, 0.935, 0.98)
const INK := Color(0.12, 0.22, 0.19)
const MUTED := Color(0.31, 0.39, 0.35)
const ADDED := Color(0.08, 0.39, 0.27)
const REMOVED := Color(0.61, 0.17, 0.23)
const MARGIN := 14.0
const GAP := 9.0
const PADDING := 10.0
const BOTTOM_INSET := 134.0
const MAX_TEXT := 800

var _game
var _card: Panel
var _heading: Label
var _check: Label
var _original: RichTextLabel
var _correction: RichTextLabel
var _advice: RichTextLabel
var _has_result := false
var _has_changes := false
var _layout_width := 0.0
var _compact := false
var _word_pattern := RegEx.new()
var _joiners := RegEx.new()


func setup(game: Node) -> void:
	_game = game
	name = "LineCard"
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_word_pattern.compile("[\\p{L}\\p{M}\\p{N}]+(?:['’\\-‐‑][\\p{L}\\p{M}\\p{N}]+)*")
	_joiners.compile("['’\\-‐‑]")
	_build()
	hide()


func show_result(original: String, correction: String, advice: String, changed: bool) -> void:
	var before := _bounded(original, MAX_TEXT)
	if before.is_empty():
		clear_result()
		return
	var after := _bounded(correction, MAX_TEXT)
	var old_marks: Array[Vector2i] = []
	var new_marks: Array[Vector2i] = []
	if changed and not after.is_empty():
		var changes := _changed_words(before, after)
		old_marks = changes[0]
		new_marks = changes[1]
	_has_changes = not old_marks.is_empty() or not new_marks.is_empty()
	_write(_original, before, old_marks, REMOVED)
	_write(_correction, after if _has_changes else "", new_marks, ADDED)
	_advice.clear()
	_advice.add_text(_bounded(advice, 260) if _has_changes else "")
	_correction.visible = _has_changes
	_advice.visible = _has_changes and not _advice.get_parsed_text().is_empty()
	_check.visible = not _has_changes
	_has_result = true
	_layout_width = 0.0
	_update_card()


func clear_result() -> void:
	_has_result = false
	hide()


func visible_bounds() -> Rect2:
	return _card.get_global_rect() if is_instance_valid(_card) and _card.is_visible_in_tree() else Rect2()


func _process(_delta: float) -> void:
	if _has_result:
		_update_card()


func _changed_words(before: String, after: String) -> Array:
	var old := _words(before)
	var new := _words(after)
	var stride := new.size() + 1
	var lengths := PackedInt32Array()
	lengths.resize((old.size() + 1) * stride)
	for i in range(old.size() - 1, -1, -1):
		for j in range(new.size() - 1, -1, -1):
			var at := i * stride + j
			if old[i]["key"] == new[j]["key"]:
				lengths[at] = 1 + lengths[at + stride + 1]
			else:
				lengths[at] = maxi(lengths[at + stride], lengths[at + 1])
	var old_changes: Array[Vector2i] = []
	var new_changes: Array[Vector2i] = []
	var i := 0
	var j := 0
	while i < old.size() or j < new.size():
		if i < old.size() and j < new.size() and old[i]["key"] == new[j]["key"]:
			i += 1
			j += 1
		elif j == new.size() or (i < old.size() and lengths[(i + 1) * stride + j] >= lengths[i * stride + j + 1]):
			old_changes.push_back(old[i]["span"])
			i += 1
		else:
			new_changes.push_back(new[j]["span"])
			j += 1
	return [old_changes, new_changes]


func _words(line: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for found in _word_pattern.search_all(line):
		result.push_back({
			"key": _joiners.sub(found.get_string().to_lower(), "", true),
			"span": Vector2i(found.get_start(), found.get_end()),
		})
	return result


func _write(label: RichTextLabel, line: String, changes: Array[Vector2i], accent: Color) -> void:
	label.clear()
	var start := 0
	for mark in changes:
		label.add_text(line.substr(start, mark.x - start))
		label.push_color(accent)
		label.add_text(line.substr(mark.x, mark.y - mark.x))
		label.pop()
		start = mark.y
	label.add_text(line.substr(start))


func _bounded(text: String, limit: int) -> String:
	var line := text.strip_edges()
	return line if line.length() <= limit else line.left(limit - 1) + "…"


func _update_card() -> void:
	var ui: Node = _game.ui
	var coach := ui.get_node_or_null("Coach")
	if get_tree().paused or ui.is_menu() or ui.is_editing() or _history_open(ui) or _game._import_dialog or not _game._in_focus:
		hide()
		return
	if coach != null and coach.get("_mode") == "review":
		hide()
		return
	var viewport := get_viewport_rect().size
	var bench := ui.get_node_or_null("Experiment") as Control
	var at_bench := bench != null and bench.is_visible_in_tree()
	var width := clampf(roundf(viewport.x * 0.205), 212.0, 264.0)
	if at_bench:
		width = bench.size.x
	var compact := at_bench and viewport.y < 640.0
	if width != _layout_width or compact != _compact:
		_compact = compact
		_measure(width)
		_layout_width = width
	var guide := _guide_bounds(ui)
	var obstacles := _obstacles(ui, coach, viewport, guide)
	if at_bench:
		_place_at_bench(bench.get_global_rect(), viewport, obstacles)
		return
	var safe_area := Rect2(Vector2(MARGIN, 78.0), Vector2(viewport.x - 2.0 * MARGIN, viewport.y - 78.0 - BOTTOM_INSET))
	var card_size := _card.size
	var left := guide.position.x if guide.has_area() else MARGIN
	var below := guide.end.y + GAP if guide.has_area() else 150.0
	var next_column := guide.end.x + GAP if guide.has_area() else left + width + GAP
	var lower := safe_area.end.y - card_size.y
	var right := safe_area.end.x - card_size.x
	var positions: Array[Vector2] = [
		Vector2(left, below),
		Vector2(next_column, minf(below, lower)),
		Vector2(next_column, 168.0),
		Vector2(right, minf(below, lower)),
		Vector2(right, 168.0),
	]
	_place(positions, safe_area, obstacles)


func _place_at_bench(experiment: Rect2, viewport: Vector2, obstacles: Array[Rect2]) -> void:
	# The camera already reserves the left column. Use its free space
	# down to the actual shortcuts, even in a short window.
	obstacles.append(experiment.grow(6.0))
	for control: Control in [_game.ui._hints_center, _game.ui._prompt_center]:
		if control.is_visible_in_tree() and control.get_child_count():
			obstacles.append(control.get_child(0).get_global_rect().grow(5.0))
	var safe_area := Rect2(Vector2.ZERO, viewport).grow(-MARGIN)
	var positions: Array[Vector2] = [Vector2(experiment.position.x, experiment.end.y + GAP)]
	# Keep the fallback above the right-hand goal and the tray. During
	# installation the outer wheel can travel through this corner too.
	var demo = _game.robot_demo
	if not demo.active or (not demo.assembly.busy() and not demo._inspect and demo._blend == 0.0):
		var top: float = _game.ui._top_panel.get_global_rect().position.y
		positions.append(Vector2(viewport.x - experiment.end.x, top))
	_place(positions, safe_area, obstacles)


func _place(positions: Array[Vector2], safe_area: Rect2, obstacles: Array[Rect2]) -> void:
	for origin: Vector2 in positions:
		var candidate := Rect2(origin.round(), _card.size)
		if _fits(candidate, safe_area, obstacles):
			_card.position = candidate.position
			show()
			return
	hide()


func _history_open(ui: Node) -> bool:
	var pages: Variant = ui.get("_pages")
	if not pages is Dictionary:
		return false
	var history := pages.get("history") as Control
	return history != null and history.is_visible_in_tree()


func _guide_bounds(ui: Node) -> Rect2:
	var guide := ui.get_node_or_null("FirstLessonGuide")
	if guide != null:
		for element in ["FirstLessonCard", "FirstLessonBadge"]:
			var child := guide.find_child(element, true, false) as Control
			if child != null and child.is_visible_in_tree():
				return child.get_global_rect()
	return Rect2()


func _obstacles(ui: Node, coach: Node, viewport: Vector2, guide: Rect2) -> Array[Rect2]:
	var result: Array[Rect2] = [Rect2(viewport * 0.5 - Vector2(38.0, 32.0), Vector2(76.0, 64.0))]
	if guide.has_area():
		result.push_back(guide.grow(6.0))
	for key in ["_speech_panel", "_toast_panel", "_student_panel", "_top_panel", "_listening_panel"]:
		var control := ui.get(key) as Control
		if control != null and control.is_visible_in_tree():
			result.push_back(control.get_global_rect().grow(5.0))
	if coach != null and coach.has_method("visible_bounds"):
		var bounds: Rect2 = coach.visible_bounds()
		if bounds.has_area():
			result.push_back(bounds.grow(6.0))
	return result


func _fits(candidate: Rect2, safe_area: Rect2, obstacles: Array[Rect2]) -> bool:
	if not safe_area.encloses(candidate):
		return false
	for obstacle in obstacles:
		if candidate.intersects(obstacle):
			return false
	return true


func _measure(width: float) -> void:
	_check.position.x = width - PADDING - _check.size.x
	# Keep two readable lines per row above the finish in a 540px view.
	_original.add_theme_font_size_override("normal_font_size", 14 if _compact else 15)
	_correction.add_theme_font_size_override("normal_font_size", 14 if _compact else 15)
	_advice.add_theme_font_size_override("normal_font_size", 12 if _compact else 13)
	var y := 25.0 if _compact else 29.0
	var lines := 41.0 if _compact else 47.0
	var body_width := width - 2.0 * PADDING
	y = _fit_row(_original, y, body_width, lines)
	if _has_changes:
		y = _fit_row(_correction, y + 3.0, body_width, lines)
		if _advice.visible:
			y = _fit_row(_advice, y + 5.0, body_width, 35.0 if _compact else 39.0)
	_card.size = Vector2(width, y + PADDING)


func _fit_row(row: RichTextLabel, y: float, width: float, line_limit: float) -> float:
	row.position = Vector2(PADDING, y)
	row.size.x = width
	row.size.y = minf(line_limit, ceilf(row.get_content_height()))
	return y + row.size.y


func _build() -> void:
	_card = Panel.new()
	_card.name = "PhraseFeedback"
	_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = PAPER
	style.set_corner_radius_all(9)
	style.set_border_width_all(1)
	style.border_color = Color(0.80, 0.84, 0.76)
	style.shadow_color = Color(0.12, 0.18, 0.15, 0.18)
	style.shadow_size = 3
	style.shadow_offset = Vector2(0, 2)
	_card.add_theme_stylebox_override("panel", style)
	add_child(_card)
	_heading = Label.new()
	_heading.text = "МОЯ ФРАЗА"
	_heading.position = Vector2(PADDING, 8.0)
	_heading.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_heading.add_theme_font_size_override("font_size", 11)
	_heading.add_theme_color_override("font_color", MUTED)
	_card.add_child(_heading)
	_check = Label.new()
	_check.text = "✓"
	_check.size = Vector2(18.0, 20.0)
	_check.position.y = 5.0
	_check.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_check.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_check.add_theme_font_size_override("font_size", 16)
	_check.add_theme_color_override("font_color", ADDED)
	_card.add_child(_check)
	_original = _body_label("OriginalPhrase", 15, INK)
	_correction = _body_label("CorrectedPhrase", 15, INK)
	_advice = _body_label("Advice", 13, MUTED)


func _body_label(node_name: String, font_size: int, color: Color) -> RichTextLabel:
	var label := RichTextLabel.new()
	label.name = node_name
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.focus_mode = Control.FOCUS_NONE
	label.clip_contents = true
	label.bbcode_enabled = false
	label.scroll_active = false
	label.selection_enabled = false
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("normal_font_size", font_size)
	label.add_theme_color_override("default_color", color)
	_card.add_child(label)
	return label
