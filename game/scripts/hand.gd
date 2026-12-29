extends Node3D

# The free hand supports wide bins. Smaller classroom parts use one palm.
var _skin: StandardMaterial3D
var _sleeve: StandardMaterial3D
var _cuff: StandardMaterial3D
var _parts: Node3D
var _left: Node3D
var _held_size = Vector3(0.08, 0.08, 0.08)


func _ready() -> void:
	_skin = _material(Color("c69a84"), 0.88)
	_skin.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT_WRAP
	# A small warm fill keeps the close-up hand legible when the held prop or
	# the room's directional light puts it in shadow. It remains lit by the room.
	_skin.emission_enabled = true
	_skin.emission = Color("d3a18a")
	_skin.emission_energy_multiplier = 0.42
	_sleeve = _material(Color(0.18, 0.29, 0.39), 0.82)
	_cuff = _material(Color(0.75, 0.79, 0.77), 0.86)
	_parts = Node3D.new()
	_parts.name = "RightHandParts"
	add_child(_parts)
	_build_hand()
	_left = _parts.duplicate()
	_left.name = "LeftHandParts"
	add_child(_left)
	visible = false


func set_held_size(value: Vector3) -> void:
	_held_size = Vector3(maxf(value.x, 0.03), maxf(value.y, 0.03), maxf(value.z, 0.03))
	_left.visible = _held_size.x > 0.28 or _held_size.z > 0.28
	_parts.scale = Vector3.ONE * (1.13 if _left.visible else 0.94)
	_left.scale = _parts.scale * Vector3(-1, 1, 1)


func follow_grip(grip: Transform3D, progress: float) -> void:
	position = grip.origin
	scale = grip.basis.get_scale()
	var pose := grip.basis.orthonormalized()
	var approach := 1.0 - smoothstep(0.0, 0.22, progress)
	_parts.position = _contact(pose, 1.0) + Vector3(0.03, -0.13, 0.04) * approach
	if _left.visible:
		_left.position = _contact(pose, -1.0) + Vector3(-0.03, -0.13, 0.04) * approach


func _contact(pose: Basis, side: float) -> Vector3:
	# Follow the rotated underside, including when a bin is turned on its
	# side. Independent hand anchors keep the wrists upright during a turn.
	var support := Vector3(side * 0.10, -1.0, 0.45)
	if _left.visible:
		support = Vector3(side * 0.49, -1.0, 0.81)
	var local := pose.transposed() * support
	local /= local.abs()[local.abs().max_axis_index()]
	return pose * (local * _held_size * 0.5) + Vector3(side * 0.003, -0.013, 0.001)


func _material(color: Color, roughness: float) -> StandardMaterial3D:
	var result = StandardMaterial3D.new()
	result.albedo_color = color
	result.roughness = roughness
	return result


func _oval(part_name: String, center: Vector3, size: Vector3, material: Material) -> MeshInstance3D:
	var mesh = SphereMesh.new()
	mesh.radius = 0.5
	mesh.height = 1.0
	mesh.radial_segments = 12
	mesh.rings = 6
	var part = MeshInstance3D.new()
	part.name = part_name
	part.mesh = mesh
	part.material_override = material
	part.position = center
	part.scale = size
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_parts.add_child(part)
	return part


func _limb(part_name: String, start: Vector3, end: Vector3, width: float, depth: float, material: Material) -> void:
	var center = (start + end) * 0.5
	var length = start.distance_to(end)
	var oval = _oval(part_name, center, Vector3(width, length + width * 0.7, depth), material)
	oval.quaternion = Quaternion(Vector3.UP, (end - start).normalized())


func _band(part_name: String, start: Vector3, end: Vector3, width: float, depth: float, material: Material) -> void:
	var mesh = CylinderMesh.new()
	mesh.top_radius = 0.5
	mesh.bottom_radius = 0.5
	mesh.height = start.distance_to(end)
	mesh.radial_segments = 12
	var part = MeshInstance3D.new()
	part.name = part_name
	part.mesh = mesh
	part.material_override = material
	part.position = (start + end) * 0.5
	part.scale = Vector3(width, 1.0, depth)
	part.quaternion = Quaternion(Vector3.UP, (end - start).normalized())
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_parts.add_child(part)


func _build_hand() -> void:
	var wrist := Vector3(0.064, -0.069, 0.050)
	var arm := Vector3(0.38, -0.61, 0.22)
	var seam := wrist.lerp(arm, 0.040)
	_band("Sleeve", arm, seam, 0.085, 0.078, _sleeve)
	_band("Cuff", seam, wrist, 0.089, 0.081, _cuff)
	_limb("Wrist", Vector3(0.069, -0.081, 0.054), Vector3(0.022, -0.023, 0.018), 0.055, 0.046, _skin)
	_oval("Palm", Vector3(0.004, -0.012, 0.004), Vector3(0.077, 0.053, 0.065), _skin)
	var lengths = [0.050, 0.055, 0.052, 0.043]
	for index in range(4):
		var x = -0.023 + float(index) * 0.017
		var knuckle = Vector3(x, -0.007, -0.010)
		var joint = Vector3(x - 0.014, 0.006, -lengths[index] * 0.64)
		var tip = Vector3(x - 0.018, 0.026, -lengths[index])
		_limb("Finger%dBase" % index, knuckle, joint, 0.018, 0.019, _skin)
		_limb("Finger%dTip" % index, joint, tip, 0.016, 0.017, _skin)
	_limb("ThumbBase", Vector3(0.023, -0.017, 0.016), Vector3(0.037, 0.009, 0.024), 0.028, 0.026, _skin)
	_limb("ThumbTip", Vector3(0.037, 0.009, 0.024), Vector3(0.027, 0.030, 0.020), 0.022, 0.022, _skin)
