extends RefCounted

## A differential-drive rover on a small T course. Distances are in metres.
## Poses depend on time along a segment, not on the number of frames drawn.
const START := Vector2(0.0, 0.175)
const JUNCTION := Vector2(0.0, -0.07)
const GOALS := {"left": Vector2(-0.54, -0.07), "straight": Vector2(0, -0.322), "right": Vector2(0.54, -0.07)}
const COLORS := {"left": "red", "straight": "blue", "right": "yellow"}
const RADIUS := 0.036
const HALF_TRACK := 0.0715

var state := "ready"
var route := "straight"
var fast := false:
	set(value):
		if state == "ready":
			fast = value
var battery := false
var point := START
var yaw := 0.0
var left_roll := 0.0
var right_roll := 0.0
var _segment := 0
var _elapsed := 0.0
var _distance := 0.0
var _durations: Array[float] = []
var _turns := false


func toggle_power() -> bool:
	if state != "ready":
		return false
	battery = not battery
	return true


func choose(direction: String) -> bool:
	if state != "ready" or not GOALS.has(direction):
		return false
	route = direction
	return true


func press() -> String:
	if not battery or state == "finished":
		return ""
	if state == "running":
		state = "paused"
		return "pause"
	if state == "ready":
		_turns = route != "straight"
		var speed := 0.32 if fast else 0.155
		if _turns:
			_durations = [START.distance_to(JUNCTION) / speed, 0.83 if fast else 1.32,
				JUNCTION.distance_to(GOALS[route]) / speed]
		else:
			_durations = [START.distance_to(GOALS[route]) / speed]
	state = "running"
	return "start"


func advance(delta: float) -> void:
	if state != "running" or delta <= 0.0:
		return
	var before := yaw
	var walked := _distance
	while state == "running" and delta > 0.0:
		var duration := _durations[_segment]
		var step := minf(delta, duration - _elapsed)
		_elapsed += step
		delta -= step
		var t := _ramped(_elapsed / duration)
		if _segment == 0:
			point = START.lerp(JUNCTION if _turns else GOALS[route], t)
			_distance = START.distance_to(point)
		elif _segment == 1:
			yaw = (PI / 2.0 if route == "left" else -PI / 2.0) * t
		else:
			point = JUNCTION.lerp(GOALS[route], t)
			_distance = START.distance_to(JUNCTION) + JUNCTION.distance_to(point)
		if _elapsed >= duration - 0.000001:
			_elapsed = 0.0
			_segment += 1
			if _segment == _durations.size():
				state = "finished"
	# By convention the left wheel reverses when pivoting to the left.
	var spin := HALF_TRACK * (yaw - before)
	left_roll -= (_distance - walked - spin) / RADIUS
	right_roll -= (_distance - walked + spin) / RADIUS


func _ramped(t: float) -> float:
	# Trapezoidal velocity, with a constant-speed middle section.
	const RAMP := 0.2
	if t < RAMP:
		return t * t / (2.0 * RAMP * (1.0 - RAMP))
	if t > 1.0 - RAMP:
		return 1.0 - (1.0 - t) * (1.0 - t) / (2.0 * RAMP * (1.0 - RAMP))
	return (t - RAMP * 0.5) / (1.0 - RAMP)


func reset() -> void:
	state = "ready"
	_segment = 0
	_elapsed = 0.0
	_distance = 0.0
	_durations.clear()
	_turns = false
	point = START
	yaw = 0.0
	left_roll = 0.0
	right_roll = 0.0


func motion() -> String:
	if state != "running":
		return "stopped"
	if _turns and _segment == 1:
		return "turning_" + route
	return "forward"


func lamp() -> String:
	if not battery:
		return "off"
	if state == "running":
		return "green"
	return "amber" if state == "paused" else "red"


func facts() -> Dictionary:
	return {
		"state": state, "route": route, "speed": "fast" if fast else "slow",
		"lamp": lamp(), "motion": motion(), "destination": COLORS[route],
		"battery_installed": battery, "turned": _turns and _segment >= 2,
		"at_finish": state == "finished"
	}
