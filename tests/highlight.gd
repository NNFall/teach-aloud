extends SceneTree

var game
var failures: Array[String] = []

func _initialize() -> void:
	if "--no-service" not in OS.get_cmdline_user_args():
		quit(2)
		return
	_run.call_deferred()

func _advance(count: int) -> void:
	for i in count:
		game._in_focus = true
		await physics_frame
		await process_frame

func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
		print("FAIL ", message)
	else:
		print("PASS ", message)

func _aim(target: Vector3) -> void:
	var direction: Vector3 = game.player.camera.global_position.direction_to(target)
	game.player.rotation.y = atan2(-direction.x, -direction.z)
	game.player.camera.rotation.x = asin(direction.y)

func _set_teacher(pos: Vector3, target: Vector3) -> void:
	game.player.global_position = pos
	game.player.velocity = Vector3.ZERO
	await _advance(3)
	_aim(target)
	await _advance(3)
	game.interaction.tick(0.016, true)

func _run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	await _advance(15)
	if not game._ready_for_play:
		print("FAIL Game is not ready")
		quit(2)
		return
	for id in game.world.items:
		if id != "blue_box":
			game.world.items[id]["holder"] = "qa"
	var blue: Vector3 = game.world.box_for("blue_box").get_center()
	var camera_pos := Vector3(-0.55, 0.04, 3.55)
	await _set_teacher(camera_pos, blue + Vector3(0.55, 0.0, 0.0))
	_expect(not game.interaction._visible_item_hit("blue_box").is_empty(), "free item visible in reach")
	_expect(game.interaction._cues.markers.size() == 1, "visible nearby item has one E marker")
	await _set_teacher(camera_pos, blue)
	_expect(game.interaction.selected() == "blue_box", "aim selects the blue box")
	_expect(game.interaction._cues.focused and game.interaction._cues.reticle_state == 1, "selected item has brackets and an active reticle")
	_expect(game.interaction.prompt().contains("E Взять") and game.interaction.prompt().contains("м"), "pickup prompt includes action and distance")
	await _set_teacher(Vector3(0.0, 0.04, 5.25), blue)
	_expect(game.interaction._cues.markers.is_empty() and not game.interaction._cues.focused, "distant item has no available marker")
	_expect(game.interaction.prompt().contains("Подойдите ближе"), "distant selected item asks to come closer")
	await _set_teacher(camera_pos, blue + Vector3(0.55, 0.0, 0.0))
	var blocker := StaticBody3D.new()
	blocker.collision_layer = 1
	blocker.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.45, 0.45, 0.45)
	shape.shape = box
	blocker.add_child(shape)
	game.world.add_child(blocker)
	blocker.global_position = game.player.camera.global_position.lerp(blue, 0.55)
	await _advance(3)
	game.interaction.tick(0.016, true)
	_expect(game.interaction._visible_item_hit("blue_box").is_empty(), "blocking geometry obstructs visibility")
	_expect(game.interaction._cues.markers.is_empty(), "no E marker through an obstacle")
	blocker.queue_free()
	await _advance(3)
	game.world.items["blue_box"]["holder"] = "leo"
	game.interaction.tick(0.016, true)
	_expect(game.interaction._cues.markers.is_empty(), "item held by a pupil has no marker")
	game.world.items["blue_box"]["holder"] = ""
	game.world.items["cube"]["holder"] = "teacher"
	game.interaction.tick(0.016, true)
	_expect(game.interaction._cues.markers.is_empty() and not game.interaction._cues.focused, "carrying an item hides item cues")
	game.interaction.set_showing(true)
	game.interaction.tick(0.016, true)
	_expect(game.interaction._cues.markers.is_empty() and game.interaction._cues.reticle_state == 0, "showing the item stays free of cues")
	game.interaction.set_showing(false)
	game.world.items["cube"]["holder"] = "qa"
	game.slides.set_active(true)
	game.interaction.tick(0.016, true)
	_expect(game.interaction._cues.markers.is_empty() and game.interaction._cues.reticle_state == 0, "presentation hides nearby unfocused cues")
	await _set_teacher(camera_pos, blue)
	_expect(game.interaction._cues.focused and game.interaction._cues.reticle_state == 1 and game.interaction._cues.markers.size() == 1, "presentation preserves focused object cues")
	game.slides.set_active(false)
	await _set_teacher(camera_pos, game.player.camera.global_position + game.player.camera.global_basis.z * 3.0)
	game.interaction.tick(0.016, true)
	_expect(game.interaction._cues.markers.is_empty(), "item behind the camera has no marker")
	var leo: Vector3 = game.students.actors["leo"].occupancy_position() + Vector3.UP * 1.12
	await _set_teacher(leo + Vector3(0.6, -1.12, 1.2), leo)
	_expect(game.interaction.selected() == "leo", "real camera ray selects the seated pupil")
	game.session.active_student = "leo"
	game.interaction.hit = {"id": "max", "position": game.player.camera.global_position + Vector3(0, 0, -1)}
	var other_prompt: String = game.interaction.prompt()
	_expect(other_prompt.contains("Макс") and other_prompt.contains("E выбрать ученика") and not other_prompt.contains("Q"), "other pupil offers E selection, not a misleading Q")
	_expect(game.interaction.interact() == "max", "E returns the aimed pupil for selection")
	game.session.active_student = "max"
	_expect(game.interaction.prompt().contains("выбран") and game.interaction.prompt().contains("Q попросить ученика задать вопрос"), "selected pupil offers the ordinary Q action")
	game.slides.set_active(true)
	_expect(game.interaction.prompt().contains("Q вопрос по слайду"), "selected pupil offers the slide question during presentation")
	game.slides.set_active(false)
	game.session.active_student = "leo"
	game.world.items["blue_box"]["holder"] = "teacher"
	_expect(game.interaction.interact().is_empty(), "handing an item to another pupil does not select them")
	_expect(game.session.active_student == "leo", "handing over does not change active pupil")
	game._shutdown_voice()
	print("RESULT failures=", failures.size())
	quit(0 if failures.is_empty() else 1)
