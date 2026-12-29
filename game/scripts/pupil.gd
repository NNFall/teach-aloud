extends CharacterBody3D

signal pose_updated(delta: float)

const FACE = preload("res://scripts/pupil_face.gd")
const LIMB = preload("res://scripts/pupil_ik.gd")
const FEET = preload("res://scripts/pupil_feet.gd")

const RADIUS: float = 0.215
const WALK_SPEED: float = 1.52
const CARRY_SPEED: float = 1.14
const WAYPOINT_DISTANCE: float = 0.042
const CHAIR_SPEED: float = 1.18
const TURN_ACCELERATION := 36.0
const TURN_LIMIT := 5.4

var pupil_id: String
var display_name: String
var carry_anchor: Node3D
var has_payload: bool = false
var stalled_seconds: float = 0.0

var _body_shape: CollisionShape3D
var _model: Node3D
var _model_rest: Vector3
var _face = FACE.new()
var _feet = FEET.new()
var _curiosity_until: float = 0.0
var _pivots: Dictionary = {}
var _rest_angles: Dictionary = {}
var _route := PackedVector2Array()
var _waypoint: int = 0
var _speed: float = 0.0
var _stride: float = 0.0
var _travel := Vector3.ZERO
var _yaw_velocity := 0.0
var _turn_speed: float = 0.0
var _time: float = 0.0
var _reach_progress := 0.0
var _reach: float = 0.0
var _reach_target: float = 0.0
var _reach_height: float = 0.85
var _reach_contact := Vector3.INF
var _reach_size := Vector3.ONE * 0.10
var _reach_basis := Basis.IDENTITY
var _setting_down: bool = false
var _handoff := false
var _carried_contact := Vector3.INF
var _carried_size := Vector3.ONE * 0.10
var _carried_basis := Basis.IDENTITY
var _carry_heading: float = 0.0
var _carry_from_heading := 0.0
var _carry_turn := 1.0
var _carry_target_heading: float = 0.0
var _carry_locked: bool = false
var _sit: float = 0.0
var _seated: bool = false
var _seat_offset := Vector3.ZERO
var _hand: float = 0.0
var _hand_until: float = 0.0
var _point_until: float = 0.0
var _point: float = 0.0
var _speaking: bool = false
var _speech_start := -10.0
var _speech_blend := 0.0
var _volunteer_start := -10.0
var _listening_since := -10.0
var _listening_until := -10.0
var _listening_to := ""
var _chest_yaw := 0.0
var _listen_blend := 0.0
var _head_velocity := Vector3.ZERO
var _have_focus: bool = false
var _focus := Vector3.ZERO
var _have_facing: bool = false
var _facing := Vector3.ZERO


func configure(id: String, label: String, asset_path: String) -> void:
	pupil_id = id
	display_name = label
	name = label
	set_meta("id", id)
	collision_layer = 5
	collision_mask = 5
	motion_mode = MOTION_MODE_FLOATING
	safe_margin = 0.002

	var capsule := CapsuleShape3D.new()
	capsule.radius = RADIUS
	capsule.height = 1.30
	_body_shape = CollisionShape3D.new()
	_body_shape.position.y = 0.65
	_body_shape.shape = capsule
	add_child(_body_shape)

	carry_anchor = Node3D.new()
	carry_anchor.name = "CarryAnchor"
	carry_anchor.position = Vector3(0.0, 0.89, 0.27)
	add_child(carry_anchor)

	_model = _load_model(asset_path)
	add_child(_model)
	_model_rest = _model.position
	_face.setup(_model, id == "max")
	_feet.setup(_model, 1 if id == "max" else 0)
	for tag: String in ["Body", "Head", "ArmL", "ArmR", "ElbowL", "ElbowR", "HandL", "HandR", "GripL", "GripR"]:
		var joint := _model.find_child(tag, true, false) as Node3D
		if joint != null:
			_pivots[tag] = joint
			_rest_angles[tag] = joint.rotation
	_time = 0.6 if id == "max" else 0.0


func set_route(points: PackedVector2Array) -> void:
	_route = points
	_waypoint = 0
	_have_facing = false
	stalled_seconds = 0.0


func stop_walking() -> void:
	_route.clear()
	_waypoint = 0
	_speed = 0.0
	velocity = Vector3.ZERO
	stalled_seconds = 0.0


func is_walking() -> bool:
	return _waypoint < _route.size()


func walking_direction() -> Vector2:
	if not is_walking():
		return Vector2.ZERO
	var origin := Vector2(global_position.x, global_position.z)
	return origin.direction_to(_route[_waypoint])


func face_point(point: Vector3) -> void:
	_have_facing = true
	_facing = point


func look_at_point(point: Vector3) -> void:
	if not _have_focus or _focus.distance_squared_to(point) > 0.36:
		_curiosity_until = _time + 0.65
	_have_focus = true
	_focus = point


func can_follow_prop() -> bool:
	return _time >= _point_until and not is_walking() and _reach_target == 0.0


func attend_lesson(classmates: Dictionary, display: Vector3, teacher: Vector3) -> bool:
	# Explicit instructions, the item being shown, and work in progress
	# are handled first by Students. This only directs an idle pupil.
	if _speaking or _time < _hand_until:
		look_at_point(teacher)
		return true
	for id: String in classmates:
		var peer = classmates[id]
		if peer == self:
			continue
		# Wait until the palm is visible above the desk. A request to
		# speak gets a glance, but only a real reply prompts a nod.
		var offers: bool = peer._hand > 0.45 and peer._time - peer._volunteer_start < 1.25
		var replying: bool = peer._speaking and peer._time - peer._speech_start >= 0.08
		if not replying and not offers:
			continue
		if replying and (_listening_to != id or _time >= _listening_until):
			_listening_since = _time
		_listening_to = id if replying else ""
		_listening_until = _time + 0.23
		_watch_lesson(peer.eyes_transform().origin)
		return true
	if _time < _listening_until:
		return true
	if display.is_finite():
		_watch_lesson(display)
		return true
	return false


func _watch_lesson(point: Vector3) -> void:
	look_at_point(point)
	# In the aisle, turn on the spot for a speaker behind the shoulder.
	# Never redirect a route, a loaded pair of hands, or a seated pupil.
	if is_standing() and not is_walking() and not has_payload and _reach == 0.0:
		var offset := to_local(point)
		if absf(atan2(offset.x, offset.z)) > 1.43:
			face_point(point)


func clear_focus() -> void:
	_have_focus = false
	_have_facing = false


func eyes_transform() -> Transform3D:
	var head := _pivots.get("Head") as Node3D
	if head == null:
		return Transform3D(global_basis.orthonormalized(), global_position + Vector3.UP * 1.24)
	return Transform3D(head.global_basis.orthonormalized(), head.to_global(Vector3(0, 0.16, 0.12)))


func is_facing(point: Vector3) -> bool:
	var relative := point - global_position
	if Vector2(relative.x, relative.z).length() < 0.06:
		return true
	return absf(angle_difference(rotation.y, atan2(relative.x, relative.z))) < 0.26


func set_reaching(active: bool, height: float = 0.85) -> void:
	_reach_target = 1.0 if active else 0.0
	# Keep the original contact height through the return stroke. A floor
	# pickup otherwise loses the whole crouch on the very first release frame.
	if active:
		_reach_height = height


func set_reach_contact(
	point: Vector3, size: Vector3, object_basis: Basis, placing: bool = false, handoff: bool = false
) -> void:
	_reach_contact = point
	_reach_size = size
	_reach_basis = object_basis
	_setting_down = placing
	_handoff = handoff


func set_payload_frame(size: Vector3, heading: float, fresh: bool) -> void:
	_carried_size = size
	if fresh:
		_carry_heading = heading
		_carry_from_heading = heading
		_carry_turn = 1.0
	elif not is_equal_approx(heading, _carry_target_heading):
		_carry_from_heading = _carry_heading
		_carry_turn = 0.0
	_carry_target_heading = heading
	_update_grip()


func lift_payload(distance: float) -> void:
	carry_anchor.position.y += distance


func payload_basis() -> Basis:
	return global_basis.orthonormalized() * Basis(Vector3.UP, _carry_heading)


func track_payload(point: Vector3, size: Vector3, object_basis: Basis = Basis.IDENTITY, locked: bool = false) -> void:
	_carried_size = size
	_carry_locked = locked
	_carried_contact = to_local(point) if point.is_finite() else Vector3.INF
	_carried_basis = global_basis.inverse() * object_basis


func raise_hand(seconds: float = 3.2) -> void:
	if _time >= _hand_until:
		_volunteer_start = _time
	_hand_until = maxf(_hand_until, _time + seconds)


func lower_hand() -> void:
	_hand_until = 0.0


func point_for(seconds: float = 1.5) -> void:
	_point_until = _time + seconds


func set_speaking(active: bool, playback: AudioStreamPlayer = null) -> void:
	if active and not _speaking:
		_speech_start = _time
	_speaking = active
	_face.set_speech(playback if active else null)


func set_seated(active: bool, model_shift: Vector3 = Vector3.ZERO, immediate: bool = false) -> void:
	_seated = active
	if active:
		_seat_offset = model_shift
	if immediate:
		_sit = 1.0 if active else 0.0
		_animate(0.0)


func occupancy_position() -> Vector3:
	return global_position + _seat_offset * _chair_shift()


func is_standing() -> bool:
	return not _seated and _sit <= 0.001


func is_seated() -> bool:
	return _seated


func _load_model(path: String) -> Node3D:
	if ResourceLoader.exists(path):
		var scene := load(path) as PackedScene
		if scene != null:
			var model := scene.instantiate() as Node3D
			if model != null:
				return model

	# Keep development scenes usable before the character GLBs arrive.
	push_warning("Missing pupil model: %s" % path)
	var placeholder := Node3D.new()
	var shape := MeshInstance3D.new()
	var mesh := CapsuleMesh.new()
	mesh.radius = 0.19
	mesh.height = 1.28
	shape.mesh = mesh
	shape.position.y = 0.64
	var surface := StandardMaterial3D.new()
	surface.albedo_color = Color("#6787ae") if pupil_id == "leo" else Color("#bc7e6a")
	shape.material_override = surface
	placeholder.add_child(shape)
	return placeholder


func _physics_process(delta: float) -> void:
	_time += delta
	_step_route(delta)
	_animate(delta)


func _step_route(delta: float) -> void:
	var position_xz := Vector2(global_position.x, global_position.z)
	while is_walking():
		var tolerance := 0.012 if _waypoint == _route.size() - 1 else WAYPOINT_DISTANCE
		if position_xz.distance_to(_route[_waypoint]) >= tolerance:
			break
		_waypoint += 1

	var walking := is_walking() and is_standing()
	var direction := walking_direction() if walking else Vector2.ZERO
	if direction == Vector2.ZERO and _have_facing:
		direction = Vector2(_facing.x, _facing.z) - position_xz
	var before_yaw := rotation.y
	if direction.length_squared() > 0.001:
		_turn_to(atan2(direction.x, direction.y), delta)
	else:
		_yaw_velocity = 0.0
	var turn := angle_difference(before_yaw, rotation.y)
	_turn_speed = lerpf(_turn_speed, turn / delta, 1.0 - exp(-12.0 * delta))
	var motion := Vector2.ZERO

	if walking:
		var distance := position_xz.distance_to(_route[_waypoint])
		var cruise := CARRY_SPEED if has_payload else WALK_SPEED
		var forward := Vector2(sin(rotation.y), cos(rotation.y))
		var alignment := smoothstep(0.52, 0.98, direction.dot(forward))
		var wanted := cruise
		if _waypoint == _route.size() - 1:
			wanted = maxf(0.16, cruise * minf(distance / 0.30, 1.0))
		elif distance < 0.43:
			var next_heading := _route[_waypoint].direction_to(_route[_waypoint + 1])
			var bend := absf(direction.angle_to(next_heading))
			var braking := (1.0 - smoothstep(0.04, 0.43, distance)) * smoothstep(0.28, 1.70, bend)
			wanted *= lerpf(1.0, 0.25, braking)
		_speed = move_toward(_speed, wanted * alignment, 6.5 * delta)
		var frame_speed := minf(minf(_speed, cruise * alignment), distance / delta)
		# Complete the turn before taking a full step along the mapped aisle.
		velocity = Vector3(direction.x, 0, direction.y) * frame_speed
		move_and_slide()
		motion = Vector2(global_position.x, global_position.z) - position_xz
		if velocity.length() > 0.16 and motion.dot(direction) < frame_speed * delta * 0.30:
			stalled_seconds += delta
		else:
			stalled_seconds = 0.0
	else:
		_speed = 0.0
		velocity = Vector3.ZERO
		stalled_seconds = 0.0

	_travel = Vector3(motion.x, 0, motion.y) / delta


func _turn_to(yaw: float, delta: float) -> void:
	var error := angle_difference(rotation.y, yaw)
	# Reserve the distance required to brake to a stop. The half-frame
	# correction keeps the last step small at the end of a short turn.
	var half_step := 0.5 * TURN_ACCELERATION * delta
	var stopping_speed := sqrt(2.0 * TURN_ACCELERATION * absf(error) + half_step * half_step) - half_step
	var limit := 4.65 if has_payload else TURN_LIMIT
	var desired := minf(limit, stopping_speed) * signf(error)
	_yaw_velocity = move_toward(_yaw_velocity, desired, TURN_ACCELERATION * delta)
	var turn := _yaw_velocity * delta
	if absf(turn) >= absf(error) and turn * error >= 0.0:
		turn = error
		_yaw_velocity = 0.0
	rotation.y += turn


func _chair_shift() -> float:
	# The hips cross the aisle between the first and last footfalls. Leave
	# time to lean forward before standing, or settle onto the seat.
	return smoothstep(0.0, 0.89, _sit)


func _animate(delta: float) -> void:
	if _model == null:
		return
	var want_reach := _reach_target
	if _reach_contact.is_finite() and want_reach > 0.0:
		var local := to_local(_reach_contact)
		var toward := Vector2(local.x, local.z)
		if toward.length_squared() > 0.01:
			want_reach *= smoothstep(0.25, 0.91, toward.normalized().y)
	var return_speed := 3.1 if _handoff else 4.0
	_reach_progress = move_toward(_reach_progress, want_reach, delta * (3.85 if want_reach > 0.0 else return_speed))
	if _reach_progress == 0.0 and _reach_target == 0.0:
		_handoff = false
	_reach = smoothstep(0.0, 1.0, _reach_progress)
	_sit = move_toward(_sit, 1.0 if _seated else 0.0, delta * CHAIR_SPEED)
	var crouch := clampf((0.72 - (_reach_height - global_position.y)) * 1.58, 0.0, 1.0) * _reach
	var seat_blend := smoothstep(0.58, 0.97, _sit)
	var seat_lowering := lerpf(0.044 * smoothstep(0.02, 0.20, _sit), 0.085, seat_blend)
	var seat_transition := smoothstep(0.30, 0.78, _sit) * (1.0 - smoothstep(0.78, 1.0, _sit))
	var slide := _chair_shift()
	var local_seat_shift := global_basis.inverse() * _seat_offset * slide
	_body_shape.position = Vector3(0, 0.65, 0) + local_seat_shift
	var high_surface := smoothstep(0.52, 0.75, _reach_height - global_position.y)
	var size := _carried_size if has_payload and _carried_contact.is_finite() else _reach_size
	var large_load := smoothstep(0.20, 0.38, maxf(size.x, size.z))
	if has_payload and _carried_contact.is_finite():
		# Aiming at the floor does not mean the box is down yet. Bend the
		# knees first; fold at the waist only as the bin clears the chin.
		var bottom := _carried_contact.y - _carried_size.y * 0.5
		high_surface = maxf(high_surface, smoothstep(0.06, 0.30, bottom))
	var upright_reach := high_surface * large_load
	var advance: float = 0.0
	if _reach_contact.is_finite() and _reach > 0.001:
		var extension := to_local(_reach_contact).z
		var forward_scale := lerpf(1.0, 0.52 if _setting_down else 0.80, upright_reach)
		advance = clampf((extension - 0.42) * 0.66, 0.0, 0.132) * _reach * forward_scale
	if not is_standing():
		_feet.chair_step(delta, global_position, _seat_offset, rotation.y, _sit)
	else:
		_feet.advance(delta, global_position, rotation.y, _travel, _turn_speed, has_payload)
	_stride = _feet.effort
	var hand_wanted := 1.0 if _time < _hand_until and not has_payload and _stride < 0.15 else 0.0
	_hand = move_toward(_hand, hand_wanted, delta * 2.6)
	var point_wanted := 1.0 if _time < _point_until and not has_payload and _stride < 0.15 else 0.0
	_point = move_toward(_point, point_wanted, delta * 3.5)
	var hand := smoothstep(0.0, 1.0, _hand)
	var point := smoothstep(0.0, 1.0, _point)
	_speech_blend = lerpf(_speech_blend, 1.0 if _speaking else 0.0, 1.0 - exp(-10.0 * delta))
	var stride_width := 0.026 if not has_payload else 0.020
	var sway: float = _feet.sway * stride_width
	var bob: float = _feet.bob * 0.020 - _stride * 0.031
	_model.position = _model_rest + local_seat_shift + Vector3(
		sway, bob - advance * 0.21 - seat_lowering - crouch * 0.27, advance)
	_model.position.y -= _feet.fit_hips(delta)
	_feet.apply(rotation.y)
	var seated_sway := sin(_time * 1.07) * seat_blend * 0.015
	var reach_lean := 0.22
	if _reach_contact.is_finite() and _reach > 0.001:
		var extension := to_local(_reach_contact).z
		reach_lean += clampf((extension - 0.28) * 0.94, 0.0, 0.27)
	reach_lean = lerpf(reach_lean, 0.10 if _setting_down else 0.23, upright_reach)
	if _handoff:
		# Two heads approach the same point. A small part needs far less
		# waist flexion than reaching across a desk for an identical part.
		reach_lean = lerpf(0.15, reach_lean, large_load)
	var torso_pitch := (0.044 if has_payload else 0.092) * _stride + _reach * reach_lean + crouch * 0.53 + seat_transition * 0.31
	var torso_turn := clampf(_turn_speed * (0.015 if has_payload else 0.024), -0.11, 0.11)
	var reach: Vector2 = _feet.reach
	var counter_turn := (reach.x - reach.y) * (0.021 if has_payload else 0.068)
	var torso_roll: float = -_feet.sway * (0.031 if has_payload else 0.068)
	var work := maxf(_reach, 1.0 if has_payload else 0.0)
	var at_rest := (1.0 - _stride) * (1.0 - work)
	var rest_sway := sin(_time * 1.58) * 0.012 * at_rest
	var attentive := at_rest * (1.0 - seat_transition)
	var listening := _time < _listening_until and not _speaking
	_listen_blend = lerpf(_listen_blend, float(listening), 1.0 - exp(-8.0 * delta))
	var twist := _follow_gaze(delta, attentive)
	var breath := sin(_time * (1.65 if pupil_id == "leo" else 1.47)) * 0.009
	var response: float = attentive * (breath + _speech_blend * (0.058 + 0.027 * _face.emphasis)
		+ hand * 0.035 + _listen_blend * 0.038)
	_joint("Body", Vector3(torso_pitch + response, counter_turn + torso_turn + twist,
		torso_roll + rest_sway + seated_sway - hand * 0.043 - twist * 0.071))

	var work_upper := lerpf(-0.88, -1.04 + crouch * 0.79, _reach)
	var work_elbow := lerpf(-0.92, -0.31 + crouch * 0.28, _reach)
	var balance := torso_turn * 0.7
	var seat_arms := -0.27 * seat_transition - 0.13 * seat_blend
	# Keep the lower arm on the near side of the desk as the shoulders turn.
	var left_swing := reach.x * 0.37 + balance + seat_arms - minf(twist, 0.0) * seat_blend * 0.95
	var right_swing := reach.y * 0.37 - balance + seat_arms + maxf(twist, 0.0) * seat_blend * 0.95
	_joint("ArmL", Vector3(lerpf(left_swing, work_upper, work), 0, lerpf(0.048, -0.08, work)))
	var arm_right := lerpf(lerpf(right_swing, work_upper, work), -1.38, point)
	_joint("ArmR", Vector3(lerpf(arm_right, -2.52, hand), 0, lerpf(lerpf(-0.048, 0.08, work), -0.19, hand)))
	var elbow_left := -0.16 - _stride * 0.11 + minf(reach.x, 0.0) * 0.27
	var elbow_right := -0.16 - _stride * 0.11 + minf(reach.y, 0.0) * 0.27
	_joint("ElbowL", Vector3(lerpf(elbow_left, work_elbow, work), 0, 0))
	_joint("ElbowR", Vector3(lerpf(lerpf(elbow_right, work_elbow, work), -0.58, hand), 0, 0))
	# Relaxed palms face the thighs. The wrist opens as an arm is raised.
	var palm_turn := (1.0 - work) * 1.17
	_joint("HandL", Vector3(reach.x * (1.0 - work) * 0.07, -palm_turn, 0))
	_joint("HandR", Vector3(reach.y * (1.0 - work) * 0.07, palm_turn * (1.0 - hand),
		sin(_time * 7.0) * hand * 0.09))
	_raise_beside_desk(hand, seat_blend * (1.0 - work) * (1.0 - point))
	_carry_turn = minf(1.0, _carry_turn + delta / 0.30)
	_carry_heading = lerp_angle(_carry_from_heading, _carry_target_heading, smoothstep(0.0, 1.0, _carry_turn))
	_update_grip()
	if delta > 0.0:
		pose_updated.emit(delta)
	if _have_focus and point > 0.0 and not has_payload:
		_point_at_focus(point * (1.0 - hand) * (1.0 - work))
	var contact := _reach if _handoff else smoothstep(0.10, 0.86, _reach)
	_fit_hands(1.0 if has_payload else contact)
	var chin_guard := large_load if has_payload else upright_reach * _reach
	var attention := _attention_point()
	_aim_head(delta, chin_guard, attention)
	_animate_face(delta, attention)


func _joint(tag: String, offset: Vector3) -> void:
	var node := _pivots.get(tag) as Node3D
	if node != null:
		var rest: Vector3 = _rest_angles[tag]
		node.rotation = rest + offset


func _follow_gaze(delta: float, available: float) -> float:
	# The eyes lead, followed by the head and then the shoulders. Do not
	# rotate the character root: seated feet and the aisle exit stay fixed.
	var target := 0.0
	if _have_focus and not is_walking() and (_seated or absf(_yaw_velocity) < 0.05):
		var offset := global_basis.inverse() * (_focus - occupancy_position())
		var yaw := atan2(offset.x, offset.z)
		var visible := 1.0 - smoothstep(1.76, 2.58, absf(yaw))
		target = clampf(yaw * 0.34, -0.54, 0.54) * visible
	var follow := (target - _chest_yaw) * (1.0 - exp(-5.0 * delta))
	_chest_yaw += clampf(follow, -delta * 1.65, delta * 1.65)
	return _chest_yaw * available


func _point_at_focus(weight: float) -> void:
	var arm := _pivots.get("ArmR") as Node3D
	var elbow := _pivots.get("ElbowR") as Node3D
	var hand := _pivots.get("HandR") as Node3D
	if arm == null or elbow == null or hand == null:
		return
	var toward := arm.global_position.direction_to(_focus)
	var visible := smoothstep(-0.15, 0.45, toward.dot(global_basis.z))
	var arm_span := (elbow.position.length() + hand.position.length()) * 0.96
	LIMB.solve(arm, elbow, hand.position, arm.global_position + toward * arm_span,
		global_basis * Vector3(-0.45, -1.0, 0.0), weight * visible)


func _raise_beside_desk(hand: float, seated: float) -> void:
	# Swing the elbow out beside the chair first. The ordinary forward
	# arc of a standing volunteer would take the palm through the desk.
	var weight := seated * smoothstep(0.0, 0.18, hand) * (1.0 - smoothstep(0.60, 1.0, hand))
	if weight <= 0.001:
		return
	var arm := _pivots.get("ArmR") as Node3D
	var elbow := _pivots.get("ElbowR") as Node3D
	var wrist := _pivots.get("HandR") as Node3D
	if arm == null or elbow == null or wrist == null:
		return
	var lift := Vector3(-0.26 - sin(PI * hand) * 0.11, lerpf(0.62, 1.16, hand), 0.056)
	LIMB.solve(arm, elbow, wrist.position, occupancy_position() + global_basis * lift,
		global_basis * Vector3(-0.76, -0.75, -0.43), weight)


func _attention_point() -> Vector3:
	if not is_walking() or not is_standing():
		return _focus if _have_focus else Vector3.INF
	# Follow the aisle with the eyes first. A previous object or the
	# teacher can otherwise hold the neck at its limit for the entire walk.
	var ahead := walking_direction()
	if _waypoint + 1 < _route.size():
		var distance := Vector2(global_position.x, global_position.z).distance_to(_route[_waypoint])
		var next := _route[_waypoint].direction_to(_route[_waypoint + 1])
		ahead = ahead.lerp(next, (1.0 - smoothstep(0.04, 0.57, distance)) * 0.48).normalized()
	return global_position + Vector3(ahead.x * 1.8, 1.05, ahead.y * 1.8)


func _aim_head(delta: float, upright_reach: float, attention: Vector3) -> void:
	var head := _pivots.get("Head") as Node3D
	if head == null:
		return
	var rest: Vector3 = _rest_angles["Head"]
	var body := head.get_parent_node_3d()
	var wanted := rest + Vector3(
		sin(_time * 1.9) * 0.026 * (1.0 - _stride) - body.rotation.x * _stride * 0.55,
		sin(_time * 1.2) * 0.047 * (1.0 - _stride), -body.rotation.z * _stride * 0.81)
	if attention.is_finite():
		var direction := body.global_basis.inverse() * (attention - (head.global_position + Vector3.UP * 0.18))
		var horizontal := Vector2(direction.x, direction.z).length()
		if horizontal > 0.035:
			var last_pitch := lerpf(0.44, 0.14 if _setting_down else 0.20, upright_reach)
			wanted.x = rest.x - clampf(atan2(direction.y, horizontal), -last_pitch, 0.44)
			var yaw_limit := lerpf(0.88, 0.47, upright_reach)
			var yaw := atan2(direction.x, direction.z)
			if absf(yaw) > 2.3 and absf(_yaw_velocity) > 0.15:
				yaw = absf(yaw) * signf(_yaw_velocity)
			elif not _have_facing and not is_walking():
				# When the teacher crosses directly behind the pupil, release
				# the gaze instead of snapping from one shoulder to the other.
				yaw *= 1.0 - smoothstep(1.75, 2.84, absf(yaw))
			wanted.y = rest.y + clampf(yaw, -yaw_limit, yaw_limit)

	var talking := _time - _speech_start
	var nod := smoothstep(0.02, 0.16, talking) * (1.0 - smoothstep(0.16, 0.41, talking))
	var accent: float = _speech_blend * (0.016 * sin(talking * 5.2) + 0.080 * nod + 0.046 * _face.emphasis)
	var heard := _time - _listening_since
	var acknowledge := smoothstep(0.39, 0.60, heard) * (1.0 - smoothstep(0.60, 0.89, heard))
	var listen := clampf((_curiosity_until - _time) * 1.85, 0.0, 1.0)
	var relaxed := (1.0 - _stride) * (1.0 - upright_reach)
	wanted.x += (accent + acknowledge * _listen_blend * 0.083) * relaxed
	wanted.z += (_speech_blend * 0.031 + listen * 0.065 + _listen_blend * 0.038) * relaxed * (-1.0 if pupil_id == "max" else 1.0)
	# Limit head speed in the room as well as relative to the shoulders.
	# The turn can already contribute most of the allowed angular speed.
	var correction := ((wanted - head.rotation) * 11.0).limit_length(4.5)
	_head_velocity = _head_velocity.lerp(correction, 1.0 - exp(-26.0 * delta))
	_head_velocity.y = clampf(_head_velocity.y, -6.5 - _yaw_velocity, 6.5 - _yaw_velocity)
	head.rotation += _head_velocity * delta


func _animate_face(delta: float, attention: Vector3) -> void:
	var head := _pivots.get("Head") as Node3D
	if head == null:
		return
	var gaze := Vector2.ZERO
	if attention.is_finite():
		var local := head.to_local(attention) - Vector3(0, 0.19, 0.11)
		var toward := local.normalized()
		var visible := smoothstep(-0.70, 0.12, toward.z)
		gaze = Vector2(toward.x * 0.010, toward.y * 0.006) * visible
	var curiosity := clampf((_curiosity_until - _time) * 2.0, 0.0, 1.0)
	var expression := maxf(curiosity, _speech_blend * 0.52 + _hand * 0.26 + _listen_blend * 0.42)
	_face.tick(delta, _time, gaze, expression)


func _update_grip() -> void:
	var shoulder_sway: float = _feet.sway * 0.006
	var depth := absf(cos(_carry_heading)) * _carried_size.z + absf(sin(_carry_heading)) * _carried_size.x
	var size_factor := smoothstep(0.12, 0.32, depth)
	var rear := lerpf(0.175, 0.222, size_factor)
	# A diagonal bin has a longer projected depth. Draw the centre in
	# during a turn so both hands can reach around the near corner.
	rear -= absf(sin(2.0 * _carry_heading)) * size_factor * 0.046
	var torso := _pivots.get("Body") as Node3D
	if torso != null:
		# Send the bin forward with the chest during a squat. Its rear
		# edge otherwise cuts into the sweater before lowering starts.
		rear += size_factor * smoothstep(0.17, 0.62, torso.rotation.x) * 0.097
	carry_anchor.position = _model.position + Vector3(shoulder_sway, 0.864 - _reach * 0.085, rear + depth * 0.5)


func _fit_hands(weight: float) -> void:
	var interest := _reach_contact
	var rotation_basis := _reach_basis
	if has_payload:
		if _carry_locked:
			interest = carry_anchor.global_position
			rotation_basis = payload_basis()
		elif _carried_contact.is_finite():
			interest = to_global(_carried_contact)
			rotation_basis = global_basis * _carried_basis
	if not interest.is_finite() or weight <= 0.001:
		return
	var size := _carried_size if has_payload else _reach_size
	var object_frame := rotation_basis.orthonormalized()
	var axes := object_frame.transposed()
	var cross_width := (axes * global_basis.x).abs().dot(size)
	var front_depth := (axes * global_basis.z).abs().dot(size)
	var wide_box := minf(size.x, size.z) >= 0.26 and size.y >= 0.12
	var span := minf(cross_width * (0.46 if has_payload else 0.39), 0.218)
	var near_edge := front_depth * (0.435 if has_payload else 0.49)
	var grip_line := -global_basis.z * near_edge
	var limit := size * 0.5
	for side: String in ["L", "R"]:
		var shoulder := _pivots.get("Arm" + side) as Node3D
		var elbow := _pivots.get("Elbow" + side) as Node3D
		var wrist := _pivots.get("Hand" + side) as Node3D
		var grip := _pivots.get("Grip" + side) as Node3D
		if shoulder == null or elbow == null or wrist == null or grip == null:
			continue
		var sign := 1.0 if side == "L" else -1.0
		var pole := global_basis * Vector3(sign * 0.52, -0.78, 0.08)
		if wide_box:
			# Find the nearest side wall, including while the bin turns. Aim
			# the palm at that wall and solve the arm to the wrist, not the
			# middle of the hand. The upper rim overhangs the sides slightly.
			var outside := axes * global_basis * Vector3(sign * (cross_width * 0.5 + 0.10), 0, -front_depth * 0.36)
			var wall := outside.clamp(-limit, limit)
			var inward := object_frame * (wall - outside).normalized()
			var up := -global_basis.z.slide(inward).normalized()
			var hand_basis := Basis(up.cross(inward), up, inward)
			var wrist_target := interest + object_frame * wall - hand_basis * grip.position
			# During a quarter turn, slide along the wall to stay within
			# arm's reach instead of letting the fingers detach at 45 degrees.
			var to_arm := shoulder.global_position - wrist_target
			var arm_length := elbow.position.length() + wrist.position.length() - 0.003
			var tangent := to_arm.slide(inward)
			var normal := to_arm.dot(inward)
			var available := sqrt(maxf(0.0, arm_length * arm_length - normal * normal))
			var correction := axes * (tangent - tangent.limit_length(available))
			wrist_target += object_frame * ((wall + correction).clamp(-limit, limit) - wall)
			LIMB.solve(shoulder, elbow, wrist.position, wrist_target, pole, weight)
			wrist.global_basis = wrist.global_basis.orthonormalized().slerp(hand_basis, weight)
			continue
		var contact := axes * (grip_line + global_basis.x * span * sign)
		var target := interest + object_frame * contact.clamp(-limit, limit)
		LIMB.solve(shoulder, elbow, wrist.position + grip.position, target, pole, weight)
