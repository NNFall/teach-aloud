extends Node3D

# A small, deliberately stylized right hand for holding props in first person.
# It is drawn only when the main interaction layer tells us an item is held.
var _skin: StandardMaterial3D
var _sleeve: StandardMaterial3D
var _cuff: StandardMaterial3D
var _parts: Node3D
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
	visible = false


func set_held_size(value: Vector3) -> void:
	_held_size = Vector3(maxf(value.x, 0.03), maxf(value.y, 0.03), maxf(value.z, 0.03))


func follow_grip(camera_relative_grip: Vector3) -> void:
	# The palm cradles the underside; the arm exits the frame at bottom right.
	position = camera_relative_grip + Vector3(0.018, -_held_size.y * 0.5 - 0.028, _held_size.z * 0.28)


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
	# The right thumb sits on the inner (left) side as seen by the teacher.
	# Overlapping segments keep the low-poly joints closed at close range.
	_limb("Sleeve", Vector3(0.24, -0.29, 0.09), Vector3(0.070, -0.080, 0.013), 0.090, 0.075, _sleeve)
	_band("Cuff", Vector3(0.083, -0.096, 0.019), Vector3(0.065, -0.074, 0.011), 0.076, 0.066, _cuff)
	_limb("Wrist", Vector3(0.070, -0.081, 0.012), Vector3(0.039, -0.042, 0.000), 0.048, 0.037, _skin)
	_oval("Palm", Vector3(0.018, -0.024, 0.000), Vector3(0.061, 0.080, 0.033), _skin)
	var lengths = [0.040, 0.047, 0.044, 0.036]
	for index in range(4):
		var x = -0.008 + float(index) * 0.017
		var tip_x = x + (float(index) - 1.5) * 0.002
		var knuckle = Vector3(x, -0.001, -0.002)
		var joint = Vector3(tip_x, lengths[index] * 0.52, -0.009)
		var tip = Vector3(tip_x - 0.001, lengths[index] - 0.006, -0.017)
		_limb("Finger%dBase" % index, knuckle, joint, 0.014, 0.016, _skin)
		_limb("Finger%dTip" % index, joint, tip, 0.013, 0.015, _skin)
	_limb("ThumbBase", Vector3(-0.006, -0.025, 0.000), Vector3(-0.026, -0.006, -0.004), 0.021, 0.021, _skin)
	_limb("ThumbTip", Vector3(-0.026, -0.006, -0.004), Vector3(-0.031, 0.017, -0.013), 0.018, 0.019, _skin)
