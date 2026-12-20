extends SceneTree

const PUPIL = preload("res://scripts/pupil.gd")
const MODEL_PATH := "res://assets/kids/%s.glb"
const FLOOR_TOLERANCE := 0.010
const STEP_HEIGHT := 0.025

var errors := 0
var report_only := false


func _initialize() -> void:
	report_only = "--report-only" in OS.get_cmdline_user_args()
	_run.call_deferred()


func _run() -> void:
	for id: String in ["leo", "max"]:
		for loaded: bool in [false, true]:
			await _sample_walk(id, loaded)
	quit(0 if report_only or errors == 0 else 1)


func _sample_walk(id: String, loaded: bool) -> void:
	var actor := PUPIL.new()
	actor.configure(id, id.capitalize(), MODEL_PATH % id)
	root.add_child(actor)
	var shoes: Array[Node3D] = []
	var knees: Array[Node3D] = []
	var soles: Array[PackedVector3Array] = []
	for side: String in ["L", "R"]:
		var shoe := actor.find_child("Foot" + side, true, false) as Node3D
		shoes.append(shoe)
		knees.append(actor.find_child("Knee" + side, true, false) as Node3D)
		soles.append(_sole_points(shoe))
		_check(soles.back().size() > 5, "real shoe sole missing")
	actor.has_payload = loaded
	if loaded:
		actor.set_payload_frame(Vector3(0.39, 0.18, 0.30), 0.0, true)
		actor.track_payload(actor.carry_anchor.global_position, Vector3(0.39, 0.18, 0.30), Basis.IDENTITY, true)
	await physics_frame
	actor.set_route(PackedVector2Array([Vector2(0, 3.80), Vector2(0.0, 5.60)]))
	var old_knees := [knees[0].global_position, knees[1].global_position]
	var old_soles := [Vector3.INF, Vector3.INF]
	var airborne := [false, false]
	var steps: Array[int] = []
	var same_side := 0
	var max_grounded_drift := 0.0
	var lowest := 0.0
	var no_contact_frames := 0
	var max_knee_step := 0.0
	var old_actor_position := actor.global_position
	for frame in range(500):
		await physics_frame
		var heights := Vector2.ZERO
		var straight: bool = actor.global_position.z > 0.30 and actor.global_position.z < 5.15
		for i in range(2):
			var sole_point := _lowest(shoes[i], soles[i])
			heights[i] = sole_point.y
			var knee_step: float = old_knees[i].distance_to(knees[i].global_position)
			if straight:
				lowest = minf(lowest, sole_point.y)
				max_knee_step = maxf(max_knee_step, knee_step)
			old_knees[i] = knees[i].global_position
			if straight and sole_point.y > STEP_HEIGHT and not airborne[i]:
				steps.append(i)
				if steps.size() >= 2 and steps[-2] == i:
					same_side += 1
			airborne[i] = sole_point.y > STEP_HEIGHT
			# Track a fixed point during flat contact. Heel/toe rotation may
			# legitimately change which point of the sole is the lowest.
			var ankle := shoes[i].global_position
			if straight and sole_point.y < FLOOR_TOLERANCE and absf(shoes[i].global_rotation.x) < 0.04:
				if old_soles[i].is_finite():
					max_grounded_drift = maxf(max_grounded_drift, old_soles[i].distance_to(ankle))
				old_soles[i] = ankle
			else:
				old_soles[i] = Vector3.INF
		if straight and minf(heights.x, heights.y) > FLOOR_TOLERANCE:
			no_contact_frames += 1
		if not actor.is_walking() and old_actor_position.distance_to(actor.global_position) < 0.001:
			break
		old_actor_position = actor.global_position

	actor.face_point(actor.global_position + Vector3.RIGHT * 2.0)
	var max_pivot_sink := 0.0
	var settle_heights := Vector2.ZERO
	var pivot_max_knee := 0.0
	for frame in range(65):
		await physics_frame
		for i in range(2):
			settle_heights[i] = _lowest(shoes[i], soles[i]).y
			max_pivot_sink = minf(max_pivot_sink, settle_heights[i])
			var knee_step: float = old_knees[i].distance_to(knees[i].global_position)
			pivot_max_knee = maxf(pivot_max_knee, knee_step)
			old_knees[i] = knees[i].global_position
	print("%s %s: %d steps, %d repeated foot, %d unsupported frames, %.2f mm flat slip/frame, %.2f mm min sole, %.2f mm max knee/frame, %.2f mm pivot sole, %.2f mm pivot knee/frame" % [
		id, "loaded" if loaded else "unloaded", steps.size(), same_side, no_contact_frames,
		max_grounded_drift * 1000.0, lowest * 1000.0, max_knee_step * 1000.0,
		max_pivot_sink * 1000.0, pivot_max_knee * 1000.0])
	_check(steps.size() >= 8 and same_side == 0, "walk alternates feet")
	_check(no_contact_frames <= 1, "walk maintains ground support")
	_check(lowest >= -0.003 and max_pivot_sink >= -0.003, "soles stay above floor through walks and pivots")
	_check(settle_heights.abs().length() < 0.005, "both soles settle after an in-place turn")
	_check(max_grounded_drift <= 0.006, "flat grounded shoe stays planted")
	_check(max_knee_step <= 0.095 and pivot_max_knee <= 0.075, "no abrupt knee jumps")
	_check(actor.global_position.distance_to(Vector3(0, 0, 5.60)) < 0.02 and actor.is_facing(actor.global_position + Vector3.RIGHT * 2.0),
		"route and final facing finish")
	actor.queue_free()
	await physics_frame


func _sole_points(shoe: Node3D) -> PackedVector3Array:
	var points := PackedVector3Array()
	for child: Node in shoe.get_children():
		var instance := child as MeshInstance3D
		if instance == null:
			continue
		for point: Vector3 in instance.mesh.get_faces():
			var local := instance.transform * point
			if local.y < -0.134:
				points.append(local)
	return points


func _lowest(shoe: Node3D, points: PackedVector3Array) -> Vector3:
	var lowest := Vector3.INF
	for point: Vector3 in points:
		var world := shoe.global_transform * point
		if world.y < lowest.y:
			lowest = world
	return lowest


func _check(passed: bool, message: String) -> void:
	if not passed:
		printerr("GAIT FAIL: " + message)
		errors += 1
