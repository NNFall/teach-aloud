extends Node

## A close-up of the back workbench, not a second map or a teleport.
## The parent owns voice, text, pausing and interaction with the classroom.
const RUN := preload("res://scripts/robot_run.gd")
const TABLE := preload("res://scripts/robot_table.gd")
const ROUTES := ["left", "straight", "right"]
const LAMP_RU := {"off": "Нет питания", "green": "В пути", "amber": "Пауза", "red": "Готов к пуску"}
const WORDS := {
	"power": ["battery", "need"], "route": ["turn", "go"],
	"running": ["move", "light"], "paused": ["stop", "wait"],
	"finished": ["reach", "finish"]
}

signal broadcast_requested
var active := false
var projecting := false
var _document_camera: SubViewport
var _project: Button
var _exit: Label
var _stack: VBoxContainer
var _title: Label
var _burst := 0.0
var _holding_frame := false
var _after_reply := 0.0
var assembly := preload("res://scripts/robot_assembly.gd").new()
var _assembly_button: Button
var run := RUN.new()
var table := TABLE.new()
var camera := Camera3D.new()
var _game: Node
var _card: PanelContainer
var _state: Label
var _light: Panel
var _prompt: Label
var _instruction: Label
var _words: Label
var _attempts: Label
var _view_button: Button
var _inspect := false
var _blend := 0.0
var _wide_offset := 0.0
var _wide_fov := 43.0
var _side_fraction := .2
var _track_point := Vector3.ZERO
var _track_heading := 0.0
var _last: Array = []
var _turns: Array[Dictionary] = []
var _trial := 0
var _count := 0
var _shown := false
var _revealed: Array[String] = []
var _cached_mouse := Vector2(-1, -1)


func setup(game: Node) -> void:
	_game = game
	table.name = "RobotLab"
	_game.world.add_child(table)
	var bounds: AABB = _game.world.box_for("robot_lab")
	table.build(Vector3(bounds.get_center().x, bounds.end.y, bounds.get_center().z))
	table.refresh(run, 1.0, false)
	camera.name = "DemoCamera"
	table.add_child(camera)
	camera.near = .035
	camera.position = Vector3(0, 1.63, .93)
	camera.look_at(table.to_global(Vector3(0, 0, .068)))
	camera.current = false
	_create_card()
	assembly.setup(self)
	get_viewport().size_changed.connect(_resize)
	_resize()
	_game.session.turn_recorded.connect(_record)
	set_process(false)


func focus(enabled: bool) -> void:
	if active == enabled:
		return
	active = enabled
	if active:
		if not projecting:
			_trial = Time.get_ticks_usec()
			_count = 0
			_after_reply = 0.0
			_turns.clear()
			_shown = false
			_revealed.clear()
		_last.clear()
		_resize()
		_view_button.text = "C    Крупный план"
		_inspect = false
		_blend = 0.0
		_frame_camera(0.0)
		if assembly.active:
			assembly.frame(0.0, false)
		camera.make_current()
		_sync()
	else:
		if not projecting:
			pause_motion()
			assembly.close()
		assembly.put_away()
		_game.player.camera.make_current()
		table.highlight("")
		table.refresh(run, maxf(.2, table.returning), false)
		Input.set_default_cursor_shape(Input.CURSOR_ARROW)
	_card.visible = enabled or projecting
	_game.ui.set_demo(enabled)
	if not projecting:
		_game.session.set_demo_context(enabled)
	set_process(enabled or projecting)
	_last.clear()
	_sync()


func show_on_board() -> void:
	if not active:
		return
	if _document_camera == null:
		_document_camera = preload("res://scripts/bench_camera.gd").new()
		_document_camera.name = "BenchFeed"
		add_child(_document_camera)
		_document_camera.setup(table)
	projecting = true
	_document_camera.start()
	_burst = .7
	_game.slides.broadcast(_document_camera.get_texture())
	focus(false)


func end_broadcast() -> void:
	if not projecting:
		return
	pause_motion()
	projecting = false
	assembly.close()
	_game.slides.broadcast(null)
	_document_camera.stop()
	if not active:
		table.refresh(run, maxf(.2, table.returning), false)
		_card.visible = false
		_game.session.set_demo_context(false)
		set_process(false)
	_last.clear()


func pause_motion() -> void:
	if run.state == "running":
		run.press()
		_game.classroom_audio.bench_event("pause")
		_sync()


func _process(delta: float) -> void:
	var can_point: bool = _game._in_focus and not _game.ui.is_editing() and not _game.ui.is_menu()
	_card.visible = not _game.ui.is_editing() and not _game.ui.is_menu() and not _game.course_map.visible and not _game._import_dialog
	# Hold the actual moment in view. Pausing the motor would turn the lamp
	# amber and invalidate a question about the green lamp in mid-run.
	if assembly.active and (not _game._in_focus or _game.ui.is_menu() or _game._import_dialog):
		delta = 0.0
	_after_reply = maxf(0.0, _after_reply - delta)
	_holding_frame = run.state == "running" and (_discussing() or _after_reply > 0.0)
	if not _holding_frame and _game._in_focus and not _game.ui.is_menu() and not _game._import_dialog:
		var old := run.state
		run.advance(delta)
		if old != run.state:
			_game.classroom_audio.bench_event("finish")
	_sync()
	if projecting:
		_burst = maxf(0, _burst - delta)
		_document_camera.frame(run, _burst > 0.0 or table.returning > 0.0 or active, assembly)
	if not active:
		table.refresh(run, delta, false)
		return
	_frame_camera(delta)
	assembly.frame(delta, can_point)
	if assembly.active:
		table.refresh(run, delta, true)
		return
	var mouse := get_viewport().get_mouse_position() if can_point and _blend == 0.0 else Vector2(-1, -1)
	if mouse != _cached_mouse:
		_cached_mouse = mouse
		var hot := table.hit(camera, mouse) if can_point and _blend == 0.0 else ""
		table.highlight(hot)
		Input.set_default_cursor_shape(Input.CURSOR_POINTING_HAND if not hot.is_empty() else Input.CURSOR_ARROW)
	table.refresh(run, delta, true)


func _discussing() -> bool:
	return _game.voice.recording or _game.voice.playing_speech() or _game.ui.is_editing() \
		or _game.session.thinking() or not _game.session._replies.is_empty() \
		or (_game.coach != null and is_instance_valid(_game.coach._request))


func click(screen_position: Vector2) -> void:
	if assembly.active:
		assembly.click(screen_position)
	elif _inspect:
		_change_view()
	elif _blend == 0.0:
		var here := camera.unproject_position(table.rover.to_global(Vector3(0, .05, 0)))
		var half := camera.unproject_position(table.rover.to_global(Vector3(.083, .05, 0)))
		if screen_position.distance_to(here) < maxf(24, here.distance_to(half) * .96):
			_change_view()
		else:
			control(table.hit(camera, screen_position))


func _change_view() -> void:
	if assembly.active:
		assembly.edit()
		return
	if _game.ui.is_editing() or not active:
		return
	_inspect = not _inspect
	_last.clear()
	_view_button.text = "C    Весь полигон" if _inspect else "C    Крупный план"
	_cached_mouse = Vector2(-2, -2)


func _frame_camera(delta: float) -> void:
	# Orbit above the tabletop on the way in, with a damped follow once
	# close. Keep the far wall behind the lens at the end of the blue lane.
	var d := delta * 1.65
	_blend = move_toward(_blend, 1.0 if _inspect else 0.0, d)
	var blend := smoothstep(0.0, 1.0, _blend)
	var target := table.rover.position + Vector3(0, .057, 0)
	if _blend <= .01 or delta <= 0.0:
		_track_heading = table.rover.rotation.y
		_track_point = target
	else:
		_track_heading = lerp_angle(_track_heading, table.rover.rotation.y, 1.0 - exp(-10.0 * delta))
		_track_point = _track_point.lerp(target, 1.0 - exp(-18.0 * delta))
	var centre := Vector3(0, 0, .068).lerp(_track_point, blend)
	var direction := 2.48 + _track_heading
	var azimuth := direction * blend
	var radius := lerpf(.862, .365, blend)
	var altitude := lerpf(1.63, .163, blend)
	camera.position = centre + Vector3(sin(azimuth) * radius, altitude, cos(azimuth) * radius)
	camera.look_at(table.to_global(centre))
	camera.fov = lerpf(_wide_fov, maxf(31, _wide_fov * .7), blend)
	camera.h_offset = lerpf(_wide_offset, -.40 * _side_fraction * tan(deg_to_rad(camera.fov) * .5), blend)


func key(code: int) -> bool:
	if code == KEY_X:
		assembly.toggle()
		return true
	if assembly.active:
		return assembly.key(code)
	match code:
		KEY_C: _change_view()
		KEY_1: control("left")
		KEY_2: control("straight")
		KEY_3: control("right")
		KEY_LEFT, KEY_RIGHT:
			control(ROUTES[wrapi(ROUTES.find(run.route) + (1 if code == KEY_RIGHT else -1), 0, ROUTES.size())])
		KEY_E: control("battery")
		KEY_UP: control("start")
		KEY_DOWN: control("speed")
		KEY_R: control("reset")
		KEY_V: reveal_words()
		_: return false
	return true


func reveal_words() -> void:
	_shown = not _shown
	if _shown:
		var words: Array = assembly.words() if assembly.active else WORDS[_phase()]
		for phrase: String in words:
			for word: String in phrase.split(" "):
				# A two-word hint can be used one word at a time.
				if word not in _revealed:
					_revealed.append(word)
		_game.session.mark_hint_used()
	_sync()


func control(action: String) -> void:
	if assembly.active or action.is_empty() or table.returning > 0.0:
		return
	if _discussing():
		_game.ui.notify("Продолжим опыт после реплики.")
		return
	_after_reply = 0.0
	if action not in ["reset", "start"] and run.state != "ready":
		_game.ui.notify("Нажми «Сброс», чтобы изменить опыт.")
		return
	var before := _phase()
	var sound := action
	match action:
		"left", "right", "straight":
			if action == run.route or not run.choose(action):
				return
			sound = "route"
		"battery":
			run.toggle_power()
		"speed":
			run.fast = not run.fast
		"reset", "start":
			if action == "reset" or run.state == "finished":
				if run.state == "ready":
					return
				table.rewind()
				run.reset()
				sound = "reset"
			elif not run.battery:
				_game.ui.notify("Сначала вставь батарею. Нажми E или «Батарея».")
				return
			else:
				sound = run.press()
		_: return
	_burst = .75
	table.tap(action)
	if _phase() != before:
		_shown = false
	_game.classroom_audio.bench_event(sound)
	_sync()


func scene_facts() -> Dictionary:
	return run.facts()


func _phase() -> String:
	if not run.battery:
		return "power"
	return "route" if run.state == "ready" else run.state


func cue() -> String:
	if assembly.active:
		return assembly.cue()
	match _phase():
		"power": return "Спроси, чего не хватает роботу для старта."
		"route": return "Спроси, куда поедет робот."
		"running": return "Спроси, какого цвета огонёк."
		"paused": return "Объясни, почему робот остановился."
		_: return "Спроси, куда повернул робот." if run.route != "straight" else "Спроси, до какого круга доехал робот."


func practice_question() -> String:
	if assembly.active:
		return assembly.question()
	match _phase():
		"power": return "What does it need?"
		"route": return "Which way will it go?"
		"running": return "What colour is the light?"
		"paused": return "Why did it stop?"
		_: return "Where did it stop?"


func practice_context() -> Dictionary:
	var description := "Опыт с колёсным роботом. Состояние %s, маршрут %s, лампа %s." % [run.state, run.route, run.lamp()]
	return {
		"lesson": assembly.describe() if assembly.active else description, "prompt": cue(),
		"words": assembly.words() if assembly.active else WORDS[_phase()].duplicate(),
		"turns": _turns.duplicate(true), "recent_turns": _turns.duplicate(true),
		"id": _trial, "run_id": _trial, "mini": true, "completed": false, "hidden_words": not _shown,
	}


func exposed_word(sentence: String) -> bool:
	var words := RegEx.create_from_string("[a-z]+").search_all(sentence.to_lower())
	for token in words:
		if token.get_string() in _revealed:
			return true
	return false


func _record(row: Dictionary) -> void:
	if (not active and not projecting) or row.get("uncertain", false):
		return
	if row.get("role") == "teacher":
		if row.get("input") not in ["text", "voice"] or row.get("mode") not in ["independent", "with_hint"]:
			return
		_count += 1
	elif row.get("role") != "student":
		return
	elif run.state == "running":
		_after_reply = 1.2
	_turns.append(row.duplicate(true))
	if _turns.size() > 12:
		_turns.pop_front()


func _sync() -> void:
	var next := [run.battery, run.state, run.route, run.fast, _shown, _count, active, projecting, _holding_frame,
		assembly.active, assembly.pointed, assembly.busy(), assembly.installed.size(), assembly.driver]
	if next == _last:
		return
	if not _last.is_empty() and _last[1] != run.state:
		_shown = false
		next[4] = false
	_last = next
	if assembly.active:
		assembly.sync_card()
		return
	_view_button.disabled = false
	_view_button.text = "C    Весь полигон" if _inspect else "C    Крупный план"
	_assembly_button.visible = active and run.state == "ready"
	_assembly_button.text = "X    Собрать робота"
	_state.text = "На финише" if run.state == "finished" else LAMP_RU[run.lamp()]
	if _holding_frame:
		_state.text = "Стоп-кадр"
	_light.add_theme_stylebox_override("panel", _style(Color(TABLE.LAMPS[run.lamp()]), 7))
	_prompt.text = cue()
	var progress := ""
	match _phase():
		"power": progress = "Вставь батарею кнопкой E или нажми на пустой отсек."
		"route": progress = "Выбери цветную цель на столе и нажми ↑ для старта."
		"running": progress = "Нажми ↑, чтобы остановить робота."
		"paused": progress = "Нажми ↑ для продолжения или R для возврата на старт."
		"finished": progress = "Верни робота на старт клавишей R и попробуй другой путь."
	if _inspect and active and run.state == "ready":
		progress = "Нажми E для батареи." if not run.battery else "Выбери путь стрелками ← → и нажми ↑ для старта."
	_title.text = "Полигон робота" if active else "Робот на доске"
	_view_button.visible = active
	_project.visible = active
	_project.text = "P    Показать классу" if not projecting else "P    Вернуться к показу"
	_exit.text = "Esc   Вернуться в класс" if active else "P   Завершить показ"
	if not active:
		progress = "Z   Вставить батарею" if not run.battery else "↑   Пуск / пауза    Z   К столу"
		if run.state == "finished":
			progress = "↑   На старт    Z   К столу"
	if _holding_frame:
		progress = "Сохраняю этот момент, пока вы говорите."
	_instruction.text = progress
	_words.text = "  ·  ".join(WORDS[_phase()]) if _shown else "V   Подсказать слова"
	_attempts.text = "Твоих реплик   %d" % _count if _count else "Q   Вопрос от ученика"
	_fit.call_deferred()


func _fit() -> void:
	_card.size = Vector2(_card.custom_minimum_size.x, 0.0)


func _create_card() -> void:
	_card = PanelContainer.new()
	_card.name = "Experiment"
	_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_card.visible = false
	_card.minimum_size_changed.connect(_fit, CONNECT_DEFERRED)
	_game.ui.add_child(_card)
	var paper := _style(Color("fffaf0"), 14)
	paper.shadow_color = Color(0.04, 0.12, 0.12, .21)
	paper.shadow_size = 6
	paper.content_margin_left = 16
	paper.content_margin_right = 16
	paper.content_margin_bottom = 14
	paper.content_margin_top = 14
	_card.add_theme_stylebox_override("panel", paper)
	var stack := VBoxContainer.new()
	_stack = stack
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_theme_constant_override("separation", 10)
	_card.add_child(stack)
	_title = _label(stack, "Полигон робота", 20, "163831", true)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_BEGIN
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_child(row)
	_light = Panel.new()
	_light.custom_minimum_size = Vector2(14, 14)
	_light.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_light.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_light)
	_state = _label(row, "", 15, "12614e", true)
	_instruction = _label(stack, "", 15, "365f55")
	var divider := ColorRect.new()
	divider.color = Color("cadccb")
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	divider.custom_minimum_size.y = 1
	stack.add_child(divider)
	_prompt = _label(stack, "", 17, "193f35", true)
	_words = _label(stack, "", 15, "13705b")
	_attempts = _label(stack, "", 14, "51685d")
	_view_button = Button.new()
	_view_button.text = "C    Крупный план"
	_view_button.focus_mode = Control.FOCUS_NONE
	_view_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_view_button.add_theme_font_size_override("font_size", 15)
	_view_button.custom_minimum_size.y = 36
	for variant: String in ["normal", "hover", "pressed"]:
		var tone := "e2efe6" if variant == "normal" else "c3e6d0"
		_view_button.add_theme_stylebox_override(variant, _style(Color(tone), 9))
		_view_button.add_theme_color_override("font_" + ("" if variant == "normal" else variant + "_") + "color", Color("125543"))
	_view_button.pressed.connect(_change_view)
	stack.add_child(_view_button)
	_assembly_button = _view_button.duplicate(0)
	_assembly_button.pressed.connect(_assembly_clicked)
	stack.add_child(_assembly_button)
	_project = _view_button.duplicate(0)
	_project.pressed.connect(broadcast_requested.emit)
	stack.add_child(_project)
	_exit = _label(stack, "Esc   Вернуться в класс", 14, "51685d")


func _assembly_clicked() -> void:
	if assembly.active and assembly.ready():
		assembly.test_drive()
	else:
		assembly.toggle()


func _label(parent: Control, title: String, size: int, color: String, bold := false) -> Label:
	var item := Label.new()
	item.text = title
	item.mouse_filter = Control.MOUSE_FILTER_IGNORE
	item.add_theme_font_size_override("font_size", size)
	item.add_theme_color_override("font_color", Color(color))
	if bold:
		var font := FontVariation.new()
		font.base_font = ThemeDB.fallback_font
		font.variation_embolden = .55
		item.add_theme_font_override("font", font)
	if parent is VBoxContainer:
		item.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(item)
	return item


func _style(tint: Color, radius: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = tint
	style.set_corner_radius_all(radius)
	return style


func _resize() -> void:
	var viewport := get_viewport().get_visible_rect().size
	if viewport.x < 1 or viewport.y < 1:
		return
	var width := clampf(viewport.x * .198, 208, 248)
	var compact := viewport.y < 640
	_stack.add_theme_constant_override("separation", 3 if compact else 9)
	for button in [_assembly_button, _view_button, _project]:
		button.custom_minimum_size.y = 28 if compact else 36
		button.add_theme_font_size_override("font_size", 14 if compact else 15)
	_attempts.visible = not compact
	_exit.visible = not compact
	_instruction.add_theme_font_size_override("font_size", 14 if compact else 15)
	_prompt.add_theme_font_size_override("font_size", 15 if compact else 17)
	_card.position = Vector2(16, 74 if compact else 82)
	_card.custom_minimum_size.x = width
	_card.set_deferred("size", Vector2(width, 0))
	var available := viewport.x - width - 58.0
	var focal := minf(available / 1.035, (viewport.y - 151.0) / .524)
	_wide_fov = rad_to_deg(2.0 * atan2(viewport.y / 2.0, maxf(1, focal)))
	_side_fraction = (width + 20) / viewport.y
	_wide_offset = -(width + 20.0) * .5 * 1.705 / maxf(1, focal)
	_cached_mouse = Vector2(-1, -1)
