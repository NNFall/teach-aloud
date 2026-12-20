extends Node3D

# A small, deliberately stylized right hand for holding props in first person.
# It is drawn only when the main interaction layer tells us an item is held.
var _skin: StandardMaterial3D
var _sleeve: StandardMaterial3D
var _cuff: StandardMaterial3D
var _parts: Node3D
var _held_size = Vector3(0.08, 0.08, 0.08)


func _ready() -> void:
	_skin = _material(Color(0.72, 0.47, 0.34), 0.82)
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
	mesh.radial_segments = 24
	mesh.rings = 12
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


func _build_hand() -> void:
	# Intersecting smooth pieces prevent visible seams at the wrist and knuckles.
	_limb("Sleeve", Vector3(0.24, -0.29, 0.09), Vector3(0.065, -0.075, 0.012), 0.095, 0.090, _sleeve)
	_limb("Cuff", Vector3(0.081, -0.095, 0.018), Vector3(0.051, -0.058, 0.005), 0.086, 0.079, _cuff)
	_limb("Wrist", Vector3(0.061, -0.070, 0.009), Vector3(0.035, -0.035, 0.000), 0.058, 0.048, _skin)
	_oval("Palm", Vector3(0.018, -0.021, 0.000), Vector3(0.075, 0.082, 0.046), _skin)
	for index in range(4):
		var x = -0.014 + float(index) * 0.017
		var length = 0.044 - absf(float(index) - 1.5) * 0.003
		_limb("Finger%d" % index, Vector3(x, -0.010, -0.003), Vector3(x - 0.002, length - 0.014, -0.010), 0.017, 0.019, _skin)
	_limb("Thumb", Vector3(0.048, -0.025, -0.001), Vector3(0.057, 0.011, -0.015), 0.024, 0.023, _skin)
