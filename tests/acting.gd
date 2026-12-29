extends SceneTree

# Local pose samples only. No lesson, microphone, service, or persisted history.
const PUPIL = preload("res://scripts/pupil.gd")
const FOCUS := Vector3(0, 1.24, 1.8)
const BIN_SIZE := Vector3(0.436, 0.2345, 0.346)

var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for id: String in ["leo", "max"]:
		var pupil := PUPIL.new()
		pupil.configure(id, id.capitalize(), "res://assets/kids/%s.glb" % id)
		root.add_child(pupil)
		await _frames(3)
		await _check_speech_and_pointing(pupil)
		await _check_chair(pupil, 1.0 if id == "leo" else -1.0)
		await _check_attention(pupil)
		await _check_floor_pickup(pupil)
		await _check_bin(pupil)
		await _check_walk(pupil)
		pupil.queue_free()
		await physics_frame
	print("ACTING: %d checks, %d failed" % [checks, failures])
	quit(0 if failures == 0 else 1)


func _check_chair(pupil: PUPIL, side: float) -> void:
	var feet: Array[Node3D] = [_joint(pupil, "FootL"), _joint(pupil, "FootR")]
	var floor_y := feet[0].global_position.y
	var seat := Vector3(0.54 * side, 0, 0.18)
	pupil.set_seated(true, seat, true)
	for sit in [false, true, false]:
		var previous := [feet[0].global_position, feet[1].global_position]
		var support_slip := 0.0
		var support_gap := 0.0
		var lifts := [0, 0]
		pupil.set_seated(sit, seat)
		for frame in 62:
			await physics_frame
			var least_motion := INF
			var lowest := INF
			for i in range(2):
				var foot := feet[i].global_position
				var gap := foot.y - floor_y
				lowest = minf(lowest, gap)
				if gap < 0.002:
					least_motion = minf(least_motion, foot.distance_to(previous[i]))
				if gap > 0.022 and previous[i].y - floor_y <= 0.022:
					lifts[i] += 1
				previous[i] = foot
			support_gap = maxf(support_gap, absf(lowest))
			support_slip = maxf(support_slip, least_motion)
		print("%s %s: lifts %s, planted foot %.2f mm/frame, gap %.2f mm" % [
			pupil.name, "sit" if sit else "stand", lifts, support_slip * 1000, support_gap * 1000])
		_check(lifts == [2, 2], "both feet take two side steps at the chair")
		_check(support_gap < 0.002 and support_slip < 0.003, "one shoe stays planted at the chair")
		_check(pupil.occupancy_position().distance_to(seat if sit else Vector3.ZERO) < 0.002,
			"seat animation ends at the physical position")


func _check_attention(pupil: PUPIL) -> void:
	var head := _joint(pupil, "Head")
	var iris := _joint(pupil, "PupilL")
	var eye := _joint(pupil, "EyeL")
	var lid := _joint(pupil, "LidL")
	var brow := _joint(pupil, "BrowL")
	var mouth := _joint(pupil, "MouthOpen")
	var closed := pupil.find_child("BlinkL", true, false) as Node3D
	pupil.look_at_point(FOCUS)
	await _frames(66)
	var neutral_brow := brow.position.y
	var right := FOCUS + Vector3.RIGHT * 1.45
	pupil.look_at_point(right)
	await _frames(3)
	_check(iris.position.x > 0.002 and absf(head.rotation.y) < 0.22, "eyes turn before the head")
	await _frames(26)
	_check(head.global_basis.z.dot(head.global_position.direction_to(right)) > 0.975,
		"head settles on the teacher")
	_check(brow.position.y > neutral_brow + 0.0007, "new focus lifts the brow")
	pupil.look_at_point(FOCUS)
	pupil.set_speaking(true)
	pupil.raise_hand(1.0)
	var pitch_min := INF
	var pitch_max := -INF
	var quiet := true
	for tick in 46:
		await physics_frame
		pitch_min = minf(pitch_min, head.rotation.x)
		pitch_max = maxf(pitch_max, head.rotation.x)
		quiet = quiet and not mouth.visible
	_check(pitch_max - pitch_min > 0.040 and quiet, "a silent text reply nods without invented audio")
	_check(_joint(pupil, "ArmR").rotation.x < -2.0, "hand reaches the raised pose")
	pupil.lower_hand()
	pupil.set_speaking(false)
	await _frames(30)
	var lid_y := lid.position.y
	var saw_close := false
	var reopened := false
	for tick in 330:
		await physics_frame
		if not eye.visible and lid.position.y < lid_y - 0.004:
			saw_close = closed == null or closed.visible
		if saw_close and eye.visible and eye.scale.y > 0.98:
			reopened = closed == null or not closed.visible
			break
	_check(saw_close and reopened, "eyelids and optional closed-eye arcs blink in sync")


func _check_speech_and_pointing(pupil: PUPIL) -> void:
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = 8000
	var samples := PackedByteArray()
	samples.resize(16000)
	for i in 8000:
		samples.encode_s16(i * 2, roundi(9000 * sin(TAU * i / 50.0)))
	stream.data = samples
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_end = 8000
	var player := AudioStreamPlayer.new()
	root.add_child(player)
	player.volume_db = -80
	player.stream = stream
	player.play(0.20)
	pupil.set_speaking(true, player)
	await _frames(12)
	var mouth := _joint(pupil, "MouthOpen")
	_check(mouth.visible and mouth.scale.y > 1.5, "a local audio sample opens the mouth")
	player.stop()
	pupil.set_speaking(false)
	player.stream = null
	player.free()
	var target := Vector3(-1.0, 0.60, 1.5)
	pupil.look_at_point(target)
	pupil.point_for(0.7)
	await _frames(28)
	var arm := _joint(pupil, "ArmR").global_position
	var hand := _joint(pupil, "HandR").global_position
	_check(not mouth.visible and _joint(pupil, "MouthSmile").visible, "lips settle after playback ends")
	_check(arm.direction_to(hand).dot(arm.direction_to(target)) > 0.97, "pointing follows the selected object")
	await _frames(40)


func _check_floor_pickup(pupil: PUPIL) -> void:
	var body := _joint(pupil, "Body")
	var standing := body.global_position.y
	var box := Vector3(0, 0.10, 0.52)
	pupil.look_at_point(box)
	pupil.set_reach_contact(box, Vector3(0.36, 0.18, 0.30), Basis.IDENTITY)
	pupil.set_reaching(true, 0.006)
	await _frames(25)
	_check(standing - body.global_position.y > 0.20, "reaching down bends the knees")
	pupil.set_reaching(false)
	var previous := body.global_position
	var peak := 0.0
	for tick in 40:
		await physics_frame
		peak = maxf(peak, previous.distance_to(body.global_position))
		previous = body.global_position
	print("%s floor recovery: %.1f mm/frame" % [pupil.name, peak * 1000])
	_check(peak < 0.047 and absf(body.global_position.y - standing) < 0.012, "no jump after a floor pickup")


func _check_bin(pupil: PUPIL) -> void:
	pupil.has_payload = true
	var frame := pupil.carry_anchor
	var head := _joint(pupil, "Head")
	var body := _joint(pupil, "Body")
	pupil.set_payload_frame(BIN_SIZE, 0.0, true)
	pupil.track_payload(frame.global_position, BIN_SIZE, pupil.payload_basis(), true)
	await _frames(3)
	var left := _joint(pupil, "HandL")
	var right := _joint(pupil, "HandR")
	var peak := 0.0
	for angle: float in [PI / 2.0, 0.0]:
		pupil.set_payload_frame(BIN_SIZE, angle, false)
		pupil.track_payload(frame.global_position, BIN_SIZE, pupil.payload_basis(), true)
		for tick in 20:
			var last_left := left.global_position
			var last_right := right.global_position
			await physics_frame
			peak = maxf(peak, maxf(last_left.distance_to(left.global_position), last_right.distance_to(right.global_position)))
		_check(pupil.payload_basis().z.dot(Basis(Vector3.UP, angle).z) > 0.999,
			"quarter turn finishes in the action window")
		var axes := pupil.payload_basis().transposed()
		for side in ["L", "R"]:
			var hand := _joint(pupil, "Hand" + side)
			var grip := _joint(pupil, "Grip" + side)
			var contact := axes * (grip.global_position - frame.global_position)
			var wrist := axes * (hand.global_position - frame.global_position)
			var edge := contact.abs() - BIN_SIZE * 0.5
			var margin := wrist.abs() - BIN_SIZE * 0.5
			_check(absf(maxf(edge.x, edge.z)) < 0.006 and maxf(margin.x, margin.z) > 0.020,
				"palm meets the side wall with the wrist outside the bin")
	print("%s quarter turn: %.1f mm/frame maximum wrist change" % [pupil.name, peak * 1000])
	_check(peak < 0.080, "wrists do not jump across the near corner when the bin turns")
	var target := Vector3(0, 0.12, 0.63)
	pupil.look_at_point(target)
	pupil.set_reach_contact(target, BIN_SIZE, Basis.IDENTITY, true)
	pupil.set_reaching(true, 0.005)
	var clearance := INF
	for tick in 32:
		await physics_frame
		pupil.track_payload(frame.global_position, BIN_SIZE, pupil.payload_basis(), true)
		for point: Vector3 in [head.to_global(Vector3(0, 0.10, 0.11)), body.to_global(Vector3(0, 0.28, 0.13))]:
			var gap := (point - frame.global_position).abs() - BIN_SIZE * 0.5
			clearance = minf(clearance, maxf(gap.y, gap.z))
	_check(clearance > 0.005, "the chin and sweater stay clear of a bin being lowered")
	pupil.has_payload = false
	pupil.set_reaching(false)
	await _frames(30)


func _check_walk(pupil: PUPIL) -> void:
	var head := _joint(pupil, "Head")
	var destination := Vector3(1.9, 0, -0.75)
	pupil.look_at_point(FOCUS)
	pupil.set_route(PackedVector2Array([Vector2(0, -0.75), Vector2(1.9, -0.75)]))
	var previous := head.global_basis.z
	var peak := 0.0
	var follows_path := false
	for tick in 400:
		await physics_frame
		var facing := head.global_basis.z
		peak = maxf(peak, previous.angle_to(facing))
		previous = facing
		if pupil.global_position.x > 0.75 and pupil.global_position.x < 1.5:
			follows_path = follows_path or facing.dot(Vector3.RIGHT) > 0.94
		if not pupil.is_walking():
			break
	print("%s walk: %.2f degrees/frame maximum head change" % [pupil.name, rad_to_deg(peak)])
	_check(peak < 0.16 and follows_path, "head follows the aisle without a shoulder-to-shoulder snap")
	_check(pupil.global_position.distance_to(destination) < 0.02, "route reaches its end after turning")


func _joint(pupil: PUPIL, tag: String) -> Node3D:
	return pupil.find_child(tag, true, false) as Node3D


func _frames(count: int) -> void:
	for frame in count:
		await physics_frame


func _check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		printerr("ACTING FAIL: ", message)
		failures += 1
