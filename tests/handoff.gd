extends SceneTree

# Real room, imported pupil skeletons and the same physics loop as the game.
# No speech service or user profile is needed.
const WORLD = preload("res://scripts/world.gd")
const STUDENTS = preload("res://scripts/students.gd")
const SPAWN := Vector3(0.0, 0.01, 4.75)
const TIMEOUT := 3200

var room: Node3D
var world: Node3D
var students: Node3D
var teacher: Node3D
var results: Array[Dictionary] = []
var transfers: Array[Dictionary] = []
var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if "--no-service" not in OS.get_cmdline_user_args():
		quit(2)
		return
	await _classroom()
	var red: Transform3D = world.items.red_box.node.global_transform
	await _relay("leo", "max", "blue_box", true)
	_check(world.items.red_box.node.global_transform.is_equal_approx(red), "the red box never moved")
	var leo: Vector3 = students.actors.leo.global_position
	var peer: Vector3 = students.actors.max.global_position
	var teacher_view := teacher.global_position.direction_to(leo.lerp(peer, 0.5))
	_check(absf(teacher_view.dot(leo.direction_to(peer))) < 0.42, "teacher can see both pupils from the starting position")
	await _relay("max", "leo", "blue_box")
	var placed := await _job("leo", [{"verb": "place", "object": "blue_box", "target": "teacher_desk"}])
	_check(placed.ok and world.held_by("leo").is_empty() and world._surface_at(world.target_position("blue_box")) == "teacher_desk",
		"the final holder can place the same box on the teacher's desk")
	await _classroom()
	await _relay("max", "leo", "red_box", true, true)
	await _classroom()
	var moved := await _job("leo", [{"verb": "move", "target": "corner_1"}])
	_check(moved.ok, "the receiver moved away from their chair")
	await _relay("max", "leo", "cube")
	await _narrow_routes()
	await _make_room()
	await _blocked_orders()
	await _stop_during_offer()
	await _interruption()
	await _missed_catch()
	_check(results.is_empty() and students._handoffs.is_empty() and not students.is_busy("leo") and not students.is_busy("max"),
		"no stale completions or reservations remain")
	print("HANDOFF: %d checks, %d failed" % [checks, failures])
	quit(1 if failures else 0)


func _classroom() -> void:
	if room != null:
		_check(results.is_empty() and students._handoffs.is_empty(), "previous jobs finished once")
		room.free()
		transfers.clear()
		results.clear()
	room = Node3D.new()
	root.add_child(room)
	world = WORLD.new()
	room.add_child(world)
	if not world.setup():
		quit(2)
		return
	teacher = Node3D.new()
	room.add_child(teacher)
	teacher.position = SPAWN
	world.teacher = teacher
	students = STUDENTS.new()
	room.add_child(students)
	students.setup(world, teacher)
	world.pupils = students.actors
	students.finished.connect(_record)
	students.handed_over.connect(_transferred)
	await physics_frame


func _relay(sender: String, receiver: String, id: String, take := false, turn := false) -> void:
	var giver = students.actors[sender]
	var peer = students.actors[receiver]
	var model: Node3D = world.items[id].node
	var size: Vector3 = world.items[id].size
	var grips: Array[Node3D] = []
	for pupil in [giver, peer]:
		for side in ["GripL", "GripR"]:
			grips.append(pupil.find_child(side, true, false))
	var actions := []
	if take:
		actions.append({"verb": "take", "object": id})
	if turn:
		actions.append({"verb": "turn", "object": id})
	actions.append({"verb": "give", "object": id, "target": receiver})
	var label := "%s -> %s (%s)" % [sender, receiver, id]
	var before := transfers.size()
	var previous: Transform3D = model.global_transform
	var previous_giver: Vector3 = giver.occupancy_position()
	var previous_peer: Vector3 = peer.occupancy_position()
	var max_person_step := 0.0
	var max_item_step := 0.0
	var max_turn := 0.0
	var both_hands := 0
	var transferred := false
	var continuity := true
	var closest := INF
	var contact_error := INF
	var contact_frames := 0
	students.execute(sender, actions)
	_check(students.is_busy(sender) and students.is_busy(receiver), label + " reserves both participants")
	for frame in TIMEOUT:
		if not students.is_busy(sender):
			break
		await physics_frame
		var here: Vector3 = giver.occupancy_position()
		var there: Vector3 = peer.occupancy_position()
		max_person_step = maxf(max_person_step, maxf(previous_giver.distance_to(here), previous_peer.distance_to(there)))
		closest = minf(closest, here.distance_to(there))
		previous_giver = here
		previous_peer = there
		var holder: String = world.items[id].holder
		var joined: bool = students._handoffs.has(sender) and students._handoffs[sender].sharing
		if transferred and holder != receiver:
			continuity = false
		transferred = transferred or holder == receiver
		if joined or transferred:
			continuity = continuity and holder in [sender, receiver]
			max_item_step = maxf(max_item_step, model.global_position.distance_to(previous.origin))
			max_turn = maxf(max_turn, model.global_basis.get_rotation_quaternion().angle_to(previous.basis.get_rotation_quaternion()))
		if joined:
			contact_frames += 1
			var gap := _grip_gap(grips, model, size)
			contact_error = minf(contact_error, gap)
			if gap < 0.022:
				both_hands += 1
		previous = model.global_transform
	var result := _consume(sender)
	print("%s %s | contact %d/%d frames, best %.4f m, item step %.4f m, yaw %.4f rad, pupil step %.4f m, nearest %.4f m" % [
		label, result, both_hands, contact_frames, contact_error, max_item_step, max_turn, max_person_step, closest])
	_check(result.ok and transferred and world.held_by(receiver) == id and world.held_by(sender).is_empty(),
		label + " changes ownership")
	_check(transfers.size() == before + 1 and transfers.back() == {"sender": sender, "target": receiver, "object": id},
		label + " reports the successful exchange once")
	_check(continuity and world.items[id].node == model and max_item_step < 0.036 and max_turn < 0.09,
		label + " keeps one object and its orientation through contact")
	_check(both_hands >= 6, label + " all four palms meet the same object before release")
	_check(max_person_step < 0.045 and closest >= STUDENTS.PASSING_DISTANCE and giver.is_standing() and peer.is_standing(),
		label + " both children move continuously with safe separation")
	_check(not students.is_busy(receiver) and students._handoffs.is_empty(), label + " leaves hands ready for the next command")


func _grip_gap(grips: Array[Node3D], model: Node3D, size: Vector3) -> float:
	var gap := 0.0
	for grip in grips:
		var relative := model.to_local(grip.global_position) - Vector3.UP * size.y * 0.5
		var outside := relative.abs() - size * 0.5
		var distance := outside.max(Vector3.ZERO).length()
		if distance <= 0.0:
			distance = -maxf(outside.x, maxf(outside.y, outside.z))
		gap = maxf(gap, distance)
	return gap


func _narrow_routes() -> void:
	# Stage only the receiver, then let the actual pickup and navigation run.
	# At the window the ideal meeting point falls halfway between grid cells.
	# At desk four a turn beside the corner lies within passing lookahead.
	for example in [
		{"at": Vector2(-3.97, -0.06), "id": "blue_box"},
		{"at": Vector2(1.91, -0.48), "id": "wheel"},
	]:
		await _classroom()
		var peer = students.actors.max
		peer.set_seated(false, Vector3.ZERO, true)
		peer.global_position = Vector3(example.at.x, peer.global_position.y, example.at.y)
		await physics_frame
		await _relay("leo", "max", example.id)


func _make_room() -> void:
	# The teacher handed Leo the box beside Max's chair. Leo must step
	# away from the chair before Max can rise to receive it.
	await _classroom()
	var giver = students.actors.leo
	giver.set_seated(false, Vector3.ZERO, true)
	giver.global_position = students.actors.max.global_position
	world.claim("blue_box", "leo")
	await _frames(26)
	_check(students._chair_exit_occupied("max"), "Leo starts in the way of the chair")
	await _relay("leo", "max", "blue_box")


func _blocked_orders() -> void:
	await _classroom()
	var blue: Transform3D = world.items.blue_box.node.global_transform
	var start: Vector3 = world.target_position("motor")
	var give := [{"verb": "take", "object": "blue_box"}, {"verb": "give", "object": "blue_box", "target": "max"}]
	world.claim("motor", "max")
	var refused := await _job("leo", give)
	_check(not refused.ok and world.held_by("max") == "motor" and world.held_by("leo").is_empty()
		and world.items.blue_box.node.global_transform.is_equal_approx(blue), "occupied hands block the order before pickup")
	world.release_item("motor", start)
	refused = await _job("leo", [{"verb": "give", "object": "blue_box", "target": "leo"}])
	_check(not refused.ok and world.held_by("leo").is_empty(), "self handoff is rejected")
	students.execute("max", [{"verb": "move", "target": "corner_1"}])
	refused = await _job("leo", give)
	_check(not refused.ok and students.is_busy("max") and students.actors.leo.is_seated(), "a busy receiver keeps their own order")
	var stopped := await _job("max", [{"verb": "stop"}])
	_check(stopped.ok, "busy receiver can still cancel their original order")
	await _classroom()
	teacher.position = students.actors.max.global_position
	refused = await _job("leo", give)
	_check(not refused.ok and world.held_by("leo") == "blue_box" and students.actors.max.is_seated()
		and transfers.is_empty(), "no standing through the teacher or transfer through a blocked chair exit")
	teacher.position = SPAWN
	await _relay("leo", "max", "blue_box")


func _stop_during_offer() -> void:
	await _classroom()
	var give := [{"verb": "give", "object": "blue_box", "target": "max"}]
	students.execute("leo", give)
	students.execute("max", [{"verb": "move", "target": "corner_1"}])
	_check(not _consume("max").ok and students.is_busy("leo") and students.is_busy("max"),
		"an overlapping order cannot move the reserved receiver away")
	await _until_offer()
	await _frames(12)
	var stopped := await _job("max", [{"verb": "stop"}])
	var canceled := _consume("leo")
	await _frames(55)
	_check(stopped.ok and not canceled.ok and transfers.is_empty() and world.held_by("leo") == "blue_box"
		and students._handoffs.is_empty() and results.is_empty(), "receiver stop before contact retains ownership and cancels both queues")
	students.execute("leo", give)
	for frame in TIMEOUT:
		if not transfers.is_empty() or not students.is_busy("leo"):
			break
		await physics_frame
	stopped = await _job("leo", [{"verb": "stop"}])
	await _frames(48)
	_check(stopped.ok and transfers.size() == 1 and world.held_by("max") == "blue_box" and results.is_empty()
		and not students.is_busy("max"), "sender stop after the catch cannot undo it or emit it twice")
	await _relay("max", "leo", "blue_box")


func _interruption() -> void:
	await _classroom()
	var give := [{"verb": "give", "object": "blue_box", "target": "max"}]
	students.execute("leo", give)
	await _until_offer()
	await _frames(10)
	_check(world.claim("motor", "teacher") and world.transfer_item("motor", "teacher", "max"),
		"teacher gives the other pupil a different item mid-reach")
	await _frames(55)
	var refused := _consume("leo")
	_check(not refused.ok and transfers.is_empty() and world.held_by("max") == "motor" and world.held_by("leo") == "blue_box",
		"ownership is rechecked at contact and each pupil keeps their real item")


func _missed_catch() -> void:
	await _classroom()
	students.execute("leo", [{"verb": "give", "object": "blue_box", "target": "max"}])
	await _until_offer()
	# Keep Max facing Leo, but freeze the hands by his sides. Proximity
	# and elapsed time alone must not count as a successful exchange.
	students.actors.max.set_physics_process(false)
	await _frames(55)
	students.actors.max.set_physics_process(true)
	var refused := _consume("leo")
	_check(not refused.ok and transfers.is_empty() and world.held_by("leo") == "blue_box"
		and world.held_by("max").is_empty(), "a missed catch leaves the box with the giver")


func _until_offer() -> void:
	for frame in TIMEOUT:
		if not students.is_busy("leo"):
			break
		if students._handoffs.has("leo") and students._handoffs.leo.sharing:
			return
		await physics_frame
	_check(false, "expected a physical handover")


func _job(actor: String, actions: Array) -> Dictionary:
	students.execute(actor, actions)
	for frame in TIMEOUT:
		if not students.is_busy(actor):
			break
		await physics_frame
	return _consume(actor)


func _record(actor: String, ok: bool, message: String) -> void:
	results.append({"actor": actor, "ok": ok, "message": message})


func _consume(actor: String) -> Dictionary:
	for index in results.size():
		if results[index].actor == actor:
			return results.pop_at(index)
	_check(false, "missing result for " + actor)
	return {"ok": false, "message": "missing"}


func _transferred(sender: String, target: String, id: String) -> void:
	_check(world.held_by(target) == id and world.held_by(sender).is_empty(), "transfer signal reflects committed world state")
	transfers.append({"sender": sender, "target": target, "object": id})


func _frames(count: int) -> void:
	for frame in count:
		await physics_frame


func _check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: ", label)
