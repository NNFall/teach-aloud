extends SceneTree

# Godot --headless --audio-driver Dummy --path game --script ../tests/workstations.gd -- --no-service
var game
var desks
var checks := 0
var failures := 0


func _initialize() -> void:
	if DisplayServer.get_name() != "headless" or "--no-service" not in OS.get_cmdline_user_args():
		printerr("Workstation tests require --headless and --no-service.")
		quit(3)
		return
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)


func _frames() -> void:
	await process_frame
	await process_frame


func _run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	game._in_focus = true
	game.classroom_audio.set_enabled(false)
	desks = game.workstations
	await _frames()
	_check(desks.find_children("*", "CollisionObject3D", true, false).is_empty() and
		desks.find_children("*", "SubViewport", true, false).is_empty(), "visuals only, no picking or extra camera")
	for i in range(1, 6):
		var screen = desks.get_node("Tablet%d/Screen" % i)
		var monitor = desks.get_node("Monitor%d" % i)
		_check(screen.material_override.albedo_texture != null and monitor.material_override.albedo_texture != null,
			"both displays at desk %d are populated" % i)
		_check(screen.global_basis.z.y > .27 and monitor.global_basis.z == Vector3.BACK,
			"tilted tablet and vertical monitor face the chairs at desk %d" % i)
	var shared = desks.get_node("Tablet3/Screen").material_override.albedo_texture
	_check(shared == desks.get_node("Tablet4/Screen").material_override.albedo_texture, "pupils share the diagram")
	_check_marker(Vector2(320, 306), 0.0, "start")
	await _routes()
	await _assembly()
	_check(shared == desks.get_node("Tablet3/Screen").material_override.albedo_texture, "same texture after all updates")
	game._shutdown_voice()
	print("QA_RESULT failures=%d checks=%d" % [failures, checks])
	quit(1 if failures else 0)


func _check_marker(expected: Vector2, yaw: float, phase: String) -> void:
	for i in [3, 4]:
		var marker: MeshInstance3D = desks.get_node("Tablet%d/Rover" % i)
		var size: Vector2 = desks.get_node("Tablet%d/Screen" % i).mesh.size
		var point := (Vector2(marker.position.x, -marker.position.y) / size + Vector2(.5, .5)) * Vector2(640, 360)
		_check(marker.visible and point.distance_to(expected) < 1 and is_equal_approx(marker.rotation.z, yaw),
			"tablet %d: rover pose at %s" % [i, phase])


func _routes() -> void:
	var run = game.robot_demo.run
	var targets := {"left": Vector2(125, 218), "straight": Vector2(320, 127), "right": Vector2(515, 218)}
	run.toggle_power()
	for route: String in targets:
		run.choose(route)
		run.press()
		if route != "straight":
			run.advance(1.59)
			await _frames()
			_check_marker(Vector2(320, 218), run.yaw, "junction")
		run.advance(10)
		await _frames()
		var angle := 0.0 if route == "straight" else (PI / 2 if route == "left" else -PI / 2)
		_check_marker(targets[route], angle, route)
		run.reset()
	run.toggle_power()


func _assembly() -> void:
	game._open_assembly()
	var assembly = game.robot_demo.assembly
	await _frames()
	_check(assembly.active and not desks.get_node("Tablet3/Rover").visible, "assembly replaces the map")
	var idle := {}
	for i in [3, 4]:
		idle[i] = desks.get_node("Tablet%d/Link" % i).material_override
	for action in [["right_wheel", "leo"], ["sensor", "max"], ["battery", ""]]:
		var id: String = action[0]
		var actor: String = action[1]
		_check(assembly.act(id, true, actor), "begin fitting " + id)
		await _frames()
		for i in [3, 4]:
			var front = desks.get_node("Tablet%d/Link" % i).material_override
			var back = desks.get_node("Tablet%d/Nameplate" % i).material_override
			var driving := actor == ("leo" if i == 3 else "max")
			_check(front == back and (front != idle[i]) == driving, "driver on both faces for " + id)
		_check(id == desks._last_pointed and id not in desks._last_fitted, "pointing precedes fitting " + id)
		game.robot_demo.table.parts.advance(1.0)
		await _frames()
		_check(id in desks._last_fitted, "settled part shown on tablet: " + id)
	assembly.close()
	await _frames()
	_check_marker(Vector2(320, 306), 0.0, "back to track")
