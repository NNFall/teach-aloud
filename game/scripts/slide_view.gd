extends Control

## Teacher's enlarged copy of the current slide. The projector and laptop
## show the very same immutable picture with a temporary pointer on top.
signal close_requested
signal step_requested(direction: int)
signal target_picked(uv: Vector2)

var _game: Node
var _screen: TextureRect
var _paper: Panel
var _guide: Label
var _previous: Button
var _next: Button
var _clear: Button
var _close: Button
var _title: Label
var _free_bottom := 0.0
var _free_top := 0.0


func setup(game: Node) -> void:
	_game = game
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hide()
	var tint := ColorRect.new()
	tint.color = Color(.026, .112, .123, .66)
	tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(tint)
	tint.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_paper = Panel.new()
	_paper.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := _rounded(Color("fcf9ef"), 16)
	style.shadow_color = Color(.03, .04, .05, .27)
	style.shadow_size = 9
	_paper.add_theme_stylebox_override("panel", style)
	add_child(_paper)
	_screen = TextureRect.new()
	_screen.name = "Image"
	_screen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_screen.stretch_mode = TextureRect.STRETCH_SCALE
	_screen.mouse_default_cursor_shape = Control.CURSOR_CROSS
	_screen.mouse_filter = Control.MOUSE_FILTER_STOP
	_screen.gui_input.connect(_pick)
	_paper.add_child(_screen)
	_previous = _button("←", 20, func(): step_requested.emit(-1))
	_next = _button("→", 20, func(): step_requested.emit(1))
	_clear = _button("Убрать указку", 14, func(): target_picked.emit(Vector2.INF))
	_close = _button("X   Закрыть", 14, func(): close_requested.emit())
	_title = _label(17, "123b37")
	_guide = _label(14, "1e6158")
	_guide.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	resized.connect(_layout)


func display(enabled: bool) -> void:
	visible = enabled
	_game.slides.enlarged = enabled
	_game.ui.set_presenter(enabled)
	if enabled:
		_process(0.0)
		refresh()
	else:
		_screen.texture = null


func refresh() -> void:
	if not visible:
		return
	var page: Dictionary = _game.slides.context()
	_screen.texture = _game.slides.picture()
	_title.text = "%s  /  %s      %s" % [page.index, page.total, page.title]
	_update_buttons(page)
	_guide.text = "С отметкой игра отправит слайд ИИ вместе с твоей репликой или по Q." if _game.slides.pointer_visible() else "Щёлкни по детали, чтобы показать её ученикам на доске."
	_layout()


func _update_buttons(page: Dictionary) -> void:
	var locked: bool = _game.ui.is_editing() or _game.voice.recording
	_previous.disabled = locked or page.index <= 1
	_next.disabled = locked or page.index >= page.total
	_clear.disabled = locked or not _game.slides.pointer_visible()
	_close.disabled = locked


func _pick(event: InputEvent) -> void:
	if not event is InputEventMouseButton or not event.pressed or _game.ui.is_editing():
		return
	if event.button_index == MOUSE_BUTTON_LEFT:
		target_picked.emit(event.position / _screen.size)
		accept_event()
	elif event.button_index == MOUSE_BUTTON_RIGHT:
		target_picked.emit(Vector2.INF)
		accept_event()


func _process(_delta: float) -> void:
	if not visible:
		return
	if _close.disabled != (_game.ui.is_editing() or _game.voice.recording):
		_update_buttons(_game.slides.context())
	var bottom := 84.0 if size.y >= 620 else 66.0
	var top := 84.0 if size.y >= 620 else 72.0
	for panel: Control in [_game.ui._speech_panel, _game.ui._text_panel]:
		if panel.is_visible_in_tree() and panel.get_global_rect().position.y > size.y * .5:
			bottom = maxf(bottom, size.y - panel.get_global_rect().position.y + 10)
	var toast: Control = _game.ui._toast_panel
	if toast.is_visible_in_tree():
		top = maxf(top, toast.get_global_rect().end.y + 10)
	if not is_equal_approx(bottom, _free_bottom) or not is_equal_approx(top, _free_top):
		_free_bottom = bottom
		_free_top = top
		_layout()


func _layout() -> void:
	if not visible or _screen == null or _screen.texture == null:
		return
	var top := maxf(_free_top, 72.0)
	var bottom := maxf(_free_bottom, 66.0)
	var canvas := _screen.texture.get_size()
	var room := Vector2(size.x - 62, size.y - top - bottom - 96).max(Vector2(160, 96))
	var picture := (canvas * minf(room.x / canvas.x, room.y / canvas.y)).floor()
	var width := minf(size.x - 32, maxf(698.0, picture.x + 32))
	_paper.size = Vector2(width, picture.y + 96.0)
	_paper.position = Vector2((size.x - width) * .5, top + (size.y - top - bottom - _paper.size.y) * .5).round()
	_screen.position = Vector2(floorf((width - picture.x) * .5), 54)
	_screen.size = picture
	_place(_previous, 13, 10, 42, 34)
	_place(_next, 61, 10, 42, 34)
	_place(_title, 121, 10, maxf(24, width - 398), 34)
	_place(_clear, width - 260, 10, 131, 34)
	_place(_close, width - 120, 10, 107, 34)
	_place(_guide, 8, picture.y + 57, width - 16, 34)


func _place(node: Control, x: float, y: float, w: float, h: float) -> void:
	node.position = Vector2(x, y)
	node.size = Vector2(w, h)


func _label(font_size: int, color: String) -> Label:
	var item := Label.new()
	item.add_theme_font_size_override("font_size", font_size)
	item.add_theme_color_override("font_color", Color(color))
	item.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	item.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	item.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_paper.add_child(item)
	return item


func _button(title: String, font_size: int, callback: Callable) -> Button:
	var item := Button.new()
	item.text = title
	item.focus_mode = Control.FOCUS_NONE
	item.add_theme_font_size_override("font_size", font_size)
	item.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	for state: String in ["normal", "hover", "pressed", "disabled"]:
		var color := {"normal": "deeee5", "hover": "c0e8d1", "pressed": "a8d7c6", "disabled": "efeee8"}
		item.add_theme_stylebox_override(state, _rounded(Color(color[state]), 9))
		var key := "font_color" if state == "normal" else "font_" + state + "_color"
		item.add_theme_color_override(key, Color("165346") if state != "disabled" else Color("737d77"))
	item.pressed.connect(callback)
	_paper.add_child(item)
	return item


func _rounded(tint: Color, radius: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = tint
	style.set_corner_radius_all(radius)
	return style
