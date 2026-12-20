extends RefCounted

const LIMB = preload("res://scripts/pupil_ik.gd")


class Footfall:
	var position := Vector3.ZERO
	var lift_from := Vector3.ZERO
	var land_at := Vector3.ZERO
	var yaw: float = 0.0
	var lift_yaw: float = 0.0
	var land_yaw: float = 0.0
	var phase: float = 1.0
	var time: float = 0.24


var _thighs: Array[Node3D] = []
var _knees: Array[Node3D] = []
var _shoes: Array[Node3D] = []
var _home: Array[Vector3] = []
var _steps: Array[Footfall] = [Footfall.new(), Footfall.new()]
var _model: Node3D
var _ready: bool = false
var _previous := Vector3.ZERO
var _ready_pose: bool = false


func setup(model: Node3D) -> void:
	_model = model
	for side: String in ["L", "R"]:
		var thigh := model.find_child("Leg" + side, true, false) as Node3D
		var knee := model.find_child("Knee" + side, true, false) as Node3D
		var shoe := model.find_child("Foot" + side, true, false) as Node3D
		if thigh == null or knee == null or shoe == null:
			return
		_thighs.append(thigh)
		_knees.append(knee)
		_shoes.append(shoe)
		_home.append(_rest_position(shoe))
	_ready = true


func tick(delta: float, floor_y: float, facing: float, seated: float, crouch: float, lean: Vector3) -> void:
	if not _ready:
		return
	var root := _model.global_position - lean
	var flat_root := Vector3(root.x, floor_y, root.z)
	var heading := Basis(Vector3.UP, facing)
	var heels: Array[Vector3] = []
	for home: Vector3 in _home:
		# The shoes slide forward before the knees straighten during a chair exit.
		var at := home + Vector3.FORWARD * (-0.16 * seated - 0.074 * crouch)
		heels.append(flat_root + heading * at)
	if not _ready_pose or flat_root.distance_to(_previous) > 0.68:
		_previous = flat_root
		for i in range(2):
			_steps[i].position = heels[i]
			_steps[i].yaw = facing
			_steps[i].phase = 1.0
		_ready_pose = true

	var translation := (flat_root - _previous) / maxf(delta, 0.001)
	_previous = flat_root
	var pace := minf(translation.length(), 1.65)
	var stepping := false
	for step: Footfall in _steps:
		if step.phase < 1.0:
			_advance(step, delta, pace)
			stepping = true
	if not stepping:
		var step_index := _pick_step(heels, facing, pace)
		if step_index != -1:
			var step := _steps[step_index]
			var forecast := translation.limit_length(1.65) * (0.105 if pace > 0.19 else 0.0)
			step.lift_from = step.position
			step.land_at = heels[step_index] + forecast
			step.lift_yaw = step.yaw
			step.land_yaw = facing
			step.phase = 0.0
			step.time = lerpf(0.23, 0.185, pace / 1.65)

	for i in range(2):
		var step := _steps[i]
		var side := 1.0 if i == 0 else -1.0
		LIMB.solve(_thighs[i], _knees[i], _shoes[i].position, step.position, heading * Vector3(side * 0.08, 0, 1), 1.0)
		var toe := sin(step.phase * TAU) * sin(step.phase * PI) * 0.095
		_shoes[i].global_basis = Basis.from_euler(Vector3(toe, step.yaw, 0.0))


func _pick_step(heels: Array[Vector3], facing: float, pace: float) -> int:
	var chosen := -1
	var max_error := lerpf(0.052, 0.112, clampf(pace / 0.6, 0.0, 1.0))
	for i in range(2):
		var current := _steps[i]
		var heading_change := absf(angle_difference(current.yaw, facing))
		var error := current.position.distance_to(heels[i]) + heading_change * 0.075
		if error > max_error:
			max_error = error
			chosen = i
	return chosen


func _advance(step: Footfall, delta: float, pace: float) -> void:
	step.phase = minf(step.phase + delta / step.time, 1.0)
	var swing := smoothstep(0.0, 1.0, step.phase)
	var height := sin(step.phase * PI) * lerpf(0.045, 0.083, pace / 1.65)
	step.position = step.lift_from.lerp(step.land_at, swing) + Vector3.UP * height
	step.yaw = lerp_angle(step.lift_yaw, step.land_yaw, swing)


func _rest_position(shoe: Node3D) -> Vector3:
	var at := Vector3.ZERO
	var current := shoe
	while current != null and current != _model:
		at = current.transform * at
		current = current.get_parent_node_3d()
	return at
