extends Node3D

signal finished(actor: String, success: bool, message: String)

const PUPIL = preload("res://scripts/pupil.gd")
const WALK_AREA := Rect2(-4.25, -4.4, 8.5, 10.3)
const CELL: float = 0.14
const CLEARANCE: float = 0.258
const PASSING_DISTANCE: float = 0.48
const DYNAMIC_PADDING: float = 0.018
const PASSING_LOOKAHEAD: float = 0.96
const HAND_REACH: float = 0.93
const GIVE_REACH: float = 0.96
const QUEUE_LIMIT: int = 8
const PLACE_SECONDS: float = 0.41
const PICKUP_SECONDS: float = 0.23
const TABLE_LEAD: float = 0.30
const TABLE_CLEARANCE: float = 0.026

var actors: Dictionary = {}
var _world
var _player: Node3D
var _grid := AStarGrid2D.new()
var _obstacles: Array[Dictionary] = []
var _blocked: Array[Rect2] = []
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
var _pickup_worktops: Dictionary = {}
var _drop_worktops: Dictionary = {}
var _payload_blends: Dictionary = {}


func setup(world, player: Node3D) -> void:
	_world = world
	_player = player
	_build_map(world.layout.get("colliders", []))
	var teacher_seat: Array = world.layout.get("seat", [])
	if teacher_seat.size() == 3:
		_front_focus = _vector(teacher_seat) + Vector3.UP * 1.35
	_spawn("leo", "Leo", Vector2(-0.88, -0.91))
	_spawn("mia", "Mia", Vector2(0.84, 0.73))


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
		pupil.set_speaking(value, _speech_playback() if value else null)
		if value and is_instance_valid(_player) and not is_busy(actor):
			_focus_on_teacher(actor)


func _speech_playback() -> AudioStreamPlayer:
	var voice := get_parent().get_node_or_null("Voice")
	if voice != null:
		for child: Node in voice.get_children():
			var audio := child as AudioStreamPlayer
			if audio != null and audio.playing and audio.stream is AudioStreamWAV:
				return audio
	return null


func _focus_on_teacher(actor: String) -> void:
	var pupil = actors[actor]
	var point := _teacher_focus()
	pupil.look_at_point(point)
	if not pupil.is_seated():
		pupil.face_point(point)
	_attention[actor] = Time.get_ticks_msec() + 1800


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
			if not await _approach(actor, target if not target.is_empty() else id, "", "move", token):
				return "I can't get there."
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
	if not await _approach(actor, id, "", "take", token):
		failure = _cannot_take(actor, id)
		return failure if not failure.is_empty() else "I can't reach it."
	var pupil = actors[actor]
	var point := _position(id)
	var item: Dictionary = _world.items[id]
	var size: Vector3 = item["size"]
	var mesh: Node3D = item["node"]
	await _reach(actor, point, token, size, mesh.global_basis)
	if not _current(actor, token):
		return ""
	failure = _cannot_take(actor, id)
	if not failure.is_empty():
		return failure
	point = _position(id)
	if not _in_reach(pupil.global_position, point, "take"):
		return "I can't reach it."
	if not _world.claim(id, actor):
		failure = _cannot_take(actor, id)
		return failure if not failure.is_empty() else "I can't take it."
	pupil.has_payload = true
	_pickup_worktops[actor] = _pickup_worktop(mesh.global_transform, size)
	_prop_turn.erase(id)
	pupil.set_reaching(false)
	await _pause(actor, token, 0.26)
	return ""


func _place(actor: String, id: String, target: String, token: int) -> String:
	if id.is_empty() or _holder(id) != actor:
		return "I don't have it."
	if not _world.has_target(target):
		return "Where should I put it?"
	_drop_worktops[actor] = _worktops.get(target, {})
	if not await _approach(actor, target, id, "place", token):
		return "I can't put it there."
	var pupil = actors[actor]
	var point := _action_position(target, id, "place")
	var size: Vector3 = _world.items[id]["size"]
	await _reach(actor, point, token, size, Basis.IDENTITY, true)
	if not _current(actor, token):
		return ""
	point = _action_position(target, id, "place")
	if _holder(id) != actor:
		return "I don't have it."
	if not _in_reach(pupil.global_position, point, "place"):
		return "I can't put it there."
	var item: Dictionary = _world.items[id]
	var model: Node3D = item["node"]
	_placements[actor] = {"from": model.global_transform, "to": point, "elapsed": 0.0}
	await _pause(actor, token, PLACE_SECONDS + 0.050)
	if not _current(actor, token):
		return ""
	var latest := _action_position(target, id, "place")
	if _holder(id) != actor:
		return "I don't have it."
	if not _in_reach(pupil.global_position, latest, "place") or latest.distance_to(point) > 0.045:
		return "There's no room now."
	_placements.erase(actor)
	_drop_worktops.erase(actor)
	_world.release_item(id, latest)
	pupil.has_payload = false
	pupil.set_reaching(false)
	await _pause(actor, token, 0.17)
	return ""


func _give(actor: String, id: String, target: String, token: int) -> String:
	if id.is_empty() or _holder(id) != actor:
		return "I don't have it."
	if target == actor or (target != "teacher" and not actors.has(target)):
		return "Who should I give it to?"
	if not _held_item(target).is_empty():
		return "Your hands are full." if target == "teacher" else "Their hands are full."
	if not await _approach(actor, target, "", "give", token):
		return "I can't get close enough."
	var pupil = actors[actor]
	var point := _position(target)
	await _reach(actor, point + Vector3.UP * 0.95, token)
	if not _current(actor, token):
		return ""
	point = _position(target)
	if not _in_reach(pupil.global_position, point, "give"):
		return "I can't get close enough."
	if not _held_item(target).is_empty():
		return "Your hands are full." if target == "teacher" else "Their hands are full."
	if not _world.transfer_item(id, actor, target):
		return "I couldn't give it to you."
	pupil.has_payload = false
	pupil.set_reaching(false)
	return ""


func _sit(actor: String, token: int) -> String:
	var pupil = actors[actor]
	if pupil.is_seated():
		return ""
	if not _held_item(actor).is_empty():
		return "I need to put this down."
	if not _chair_exits.has(actor) or not await _approach(actor, actor, "", "seat", token):
		return "I can't reach my chair."
	if not _current(actor, token):
		return ""
	var seat: Vector3 = _chairs[actor]
	var forward: Vector3 = pupil.global_position + Vector3.FORWARD
	pupil.face_point(forward)
	pupil.look_at_point(seat + Vector3.FORWARD * 2.0 + Vector3.UP)
	await _pause(actor, token, 0.50)
	if not _current(actor, token):
		return ""
	var shift: Vector3 = seat - pupil.global_position
	shift.y = 0.0
	pupil.set_seated(true, shift)
	await _pause(actor, token, 0.63)
	return ""


func _get_up(actor: String, token: int) -> bool:
	var pupil = actors[actor]
	if pupil.is_seated():
		var elapsed: float = 0.0
		while _chair_exit_occupied(actor):
			if not _current(actor, token) or elapsed > 2.4:
				return false
			await get_tree().physics_frame
			elapsed += get_physics_process_delta_time()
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
	_finish(actor, true, "I stopped.")
	actors[actor].lower_hand()


func _finish(actor: String, success: bool, message: String) -> void:
	_queues.erase(actor)
	_placements.erase(actor)
	_drop_worktops.erase(actor)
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
		return "Mia has it." if holder == "mia" else "Leo has it."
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
		return _world.place_position(target, id)
	if mode == "seat":
		return _chair_exits.get(target, Vector3.INF)
	return _position(target)


func _radius(mode: String, height: float) -> float:
	if mode == "give":
		return GIVE_REACH
	if mode == "seat":
		return 0.078
	if (mode == "take" or mode == "place") and height < _floor + 0.16:
		return 0.73
	return HAND_REACH


func _in_reach(origin: Vector3, destination: Vector3, mode: String) -> bool:
	if not destination.is_finite():
		return false
	if _flat(origin).distance_to(_flat(destination)) > _radius(mode, destination.y):
		return false
	if mode == "take" or mode == "place":
		return destination.y - origin.y <= 1.38 and _clear_reach(_flat(origin), destination)
	return true


func _approach(actor: String, target: String, id: String, mode: String, token: int) -> bool:
	var pupil = actors[actor]
	pupil.lower_hand()
	if not await _get_up(actor, token):
		return false
	var goal := Vector3.INF
	var elapsed: float = 0.0
	var retry: float = 0.0
	var no_route: float = 0.0
	while _current(actor, token) and elapsed < 27.0:
		if mode == "take" and not _cannot_take(actor, target).is_empty():
			return false
		if mode == "place" and _holder(id) != actor:
			return false
		var point := _action_position(target, id, mode)
		if not point.is_finite():
			return false

		if pupil.is_standing():
			var moved := not goal.is_finite() or _flat(goal).distance_to(_flat(point)) > 0.19
			var needs_route: bool = moved or not pupil.is_walking()
			if retry <= 0.0 and (needs_route or pupil.stalled_seconds > 0.38 or _blocked_ahead(actor)):
				if not pupil.is_walking() and _in_reach(pupil.global_position, point, mode):
					pupil.stop_walking()
					return true
				goal = point
				var route := _plan(actor, _flat(pupil.global_position), point, mode)
				if route.is_empty():
					pupil.stop_walking()
					no_route += 0.28
					if no_route > 2.0:
						return false
					retry = 0.28
				else:
					no_route = 0.0
					pupil.set_route(route)
					retry = 0.22
			elif not pupil.is_walking() and _in_reach(pupil.global_position, point, mode):
				return true

		await get_tree().physics_frame
		var delta := get_physics_process_delta_time()
		elapsed += delta
		retry -= delta
	return false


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
			_chairs["mia"] = Vector3(at.x, 0, at.z)
		var footprint := Rect2(_flat(low), _flat(size))
		if id == "teacher_desk" or id.begins_with("desk_"):
			_worktops[id] = {"rect": footprint, "height": high.y}
		_obstacles.append({"rect": footprint, "low": low.y, "high": high.y})
		_blocked.append(footprint.grow(CLEARANCE))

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


func _plan(actor: String, origin: Vector2, goal: Vector3, mode: String) -> PackedVector2Array:
	var dynamic := _moving_discs(actor)
	var overlays := _apply_discs(dynamic)
	var start := _nearest_cell(origin, dynamic, true)
	var path := PackedVector2Array()
	if start != Vector2i(-1, -1):
		var target := _flat(goal)
		var hint := _cell(target)
		var radius := _radius(mode, goal.y)
		var steps := ceili(radius / CELL) + 1
		var best: float = INF
		for x in range(hint.x - steps, hint.x + steps + 1):
			for z in range(hint.y - steps, hint.y + steps + 1):
				var cell := Vector2i(x, z)
				if not _walkable(cell):
					continue
				var point := _grid.get_point_position(cell)
				var distance := point.distance_to(target)
				if distance > radius - 0.025 or (mode == "take" and distance < 0.245):
					continue
				if (mode == "take" or mode == "place") and not _clear_reach(point, goal):
					continue
				var proximity := 2.30 if mode in ["take", "place", "seat"] else 1.65
				var cost_estimate := distance * proximity
				if point.distance_to(origin) + cost_estimate >= best:
					continue
				var candidate := _grid.get_point_path(start, cell)
				if candidate.is_empty():
					continue
				var route_length := origin.distance_to(candidate[0]) + (candidate.size() - 1) * CELL
				if route_length + cost_estimate < best:
					best = route_length + cost_estimate
					path = candidate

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


func _blocked_ahead(actor: String) -> bool:
	var pupil = actors[actor]
	var origin := _flat(pupil.global_position)
	var direction: Vector2 = pupil.walking_direction()
	for center: Vector2 in _moving_discs(actor):
		var offset := center - origin
		if offset.length_squared() < PASSING_LOOKAHEAD * PASSING_LOOKAHEAD and direction.dot(offset.normalized()) > 0.74:
			return true
	return false


func _moving_discs(actor: String) -> Array[Vector2]:
	var result: Array[Vector2] = []
	for other: String in actors:
		if other != actor:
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
	for actor: String in actors:
		actors[actor].has_payload = not _held_item(actor).is_empty()


func _on_pupil_pose_updated(delta: float, actor: String) -> void:
	var held := _held_item(actor)
	if held.is_empty():
		_payload_blends.erase(actor)
		_pickup_worktops.erase(actor)
		actors[actor].track_payload(Vector3.INF, Vector3.ONE * 0.10)
	else:
		_update_payload(actor, held, delta)


func _process(_delta: float) -> void:
	if _world == null:
		return
	var shown := _held_item("teacher")
	for actor: String in actors:
		var pupil = actors[actor]
		if is_busy(actor) or Time.get_ticks_msec() < int(_attention.get(actor, 0)):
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
	var drop_table: Dictionary = _drop_worktops.get(actor, {})
	if placing:
		var move: Dictionary = _placements[actor]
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
		var pickup_table: Dictionary = _pickup_worktops.get(actor, {})
		var lift_at_source := _worktop_lift(target, size, pickup_table, TABLE_CLEARANCE)
		var lift := maxf(lift_at_source, _worktop_lift(target, size, drop_table, TABLE_CLEARANCE))
		pupil.lift_payload(lift)
		target.origin.y += lift
		if attached:
			model.global_transform = target
			if not pickup_table.is_empty() and _worktop_gap(target, size, pickup_table) >= TABLE_LEAD:
				_pickup_worktops.erase(actor)
		else:
			# Blend in the pupil frame so translation and turns never trail behind.
			var source: Transform3D = blend["from"]
			var t := smoothstep(0.0, PICKUP_SECONDS, float(blend["elapsed"]))
			var pickup := (frame * source).interpolate_with(target, t)
			pickup.origin.y += maxf(
				_worktop_lift(pickup, size, pickup_table, TABLE_CLEARANCE * t),
				_worktop_lift(pickup, size, drop_table, TABLE_CLEARANCE * t),
			)
			model.global_transform = pickup
	pupil.track_payload(model.global_position + model.global_basis.y * size.y * 0.5, size, model.global_basis, attached)


func _pickup_worktop(pose: Transform3D, size: Vector3) -> Dictionary:
	for id: String in _worktops:
		var table: Dictionary = _worktops[id]
		var height: float = table["height"]
		if absf(_payload_lowest_y(pose, size) - height) < 0.044 and _worktop_gap(pose, size, table) <= 0.001:
			return table
	return {}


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
