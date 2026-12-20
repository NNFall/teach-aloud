extends CharacterBody3D

signal pose_updated(delta: float)

const FACE = preload("res://scripts/pupil_face.gd")
const LIMB = preload("res://scripts/pupil_ik.gd")
const FEET = preload("res://scripts/pupil_feet.gd")

const RADIUS: float = 0.215
const WALK_SPEED: float = 1.52
const CARRY_SPEED: float = 1.14
const WAYPOINT_DISTANCE: float = 0.042
const STEP_CYCLE: float = 0.88
const CHAIR_SPEED: float = 1.65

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
var _gait: float = 0.0
var _stride: float = 0.0
var _travel := Vector3.ZERO
var _turn_speed: float = 0.0
var _time: float = 0.0
var _reach: float = 0.0
var _reach_target: float = 0.0
var _reach_height: float = 0.85
var _reach_contact := Vector3.INF
var _reach_size := Vector3.ONE * 0.10
var _reach_basis := Basis.IDENTITY
var _setting_down: bool = false
var _carried_contact := Vector3.INF
var _carried_size := Vector3.ONE * 0.10
var _carried_basis := Basis.IDENTITY
var _carry_heading: float = 0.0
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
	_face.setup(_model, id == "mia")
	_feet.setup(_model)
	for tag: String in ["Body", "Head", "ArmL", "ArmR", "ElbowL", "ElbowR", "HandL", "HandR", "GripL", "GripR", "LegL", "LegR", "KneeL", "KneeR"]:
		var joint := _model.find_child(tag, true, false) as Node3D
		if joint != null:
			_pivots[tag] = joint
			_rest_angles[tag] = joint.rotation
	_time = 0.6 if id == "mia" else 0.0


func set_route(points: PackedVector2Array) -> void:
	_route = points
	_waypoint = 0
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
	_reach_height = height


func set_reach_contact(point: Vector3, size: Vector3, object_basis: Basis, placing: bool = false) -> void:
	_reach_contact = point
	_reach_size = size
	_reach_basis = object_basis
	_setting_down = placing


func set_payload_frame(size: Vector3, heading: float, fresh: bool) -> void:
	_carried_size = size
	_carry_target_heading = heading
	if fresh:
		_carry_heading = heading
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
	_hand_until = maxf(_hand_until, _time + seconds)


func lower_hand() -> void:
	_hand_until = 0.0


func point_for(seconds: float = 1.5) -> void:
	_point_until = _time + seconds


func set_speaking(active: bool, playback: AudioStreamPlayer = null) -> void:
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
	return not _seated and _sit < 0.04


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
		rotation.y = rotate_toward(rotation.y, atan2(direction.x, direction.y), delta * 5.6)
	var turn := angle_difference(before_yaw, rotation.y)
	_turn_speed = lerpf(_turn_speed, turn / delta, 1.0 - exp(-12.0 * delta))
	var motion := Vector2.ZERO

	if walking:
		var distance := position_xz.distance_to(_route[_waypoint])
		var cruise := CARRY_SPEED if has_payload else WALK_SPEED
		var forward := Vector2(sin(rotation.y), cos(rotation.y))
		var alignment := clampf((direction.dot(forward) - 0.35) / 0.65, 0.0, 1.0)
		var wanted := cruise
		if _waypoint == _route.size() - 1:
			wanted = maxf(0.30, cruise * minf(distance / 0.34, 1.0))
		elif distance < 0.31:
			var next_heading := _route[_waypoint].direction_to(_route[_waypoint + 1])
			var bend := absf(direction.angle_to(next_heading))
			wanted *= lerpf(1.0, 0.58, minf(bend / PI, 1.0))
		_speed = move_toward(_speed, wanted * alignment, 6.5 * delta)
		var frame_speed := minf(_speed, distance / delta)
		# Complete the turn before taking a full step along the mapped aisle.
		velocity = Vector3(direction.x, 0, direction.y) * frame_speed * alignment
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
	var pivot_steps := absf(turn) * 0.13 if is_standing() else 0.0
	_gait += (motion.length() + pivot_steps) * TAU / STEP_CYCLE
	var stride_target := minf((_travel.length() + absf(_turn_speed) * 0.11) / WALK_SPEED, 1.0) if is_standing() else 0.0
	_stride = move_toward(_stride, stride_target, delta * 5.6)


func _chair_shift() -> float:
	return smoothstep(0.10, 0.69, _sit)


func _animate(delta: float) -> void:
	if _model == null:
		return
	_reach = move_toward(_reach, _reach_target, delta * 4.7)
	_sit = move_toward(_sit, 1.0 if _seated else 0.0, delta * CHAIR_SPEED)
	var hand_wanted := 1.0 if _time < _hand_until and not has_payload and _stride < 0.15 else 0.0
	_hand = move_toward(_hand, hand_wanted, delta * 3.4)
	var point_wanted := 1.0 if _time < _point_until and not has_payload and _stride < 0.15 else 0.0
	_point = move_toward(_point, point_wanted, delta * 5.2)
	var hop := absf(cos(_gait))
	var step := sin(_gait) * _stride
	var crouch := clampf((0.72 - (_reach_height - global_position.y)) * 1.58, 0.0, 1.0) * _reach
	var bob := hop * _stride * 0.023 + sin(_time * 2.45) * 0.004
	var seat_blend := smoothstep(0.40, 1.0, _sit)
	var seat_transition := sin(_sit * PI)
	var slide := _chair_shift()
	var seat_step := sin(slide * TAU) * seat_transition
	var local_seat_shift := global_basis.inverse() * _seat_offset * slide
	_body_shape.position = Vector3(0, 0.65, 0) + local_seat_shift
	var standing_bob := maxf(bob, 0.0) - _stride * 0.022
	var high_surface := smoothstep(0.52, 0.75, _reach_height - global_position.y)
	var large_load := smoothstep(0.20, 0.38, maxf(_reach_size.x, _reach_size.z))
	var upright_reach := high_surface * large_load
	var advance: float = 0.0
	if _reach_contact.is_finite() and _reach > 0.001:
		var extension := to_local(_reach_contact).z
		var forward_scale := lerpf(1.0, 0.52 if _setting_down else 0.80, upright_reach)
		advance = clampf((extension - 0.42) * 0.66, 0.0, 0.132) * _reach * forward_scale
	var lean_shift := Vector3(0, -advance * 0.21, advance)
	_model.position = _model_rest + local_seat_shift + lean_shift + Vector3(0, standing_bob - seat_blend * 0.085 - crouch * 0.27, 0)
	var seated_sway := sin(_time * 1.07) * seat_blend * 0.029
	var reach_lean := 0.22
	if _reach_contact.is_finite() and _reach > 0.001:
		var extension := to_local(_reach_contact).z
		reach_lean += clampf((extension - 0.28) * 0.94, 0.0, 0.27)
	reach_lean = lerpf(reach_lean, 0.10 if _setting_down else 0.23, upright_reach)
	var torso_pitch := 0.061 * _stride + _reach * reach_lean + crouch * 0.53 + seat_transition * 0.31
	var torso_turn := clampf(_turn_speed * 0.028, -0.15, 0.15)
	_joint("Body", Vector3(torso_pitch, sin(_gait) * _stride * 0.07 + torso_turn, sin(_time * 1.58) * 0.022 + seated_sway))
	_joint("LegL", Vector3(lerpf(step * 0.50 - crouch * 0.93, -1.56, seat_blend) - seat_transition * 0.12, 0, seat_step * 0.14))
	_joint("LegR", Vector3(lerpf(-step * 0.50 - crouch * 0.93, -1.56, seat_blend) + seat_transition * 0.12, 0, -seat_step * 0.14))
	_joint("KneeL", Vector3(lerpf(maxf(0.0, step) * 0.59 + crouch * 1.43, 1.52, seat_blend), 0, 0))
	_joint("KneeR", Vector3(lerpf(maxf(0.0, -step) * 0.59 + crouch * 1.43, 1.52, seat_blend), 0, 0))
	_feet.tick(delta, global_position.y, rotation.y, seat_blend, crouch, global_basis * lean_shift)

	var work := maxf(_reach, 1.0 if has_payload else 0.0)
	var work_upper := lerpf(-0.88, -1.04 + crouch * 0.79, _reach)
	var work_elbow := lerpf(-0.92, -0.31 + crouch * 0.28, _reach)
	var balance := torso_turn * 0.7
	var seat_arms := -0.27 * seat_transition - 0.13 * seat_blend
	_joint("ArmL", Vector3(lerpf(-step * 0.36 + balance + seat_arms, work_upper, work), 0, -0.08 * work))
	var arm_right := lerpf(lerpf(step * 0.36 - balance + seat_arms, work_upper, work), -1.38, _point)
	_joint("ArmR", Vector3(lerpf(arm_right, -2.52, _hand), 0, lerpf(0.08 * work, -0.19, _hand)))
	_joint("ElbowL", Vector3(lerpf(-0.11, work_elbow, work), 0, 0))
	_joint("ElbowR", Vector3(lerpf(lerpf(-0.11, work_elbow, work), -0.58, _hand), 0, 0))
	_joint("HandL", Vector3.ZERO)
	_joint("HandR", Vector3(0, 0, sin(_time * 7.0) * _hand * 0.09))
	_carry_heading = lerp_angle(_carry_heading, _carry_target_heading, 1.0 - exp(-16.0 * delta))
	_update_grip()
	if delta > 0.0:
		pose_updated.emit(delta)
	_fit_hands(1.0 if has_payload else smoothstep(0.10, 0.86, _reach))
	var chin_guard := large_load if has_payload else upright_reach * _reach
	_aim_head(delta, chin_guard)
	_animate_face(delta)


func _joint(tag: String, offset: Vector3) -> void:
	var node := _pivots.get(tag) as Node3D
	if node != null:
		var rest: Vector3 = _rest_angles[tag]
		node.rotation = rest + offset


func _aim_head(delta: float, upright_reach: float) -> void:
	var head := _pivots.get("Head") as Node3D
	if head == null:
		return
	var rest: Vector3 = _rest_angles["Head"]
	var wanted := rest + Vector3(sin(_time * 1.9) * 0.026, sin(_time * 1.2) * 0.047, 0.0)
	if _have_focus:
		var parent := head.get_parent_node_3d()
		var direction := parent.global_basis.inverse() * (_focus - (head.global_position + Vector3.UP * 0.13))
		var horizontal := Vector2(direction.x, direction.z).length()
		if horizontal > 0.035:
			var last_pitch := lerpf(0.44, 0.14 if _setting_down else 0.20, upright_reach)
			wanted.x = rest.x - clampf(atan2(direction.y, horizontal), -last_pitch, 0.44)
			var yaw_limit := lerpf(0.88, 0.47, upright_reach)
			wanted.y = rest.y + clampf(atan2(direction.x, direction.z), -yaw_limit, yaw_limit)
	if _speaking:
		wanted.x += sin(_time * 9.0) * 0.038 + sin(_time * 3.3) * 0.02
	head.rotation = head.rotation.lerp(wanted, 1.0 - exp(-10.0 * delta))


func _animate_face(delta: float) -> void:
	var head := _pivots.get("Head") as Node3D
	if head == null:
		return
	var gaze := Vector2.ZERO
	if _have_focus:
		var local := head.to_local(_focus) - Vector3(0, 0.16, 0.12)
		var behind := absf(local.z) + 0.14
		var forward_bias := global_basis.inverse() * (_focus - head.global_position)
		var heading := forward_bias.x / (absf(forward_bias.z) + 0.22)
		var side := clampf(local.x / behind + heading * 0.25, -1.0, 1.0)
		var up := clampf(local.y / behind, -1.0, 1.0)
		gaze = Vector2(side, up) * 0.0034
	var curiosity := clampf((_curiosity_until - _time) * 2.0, 0.0, 1.0)
	var expression := maxf(curiosity, 0.42 if _speaking else 0.0)
	_face.tick(delta, _time, gaze, expression)


func _update_grip() -> void:
	var shoulder_sway := sin(_gait) * _stride * 0.009
	var depth := absf(cos(_carry_heading)) * _carried_size.z + absf(sin(_carry_heading)) * _carried_size.x
	var rear := lerpf(0.175, 0.222, smoothstep(0.12, 0.32, depth))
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
	var axes := rotation_basis.orthonormalized().inverse()
	var cross_width := (axes * global_basis.x).abs().dot(size)
	var front_depth := (axes * global_basis.z).abs().dot(size)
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
		var contact := axes * (grip_line + global_basis.x * span * sign)
		var target := interest + axes.inverse() * contact.clamp(-limit, limit)
		var pole := global_basis * Vector3(sign * 0.52, -0.78, 0.08)
		LIMB.solve(shoulder, elbow, wrist.position + grip.position, target, pole, weight)
