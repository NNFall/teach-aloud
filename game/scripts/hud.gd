extends CanvasLayer

signal submitted(text: String)
signal option(key: String, value: Variant)
signal command(action: String)
signal practice_dictionary_loaded(path: String)

const PAPER = Color(0.12, 0.22, 0.19, 1.0)
const MUTED = Color(0.34, 0.42, 0.37, 1.0)
const MINT = Color(0.10, 0.38, 0.30, 1.0)
const AMBER = Color(0.68, 0.39, 0.16, 1.0)
const PANEL = Color(0.985, 0.975, 0.935, 0.97)
const PANEL_LIGHT = Color(0.985, 0.975, 0.935, 0.98)
const LIGHT_TEXT = Color(0.985, 0.98, 0.94, 1.0)


class StatusDot:
	extends Control
	var tint: Color = Color(0.67, 0.43, 0.19, 1.0)
	var speaking := false

	func _draw() -> void:
		var center := size * 0.5
		if not speaking:
			draw_circle(center, 3.5, tint, true, -1.0, true)
			return
		# A speaking indicator, not an audio level meter.
		var phase := Time.get_ticks_msec() * 0.008
		for i in 3:
			var middle := center + Vector2(4 * (i - 1), 0)
			var extent := Vector2(0, 3.5 + 2.0 * sin(phase + 2.1 * i))
			draw_line(middle - extent, middle + extent, tint, 2.0, true)


class PupilGlyph:
	extends Control
	var is_max := false

	func _draw() -> void:
		# Match the pupils' clothing and Max's glasses at a glance.
		var shirt := Color("d87833") if is_max else Color("379cca")
		var hair := Color("47291f") if is_max else Color("894a2d")
		var skin := Color("eeb284") if is_max else Color("ffcca0")
		draw_circle(Vector2(17, 17), 17, Color("f9e5c7") if is_max else Color("d3ebf2"), true, -1.0, true)
		draw_arc(Vector2(17, 17), 12, PI * 0.23, PI * 0.77, 24, shirt, 10, true)
		draw_circle(Vector2(17, 14), 10.5, hair, true, -1.0, true)
		for x in [8, 26]:
			draw_circle(Vector2(x, 17), 2.5, skin, true, -1.0, true)
		draw_circle(Vector2(17, 16), 9, skin, true, -1.0, true)
		draw_arc(Vector2(12, 4), 6, 0.05 * PI, 0.61 * PI, 10, hair, 5, true)
		draw_arc(Vector2(24, 4), 6, 0.36 * PI, 0.97 * PI, 10, hair, 5, true)
		for x in [13, 21]:
			draw_circle(Vector2(x, 16), 1.15, Color("453129"), true, -1.0, true)
			if is_max:
				draw_arc(Vector2(x, 16), 3.2, 0.0, TAU, 16, Color("234840"), 1.3, true)
		if is_max:
			draw_line(Vector2(16, 16), Vector2(18, 16), Color("234840"), 1.25)
		draw_arc(Vector2(17, 18.5), 2.5, PI * 0.18, PI * 0.82, 10, Color("a0563b"), 1.1, true)


class MicrophoneGlyph:
	extends Control

	var settings := false

	func _draw() -> void:
		var color := Color("fffdf5")
		if settings:
			for i in 3:
				var y := 4 + 6 * i
				draw_line(Vector2(1, y), Vector2(17, y), color, 1.6, true)
				draw_circle(Vector2(12 if i == 1 else 6, y), 2.5, color, true, -1.0, true)
			return
		draw_arc(Vector2(9, 5), 3.0, PI, TAU, 12, color, 1.6, true)
		draw_arc(Vector2(9, 9), 3.0, 0.0, PI, 12, color, 1.6, true)
		for x in [6, 12]:
			draw_line(Vector2(x, 5), Vector2(x, 9), color, 1.6, true)
		draw_arc(Vector2(9, 9), 6.0, 0.0, PI, 18, color, 1.6, true)
		draw_line(Vector2(9, 15), Vector2(9, 19), color, 1.6, true)
		draw_line(Vector2(5, 19), Vector2(13, 19), color, 1.6, true)

var _root: Control
var _emphasis: FontVariation
var _crosshair: Control
var _status_label: Label
var _offline_label: Label
var _top_panel: PanelContainer
var _student_panel: PanelContainer
var _student_label: Label
var _student_heading: Label
var _volunteer := ""
var _student_glyph: PupilGlyph
var _speaker_label: Label
var _student_markers: Dictionary = {}
var _connection_label: Label
var _held_label: Label
var _slide_label: Label
var _slide_separator: Control
var _status_dot: StatusDot
var _mic_button: Button
var _mic_icon: MicrophoneGlyph
var _mic_held: bool = false
var _prompt_label: Label
var _prompt_center: CenterContainer
var _hints_center: CenterContainer
var _shortcut_row: HBoxContainer
var _talk_hint: Label
var _presenter := false
var _demo := false
var _assembly := false
var _seated := false
var _projecting := false
var _presenting := false
var _toast_panel: PanelContainer
var _toast_label: Label
var _speech_panel: PanelContainer
var _speech_name: Label
var _speech_label: Label
var _listening_panel: PanelContainer
var _repeat_button: Button
var _reply_text_button: Button
var _text_panel: PanelContainer
var _text_heading: Label
var _text_input: LineEdit
var _menu_overlay: Control
var _pages: Dictionary = {}
var _controls_tabs: Dictionary = {}
var _controls_sections: Dictionary = {}
var _current_page: String = "pause"
var _history_body: RichTextLabel
var _history_recap = preload("res://scripts/recap.gd").new()
var _lesson_rows: Array = []
var _history_summary: Label
var _history_dictionary_status: Label
var _history_words_action: Button
var _history_words_result: RichTextLabel
var _history_picker: FileDialog
var _ai_toggle: CheckButton
var _settings_intro: Label
var _voice_toggle: CheckButton
var _effects_toggle: CheckButton
var _questions_toggle: CheckButton
var _subtitles_toggle: CheckButton
var _feedback_toggle: CheckButton
var _input_select: OptionButton
var _output_select: OptionButton
var _privacy_label: Label
var _speed_slider: HSlider
var _speed_value: Label
var _sensitivity_slider: HSlider
var _sensitivity_value: Label

var _options: Dictionary = {
	"ai": false,
	"voice": false,
	"effects": true,
	"questions": true,
	"subtitles": false,
	"line_feedback": true,
	"speed": 1.0,
	"sensitivity": 0.002,
	"input_device": "Default",
	"output_device": "Default"
}
var _actor: String = "leo"
var _speaker: String = ""
var _connected: bool = false
var _recognition_ready := false
var _busy: bool = false
var _thinking: bool = false
var _speaking: bool = false
var _replaying: bool = false
var _recording: bool = false
var _record_remaining := -1
var _voice_state: String = "unavailable"
var _held: String = ""
var _menu_open: bool = false
var _course_open := false
var _editing: bool = false
var _syncing: bool = false
var _toast_generation: int = 0
var _speech_generation: int = 0
var _speech_visible: bool = false
var _repeat_actor: String = ""
var _text_actor: String = ""
var _repeat_available: bool = false
var _has_context: bool = false
var _show_names_until: int = 0


func setup() -> void:
	if is_instance_valid(_root):
		return
	process_mode = Node.PROCESS_MODE_ALWAYS
	_emphasis = FontVariation.new()
	_emphasis.base_font = ThemeDB.fallback_font
	_emphasis.variation_embolden = 0.38
	_root = Control.new()
	_root.name = "TeachAloudHUD"
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	_fill(_root)
	_build_student_markers()
	_build_top_bar()
	_build_student_panel()
	_build_crosshair()
	_build_bottom_bar()
	_build_toast()
	_build_text_entry()
	_build_menu()
	_refresh_status()
	set_slide(false, 0, 0, "")
	_update_bottom_hint()
	get_viewport().size_changed.connect(_fit_hud_text)
	_show_names_until = Time.get_ticks_msec() + 4000


func _fill(control: Control) -> void:
	control.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _style(background: Color, radius: int = 12, border: Color = Color(0, 0, 0, 0), border_width: int = 0, padding: int = 10) -> StyleBoxFlat:
	var result = StyleBoxFlat.new()
	result.bg_color = background
	result.set_corner_radius_all(radius)
	result.border_color = border
	result.set_border_width_all(border_width)
	result.content_margin_left = padding
	result.content_margin_right = padding
	result.content_margin_top = padding
	result.content_margin_bottom = padding
	return result


func _panel(background: Color, padding: int = 10, radius: int = 12) -> PanelContainer:
	var panel = PanelContainer.new()
	var box = _style(background, radius, Color(0.45, 0.55, 0.47, 0.36), 1, padding)
	box.shadow_color = Color(0.10, 0.18, 0.13, 0.12)
	box.shadow_size = 3
	box.shadow_offset = Vector2(0, 2)
	panel.add_theme_stylebox_override("panel", box)
	return panel


func _hud_panel(horizontal: int, vertical: int, radius: int = 12, color: Color = PANEL) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := _style(color, radius, Color.TRANSPARENT, 0, vertical)
	style.content_margin_left = horizontal
	style.content_margin_right = horizontal
	style.shadow_color = Color(0.13, 0.19, 0.15, 0.14)
	style.shadow_offset = Vector2(0, 2)
	style.shadow_size = 5
	panel.add_theme_stylebox_override("panel", style)
	return panel


func _strong_label(text: String, size: int, color: Color = PAPER) -> Label:
	var label := _label(text, size, color)
	label.add_theme_font_override("font", _emphasis)
	return label


func _label(text: String, size: int = 15, color: Color = PAPER) -> Label:
	var label = Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _button(text: String, primary: bool = false) -> Button:
	var button = Button.new()
	button.text = text
	button.custom_minimum_size.y = 39
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.add_theme_font_size_override("font_size", 15)
	var ink = LIGHT_TEXT if primary else PAPER
	button.add_theme_color_override("font_color", ink)
	button.add_theme_color_override("font_hover_color", ink)
	button.add_theme_color_override("font_pressed_color", ink)
	var normal = Color(0.09, 0.37, 0.29, 1.0) if primary else Color(0.92, 0.94, 0.89, 1.0)
	var hover = Color(0.12, 0.43, 0.34, 1.0) if primary else Color(0.86, 0.91, 0.86, 1.0)
	var pressed = Color(0.07, 0.29, 0.23, 1.0) if primary else Color(0.82, 0.88, 0.82, 1.0)
	button.add_theme_stylebox_override("normal", _style(normal, 8, Color(0.42, 0.58, 0.48, 0.35), 1, 10))
	button.add_theme_stylebox_override("hover", _style(hover, 8, MINT, 1, 10))
	button.add_theme_stylebox_override("pressed", _style(pressed, 8, MINT, 1, 10))
	button.add_theme_stylebox_override("focus", _style(Color(0, 0, 0, 0), 8, MINT, 2, 0))
	return button


func _emit_button(parent: Node, text: String, action: String, primary: bool = false) -> Button:
	var button = _button(text, primary)
	parent.add_child(button)
	button.pressed.connect(func() -> void: command.emit(action))
	return button


func _build_top_bar() -> void:
	var center = CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	center.offset_left = 18
	center.offset_right = -18
	center.offset_top = 16
	center.offset_bottom = 66
	_top_panel = _hud_panel(5, 5)
	var status_style := _top_panel.get_theme_stylebox("panel") as StyleBoxFlat
	status_style.content_margin_left = 14
	center.add_child(_top_panel)
	var row = HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_panel.add_child(row)

	var state := VBoxContainer.new()
	state.add_theme_constant_override("separation", -1)
	state.mouse_filter = Control.MOUSE_FILTER_IGNORE
	state.custom_minimum_size.x = 122
	state.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(state)
	_status_label = _strong_label("Жду реплику", 15)
	state.add_child(_status_label)
	_offline_label = _strong_label("", 15, Color("995018"))
	_offline_label.hide()
	state.add_child(_offline_label)
	_speaker_label = _strong_label("", 15, MINT)
	_speaker_label.hide()
	state.add_child(_speaker_label)
	var connection := HBoxContainer.new()
	connection.add_theme_constant_override("separation", 4)
	connection.mouse_filter = Control.MOUSE_FILTER_IGNORE
	state.add_child(connection)
	_status_dot = StatusDot.new()
	_status_dot.custom_minimum_size = Vector2(8, 10)
	_status_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_status_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	connection.add_child(_status_dot)
	_connection_label = _label("", 12, MUTED)
	_connection_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	connection.add_child(_connection_label)
	_slide_separator = _separator()
	_slide_separator.visible = false
	row.add_child(_slide_separator)
	_slide_label = _label("", 14, MUTED)
	_slide_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_slide_label.visible = false
	row.add_child(_slide_label)
	_mic_button = _button("Говорить", true)
	_mic_button.custom_minimum_size = Vector2(146, 40)
	_mic_button.add_theme_font_override("font", _emphasis)
	_mic_button.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_mic_button.focus_mode = Control.FOCUS_NONE
	row.add_child(_mic_button)
	_mic_icon = MicrophoneGlyph.new()
	_mic_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mic_button.add_child(_mic_icon)
	_mic_icon.anchor_top = 0.5
	_mic_icon.anchor_bottom = 0.5
	_mic_icon.offset_left = 13
	_mic_icon.offset_right = 31
	_mic_icon.offset_top = -10
	_mic_icon.offset_bottom = 10
	_mic_button.button_down.connect(_mic_press)
	_mic_button.button_up.connect(_mic_release)


func _build_student_panel() -> void:
	_student_panel = _hud_panel(10, 6)
	_student_panel.custom_minimum_size = Vector2(209, 50)
	_root.add_child(_student_panel)
	_student_panel.position = Vector2(16, 16)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 9)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_student_panel.add_child(row)
	_student_glyph = PupilGlyph.new()
	_student_glyph.custom_minimum_size = Vector2(34, 34)
	_student_glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_student_glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_student_glyph)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", -1)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(box)
	_student_heading = _label("Следующий ученик", 12, MUTED)
	box.add_child(_student_heading)
	_student_label = _strong_label("Лео  ·  Tab сменить", 14)
	box.add_child(_student_label)


func _build_student_markers() -> void:
	for actor in ["leo", "max"]:
		var panel := _hud_panel(10, 4, 14, Color("214739f5"))
		panel.hide()
		_root.add_child(panel)
		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_theme_constant_override("separation", 5)
		panel.add_child(row)
		var dot := StatusDot.new()
		dot.custom_minimum_size = Vector2(12, 12)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(dot)
		var name_label := _strong_label("", 13, LIGHT_TEXT)
		name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(name_label)
		_student_markers[actor] = {"panel": panel, "dot": dot, "label": name_label}


func set_volunteer(actor: String) -> void:
	if _volunteer == actor:
		return
	_volunteer = actor
	_refresh_status()


func _update_marker(entry: Dictionary, actor: String) -> void:
	var dot: StatusDot = entry.dot
	var label: Label = entry.label
	var marker: PanelContainer = entry.panel
	var activity := " · выбран" if actor == _actor else ""
	if actor == _volunteer:
		activity = " · вопрос"
	if actor == _speaker:
		activity = " · повтор" if _replaying else " · говорит"
	var caption := _actor_name(actor) + activity
	if label.text != caption:
		label.text = caption
		dot.visible = not activity.is_empty()
		dot.speaking = actor == _speaker and not _replaying
		dot.tint = Color("a9e3ca") if actor != _speaker else (Color("ffc878") if _replaying else Color("94ffcf"))
		dot.queue_redraw()
		marker.reset_size()
	if dot.speaking:
		dot.queue_redraw()


func update_student_markers(camera: Camera3D, actors: Dictionary) -> void:
	if camera == null or not camera.is_inside_tree() or not is_instance_valid(_root):
		return
	var show_names := Time.get_ticks_msec() <= _show_names_until
	if _demo or _presenter or is_menu() or _editing or (not show_names and _speaker.is_empty() and _volunteer.is_empty()):
		for entry: Dictionary in _student_markers.values():
			entry.panel.hide()
		return
	var viewport_size := get_viewport().get_visible_rect().size
	var safe_area := Rect2(Vector2(8, 8), viewport_size - Vector2(16, 16))
	var crosshair_area := Rect2(viewport_size * 0.5 - Vector2(30, 30), Vector2(60, 60))
	var occupied: Array[Rect2] = []
	var face_areas: Array[Rect2] = []
	for pupil_value in actors.values():
		var visible_pupil := pupil_value as Node3D
		if visible_pupil == null or not visible_pupil.is_inside_tree() or not visible_pupil.has_method("eyes_transform"):
			continue
		var eyes_at := Transform3D(visible_pupil.eyes_transform()).origin
		if camera.is_position_behind(eyes_at):
			continue
		var face_center := camera.unproject_position(eyes_at)
		var face_top := camera.unproject_position(eyes_at + Vector3.UP * 0.18)
		var face_bottom := camera.unproject_position(eyes_at - Vector3.UP * 0.16)
		var face_height := maxf(12.0, absf(face_bottom.y - face_top.y))
		face_areas.append(Rect2(Vector2(face_center.x - face_height * 0.55, minf(face_top.y, face_bottom.y)), Vector2(face_height * 1.1, face_height)))
	var order := [_speaker, _actor, "leo", "max"]
	var drawn: Array[String] = []
	for actor: String in order:
		if actor.is_empty() or drawn.has(actor) or not _student_markers.has(actor):
			continue
		drawn.append(actor)
		var entry: Dictionary = _student_markers[actor]
		var marker: PanelContainer = entry["panel"]
		marker.hide()
		if actor != _speaker and actor != _volunteer and not show_names:
			continue
		var pupil := actors.get(actor) as Node3D
		if pupil == null or not pupil.is_inside_tree():
			continue
		var eyes := pupil.global_position + Vector3.UP * 1.22
		if pupil.has_method("eyes_transform"):
			eyes = Transform3D(pupil.eyes_transform()).origin
		var head := eyes + Vector3.UP * 0.28
		if camera.is_position_behind(head):
			continue
		var query := PhysicsRayQueryParameters3D.create(camera.global_position, eyes, 1 | 2 | 4)
		var viewer := camera.get_parent() as CollisionObject3D
		if viewer != null:
			query.exclude = [viewer.get_rid()]
		var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty() and hit.get("collider") != pupil:
			continue
		var screen := camera.unproject_position(head)
		_update_marker(entry, actor)
		var bounds := Rect2()
		var found := false
		for shift in [0.0, 72.0, -72.0, 144.0, -144.0]:
			var candidate := Rect2(screen - Vector2(marker.size.x * 0.5, marker.size.y + 4) + Vector2(shift, 0), marker.size)
			if not safe_area.encloses(candidate) or candidate.intersects(crosshair_area) or _marker_overlays_ui(candidate):
				continue
			var overlaps := false
			for other in occupied + face_areas:
				if candidate.intersects(other):
					overlaps = true
					break
			if not overlaps:
				bounds = candidate
				found = true
				break
		if not found:
			continue
		marker.position = bounds.position.round()
		marker.show()
		occupied.append(bounds)


func _marker_overlays_ui(bounds: Rect2) -> bool:
	for control in [_top_panel, _student_panel, _toast_panel, _speech_panel, _text_panel, _listening_panel]:
		if is_instance_valid(control) and control.is_visible_in_tree() and bounds.intersects(control.get_global_rect()):
			return true
	if is_instance_valid(_prompt_center) and _prompt_center.is_visible_in_tree():
		var panel := _prompt_label.get_parent() as Control
		if panel != null and bounds.intersects(panel.get_global_rect()):
			return true
	if is_instance_valid(_hints_center) and _hints_center.is_visible_in_tree() and _hints_center.get_child_count() > 0:
		var hints := _hints_center.get_child(0) as Control
		if hints != null and bounds.intersects(hints.get_global_rect()):
			return true
	var guide := get_node_or_null("FirstLessonGuide")
	if guide != null:
		for element in ["FirstLessonCard", "FirstLessonBadge"]:
			var card := guide.find_child(element, true, false) as Control
			if card != null and card.is_visible_in_tree() and bounds.intersects(card.get_global_rect()):
				return true
	var coach := get_node_or_null("Coach")
	if coach != null and coach.has_method("visible_bounds") and bounds.intersects(coach.visible_bounds()):
		return true
	var line_card := get_node_or_null("LineCard")
	if line_card != null and line_card.has_method("visible_bounds") and bounds.intersects(line_card.visible_bounds()):
		return true
	return false


func _separator() -> Control:
	var separator = ColorRect.new()
	separator.color = Color(0.68, 0.74, 0.67, 0.65)
	separator.custom_minimum_size = Vector2(1, 24)
	separator.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	separator.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return separator


func _mic_press() -> void:
	if _mic_held or _editing or is_menu():
		return
	if _needs_voice_setup():
		if _demo:
			notify(_mic_button.tooltip_text)
		else:
			command.emit("voice_settings")
	else:
		_mic_held = true
		command.emit("mic_start")


func _mic_release() -> void:
	if _mic_held:
		_mic_held = false
		command.emit("mic_stop")


func _build_crosshair() -> void:
	_crosshair = Control.new()
	_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_crosshair)
	_crosshair.anchor_left = 0.5
	_crosshair.anchor_right = 0.5
	_crosshair.anchor_top = 0.5
	_crosshair.anchor_bottom = 0.5
	var horizontal = ColorRect.new()
	horizontal.color = Color(0.96, 0.98, 0.91, 0.88)
	horizontal.mouse_filter = Control.MOUSE_FILTER_IGNORE
	horizontal.position = Vector2(-7, -1)
	horizontal.size = Vector2(14, 2)
	_crosshair.add_child(horizontal)
	var vertical = ColorRect.new()
	vertical.color = horizontal.color
	vertical.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vertical.position = Vector2(-1, -7)
	vertical.size = Vector2(2, 14)
	_crosshair.add_child(vertical)


func _key_hint(key: String, description: String) -> HBoxContainer:
	var pair := HBoxContainer.new()
	pair.add_theme_constant_override("separation", 12)
	pair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var key_label := _strong_label(key, 13, MINT)
	key_label.add_theme_stylebox_override("normal", _style(Color("deecdf"), 6, Color.TRANSPARENT, 0, 2))
	key_label.custom_minimum_size = Vector2(102, 24)
	key_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	key_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	pair.add_child(key_label)
	var detail := _label(description, 14)
	detail.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pair.add_child(detail)
	return pair


func _build_bottom_bar() -> void:
	var bottom = VBoxContainer.new()
	_root.add_child(bottom)
	bottom.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	bottom.offset_left = 16
	bottom.offset_right = -16
	bottom.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bottom.offset_top = -16
	bottom.offset_bottom = -16
	bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.alignment = BoxContainer.ALIGNMENT_END
	bottom.add_theme_constant_override("separation", 8)
	# Subtitles, the current action and the shortcuts grow upwards as one stack.
	_build_speech(bottom)

	var prompt_center = CenterContainer.new()
	_prompt_center = prompt_center
	prompt_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.add_child(prompt_center)
	var prompt_panel := _hud_panel(14, 7, 11)
	prompt_center.add_child(prompt_panel)
	_prompt_label = _strong_label("", 15, MINT)
	_prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	prompt_panel.add_child(_prompt_label)

	var controls := HBoxContainer.new()
	controls.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	controls.mouse_filter = Control.MOUSE_FILTER_IGNORE
	controls.add_theme_constant_override("separation", 8)
	bottom.add_child(controls)
	_hints_center = CenterContainer.new()
	_hints_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	controls.add_child(_hints_center)
	var hint_panel := _hud_panel(12, 8)
	_hints_center.add_child(hint_panel)
	_shortcut_row = HBoxContainer.new()
	_shortcut_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint_panel.add_child(_shortcut_row)
	_fill_shortcuts()
	_build_listening(controls)


func _fill_shortcuts() -> void:
	for control in _shortcut_row.get_children():
		control.free()
	var shortcuts: Array
	if _presenter:
		shortcuts = [["← →", "листать"], ["Q", "вопрос по слайду"]]
	elif _assembly:
		shortcuts = [["1–4", "деталь"], ["E", "поставить / снять"]] if _demo else [["Z", "к деталям"], ["P", "завершить показ"]]
	elif _demo:
		shortcuts = [["↑", "пуск / пауза"], ["← →", "маршрут"]]
	elif _projecting:
		shortcuts = [["↑", "пуск / пауза"], ["Z", "полигон"], ["P", "завершить показ"]]
	elif _seated:
		shortcuts = [["F", "встать"], ["← →", "листать"] if _presenting else ["P", "слайды"]]
	else:
		shortcuts = [["WASD", "ходить"], ["← →", "листать"] if _presenting else ["M", "карта"]]
	if _presenting and not _presenter and not _demo and not _projecting:
		shortcuts.append(["X", "увеличить"])
	var escape := "выйти" if _demo or _presenter else "пауза"
	if _assembly and _demo:
		escape = "к полигону"
	shortcuts.append_array([["Enter", "текст"], ["Пробел", ""], ["Esc", escape]])
	for shortcut in shortcuts:
		var pair := HBoxContainer.new()
		pair.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pair.add_theme_constant_override("separation", 6)
		_shortcut_row.add_child(pair)
		var key := _strong_label(shortcut[0], 13, MINT)
		var cap := _style(Color("deecdf"), 6, Color.TRANSPARENT, 0, 2)
		cap.content_margin_left = 6
		cap.content_margin_right = 6
		key.add_theme_stylebox_override("normal", cap)
		key.custom_minimum_size = Vector2(24, 24)
		key.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		key.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		pair.add_child(key)
		var description := _label(shortcut[1], 13)
		description.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		pair.add_child(description)
		if shortcut[0] == "Пробел":
			_talk_hint = description
	_fit_shortcuts(get_viewport().get_visible_rect().size.x)


func _fit_shortcuts(width: float) -> void:
	# Reserve space for both listening buttons even before a reply arrives.
	var compact := width < 1040.0 and _shortcut_row.get_child_count() >= 6
	var gap := 13 if compact else 17
	if _shortcut_row.get_theme_constant("separation") != gap:
		_shortcut_row.add_theme_constant_override("separation", gap)
	_talk_hint.text = "говорить" if compact or (_projecting and not _demo) else "удерживать и говорить"
	_refresh_talk_hint()


func _refresh_talk_hint() -> void:
	# Muting pupil speech does not disable recognition of the teacher.
	_talk_hint.get_parent().visible = _recording or (_options.ai and _recognition_ready)


func set_teaching_mode(seated: bool, projecting: bool, presenting: bool) -> void:
	if seated == _seated and projecting == _projecting and presenting == _presenting:
		return
	_seated = seated
	_projecting = projecting
	_presenting = presenting
	if not _demo:
		_fill_shortcuts()


func set_presenter(enabled: bool) -> void:
	if _presenter == enabled:
		return
	_presenter = enabled
	_position_text_entry()
	_fill_shortcuts()
	_fit_hud_text()
	_update_bottom_hint()
	_refresh_status()


func set_assembly(enabled: bool) -> void:
	if _assembly == enabled:
		return
	_assembly = enabled
	_fill_shortcuts()
	_refresh_status()


func set_demo(active: bool) -> void:
	if _demo == active:
		return
	_demo = active
	_position_text_entry()
	if active:
		for entry: Dictionary in _student_markers.values():
			entry.panel.hide()
	else:
		_show_names_until = Time.get_ticks_msec() + 4000
	_fill_shortcuts()
	_update_bottom_hint()
	_refresh_status()


func _build_toast() -> void:
	var center = CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	center.offset_top = 78
	center.offset_bottom = 118
	_toast_panel = _hud_panel(14, 9, 11, PANEL_LIGHT)
	_toast_panel.visible = false
	center.add_child(_toast_panel)
	_toast_label = _label("", 15, PAPER)
	_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_toast_panel.add_child(_toast_label)


func _build_speech(bottom: VBoxContainer) -> void:
	_speech_panel = _hud_panel(16, 8)
	_speech_panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_speech_panel.visible = false
	bottom.add_child(_speech_panel)
	var box = VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 1)
	_speech_panel.add_child(box)
	_speech_name = _strong_label("", 12, MINT)
	_speech_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_speech_name)
	_speech_label = _label("", 18, PAPER)
	_speech_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_speech_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_speech_label)


func _build_listening(controls: HBoxContainer) -> void:
	_listening_panel = _hud_panel(4, 4)
	controls.add_child(_listening_panel)
	var buttons := HBoxContainer.new()
	buttons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	buttons.add_theme_constant_override("separation", 5)
	_listening_panel.add_child(buttons)
	_repeat_button = _emit_button(buttons, "J  Повтор", "repeat")
	_reply_text_button = _emit_button(buttons, "K  Текст", "reply_text")
	for button in [_repeat_button, _reply_text_button]:
		button.focus_mode = Control.FOCUS_NONE
		button.alignment = HORIZONTAL_ALIGNMENT_CENTER
		button.custom_minimum_size = Vector2(84, 32)
		button.add_theme_font_size_override("font_size", 13)
		button.add_theme_font_override("font", _emphasis)
		button.add_theme_color_override("font_disabled_color", MUTED)
		button.add_theme_stylebox_override("normal", _style(Color("deecdf"), 8, Color.TRANSPARENT, 0, 5))
		button.add_theme_stylebox_override("hover", _style(Color("cee5d4"), 8, Color.TRANSPARENT, 0, 5))
		button.add_theme_stylebox_override("pressed", _style(Color("bfdbc9"), 8, Color.TRANSPARENT, 0, 5))
		button.add_theme_stylebox_override("disabled", _style(Color(0.94, 0.94, 0.90, 1.0), 8, Color.TRANSPARENT, 0, 5))
	_listening_panel.hide()


func _position_text_entry() -> void:
	# Keep numbered parts and the slide above the field while typing.
	_text_panel.offset_top = -112 if _demo or _presenter else -218
	_text_panel.offset_bottom = -26 if _demo or _presenter else -132


func _build_text_entry() -> void:
	_text_panel = _hud_panel(14, 12)
	_root.add_child(_text_panel)
	_text_panel.anchor_left = 0.22
	_text_panel.anchor_right = 0.78
	_text_panel.anchor_top = 1.0
	_text_panel.anchor_bottom = 1.0
	_position_text_entry()
	_text_panel.visible = false
	var box = VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	_text_panel.add_child(box)
	_text_heading = _strong_label("", 13, MINT)
	box.add_child(_text_heading)
	_text_input = LineEdit.new()
	_text_input.placeholder_text = "Напиши фразу на английском"
	_text_input.custom_minimum_size.y = 39
	_text_input.max_length = 1500
	_text_input.add_theme_font_size_override("font_size", 16)
	_text_input.add_theme_color_override("font_color", PAPER)
	_text_input.add_theme_color_override("font_placeholder_color", MUTED)
	_text_input.add_theme_color_override("caret_color", MINT)
	_text_input.add_theme_stylebox_override("normal", _style(Color(1.0, 1.0, 0.985, 1), 7, Color(0.58, 0.69, 0.60, 1), 1, 8))
	_text_input.add_theme_stylebox_override("focus", _style(Color(1.0, 1.0, 0.985, 1), 7, MINT, 2, 8))
	box.add_child(_text_input)
	_text_input.text_submitted.connect(_on_text_submitted)


func _page(title: String, description: String) -> VBoxContainer:
	var box = VBoxContainer.new()
	box.name = title
	box.add_theme_constant_override("separation", 8)
	var brand = _label("TEACH ALOUD  /  ENGLISH CLASSROOM SIMULATOR", 11, MINT)
	box.add_child(brand)
	var heading = _label(title, 25, PAPER)
	box.add_child(heading)
	if not description.is_empty():
		var intro = _label(description, 14, MUTED)
		intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(intro)
	return box


func _back_button(parent: Node) -> void:
	var back = _button("←  Назад")
	parent.add_child(back)
	back.pressed.connect(func() -> void: _show_page("pause"))


func _build_menu() -> void:
	_menu_overlay = Control.new()
	_root.add_child(_menu_overlay)
	_fill(_menu_overlay)
	_menu_overlay.visible = false
	_menu_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	var dim = ColorRect.new()
	dim.color = Color(0.05, 0.09, 0.075, 0.48)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_menu_overlay.add_child(dim)
	_fill(dim)
	var center = CenterContainer.new()
	_menu_overlay.add_child(center)
	_fill(center)
	var frame = _panel(Color(0.985, 0.978, 0.946, 1.0), 18, 14)
	frame.custom_minimum_size = Vector2(640, 0)
	center.add_child(frame)
	var stack = Control.new()
	stack.custom_minimum_size = Vector2(602, 520)
	frame.add_child(stack)
	var frame_style := frame.get_theme_stylebox("panel") as StyleBoxFlat
	_menu_overlay.resized.connect(func() -> void:
		var padding := clampf((_menu_overlay.size.y - stack.custom_minimum_size.y) * 0.5 - 4.0, 6.0, 18.0)
		frame_style.content_margin_top = padding
		frame_style.content_margin_bottom = padding
	)

	var pause = _page("Пауза", "Вернись к уроку или настрой занятие.")
	_pages["pause"] = pause
	stack.add_child(pause)
	_fill(pause)
	var lesson_menu := HBoxContainer.new()
	lesson_menu.add_theme_constant_override("separation", 8)
	pause.add_child(lesson_menu)
	_emit_button(lesson_menu, "Продолжить урок", "resume", true)
	_emit_button(lesson_menu, "Карта занятий    M", "course")
	_emit_button(lesson_menu, "Сценки", "scenes")
	_emit_button(lesson_menu, "Полигон робота", "robot_demo")
	var settings = _button("Настройки звука и ИИ")
	pause.add_child(settings)
	settings.pressed.connect(func() -> void: _show_page("settings"))
	var controls = _button("Управление и подсказки    F1")
	pause.add_child(controls)
	controls.pressed.connect(func() -> void:
		if _demo or _projecting:
			show_controls("robot")
		elif _presenter or _presenting:
			show_controls("slides")
		else:
			show_controls()
	)
	var lesson_actions = HBoxContainer.new()
	lesson_actions.add_theme_constant_override("separation", 8)
	pause.add_child(lesson_actions)
	_emit_button(lesson_actions, "История занятия", "history")
	_emit_button(lesson_actions, "Загрузить слайды…", "import")
	var resets = HBoxContainer.new()
	resets.add_theme_constant_override("separation", 8)
	pause.add_child(resets)
	_emit_button(resets, "Пример слайдов", "reset_slides")
	_emit_button(resets, "Начать кабинет заново", "reset_room")
	var spacer = Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pause.add_child(spacer)
	_emit_button(pause, "Выйти из игры", "quit")

	_build_settings_page(stack)
	_build_controls_page(stack)
	_build_history_page(stack)
	_show_page("pause")


func _toggle_texture(active: bool) -> ImageTexture:
	var image = Image.create(36, 20, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var track = Color(0.10, 0.41, 0.31, 1.0) if active else Color(0.70, 0.75, 0.69, 1.0)
	var knob_x = 26.0 if active else 9.0
	for y in range(20):
		for x in range(36):
			var center_x = clampf(float(x), 9.0, 26.0)
			var dx = float(x) - center_x
			var dy = float(y) - 9.5
			if dx * dx + dy * dy <= 9.0 * 9.0:
				image.set_pixel(x, y, track)
			var kx = float(x) - knob_x
			if kx * kx + dy * dy <= 6.5 * 6.5:
				image.set_pixel(x, y, LIGHT_TEXT)
	return ImageTexture.create_from_image(image)


func _decorate_toggle(toggle: CheckButton) -> void:
	var checked = _toggle_texture(true)
	var unchecked = _toggle_texture(false)
	for icon_name in ["checked", "checked_disabled", "checked_mirrored", "checked_disabled_mirrored"]:
		toggle.add_theme_icon_override(icon_name, checked)
	for icon_name in ["unchecked", "unchecked_disabled", "unchecked_mirrored", "unchecked_disabled_mirrored"]:
		toggle.add_theme_icon_override(icon_name, unchecked)
	for color_name in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		toggle.add_theme_color_override(color_name, PAPER)
	toggle.add_theme_color_override("font_disabled_color", MUTED)


func _slider_grabber() -> ImageTexture:
	var image = Image.create(15, 15, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	for y in range(15):
		for x in range(15):
			var d = Vector2(float(x) - 7.0, float(y) - 7.0)
			if d.length_squared() <= 6.0 * 6.0:
				image.set_pixel(x, y, MINT)
	return ImageTexture.create_from_image(image)


func _decorate_slider(slider: HSlider) -> void:
	var grabber = _slider_grabber()
	slider.add_theme_icon_override("grabber", grabber)
	slider.add_theme_icon_override("grabber_highlight", grabber)
	slider.add_theme_icon_override("grabber_disabled", grabber)


func _build_settings_page(stack: Control) -> void:
	var page = _page("Настройки", "")
	_pages["settings"] = page
	stack.add_child(page)
	_fill(page)
	_settings_intro = _label("", 14, MUTED)
	_settings_intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(_settings_intro)

	_ai_toggle = CheckButton.new()
	_ai_toggle.text = "Использовать ИИ"
	_voice_toggle = CheckButton.new()
	_voice_toggle.text = "Озвучивать учеников"
	_effects_toggle = CheckButton.new()
	_effects_toggle.text = "Звуки предметов"
	_questions_toggle = CheckButton.new()
	_questions_toggle.text = "Ученики поднимают руку"
	_subtitles_toggle = CheckButton.new()
	_subtitles_toggle.text = "Субтитры учеников"
	_feedback_toggle = CheckButton.new()
	_feedback_toggle.text = "Разбор моих фраз"
	var toggles := GridContainer.new()
	toggles.columns = 2
	toggles.add_theme_constant_override("h_separation", 20)
	page.add_child(toggles)
	for toggle in [_ai_toggle, _voice_toggle, _subtitles_toggle, _feedback_toggle, _effects_toggle, _questions_toggle]:
		toggle.add_theme_font_size_override("font_size", 15)
		_decorate_toggle(toggle)
		toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		toggle.custom_minimum_size.y = 30
		toggles.add_child(toggle)
	_ai_toggle.toggled.connect(func(value: bool) -> void: _change_option("ai", value))
	_voice_toggle.toggled.connect(func(value: bool) -> void: _change_option("voice", value))
	_effects_toggle.toggled.connect(func(value: bool) -> void: _change_option("effects", value))
	_questions_toggle.toggled.connect(func(value: bool) -> void: _change_option("questions", value))
	_subtitles_toggle.toggled.connect(func(value: bool) -> void: _change_option("subtitles", value))
	_feedback_toggle.toggled.connect(func(value: bool) -> void: _change_option("line_feedback", value))

	_privacy_label = _label("Голоса синтетические. ИИ получает речь и текст, для разбора — только текст. Слайды отправляются по запросу.", 13, MUTED)
	_privacy_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(_privacy_label)

	_input_select = _device_row(page, "Микрофон", "input_device")
	_output_select = _device_row(page, "Вывод звука", "output_device")
	set_audio_devices([], [], "Default", "Default")

	var speed_header = HBoxContainer.new()
	page.add_child(speed_header)
	speed_header.add_child(_label("Темп речи", 14, PAPER))
	var speed_spacer = Control.new()
	speed_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	speed_header.add_child(speed_spacer)
	_speed_value = _label("1,00×", 14, MINT)
	speed_header.add_child(_speed_value)
	_speed_slider = HSlider.new()
	_speed_slider.min_value = 0.25
	_speed_slider.max_value = 1.5
	_speed_slider.step = 0.05
	_speed_slider.custom_minimum_size.y = 20
	_decorate_slider(_speed_slider)
	page.add_child(_speed_slider)
	_speed_slider.value_changed.connect(func(value: float) -> void: _change_option("speed", value))

	var sensitivity_header = HBoxContainer.new()
	page.add_child(sensitivity_header)
	sensitivity_header.add_child(_label("Чувствительность мыши", 14, PAPER))
	var sensitivity_spacer = Control.new()
	sensitivity_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sensitivity_header.add_child(sensitivity_spacer)
	_sensitivity_value = _label("100%", 14, MINT)
	sensitivity_header.add_child(_sensitivity_value)
	_sensitivity_slider = HSlider.new()
	_sensitivity_slider.min_value = 0.0005
	_sensitivity_slider.max_value = 0.006
	_sensitivity_slider.step = 0.0001
	_sensitivity_slider.custom_minimum_size.y = 20
	_decorate_slider(_sensitivity_slider)
	page.add_child(_sensitivity_slider)
	_sensitivity_slider.value_changed.connect(func(value: float) -> void: _change_option("sensitivity", value))
	_back_button(page)
	set_options(_options)


func _device_row(page: VBoxContainer, title: String, key: String) -> OptionButton:
	var row = HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	page.add_child(row)
	var title_label = _label(title, 14, PAPER)
	title_label.custom_minimum_size.x = 110
	title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(title_label)
	var select = OptionButton.new()
	select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	select.custom_minimum_size.y = 34
	select.add_theme_font_size_override("font_size", 14)
	select.add_theme_color_override("font_color", PAPER)
	select.add_theme_color_override("font_hover_color", PAPER)
	select.add_theme_stylebox_override("normal", _style(Color(0.92, 0.94, 0.89, 1.0), 7, Color(0.58, 0.69, 0.60, 1.0), 1, 8))
	select.add_theme_stylebox_override("hover", _style(Color(0.86, 0.91, 0.86, 1.0), 7, MINT, 1, 8))
	select.add_theme_stylebox_override("focus", _style(Color(0, 0, 0, 0), 7, MINT, 2, 0))
	row.add_child(select)
	var popup = select.get_popup()
	popup.add_theme_color_override("font_color", PAPER)
	popup.add_theme_color_override("font_hover_color", PAPER)
	popup.add_theme_color_override("font_disabled_color", MUTED)
	popup.add_theme_font_size_override("font_size", 14)
	popup.add_theme_stylebox_override("panel", _style(PANEL_LIGHT, 8, Color(0.58, 0.69, 0.60, 1.0), 1, 6))
	popup.add_theme_stylebox_override("hover", _style(Color(0.86, 0.91, 0.86, 1.0), 6, Color(0, 0, 0, 0), 0, 4))
	select.item_selected.connect(func(index: int) -> void:
		if not _syncing:
			_change_option(key, str(select.get_item_metadata(index)))
	)
	return select


func _build_controls_page(stack: Control) -> void:
	var page := _page("Управление и подсказки", "")
	_pages["controls"] = page
	stack.add_child(page)
	_fill(page)
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 6)
	page.add_child(tabs)
	var group := ButtonGroup.new()
	var selected := _style(MINT, 8, Color.TRANSPARENT, 0, 6)
	for id: String in CONTROLS:
		var topic: Dictionary = CONTROLS[id]
		var button := _button(topic.title)
		button.alignment = HORIZONTAL_ALIGNMENT_CENTER
		button.toggle_mode = true
		button.button_group = group
		button.add_theme_font_override("font", _emphasis)
		for state in ["pressed", "hover_pressed"]:
			button.add_theme_stylebox_override(state, selected)
			button.add_theme_color_override("font_" + state + "_color", LIGHT_TEXT)
		button.pressed.connect(show_controls.bind(id))
		tabs.add_child(button)
		_controls_tabs[id] = button
		var section := VBoxContainer.new()
		section.add_theme_constant_override("separation", 2 if id == "robot" else 4)
		page.add_child(section)
		_controls_sections[id] = section
		var tip := _label(topic.tip, 14, MUTED)
		tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		tip.custom_minimum_size.y = 24 if id == "robot" else 48
		tip.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		section.add_child(tip)
		for row: Array in topic.rows:
			section.add_child(_key_hint(row[0], row[1]))
		section.visible = id == "classroom"
		button.button_pressed = section.visible
	var spacer = Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_child(spacer)
	_back_button(page)


func show_controls(section: String = "classroom") -> void:
	if not _controls_sections.has(section):
		section = "classroom"
	_show_page("controls")
	_controls_tabs[section].button_pressed = true
	for id: String in _controls_sections:
		_controls_sections[id].visible = id == section


const CONTROLS := {
	"classroom": {
		"title": "Класс",
		"tip": "Подойди к предмету и наведи на него прицел. Подсказка внизу покажет, что можно сделать.",
		"rows": [
			["WASD", "Ходи по классу. Мышью меняй направление взгляда."],
			["Shift / Ctrl", "Удерживай Shift, чтобы ускориться, или Ctrl, чтобы присесть."],
			["F", "Сядь на стул у учительского стола или встань."],
			["E", "Возьми, положи или передай предмет. Открой шкаф."],
			["ЛКМ", "Укажи ученику на предмет или угол комнаты."],
			["ПКМ", "Удерживай, чтобы показать предмет в руке."],
			["R + мышь", "Зажми R и двигай мышь, чтобы повернуть предмет."],
			["T", "Поверни верхний слой кубика в руке."],
			["C", "Освободи курсор для кнопок или верни обзор мышью."],
			["Esc", "Открой паузу, настройки и историю занятия."],
		],
	},
	"lesson": {
		"title": "Разговор",
		"tip": "Сначала попробуй сказать сам. Если не расслышал ответ, послушай его ещё раз. Текст можно открыть отдельно.",
		"rows": [
			["Tab", "Выбери, кто из учеников ответит следующим."],
			["Пробел", "Держи, пока говоришь. Отпусти, когда закончишь."],
			["Enter", "Напиши реплику. Нажми Enter ещё раз, чтобы отправить."],
			["Q", "Дай слово ученику или попроси его задать вопрос."],
			["J / K", "Послушай ответ ещё раз (J). Покажи или скрой текст (K)."],
			["H / B", "Запроси подсказку (H) или разбор занятия (B)."],
			["V", "Открой слова для тренировки. Это считается подсказкой."],
			["M / N", "M — карта. M → L — сценки с картинками. N — дальше по курсу."],
			["G / L", "G — сверни задание. L — переходи к следующей сценке."],
			["[ / ]", "В свободном уроке перейди на шаг назад или вперёд."],
		],
	},
	"slides": {
		"title": "Слайды",
		"tip": "По Q или при текстовом запросе о слайде игра отправляет ИИ копию слайда. На увеличенном слайде с меткой копия уходит с каждой репликой.",
		"rows": [
			["I", "В классе загрузи изображения, PDF или PPTX."],
			["P", "Начни показ на доске и ноутбуке или заверши его."],
			["← →", "Выбери предыдущий или следующий слайд."],
			["X", "Увеличь слайд. Нажми снова, чтобы вернуться в класс."],
			["ЛКМ", "Щёлкни по детали на слайде, чтобы поставить метку."],
			["ПКМ", "Убери метку правым щелчком по увеличенному слайду."],
			["Backspace", "Убери метку в классе или на увеличенном слайде."],
			["Q", "Попроси ученика задать вопрос по текущему слайду."],
			["Пробел / Enter", "Обсуди деталь голосом или напиши реплику."],
			["Esc", "Закрой поле ввода или вернись в класс, сохранив показ."],
		],
	},
	"robot": {
		"title": "Робот",
		"tip": "Освободи руки. Выбери деталь щелчком. Второй щелчок снимает выбор.",
		"rows": [
			["Z / Esc", "Открой полигон из класса (Z) или вернись обратно (Esc)."],
			["X", "Открой сборку на старте. X или Esc — обратно к полигону."],
			["1–4 / ЛКМ", "Выбери деталь. Попроси ученика поставить её или нажми E."],
			["E", "Поставь или сними деталь. На полигоне — батарею."],
			["1 / 2 / 3", "Выбери путь налево, прямо или направо."],
			["← →", "Смени маршрут или щёлкни мышью по цветной цели."],
			["↓", "Выбери скорость до старта."],
			["↑", "Пуск с четырьмя деталями, пауза или продолжение опыта."],
			["R", "Верни робота на старт, чтобы изменить опыт."],
			["C", "Переключись между крупным планом и видом сверху."],
			["P", "Покажи опыт на доске. В классе нажми P для завершения."],
			["Q / V", "Попроси ученика задать вопрос (Q) или открой слова (V)."],
		],
	},
}


func _build_history_page(stack: Control) -> void:
	var page = _page("История разговора", "Здесь появляются уже произнесённые и написанные реплики.")
	_pages["history"] = page
	stack.add_child(page)
	_fill(page)
	_build_history_recap(page)
	_history_body = RichTextLabel.new()
	_history_body.bbcode_enabled = false
	_history_body.selection_enabled = true
	_history_body.fit_content = false
	_history_body.scroll_active = true
	_history_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_history_body.custom_minimum_size = Vector2(0, 142)
	_history_body.add_theme_font_size_override("normal_font_size", 15)
	_history_body.add_theme_color_override("default_color", PAPER)
	page.add_child(_history_body)
	_back_button(page)


func _build_history_recap(page: VBoxContainer) -> void:
	_history_summary = _label("", 14, MINT)
	_history_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(_history_summary)
	var actions = HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	page.add_child(actions)
	var pick = _button("Открыть словарь D24…")
	actions.add_child(pick)
	_history_words_action = _button("Разобрать слова")
	_history_words_action.disabled = true
	_history_words_action.pressed.connect(_show_history_words)
	actions.add_child(_history_words_action)
	_history_dictionary_status = _label("", 13, MUTED)
	_history_dictionary_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_history_dictionary_status.hide()
	page.add_child(_history_dictionary_status)
	_history_words_result = RichTextLabel.new()
	_history_words_result.custom_minimum_size.y = 96
	_history_words_result.selection_enabled = true
	_history_words_result.add_theme_font_size_override("normal_font_size", 14)
	_history_words_result.add_theme_color_override("default_color", PAPER)
	_history_words_result.hide()
	page.add_child(_history_words_result)
	_history_picker = FileDialog.new()
	_history_picker.title = "Открыть словарь D24"
	_history_picker.ok_button_text = "Открыть"
	_history_picker.use_native_dialog = true
	_history_picker.access = FileDialog.ACCESS_FILESYSTEM
	_history_picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_history_picker.filters = PackedStringArray(["*.csv ; Словарь D24"])
	_history_picker.file_selected.connect(_history_load_dictionary)
	add_child(_history_picker)
	pick.pressed.connect(func() -> void: _history_picker.popup_centered_ratio(0.75))


func _history_load_dictionary(path: String) -> void:
	_history_dictionary_status.show()
	_history_words_result.hide()
	if _history_recap.load_d24(path):
		_history_dictionary_status.text = "Записей в словаре D24 — %d" % _history_recap.dictionary_size()
		practice_dictionary_loaded.emit(path)
	else:
		_history_dictionary_status.text = "Не удалось открыть словарь. Выбери CSV, выгруженный из D24."
	_history_words_action.disabled = _history_recap.dictionary_size() == 0


func _show_history_words() -> void:
	var lines = PackedStringArray()
	for word in _history_recap.words_used(_lesson_rows):
		var entry: String = word["english"]
		if not word["russian"].is_empty():
			entry += " — " + word["russian"]
		lines.append("%s\nСамостоятельно %d   ·   С подсказкой %d" % [
			entry, word["independent"], word["with_hint"],
		])
	_history_words_result.text = "\n\n".join(lines) if not lines.is_empty() else "На этом занятии совпадений со словарём пока нет."
	_history_words_result.show()


func open_voice_settings() -> void:
	_show_page("settings")


func _show_page(name: String) -> void:
	if not _pages.has(name):
		return
	_current_page = name
	for key in _pages:
		var page: Control = _pages[key]
		page.visible = key == name
	if name == "settings":
		command.emit("audio_devices")


func _device_name(name: String) -> String:
	if name == "Default" or name.is_empty():
		return "Системное по умолчанию"
	return name if name.length() <= 38 else name.substr(0, 37) + "…"


func _fill_device_select(select: OptionButton, devices: Variant, selected: String) -> void:
	select.clear()
	var names: Array[String] = ["Default"]
	if devices is Array or devices is PackedStringArray:
		for value in devices:
			var name = str(value)
			if not name.is_empty() and not names.has(name):
				names.append(name)
	var chosen = selected if not selected.is_empty() else "Default"
	for name in names:
		select.add_item(_device_name(name))
		select.set_item_metadata(select.item_count - 1, name)
	if not names.has(chosen):
		select.add_item(_device_name(chosen) + " (недоступно)")
		select.set_item_metadata(select.item_count - 1, chosen)
		names.append(chosen)
	select.select(names.find(chosen))


func set_audio_devices(inputs: Variant, outputs: Variant, selected_input: String = "", selected_output: String = "") -> void:
	if not is_instance_valid(_input_select) or not is_instance_valid(_output_select):
		return
	_syncing = true
	var input_name = selected_input if not selected_input.is_empty() else str(_options.get("input_device", "Default"))
	var output_name = selected_output if not selected_output.is_empty() else str(_options.get("output_device", "Default"))
	_fill_device_select(_input_select, inputs, input_name)
	_fill_device_select(_output_select, outputs, output_name)
	_options["input_device"] = input_name
	_options["output_device"] = output_name
	_syncing = false


func _refresh_privacy() -> void:
	pass


func _change_option(key: String, value: Variant) -> void:
	if _syncing:
		return
	_options[key] = value
	_refresh_option_labels()
	_refresh_privacy()
	_refresh_status()
	option.emit(key, value)


func _refresh_option_labels() -> void:
	if is_instance_valid(_speed_value):
		_speed_value.text = ("%.2f×" % float(_options.get("speed", 1.0))).replace(".", ",")
	if is_instance_valid(_sensitivity_value):
		_sensitivity_value.text = "%d%%" % int(round(float(_options.get("sensitivity", 0.002)) / 0.002 * 100.0))


func _actor_name(actor: String) -> String:
	match actor.to_lower():
		"leo", "лео":
			return "Лео"
		"max", "макс":
			return "Макс"
		"teacher", "user", "ты":
			return "Ты"
		_:
			return actor if not actor.is_empty() else "Лео"


func _item_name(item: String) -> String:
	var names = {
		"blue_box": "синяя коробка",
		"red_box": "красная коробка",
		"cube": "кубик",
		"wheel": "колесо",
		"motor": "мотор",
		"board_chip": "плата"
	}
	return str(names.get(item, item))


func set_record_remaining(seconds: int) -> void:
	var remaining := seconds if seconds >= 1 and seconds <= 5 else -1
	if remaining == _record_remaining:
		return
	_record_remaining = remaining
	if _recording:
		_recording_caption()


func _recording_caption() -> void:
	_connection_label.text = "%d с до конца" % _record_remaining if _record_remaining > 0 else "Идёт запись"
	_connection_label.add_theme_color_override("font_color", Color("9a3725") if _record_remaining > 0 else MUTED)


func _needs_voice_setup() -> bool:
	return not _recording and (not _options.ai or (not _connected and _voice_state != "waiting"))


func _refresh_status() -> void:
	if not is_instance_valid(_status_label):
		return
	_refresh_talk_hint()
	_text_heading.text = "Выбран %s   ·   Enter отправить   ·   Esc закрыть" % _actor_name(_actor)
	if _recording:
		_status_label.text = "Слушаю"
	elif _speaking:
		_status_label.text = "Повтор записи" if _replaying else "Ученик говорит"
	elif _thinking:
		_status_label.text = "ИИ думает…"
	elif _busy:
		_status_label.text = "Выполняет задание"
	else:
		_status_label.text = "Жду реплику"
	var waiting := _volunteer != "" and _volunteer == _actor and not _speaking and not _busy and not _recording
	_student_heading.text = "Поднял руку" if waiting else "Следующий ученик"
	_student_label.text = ("%s  ·  Q выслушать" if waiting else "%s  ·  Tab сменить") % _actor_name(_actor)
	if _student_glyph.is_max != (_actor == "max"):
		_student_glyph.is_max = _actor == "max"
		_student_glyph.queue_redraw()
	_speaker_label.visible = _speaking and not _speaker.is_empty()
	var setup_needed := _needs_voice_setup()
	_offline_label.visible = setup_needed and not (_speaking or _thinking or _busy)
	_status_label.visible = not (_speaker_label.visible or _offline_label.visible)
	_speaker_label.add_theme_color_override("font_color", Color("995018") if _replaying else MINT)
	_speaker_label.text = ("Повтор: " if _replaying else "Сейчас говорит: ") + _actor_name(_speaker) if _speaker_label.visible else ""
	var ai := bool(_options.get("ai", false))
	var can_try := true
	_connection_label.add_theme_color_override("font_color", MUTED)
	if _recording:
		_recording_caption()
		_status_dot.tint = Color("ac432e")
	elif not ai:
		_connection_label.text = "ИИ выключен"
		_status_dot.tint = Color(0.51, 0.57, 0.51, 1.0)
	elif _voice_state == "disabled" and not _connected:
		_connection_label.text = "ИИ не готов"
		_status_dot.tint = AMBER
		can_try = false
	elif _connected and not _recognition_ready:
		_connection_label.text = "Только текст"
		_status_dot.tint = AMBER
		can_try = false
	elif _voice_state == "disabled":
		_connection_label.text = "Озвучка выключена"
		_status_dot.tint = Color(0.51, 0.57, 0.51, 1.0)
	elif _recognition_ready:
		_connection_label.text = "Голос готов" if _voice_state == "ready" else "Ответы текстом"
		_status_dot.tint = Color(0.10, 0.47, 0.34, 1.0)
	elif _voice_state == "waiting":
		_connection_label.text = "Проверяю голос…"
		_status_dot.tint = AMBER
		can_try = false
	elif _voice_state == "no_connection":
		_connection_label.text = "Нет связи"
		_status_dot.tint = Color(0.66, 0.23, 0.16, 1.0)
	else:
		_connection_label.text = "ИИ недоступен"
		_status_dot.tint = AMBER
		can_try = false
	if _offline_label.visible:
		_offline_label.text = _connection_label.text
		if _editing:
			_connection_label.text = "Esc · Закрыть ввод"
		elif _presenter:
			_connection_label.text = "Проверь сеть" if ai else "Включи в меню"
		elif _demo and _assembly:
			_connection_label.text = "Esc · К полигону"
		else:
			_connection_label.text = "Esc · В класс" if _demo else "C · Курсор"
	if not ai:
		_settings_intro.text = "Включи «Использовать ИИ», чтобы ученики отвечали."
	elif _voice_state == "no_connection":
		_settings_intro.text = "Проверь сеть и настройки сервера в connection.json или переменных среды."
	else:
		_settings_intro.text = "Звук, связь и управление."
	_status_dot.queue_redraw()
	_status_label.add_theme_color_override("font_color", _status_dot.tint if _recording else PAPER)
	_refresh_mic_button(setup_needed, can_try or setup_needed)


func _refresh_mic_button(setup_needed: bool, can_try: bool) -> void:
	if _mic_icon.settings != setup_needed:
		_mic_icon.settings = setup_needed
		_mic_icon.queue_redraw()
	if setup_needed:
		_mic_button.text = "Помощь" if _demo else "Настройки"
		_mic_button.tooltip_text = ("Вернись в класс по Esc. Затем нажми Esc и выбери «Настройки звука и ИИ»."
			if _demo else "Открыть настройки звука и ИИ. Через меню — Esc → Настройки звука и ИИ.")
		if _demo and _assembly:
			_mic_button.tooltip_text = "Esc — к полигону, ещё раз — в класс. Затем Esc → Настройки звука и ИИ."
		elif _presenter:
			_mic_button.tooltip_text = "Закрыть увеличенный слайд и открыть настройки звука и ИИ."
	elif not can_try:
		_mic_button.text = "Микрофон"
		_mic_button.tooltip_text = "Голосовой ввод пока недоступен."
	else:
		_mic_button.text = "Отпусти, когда\nзакончишь" if _recording else "Говорить"
		_mic_button.tooltip_text = "Удерживай Пробел или кнопку микрофона, пока говоришь. Отпусти, когда закончишь."
		if not _demo and not _presenter:
			_mic_button.tooltip_text += " C — освободить курсор."
	_mic_button.add_theme_font_size_override("font_size", 13 if _recording else 15)
	var mic_color = Color(0.66, 0.23, 0.16, 1.0) if _recording else (Color(0.09, 0.37, 0.29, 1.0) if can_try else Color(0.38, 0.44, 0.39, 1.0))
	var mic_hover = Color(0.73, 0.28, 0.19, 1.0) if _recording else (Color(0.12, 0.43, 0.34, 1.0) if can_try else Color(0.44, 0.50, 0.45, 1.0))
	for state in ["normal", "hover", "pressed"]:
		var style := _style(mic_hover if state == "hover" else mic_color, 9, Color.TRANSPARENT, 0, 0)
		style.content_margin_left = 34
		style.content_margin_right = 8
		_mic_button.add_theme_stylebox_override(state, style)


func _input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key: InputEventKey = event
	if not key.pressed or key.echo:
		return
	if _editing and (key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER):
		_on_text_submitted(_text_input.text)
		get_viewport().set_input_as_handled()
	elif key.keycode == KEY_ESCAPE and _editing:
		close_text()
		get_viewport().set_input_as_handled()
	elif key.keycode == KEY_ESCAPE and _menu_open and _current_page != "pause":
		_show_page("pause")
		get_viewport().set_input_as_handled()


func set_menu(open: bool) -> void:
	_menu_open = open
	if open and _mic_held:
		_mic_release()
	_menu_overlay.visible = open
	if open:
		if _editing:
			close_text()
		_show_page("pause")
	_update_bottom_hint()
	_refresh_listening()


func set_course_visible(value: bool) -> void:
	_course_open = value
	_root.visible = not value
	_update_bottom_hint()
	_refresh_listening()


func show_course_import(count: int) -> void:
	if count >= 0:
		_history_dictionary_status.text += "  ·  Для карты — %d" % count
	else:
		_history_dictionary_status.text += "  ·  Не удалось обновить слова для карты."


func is_menu() -> bool:
	return _menu_open or _course_open


func begin_text() -> void:
	if _editing:
		_text_input.grab_focus()
		return
	_editing = true
	_text_panel.visible = true
	_refresh_status()
	_update_bottom_hint()
	_refresh_listening()
	_text_input.clear()
	_text_input.grab_focus()


func close_text() -> void:
	if not _editing:
		return
	_editing = false
	_text_input.release_focus()
	_text_panel.visible = false
	_refresh_status()
	_update_bottom_hint()
	_refresh_listening()
	option.emit("editing", false)


func is_editing() -> bool:
	return _editing


func _on_text_submitted(text: String) -> void:
	if not _editing:
		return
	var clean = text.strip_edges()
	close_text()
	if not clean.is_empty():
		submitted.emit(clean)


func _update_bottom_hint() -> void:
	if not is_instance_valid(_prompt_center) or not is_instance_valid(_hints_center):
		return
	var in_classroom := not _menu_open and not _editing and not _course_open
	_crosshair.visible = in_classroom and not _demo and not _presenter
	_hints_center.visible = in_classroom
	_prompt_center.visible = in_classroom and _has_context and not _demo and not _presenter


func set_prompt(text: String) -> void:
	var message = text.strip_edges()
	_prompt_label.text = message if not message.is_empty() else "Осмотрись и начни занятие"
	_has_context = not message.is_empty() and message != "Enter Написать  ·  Пробел говорить  ·  Esc меню"
	if _has_context:
		_fit_label_width(_prompt_label, message, 60.0, get_viewport().get_visible_rect().size.x - 72.0)
	_update_bottom_hint()


func _fit_label_width(label: Label, text: String, min_width: float, max_width: float) -> void:
	var font: Font = label.get_theme_font("font")
	if font == null:
		label.custom_minimum_size.x = min_width
		return
	var font_size: int = label.get_theme_font_size("font_size")
	var width: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size).x
	label.custom_minimum_size.x = clampf(ceil(width) + 4.0, min_width, max_width)


func _fit_hud_text() -> void:
	var width := get_viewport().get_visible_rect().size.x
	_fit_shortcuts(width)
	# Reserve the lesson and coach columns even on an unscaled 960-pixel viewport.
	var center_width := clampf(width - 600.0, 240.0, 620.0)
	_speech_label.add_theme_font_size_override("font_size", 16 if width < 1100.0 else 18)
	_fit_label_width(_speech_label, _speech_label.text, 100.0, minf(width - 80.0, 700.0) if _presenter else center_width)
	_fit_label_width(_toast_label, _toast_label.text, 120.0, center_width)
	if _has_context:
		_fit_label_width(_prompt_label, _prompt_label.text, 60.0, width - 72.0)


func notify(text: String, seconds: float = 3.0) -> void:
	_toast_generation += 1
	var generation = _toast_generation
	_toast_label.text = text
	_fit_hud_text()
	_toast_panel.visible = not text.is_empty()
	if not text.is_empty() and seconds > 0.0:
		_hide_toast_after(generation, seconds)


func _hide_toast_after(generation: int, seconds: float) -> void:
	await get_tree().create_timer(seconds, true).timeout
	if is_inside_tree() and generation == _toast_generation:
		_toast_panel.visible = false


func set_status(actor: String, connected: bool, busy: bool, recording: bool, held: String,
		voice_state: String = "unavailable", speaking: bool = false, replaying: bool = false,
		speaker: String = "", thinking: bool = false, recognition_ready: bool = true) -> void:
	if _actor != actor:
		_show_names_until = Time.get_ticks_msec() + 4000
	_actor = actor
	_speaker = speaker if speaking and not recording else ""
	_connected = connected
	_recognition_ready = connected and recognition_ready
	_busy = busy
	_thinking = thinking
	_speaking = speaking
	_replaying = replaying
	_recording = recording
	if not recording:
		_record_remaining = -1
	_held = held
	_voice_state = voice_state
	_refresh_status()


func say(actor: String, text: String, seconds: float = 5.0) -> void:
	_speech_generation += 1
	var generation = _speech_generation
	_speech_name.text = _actor_name(actor).to_upper()
	_speech_label.text = text
	_fit_hud_text()
	_speech_visible = not text.is_empty()
	_refresh_listening()
	if not text.is_empty() and seconds > 0.0:
		_hide_speech_after(generation, seconds)


func _hide_speech_after(generation: int, seconds: float) -> void:
	await get_tree().create_timer(seconds, true).timeout
	if is_inside_tree() and generation == _speech_generation:
		hide_speech()


func has_speech_text() -> bool:
	return _speech_visible


func hide_speech() -> void:
	_speech_generation += 1
	_speech_visible = false
	_speech_label.text = ""
	_speech_name.text = ""
	_refresh_listening()


func set_listening(repeat_actor: String, text_actor: String, can_repeat: bool) -> void:
	_repeat_actor = repeat_actor
	_text_actor = text_actor
	_repeat_available = can_repeat
	_refresh_listening()


func _refresh_listening() -> void:
	var in_lesson := not _editing and not _menu_open
	_speech_panel.visible = in_lesson and _speech_visible
	_listening_panel.visible = in_lesson and (not _repeat_actor.is_empty() or not _text_actor.is_empty())
	_repeat_button.disabled = _repeat_actor.is_empty() or not _repeat_available
	_reply_text_button.disabled = _text_actor.is_empty()
	_reply_text_button.text = "K  Скрыть" if _speech_visible else "K  Текст"
	_repeat_button.tooltip_text = (
		"Повторить реплику · " + _actor_name(_repeat_actor) if not _repeat_actor.is_empty()
		else "Повтор появится после озвученной реплики."
	)
	_reply_text_button.tooltip_text = "Скрыть текст" if _speech_visible else "Показать текст реплики · " + _actor_name(_text_actor)


func set_slide(active: bool, index: int, total: int, _title: String) -> void:
	_slide_label.visible = active
	_slide_separator.visible = active
	if active:
		_slide_label.text = "Слайд %d / %d" % [index, total]


func set_options(data: Dictionary) -> void:
	for key in ["ai", "voice", "effects", "questions", "subtitles", "line_feedback", "speed", "sensitivity", "input_device", "output_device"]:
		if data.has(key):
			_options[key] = data[key]
	if not is_instance_valid(_ai_toggle):
		return
	_syncing = true
	_ai_toggle.set_pressed_no_signal(bool(_options.get("ai", false)))
	_voice_toggle.set_pressed_no_signal(bool(_options.get("voice", false)))
	_effects_toggle.set_pressed_no_signal(bool(_options.get("effects", true)))
	_questions_toggle.set_pressed_no_signal(bool(_options.get("questions", true)))
	_subtitles_toggle.set_pressed_no_signal(bool(_options.get("subtitles", false)))
	_feedback_toggle.set_pressed_no_signal(bool(_options.get("line_feedback", true)))
	_speed_slider.set_value_no_signal(float(_options.get("speed", 1.0)))
	_sensitivity_slider.set_value_no_signal(float(_options.get("sensitivity", 0.002)))
	_syncing = false
	_refresh_option_labels()
	_refresh_status()


func show_history(rows: Array, lesson_rows: Variant = null) -> void:
	_lesson_rows = lesson_rows if lesson_rows is Array else rows
	var attempts: Dictionary = _history_recap.count_attempts(_lesson_rows)
	_history_summary.text = "Это занятие\nСамостоятельно %d   ·   С подсказкой %d   ·   Не распознано %d (без оценки)" % [
		attempts["independent"], attempts["with_hint"], attempts["unrecognized"],
	]
	_history_words_result.hide()
	var lines = PackedStringArray()
	var start = maxi(0, rows.size() - 80)
	for i in range(start, rows.size()):
		var row = rows[i]
		if not (row is Dictionary):
			continue
		var text = str(row.get("text", "")).strip_edges()
		if text.is_empty():
			continue
		var role = str(row.get("role", ""))
		var actor = str(row.get("actor", ""))
		var mode = str(row.get("mode", ""))
		var name = "Занятие"
		if role == "hint":
			name = "Подсказка"
		elif role == "recognition" or mode == "recognition":
			name = "Распознавание"
		elif role == "teacher" or role == "user":
			name = "Ты"
			if mode == "with_hint":
				name = "Ты · с подсказкой"
			elif mode == "independent":
				name = "Ты · самостоятельно"
		elif role == "student" or role == "assistant":
			name = _actor_name(actor)
		lines.append("%s\n%s" % [name, text])
	_history_body.text = "\n\n".join(lines) if not lines.is_empty() else "История пока пуста."
	_show_page("history")
