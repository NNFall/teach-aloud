extends SceneTree

# Exercise the real HUD, with no voice service, devices or saved profile.
const HUD := preload("res://scripts/hud.gd")
var hud := HUD.new()
var failures := 0


func _initialize() -> void:
	if "--no-service" not in OS.get_cmdline_user_args() or DisplayServer.get_name() != "headless":
		quit(3)
		return
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1


func settle() -> void:
	for frame in 4:
		await process_frame


func visible_labels(node: Node) -> Array[String]:
	var labels: Array[String] = []
	for label: Label in node.find_children("*", "Label", true, false):
		if label.is_visible_in_tree():
			labels.append(label.text)
	return labels


func press(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = true
	root.push_input(event)
	await process_frame
	event.pressed = false
	root.push_input(event)
	await settle()


func run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.add_child(hud)
	hud.setup()
	var commands: Array[String] = []
	var lines: Array[String] = []
	hud.command.connect(func(action: String): commands.append(action))
	hud.submitted.connect(func(line: String): lines.append(line))
	for width in [960, 1280]:
		root.size = Vector2i(width, width * 9 / 16)
		hud.set_menu(true)
		await settle()
		var scene_button: Button
		var map_button: Button
		for button: Button in hud._pages.pause.find_children("*", "Button", true, false):
			if button.text == "Сценки":
				scene_button = button
			if button.text.contains("Карта занятий"):
				map_button = button
		check(scene_button != null and map_button != null and scene_button.get_parent() == map_button.get_parent()
			and hud._pages.pause.get_global_rect().encloses(scene_button.get_global_rect())
			and not scene_button.get_global_rect().intersects(map_button.get_global_rect()),
			"scene picker sits next to the course map at %d" % width)
		if scene_button != null:
			commands.clear()
			scene_button.pressed.emit()
			check(commands == ["scenes"], "scene picker requests just the scene list at %d" % width)
		hud.show_controls("lesson")
		await settle()
		var help := " ".join(visible_labels(hud._controls_sections.lesson))
		check("M → L" in help and "картинками" in help and "следующей сценке" in help,
			"help distinguishes choosing a scene from cycling at %d" % width)
		hud.set_menu(false)
		hud.set_options({"ai": true, "voice": false})
		hud.set_demo(true)
		hud.set_assembly(true)
		hud.set_status("max", false, false, false, "", "no_connection", false, false, "", false, false)
		await settle()
		var keys := visible_labels(hud._shortcut_row)
		check("Пробел" not in keys and "Enter" in keys and "к полигону" in keys and "выйти" not in keys
			and hud._offline_label.text == "Нет связи" and "К полигону" in hud._connection_label.text,
			"assembly with no connection shows the actual Escape destination and no push-to-talk prompt at %d" % width)
		hud.set_status("max", true, false, false, "", "disabled", false, false, "", false, true)
		hud.set_listening("leo", "leo", true)
		await settle()
		var footer := hud._hints_center.get_parent() as Control
		check("Пробел" in visible_labels(hud._shortcut_row) and "Озвучка выключена" == hud._connection_label.text
			and root.get_visible_rect().encloses(footer.get_global_rect()),
			"muted pupil speech preserves available recognition beside the listening controls at %d" % width)
		hud.set_options({"voice": true})
		hud.set_status("max", true, false, false, "", "unavailable", false, false, "", false, true)
		check("Пробел" in visible_labels(hud._shortcut_row) and hud._connection_label.text == "Ответы текстом",
			"missing speech output does not imply a missing microphone at %d" % width)
		hud.set_options({"voice": false})
		hud.set_status("max", true, false, false, "", "disabled", false, false, "", false, false)
		check("Пробел" not in visible_labels(hud._shortcut_row) and hud._connection_label.text == "Только текст",
			"recognition loss with a confirmed service keeps the text path at %d" % width)
		hud.say("leo", "Okay.", 0)
		hud.begin_text()
		await settle()
		check(hud._text_heading.text.contains("Выбран Макс") and "Лео" not in hud._text_heading.text
			and not hud._speech_panel.is_visible_in_tree() and not hud._hints_center.is_visible_in_tree()
			and not hud._listening_panel.is_visible_in_tree() and hud._text_panel.get_global_rect().position.y >= root.size.y - 120,
			"typing identifies the selected pupil, clears captions, and leaves room for the robot tray at %d" % width)
		lines.clear()
		hud._text_input.text = "Draft"
		await press(KEY_ESCAPE)
		check(not hud.is_editing() and lines.is_empty() and hud._speech_panel.visible and hud._assembly,
			"Escape dismisses only the editor and restores the previous caption at %d" % width)
		hud.hide_speech()
		hud.begin_text()
		hud._text_input.text = "Please help."
		await press(KEY_ENTER)
		check(lines == ["Please help."] and not hud.is_editing() and not hud._speech_panel.visible,
			"Enter submits once without revealing a hidden caption at %d" % width)
		hud.set_assembly(false)
		hud.set_demo(false)
		hud.set_listening("", "", false)
	print("QA_RESULT failures=", failures)
	quit(1 if failures else 0)
