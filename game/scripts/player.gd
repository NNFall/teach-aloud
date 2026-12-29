extends CharacterBody3D

signal seat_blocked(reason: String)

const HandScript = preload("res://scripts/hand.gd")
const COLLISION_MASK = 1 | 2 | 4
const BODY_RADIUS = 0.22
const STANDING_HEIGHT = 1.70
const CROUCH_HEIGHT = 1.12
const SEATED_HEIGHT = 1.48
const STANDING_EYE = 1.59
const CROUCH_EYE = 1.02
const SEATED_EYE = 1.35
const WALK_SPEED = 2.7
const RUN_SPEED = 4.1
const CROUCH_SPEED = 1.55
const ACCELERATION = 10.0
const STOP_ACCELERATION = 13.0
const GRAVITY = 9.8

var camera: Camera3D
var seated = false
var locked = false
var sensitivity = 0.002

var _capsule: CapsuleShape3D
var _collision: CollisionShape3D
var _hand: Node3D
var _height = STANDING_HEIGHT
var _seat = Vector3.ZERO
var _saved_standing_position = Vector3.ZERO
var _saved_standing_yaw = 0.0
var _saved_standing_pitch = 0.0
var _held_size = Vector3(0.08, 0.08, 0.08)
var _hold_sphere := SphereShape3D.new()
var _hold_sweep := PhysicsShapeQueryParameters3D.new()
var _chair_exceptions: Array[PhysicsBody3D] = []

var _transitioning = false
var _transition_target_seated = false
var _transition_time = 0.0
var _transition_duration = 0.6
var _from_position = Vector3.ZERO
var _to_position = Vector3.ZERO
var _from_yaw = 0.0
var _to_yaw = 0.0
var _from_pitch = 0.0
var _to_pitch = 0.0
var _from_eye = STANDING_EYE
var _to_eye = STANDING_EYE
var _from_height = STANDING_HEIGHT
var _to_height = STANDING_HEIGHT


func _ready() -> void:
	collision_layer = 1
	collision_mask = COLLISION_MASK
	floor_snap_length = 0.12
	floor_max_angle = deg_to_rad(45.0)
	safe_margin = 0.001
	_capsule = CapsuleShape3D.new()
	_capsule.radius = BODY_RADIUS
	_capsule.height = STANDING_HEIGHT
	_collision = CollisionShape3D.new()
	_collision.name = "PlayerCollider"
	_collision.shape = _capsule
	_collision.position.y = STANDING_HEIGHT * 0.5
	add_child(_collision)
	camera = Camera3D.new()
	camera.name = "PlayerCamera"
	camera.position.y = STANDING_EYE
	camera.fov = 70.0
	camera.near = 0.035
	camera.current = true
	add_child(camera)
	_hand = HandScript.new()
	_hand.name = "HoldingHand"
	camera.add_child(_hand)
	_hold_sweep.shape = _hold_sphere
	_hold_sweep.collision_mask = COLLISION_MASK
	_hold_sweep.exclude = [get_rid()]
	_hold_sweep.margin = 0.006


func setup(seat: Vector3) -> void:
	_seat = seat
	global_position = Vector3(0.0, 0.04, 4.75)
	rotation = Vector3.ZERO
	camera.rotation = Vector3.ZERO
	camera.rotation.x = deg_to_rad(-5.0)
	velocity = Vector3.ZERO
	seated = false
	_transitioning = false
	_height = STANDING_HEIGHT
	_update_height(_height, STANDING_EYE)


func _input(event: InputEvent) -> void:
	if locked or _transitioning or not event is InputEventMouseMotion:
		return
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED or Input.is_physical_key_pressed(KEY_R):
		return
	var mouse = event as InputEventMouseMotion
	_apply_mouse_look(mouse.relative)


func _apply_mouse_look(relative: Vector2) -> void:
	rotation.y -= relative.x * sensitivity
	camera.rotation.x = clampf(camera.rotation.x - relative.y * sensitivity, deg_to_rad(-83.0), deg_to_rad(83.0))


func _physics_process(delta: float) -> void:
	if _transitioning:
		_advance_seat_transition(delta)
		return
	if seated:
		velocity = Vector3.ZERO
		return

	var wants_crouch = not locked and Input.is_key_pressed(KEY_CTRL)
	var can_stand = _head_is_clear()
	var crouching = wants_crouch or not can_stand
	var desired_height = CROUCH_HEIGHT if crouching else STANDING_HEIGHT
	var desired_eye = CROUCH_EYE if crouching else STANDING_EYE
	_height = move_toward(_height, desired_height, delta * 2.2)
	var eye = move_toward(camera.position.y, desired_eye, delta * 2.2)
	_update_height(_height, eye)

	var movement = Vector2.ZERO
	if not locked:
		movement.x = float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A))
		movement.y = float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W))
		movement = movement.limit_length(1.0)
	var direction = global_transform.basis * Vector3(movement.x, 0.0, movement.y)
	direction.y = 0.0
	direction = direction.normalized() if direction.length_squared() > 0.0 else Vector3.ZERO
	var speed = CROUCH_SPEED if crouching else (RUN_SPEED if Input.is_key_pressed(KEY_SHIFT) else WALK_SPEED)
	var acceleration = ACCELERATION if movement.length_squared() > 0.0 else STOP_ACCELERATION
	if locked:
		velocity.x = 0.0
		velocity.z = 0.0
	else:
		velocity.x = move_toward(velocity.x, direction.x * speed, acceleration * delta)
		velocity.z = move_toward(velocity.z, direction.z * speed, acceleration * delta)
	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	else:
		velocity.y = -0.05
	move_and_slide()
	_clear_chair_exception_after_exit()


func _update_height(body_height: float, eye_height: float) -> void:
	_capsule.height = body_height
	_collision.position.y = body_height * 0.5
	camera.position.y = eye_height


func _head_is_clear() -> bool:
	if not is_inside_tree() or get_world_3d() == null:
		return true
	var sphere = SphereShape3D.new()
	sphere.radius = BODY_RADIUS - 0.008
	var query = PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.transform = Transform3D(Basis.IDENTITY, global_position + Vector3(0.0, STANDING_HEIGHT - BODY_RADIUS, 0.0))
	query.collision_mask = COLLISION_MASK
	query.exclude = _excluded_rids()
	query.collide_with_bodies = true
	query.collide_with_areas = false
	return get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()


func query_hit(max_distance: float = 8.0) -> Dictionary:
	if not is_inside_tree() or camera == null or max_distance <= 0.0:
		return {}
	var origin = camera.global_position
	var target = origin - camera.global_transform.basis.z * max_distance
	var query = PhysicsRayQueryParameters3D.create(origin, target, COLLISION_MASK, [get_rid()])
	query.collide_with_bodies = true
	query.collide_with_areas = true
	var result = get_world_3d().direct_space_state.intersect_ray(query)
	if result.is_empty():
		return {}
	var collider = result.get("collider")
	var id = ""
	if is_instance_valid(collider) and collider is Node:
		var node = collider as Node
		while node != null:
			if node.has_meta("id"):
				id = str(node.get_meta("id"))
				break
			node = node.get_parent()
	result["id"] = id
	return result


func set_held_size(value: Vector3) -> void:
	_held_size = Vector3(maxf(absf(value.x), 0.03), maxf(absf(value.y), 0.03), maxf(absf(value.z), 0.03))
	# Include the hand and room trim (the poster projects in front of its
	# wall collider), even when carrying only the tiny puzzle cube.
	_hold_sphere.radius = clampf(_held_size.length() * 0.5, 0.16, BODY_RADIUS - 0.045)
	if is_instance_valid(_hand):
		_hand.call("set_held_size", _held_size)


func set_hand_visible(value: bool) -> void:
	if is_instance_valid(_hand):
		_hand.visible = value


func get_hold_transform(showing: bool = false, amount: float = -1.0, turn: Basis = Basis.IDENTITY,
		face: float = 0.0, sidestep: float = 0.0) -> Transform3D:
	if camera == null or not camera.is_inside_tree():
		return Transform3D.IDENTITY
	if amount < 0.0:
		amount = float(showing)
	# Tilt a flat board up and turn a narrow wheel towards the eye.
	var tilt := 0.50 if _held_size.y < _held_size.z * 0.55 else 0.13
	var yaw := 0.53 if _held_size.x < _held_size.z * 0.65 else -0.18
	var pose := turn * Basis.from_euler(Vector3(tilt, yaw, 0.0))
	var view := camera.get_viewport().get_visible_rect().size
	# Keep the carry pose low. On a narrow window there is less space
	# between the crosshair and the right edge to bring a wide prop forward.
	var narrow := 1.0 - smoothstep(1.0, 1.66, view.aspect())
	var anchor := Vector2(0.764, 0.675).lerp(Vector2(0.707 + narrow * 0.046, 0.585), amount)
	anchor = anchor.lerp(Vector2(0.789, 0.695).lerp(Vector2(0.766, 0.674), amount), face)
	anchor.x = lerpf(anchor.x, 0.878 if sidestep > 0 else 0.631, absf(sidestep))
	var half_height := tan(deg_to_rad(camera.fov) * 0.5)
	var half_width := half_height * view.aspect()
	var ray := Vector3((2.0 * anchor.x - 1.0) * half_width, (1.0 - 2.0 * anchor.y) * half_height, -1)
	var span: float = _held_size.length()
	var carry := maxf(0.39 + span * 0.65, 2.14 * span)
	var show := maxf(0.234 + span * 0.42, 1.48 * span)
	var depth := lerpf(carry, show, amount)
	# Project the oriented half-extents against the screen boundaries.
	# Set the minimum distance that leaves room for the reticle and the HUD.
	var right := half_width * lerpf(lerpf(0.868, 0.935, amount), 0.95 if sidestep > 0 else 0.425, absf(sidestep))
	var left := half_width * lerpf(lerpf(0.275, 0.113, amount), 0.604 if sidestep > 0 else 0.113, absf(sidestep))
	var top := half_height * lerpf(0.21, -0.115, face)
	var bottom := -half_height * 0.68
	var half_size: Vector3 = _held_size * 0.5
	var local := pose.transposed()
	depth = maxf(depth, (local * Vector3(1, 0, right)).abs().dot(half_size) / (right - ray.x))
	depth = maxf(depth, (local * Vector3(1, 0, left)).abs().dot(half_size) / (ray.x - left))
	depth = maxf(depth, (local * Vector3(0, 1, top)).abs().dot(half_size) / (top - ray.y))
	depth = maxf(depth, (local * Vector3(0, 1, bottom)).abs().dot(half_size) / (ray.y - bottom))
	var motion := camera.global_basis * (ray * depth)
	var compression := _foreground_scale(motion, span * 0.5, depth)
	return Transform3D((camera.global_basis * pose).scaled(Vector3.ONE * compression),
		camera.global_position + motion * compression)


func _foreground_scale(motion: Vector3, radius: float, depth: float) -> float:
	# A swept sphere also catches thin obstacles between the old corner rays.
	# Move the hand and prop towards the camera together, preserving their
	# apparent size. Only a held object (with collisions disabled) is scaled.
	_hold_sweep.transform = Transform3D(Basis.IDENTITY, camera.global_position)
	_hold_sweep.motion = motion
	var sweep := get_world_3d().direct_space_state.cast_motion(_hold_sweep)
	# Framing a large box near a screen edge must not stretch the arms
	# through a desk or put the object several metres away from the teacher.
	var reach := minf(1.0, 0.82 / motion.length())
	var available := reach if sweep.is_empty() else minf(sweep[0], reach)
	return maxf(available, (camera.near + 0.012) / (depth - radius))


func follow_grip(grip: Transform3D, progress: float) -> void:
	_hand.call("follow_grip", camera.global_transform.affine_inverse() * grip, progress)


func set_seated(value: bool) -> void:
	if _transitioning or value == seated or not is_inside_tree():
		return
	if value:
		_saved_standing_position = global_position
		_saved_standing_yaw = rotation.y
		_saved_standing_pitch = camera.rotation.x
		_add_chair_exception()
	var target = Vector3(_seat.x, global_position.y, _seat.z) if value else _saved_standing_position
	if not _standing_path_is_clear(target):
		if value:
			_remove_chair_exception()
		seat_blocked.emit("Подойдите к учительскому стулу: путь сейчас занят.")
		return
	_from_position = global_position
	_to_position = target
	_from_yaw = rotation.y
	var requested_yaw = PI if value else _saved_standing_yaw
	_to_yaw = _from_yaw + wrapf(requested_yaw - _from_yaw, -PI, PI)
	_from_pitch = camera.rotation.x
	# Aim just inside the laptop collider. At nine degrees the ray grazes
	# the upper edge and tiny differences in floor contact make E miss.
	_to_pitch = deg_to_rad(-14.0) if value else _saved_standing_pitch
	_from_eye = camera.position.y
	_to_eye = SEATED_EYE if value else STANDING_EYE
	_from_height = _height
	_to_height = SEATED_HEIGHT if value else STANDING_HEIGHT
	_transition_time = 0.0
	_transition_duration = clampf(0.48 + _from_position.distance_to(_to_position) * 0.22, 0.48, 0.72)
	_transition_target_seated = value
	_transitioning = true
	velocity = Vector3.ZERO


func _advance_seat_transition(delta: float) -> void:
	_transition_time = minf(_transition_time + delta, _transition_duration)
	var t = _transition_time / _transition_duration
	var eased = t * t * (3.0 - 2.0 * t)
	var next_position = _from_position.lerp(_to_position, eased)
	var motion = next_position - global_position
	if motion.length_squared() > 0.00000001:
		var collision = move_and_collide(motion)
		if collision != null:
			_transitioning = false
			seated = not _transition_target_seated
			seat_blocked.emit("Путь к стулу занят. Попробуйте ещё раз.")
			return
	rotation.y = lerpf(_from_yaw, _to_yaw, eased)
	camera.rotation.x = lerpf(_from_pitch, _to_pitch, eased)
	_height = lerpf(_from_height, _to_height, eased)
	_update_height(_height, lerpf(_from_eye, _to_eye, eased))
	if t >= 1.0:
		_transitioning = false
		seated = _transition_target_seated
		if not seated:
			_clear_chair_exception_after_exit()


func _excluded_rids() -> Array[RID]:
	var result: Array[RID] = [get_rid()]
	for body in _chair_exceptions:
		if is_instance_valid(body):
			result.append(body.get_rid())
	return result


func _add_chair_exception() -> void:
	var sphere = SphereShape3D.new()
	sphere.radius = 0.95
	var query = PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.transform = Transform3D(Basis.IDENTITY, _seat + Vector3(0.0, 0.43, 0.0))
	query.collision_mask = COLLISION_MASK
	query.exclude = [get_rid()]
	query.collide_with_bodies = true
	query.collide_with_areas = false
	for hit in get_world_3d().direct_space_state.intersect_shape(query, 32):
		var body = hit.get("collider")
		if body is PhysicsBody3D and str(body.get_meta("id", "")) == "teacher_chair" and not _chair_exceptions.has(body):
			_chair_exceptions.append(body)
			add_collision_exception_with(body)


func _remove_chair_exception() -> void:
	for body in _chair_exceptions:
		if is_instance_valid(body):
			remove_collision_exception_with(body)
	_chair_exceptions.clear()


func _clear_chair_exception_after_exit() -> void:
	if seated or _transitioning or _chair_exceptions.is_empty():
		return
	# Restore collision as soon as the player's capsule has actually cleared the
	# chair. A distance threshold could leave a side approach collision-free.
	var probe = CapsuleShape3D.new()
	probe.radius = BODY_RADIUS - 0.002
	probe.height = _height - 0.02
	var query = PhysicsShapeQueryParameters3D.new()
	query.shape = probe
	query.transform = Transform3D(Basis.IDENTITY, global_position + Vector3(0.0, _height * 0.5 + 0.01, 0.0))
	query.collision_mask = COLLISION_MASK
	query.exclude = [get_rid()]
	query.collide_with_bodies = true
	query.collide_with_areas = false
	for hit in get_world_3d().direct_space_state.intersect_shape(query, 32):
		if _chair_exceptions.has(hit.get("collider")):
			return
	_remove_chair_exception()


func _standing_path_is_clear(target: Vector3) -> bool:
	var standing = CapsuleShape3D.new()
	standing.radius = BODY_RADIUS - 0.004
	standing.height = STANDING_HEIGHT - 0.02
	var query = PhysicsShapeQueryParameters3D.new()
	query.shape = standing
	query.collision_mask = COLLISION_MASK
	query.exclude = _excluded_rids()
	query.collide_with_bodies = true
	query.collide_with_areas = false
	query.transform = Transform3D(Basis.IDENTITY, global_position + Vector3(0.0, standing.height * 0.5 + 0.02, 0.0))
	var space = get_world_3d().direct_space_state
	if not space.intersect_shape(query, 1).is_empty():
		return false
	query.motion = target - global_position
	var fraction = space.cast_motion(query)
	return fraction.size() >= 1 and fraction[0] >= 0.999
