extends SceneTree

# The real imported meshes, a camera and the table; no classroom, voice or profile.
const Table := preload("res://scripts/robot_table.gd")
const Run := preload("res://scripts/robot_run.gd")
const IDS := ["right_wheel", "sensor", "battery", "left_wheel"]

var _table := Table.new()
var _run := Run.new()
var _parts := _table.parts
var _camera := Camera3D.new()
var _events: Array = []
var _failures := 0
var _checks := 0


func _initialize() -> void:
	_run_checks.call_deferred()


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		printerr("FAIL ", label)


func _run_checks() -> void:
	var viewport := SubViewport.new()
	root.add_child(viewport)
	viewport.add_child(_table)
	_table.build(Vector3(-1.9, .81, 5.2))
	_table.add_child(_camera)
	_camera.near = .035
	_camera.make_current()
	_run.choose("left")
	_run.toggle_power()
	_table.refresh(_run, 1.0, false)
	_parts.settled.connect(func(id: String, install: bool) -> void: _events.append([id, install]))
	var before := _run.facts()
	var poses := [_table.rover.transform, _table._head.transform, _table._left.transform, _table._right.transform]
	_check(not _parts.move_part("sensor", true), "closed assembly ignores requests")
	for size: Vector2i in [Vector2i(1280, 720), Vector2i(1024, 768), Vector2i(1920, 1080), Vector2i(1920, 810)]:
		viewport.size = size
		await process_frame
		_picking(size)
	_exercise()
	_parts.close()
	_check(_run.facts() == before and not _parts.busy(), "no changes to the route or power")
	_check(_table._console.visible and _table._shade.visible and not _parts.visible
		and not _parts._nodes.battery.visible and _table._reflect.material_override == _table._lamp,
		"the course, light and original shadows return")
	_check(poses == [_table.rover.transform, _table._head.transform, _table._left.transform, _table._right.transform],
		"the same rover is restored, including its head tilt")
	_run.press()
	_run.advance(.2)
	_table.refresh(_run, .2, true)
	_check(_table._right.rotation.x < 0 and _table.rover.position.z < .175, "wheels roll again after assembly")
	print("QA_RESULT failures=%d checks=%d" % [_failures, _checks])
	quit(1 if _failures else 0)


func _centre(id: String) -> Vector2:
	var node: Node3D = _parts._nodes[id]
	var point := Vector3.ZERO if id == "battery" else (node as MeshInstance3D).get_aabb().get_center()
	return _camera.unproject_position(node.to_global(point))


func _picking(size: Vector2i) -> void:
	var side := clampf(size.x * .198, 208, 248) + 20
	_parts.frame_camera(_camera, side / size.y)
	_parts.open([])
	var rack := {}
	for id: String in IDS:
		rack[id] = _centre(id)
	_check(rack.right_wheel.x < rack.sensor.x and rack.sensor.x < rack.battery.x
		and rack.battery.x < rack.left_wheel.x, "1 to 4, sides relative to robot at %s" % size)
	for mask in 16:
		var installed: Array[String] = []
		for i in IDS.size():
			if mask & (1 << i):
				installed.append(IDS[i])
		_parts.open(installed)
		for id: String in IDS:
			var point := _centre(id)
			var label := "%s, subset %d at %s" % [id, mask, size]
			_check(point.x > side and point.x < size.x and point.y > 66 and point.y < size.y - 60,
				"clear of UI " + label)
			_check(_parts.hit(_camera, point.round()) == id, "pickable " + label)
			if id in installed:
				_check(_parts.hit(_camera, rack[id]) == "", "empty pocket is inert " + label)
	_check(_parts.hit(_camera, Vector2.ZERO) == "", "empty mat is inert")


func _exercise() -> void:
	_parts.open([])
	_check(not _parts.move_part("motor", true) and not _parts.move_part("sensor", false), "invalid moves")
	for id: String in ["sensor", "left_wheel", "battery", "right_wheel"]:
		var part: Node3D = _parts._nodes[id]
		var start := part.transform
		var clicks := _events.size()
		_parts.highlight(id)
		_check(_parts._station._previews[id].visible, "visible destination " + id)
		_check(_parts.move_part(id, true) and not _parts.move_part(id, true), "one motion at a time " + id)
		_table.refresh(_run, _parts.DURATION * .5, true)
		var middle := part.transform
		_check(_parts.busy() and not _parts.installed(id) and _events.size() == clicks
			and middle.origin.y > start.origin.y and _parts.hit(_camera, _centre(id)) == "", "lift " + id)
		_table.refresh(_run, .8, true)
		_check(_parts.installed(id) and not _parts.busy() and _events.size() == clicks + 1
			and _events.back() == [id, true] and part.transform == _parts._targets[id], "lock " + id)
		_check(not _parts.move_part(id, true) and _parts.move_part(id, false), "detach " + id)
		for step in 19:
			_table.refresh(_run, _parts.DURATION / 38.0, false)
		_check(part.transform.is_equal_approx(middle) and _parts.installed(id), "same reverse path " + id)
		_table.refresh(_run, 1.0, false)
		_check(part.transform.is_equal_approx(start) and not _parts.installed(id)
			and _events.size() == clicks + 2 and _events.back() == [id, false], "return to tray " + id)
		_parts.move_part(id, true)
		_table.refresh(_run, 1.0, true)
	var count := _events.size()
	_parts.move_part("battery", false)
	_table.refresh(_run, .25, true)
	_parts.close()
	_parts.open(["sensor", "battery"])
	_table.refresh(_run, 2.0, false)
	_check(_events.size() == count and _parts.installed("battery") and _parts.installed("sensor")
		and not _parts.installed("left_wheel") and not _parts.busy(), "reopen without a stale completion")
