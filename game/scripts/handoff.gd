extends RefCounted

# Owned by the sender's command queue. Both pupils share this one object
# until the exchange finishes or either participant asks to stop.
const OFFER_SECONDS := 0.39
const REACH_DELAY := 0.12
const CONTACT_SECONDS := 0.13
const RELEASE_SECONDS := 0.095

var sender: String
var recipient: String
var sharing := false
var _students
var _token: int
var _giver
var _receiver
var _id: String
var _model: Node3D
var _size: Vector3
var _spacing: float


func _init(students, actor: String, target: String, token: int) -> void:
	_students = students
	sender = actor
	recipient = target
	_token = token
	_giver = students.actors[actor]
	_receiver = students.actors[target]


static func spacing(size: Vector3) -> float:
	# A cube fits between the palms. A parts bin needs room for its long
	# side, even if the teacher has just asked for a quarter turn.
	return lerpf(0.71, 0.91, smoothstep(0.12, 0.36, maxf(size.x, size.z)))


func pass_item(id: String) -> String:
	_id = id
	var failure := _ownership_error()
	if not failure.is_empty():
		return failure
	var item: Dictionary = _students._world.items[id]
	_model = item["node"]
	_size = item["size"]
	_spacing = spacing(_size)
	for pupil in [_giver, _receiver]:
		pupil.lower_hand()
		pupil.point_for(0.0)
	_receiver.look_at_point(_model.global_position + Vector3.UP * _size.y * 0.5)
	if not await _students._get_up(sender, _token):
		return "I can't get up yet."
	if _receiver.is_seated() and _students._chair_exit_occupied(recipient):
		# The pickup may have brought the sender right beside this chair.
		# Never shepherd the teacher away or stand through their collision.
		var seat: Vector2 = _students._flat(_receiver.occupancy_position())
		var exit: Vector2 = _students._flat(_receiver.global_position)
		var here: Vector2 = _students._flat(_giver.global_position)
		if here.distance_to(Geometry2D.get_closest_point_to_segment(here, seat, exit)) < _students.PASSING_DISTANCE:
			await _students._make_room_to_stand(sender, recipient, _token)
	if not _current():
		return ""
	if not await _students._get_up(recipient, _token):
		return "%s can't get up yet." % _receiver.display_name
	var approached: bool = await _students._approach(sender, recipient, id, "handoff", _token)
	if not _current():
		return ""
	failure = _ownership_error()
	if not failure.is_empty():
		return failure
	if not approached:
		return "I can't get close enough."

	# Finish both turns before extending either arm. A look at the other
	# pupil precedes the shift of attention to the actual object.
	_giver.face_point(_receiver.global_position)
	_receiver.face_point(_giver.global_position)
	_giver.look_at_point(_receiver.eyes_transform().origin)
	_receiver.look_at_point(_giver.eyes_transform().origin)
	var elapsed := 0.0
	while _current() and elapsed < 1.1 and not _facing():
		await _students.get_tree().physics_frame
		elapsed += _students.get_physics_process_delta_time()
	await _students._pause(sender, _token, 0.14)
	if not _current():
		return ""
	if not _ready_to_pass():
		return "I can't get close enough."
	return await _offer()


func _offer() -> String:
	var start := _model.global_transform
	var middle: Vector3 = _giver.global_position.lerp(_receiver.global_position, 0.5)
	middle.y += 0.90
	var shared := Transform3D(start.basis, middle - start.basis.y * _size.y * 0.5)
	shared.origin.y += _students._carry_lift(shared, _size, _students.TABLE_CLEARANCE)
	middle = shared * (Vector3.UP * _size.y * 0.5)
	_giver.look_at_point(middle)
	_receiver.look_at_point(middle)
	_giver.set_reach_contact(middle, _size, shared.basis, true, true)
	_giver.set_reaching(true, shared.origin.y)
	sharing = true
	var elapsed := 0.0
	var offered := false
	while _current() and elapsed < OFFER_SECONDS + CONTACT_SECONDS:
		await _students.get_tree().physics_frame
		if not _current():
			return ""
		var failure := _ownership_error()
		if not failure.is_empty():
			return failure
		if not _ready_to_pass():
			return "I can't get close enough."
		elapsed += _students.get_physics_process_delta_time()
		if not offered and elapsed >= REACH_DELAY:
			offered = true
			_receiver.set_reach_contact(middle, _size, shared.basis, false, true)
			_receiver.set_reaching(true, shared.origin.y)
		var t := smoothstep(0.0, OFFER_SECONDS, elapsed)
		var pose := start.interpolate_with(shared, t)
		pose.origin.y += sin(PI * t) * 0.018
		pose.origin.y += _students._carry_lift(pose, _size, _students.TABLE_CLEARANCE)
		_model.global_transform = pose

	if not _current() or not _in_both_pairs_of_hands():
		return "I can't reach it."
	if not _students._world.transfer_item(_id, sender, recipient):
		return "I couldn't pass it."
	# Preserve the item's orientation in the room. The pupils face each
	# other, so copying the sender's local heading would spin it by 180°.
	var local_forward: Vector3 = _receiver.global_basis.inverse() * shared.basis.z
	_students._prop_turn[_id] = atan2(local_forward.x, local_forward.z)
	_giver.has_payload = false
	_receiver.has_payload = true
	_receiver.set_reaching(false)
	_students.handed_over.emit(sender, recipient, _id)
	await _students._pause(sender, _token, RELEASE_SECONDS)
	if not _current():
		return ""
	_giver.set_reaching(false)
	_unlink()
	await _students._pause(sender, _token, _students.PICKUP_SECONDS + 0.12)
	if _current():
		_giver.look_at_point(_receiver.eyes_transform().origin)
		_receiver.look_at_point(_giver.eyes_transform().origin)
		for actor in [sender, recipient]:
			_students._attention[actor] = Time.get_ticks_msec() + 850
	return ""


func fit_hands(actor: String) -> void:
	var pupil = _students.actors[actor]
	if _students._holder(_id) == actor:
		var pose := _model.global_transform
		pupil.track_payload(pose * (Vector3.UP * _size.y * 0.5), _size, pose.basis)
	else:
		pupil.track_payload(Vector3.INF, _size)


func _in_both_pairs_of_hands() -> bool:
	# Check the actual rig once at the hold, after the IK has settled.
	# A stalled animation must never transfer an item across empty space.
	var half := _size * 0.5
	for pupil in [_giver, _receiver]:
		for tag in ["GripL", "GripR"]:
			var palm := pupil.find_child(tag, true, false) as Node3D
			if palm == null:
				return false
			var local := _model.to_local(palm.global_position) - Vector3.UP * half.y
			if local.distance_to(local.clamp(-half, half)) > 0.035:
				return false
	return true


func _ownership_error() -> String:
	if _id.is_empty() or _students._holder(_id) != sender:
		return "I don't have it."
	if not _students._held_item(recipient).is_empty():
		return "Their hands are full."
	return ""


func _current() -> bool:
	return _students._current(sender, _token) and _students._current(recipient, _token)


func _facing() -> bool:
	return _giver.is_facing(_receiver.global_position) and _receiver.is_facing(_giver.global_position)


func _ready_to_pass() -> bool:
	return _facing() and _giver.is_standing() and _receiver.is_standing() and _students._in_reach(
		_giver.global_position, _receiver.global_position, "handoff", _spacing)


func _unlink() -> void:
	# Resume normal carrying smoothly from the current shared pose. This
	# also handles a stop on either side of the ownership change.
	if sharing:
		sharing = false
		_students._payload_blends.erase(sender)
		_students._payload_blends.erase(recipient)


func end() -> void:
	_unlink()
	_receiver.set_reaching(false)
	_receiver.stop_walking()
