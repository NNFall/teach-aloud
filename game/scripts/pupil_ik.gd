extends RefCounted


static func solve(
	upper: Node3D, hinge: Node3D, tip_offset: Vector3,
	target: Vector3, pole: Vector3, amount: float, align_plane: bool = false
) -> void:
	var first_length := hinge.position.length()
	var second_length := tip_offset.length()
	if first_length < 0.001 or second_length < 0.001 or amount <= 0.001:
		return

	var start := upper.global_position
	var offset := target - start
	var distance := offset.length()
	if distance < 0.001:
		return
	var direction := offset / distance
	var span := clampf(distance, absf(first_length - second_length) + 0.002, first_length + second_length - 0.002)
	var along := (first_length * first_length - second_length * second_length + span * span) / (2.0 * span)
	var altitude := sqrt(maxf(0.0, first_length * first_length - along * along))
	var bend := pole - direction * direction.dot(pole)
	if bend.length_squared() < 0.00001:
		bend = direction.cross(Vector3.RIGHT)
	if bend.length_squared() < 0.00001:
		bend = direction.cross(Vector3.UP)
	var elbow := direction * along + bend.normalized() * altitude
	if align_plane:
		var right := bend.cross(direction).normalized()
		_align_segment(upper, elbow, right)
		_align_segment(hinge, start + direction * span - hinge.global_position, right)
		return
	_rotate_toward(upper, hinge.position, elbow, amount)
	_rotate_toward(hinge, tip_offset, start + direction * span - hinge.global_position, amount)


static func _rotate_toward(joint: Node3D, rest_segment: Vector3, world_segment: Vector3, amount: float) -> void:
	if world_segment.length_squared() < 0.00001:
		return
	var basis := joint.global_basis.orthonormalized()
	var from := (basis * rest_segment).normalized()
	var goal := Basis(Quaternion(from, world_segment.normalized())) * basis
	joint.global_basis = basis.slerp(goal, amount)


static func _align_segment(joint: Node3D, segment: Vector3, right: Vector3) -> void:
	# The imported leg pivots point down their local Y axis. Sharing the
	# same bend plane prevents the thigh and shin from twisting separately.
	var up := -segment.normalized()
	joint.global_basis = Basis(right, up, right.cross(up))
