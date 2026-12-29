extends Node3D

signal finished(actor: String, success: bool, message: String)
signal handed_over(sender: String, target: String, object: String)

const PUPIL = preload("res://scripts/pupil.gd")
const HANDOFF = preload("res://scripts/handoff.gd")
const WALK_AREA := Rect2(-4.25, -4.4, 8.5, 10.3)
const CELL: float = 0.14
const CLEARANCE: float = 0.258
const PASSING_DISTANCE: float = 0.48
const DYNAMIC_PADDING: float = 0.018
const PASSING_LOOKAHEAD: float = 0.96
const HAND_REACH: float = 0.93
const GIVE_REACH: float = 0.96
const HANDOFF_HEIGHT: float = 0.95
const HANDLE_RADIUS: float = 0.105
const REACH_ATTEMPTS: int = 3
const QUEUE_LIMIT: int = 8
const PLACE_SECONDS: float = 0.41
const PICKUP_SECONDS: float = 0.23
const TABLE_LEAD: float = 0.30
const TABLE_CLEARANCE: float = 0.026

var actors: Dictionary = {}
var lesson_target := Vector3.INF
var showing := false
var _world
var _player: Node3D
var _grid := AStarGrid2D.new()
var _obstacles: Array[Dictionary] = []
var _blocked: Array[Rect2] = []
var _door_index := -1
var _door_cells: Array[Vector2i] = []
var _chairs: Dictionary = {}
var _chair_exits: Dictionary = {}
var _floor: float = 0.0
var _front_focus := Vector3(0.34, 1.35, -3.71)
var _queues: Dictionary = {}
var _serial: int = 0
var _attention: Dictionary = {}
var _prop_turn: Dictionary = {}
var _placements: Dictionary = {}
var _worktops: Dictionary = {}
var _deliveries: Dictionary = {}
var _payload_blends: Dictionary = {}
var _handoffs: Dictionary = {}


func setup(world, player: Node3D) -> void:
	_world = world
	_player = player
	_build_map(world.layout.get("colliders", []))
	var teacher_seat: Array = world.layout.get("seat", [])
	if teacher_seat.size() == 3:
		_front_focus = _vector(teacher_seat) + Vector3.UP * 1.35
	_spawn("leo", "Leo", Vector2(-0.88, -0.91))
	_spawn("max", "Max", Vector2(0.84, 0.73))


func execute(actor: String, actions: Array) -> void:
	if not actors.has(actor):
		finished.emit(actor, false, "I don't see that student.")
		return
	if actions.size() == 1 and actions[0] is Dictionary and str(actions[0].get("verb", "")) == "stop":
		_stop(actor)
		return
	if is_busy(actor):
		finished.emit(actor, false, "I'm doing something.")
		return
	if actions.is_empty() or actions.size() > QUEUE_LIMIT:
		finished.emit(actor, false, "What should I do?" if actions.is_empty() else "One thing at a time, please.")
		return
	for entry in actions:
		if not entry is Dictionary:
			finished.emit(actor, false, "What should I do?")
			return
	_serial += 1
	# Reserve the receiver before the first pickup. A second order must not
	# start moving them away while their classmate is already on the way.
	for entry: Dictionary in actions:
		if entry.get("verb") != "give" or entry.get("target") == "teacher":
			continue
		var target := str(entry.get("target", ""))
		if target == actor or not actors.has(target):
			finished.emit(actor, false, "Who should I give it to?")
			return
		if is_busy(target):
			finished.emit(actor, false, "%s is busy." % actors[target].display_name)
			return
		if not _held_item(target).is_empty():
			finished.emit(actor, false, "Their hands are full.")
			return
		var handoff := HANDOFF.new(self, actor, target, _serial)
		_handoffs[actor] = handoff
		_handoffs[target] = handoff
		_queues[target] = _serial
		actors[target].stop_walking()
		actors[target].look_at_point(actors[actor].eyes_transform().origin)
		break
	# A direct instruction takes priority over giving way in the window aisle.
	if actors[actor].is_walking():
		actors[actor].stop_walking()
	_queues[actor] = _serial
	_run(actor, actions.duplicate(true), _serial)


func is_busy(actor: String) -> bool:
	return _queues.has(actor)


func get_state() -> Array:
	var result: Array = []
	for actor: String in actors:
		var pupil = actors[actor]
		var at: Vector3 = pupil.occupancy_position()
		result.append({
			"id": actor, "holding": _held_item(actor), "position": [at.x, at.y, at.z],
			"busy": is_busy(actor), "seated": pupil.is_seated(),
		})
	return result


func set_hand(actor: String, raised: bool) -> void:
	var pupil = actors.get(actor)
	if pupil == null:
		return
	if raised:
		pupil.raise_hand(8.0)
		if is_instance_valid(_player) and not is_busy(actor):
			_focus_on_teacher(actor)
	else:
		pupil.lower_hand()


func set_speaking(actor: String, value: bool) -> void:
	var pupil = actors.get(actor)
	if pupil != null:
		pupil.set_speaking(value, _speech_playback(actor) if value else null)
		if value and is_instance_valid(_player) and not is_busy(actor):
			_focus_on_teacher(actor)


func _speech_playback(actor: String) -> AudioStreamPlayer:
	var voice := get_parent().get_node_or_null("Voice")
	return voice.speech_player(actor) if voice != null else null


func _focus_on_teacher(actor: String) -> void:
	var pupil = actors[actor]
	var point := _teacher_focus()
	pupil.look_at_point(point)
	if not pupil.is_seated():
		pupil.face_point(point)
	_attention.erase(actor)


func _teacher_focus() -> Vector3:
	var camera := _player.get_node_or_null("PlayerCamera") as Camera3D
	if camera != null:
		return camera.global_position
	return _player.global_position + Vector3.UP * 1.40


func observe(point: Vector3, actor: String = "") -> void:
	for id: String in actors:
		if (actor.is_empty() or actor == id) and not is_busy(id):
			actors[id].look_at_point(point)
			_attention[id] = Time.get_ticks_msec() + 1500


func _run(actor: String, actions: Array, token: int) -> void:
	for action: Dictionary in actions:
		var failure: String = await _perform(actor, action, token)
		if not _current(actor, token):
			return
		if not failure.is_empty():
			_finish(actor, false, failure)
			return
	_finish(actor, true, "")


func _perform(actor: String, action: Dictionary, token: int) -> String:
	var verb := str(action.get("verb", ""))
	var id := str(action.get("object", ""))
	var target := str(action.get("target", ""))
	var pupil = actors[actor]
	match verb:
		"take":
			return await _take(actor, id, token)
		"place":
			return await _place(actor, id if not id.is_empty() else _held_item(actor), target, token)
		"give":
			return await _give(actor, id if not id.is_empty() else _held_item(actor), target, token)
		"move":
			var destination := target if not target.is_empty() else id
			if destination in ["approach_door", "approach_window"]:
				return await _prepare_handle(actor, destination, token)
			if not await _approach(actor, destination, "", "move", token):
				return "I can't get there."
			pupil.face_point(_position(destination))
		"look", "point":
			var focus := _position(id if not id.is_empty() else target)
			if not focus.is_finite():
				return "I don't see it."
			pupil.look_at_point(focus + Vector3.UP * 0.10)
			if not pupil.is_seated():
				pupil.face_point(focus)
			_attention[actor] = Time.get_ticks_msec() + 3600
			if verb == "point":
				if not _held_item(actor).is_empty():
					return "My hands are full."
				pupil.point_for()
		"turn":
			var holding := _held_item(actor)
			if holding.is_empty() or (not id.is_empty() and id != holding):
				return "I need to hold it first."
			_prop_turn[holding] = wrapf(float(_prop_turn.get(holding, 0.0)) + PI * 0.5, -PI, PI)
			await _pause(actor, token, 0.32)
		"sit":
			return await _sit(actor, token)
		"stand":
			if not await _get_up(actor, token):
				return "I can't get up yet."
		"raise_hand":
			if not _held_item(actor).is_empty():
				return "My hands are full."
			set_hand(actor, true)
		"stop":
			pupil.stop_walking()
			pupil.lower_hand()
		_:
			return "I can't do that."
	return ""


func _take(actor: String, id: String, token: int) -> String:
	var failure := _cannot_take(actor, id)
	if not failure.is_empty():
		return failure
	var pupil = actors[actor]
	var item: Dictionary = _world.items[id]
	var size: Vector3 = item["size"]
	var mesh: Node3D = item["node"]
	for attempt in REACH_ATTEMPTS:
		if not await _approach(actor, id, "", "take", token):
			failure = _cannot_take(actor, id)
			return failure if not failure.is_empty() else "I can't reach it."
		var point := _position(id)
		await _reach(actor, point, token, size, mesh.global_basis)
		if not _current(actor, token):
			return ""
		pupil.set_reaching(false)
		failure = _cannot_take(actor, id)
		if not failure.is_empty():
			return failure
		var latest := _position(id)
		if latest.distance_to(point) > 0.045 or not _in_reach(pupil.global_position, latest, "take"):
			continue
		if not _world.claim(id, actor):
			failure = _cannot_take(actor, id)
			return failure if not failure.is_empty() else "I can't take it."
		pupil.has_payload = true
		_prop_turn.erase(id)
		await _pause(actor, token, 0.26)
		return ""
	return "I can't reach it."


func _place(actor: String, id: String, target: String, token: int) -> String:
	if id.is_empty() or _holder(id) != actor:
		return "I don't have it."
	if not _world.has_target(target):
		return "Where should I put it?"
	# Don't send two pupils into the same one-person aisle for the same spot.
	# The second pupil chooses a free place after the first has put theirs down.
	while _current(actor, token) and _delivering_to(target):
		await get_tree().physics_frame
	if not _current(actor, token):
		return ""
	if _holder(id) != actor:
		return "I don't have it."
	_deliveries[actor] = {"target": target, "point": Vector3.INF}
	var pupil = actors[actor]
	var size: Vector3 = _world.items[id]["size"]
	var model: Node3D = _world.items[id]["node"]
	for attempt in REACH_ATTEMPTS:
		if not await _approach(actor, target, id, "place", token):
			return "I can't put it there."
		var point := _action_position(target, id, "place")
		await _reach(actor, point, token, size, Basis.IDENTITY, true)
		if not _current(actor, token):
			return ""
		if _holder(id) != actor:
			return "I don't have it."
		var latest := _action_position(target, id, "place")
		if not _in_reach(pupil.global_position, latest, "place") or latest.distance_to(point) > 0.045:
			pupil.set_reaching(false)
			continue
		_placements[actor] = {"target": target, "from": model.global_transform, "to": latest, "elapsed": 0.0}
		await _pause(actor, token, PLACE_SECONDS + 0.050)
		if not _current(actor, token):
			return ""
		_placements.erase(actor)
		pupil.set_reaching(false)
		if _holder(id) != actor:
			return "I don't have it."
		var destination := _action_position(target, id, "place")
		if not _in_reach(pupil.global_position, destination, "place") or destination.distance_to(latest) > 0.045:
			continue
		_deliveries.erase(actor)
		_world.release_item(id, destination)
		pupil.has_payload = false
		await _pause(actor, token, 0.17)
		return ""
	return "There's no room now."


func _delivering_to(target: String) -> bool:
	for delivery: Dictionary in _deliveries.values():
		if delivery["target"] == target:
			return true
	return false


func _give(actor: String, id: String, target: String, token: int) -> String:
	if target == actor or (target != "teacher" and not actors.has(target)):
		return "Who should I give it to?"
	if actors.has(target):
		var handoff: HANDOFF = _handoffs.get(actor)
		if handoff == null or handoff.recipient != target:
			return "Who should I give it to?"
		if not id.is_empty() and _holder(id) != actor:
			var failure := await _take(actor, id, token)
			if not failure.is_empty() or not _current(actor, token):
				return failure
		var result := await handoff.pass_item(id)
		if _current(actor, token):
			_end_handoff(actor)
		return result
	if id.is_empty() or _holder(id) != actor:
		return "I don't have it."
	if not _held_item(target).is_empty():
		return "Your hands are full."
	var pupil = actors[actor]
	for attempt in REACH_ATTEMPTS:
		var approached := await _approach(actor, target, id, "give", token)
		if not _current(actor, token):
			return ""
		if approached:
			await _reach(actor, _position(target) + Vector3.UP * HANDOFF_HEIGHT, token)
			if not _current(actor, token):
				return ""
			pupil.set_reaching(false)
		if id.is_empty() or _holder(id) != actor:
			return "I don't have it."
		if not _held_item(target).is_empty():
			return "Your hands are full."
		if not approached:
			break
		var point := _position(target)
		# The teacher may have taken another step during the handover.
		if not _in_reach(pupil.global_position, point, "give") or not pupil.is_facing(point):
			continue
		if not _world.transfer_item(id, actor, target):
			return "I couldn't give it to you."
		pupil.has_payload = false
		return ""
	return "I can't get close enough."


func _make_room_to_stand(actor: String, target: String, token: int) -> void:
	# The short aisle between desks is just wide enough for one person.
	# Clear both the chair and its exit before the receiver gets up.
	var recipient = actors[target]
	var pupil = actors[actor]
	var landing: Vector3 = recipient.global_position
	var side := signf(landing.x - recipient.occupancy_position().x)
	var clear := landing + Vector3(side * 0.86, 0.0, -0.40)
	var route := _plan(actor, _flat(pupil.global_position), clear, "step")
	if route.is_empty():
		clear.z = landing.z + 0.40
		route = _plan(actor, _flat(pupil.global_position), clear, "step")
	if route.is_empty():
		return
	pupil.set_route(route)
	var elapsed := 0.0
	while _current(actor, token) and pupil.is_walking() and elapsed < 2.0:
		await get_tree().physics_frame
		elapsed += get_physics_process_delta_time()
	if _current(actor, token):
		pupil.stop_walking()
		pupil.face_point(recipient.occupancy_position())


func _sit(actor: String, token: int) -> String:
	var pupil = actors[actor]
	if pupil.is_seated():
		return ""
	if not _held_item(actor).is_empty():
		return "I need to put this down."
	var other := _window_blocker(actor)
	if not other.is_empty():
		await _give_way_at_window(actor, other, token)
		if not _current(actor, token):
			return ""
	if not _chair_exits.has(actor) or not await _approach(actor, actor, "", "seat", token):
		other = _window_blocker(actor)
		if not other.is_empty():
			return "%s is in the way." % actors[other].display_name
		return "I can't reach my chair."
	if not _current(actor, token):
		return ""
	var seat: Vector3 = _chairs[actor]
	var forward: Vector3 = pupil.global_position + Vector3.FORWARD
	pupil.face_point(forward)
	pupil.look_at_point(seat + Vector3.FORWARD * 2.0 + Vector3.UP)
	await _pause(actor, token, 0.50)
	await _wait_facing(actor, forward, token)
	await _pause(actor, token, 0.10)
	if not _current(actor, token):
		return ""
	if not _held_item(actor).is_empty():
		return "I need to put this down."
	var shift: Vector3 = seat - pupil.global_position
	shift.y = 0.0
	pupil.set_seated(true, shift)
	await _pause(actor, token, 1.0 / PUPIL.CHAIR_SPEED + 0.025)
	return ""


func _window_blocker(actor: String) -> String:
	var here := _flat(actors[actor].occupancy_position())
	if not _worktops.has("desk_3") or here.distance_to(_flat(_position("window"))) > 0.95:
		return ""
	var desk: Rect2 = _worktops["desk_3"]["rect"]
	for other: String in actors:
		if other == actor:
			continue
		var at := _flat(actors[other].occupancy_position())
		if at.x < desk.position.x - CLEARANCE and at.y > here.y and at.y < desk.end.y + 0.50:
			return other
	return ""


func _give_way_at_window(actor: String, other: String, token: int) -> void:
	var peer = actors[other]
	while _current(actor, token) and _world.opening_in_motion("window"):
		await get_tree().physics_frame
	if not _current(actor, token):
		return
	if is_busy(other) or peer.is_walking() or not peer.is_standing() or not _held_item(other).is_empty():
		return
	# The first gap beside the desk is just wide enough to let someone pass.
	# Use a single clear grid cell and refuse detours out of the window aisle.
	var desk: Rect2 = _worktops["desk_3"]["rect"]
	var corner := Vector2(desk.position.x, desk.end.y + CLEARANCE + CELL * 0.5)
	var side := _grid.get_point_position(_cell(corner))
	var from := _flat(peer.global_position)
	var route := _plan(other, from, Vector3(side.x, _floor, side.y), "aside")
	var length := 0.0
	for point in route:
		length += from.distance_to(point)
		from = point
	if route.is_empty() or length > 1.8:
		return
	peer.set_route(route)
	var elapsed := 0.0
	while _current(actor, token) and not is_busy(other) and peer.is_walking() and elapsed < 3.0:
		if not _held_item(other).is_empty():
			break
		await get_tree().physics_frame
		elapsed += get_physics_process_delta_time()
	if not is_busy(other):
		peer.stop_walking()


func _get_up(actor: String, token: int) -> bool:
	var pupil = actors[actor]
	if pupil.is_seated():
		var elapsed: float = 0.0
		while _chair_exit_occupied(actor):
			if not _current(actor, token) or elapsed > 2.4:
				return false
			await get_tree().physics_frame
			elapsed += get_physics_process_delta_time()
		if not _current(actor, token):
			return false
		pupil.set_seated(false)
	while _current(actor, token) and not pupil.is_standing():
		await get_tree().physics_frame
	return _current(actor, token)


func _chair_exit_occupied(actor: String) -> bool:
	var pupil = actors[actor]
	var from := _flat(pupil.occupancy_position())
	var landing := _flat(pupil.global_position)
	for center: Vector2 in _moving_discs(actor):
		var nearest := Geometry2D.get_closest_point_to_segment(center, from, landing)
		if center.distance_squared_to(nearest) < PASSING_DISTANCE * PASSING_DISTANCE:
			return true
	return false


func _prepare_handle(actor: String, approach: String, token: int) -> String:
	var id := approach.trim_prefix("approach_")
	if not _held_item(actor).is_empty():
		return "My hands are full."
	if not await _approach(actor, approach, "", "handle", token):
		return "I can't reach it."
	# The session operates the hinge after this move. Turn to the actual panel,
	# not to the safe floor marker beside it, and reach towards its near edge.
	var pupil = actors[actor]
	var panel: AABB = _world.box_for(id)
	var contact := Vector3(pupil.global_position.x, 0.94, pupil.global_position.z).clamp(panel.position, panel.end)
	if id == "window":
		contact = Vector3(panel.get_center().x, 1.32, pupil.global_position.z)
	else:
		contact = contact.lerp(panel.get_center(), 0.26)
	await _reach(actor, contact, token)
	await _pause(actor, token, 0.10)
	if not _current(actor, token):
		return ""
	if not _held_item(actor).is_empty():
		return "My hands are full."
	_attention[actor] = Time.get_ticks_msec() + 850
	return ""


func _reach(
	actor: String, point: Vector3, token: int,
	size: Vector3 = Vector3.ONE * 0.10, object_basis: Basis = Basis.IDENTITY, placing: bool = false
) -> void:
	if not point.is_finite():
		return
	var pupil = actors[actor]
	pupil.face_point(point)
	pupil.look_at_point(point + Vector3.UP * size.y * 0.45)
	pupil.set_reach_contact(point + Vector3.UP * size.y * 0.53, size, object_basis, placing)
	pupil.set_reaching(true, point.y)
	await _pause(actor, token, 0.38)
	await _wait_facing(actor, point, token)


func _wait_facing(actor: String, point: Vector3, token: int) -> void:
	var pupil = actors[actor]
	var elapsed: float = 0.0
	while _current(actor, token) and not pupil.is_facing(point) and elapsed < 0.35:
		await get_tree().physics_frame
		elapsed += get_physics_process_delta_time()


func _pause(actor: String, token: int, duration: float) -> void:
	var elapsed: float = 0.0
	while _current(actor, token) and elapsed < duration:
		await get_tree().physics_frame
		elapsed += get_physics_process_delta_time()


func _stop(actor: String) -> void:
	actors[actor].lower_hand()
	actors[actor].point_for(0.0)
	var handoff: HANDOFF = _handoffs.get(actor)
	if handoff != null and actor == handoff.recipient:
		_finish(handoff.sender, false, "We stopped.")
		finished.emit(actor, true, "I stopped.")
		return
	_finish(actor, true, "I stopped.")


func _end_handoff(actor: String) -> void:
	var handoff: HANDOFF = _handoffs.get(actor)
	if handoff != null:
		handoff.end()
		_queues.erase(handoff.recipient)
		_handoffs.erase(handoff.recipient)
		_handoffs.erase(handoff.sender)


func _finish(actor: String, success: bool, message: String) -> void:
	_end_handoff(actor)
	_queues.erase(actor)
	_placements.erase(actor)
	_deliveries.erase(actor)
	var pupil = actors[actor]
	pupil.stop_walking()
	pupil.set_reaching(false)
	finished.emit(actor, success, message)


func _current(actor: String, token: int) -> bool:
	return is_inside_tree() and _queues.get(actor, -1) == token


func _cannot_take(actor: String, id: String) -> String:
	if not _world.items.has(id):
		return "I don't see it."
	var holder := _holder(id)
	if holder == "teacher":
		return "You have it."
	if holder == actor:
		return "I already have it."
	if not holder.is_empty():
		return "Max has it." if holder == "max" else "Leo has it."
	if not _held_item(actor).is_empty():
		return "My hands are full."
	return ""


func _held_item(actor: String) -> String:
	for id: String in _world.items:
		if _holder(id) == actor:
			return id
	return ""


func _holder(id: String) -> String:
	return str(_world.items.get(id, {}).get("holder", ""))


func _position(id: String) -> Vector3:
	if actors.has(id):
		return actors[id].occupancy_position()
	if id.is_empty() or not _world.has_target(id):
		return Vector3.INF
	return _world.target_position(id)


func _action_position(target: String, id: String, mode: String) -> Vector3:
	if mode == "place":
		var delivery: Dictionary = _deliveries.get(_holder(id), {})
		delivery["point"] = _world.place_near(target, id, delivery.get("point", Vector3.INF))
		return delivery["point"]
	if mode == "seat":
		return _chair_exits.get(target, Vector3.INF)
	if mode == "handle":
		# Step closer than the general approach marker so the hands reach
		# the frame. The door marker stays on the safe side of the swing.
		var toward_panel := Vector3.LEFT if target == "approach_window" else Vector3.FORWARD
		return _position(target) + toward_panel * 0.17
	return _position(target)


func _radius(mode: String, height: float) -> float:
	if mode == "step":
		return 0.25
	if mode == "handle":
		return HANDLE_RADIUS
	if mode == "give":
		return GIVE_REACH
	if mode == "seat" or mode == "aside":
		return 0.078
	if (mode == "take" or mode == "place") and height < _floor + 0.16:
		return 0.73
	return HAND_REACH


func _can_meet(from: Vector2, to: Vector2, spacing: float) -> bool:
	if absf(from.distance_to(to) - spacing) > 0.065:
		return false
	var bystanders: Array[Vector2] = []
	if is_instance_valid(_player):
		bystanders.append(_flat(_player.global_position))
	return _clear_walk(from, to, bystanders)


func _in_reach(origin: Vector3, destination: Vector3, mode: String, spacing: float = 0.0) -> bool:
	if not destination.is_finite():
		return false
	if mode == "handoff":
		return _can_meet(_flat(origin), _flat(destination), spacing)
	if _flat(origin).distance_to(_flat(destination)) > _radius(mode, destination.y):
		return false
	if mode == "take" or mode == "place":
		return destination.y - origin.y <= 1.38 and _clear_reach(_flat(origin), destination)
	if mode == "give":
		return _clear_reach(_flat(origin), destination + Vector3.UP * HANDOFF_HEIGHT)
	return true


func _approach(actor: String, target: String, id: String, mode: String, token: int) -> bool:
	var pupil = actors[actor]
	if not _action_position(target, id, mode).is_finite():
		return false
	pupil.lower_hand()
	if not await _get_up(actor, token):
		return false
	var goal := Vector3.INF
	var elapsed: float = 0.0
	var retry: float = 0.0
	var no_route: float = 0.0
	var spacing := HANDOFF.spacing(_world.items[id]["size"]) if mode == "handoff" else 0.0
	while _current(actor, token) and elapsed < 27.0:
		if mode == "take" and not _cannot_take(actor, target).is_empty():
			return false
		if mode in ["place", "give", "handoff"] and _holder(id) != actor:
			return false
		if mode in ["give", "handoff"] and not _held_item(target).is_empty():
			return false
		if mode == "handoff":
			actors[target].face_point(pupil.global_position)
			actors[target].look_at_point(_position(id) + Vector3.UP * _world.items[id]["size"].y * 0.5)
		var point := _action_position(target, id, mode)
		if not point.is_finite():
			return false
		if mode == "handle" and target == "approach_window":
			# The sash is wide enough for a second pupil on the other side.
			# Leave the first pupil's position, task and stop state untouched.
			for other: String in actors:
				if other == actor:
					continue
				var occupied := _flat(actors[other].occupancy_position())
				if occupied.distance_to(_flat(point)) < PASSING_DISTANCE + HANDLE_RADIUS:
					point.z = 2.0 * _position("window").z - point.z
					break

		if pupil.is_standing():
			var moved := not goal.is_finite() or _flat(goal).distance_to(_flat(point)) > 0.19
			var needs_route: bool = moved or not pupil.is_walking()
			if not pupil.is_walking() and _in_reach(pupil.global_position, point, mode, spacing):
				pupil.stop_walking()
				return true
			var partner := target if mode == "handoff" else ""
			if retry <= 0.0 and (needs_route or pupil.stalled_seconds > 0.38 or _blocked_ahead(actor, partner)):
				goal = point
				var route := _plan(actor, _flat(pupil.global_position), point, mode, spacing)
				if mode == "place" and route.is_empty() and no_route == 0.0 and _worktops.has(target):
					route = _other_drop_route(actor, target, id, _flat(pupil.global_position))
					goal = _deliveries[actor]["point"]
				if route.is_empty():
					pupil.stop_walking()
					no_route += 0.28
					if no_route > 2.0 and (no_route > 5.0 or not _another_pupil_walking(actor)):
						return false
					retry = 0.28
				else:
					no_route = 0.0
					pupil.set_route(route)
					retry = 0.22

		await get_tree().physics_frame
		var delta := get_physics_process_delta_time()
		elapsed += delta
		retry -= delta
	return false


func _another_pupil_walking(actor: String) -> bool:
	for other: String in actors:
		if other != actor and actors[other].is_walking():
			return true
	return false


func _other_drop_route(actor: String, target: String, id: String, origin: Vector2) -> PackedVector2Array:
	# Free space near the middle of a desk may be beyond arm's reach. Keep
	# the requested surface and let the world fit the item at an accessible edge.
	var rect: Rect2 = _worktops[target]["rect"]
	var corners := [rect.position, rect.end, Vector2(rect.position.x, rect.end.y), Vector2(rect.end.x, rect.position.y)]
	corners.sort_custom(func(a: Vector2, b: Vector2): return origin.distance_squared_to(a) < origin.distance_squared_to(b))
	for corner: Vector2 in corners:
		var point: Vector3 = _world.place_near(target, id, Vector3(corner.x, 0.0, corner.y))
		if not point.is_finite() or point.distance_to(_deliveries[actor]["point"]) < 0.04:
			continue
		var route := _plan(actor, origin, point, "place")
		if not route.is_empty():
			_deliveries[actor]["point"] = point
			return route
	return PackedVector2Array()


func _build_map(colliders: Array) -> void:
	_grid.region = Rect2i(Vector2i.ZERO, Vector2i((WALK_AREA.size / CELL).floor()) + Vector2i.ONE)
	_grid.cell_size = Vector2.ONE * CELL
	_grid.offset = WALK_AREA.position
	_grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	_grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
	_grid.default_estimate_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
	_grid.update()
	for entry: Dictionary in colliders:
		if not entry.has("pos") or not entry.has("size"):
			continue
		var id := str(entry.get("id", ""))
		var at := _vector(entry["pos"])
		var size := _vector(entry["size"])
		var low := at - size * 0.5
		var high := at + size * 0.5
		if id == "floor":
			_floor = high.y
			continue
		if low.y >= 1.42 or high.y <= 0.044:
			continue
		if id == "chair_3_2":
			_chairs["leo"] = Vector3(at.x, 0, at.z)
		elif id == "chair_4_1":
			_chairs["max"] = Vector3(at.x, 0, at.z)
		var footprint := Rect2(_flat(low), _flat(size))
		if id in ["teacher_desk", "robot_lab"] or id.begins_with("desk_"):
			_worktops[id] = {"rect": footprint, "height": high.y}
		if id == "door":
			_door_index = _obstacles.size()
		_obstacles.append({"rect": footprint, "low": low.y, "high": high.y})
		_blocked.append(Rect2() if id == "door" else footprint.grow(CLEARANCE))

	var safe := WALK_AREA.grow(-CLEARANCE)
	for x in range(_grid.region.size.x):
		for z in range(_grid.region.size.y):
			var cell := Vector2i(x, z)
			var point := _grid.get_point_position(cell)
			var solid := not safe.has_point(point)
			if not solid:
				for rect: Rect2 in _blocked:
					if rect.has_point(point):
						solid = true
						break
			if solid:
				_grid.set_point_solid(cell)
	_sync_door()


func _sync_door() -> void:
	if _door_index < 0:
		return
	var box: AABB = _world.box_for("door")
	var panel := Rect2(_flat(box.position), _flat(box.size))
	var blocked := panel.grow(CLEARANCE)
	if _blocked[_door_index] == blocked:
		return
	# Only restore cells we marked ourselves. The jambs and walls stay solid.
	for cell: Vector2i in _door_cells:
		_grid.set_point_solid(cell, false)
	_door_cells.clear()
	_blocked[_door_index] = blocked
	_obstacles[_door_index]["rect"] = panel
	var first := _cell(blocked.position)
	var last := _cell(blocked.end)
	for x in range(first.x, last.x + 1):
		for z in range(first.y, last.y + 1):
			var cell := Vector2i(x, z)
			if _walkable(cell) and blocked.has_point(_grid.get_point_position(cell)):
				_grid.set_point_solid(cell)
				_door_cells.append(cell)


func _spawn(id: String, label: String, desired: Vector2) -> void:
	var pupil = PUPIL.new()
	pupil.configure(id, label, "res://assets/kids/%s.glb" % id)
	var where := desired
	var occupied := _moving_discs(id)
	var seat: Vector3 = _chairs.get(id, Vector3.INF)
	var sit_at_start := false
	if seat.is_finite():
		var chair_side := -signf(seat.x)
		var exit_hint := _flat(seat) + Vector2(chair_side * 0.53, 0.16)
		var seat_exit := _nearest_cell(exit_hint, occupied, false)
		if seat_exit != Vector2i(-1, -1):
			var exit_point := _grid.get_point_position(seat_exit)
			sit_at_start = exit_point.distance_to(_flat(seat)) < 0.70
			if sit_at_start:
				where = exit_point
				_chair_exits[id] = Vector3(where.x, _floor + 0.005, where.y)
	if not sit_at_start:
		var cell := _nearest_cell(desired, occupied, false)
		if cell != Vector2i(-1, -1):
			where = _grid.get_point_position(cell)
	pupil.position = Vector3(where.x, _floor + 0.005, where.y)
	pupil.rotation.y = PI
	actors[id] = pupil
	pupil.pose_updated.connect(_on_pupil_pose_updated.bind(id))
	add_child(pupil)
	if sit_at_start:
		var shift: Vector3 = seat - pupil.global_position
		shift.y = 0.0
		pupil.set_seated(true, shift, true)
		pupil.look_at_point(_front_focus)


func _plan(actor: String, origin: Vector2, goal: Vector3, mode: String, spacing: float = 0.0) -> PackedVector2Array:
	var dynamic := _moving_discs(actor)
	var overlays := _apply_discs(dynamic)
	var start := _nearest_cell(origin, dynamic, true)
	var path := PackedVector2Array()
	if start != Vector2i(-1, -1):
		var target := _flat(goal)
		var hint := _cell(target)
		var radius := spacing + 0.09 if mode == "handoff" else _radius(mode, goal.y)
		var steps := ceili(radius / CELL) + 1
		var item_action := mode == "take" or mode == "place"
		var proximity := 2.30 if item_action or mode == "seat" or mode == "handle" else 1.65
		var toward_teacher := Vector2.ZERO
		if mode == "handoff" and is_instance_valid(_player):
			toward_teacher = target.direction_to(_flat(_player.global_position))
		var start_gap := origin.distance_to(_grid.get_point_position(start))
		var best: float = INF
		for x in range(hint.x - steps, hint.x + steps + 1):
			for z in range(hint.y - steps, hint.y + steps + 1):
				var cell := Vector2i(x, z)
				if not _walkable(cell):
					continue
				var point := _grid.get_point_position(cell)
				var distance := point.distance_to(target)
				if mode == "take" and distance < 0.245:
					continue
				# This grid has no diagonals. Discard cells that cannot beat the
				# best route even before testing arm clearance or running A*.
				var offset := (cell - start).abs()
				var cost_estimate := distance * proximity
				var end := point
				if mode == "handoff":
					# In a narrow aisle the right distance can fall between
					# two cells. Check a short step onto the meeting circle.
					if absf(distance - spacing) > CELL * 0.75:
						continue
					end = target + target.direction_to(point) * spacing
					if not WALK_AREA.grow(-CLEARANCE).has_point(end) or not _clear_walk(point, end, dynamic):
						end = point
					if absf(end.distance_to(target) - spacing) > 0.052 or not _can_meet(end, target, spacing):
						continue
					cost_estimate = point.distance_to(end) + absf(end.distance_to(target) - spacing) * 3.0
					# Prefer a side view for the teacher so one pupil does not
					# hide the catch. Don't take a long detour for a better view.
					var overlap := absf(target.direction_to(end).dot(toward_teacher))
					cost_estimate += smoothstep(0.10, 0.73, overlap) * 1.05
				if start_gap + (offset.x + offset.y) * CELL + cost_estimate >= best:
					continue
				# A table edge can fall between grid cells. Finish with one short,
				# collision-checked step instead of extending the pupil's reach.
				if mode != "handoff" and distance > radius - 0.025:
					if not item_action or distance > radius - 0.025 + CELL:
						continue
					end = target.move_toward(point, radius - 0.025)
					if not WALK_AREA.grow(-CLEARANCE).has_point(end) or not _clear_walk(point, end, dynamic):
						continue
				if item_action and not _clear_reach(end, goal):
					continue
				if mode == "give" and not _clear_reach(end, goal + Vector3.UP * HANDOFF_HEIGHT):
					continue
				var candidate := _grid.get_point_path(start, cell)
				if candidate.is_empty():
					continue
				var route_length := start_gap + (candidate.size() - 1) * CELL
				if route_length + cost_estimate < best:
					best = route_length + cost_estimate
					path = candidate
					if end != point:
						path.append(end)

	for cell: Vector2i in overlays:
		_grid.set_point_solid(cell, false)
	return _smooth_route(origin, path, dynamic)


func _smooth_route(origin: Vector2, path: PackedVector2Array, dynamic: Array[Vector2]) -> PackedVector2Array:
	var smooth := PackedVector2Array()
	var index: int = 0
	while index < path.size():
		var last := path.size() - 1
		while last >= index and not _clear_walk(origin, path[last], dynamic):
			last -= 1
		if last < index:
			return PackedVector2Array()
		origin = path[last]
		smooth.append(origin)
		index = last + 1
	return smooth


func _blocked_ahead(actor: String, partner := "") -> bool:
	var pupil = actors[actor]
	var origin := _flat(pupil.global_position)
	var direction: Vector2 = pupil.walking_direction()
	if _door_index >= 0 and _hits_rect(origin, origin + direction * 0.40, _blocked[_door_index]):
		return true
	# A stationary receiver is already accounted for when planning the
	# route. Don't replan the final step just because they are now close.
	for center: Vector2 in _moving_discs(actor, partner):
		var offset := center - origin
		if offset.length_squared() < PASSING_LOOKAHEAD * PASSING_LOOKAHEAD and direction.dot(offset.normalized()) > 0.74:
			return true
	return false


func _moving_discs(actor: String, partner := "") -> Array[Vector2]:
	var result: Array[Vector2] = []
	for other: String in actors:
		if other != actor and other != partner:
			result.append(_flat(actors[other].occupancy_position()))
	if is_instance_valid(_player):
		result.append(_flat(_player.global_position))
	return result


func _apply_discs(discs: Array[Vector2]) -> Array[Vector2i]:
	var changed: Array[Vector2i] = []
	var radius := PASSING_DISTANCE + DYNAMIC_PADDING
	var range_cells := ceili(radius / CELL) + 1
	for disc: Vector2 in discs:
		var pivot := _cell(disc)
		for x in range(pivot.x - range_cells, pivot.x + range_cells + 1):
			for z in range(pivot.y - range_cells, pivot.y + range_cells + 1):
				var cell := Vector2i(x, z)
				if _walkable(cell) and _grid.get_point_position(cell).distance_squared_to(disc) < radius * radius:
					_grid.set_point_solid(cell)
					changed.append(cell)
	return changed


func _nearest_cell(point: Vector2, discs: Array[Vector2], connected: bool) -> Vector2i:
	var pivot := _cell(point)
	var best: float = INF
	var result := Vector2i(-1, -1)
	for x in range(pivot.x - 4, pivot.x + 5):
		for z in range(pivot.y - 4, pivot.y + 5):
			var cell := Vector2i(x, z)
			if not _walkable(cell):
				continue
			var center := _grid.get_point_position(cell)
			var distance := center.distance_squared_to(point)
			if distance >= best:
				continue
			if connected and not _clear_walk(point, center, discs):
				continue
			if not connected and _inside_disc(center, discs):
				continue
			best = distance
			result = cell
	return result


func _inside_disc(point: Vector2, discs: Array[Vector2]) -> bool:
	for center: Vector2 in discs:
		if center.distance_squared_to(point) < PASSING_DISTANCE * PASSING_DISTANCE:
			return true
	return false


func _clear_walk(from: Vector2, to: Vector2, discs: Array[Vector2]) -> bool:
	for rect: Rect2 in _blocked:
		if _hits_rect(from, to, rect):
			return false
	for center: Vector2 in discs:
		var nearest := Geometry2D.get_closest_point_to_segment(center, from, to)
		var squared_radius := PASSING_DISTANCE * PASSING_DISTANCE
		if nearest.distance_squared_to(center) < squared_radius:
			var leaving := nearest.is_equal_approx(from) and to.distance_squared_to(center) > squared_radius
			if not leaving:
				return false
	return true


func _clear_reach(origin: Vector2, goal: Vector3) -> bool:
	var destination := _flat(goal)
	for obstacle: Dictionary in _obstacles:
		var rect: Rect2 = obstacle["rect"]
		if rect.grow(0.015).has_point(destination):
			continue  # The target can sit on this support.
		if float(obstacle["high"]) < goal.y - 0.14 or float(obstacle["low"]) > maxf(goal.y, 0.89) + 0.05:
			continue
		if _hits_rect(origin, destination, rect):
			return false
	return true


func _hits_rect(from: Vector2, to: Vector2, rect: Rect2) -> bool:
	var direction := to - from
	var entry: float = 0.0
	var exit: float = 1.0
	for axis in range(2):
		if absf(direction[axis]) < 0.00001:
			if from[axis] < rect.position[axis] or from[axis] > rect.end[axis]:
				return false
		else:
			var first := (rect.position[axis] - from[axis]) / direction[axis]
			var last := (rect.end[axis] - from[axis]) / direction[axis]
			entry = maxf(entry, minf(first, last))
			exit = minf(exit, maxf(first, last))
			if entry > exit:
				return false
	return true


func _walkable(cell: Vector2i) -> bool:
	return _grid.region.has_point(cell) and not _grid.is_point_solid(cell)


func _cell(point: Vector2) -> Vector2i:
	return Vector2i(((point - _grid.offset) / CELL).round())


func _flat(point: Vector3) -> Vector2:
	return Vector2(point.x, point.z)


func _vector(values: Array) -> Vector3:
	return Vector3(float(values[0]), float(values[1]), float(values[2]))


func _physics_process(_delta: float) -> void:
	if _world == null:
		return
	_sync_door()
	for actor: String in actors:
		actors[actor].has_payload = not _held_item(actor).is_empty()


func _on_pupil_pose_updated(delta: float, actor: String) -> void:
	var handoff: HANDOFF = _handoffs.get(actor)
	if handoff != null and handoff.sharing:
		# The two sets of palms follow one world-space pose during contact.
		# Neither pupil's normal carry anchor owns the model until they part.
		handoff.fit_hands(actor)
		return
	var held := _held_item(actor)
	if held.is_empty():
		_payload_blends.erase(actor)
		actors[actor].track_payload(Vector3.INF, Vector3.ONE * 0.10)
	else:
		_update_payload(actor, held, delta)


func _process(_delta: float) -> void:
	if _world == null:
		return
	var shown := _held_item("teacher")
	for actor: String in actors:
		var pupil = actors[actor]
		if is_busy(actor):
			continue
		if showing and not shown.is_empty() and pupil.can_follow_prop():
			var item: Dictionary = _world.items[shown]
			var model: Node3D = item["node"]
			pupil.look_at_point(model.global_position + model.global_basis.y * item["size"].y * 0.5)
			continue
		if Time.get_ticks_msec() < int(_attention.get(actor, 0)):
			continue
		if pupil.attend_lesson(actors, lesson_target, _teacher_focus() if is_instance_valid(_player) else _front_focus):
			continue
		if not shown.is_empty():
			var object := _position(shown)
			if object.is_finite() and pupil.global_position.distance_to(object) < 4.2:
				pupil.look_at_point(object + Vector3.UP * 0.15)
				continue
		if pupil.is_seated():
			var focus := _front_focus
			if is_instance_valid(_player):
				var to_teacher := _flat(_player.global_position - pupil.occupancy_position())
				var front := _flat(pupil.global_basis.z)
				if to_teacher.dot(front) > 0.15 and to_teacher.length() < 5.8:
					focus = _teacher_focus()
			pupil.look_at_point(focus)
		elif is_instance_valid(_player) and pupil.global_position.distance_to(_player.global_position) < 5.2:
			pupil.look_at_point(_teacher_focus())
		else:
			pupil.clear_focus()


func _update_payload(actor: String, id: String, delta: float) -> void:
	var pupil = actors[actor]
	var item: Dictionary = _world.items[id]
	var model := item.get("node") as Node3D
	if not is_instance_valid(model):
		_payload_blends.erase(actor)
		return

	var size: Vector3 = item["size"]
	var placing := _placements.has(actor)
	var blend: Dictionary = _payload_blends.get(actor, {})
	var fresh := str(blend.get("id", "")) != id
	var frame: Transform3D = pupil.global_transform
	if fresh or (not placing and bool(blend.get("placing", false))):
		blend = {
			"id": id, "elapsed": 0.0, "from": frame.affine_inverse() * model.global_transform,
		}
		_payload_blends[actor] = blend
	blend["placing"] = placing
	blend["elapsed"] = minf(float(blend["elapsed"]) + delta, PICKUP_SECONDS)
	pupil.set_payload_frame(size, float(_prop_turn.get(id, 0.0)), fresh)

	var attached := not placing and float(blend["elapsed"]) >= PICKUP_SECONDS
	if placing:
		var move: Dictionary = _placements[actor]
		var drop_table: Dictionary = _worktops.get(move["target"], {})
		move["elapsed"] = float(move["elapsed"]) + delta
		var t := smoothstep(0.0, PLACE_SECONDS, float(move["elapsed"]))
		var start: Transform3D = move["from"]
		var end: Vector3 = move["to"]
		var turn := smoothstep(0.52, 1.0, t)
		var orientation := start.basis.orthonormalized().slerp(Basis.IDENTITY, turn)
		var arc := 0.12 if drop_table.is_empty() else 0.023
		var settle := Transform3D(orientation, start.origin.lerp(end, t) + Vector3.UP * sin(t * PI) * arc)
		settle.origin.y += _worktop_lift(settle, size, drop_table, 0.0)
		model.global_transform = settle
	else:
		var basis: Basis = pupil.payload_basis()
		var base: Vector3 = pupil.carry_anchor.global_position - basis.y * size.y * 0.5
		var target := Transform3D(basis, base)
		var lift := _carry_lift(target, size, TABLE_CLEARANCE)
		pupil.lift_payload(lift)
		target.origin.y += lift
		if attached:
			model.global_transform = target
		else:
			# Blend in the pupil frame so translation and turns never trail behind.
			var source: Transform3D = blend["from"]
			var t := smoothstep(0.0, PICKUP_SECONDS, float(blend["elapsed"]))
			var pickup := (frame * source).interpolate_with(target, t)
			pickup.origin.y += _carry_lift(pickup, size, TABLE_CLEARANCE * t)
			model.global_transform = pickup
	pupil.track_payload(model.global_position + model.global_basis.y * size.y * 0.5, size, model.global_basis, attached)


func _carry_lift(pose: Transform3D, size: Vector3, clearance: float) -> float:
	# A pupil may receive a box while seated, or carry it past a third desk.
	# Neither desk is necessarily the pickup or drop-off surface.
	var lift := 0.0
	for table: Dictionary in _worktops.values():
		lift = maxf(lift, _worktop_lift(pose, size, table, clearance))
	return lift


func _payload_lowest_y(pose: Transform3D, size: Vector3) -> float:
	var middle := pose * (Vector3.UP * size.y * 0.5)
	var half_height := (pose.basis.transposed() * Vector3.UP).abs().dot(size * 0.5)
	return middle.y - half_height


func _worktop_gap(pose: Transform3D, size: Vector3, table: Dictionary) -> float:
	var middle := _flat(pose * (Vector3.UP * size.y * 0.5))
	var turn := pose.basis.transposed()
	var half := size * 0.5
	var extent := Vector2((turn * Vector3.RIGHT).abs().dot(half), (turn * Vector3.BACK).abs().dot(half))
	var rect: Rect2 = table["rect"]
	var separation := (rect.position - middle - extent).max(middle - extent - rect.end)
	return separation.max(Vector2.ZERO).length()


func _worktop_lift(pose: Transform3D, size: Vector3, table: Dictionary, clearance: float) -> float:
	if table.is_empty():
		return 0.0
	var gap := _worktop_gap(pose, size, table)
	var height: float = table["height"]
	var required := maxf(0.0, height + clearance - _payload_lowest_y(pose, size))
	return required * (1.0 - smoothstep(0.0, TABLE_LEAD, gap))
