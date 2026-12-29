extends Node3D

## The removable mat, tool tray and lift share the rover's scale (metres).
## Empty bays keep their inlaid outlines when the parts leave the tray.
const ACCENT := "65ffcd"
const JIG_Y := .022
const GRID := """
shader_type spatial;
render_mode unshaded;
void fragment() {
	vec2 cell = (UV - vec2(0.5)) * vec2(64.0, 36.0);
	vec2 edge = abs(fract(cell + 0.5) - 0.5) / max(fwidth(cell), vec2(0.001));
	float line = 1.0 - smoothstep(0.0, 0.88, min(edge.x, edge.y));
	float pin = 1.0 - smoothstep(0.3, 1.65, length(edge));
	vec3 base = vec3(0.075, 0.265, 0.291);
	ALBEDO = base + vec3(0.13, 0.18, 0.15) * (line * 0.43 + pin * 0.57);
}
"""
const HIGHLIGHT := """
shader_type spatial;
render_mode unshaded, shadows_disabled, depth_draw_never;
uniform float strength = 1.0;
void fragment() {
	float rim = pow(1.0 - max(0.0, dot(NORMAL, VIEW)), 2.3);
	ALBEDO = vec3(0.11, 1.0, 0.65);
	ALPHA = strength * (0.13 + 0.75 * rim);
}
"""

var _table
var _rings := {}
var _shadows := {}
var _previews := {}
var _pickers := {}
var _surfaces := {}
var _lights := {}
var _accent: StandardMaterial3D
var _highlight: ShaderMaterial
var _ghost: ShaderMaterial
var _selected := ""
var _clock := 0.0


func build(table: Node3D, nodes: Dictionary, targets: Dictionary, rack: Dictionary, mount: Vector3) -> void:
	_table = table
	_accent = _table._paint(ACCENT).duplicate()
	_accent.emission_enabled = true
	_accent.emission = Color(ACCENT)
	_highlight = _shader(HIGHLIGHT)
	_ghost = _highlight.duplicate()
	_mat()
	_lift(mount)
	_tray(rack)
	var lamp := OmniLight3D.new()
	add_child(lamp)
	lamp.position = Vector3(.233, .345, -.177)
	lamp.light_cull_mask = 1 << (preload("res://scripts/bench_camera.gd").BENCH_LAYER - 1)
	lamp.omni_range = .84
	lamp.omni_attenuation = 1.15
	lamp.light_color = Color("fff3db")
	lamp.light_energy = .15
	lamp.light_specular = .45
	for id: String in nodes:
		var part: Node3D = nodes[id]
		var meshes := part.find_children("*", "MeshInstance3D", true, false)
		if part is MeshInstance3D:
			meshes.append(part)
		_surfaces[id] = meshes
		var guide := Node3D.new()
		add_child(guide)
		guide.transform = targets[id]
		guide.position += mount
		var faces := PackedVector3Array()
		for mesh: MeshInstance3D in meshes:
			var preview: MeshInstance3D = _table._mesh(guide, mesh.mesh, _ghost, Vector3.ZERO)
			preview.transform = part.global_transform.affine_inverse() * mesh.global_transform
			preview.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			faces.append_array(preview.transform * mesh.mesh.get_faces())
		var picker := TriangleMesh.new()
		picker.create_from_faces(faces)
		_pickers[id] = picker
		_previews[id] = guide
		var dimensions := Vector2(.108, .104)
		if id == "battery":
			dimensions = Vector2(.131, .055)
		elif id == "sensor":
			dimensions = Vector2(.157, .092)
		_shadows[id] = _shade(Vector3.ZERO, dimensions)


func hit_distance(id: String, origin: Vector3, direction: Vector3) -> float:
	var hit: Dictionary = _pickers[id].intersect_ray(origin, direction)
	return INF if hit.is_empty() else origin.distance_squared_to(hit.position)


func _shader(source: String) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = Shader.new()
	material.shader.code = source
	return material


func _mat() -> void:
	var mat := PlaneMesh.new()
	mat.size = Vector2(1.58, .889)
	_table._mesh(self, mat, _shader(GRID), Vector3(0, .004, 0)).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Registration crosses and length ticks etched into the rubber mat.
	for side: int in [-1, 1]:
		for z: float in [-.20, .20]:
			var p := Vector3(side * .25, .0042, z)
			_table._box(self, "a5c1af", Vector3(.012, .0002, .001), p)
			_table._box(self, "a5c1af", Vector3(.001, .0002, .012), p)
		for index in range(13):
			var length := .014 if index % 4 == 0 else .006
			_table._box(self, "73a49b", Vector3(length, .0002, .0012),
				Vector3(side * (.276 + length * .5), .0042, (index - 6) * .025))


func _lift(mount: Vector3) -> void:
	var stand := Node3D.new()
	add_child(stand)
	stand.position.z = mount.z
	_shade(Vector3(0, .0043, mount.z), Vector2(.361, .333))
	_table._disc(stand, "09272f", .121, .008, Vector3(0, .008, 0)).mesh.radial_segments = 80
	_table._disc(stand, "e7892a", .119, .005, Vector3(0, .014, 0)).mesh.radial_segments = 80
	_table._disc(stand, "ffca57", .118, .005, Vector3(0, .017, 0)).mesh.radial_segments = 80
	_table._disc(stand, "cbdad4", .112, .004, Vector3(0, .020, 0)).mesh.radial_segments = 80
	_table._disc(stand, "9badab", .097, .001, Vector3(0, .022, 0)).mesh.radial_segments = 80
	_table._disc(stand, "bcd1ca", .095, .001, Vector3(0, .0224, 0)).mesh.radial_segments = 80
	_table._slab(stand, "193847", .079, .091, .019, .013, Vector3(0, .033, 0))
	_table._slab(stand, "374d54", .077, .088, .006, .013, Vector3(0, .045, 0))
	_shade(Vector3(0, .0233, mount.z), Vector2(.235, .235))
	# Rear battery saddle and contacts sit just beyond the status light.
	_table._slab(stand, "183542", .086, .027, .005, .006, Vector3(0, mount.y + .065, .064))
	for side: int in [-1, 1]:
		var x := -.039 if side == -1 else .042
		_table._slab(stand, "174453", .006, .025, .021, .0025, Vector3(x, mount.y + .077, .064))
		_table._box(stand, "f4b745", Vector3(.002, .017, .015), Vector3(x - side * .003, mount.y + .079, .064))
		# Stamp L/R on the base in the same orientation as the storage slots.
		_disc_label(stand, "L" if side < 0 else "R", Vector3(side * .094, JIG_Y + .0013, -.043), .0105)
		for i in range(3):
			var angle := side * (.18 + .086 * i)
			var pos := Vector3(sin(angle) * .104, .0222, -cos(angle) * .104)
			_table._box(stand, "5c8281", Vector3(.002, .0002, .008), pos).rotation.y = -angle


func _tray(rack: Dictionary) -> void:
	var tray := Node3D.new()
	add_child(tray)
	tray.position.z = rack.left_wheel.z - .009
	_table._slab(tray, "0b2632", .476, .136, .015, .027, Vector3(0, .012, 0))
	_table._slab(tray, "829e9d", .475, .135, .006, .026, Vector3(0, .019, 0))
	_table._slab(tray, "c4d6ce", .473, .133, .008, .025, Vector3(0, .023, 0))
	for side: int in [-1, 1]:
		for edge: int in [-1, 1]:
			var point := Vector3(side * .218, .0271, edge * .047)
			_table._disc(tray, "16303c", .004, .0008, point)
			_table._disc(tray, "a7bbbb", .003, .001, point)
			_table._box(tray, "33505d", Vector3(.0036, .0007, .001), point + Vector3.UP * .0004).rotation.y = .3
	var index := 0
	for id: String in rack:
		index += 1
		var slot := Node3D.new()
		tray.add_child(slot)
		slot.position = Vector3(rack[id].x, 0, .009)
		var wheel := id.ends_with("_wheel")
		var width := .094 if wheel else (.131 if id == "sensor" else .100)
		var radius := .045 if wheel else .020
		var size := .092 if wheel else .085
		_rings[id] = _table._slab(slot, "648c8b", width, size, .002, radius, Vector3(0, .027, 0))
		_table._slab(slot, "0b2433", width - .005, size - .005, .002, radius - .0025, Vector3(0, .0276, 0))
		_table._slab(slot, "284754", width - .009, size - .009, .001, radius - .0045, Vector3(0, .0283, 0))
		var shape := Vector2(.069, .069) if wheel else (Vector2(.107, .052) if id == "sensor" else Vector2(.080, .032))
		var shape_radius := shape.y * .49
		_table._slab(slot, "527478", shape.x, shape.y, .0008, shape_radius, Vector3(0, .029, 0))
		_table._slab(slot, "193544", shape.x - .003, shape.y - .003, .0008, shape_radius - .0015, Vector3(0, .0294, 0))
		var number := str(index)
		if wheel:
			number += "  R" if rack[id].x > 0 else "  L"
		_label(slot, number, Vector3(0, .0279, -.058), .00025, "12394a")
		_table._slab(slot, "0b2632", .021, .007, .001, .0035, Vector3(0, .0274, .050))
		_lights[id] = _table._slab(slot, "668989", .016, .004, .001, .002, Vector3(0, .0279, .050))


func _disc_label(parent: Node3D, text: String, at: Vector3, radius: float) -> void:
	_table._disc(parent, "184452", radius, .001, at)
	_label(parent, text, at + Vector3.UP * .0006, .00026, "f8f6df")


func _label(parent: Node3D, text: String, at: Vector3, size: float, color: String) -> void:
	var label := Label3D.new()
	label.text = text
	label.pixel_size = size
	label.font_size = 64
	label.outline_size = 0
	label.modulate = Color(color)
	label.rotation = Vector3(-PI / 2, PI, 0)
	label.position = at
	label.double_sided = false
	label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(label)


func _shade(position_on_mat: Vector3, size: Vector2) -> MeshInstance3D:
	var plane := PlaneMesh.new()
	plane.size = size
	var material: Material = _table._shade.material_override.duplicate()
	var shade: MeshInstance3D = _table._mesh(self, plane, material, position_on_mat)
	shade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return shade


func shadow(id: String, at: Vector3, progress: float) -> void:
	var shade: MeshInstance3D = _shadows[id]
	var height := maxf(0.0, at.y - .04)
	shade.position = Vector3(at.x, .030, at.z)
	var spread := 1.0 + height * 3.0
	shade.scale = Vector3(spread, 1, spread)
	shade.material_override.albedo_color.a = (1.0 - smoothstep(.73, 1.0, progress)) / (1.0 + height * 12.0)
	if _selected == id and progress >= .72:
		_previews[id].visible = false


func clear_highlight() -> void:
	if not _selected.is_empty():
		for mesh: MeshInstance3D in _surfaces[_selected]:
			mesh.material_overlay = null
		_previews[_selected].visible = false
		_selected = ""


func mark(fitted: Dictionary, selected: String, moving: bool) -> void:
	clear_highlight()
	_selected = selected
	for id: String in fitted:
		var hot := _selected == id
		_previews[id].visible = hot and not fitted[id]
		_rings[id].material_override = _accent if hot else _table._paint("648c8b")
		_lights[id].material_override = _accent if fitted[id] or hot else _table._paint("668989")
		if hot and not moving:
			for mesh: MeshInstance3D in _surfaces[id]:
				mesh.material_overlay = _highlight


func advance(delta: float) -> void:
	if _selected.is_empty():
		return
	_clock += delta
	var wave := sin(_clock * 5.0)
	_highlight.set_shader_parameter("strength", .72 + .15 * wave)
	_ghost.set_shader_parameter("strength", .56 + .09 * wave)
	_accent.emission_energy_multiplier = .38 + .18 * wave
