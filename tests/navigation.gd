extends SceneTree

const WORLD = preload("res://scripts/world.gd")
const STUDENTS = preload("res://scripts/students.gd")
const CHEST_FRONT := Vector3(0.0, 0.22, 0.125)
const MIN_CARRY_CLEARANCE := 0.010
const PICKUP_SETTLE_TIME := 0.30
const MIN_WALK_SPEED := 0.35
const MIN_TURN_SPEED := 0.60
const TABLE_PENETRATION_TOLERANCE := 0.008
const HEAD_SAMPLE_CELL := 0.018
const HEAD_REVIEW_RANGE := 0.080
const HEAD_PENETRATION_TOLERANCE := 0.004
const BOX_FACES := [
	[0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1],
	[2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3],
]

var outcomes: Array[Dictionary] = []
var manager: Node3D
var world: Node3D
var teacher: Node3D
var _carry_frames := {"pickup": 0, "walk": 0, "turn": 0, "place": 0}
var _carry_clearance := {"walk": INF, "turn": INF}
var _table_frames := {"pickup": 0, "approach": 0, "place": 0}
var _table_clearance := {"pickup": INF, "approach": INF, "place": INF}
var _head_points := PackedVector3Array()
var _head_bounds := AABB()
var _head_frames := {"pickup": 0, "carry": 0, "place": 0}
var _head_clearance := {"pickup": HEAD_REVIEW_RANGE, "carry": HEAD_REVIEW_RANGE, "place": HEAD_REVIEW_RANGE}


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
	var head := manager.actors["leo"].find_child("Head", true, false) as Node3D
	if not _prepare_head_samples(head):
		_bad("missing real Leo head geometry for placement checks")
		return

	var red_before: Vector3 = world.target_position("red_box")
	if not await _box_on_teacher_desk("default placement", "desk_1"):
		return
	if red_before.distance_to(world.target_position("red_box")) > 0.001:
		_bad("red box moved")
		return

	var placement: Vector3 = world.place_position("desk_2", "blue_box")
	print("right bench placement ", placement)
	world.release_item("blue_box", placement)
	if not await _box_on_teacher_desk("moved to right bench", "desk_2"):
		return
	if not _verify_carry_clearance():
		return
	if not _verify_table_clearance():
		return
	if not _verify_head_clearance():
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
		for item in world.describe_items():
			if item.id == "blue_box" and item.surface != corner:
				_bad("wrong location for a follow-up about " + corner)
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
	manager.execute("max", [{"verb": "take", "object": "blue_box"}, {"verb": "give", "object": "blue_box", "target": "teacher"}])
	result = await _result("max")
	if not result.get("ok", false) or world.held_by("teacher") != "blue_box":
		_bad("Max give to teacher %s" % result)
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

	manager.set_hand("max", true)
	await _frames(55)
	var raised_arm := manager.actors["max"].find_child("ArmR", true, false) as Node3D
	if raised_arm == null or raised_arm.rotation.x > -2.0:
		_bad("Max arm animation")
		return
	manager.set_hand("max", false)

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

	print("PASS: default + moved blue box, both corners, red stays, teacher reservation, Max handoff, sit/stand, raise, cancellation, and two moving pupils.")
	quit(0)


func _box_on_teacher_desk(label: String, source: String) -> bool:
	var destination: Vector3 = world.place_position("teacher_desk", "blue_box")
	var leo: Node3D = manager.actors["leo"]
	var chest := leo.find_child("Body", true, false) as Node3D
	var head := leo.find_child("Head", true, false) as Node3D
	if chest == null:
		_bad("missing Leo torso for the carry clearance check")
		return false
	var box: Node3D = world.items["blue_box"]["node"]
	var half_size: Vector3 = world.items["blue_box"]["size"] * 0.5
	var box_bounds := AABB(Vector3(-half_size.x, 0.0, -half_size.z), half_size * 2.0)
	var source_table: AABB = world.box_for(source)
	var teacher_table: AABB = world.box_for("teacher_desk")
	if not source_table.has_volume() or not teacher_table.has_volume():
		_bad("missing classroom table geometry for %s" % label)
		return false
	var step_time := 1.0 / Engine.physics_ticks_per_second
	manager.execute("leo", [
		{"verb": "take", "object": "blue_box"},
		{"verb": "place", "object": "blue_box", "target": "teacher_desk"},
	])
	var traveled: float = 0.0
	var max_step: float = 0.0
	var at := leo.global_position
	var yaw := leo.rotation.y
	var hold_time := 0.0
	var carried := false
	for _frame in 3200:
		await physics_frame
		var point := leo.global_position
		if _against_furniture(point):
			_bad("%s crossed furniture at %s" % [label, point])
			return false
		var gap := point.distance_to(at)
		traveled += gap
		max_step = maxf(max_step, gap)
		var holding: bool = world.held_by("leo") == "blue_box"
		var placing: bool = manager._placements.has("leo")
		if holding:
			carried = true
			hold_time += step_time
			var turn_speed := absf(angle_difference(yaw, leo.rotation.y)) / step_time
			_sample_carry(leo, chest, box, half_size, hold_time, gap / step_time, turn_speed)
			var pose := box.global_transform
			if hold_time < PICKUP_SETTLE_TIME:
				_sample_table("pickup", pose, box_bounds, source_table)
			var table_phase := "place" if placing else "approach"
			_sample_table(table_phase, pose, box_bounds, teacher_table)
		var head_phase := "pickup"
		if carried and hold_time >= PICKUP_SETTLE_TIME:
			head_phase = "place" if not holding or placing or leo._reach_target > 0.0 else "carry"
		_sample_head(head_phase, head.global_transform, box.global_transform, box_bounds)
		at = point
		yaw = leo.rotation.y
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


func _sample_carry(leo: Node3D, chest: Node3D, box: Node3D, half_size: Vector3,
		hold_time: float, speed: float, turn_speed: float) -> void:
	if hold_time < PICKUP_SETTLE_TIME:
		_carry_frames["pickup"] += 1
		return
	if leo._reach_target > 0.0 or manager._placements.has("leo"):
		_carry_frames["place"] += 1
		return
	if not leo.is_walking():
		return
	var phase := "turn" if turn_speed >= MIN_TURN_SPEED else "walk"
	if phase == "walk" and speed < MIN_WALK_SPEED:
		return
	var forward := Vector3(chest.global_basis.z.x, 0.0, chest.global_basis.z.z).normalized()
	var pose := box.global_transform
	var center := pose * Vector3(0.0, half_size.y, 0.0)
	# Project every box axis onto the torso's heading to measure its rearmost edge during a turn.
	var projected_half_depth := (pose.basis.transposed() * forward).abs().dot(half_size)
	var gap := forward.dot(center - chest.to_global(CHEST_FRONT)) - projected_half_depth
	_carry_frames[phase] += 1
	_carry_clearance[phase] = minf(_carry_clearance[phase], gap)


func _verify_carry_clearance() -> bool:
	print("carrying clearance from hoodie: walk %.3f m (%d frames); turns %.3f m (%d frames); pickup %d, place %d" % [
		_carry_clearance["walk"], _carry_frames["walk"], _carry_clearance["turn"], _carry_frames["turn"],
		_carry_frames["pickup"], _carry_frames["place"],
	])
	if _carry_frames["walk"] < 30 or _carry_frames["turn"] < 8 or _carry_frames["pickup"] == 0 or _carry_frames["place"] == 0:
		_bad("carry sampling missed a movement phase")
		return false
	if _carry_clearance["walk"] < MIN_CARRY_CLEARANCE or _carry_clearance["turn"] < MIN_CARRY_CLEARANCE:
		_bad("blue box needs at least %.3f m of clearance ahead of Leo's hoodie while walking and turning" % MIN_CARRY_CLEARANCE)
		return false
	return true


func _sample_table(phase: String, pose: Transform3D, box_bounds: AABB, table: AABB) -> void:
	var broad := pose * box_bounds
	if broad.end.x <= table.position.x or broad.position.x >= table.end.x \
			or broad.end.z <= table.position.z or broad.position.z >= table.end.z:
		return
	var vertices := PackedVector3Array()
	for index in 8:
		vertices.append(pose * box_bounds.get_endpoint(index))
	# Clip the oriented faces to the table footprint so a low corner outside the table never counts.
	var edges := [Plane(Vector3.LEFT, -table.position.x), Plane(Vector3.RIGHT, table.end.x),
		Plane(Vector3.FORWARD, -table.position.z), Plane(Vector3.BACK, table.end.z)]
	var lowest := INF
	for face: Array in BOX_FACES:
		var polygon := PackedVector3Array()
		for vertex: int in face:
			polygon.append(vertices[vertex])
		for edge: Plane in edges:
			polygon = Geometry3D.clip_polygon(polygon, edge)
			if polygon.is_empty():
				break
		for point: Vector3 in polygon:
			lowest = minf(lowest, point.y)
	if not is_finite(lowest):
		return
	_table_frames[phase] += 1
	_table_clearance[phase] = minf(_table_clearance[phase], lowest - table.end.y)


func _verify_table_clearance() -> bool:
	print("vertical clearance over table: pickup %.3f m (%d frames); approach %.3f m (%d frames); place %.3f m (%d frames)" % [
		_table_clearance["pickup"], _table_frames["pickup"], _table_clearance["approach"], _table_frames["approach"],
		_table_clearance["place"], _table_frames["place"],
	])
	for phase: String in _table_frames:
		if _table_frames[phase] < 2:
			_bad("table clearance sampling missed %s" % phase)
			return false
		if _table_clearance[phase] < -TABLE_PENETRATION_TOLERANCE:
			_bad("blue box penetrated the tabletop by more than %.3f m during %s" % [TABLE_PENETRATION_TOLERANCE, phase])
			return false
	return true


func _prepare_head_samples(head: Node3D) -> bool:
	if head == null:
		return false
	var to_head := head.global_transform.affine_inverse()
	var occupied := {}
	# Cache real shell vertices once. The eye and mouth controls are children of the shell, so their motion is not sampled.
	for child: Node in head.get_children():
		var part := child as MeshInstance3D
		if part == null or part.mesh == null:
			continue
		var into_head := to_head * part.global_transform
		for surface in part.mesh.get_surface_count():
			var vertices: PackedVector3Array = part.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
			for vertex: Vector3 in vertices:
				var point := into_head * vertex
				if point.y < 0.020:
					continue # Neck below the visible face.
				var cell := Vector3i((point / HEAD_SAMPLE_CELL).floor())
				if occupied.has(cell):
					continue
				occupied[cell] = true
				_head_bounds = AABB(point, Vector3.ZERO) if _head_points.is_empty() else _head_bounds.expand(point)
				_head_points.append(point)
	return _head_points.size() >= 30


func _sample_head(phase: String, head_pose: Transform3D, box_pose: Transform3D, box_bounds: AABB) -> void:
	_head_frames[phase] += 1
	var head_to_box := box_pose.affine_inverse() * head_pose
	if not box_bounds.grow(HEAD_REVIEW_RANGE).intersects(head_to_box * _head_bounds):
		return
	var half_size := box_bounds.size * 0.5
	var center := box_bounds.get_center()
	var nearest: float = _head_clearance[phase]
	for point: Vector3 in _head_points:
		var gap := (head_to_box * point - center).abs() - half_size
		var farthest_axis := maxf(gap.x, maxf(gap.y, gap.z))
		# Inside points are negative by their depth to the nearest box face.
		var distance := farthest_axis if farthest_axis <= 0.0 else gap.max(Vector3.ZERO).length()
		nearest = minf(nearest, distance)
	_head_clearance[phase] = nearest


func _verify_head_clearance() -> bool:
	print("head clearance within 80 mm of box (%d shell samples): pickup %.3f m (%d frames); carry %.3f m (%d frames); place %.3f m (%d frames)" % [
		_head_points.size(), _head_clearance["pickup"], _head_frames["pickup"], _head_clearance["carry"], _head_frames["carry"],
		_head_clearance["place"], _head_frames["place"],
	])
	for phase: String in _head_frames:
		if _head_frames[phase] < 2:
			_bad("face clearance sampling missed %s" % phase)
			return false
		if _head_clearance[phase] < -HEAD_PENETRATION_TOLERANCE:
			_bad("Leo's head penetrated the blue box by more than %.3f m during %s" % [HEAD_PENETRATION_TOLERANCE, phase])
			return false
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
	var max_pupil: Node3D = manager.actors["max"]
	# Stage two independent orders from opposite ends of the aisle.
	leo.position = Vector3(0.04, 0.0065, -1.38)
	max_pupil.position = Vector3(0.04, 0.0065, 1.50)
	world._targets["qa_aisle_front"] = Vector3(0.04, 0.0065, -1.80)
	world._targets["qa_aisle_rear"] = Vector3(0.04, 0.0065, 3.80)
	await physics_frame
	manager.execute("leo", [{"verb": "move", "target": "qa_aisle_rear"}])
	manager.execute("max", [{"verb": "move", "target": "qa_aisle_front"}])
	var nearest: float = INF
	for _frame in 2100:
		await physics_frame
		nearest = minf(nearest, leo.global_position.distance_to(max_pupil.global_position))
		if outcomes.size() == 2:
			break
	var leo_result := _consume("leo")
	var max_result := _consume("max")
	if not leo_result.get("ok", false) or not max_result.get("ok", false) or nearest < 0.412 or nearest > 1.30:
		_bad("simultaneous movement: Leo %s, Max %s; closest %.3f m" % [leo_result, max_result, nearest])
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
