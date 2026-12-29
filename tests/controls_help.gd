extends SceneTree

# Godot --headless --audio-driver Dummy --path game --script ../tests/controls_help.gd -- --no-service

const HUD := preload("res://scripts/hud.gd")
const TOPICS := {"classroom": "Класс", "lesson": "Разговор", "slides": "Слайды", "robot": "Робот"}
const ESSENTIALS := {
	"classroom": ["WASD", "F", "E", "ЛКМ", "ПКМ", "R + мышь", "T", "C", "Esc"],
	"lesson": ["Tab", "Пробел", "Enter", "Q", "J / K", "H / B", "M / N", "V"],
	"slides": ["I", "P", "X", "← →", "ЛКМ", "ПКМ", "Backspace", "Q"],
	"robot": ["Z / Esc", "E", "1 / 2 / 3", "← →", "↑", "↓", "R", "C", "P", "Q / V"],
}

var hud := HUD.new()
var failures := 0
var checks := 0


func _initialize() -> void:
	if DisplayServer.get_name() != "headless" or "--no-service" not in OS.get_cmdline_user_args():
		quit(3)
		return
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
	print(("PASS " if ok else "FAIL ") + message)


func _settle() -> void:
	for i in 5:
		await process_frame


func _click(button: Button) -> void:
	var event := InputEventMouseButton.new()
	event.position = button.get_global_rect().get_center()
	event.global_position = event.position
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	root.push_input(event, true)
	await process_frame
	event.pressed = false
	root.push_input(event, true)
	await _settle()


func _press(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = true
	root.push_input(event)
	await process_frame
	event.pressed = false
	root.push_input(event)
	await _settle()


func _button(page: Control, fragment: String) -> Button:
	for button: Button in page.find_children("*", "Button", true, false):
		if button.text.contains(fragment):
			return button
	return null


func _selected(id: String) -> bool:
	if hud._current_page != "controls" or not hud._pages.controls.is_visible_in_tree():
		return false
	for topic: String in TOPICS:
		var tab: Button = hud._controls_tabs[topic]
		if tab.text != TOPICS[topic] or tab.button_pressed != (topic == id):
			return false
		if hud._controls_sections[topic].is_visible_in_tree() != (topic == id):
			return false
	return true


func _fits() -> bool:
	var page: Control = hud._pages.controls
	var frame: Control = page.get_parent().get_parent()
	var bounds := page.get_global_rect()
	if not root.get_visible_rect().encloses(frame.get_global_rect()) or not frame.get_global_rect().encloses(bounds):
		return false
	var occupied: Array[Rect2] = []
	for item: Control in page.find_children("*", "Control", true, false):
		if not item.is_visible_in_tree() or not (item is Button or item is Label):
			continue
		var rect := item.get_global_rect()
		if not bounds.encloses(rect) or not rect.has_area():
			return false
		for previous in occupied:
			if previous.intersects(rect):
				return false
		occupied.append(rect)
	return occupied.size() >= 20


func _contains_controls(id: String) -> bool:
	var text: Array[String] = []
	for label: Label in hud._controls_sections[id].find_children("*", "Label", true, false):
		if label.is_visible_in_tree():
			text.append(label.text)
	for expected: String in ESSENTIALS[id]:
		if expected not in text:
			return false
	if id == "slides":
		var notice := text[0]
		for word in ["ИИ", "копию", "Q", "увеличенном", "меткой", "репликой"]:
			if not notice.contains(word):
				return false
	return true


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.add_child(hud)
	hud.setup()
	var opener := _button(hud._pages.pause, "Управление и подсказки")
	var back := _button(hud._pages.controls, "Назад")
	_check(opener != null and opener.text.contains("F1") and back != null, "pause advertises the F1 help page")
	if opener == null or back == null:
		quit(1)
		return
	var commands := []
	hud.command.connect(func(action: String): commands.append(action))
	for width in [960, 1280]:
		root.size = Vector2i(width, width * 9 / 16)
		hud.set_menu(true)
		await _settle()
		await _click(opener)
		_check(_selected("classroom"), "pause opens the classroom section at %d" % width)
		for id: String in TOPICS:
			await _click(hud._controls_tabs[id])
			_check(_selected(id) and _contains_controls(id), "%s has just its own keys and guidance at %d" % [id, width])
			_check(_fits(), "%s fits the pause frame without overlapping labels at %d" % [id, width])
		await _press(KEY_ESCAPE)
		_check(hud.is_menu() and hud._current_page == "pause", "Esc returns to pause at %d" % width)
		hud.set_teaching_mode(true, false, true)
		await _click(opener)
		_check(_selected("slides"), "presenting selects slides at %d" % width)
		await _click(back)
		_check(hud.is_menu() and hud._current_page == "pause", "back preserves pause at %d" % width)
		hud.set_teaching_mode(true, true, true)
		await _click(opener)
		_check(_selected("robot"), "projecting a robot takes priority over slides at %d" % width)
		await _click(back)
		hud.set_teaching_mode(false, false, false)
		hud.set_demo(true)
		await _click(opener)
		_check(_selected("robot"), "robot table selects robot at %d" % width)
		await _click(back)
		hud.set_demo(false)
		hud.set_presenter(true)
		await _click(opener)
		_check(_selected("slides"), "the enlarged view selects slides at %d" % width)
		hud.set_presenter(false)
		hud.show_controls("lesson")
		_check(_selected("lesson"), "lesson opens speaking help at %d" % width)
		hud.show_controls("unknown")
		_check(_selected("classroom"), "unknown section falls back to classroom at %d" % width)
		hud.set_menu(false)
	_check(commands.is_empty(), "opening help sends no lesson or voice command")
	print("QA_RESULT failures=%d checks=%d" % [failures, checks])
	quit(1 if failures else 0)
