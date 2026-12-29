extends Node3D

# Coordinates are local to the pegboard: +X along the east wall, +Z into the
# room. The shallow rack sits above the printer, within the wall clearance.
const INSTANCES := preload("res://scripts/room_instances.gd")
const DARK := Color("244752")
const OAK := Color("cc9c70")
const BIRCH := Color("efc997")
const STEEL := Color("b8ced1")
const PAINT := [Color("31b7b0"), Color("fdb940"), Color("eb714d")]
const PANEL := """
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
varying vec2 p;
void vertex() { p = VERTEX.xy; }
void fragment() {
	vec2 grid = vec2(p.x / 0.066, p.y / 0.066);
	float width = max(fwidth(grid.x), fwidth(grid.y));
	float hole = 1.0 - smoothstep(0.06, 0.10 + width * 0.35, length(fract(grid + 0.5) - 0.5));
	hole *= 1.0 - smoothstep(0.25, 0.85, width);
	float nearest = clamp(round((p.x + 0.594) / 0.33), 0.0, 2.0) * 0.33 - 0.594;
	float shadow = 0.72 + 0.28 * smoothstep(0.133, 0.212, distance(p, vec2(nearest, 0.144)));
	shadow *= 0.87 + 0.13 * smoothstep(0.0, 0.051, 0.454 - abs(p.y));
	ALBEDO = vec3(0.49, 0.66, 0.64) * (1.0 - hole * 0.48) * shadow;
	ROUGHNESS = 0.86;
}
"""

var _boxes: Array = []
var _cylinders: Array = []
var _rims: Array = []


func _ready() -> void:
	name = "PrinterRack"
	position = Vector3(4.28, 2.13, -1.32)
	rotation.y = -PI * 0.5
	_mount()
	for i in 3:
		_spool(-0.594 + i * 0.33, PAINT[i])
		_driver(0.396 + i * 0.132, PAINT[2 - i], i * 0.026)
	_bin(-0.51)
	_bin(-0.094)
	_hex_keys()
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	material.roughness = 0.75
	var cylinder := CylinderMesh.new()
	cylinder.radial_segments = 24
	cylinder.height = 1.0
	var ring := TorusMesh.new()
	ring.inner_radius = 0.426
	ring.outer_radius = 0.5
	ring.rings = 28
	ring.ring_segments = 6
	INSTANCES.attach(self, "Fittings", BoxMesh.new(), _boxes, material)
	INSTANCES.attach(self, "SpoolsAndTools", cylinder, _cylinders, material)
	INSTANCES.attach(self, "Rims", ring, _rims, material)


func _mount() -> void:
	var board := BoxMesh.new()
	board.size = Vector3(1.65, 0.924, 0.036)
	var surface := ShaderMaterial.new()
	surface.shader = Shader.new()
	surface.shader.code = PANEL
	var panel := MeshInstance3D.new()
	panel.name = "PerforatedPanel"
	panel.mesh = board
	panel.material_override = surface
	panel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	panel.position.z = 0.018
	add_child(panel)
	for side in [-1, 1]:
		_box(Vector3(0.0, 0.465 * side, 0.024), Vector3(1.694, 0.034, 0.048), BIRCH)
		_box(Vector3(0.832 * side, 0, 0.024), Vector3(0.03, 0.92, 0.048), OAK)
	_box(Vector3(0.528, 0.18, 0.073), Vector3(0.43, 0.045, 0.102), DARK)
	_box(Vector3(-0.302, -0.307, 0.105), Vector3(0.942, 0.034, 0.17), BIRCH)


func _spool(x: float, color: Color) -> void:
	const Y := 0.198
	_disc(Vector3(x, Y, 0.05), 0.064, 0.048, STEEL)
	_disc(Vector3(x, Y, 0.075), 0.286, 0.025, DARK)
	_disc(Vector3(x, Y, 0.117), 0.258, 0.082, color)
	_rims.append([Transform3D(Basis(Vector3.RIGHT, PI * 0.5).scaled_local(Vector3(0.286, 0.39, 0.286)), Vector3(x, Y, 0.159)), DARK])
	for i in 3:
		_box(Vector3(x, Y, 0.163), Vector3(0.27, 0.014, 0.013), DARK, i * PI / 3.0)
	_disc(Vector3(x, Y, 0.165), 0.087, 0.02, DARK)
	_disc(Vector3(x, Y, 0.179), 0.051, 0.016, STEEL)
	_disc(Vector3(x, Y, 0.191), 0.036, 0.012, OAK)


func _driver(x: float, color: Color, extra: float) -> void:
	_cylinders.append([Transform3D(Basis.from_scale(Vector3(0.052, 0.14, 0.052)), Vector3(x, 0.272, 0.085)), color])
	_cylinders.append([Transform3D(Basis.from_scale(Vector3(0.054, 0.032, 0.054)), Vector3(x, 0.34, 0.085)), DARK])
	_cylinders.append([Transform3D(Basis.from_scale(Vector3(0.014, 0.19 + extra, 0.014)), Vector3(x, 0.085 - extra * 0.5, 0.085)), STEEL])
	_box(Vector3(x, -0.01 - extra, 0.085), Vector3(0.018, 0.031, 0.014), DARK)


func _bin(x: float) -> void:
	_box(Vector3(x, -0.223, 0.107), Vector3(0.371, 0.134, 0.135), DARK)
	_box(Vector3(x, -0.164, 0.101), Vector3(0.385, 0.022, 0.152), Color("347e80"))
	_box(Vector3(x, -0.219, 0.176), Vector3(0.125, 0.03, 0.008), BIRCH)


func _hex_keys() -> void:
	_box(Vector3(0.47, -0.174, 0.067), Vector3(0.513, 0.035, 0.059), DARK)
	for i in 5:
		var x := 0.264 + i * 0.088
		var length := 0.265 - i * 0.026
		var radius := 0.021 - i * 0.002
		_box(Vector3(x, -0.106 - length * 0.5, 0.096), Vector3(radius, length, radius), STEEL)
		_box(Vector3(x + 0.029, -0.106, 0.096), Vector3(0.058 + radius, radius, radius), STEEL)


func _box(center: Vector3, size: Vector3, color: Color, roll := 0.0) -> void:
	var basis := Basis(Vector3.BACK, roll).scaled_local(size)
	_boxes.append([Transform3D(basis, center), color])


func _disc(center: Vector3, width: float, depth: float, color: Color) -> void:
	var basis := Basis(Vector3.RIGHT, PI * 0.5).scaled_local(Vector3(width, depth, width))
	_cylinders.append([Transform3D(basis, center), color])
