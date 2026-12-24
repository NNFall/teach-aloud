extends SceneTree


var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(condition: bool, message: String) -> void:
	print(("PASS " if condition else "FAIL ") + message)
	if not condition:
		failures += 1


func _collect_text(node: Node, result: Array[String]) -> void:
	if node is Label:
		result.push_back((node as Label).text)
	elif node is Button:
		result.push_back((node as Button).text)
	for child: Node in node.get_children():
		_collect_text(child, result)


func _texts(node: Node) -> Array[String]:
	var result: Array[String] = []
	_collect_text(node, result)
	return result


func run() -> void:
	if "--no-service" not in OS.get_cmdline_user_args():
		printerr("Pass --no-service to keep the HUD check away from the real service and user files.")
		quit(3)
		return
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(1280, 720)
	var scene: Node = load("res://main.tscn").instantiate()
	root.add_child(scene)
	current_scene = scene
	if not scene._ready_for_play:
		quit(2)
		return
	await process_frame
	var hud: Node = scene.ui
	var controls := _texts(hud._hints_center)
	check(hud._hints_center.visible and controls.has("WASD") and controls.has("M")
		and controls.has("Enter") and controls.has("Пробел") and controls.has("Esc"),
		"the compact bottom row keeps movement, map, text, voice, and pause keys visible")
	check(not controls.has("E") and not controls.has("H") and not controls.has("C")
		and not hud._mic_button.text.contains("Пробел"),
		"context actions and secondary shortcuts are not duplicated in the idle HUD")
	check(not hud._prompt_center.visible,
		"the idle prompt does not repeat the permanent keyboard row")
	var controls_panel := hud._hints_center.get_child(0) as Control
	check(root.get_visible_rect().encloses(controls_panel.get_global_rect()),
		"the compact controls fit the 1280 × 720 viewport")
	root.size = Vector2i(960, 540)
	await process_frame
	await process_frame
	check(root.get_visible_rect().encloses(controls_panel.get_global_rect()),
		"the compact controls fit a smaller 960 × 540 viewport")
	root.size = Vector2i(1280, 720)
	await process_frame

	var context_prompt := "E Взять · синяя коробка · 1,0 м · ЛКМ указать"
	scene._last_prompt = context_prompt
	hud.set_prompt(context_prompt)
	check(hud._prompt_center.visible and hud._prompt_label.text.contains("E Взять")
		and hud._hints_center.visible and _texts(hud._hints_center).has("M"),
		"an aimed object shows its contextual action beside the core controls")

	hud.set_options({"ai": true, "voice": true})
	hud.set_status("leo", false, false, false, "", "waiting")
	check(hud._connection_label.text == "Проверяю голос…",
		"an unconfirmed voice connection is shown as preparation")
	hud.set_status("leo", true, false, true, "", "ready")
	check(hud._status_label.text == "Слушаю" and hud._mic_button.text.contains("Отпусти")
		and hud._mic_button.text.contains("закончишь"),
		"while holding the microphone, the HUD invites the teacher to finish speaking")
	hud.set_status("leo", true, true, false, "", "ready", false, false, "", true)
	check(hud._status_label.text == "ИИ думает…",
		"after release, the HUD distinguishes waiting for a response")

	hud.set_listening("leo", "leo", true)
	check(hud._listening_panel.visible and not hud._repeat_button.disabled
		and not hud._reply_text_button.disabled,
		"J and K controls appear when replay and text are available")
	hud.set_listening("", "", false)
	check(not hud._listening_panel.visible and not hud.has_speech_text(),
		"J and K controls hide when unavailable and student text remains hidden")

	hud.set_menu(true)
	check(not hud._hints_center.visible and not hud._prompt_center.visible,
		"the classroom controls clear while the pause menu is open")
	hud.set_menu(false)
	hud.set_prompt("Enter Написать  ·  Пробел говорить  ·  Esc меню")
	await process_frame
	check(hud._hints_center.visible and not hud._prompt_center.visible,
		"returning to the classroom restores the compact controls without a duplicate prompt")
	hud.set_course_visible(true)
	check(not hud._hints_center.visible and not hud._prompt_center.visible,
		"the bottom controls hide while the course map is open")
	hud.set_course_visible(false)
	check(hud._hints_center.visible,
		"the bottom controls return after closing the course map")

	print("QA_RESULT failures=", failures)
	scene._shutdown_voice()
	quit(0 if failures == 0 else 1)
