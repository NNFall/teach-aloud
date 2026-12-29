extends SceneTree

const HUD := preload("res://scripts/hud.gd")
const CARRY := "E Передать Максу  ·  кубик  ·  ПКМ показать  ·  R + мышь повернуть  ·  T повернуть верх"
const REPLY := "Is it okay if I put the red box on the desk next to the window? I think there's more space for us there."

var hud := HUD.new()
var failures := 0


func _initialize() -> void:
	if "--no-service" not in OS.get_cmdline_user_args():
		quit(3)
		return
	run.call_deferred()


func check(condition: bool, message: String) -> void:
	print(("PASS " if condition else "FAIL ") + message)
	if not condition:
		failures += 1


func settle() -> void:
	for i in 4:
		await process_frame


func controls_fit(controls: Array) -> bool:
	var occupied: Array[Rect2] = []
	for element: Control in controls:
		var bounds := element.get_global_rect()
		if not element.is_visible_in_tree() or not bounds.has_area() or not root.get_visible_rect().encloses(bounds):
			return false
		for previous in occupied:
			if previous.intersects(bounds):
				return false
		occupied.append(bounds)
	return true


func shortcut_text() -> Array[String]:
	var result: Array[String] = []
	for label: Label in hud._hints_center.find_children("*", "Label", true, false):
		result.append(label.text)
	return result


func bottom_fits() -> bool:
	var row := hud._hints_center.get_global_rect()
	var buttons := hud._listening_panel.get_global_rect()
	var right := root.get_visible_rect().end.x - buttons.end.x
	return controls_fit([hud._hints_center, hud._listening_panel]) and row.position.x >= 16.0 and right >= 16.0 \
		and absf(row.position.x - right) <= 1.0


func press_mic(pressed: bool, point: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.global_position = point
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	root.push_input(event, true)
	await process_frame


func check_teaching_modes(width: int) -> void:
	hud.set_teaching_mode(true, false, false)
	await settle()
	var keys := shortcut_text()
	check(keys.has("F") and keys.has("встать") and keys.has("P") and keys.has("слайды")
		and not keys.has("WASD") and controls_fit([hud._hints_center, hud._listening_panel]),
		"seated hints offer standing up and slides at %d" % width)
	var first_key := hud._shortcut_row.get_child(0).get_instance_id()
	hud.set_teaching_mode(true, false, false)
	check(first_key == hud._shortcut_row.get_child(0).get_instance_id(),
		"unchanged teaching state reuses controls at %d" % width)
	hud.set_teaching_mode(true, false, true)
	await settle()
	keys = shortcut_text()
	check(keys.has("F") and keys.has("← →") and keys.has("листать") and not keys.has("WASD")
		and keys.has("X") and bottom_fits(),
		"presenting while seated keeps slide navigation and standing up at %d" % width)
	hud.set_teaching_mode(true, true, false)
	await settle()
	keys = shortcut_text()
	check(keys.has("↑") and keys.has("пуск / пауза") and keys.has("Z") and keys.has("полигон")
		and keys.has("P") and keys.has("завершить показ") and not keys.has("WASD") and not keys.has("← →")
		and keys.has("Пробел") and keys.has("Enter") and keys.has("Esc")
		and not keys.has("X") and bottom_fits(),
		"broadcast controls fit beside the replay and text buttons at %d" % width)
	hud.set_demo(true)
	hud.set_teaching_mode(false, true, false)
	keys = shortcut_text()
	check(keys.has("маршрут") and keys.has("выйти") and not keys.has("Z"),
		"the robot table keeps its own controls while projecting at %d" % width)
	hud.set_demo(false)
	check(shortcut_text().has("завершить показ"), "closing the table restores the broadcast at %d" % width)
	hud.set_teaching_mode(false, false, false)
	check(shortcut_text().has("WASD") and shortcut_text().has("M"),
		"ending the broadcast returns to walking and map at %d" % width)


func check_slides(width: int) -> void:
	hud.set_teaching_mode(false, false, true)
	hud.set_prompt("ЛКМ Указка  ·  Q Вопрос по слайду")
	hud.set_status("leo", true, false, false, "", "ready", true, false, "max")
	hud.set_listening("max", "max", true)
	hud.hide_speech()
	await settle()
	var keys := shortcut_text()
	check(keys.has("WASD") and keys.has("X") and keys.has("увеличить") and keys.has("← →")
		and keys.has("Пробел") and not hud._speech_panel.visible and hud._reply_text_button.text.contains("Текст")
		and bottom_fits(), "slide shortcuts leave room for J and K with hidden captions at %d" % width)
	hud.set_status("leo", true, false, false, "", "ready", true, true, "max")
	hud.say("max", REPLY, 0)
	await settle()
	check(bottom_fits() and hud._reply_text_button.text.contains("Скрыть")
		and controls_fit([hud._hints_center, hud._listening_panel, hud._speech_panel, hud._prompt_label.get_parent()]),
		"replay and a multi-line reply fit the slide and laptop actions at %d" % width)
	if width == 960:
		var key_id := hud._shortcut_row.get_child(0).get_instance_id()
		root.size = Vector2i(1280, 720)
		await settle()
		var restored := shortcut_text().has("удерживать и говорить") and bottom_fits()
		root.size = Vector2i(960, 540)
		await settle()
		check(restored and bottom_fits() and key_id == hud._shortcut_row.get_child(0).get_instance_id(),
			"resizing during a replay restores the full hint and compacts it without rebuilding controls")
	hud.set_teaching_mode(true, false, true)
	hud.set_presenter(true)
	await settle()
	keys = shortcut_text()
	check(keys.has("Q") and keys.has("← →") and keys.has("Esc") and not keys.has("F") and not keys.has("WASD")
		and not hud._prompt_center.visible and not hud._crosshair.visible and bottom_fits()
		and hud._speech_panel.get_global_rect().position.y > width * 9.0 / 16.0 - 165.0,
		"the enlarged slide keeps its caption and controls near the bottom at %d" % width)
	hud.begin_text()
	await settle()
	check(not hud._hints_center.visible and not hud._speech_panel.visible and not hud._listening_panel.visible
		and controls_fit([hud._text_panel]) and hud._text_panel.get_global_rect().position.y >= root.size.y - 120,
		"typing uses the space released by the bottom controls at %d" % width)
	hud.close_text()
	hud.hide_speech()
	hud.set_status("leo", true, false, false, "", "ready")
	hud.set_volunteer("leo")
	hud.set_presenter(false)
	await settle()
	check(hud._student_label.text.contains("Q") and hud._student_heading.text == "Поднял руку"
		and hud._prompt_center.visible and hud._crosshair.visible and shortcut_text().has("F")
		and bottom_fits() and controls_fit([hud._student_panel, hud._top_panel]),
		"returning to the laptop restores pointer controls and the raised hand at %d" % width)
	hud.set_volunteer("")
	hud.set_teaching_mode(true, true, true)
	hud.set_status("leo", true, false, false, "", "ready", true, true, "max")
	hud.set_prompt("F Встать  ·  Q Вопрос о роботе")
	hud.say("max", REPLY, 0)
	await settle()
	keys = shortcut_text()
	check(keys.has("Z") and keys.has("↑") and not keys.has("X") and not keys.has("← →")
		and bottom_fits() and controls_fit([hud._prompt_label.get_parent(), hud._speech_panel, hud._hints_center, hud._listening_panel]),
		"robot broadcast takes priority over an open slide even during replay at %d" % width)
	hud.hide_speech()
	hud.set_teaching_mode(false, false, false)


func check_countdown(width: int) -> void:
	var mic := hud._mic_button.get_global_rect()
	var panel := hud._top_panel.get_global_rect()
	var stable := true
	for second in [30, 6, 5, 4, 3, 2, 1, 0, -1]:
		hud.set_record_remaining(second)
		await settle()
		var expected := "%d с до конца" % second if second in [1, 2, 3, 4, 5] else "Идёт запись"
		stable = stable and hud._connection_label.text == expected and hud._mic_button.text.contains("Отпусти") \
			and hud._mic_button.get_global_rect() == mic and hud._top_panel.get_global_rect() == panel \
			and controls_fit([hud._student_panel, hud._top_panel])
	check(stable, "only the final five seconds count down without moving the microphone at %d" % width)
	hud.set_record_remaining(2)
	hud.set_status("leo", true, false, false, "", "ready")
	hud.set_status("leo", true, false, true, "", "ready")
	check(hud._connection_label.text == "Идёт запись", "a new recording starts without a stale countdown at %d" % width)


func check_offline_setup(width: int, commands: Array) -> void:
	for ai in [false, true]:
		hud.set_options({"ai": ai, "voice": true})
		hud.set_status("max", false, false, false, "", "no_connection" if ai else "disabled")
		await settle()
		var expected := "Нет связи" if ai else "ИИ выключен"
		check(hud._offline_label.is_visible_in_tree() and hud._offline_label.text == expected
			and hud._mic_button.text == "Настройки" and hud._connection_label.text.contains("Курсор")
			and controls_fit([hud._student_panel, hud._top_panel]),
			"%s shows an actionable voice setup at %d" % [expected, width])
		commands.clear()
		var point := hud._mic_button.get_global_rect().get_center()
		await press_mic(true, point)
		await press_mic(false, point)
		check(commands == ["voice_settings"] and not hud._mic_held,
			"%s opens settings without recording at %d" % [expected, width])
		hud.set_menu(true)
		hud.open_voice_settings()
		await settle()
		var page: Control = hud._pages.settings
		check(page.is_visible_in_tree() and hud._settings_intro.text.contains("connection.json" if ai else "Использовать ИИ")
			and controls_fit([page.get_parent().get_parent()]) and page.get_parent().get_global_rect().encloses(page.get_global_rect()),
			"%s provides guidance inside the settings frame at %d" % [expected, width])
		hud.set_menu(false)
	hud.set_demo(true)
	await settle()
	commands.clear()
	var demo_point := hud._mic_button.get_global_rect().get_center()
	await press_mic(true, demo_point)
	await press_mic(false, demo_point)
	check(commands.is_empty() and hud._toast_label.text.contains("Esc") and hud._toast_label.text.contains("Настройки"),
		"offline help at the robot table leaves the demo running at %d" % width)
	hud.notify("")
	hud.set_demo(false)
	hud.set_options({"ai": true, "voice": false})
	hud.set_status("leo", true, false, false, "", "disabled")
	await settle()
	var mic := hud._mic_button.get_global_rect().get_center()
	await press_mic(true, mic)
	await press_mic(false, mic)
	check(commands == ["mic_start", "mic_stop"] and not hud._offline_label.visible,
		"muting the pupils still allows push-to-talk at %d" % width)
	hud.set_options({"ai": true, "voice": true})


func run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(1280, 720)
	root.add_child(hud)
	hud.setup()
	var options := []
	var commands := []
	hud.option.connect(func(key, value): options.append([key, value]))
	hud.command.connect(func(action): commands.append(action))
	check(hud._effects_toggle.button_pressed, "object sounds default to on")
	hud.set_options({"ai": true, "voice": true, "effects": false})
	check(not hud._effects_toggle.button_pressed and options.is_empty(), "restoring effects does not emit a settings change")
	hud._effects_toggle.button_pressed = true
	check(options == [["effects", true]] and hud._voice_toggle.button_pressed, "object sounds are independent of speech")
	hud.set_menu(true)
	var demo_button: Button
	for button: Button in hud._pages.pause.find_children("*", "Button", true, false):
		if button.text == "Полигон робота":
			demo_button = button
	if demo_button != null:
		demo_button.pressed.emit()
	check(commands == ["robot_demo"], "the pause menu offers the robot table")
	hud._show_page("settings")
	await settle()
	var settings: Control = hud._pages.settings
	check(settings.get_parent().get_global_rect().encloses(settings.get_global_rect()),
		"the extra sound toggle fits the original settings frame")
	hud.set_menu(false)
	commands.clear()
	hud.set_status("leo", true, false, false, "", "ready")
	await settle()
	var mic_bounds := hud._mic_button.get_global_rect()
	await press_mic(true, mic_bounds.get_center())
	hud.set_status("leo", true, false, true, "", "ready")
	await settle()
	check(commands == ["mic_start"] and hud._mic_button.get_global_rect() == mic_bounds,
		"the microphone stays under the cursor while recording")
	await press_mic(false, mic_bounds.get_center())
	check(commands == ["mic_start", "mic_stop"], "holding and releasing sends exactly one turn")

	for width in [960, 1280, 1920]:
		root.size = Vector2i(width, width * 9 / 16)
		hud.set_slide(true, 100, 120, "")
		await check_offline_setup(width, commands)
		hud.set_prompt(CARRY)
		hud.set_status("max", true, true, false, "", "ready")
		await settle()
		check(controls_fit([hud._top_panel, hud._student_panel]) and hud._student_panel.get_global_rect().end.y < 78,
			"the longest status clears pupil selection and the guide at %d" % width)
		hud.set_status("leo", true, false, true, "", "ready")
		await settle()
		check(hud._status_label.is_visible_in_tree() and hud._status_label.text == "Слушаю"
			and hud._connection_label.text.contains("запись") and not hud._speaker_label.is_visible_in_tree(),
			"recording is explicit at %d" % width)
		await check_countdown(width)
		hud.set_status("leo", true, false, false, "", "ready", true, false, "max")
		hud.set_listening("max", "max", true)
		await settle()
		check(controls_fit([hud._top_panel, hud._student_panel]) and hud._speaker_label.is_visible_in_tree()
			and hud._speaker_label.text.contains("Макс")
			and hud._top_panel.is_ancestor_of(hud._speaker_label) and hud._student_label.text.contains("Лео")
			and not hud._speech_panel.is_visible_in_tree() and not hud._status_label.visible,
			"the speaker is distinct from the addressee, without subtitles at %d" % width)
		hud.set_status("leo", true, false, false, "", "ready", true, true, "max")
		hud.say("max", REPLY, 0)
		hud.notify("Распознавание голоса пока недоступно. Нажмите Enter.", 0)
		await settle()
		check(controls_fit([hud._top_panel, hud._student_panel, hud._toast_panel, hud._speech_panel,
			hud._prompt_label.get_parent(), hud._hints_center.get_child(0), hud._listening_panel])
			and hud._speaker_label.text == "Повтор: Макс" and hud._speech_label.get_line_count() > 1,
			"multi-line replay, held-object actions and listening controls stay separate at %d" % width)
		check(hud._speech_panel.get_global_rect().position.x > 278 and hud._toast_panel.get_global_rect().position.x > 278,
			"the lesson column remains clear at %d" % width)
		hud.set_demo(true)
		await settle()
		var shortcuts := shortcut_text()
		check(not hud._crosshair.visible and not hud._prompt_center.visible
			and not shortcuts.has("WASD") and not shortcuts.has("M") and shortcuts.has("↑") and shortcuts.has("← →")
			and shortcuts.has("Enter") and shortcuts.has("Пробел") and shortcuts.has("Esc")
			and controls_fit([hud._hints_center.get_child(0), hud._listening_panel, hud._speech_panel]),
			"robot controls replace walking and the map without losing conversation controls at %d" % width)
		hud.begin_text()
		hud.close_text()
		hud.set_demo(false)
		check(shortcut_text().has("WASD") and shortcut_text().has("M") and hud._crosshair.visible,
			"classroom shortcuts and aiming return at %d" % width)
		hud.hide_speech()
		await check_teaching_modes(width)
		hud.notify("")
		await check_slides(width)
		hud.set_listening("", "", false)
	print("QA_RESULT failures=", failures)
	quit(0 if failures == 0 else 1)
