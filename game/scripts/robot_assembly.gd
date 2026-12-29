extends RefCounted

## A reversible exercise on the same bench. The pupil uses a tablet.
## A proposed command only becomes a fact when the moving part settles.
const IDS := ["right_wheel", "sensor", "battery", "left_wheel"]
const TITLES := {
	"right_wheel": "Правое колесо", "left_wheel": "Левое колесо",
	"battery": "Батарея", "sensor": "Датчик",
}
const TERMS := {
	"right_wheel": "right wheel", "left_wheel": "left wheel",
	"battery": "battery", "sensor": "sensor",
}

var active := false
var installed: Array[String] = []
var pointed := ""
var driver := ""
var _demo: Node
var _moving := ""
var _attaching := false
var _blend := 0.0
var _from: Transform3D
var _from_fov := 0.0
var _from_offset := 0.0
var _lens: Camera3D
var _hover := ""
var _spoken_ids: Array[String] = []


func setup(demo: Node) -> void:
	_demo = demo
	_demo.table.parts.settled.connect(_settled)
	_lens = Camera3D.new()
	_lens.name = "PartsView"
	_lens.near = .012
	_demo.table.add_child(_lens)


func busy() -> bool:
	return active and not _moving.is_empty()


func facts() -> Dictionary:
	return {"installed": installed.duplicate(), "pointed": pointed, "busy": busy()}


func ready() -> bool:
	return installed.size() == IDS.size() and not busy()


func can_apply(id: String, attach: bool) -> bool:
	return active and not busy() and id in IDS and (id in installed) != attach


func _available() -> bool:
	return not busy() and _demo._game.guide._can_change_practice()


func toggle() -> void:
	if not _available():
		return
	if active:
		# Retain the exercise across a trip to the track.
		close()
		return
	elif _demo.table.returning <= 0.0:
		if _demo.run.state != "ready":
			_demo._game.ui.notify("Сначала верни робота на старт клавишей R.")
			return
		active = true
		_demo.table.highlight("")
		_demo.table.parts.open(installed)
		_demo._inspect = false
		_demo._blend = 0.0
		_transition()
	_refresh_mode()


func close() -> void:
	if not active:
		return
	clear_pointer()
	_moving = ""
	driver = ""
	active = false
	_demo.table.parts.close()
	_demo.table.refresh(_demo.run, 0.0, true)
	_transition()
	_refresh_mode()


func _refresh_mode() -> void:
	_demo._shown = false
	_demo._cached_mouse = Vector2(-2, -2)
	_demo._last.clear()
	_demo._burst = .8
	_demo._game.session.clear_references()
	_demo._game.ui.set_assembly(active)
	_demo._sync()


func put_away() -> void:
	_hover = ""
	_blend = 0.0
	if active:
		_demo.table.parts.highlight(pointed)


func _transition() -> void:
	if not _demo.active:
		put_away()
		return
	_blend = 1.0
	_from = _demo.camera.transform
	_from_fov = _demo.camera.fov
	_from_offset = _demo.camera.h_offset


func frame(delta: float, can_point: bool) -> void:
	var camera: Camera3D = _demo.camera
	if active:
		_demo.table.parts.frame_camera(camera, _demo._side_fraction)
	if _blend > 0.0:
		_blend = maxf(0, _blend - delta * 2.45)
		var weight := smoothstep(0, 1, _blend)
		camera.transform = camera.transform.interpolate_with(_from, weight)
		camera.fov = lerpf(camera.fov, _from_fov, weight)
		camera.h_offset = lerpf(camera.h_offset, _from_offset, weight)
	if not active:
		return
	var hot := ""
	if can_point and not busy() and _blend <= 0.0:
		hot = _demo.table.parts.hit(camera, _demo.get_viewport().get_mouse_position())
	# A pinned detail is the factual reference for speech. Hovering over
	# a different part must not silently change the highlighted reference.
	_demo.table.parts.highlight(pointed if not pointed.is_empty() else hot)
	if hot != _hover:
		_hover = hot
		Input.set_default_cursor_shape(Input.CURSOR_ARROW if hot.is_empty() else Input.CURSOR_POINTING_HAND)


func feed(lens: Camera3D) -> void:
	_demo.table.parts.frame_camera(_lens, 0.0)
	lens.global_transform = _lens.global_transform
	lens.set_perspective(_lens.fov, .01, 3.0)


func click(at: Vector2) -> void:
	if _blend > 0.0 or busy(): # Never pick through a changing view.
		return
	select(_demo.table.parts.hit(_demo.camera, at))


func select(id: String) -> void:
	if busy() or _demo._game.session.thinking():
		return
	if id != "" and id not in IDS:
		return
	pointed = id if id != pointed else ""
	_demo._shown = false
	_demo.table.parts.highlight(pointed)
	_demo._sync()


func clear_pointer() -> void:
	pointed = ""
	_hover = ""
	if active:
		_demo.table.parts.highlight("")
	Input.set_default_cursor_shape(Input.CURSOR_ARROW)


func act(id: String, attach: bool, actor: String) -> bool:
	if not can_apply(id, attach) or not _demo.table.parts.move_part(id, attach):
		return false
	_moving = id
	_attaching = attach
	driver = actor
	pointed = id
	_demo._shown = false
	_demo._burst = 1.0
	_demo._game.classroom_audio.bench_event("route")
	_demo._sync()
	return true


func _settled(id: String, attach: bool) -> void:
	if not active or _moving != id or _attaching != attach:
		return
	if attach:
		installed.append(id)
	else:
		installed.erase(id)
	_moving = ""
	_demo.table.parts.highlight(pointed)
	_demo._game.classroom_audio.bench_event("battery" if not ready() else "finish")
	if driver != "":
		if attach and id not in _spoken_ids:
			_spoken_ids.append(id)
		_demo._game.session.assembly_settled(driver, id, attach)
	else:
		_demo._game.session.clear_references()
	_demo._burst = .3
	_demo._sync()


func edit() -> void:
	if pointed == "":
		_demo._game.ui.notify("Выбери деталь мышью или клавишей 1–4.")
	elif _available():
		act(pointed, pointed not in installed, "")


func test_drive() -> void:
	if not _available():
		return
	if not ready():
		_demo._game.ui.notify("Для запуска установи все четыре детали.")
		return
	close()
	if not _demo.run.battery:
		_demo.run.toggle_power()
	_demo.control("start")


func key(code: int) -> bool:
	match code:
		KEY_1, KEY_2, KEY_3, KEY_4: select(IDS[code - KEY_1])
		KEY_E: edit()
		KEY_UP: test_drive()
		KEY_BACKSPACE: select("")
		KEY_V:
			if not busy():
				_demo.reveal_words()
		_: return false
	return true


func next_part() -> String:
	for id: String in ["sensor", "left_wheel", "right_wheel", "battery"]:
		if id not in installed:
			return id
	return ""


func cue() -> String:
	if busy():
		return "Посмотри, как деталь встаёт на место." if _attaching else "Посмотри, как деталь возвращается в лоток."
	if ready():
		return "Спроси, готов ли робот к запуску."
	if pointed in installed:
		return "Спроси, чего ещё не хватает."
	var part := pointed if pointed != "" else next_part()
	return "Попроси установить " + {"sensor": "датчик.", "battery": "батарею.",
		"left_wheel": "левое колесо.", "right_wheel": "правое колесо."}[part]


func words() -> Array:
	if ready():
		return ["ready", "start"]
	if pointed in installed:
		return ["missing", "need"]
	return ["attach", TERMS[pointed if pointed != "" else next_part()]]


func question() -> String:
	if ready():
		return "Can we start it?"
	return "Which part goes on next?" if pointed.is_empty() else "What is this part for?"


func describe() -> String:
	return "Сборка робота. Уже установлены %s. Выбрано %s." % [
		", ".join(installed) if not installed.is_empty() else "0 из 4",
		TITLES.get(pointed, "ничего")]


func sync_card() -> void:
	var demo := _demo
	var actor := "Лео" if driver == "leo" else "Макс"
	demo._title.text = "Сборка робота" if demo.active else "Сборка на доске"
	demo._state.text = "%d из 4   ·   %s" % [installed.size(), "Готов" if ready() else ("В работе" if busy() else "Детали")]
	demo._light.add_theme_stylebox_override("panel", demo._style(Color("139961" if ready() else "f3a528"), 7))
	var label: String = TITLES.get(pointed, "")
	if not demo.active:
		demo._instruction.text = "Z   Вернуться к деталям" if not ready() else "↑   Испытать робота"
	elif busy():
		demo._instruction.text = ("%s   ·   " % actor if not driver.is_empty() else "") + label
	elif pointed != "":
		demo._instruction.text = label + (" на роботе." if pointed in installed else " в лотке.")
	else:
		demo._instruction.text = "Выбери деталь. Стороны указаны по ходу робота."
	demo._prompt.text = cue()
	demo._words.text = "  ·  ".join(words()) if demo._shown else "V   Подсказать слова"
	demo._attempts.text = "С учениками   %d из 4" % _spoken_ids.size() if not _spoken_ids.is_empty() else "Q   Вопрос от ученика"
	demo._view_button.visible = demo.active and pointed != ""
	demo._view_button.disabled = busy()
	demo._view_button.text = "E    Снять" if pointed in installed else "E    Установить"
	demo._assembly_button.visible = demo.active
	demo._assembly_button.text = "↑    Пробный заезд" if ready() else "X    К полигону"
	demo._project.visible = demo.active
	demo._project.text = "P    Показать классу" if not demo.projecting else "P    Вернуться к показу"
	demo._exit.text = "Esc   К полигону" if demo.active else "P   Завершить показ"
	demo._fit.call_deferred()
