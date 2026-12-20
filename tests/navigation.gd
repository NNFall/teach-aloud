extends SceneTree

const WORLD = preload("res://scripts/world.gd")
const STUDENTS = preload("res://scripts/students.gd")

var outcomes: Array[Dictionary] = []
var manager: Node3D
var world: Node3D
var teacher: Node3D


func _initialize() -> void:
	call_deferred("_test")


func _test() -> void:
	create_timer(150.0).timeout.connect(func(): _bad("navigation test timed out"))
	world = WORLD.new()
	root.add_child(world)
	if not world.setup():
		_bad("world setup")
		return
	teacher = Node3D.new()
	root.add_child(teacher)
	teacher.position = Vector3(0.35, 0.01, 4.7)
	world.teacher = teacher
	manager = STUDENTS.new()
	root.add_child(manager)
	manager.setup(world, teacher)
	world.pupils = manager.actors
	manager.finished.connect(_record)
	await physics_frame
	for actor in manager.actors.values():
		for pivot: String in ["Head", "GripL", "GripR", "KneeL", "KneeR"]:
			if actor.find_child(pivot, true, false) == null:
				_bad("missing imported pivot %s" % pivot)
				return

	var red_before: Vector3 = world.target_position("red_box")
	if not await _box_on_teacher_desk("default placement"):
		return
	if red_before.distance_to(world.target_position("red_box")) > 0.001:
		_bad("red box moved")
		return

	var placement: Vector3 = world.place_position("desk_2", "blue_box")
	print("right bench placement ", placement)
	world.release_item("blue_box", placement)
	if not await _box_on_teacher_desk("moved to right bench"):
		return

	for corner: String in ["corner_1", "corner_2"]:
		var drop: Vector3 = world.place_position(corner, "blue_box")
		manager.execute("leo", [
			{"verb": "take", "object": "blue_box"},
			{"verb": "place", "object": "blue_box", "target": corner},
		])
		var delivery := await _result("leo")
		if not delivery.get("ok", false) or world.target_position("blue_box").distance_to(drop) > 0.003:
			_bad("carry to %s: %s desired %s" % [corner, delivery, drop])
			return
		print("blue box placed at %s: %s" % [corner, drop])

	world.release_item("blue_box", Vector3(-2.87, 0.005, 4.25))
	manager.execute("leo", [{"verb": "take", "object": "blue_box"}])
	var leo = manager.actors["leo"]
	for _index in 1200:
		await physics_frame
		if leo._reach_target > 0.0:
			break
	if not manager.is_busy("leo") or leo._reach_target <= 0.0:
		_bad("Leo never reached for the box")
		return
	if not world.claim("blue_box", "teacher"):
		_bad("teacher could not acquire blue box during walk")
		return
	var result := await _result("leo")
	if result.get("ok", true) or result.get("message", "") != "You have it." or world.held_by("teacher") != "blue_box":
		_bad("racing teacher ownership %s" % result)
		return

	world.release_item("blue_box", Vector3(-2.87, 0.005, 4.25))
	manager.execute("mia", [{"verb": "take", "object": "blue_box"}, {"verb": "give", "object": "blue_box", "target": "teacher"}])
	result = await _result("mia")
	if not result.get("ok", false) or world.held_by("teacher") != "blue_box":
		_bad("Mia give to teacher %s" % result)
		return

	manager.execute("leo", [{"verb": "sit"}])
	result = await _result("leo")
	if not result.get("ok", false) or not manager.actors["leo"].is_seated():
		_bad("Leo sit %s" % result)
		return
	manager.execute("leo", [{"verb": "stand"}])
	result = await _result("leo")
	if not result.get("ok", false) or not manager.actors["leo"].is_standing():
		_bad("Leo stand %s" % result)
		return

	manager.set_hand("mia", true)
	await _frames(55)
	var raised_arm := manager.actors["mia"].find_child("ArmR", true, false) as Node3D
	if raised_arm == null or raised_arm.rotation.x > -2.0:
		_bad("Mia arm animation")
		return
	manager.set_hand("mia", false)

	manager.execute("leo", [{"verb": "move", "target": "corner_2"}])
	await _frames(16)
	manager.execute("leo", [{"verb": "stop"}])
	result = await _result("leo")
	if not result.get("ok", false) or result.get("message", "") != "I stopped." or manager.is_busy("leo"):
		_bad("stop queue %s" % result)
		return
	await _frames(45)
	if not outcomes.is_empty():
		_bad("canceled queue emitted a second result")
		return

	if not await _test_passing():
		return

	print("PASS: default + moved blue box, both corners, red stays, teacher reservation, Mia handoff, sit/stand, raise, cancellation, and two moving pupils.")
	quit(0)


func _box_on_teacher_desk(label: String) -> bool:
	var destination: Vector3 = world.place_position("teacher_desk", "blue_box")
	manager.execute("leo", [
		{"verb": "take", "object": "blue_box"},
		{"verb": "place", "object": "blue_box", "target": "teacher_desk"},
	])
	var traveled: float = 0.0
	var max_step: float = 0.0
	var at: Vector3 = manager.actors["leo"].global_position
	var carried := false
	for _frame in 3200:
		await physics_frame
		var point: Vector3 = manager.actors["leo"].global_position
		if _against_furniture(point):
			_bad("%s crossed furniture at %s" % [label, point])
			return false
		var gap := point.distance_to(at)
		traveled += gap
		max_step = maxf(max_step, gap)
		at = point
		carried = carried or world.held_by("leo") == "blue_box"
		if not outcomes.is_empty():
			break
	var result := _consume("leo")
	if not result.get("ok", false):
		_bad("%s result: %s (%s)" % [label, result, manager.get_state()])
		return false
	if not carried or max_step > 0.05 or traveled < 2.0:
		_bad("%s walk %.2f step %.3f carried %s" % [label, traveled, max_step, carried])
		return false
	if not world.held_by("leo").is_empty() or world.target_position("blue_box").distance_to(destination) > 0.003:
		_bad("%s release position" % label)
		return false
	print("%s: walked %.2f m; max frame step %.4f m; blue box on teacher's desk at %s" % [label, traveled, max_step, destination])
	return true


func _against_furniture(point: Vector3) -> bool:
	for item: Dictionary in world.layout["colliders"]:
		var id: String = item["id"]
		if not id.begins_with("desk") and not id.begins_with("chair") and id not in ["teacher_desk", "teacher_chair"]:
			continue
		var center: Vector3 = world.read_vector(item["pos"])
		var size: Vector3 = world.read_vector(item["size"])
		var x := maxf(absf(point.x - center.x) - size.x * 0.5, 0.0)
		var z := maxf(absf(point.z - center.z) - size.z * 0.5, 0.0)
		if Vector2(x, z).length_squared() < 0.198 * 0.198:
			return true
	return false


func _test_passing() -> bool:
	var leo: Node3D = manager.actors["leo"]
	var mia: Node3D = manager.actors["mia"]
	# Stage two independent orders from opposite ends of the aisle.
	leo.position = Vector3(0.04, 0.0065, -1.38)
	mia.position = Vector3(0.04, 0.0065, 1.50)
	world._targets["qa_aisle_front"] = Vector3(0.04, 0.0065, -1.80)
	world._targets["qa_aisle_rear"] = Vector3(0.04, 0.0065, 3.80)
	await physics_frame
	manager.execute("leo", [{"verb": "move", "target": "qa_aisle_rear"}])
	manager.execute("mia", [{"verb": "move", "target": "qa_aisle_front"}])
	var nearest: float = INF
	for _frame in 2100:
		await physics_frame
		nearest = minf(nearest, leo.global_position.distance_to(mia.global_position))
		if outcomes.size() == 2:
			break
	var leo_result := _consume("leo")
	var mia_result := _consume("mia")
	if not leo_result.get("ok", false) or not mia_result.get("ok", false) or nearest < 0.412 or nearest > 1.30:
		_bad("simultaneous movement: Leo %s, Mia %s; closest %.3f m" % [leo_result, mia_result, nearest])
		return false
	print("independent routes: closest pupil separation %.3f m" % nearest)
	return true


func _record(actor: String, ok: bool, message: String) -> void:
	outcomes.append({"actor": actor, "ok": ok, "message": message})


func _result(actor: String) -> Dictionary:
	for _index in 3400:
		if not outcomes.is_empty():
			break
		await physics_frame
	return _consume(actor)


func _consume(actor: String) -> Dictionary:
	for index in outcomes.size():
		if outcomes[index]["actor"] == actor:
			var item: Dictionary = outcomes[index]
			outcomes.remove_at(index)
			return item
	return {}


func _frames(count: int) -> void:
	for _index in count:
		await physics_frame


func _bad(message: String) -> void:
	printerr("FAIL: %s" % message)
	quit(1)
