extends RefCounted

const LIMB = preload("res://scripts/pupil_ik.gd")

# Local points on the shoe sole. Rolling about them keeps the heel or toe
# attached to the floor while the ankle moves.
const HEEL_Z := -0.070
const TOE_Z := 0.151
const HEEL_PITCH := -0.18
const PUSH_PITCH := 0.20
const TOE_OFF := 0.075
const HEEL_SETTLE := 0.073


class Footfall:
	var position := Vector3.ZERO
	var yaw := 0.0
	var lift_from := Vector3.ZERO
	var lift_yaw := 0.0
	var land_at := Vector3.ZERO
	var land_yaw := 0.0
	var phase := 1.0
	var duration := 0.24
	var first_step := false
	var settled_step := false
	var lift := 0.068
	var contact_time := HEEL_SETTLE
	var toe_roll := 0.0
	var start_roll := 0.0
	var ankle := Vector3.ZERO
	var basis := Basis.IDENTITY
	var chair_start := Vector3.ZERO
	var chair_yaw := 0.0


var effort := 0.0
var sway := 0.0
var bob := 0.0
var reach := Vector2.ZERO

var _thighs: Array[Node3D] = []
var _knees: Array[Node3D] = []
var _shoes: Array[Node3D] = []
var _home: Array[Vector3] = []
var _steps: Array[Footfall] = [Footfall.new(), Footfall.new()]
var _model: Node3D
var _ready := false
var _initialized := false
var _previous := Vector3.ZERO
var _velocity := Vector3.ZERO
var _landing_velocity := Vector3.ZERO
var _swing := -1
var _next := 0
var _was_seated := false
var _starting := true
var _hip_drop := 0.0


func setup(model: Node3D, first_foot: int) -> void:
	_model = model
	_next = first_foot
	for side: String in ["L", "R"]:
		var thigh := model.find_child("Leg" + side, true, false) as Node3D
		var knee := model.find_child("Knee" + side, true, false) as Node3D
		var shoe := model.find_child("Foot" + side, true, false) as Node3D
		if thigh == null or knee == null or shoe == null:
			return
		_thighs.append(thigh)
		_knees.append(knee)
		_shoes.append(shoe)
		var at := Vector3.ZERO
		var part := shoe
		while part != _model:
			at = part.transform * at
			part = part.get_parent_node_3d()
		_home.append(at)
	_ready = true


func chair_step(delta: float, exit: Vector3, offset: Vector3, facing: float, phase: float) -> void:
	if not _ready:
		return
	var heading := Basis(Vector3.UP, facing)
	var lead := 0 if heading.x.dot(offset) >= 0.0 else 1
	# Two short side steps, reversed to stand up. Each shoe keeps a fixed
	# world contact while the other swings, including a mid-rise cancellation.
	var across := offset + heading.z * 0.16
	var stride := minf(1.0, across.length() / 0.32)
	for i in range(2):
		var step := _steps[i]
		var beat := (phase - 0.012) / 0.216 - (0.0 if i == lead else 1.0)
		var first := clampf(beat, 0.0, 1.0)
		var second := clampf(beat - 2.0, 0.0, 1.0)
		var progress := (smoothstep(0.06, 0.94, first) + smoothstep(0.06, 0.94, second)) * 0.5
		var lift := sin(first * PI) + sin(second * PI)
		var local := _home[i]
		var home := exit + heading * Vector3(local.x, 0.0, local.z)
		if not _was_seated or phase >= 1.0:
			# Retain the stance from the last turn until this shoe actually
			# lifts. Once seated, stand up into a neutral stance in the aisle.
			var entering := _initialized and phase < 1.0
			step.chair_start = step.ankle - Vector3.UP * local.y if entering else home
			step.chair_yaw = step.yaw if entering else _toe_heading(facing, i)
		var blend := smoothstep(0.06, 0.94, first)
		step.position = step.chair_start.lerp(home, blend) + across * progress
		step.yaw = lerp_angle(step.chair_yaw, _toe_heading(facing, i), blend)
		step.basis = Basis(Vector3.UP, step.yaw)
		step.ankle = step.position + Vector3.UP * (local.y + 0.042 * stride * lift * lift)
		step.phase = 1.0
		step.toe_roll = 0.0
		step.contact_time = HEEL_SETTLE
	_was_seated = true
	_swing = -1
	_velocity = Vector3.ZERO
	var follow := 1.0 - exp(-18.0 * delta)
	effort = lerpf(effort, 0.0, follow)
	sway = lerpf(sway, 0.0, follow)
	bob = lerpf(bob, 0.0, follow)
	reach = reach.lerp(Vector2.ZERO, follow)


func advance(delta: float, base: Vector3, facing: float, travel: Vector3, turn: float,
		carrying: bool) -> void:
	if not _ready:
		return
	var heading := Basis(Vector3.UP, facing)
	var targets: Array[Vector3] = []
	for home: Vector3 in _home:
		targets.append(base + heading * Vector3(home.x, 0.0, home.z))
	if not _initialized or base.distance_to(_previous) > 0.68 or _was_seated:
		_reset(targets, facing)
	_previous = base
	_was_seated = false

	_velocity = _velocity.lerp(travel, 1.0 - exp(-23.0 * delta))
	_landing_velocity = _velocity.lerp(travel, 0.65)
	var speed := _velocity.length()
	var loaded_speed := 1.14 if carrying else 1.52
	var translation := smoothstep(0.06, loaded_speed * 0.91, speed)
	var turning := smoothstep(0.12, 4.0, absf(turn)) * 0.58
	var rhythm := maxf(translation, turning)
	effort = lerpf(effort, rhythm, 1.0 - exp(-10.0 * delta))

	_update_steps(delta, targets, heading, facing, speed, turn, carrying)
	for i in range(2):
		var step := _steps[i]
		if step.phase >= 1.0:
			# The back heel starts to rise before the next swing. Rolling
			# early about a planted toe avoids yanking a straight knee up.
			var behind := (targets[i] - step.position).dot(_velocity.normalized())
			var roll := smoothstep(-0.06, 0.235, behind) * translation if step.contact_time >= HEEL_SETTLE else 0.0
			var roll_speed := 1.2 + step.toe_roll * 11.0
			step.toe_roll = move_toward(step.toe_roll, roll, delta * roll_speed)
		_pose_foot(i)

	var weight := 0.0
	var pulse := 0.0
	if _swing >= 0:
		var phase := _steps[_swing].phase
		weight = (-1.0 if _swing == 0 else 1.0) * sin(phase * PI)
		pulse = sin(phase * PI)
	sway = lerpf(sway, weight * effort, 1.0 - exp(-15.0 * delta))
	bob = lerpf(bob, (pulse - 0.52) * effort, 1.0 - exp(-17.0 * delta))
	var foot_reach := Vector2(
		heading.z.dot(_steps[0].ankle - targets[0]),
		heading.z.dot(_steps[1].ankle - targets[1]))
	# The arms and shoulders counter the actual legs, including partial steps.
	reach = reach.lerp((foot_reach / 0.19).clamp(-Vector2.ONE, Vector2.ONE) * effort,
		1.0 - exp(-22.0 * delta))


func fit_hips(delta: float) -> float:
	if not _ready:
		return 0.0
	var drop := 0.0
	for i in range(2):
		var thigh := _thighs[i]
		var offset := thigh.global_position - _steps[i].ankle
		var leg_length := _knees[i].position.length() + _shoes[i].position.length() - 0.005
		var rise := sqrt(maxf(leg_length * leg_length - offset.x * offset.x - offset.z * offset.z, 0.0))
		drop = maxf(drop, offset.y - rise)
	# Always make room for a planted foot, then extend the knees gradually
	# when the trailing foot has left the floor and its constraint relaxes.
	_hip_drop = maxf(minf(drop, 0.125), _hip_drop - delta * 0.47)
	return _hip_drop


func apply(facing: float) -> void:
	if not _ready:
		return
	var heading := Basis(Vector3.UP, facing)
	for i in range(2):
		var step := _steps[i]
		var side := 1.0 if i == 0 else -1.0
		var foot_heading := Basis(Vector3.UP, facing + angle_difference(facing, step.yaw) * 0.44)
		var knee_pole := (heading.z + foot_heading.z).normalized() + heading.x * (side * 0.05)
		LIMB.solve(_thighs[i], _knees[i], _shoes[i].position, step.ankle, knee_pole, 1.0, true)
		_shoes[i].global_basis = step.basis


func _reset(targets: Array[Vector3], facing: float) -> void:
	_initialized = true
	_swing = -1
	_velocity = Vector3.ZERO
	_starting = true
	for i in range(2):
		var step := _steps[i]
		step.position = targets[i]
		step.yaw = _toe_heading(facing, i)
		step.phase = 1.0
		step.toe_roll = 0.0
		step.contact_time = HEEL_SETTLE


func _update_steps(delta: float, targets: Array[Vector3], heading: Basis,
		facing: float, speed: float, turn: float, carrying: bool) -> void:
	for step: Footfall in _steps:
		step.contact_time += delta
	if _swing >= 0:
		var step := _steps[_swing]
		step.phase = minf(step.phase + delta / step.duration, 1.0)
		if step.phase < 0.87:
			var steer := 1.0 - smoothstep(0.57, 0.87, step.phase)
			_update_landing(step, _swing, targets[_swing], facing, turn, delta * steer)
		if step.phase >= 1.0:
			step.position = step.land_at
			step.yaw = step.land_yaw
			step.contact_time = 0.0
			_next = 1 - _swing
			_swing = -1
		return

	var chosen := _choose_foot(targets, heading, speed, facing, turn)
	if chosen == -1:
		if speed < 0.08 and absf(turn) < 0.12:
			_starting = true
		return
	_swing = chosen
	var step := _steps[chosen]
	step.phase = 0.0
	step.first_step = _starting
	step.settled_step = speed < 0.12
	_starting = false
	step.duration = lerpf(0.243, 0.228, smoothstep(0.10, 1.50, speed))
	step.duration = lerpf(step.duration, 0.186, smoothstep(1.5, 5.2, absf(turn)))
	if step.first_step:
		step.duration = minf(step.duration, 0.173)
	step.lift = lerpf(0.031, 0.043 if carrying else 0.047, smoothstep(0.10, 1.48, speed))
	step.lift_from = step.position
	step.lift_yaw = step.yaw
	step.start_roll = step.toe_roll
	_update_landing(step, chosen, targets[chosen], facing, turn, 1.0)


func _choose_foot(targets: Array[Vector3], heading: Basis, speed: float, facing: float, turn: float) -> int:
	var other := 1 - _next
	var stride_started := speed > 0.15
	var next_offset := targets[_next] - _steps[_next].position
	var other_offset := targets[other] - _steps[other].position
	var next_angle := absf(angle_difference(_steps[_next].yaw, _toe_heading(facing, _next)))
	var other_angle := absf(angle_difference(_steps[other].yaw, _toe_heading(facing, other)))
	if stride_started and speed > absf(turn) * 0.15:
		if _starting:
			return _next
		var forward := _velocity / speed
		# After double support, unload the trailing leg. During a restart a
		# legacy stance can make the other shoe decisively farther behind.
		if next_offset.dot(forward) < -0.03 and other_offset.dot(forward) > next_offset.dot(forward) + 0.15:
			return other
		if next_offset.dot(forward) > 0.027 or next_angle > 0.34:
			return _next
	var next_error := next_offset.length() + next_angle * 0.135
	var other_error := other_offset.length() + other_angle * 0.135
	if maxf(next_error, other_error) > 0.041:
		if absf(turn) > 0.80 and absf(heading.x.dot(next_offset)) > 0.10 and other_error > 0.043:
			return other
		return other if other_error > next_error + 0.019 else _next
	return -1


func _update_landing(step: Footfall, index: int, target: Vector3, facing: float, turn: float, steer: float) -> void:
	var remaining := (1.0 - step.phase) * step.duration
	var forecast_angle := clampf(turn * (remaining + 0.041), -0.68, 0.68)
	var future_facing := facing + forecast_angle
	var local := _home[index]
	var standing := target + Basis(Vector3.UP, future_facing) * Vector3(local.x, 0.0,
		local.z * (1.0 - smoothstep(0.2, 0.7, _velocity.length())))
	standing -= Basis(Vector3.UP, facing) * Vector3(local.x, 0.0, local.z)
	var projected := _landing_velocity * (remaining + 0.131)
	var landing := step.lift_from + (standing + projected - step.lift_from).limit_length(0.79)
	if step.first_step:
		landing += _velocity * 0.036
		landing = step.lift_from + (landing - step.lift_from).limit_length(0.365)
	if step.settled_step:
		landing = standing
	if step.phase == 0.0:
		step.land_at = landing
		step.land_yaw = _toe_heading(future_facing, index)
	else:
		step.land_at = step.land_at.move_toward(landing, steer * 4.4)
		step.land_yaw = rotate_toward(step.land_yaw, _toe_heading(future_facing, index), steer * 9.0)


func _pose_foot(index: int) -> void:
	var step := _steps[index]
	var push := PUSH_PITCH * lerpf(0.18, 1.0, step.start_roll)
	if step.phase >= 1.0 and step.toe_roll > 0.0:
		_set_contact(step, index, step.position, step.yaw, step.toe_roll * PUSH_PITCH, TOE_Z)
	elif step.phase >= 1.0:
		_set_contact(step, index, step.position, step.yaw,
			HEEL_PITCH * (1.0 - smoothstep(0.0, HEEL_SETTLE, step.contact_time)), HEEL_Z)
	elif step.phase < TOE_OFF:
		_set_contact(step, index, step.lift_from, step.lift_yaw,
			lerpf(step.start_roll * PUSH_PITCH, push, smoothstep(0.0, TOE_OFF, step.phase)), TOE_Z)
	else:
		var flight := inverse_lerp(TOE_OFF, 1.0, step.phase)
		var forward := _ground_progress(flight)
		var yaw := lerp_angle(step.lift_yaw, step.land_yaw, forward)
		var toe_pose := _roll_center(index, step.lift_from, step.lift_yaw, push, TOE_Z)
		var heel_pose := _roll_center(index, step.land_at, step.land_yaw, HEEL_PITCH, HEEL_Z)
		var pitch := lerpf(push, HEEL_PITCH, smoothstep(0.02, 0.91, flight))
		step.basis = Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
		var clearance := sin(flight * PI)
		step.ankle = toe_pose.lerp(heel_pose, forward) + Vector3.UP * (step.lift * clearance)


func _ground_progress(flight: float) -> float:
	# A short ease at each end leaves time to swing through without a snap
	# around mid-stance, where the shoe is travelling fastest.
	const EASE := 0.17
	const SCALE := 1.0 - EASE
	if flight < EASE:
		return flight * flight / (2.0 * EASE * SCALE)
	if flight > 1.0 - EASE:
		var remain := 1.0 - flight
		return 1.0 - remain * remain / (2.0 * EASE * SCALE)
	return (flight - EASE * 0.5) / SCALE


func _set_contact(step: Footfall, index: int, point: Vector3, yaw: float, pitch: float, pivot: float) -> void:
	step.basis = Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
	step.ankle = _roll_center(index, point, yaw, pitch, pivot)


func _roll_center(index: int, point: Vector3, yaw: float, pitch: float, pivot: float) -> Vector3:
	var lever := Vector3(0.0, -_home[index].y, pivot)
	var rotated := Basis(Vector3.RIGHT, pitch) * lever
	return point + Vector3.UP * _home[index].y + Basis(Vector3.UP, yaw) * (lever - rotated)


func _toe_heading(facing: float, index: int) -> float:
	return facing + (0.054 if index == 0 else -0.054)
