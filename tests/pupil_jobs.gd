extends SceneTree

# The real room, pupils, colliders and object ownership, with a scripted teacher.
# Run with --headless --audio-driver Dummy --path game --fixed-fps 60
# --script ../tests/pupil_jobs.gd -- --no-service.

const WORLD = preload("res://scripts/world.gd")
const STUDENTS = preload("res://scripts/students.gd")
const SPAWN := Vector3(0.0, 0.01, 4.75)
const TIMEOUT := 4200

var stage: Node3D
var world: Node3D
var teacher: Node3D
var pupils: Node3D
var results: Array[Dictionary] = []
var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if "--no-service" not in OS.get_cmdline_user_args():
		quit(2)
		return
	await _relay("leo", "max", "blue_box", "desk_4")
	await _relay("max", "leo", "red_box", "desk_3")
	await _moving_teacher()
	await _moved_item()
	await _parallel_delivery()
	await _cancel_waiting_delivery()
	await _stop_and_replace()
	await _seat_conflicts()
	await _openings()
	await _share_window("leo", "max")
	await _share_window("max", "leo")
	await _door_handoff()
	_check(results.is_empty(), "every job emitted exactly one result")
	print("PUPIL JOBS: %d checks, %d failed" % [checks, failures])
	quit(1 if failures else 0)


func _classroom() -> void:
	if stage != null:
		_check(results.is_empty() and not pupils.is_busy("leo") and not pupils.is_busy("max"),
			"previous jobs finished without late results")
		stage.free()
		results.clear()
	stage = Node3D.new()
	root.add_child(stage)
	world = WORLD.new()
	stage.add_child(world)
	if not world.setup():
		quit(2)
		return
	teacher = Node3D.new()
	stage.add_child(teacher)
	teacher.position = SPAWN
	world.teacher = teacher
	pupils = STUDENTS.new()
	stage.add_child(pupils)
	pupils.setup(world, teacher)
	world.pupils = pupils.actors
	pupils.finished.connect(_record)
	await physics_frame


func _relay(sender: String, receiver: String, item: String, desk: String) -> void:
	await _classroom()
	var recipient = pupils.actors[receiver]
	var giver = pupils.actors[sender]
	_check(recipient.is_seated(), "recipient starts at the desk")
	var result := await _job(sender, [{"verb": "take", "object": item}, {"verb": "give", "target": receiver}])
	_check(result.ok and recipient.is_standing() and world.held_by(receiver) == item and world.held_by(sender).is_empty(),
		"%s hands %s to %s after they rise from their chair" % [sender, item, receiver])
	_check(giver.is_facing(recipient.global_position) and recipient.is_facing(giver.global_position)
		and _distance(giver.global_position, recipient.global_position) <= STUDENTS.GIVE_REACH,
		"pupils meet face to face, within reach")
	_check(not pupils._chair_exit_occupied(receiver), "sender leaves the recipient free to move")
	_check(not world.box_for(item).intersects(world.box_for(desk)), "received box clears the desktop")
	teacher.position = world.read_vector(world.layout.seat)
	result = await _job(receiver, [{"verb": "give", "object": item, "target": "teacher"}])
	_check(result.ok and world.held_by("teacher") == item and recipient.is_standing(),
		"recipient can continue straight to the seated teacher")
	await _return_both()


func _moving_teacher() -> void:
	await _classroom()
	var leo = pupils.actors.leo
	var item := "board_chip"
	var source: Vector3 = world.target_position(item)
	pupils.execute("leo", [{"verb": "take", "object": item}, {"verb": "give", "target": "teacher"}])
	var pickup_distance := INF
	var moved := false
	for frame in TIMEOUT:
		if not pupils.is_busy("leo"):
			break
		await physics_frame
		if world.held_by("leo") != item:
			continue
		pickup_distance = minf(pickup_distance, _distance(leo.global_position, source))
		if leo._reach_target > 0.0 and not moved:
			# Walk away during the last arm movement, after the route has ended.
			moved = true
			for step in 30:
				teacher.position.z += 0.02
				teacher.position.x += 0.04
				await physics_frame
	var result := await _result("leo")
	_check(pickup_distance <= STUDENTS.HAND_REACH, "board on the far desk is reachable without extending arm range")
	_check(moved and result.ok and world.held_by("teacher") == item, "handoff follows a teacher who moves during reach")
	_check(_distance(teacher.position, leo.global_position) <= STUDENTS.GIVE_REACH, "handoff happens within reach")


func _moved_item() -> void:
	await _classroom()
	var leo = pupils.actors.leo
	var moved_to: Vector3 = world.place_position("desk_2", "blue_box")
	var untouched: Vector3 = world.target_position("red_box")
	pupils.execute("leo", [{"verb": "take", "object": "blue_box"}])
	for frame in TIMEOUT:
		if leo._reach_target > 0.0 or not pupils.is_busy("leo"):
			break
		await physics_frame
	_check(leo._reach_target > 0.0 and world.claim("blue_box", "teacher"), "teacher moves the requested box mid-reach")
	world.release_item("blue_box", moved_to)
	var result := await _result("leo")
	_check(result.ok and world.held_by("leo") == "blue_box" and _distance(leo.global_position, moved_to) <= STUDENTS.HAND_REACH,
		"pupil follows the original box to its new desk")
	_check(world.target_position("red_box") == untouched, "a different box on that desk stays put")


func _parallel_delivery() -> void:
	await _classroom()
	for actor: String in ["leo", "max"]:
		var item := "blue_box" if actor == "leo" else "red_box"
		pupils.execute(actor, [{"verb": "take", "object": item}, {"verb": "place", "target": "desk_1"}, {"verb": "sit"}])
	var gap := INF
	for frame in TIMEOUT:
		if not pupils.is_busy("leo") and not pupils.is_busy("max"):
			break
		await physics_frame
		gap = minf(gap, _distance(pupils.actors.leo.occupancy_position(), pupils.actors.max.occupancy_position()))
	for actor: String in ["leo", "max"]:
		var result := await _result(actor)
		_check(result.ok and pupils.actors[actor].is_seated(), "%s delivers and returns to their own chair" % actor)
	_check(gap > 0.412, "pupils do not cross each other in an aisle")
	for item: String in ["blue_box", "red_box"]:
		_check(world.items[item].holder == "" and world._surface_at(world.target_position(item)) == "desk_1",
			"%s reaches the requested desk" % item)
	_check(not world.box_for("blue_box").intersects(world.box_for("red_box")), "both boxes fit in separate spots")


func _cancel_waiting_delivery() -> void:
	await _classroom()
	for actor: String in ["leo", "max"]:
		var id := "wheel" if actor == "leo" else "motor"
		pupils.execute(actor, [{"verb": "take", "object": id}, {"verb": "place", "target": "teacher_desk"}])
	for frame in 350:
		if pupils._deliveries.size() == 1 and not world.held_by("leo").is_empty() and not world.held_by("max").is_empty():
			break
		await physics_frame
	await _frames(20)
	_check(pupils._deliveries.size() == 1 and pupils.is_busy("leo") and pupils.is_busy("max"),
		"only one pupil takes the narrow approach to the same destination")
	var first := "leo" if pupils._deliveries.has("leo") else "max"
	var second := "max" if first == "leo" else "leo"
	var item: String = world.held_by(second)
	var canceled := await _job(second, [{"verb": "stop"}])
	var result := await _result(first)
	_check(result.ok and canceled.ok and world.held_by(second) == item and not item.is_empty(),
		"canceling a waiting delivery leaves the first pupil's job intact")
	result = await _job(second, [{"verb": "place", "target": "teacher_desk"}])
	_check(result.ok and world._surface_at(world.target_position(item)) == "teacher_desk",
		"retry finds a new spot beside the first item")


func _stop_and_replace() -> void:
	await _classroom()
	pupils.execute("leo", [{"verb": "take", "object": "blue_box"}, {"verb": "place", "target": "teacher_desk"}, {"verb": "sit"}])
	for frame in TIMEOUT:
		if pupils._placements.has("leo") or not pupils.is_busy("leo"):
			break
		await physics_frame
	await _frames(8)
	_check(pupils._placements.has("leo"), "the box is being lowered")
	var stopped := await _job("leo", [{"verb": "stop"}])
	_check(stopped.ok and stopped.message == "I stopped." and world.held_by("leo") == "blue_box",
		"stopping while lowering retains the object")
	var next := await _job("leo", [{"verb": "give", "target": "teacher"}])
	await _frames(48)
	_check(next.ok and world.held_by("teacher") == "blue_box" and not pupils.actors.leo.is_seated(),
		"a replacement job supersedes the canceled place and sit actions")
	_check(results.is_empty() and pupils._deliveries.is_empty(), "no stale delivery or extra completion")
	var failed := await _job("max", [{"verb": "take", "object": "red_box"}, {"verb": "give", "target": "teacher"}])
	_check(not failed.ok and failed.message == "Your hands are full." and world.held_by("max") == "red_box",
		"busy teacher cannot receive a second item")
	world.release_item("blue_box", world.place_position("teacher_desk", "blue_box"))
	failed = await _job("max", [{"verb": "place", "target": "teacher_desk"}, {"verb": "sit"}])
	_check(not failed.ok and world.held_by("max") == "red_box" and not pupils.actors.max.is_seated(),
		"full desktop leaves the second box in hand and stops the queue")


func _seat_conflicts() -> void:
	await _classroom()
	var leo = pupils.actors.leo
	teacher.position = leo.global_position
	pupils.execute("leo", [{"verb": "stand"}])
	await _frames(6)
	_check(pupils.is_busy("leo") and leo.is_seated(), "occupied chair exit delays standing")
	var canceled := await _job("leo", [{"verb": "stop"}])
	teacher.position = SPAWN
	await _frames(70)
	_check(canceled.ok and leo.is_seated() and results.is_empty(), "clearing the exit cannot restart canceled standing")
	var stand := await _job("leo", [{"verb": "stand"}])
	_check(stand.ok and leo.is_standing(), "a fresh stand still works")
	pupils.execute("leo", [{"verb": "sit"}])
	await _frames(6)
	_check(world.claim("motor", "teacher") and world.transfer_item("motor", "teacher", "leo"), "item received during sit preparation")
	var interrupted := await _result("leo")
	_check(not interrupted.ok and leo.is_standing() and world.held_by("leo") == "motor", "a late handoff prevents sitting down")
	var done := await _job("leo", [{"verb": "place", "target": "desk_4"}, {"verb": "sit"}])
	_check(done.ok and leo.is_seated(), "pupil can put the motor down and retry sitting")


func _openings() -> void:
	await _classroom()
	var pupil = pupils.actors.max
	teacher.position = world.target_position("approach_window")
	var blocked := await _job("max", [{"verb": "move", "target": "approach_window"}])
	_check(not blocked.ok and not world._window_open, "cannot operate a window through the teacher")
	teacher.position = SPAWN
	for id: String in ["door", "window"]:
		var marker: String = world.open_approach_id(id)
		for opening: bool in [true, false]:
			var result := await _job("max", [{"verb": "move", "target": marker}])
			var reach: Vector3 = pupil._reach_contact
			_check(result.ok and _distance(pupil.global_position, world.target_position(marker)) <= 0.275,
				"pupil stands at the safe marker for %s" % id)
			_check(pupil._reach > 0.5 and pupil.is_facing(reach) and world.box_for(id).grow(0.01).has_point(reach),
				"pupil turns and reaches for the %s panel" % id)
			var panel: AABB = world.box_for(id)
			var gap := INF
			for side: String in ["GripL", "GripR"]:
				var grip: Vector3 = pupil.find_child(side, true, false).global_position
				gap = minf(gap, grip.distance_to(grip.clamp(panel.position, panel.end)))
			_check(gap < 0.065, "an actual hand reaches the %s frame" % id)
			_check(world.set_open(id, opening), "pupil leaves room for %s motion" % id)
			await _frames(52)
			_check((world._door_open if id == "door" else world._window_open) == opening,
				"%s reaches requested state" % id)


func _share_window(first: String, second: String) -> void:
	await _classroom()
	var approach := [{"verb": "move", "target": "approach_window"}]
	var opener = pupils.actors[first]
	var closer = pupils.actors[second]
	var arrived := await _job(first, approach)
	_check(arrived.ok and world.set_open("window", true), "%s opens the window" % first)
	await _frames(52)
	var initial: Vector3 = opener.occupancy_position()
	if first == "leo":
		# Neither an occupied alternate position nor a full hand can be ignored.
		teacher.position = Vector3(initial.x, initial.y, world.target_position("window").z * 2.0 - initial.z)
		var blocked := await _job(second, approach)
		_check(not blocked.ok and world._window_open, "teacher blocks the second window position")
		teacher.position = SPAWN
		var motor: Vector3 = world.target_position("motor")
		world.claim("motor", second)
		blocked = await _job(second, approach)
		_check(not blocked.ok and world.held_by(second) == "motor", "window access still requires free hands")
		world.release_item("motor", motor)
		pupils.execute(second, approach)
		await _frames(80)
		_check(closer.is_walking(), "second pupil starts walking towards the free side")
		var canceled := await _job(second, [{"verb": "stop"}])
		var stopped_at: Vector3 = closer.global_position
		await _frames(40)
		_check(canceled.ok and closer.global_position.is_equal_approx(stopped_at) and results.is_empty()
			and world._window_open, "stopping the approach leaves the window open without a late result")

	# A pupil already using the window keeps their job and position.
	pupils.execute(first, approach)
	pupils.execute(second, approach)
	_check(pupils.is_busy(first) and pupils.is_busy(second), "assigned jobs remain independent at the window")
	var closest := INF
	var largest_step := 0.0
	var shift := 0.0
	for frame in 1300:
		if not pupils.is_busy(second):
			break
		var previous: Vector3 = closer.occupancy_position()
		await physics_frame
		closest = minf(closest, _distance(opener.occupancy_position(), closer.occupancy_position()))
		largest_step = maxf(largest_step, _distance(previous, closer.occupancy_position()))
		shift = maxf(shift, _distance(initial, opener.occupancy_position()))
	var original := await _result(first)
	var replacement := await _result(second)
	_check(original.ok and shift < 0.005, "the first pupil is not moved or interrupted")
	_check(replacement.ok and closest >= STUDENTS.PASSING_DISTANCE and largest_step < 0.055,
		"%s reaches another position without crossing or teleporting" % second)
	var center: Vector3 = world.target_position("window")
	var half_width: float = world.layout.window.size[2] * 0.5
	_check(absf(closer._reach_contact.z - center.z) < half_width and closer.is_facing(closer._reach_contact)
		and closer._reach > 0.5, "second pupil reaches the same moving sash")
	_check(replacement.ok and world.set_open("window", false), "%s can close the window after %s" % [second, first])
	await _frames(52)
	_check(not world._window_open and not world.opening_in_motion("window"), "closing motion completes")
	if first == "leo":
		await _window_return(first, second)
	else:
		await _return_both()


func _window_return(first: String, second: String) -> void:
	var far = pupils.actors[first]
	var near = pupils.actors[second]
	var here: Vector3 = near.occupancy_position()
	var motor: Vector3 = world.target_position("motor")
	world.claim("motor", second)
	var refused := await _job(first, [{"verb": "sit"}])
	_check(not refused.ok and refused.message.contains(near.display_name) and world.held_by(second) == "motor"
		and near.occupancy_position().is_equal_approx(here), "a pupil carrying an item stays put and is named as the blocker")
	world.release_item("motor", motor)
	pupils.execute(first, [{"verb": "sit"}])
	await _frames(28)
	_check(near.is_walking(), "idle pupil takes a short step into the gap beside the desk")
	var canceled := await _job(first, [{"verb": "stop"}])
	await _frames(3)
	var canceled_at: Vector3 = near.occupancy_position()
	await _frames(22)
	_check(canceled.ok and not near.is_walking() and near.occupancy_position().is_equal_approx(canceled_at)
		and not far.is_seated(), "a stop also cancels the courtesy step")
	pupils.execute(first, [{"verb": "sit"}])
	var gap := INF
	var moved := 0.0
	for frame in 1300:
		if not pupils.is_busy(first):
			break
		var before: Vector3 = near.occupancy_position()
		await physics_frame
		gap = minf(gap, _distance(far.occupancy_position(), near.occupancy_position()))
		moved += _distance(before, near.occupancy_position())
	var seated := await _result(first)
	_check(seated.ok and far.is_seated() and near.is_standing() and not near.is_walking(),
		"the far pupil returns alone without seating the near pupil")
	_check(gap >= STUDENTS.PASSING_DISTANCE and moved < 1.8, "one short detour keeps the aisle clear")
	var later := await _job(second, [{"verb": "sit"}])
	_check(later.ok and near.is_seated(), "the pupil who gave way can still take their own seat")


func _door_handoff() -> void:
	await _classroom()
	teacher.position = Vector3(3.4, 0.01, -4.65)
	var result := await _job("max", [{"verb": "take", "object": "motor"}, {"verb": "give", "target": "teacher"}])
	_check(not result.ok and world.held_by("max") == "motor" and world.held_by("teacher") == "",
		"the closed door blocks a handoff even at close range")
	_check(world.set_open("door", true), "teacher opens the door")
	await _frames(52)
	result = await _job("max", [{"verb": "give", "target": "teacher"}, {"verb": "sit"}])
	_check(result.ok and world.held_by("teacher") == "motor" and pupils.actors.max.is_seated(),
		"pupil walks around the open leaf, hands over the motor and returns")
	_check(world.set_open("door", false), "teacher closes the door again")
	await _frames(52)
	_check(not pupils._in_reach(Vector3(3.4, 0.01, -3.84), teacher.position, "give"),
		"closed door blocks reach again after the full cycle")


func _return_both() -> void:
	for actor: String in ["leo", "max"]:
		pupils.execute(actor, [{"verb": "sit"}])
	for actor: String in ["leo", "max"]:
		var result := await _result(actor)
		var pupil = pupils.actors[actor]
		_check(result.ok and pupil.is_seated() and _distance(pupil.occupancy_position(), pupils._chairs[actor]) < 0.02,
			"%s returns to their own seat" % actor)


func _record(actor: String, ok: bool, message: String) -> void:
	results.append({"actor": actor, "ok": ok, "message": message})


func _job(actor: String, actions: Array) -> Dictionary:
	pupils.execute(actor, actions)
	return await _result(actor)


func _result(actor: String) -> Dictionary:
	for frame in TIMEOUT:
		if not pupils.is_busy(actor):
			break
		await physics_frame
	for i in results.size():
		if results[i].actor == actor:
			return results.pop_at(i)
	_check(false, "missing result for %s" % actor)
	return {"ok": false, "message": "timeout"}


func _frames(count: int) -> void:
	for frame in count:
		await physics_frame


func _distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _check(passed: bool, label: String) -> void:
	checks += 1
	if not passed:
		failures += 1
		printerr("FAIL: ", label)
