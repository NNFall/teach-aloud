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
	if is_instance_valid(_hand):
		_hand.call("set_held_size", _held_size)


func set_hand_visible(value: bool) -> void:
	if is_instance_valid(_hand):
		_hand.visible = value


func get_hold_transform(showing: bool = false) -> Transform3D:
	if camera == null or not camera.is_inside_tree():
		return Transform3D.IDENTITY
	var extra = clampf(maxf(_held_size.x, maxf(_held_size.y, _held_size.z)) - 0.08, 0.0, 0.34)
	var local_target = Vector3(0.29, -0.23, -0.61 - extra * 0.65)
	if showing:
		local_target = Vector3(0.02, -0.10, -0.40 - extra * 0.90)
	var origin = camera.global_position
	var desired = camera.to_global(local_target)
	var ray_direction = (desired - origin).normalized()
	var target_distance = origin.distance_to(desired)
	# A half-diagonal covers the corners even while the interaction layer rotates
	# the item. Probe the centre, sides and diagonals for narrow obstacles.
	var radius = _held_size.length() * 0.5
	var safe_distance = target_distance
	var right = camera.global_transform.basis.x
	var up = camera.global_transform.basis.y
	var offsets = [Vector3.ZERO, right * radius * 0.8, -right * radius * 0.8, up * radius * 0.8, -up * radius * 0.8,
		(right + up) * radius * 0.56, (right - up) * radius * 0.56,
		(-right + up) * radius * 0.56, (-right - up) * radius * 0.56]
	for offset in offsets:
		var start: Vector3 = origin + offset
		var finish: Vector3 = desired + offset + ray_direction * radius
		var query = PhysicsRayQueryParameters3D.create(start, finish, COLLISION_MASK, [get_rid()])
		query.collide_with_bodies = true
		query.collide_with_areas = false
		var hit = get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			var hit_position: Vector3 = hit["position"]
			safe_distance = minf(safe_distance, maxf(0.10, start.distance_to(hit_position) - radius - 0.015))
	var grip = origin + ray_direction * safe_distance
	var display_rotation = Basis.from_euler(Vector3(deg_to_rad(10.0), deg_to_rad(-15.0), 0.0))
	if is_instance_valid(_hand):
		_hand.call("follow_grip", camera.to_local(grip))
	return Transform3D(camera.global_transform.basis * display_rotation, grip)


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
	_to_pitch = deg_to_rad(-9.0) if value else _saved_standing_pitch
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
