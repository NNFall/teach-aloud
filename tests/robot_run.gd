extends SceneTree

# Godot --headless --path game --script ../tests/robot_run.gd
# This test loads only the deterministic motion model, never the classroom.
const Run := preload("res://scripts/robot_run.gd")
# Independent measurements from rover.glb (metres).
const RADIUS := 0.036
const TRACK := 0.143
const START := Vector2(0, 0.175)
const JUNCTION := Vector2(0, -0.07)
const FLAGS := {"left": "red", "straight": "blue", "right": "yellow"}
const EPS := 0.00001
var failures := 0
var checks := 0


func _initialize() -> void:
	var run := Run.new()
	_check(run.facts() == {
		"state": "ready", "route": "straight", "destination": "blue", "speed": "slow",
		"lamp": "off", "motion": "stopped", "battery_installed": false,
		"at_finish": false, "turned": false
	}, "initial facts")
	_check(not run.choose("back") and run.press() == "", "invalid route and no battery")
	run.advance(10)
	_pose(run, START, 0, 0, "unpowered")
	_check(run.toggle_power() and run.lamp() == "red" and run.toggle_power()
		and run.lamp() == "off" and run.toggle_power(), "battery responds before launch")
	# Reuse one instance, including transitions from a completed turn to straight.
	for fast in [false, true]:
		for route in ["left", "straight", "right"]:
			_trip(run, route, fast)
	print("QA_RESULT failures=%d checks=%d" % [failures, checks])
	quit(1 if failures else 0)


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)


func _pose(run: Run, point: Vector2, yaw: float, distance: float, label: String) -> void:
	# Positive pitch rolls the tyre backward. Wheel travel must recover both
	# centreline distance and heading, even when a frame spans multiple stages.
	var left := -run.left_roll * RADIUS
	var right := -run.right_roll * RADIUS
	_check(run.point.distance_to(point) < EPS and absf(run.yaw - yaw) < EPS,
		"%s: expected %s at %.5f, got %s at %.5f" % [label, point, yaw, run.point, run.yaw])
	_check(absf((left + right) * 0.5 - distance) < EPS and absf((right - left) / TRACK - yaw) < EPS,
		"%s: wheel travel %.6f / %.6f m" % [label, left, right])


func _locked(run: Run, label: String) -> void:
	var before := run.facts()
	var previous_speed := run.fast
	run.fast = not previous_speed
	_check(run.fast == previous_speed and run.facts() == before, label + ": speed locked")
	var other := "right" if run.route == "left" else "left"
	_check(not run.choose(other) and not run.toggle_power() and run.facts() == before,
		label + ": route and power locked")


func _trip(run: Run, route: String, fast: bool) -> void:
	run.fast = fast
	var label := "%s %s" % [route, "fast" if fast else "slow"]
	var turn := route != "straight"
	var yaw := (PI / 2 if route == "left" else -PI / 2) if turn else 0.0
	var goal := Vector2(-0.54 if route == "left" else 0.54, -0.07) if turn else Vector2(0, -0.322)
	var speed := 0.32 if fast else 0.155
	var approach := 0.245 / speed
	var pivot := 0.83 if fast else 1.32
	var distance := 0.785 if turn else 0.497
	var total := distance / speed + (pivot if turn else 0.0)
	_check(run.choose(route) and run.press() == "start", label + ": launch")
	_check(run.facts() == {
		"state": "running", "route": route, "destination": FLAGS[route],
		"speed": "fast" if fast else "slow", "lamp": "green", "motion": "forward",
		"battery_installed": true, "at_finish": false, "turned": false
	}, label + ": running facts")
	_locked(run, label)
	run.advance(0)
	run.advance(-1)
	_pose(run, START, 0, 0, label + ": nonpositive time")
	if turn:
		run.advance(approach)
		_pose(run, JUNCTION, 0, 0.245, label + ": at junction")
		var left := run.left_roll
		var right := run.right_roll
		run.advance(pivot / 2)
		_pose(run, JUNCTION, yaw / 2, 0.245, label + ": mid-turn")
		_check((run.left_roll - left) * yaw > 0 and (run.right_roll - right) * yaw < 0
			and run.facts().motion == "turning_" + route and not run.facts().turned,
			label + ": inner tyre reverses during pivot")
		_check(run.press() == "pause" and run.facts().state == "paused"
			and run.facts().motion == "stopped" and run.facts().lamp == "amber"
			and not run.facts().turned and not run.facts().at_finish, label + ": pause")
		_locked(run, label + ": paused")
		run.advance(60)
		_pose(run, JUNCTION, yaw / 2, 0.245, label + ": paused in turn")
		_check(run.press() == "start" and run.motion() == "turning_" + route
			and run.lamp() == "green", label + ": resume")
		run.advance(pivot / 2)
		_pose(run, JUNCTION, yaw, 0.245, label + ": exit turn")
		_check(run.facts().turned and run.motion() == "forward", label + ": facing goal")
		run.advance(0.27 / speed)
		_pose(run, JUNCTION.lerp(goal, 0.5), yaw, 0.515, label + ": halfway to flag")
	else:
		run.advance(total / 2)
		_pose(run, START.lerp(goal, 0.5), 0, distance / 2, label + ": halfway straight")
	run.advance(60)
	_check(run.facts().state == "finished" and run.facts().at_finish
		and run.facts().turned == turn and run.facts().motion == "stopped"
		and run.facts().lamp == "red" and run.press() == "", label + ": finish")
	_locked(run, label + ": finished")
	run.advance(20)
	_pose(run, goal, yaw, distance, label + ": stays on flag")
	_compare_frames(route, fast, approach, pivot, total, label)
	run.reset()
	_pose(run, START, 0, 0, label + ": reset")
	_check(run.state == "ready" and run.route == route and run.fast == fast and run.battery
		and not run.facts().turned and not run.facts().at_finish and run.lamp() == "red",
		label + ": replay keeps settings, clears progress")


func _launched(route: String, fast: bool) -> Run:
	var run := Run.new()
	run.fast = fast
	run.choose(route)
	run.toggle_power()
	run.press()
	return run


func _compare_frames(route: String, fast: bool, approach: float, pivot: float,
		total: float, label: String) -> void:
	# Compare the same in-flight instants with one long frame and many small ones.
	var checkpoints := [0.09, total * 0.42, total * 0.91, total - 0.002, total + 0.002, total + 0.1]
	if route != "straight":
		checkpoints.append(approach + pivot * 0.37)
		checkpoints.append(approach + pivot + 0.1)
	for time: float in checkpoints:
		var reference := _launched(route, fast)
		reference.advance(time)
		_check(reference.facts().at_finish == (time > total), label + ": long frame timing")
		for fps in [24, 60, 144]:
			var run := _launched(route, fast)
			var frames := floori(time * fps)
			for i in range(frames):
				run.advance(1.0 / fps)
			run.advance(time - float(frames) / fps)
			_check(run.facts() == reference.facts() and run.point.distance_to(reference.point) < EPS
				and absf(run.yaw - reference.yaw) < EPS
				and absf(run.left_roll - reference.left_roll) < EPS
				and absf(run.right_roll - reference.right_roll) < EPS,
				"%s: %d fps vs single %.5f s frame" % [label, fps, time])
