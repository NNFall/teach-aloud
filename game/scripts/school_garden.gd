extends Node3D

const INSTANCES := preload("res://scripts/room_instances.gd")

# The courtyard is scenery, outside the playable room. Keep the existing trees
# and sill, then extend the view past the original lawn in three instanced batches.
const SKY_SHADER := """
shader_type sky;
void sky() {
	float t = smoothstep(-0.02, 0.63, EYEDIR.y);
	COLOR = mix(vec3(0.86, 0.94, 0.96), vec3(0.39, 0.72, 0.92), pow(t, 0.53));
}
"""

const GLAZING_SHADER := """
shader_type spatial;
render_mode unshaded, shadows_disabled, depth_draw_never;
varying vec3 pos;
void vertex() {
	pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	float fresnel = pow(max(0.0, 1.0 - abs(dot(VIEW, NORMAL))), 2.0);
	float band = fract((pos.z - pos.y * 0.57 + VIEW.x * 0.34) * 0.41);
	float highlight = 1.0 - smoothstep(0.025, 0.105, abs(band - 0.38));
	ALBEDO = vec3(0.84, 0.96, 1.0);
	ALPHA = 0.026 + 0.11 * fresnel + 0.085 * highlight + 0.04 * (1.0 - UV.y);
}
"""

const GARDEN_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;
uniform vec4 tint : source_color = vec4(1.0);
uniform bool lawn = false;
uniform bool leaves = false;
varying vec3 world_pos;
varying vec3 world_normal;
void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if ((leaves || lawn) && world_pos.y > 1.25) {
		float phase = TIME * 0.84 + world_pos.z * 0.76;
		float breeze = sin(phase) + 0.31 * sin(phase * 2.5 + world_pos.x);
		VERTEX.z += 0.035 * breeze * smoothstep(1.25, 4.2, world_pos.y);
	}
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}
void fragment() {
	vec3 base = tint.rgb * COLOR.rgb;
	vec3 n = normalize(world_normal);
	float light = dot(n, normalize(vec3(0.43, 0.82, -0.37))) * 0.5 + 0.5;
	if (lawn && world_pos.y < 0.0) {
		base = vec3(0.68, 0.83, 0.53);
		float garden_shadow = smoothstep(-7.68, -6.68, world_pos.x);
		light = 0.20 + 0.72 * garden_shadow;
	} else if (leaves || lawn) {
		float spring = smoothstep(1.7, 4.7, world_pos.y);
		base = mix(base * vec3(0.85, 0.92, 0.95), base + vec3(0.11, 0.07, 0.0), spring);
	}
	vec3 lit = base * mix(vec3(0.61, 0.77, 0.81), vec3(1.08, 1.05, 0.94), light);
	float dist = length(world_pos.xz - CAMERA_POSITION_WORLD.xz);
	float haze = 0.06 + 0.63 * smoothstep(7.0, 48.0, dist);
	ALBEDO = mix(lit, vec3(0.88, 0.94, 0.99), haze);
}
"""

var _shader := Shader.new()
var _boxes: Array = []
var _crowns: Array = []
var _branches: Array = []
var _random := RandomNumberGenerator.new()


func build(room: Node, environment: Environment) -> void:
	name = "SchoolGarden"
	_random.seed = 1321
	var sky_shader := Shader.new()
	sky_shader.code = SKY_SHADER
	var sky_material := ShaderMaterial.new()
	sky_material.shader = sky_shader
	environment.background_mode = Environment.BG_SKY
	environment.sky = Sky.new()
	environment.sky.sky_material = sky_material
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	_shader.code = GARDEN_SHADER
	_recolor_trees(room)
	_glazing()
	_horizon()
	_school_wing(-22.0, -11.2, 6, 2)
	_school_wing(-25.0, 9.0, 7, 2)
	_garden()
	var crown := SphereMesh.new()
	crown.radial_segments = 8
	crown.rings = 4
	crown.height = 1.0
	var branch := CylinderMesh.new()
	branch.top_radius = 0.32
	branch.bottom_radius = 0.50
	branch.radial_segments = 7
	branch.height = 1.0
	var material := ShaderMaterial.new()
	material.shader = _shader
	INSTANCES.attach(self, "Courtyard", BoxMesh.new(), _boxes, material)
	INSTANCES.attach(self, "Foliage", crown, _crowns, material)
	INSTANCES.attach(self, "Branches", branch, _branches, material)


func _glazing() -> void:
	# Section 4 has its own moving, already glazed lower sash. Leave it free.
	var panes: Array = []
	var widths := [0.974, 1.684, 1.684, 1.684, 1.684, 1.274]
	var centers := [5.41, 3.815, 1.865, -0.085, -2.035, -3.78]
	for i in centers.size():
		for upper in [true, false]:
			if i == 3 and not upper:
				continue
			var center := Vector3(-4.37, 2.21 if upper else 1.335, centers[i])
			var size := Vector3(widths[i], 0.922 if upper else 0.747, 1.0)
			var basis := Basis(Vector3.UP, PI * 0.5).scaled_local(size)
			panes.append([Transform3D(basis, center), Color.WHITE])
	var glass := ShaderMaterial.new()
	glass.shader = Shader.new()
	glass.shader.code = GLAZING_SHADER
	INSTANCES.attach(self, "FixedPanes", QuadMesh.new(), panes, glass)


func _recolor_trees(room: Node) -> void:
	var palette := {"oak": "ab805a", "leaf": "7bb766", "olive": "5b9e63", "outdoor": "99c76c",
		"sage": "bdcbbf", "trim": "f2eddb", "cream": "e8dbbf"}
	for node: MeshInstance3D in room.find_children("Exterior*", "MeshInstance3D", true, false):
		var key := node.get_active_material(0).resource_name.to_lower()
		if not palette.has(key):
			continue
		var material := ShaderMaterial.new()
		material.shader = _shader
		material.set_shader_parameter("tint", Color(palette[key]))
		material.set_shader_parameter("lawn", key == "outdoor")
		material.set_shader_parameter("leaves", key in ["leaf", "olive"])
		node.material_override = material


func _horizon() -> void:
	for i in range(-5, 6):
		var center := Vector3(-48.0, -2.0, i * 14.0 + 1.8)
		_crown(center, Vector3(34, _random.randf_range(12.0, 21.0), 33), Color("7dafae"))
	# Tree line, with lower groups of broad oaks among taller poplars.
	for i in range(-26, 27):
		var height := _random.randf_range(2.6, 4.25)
		var oak := i % 4 != 0
		var center := Vector3(_random.randf_range(-32.0, -27.0), 1.0, i * 2.0)
		_crown(center, Vector3(5, height, 5) if oak else Vector3(2.4, height * 1.8, 2.4), Color("629b7a") if oak else Color("4c886c"))
	for group: Vector3 in [Vector3(-40, 11, -23), Vector3(-43, 16, -1), Vector3(-44, 8, 24)]:
		for i in 5:
			var size := _random.randf_range(3.2, 8.0)
			_crown(group + Vector3(0.0, size * 0.17, (i - 2) * 3.2), Vector3(5, size * 0.7, size * 1.55), Color("fffefa"))


func _school_wing(x: float, z: float, bays: int, floors: int) -> void:
	var width := bays * 2.6
	var height := floors * 2.74
	_box(Vector3(x - 2.0, height * 0.5 - 0.4, z), Vector3(4, height, width), Color("e6c6a0"))
	_box(Vector3(x - 2.0, height - 0.31, z), Vector3(4.5, 0.24, width + 0.5), Color("4e7378"))
	_box(Vector3(x - 1.5, height + 0.03, z - 2.0), Vector3(1.7, 0.55, 2.5), Color("bbcdc4"))
	for floor_index in floors:
		var y := 1.12 + 2.74 * floor_index
		_box(Vector3(x, y - 0.85, z), Vector3(0.32, 0.15, width), Color("fff4df"))
		for i in bays:
			var at := Vector3(x + 0.01, y, z - width * 0.5 + 1.3 + i * 2.6)
			_box(at, Vector3(0.13, 1.57, 1.95), Color("6b99aa") if i % 3 != 1 else Color("8baebb"))
			_box(at + Vector3(0.10, 0, 0), Vector3(0.08, 1.56, 0.09), Color("e4e6d9"))
			_box(at + Vector3(0.10, 0.44, 0), Vector3(0.08, 0.08, 1.95), Color("e4e6d9"))


func _garden() -> void:
	# Branches start inside the nine existing trunks, below their crowns.
	for tree: Vector3 in [Vector3(-13.07, 3.85, -10.90), Vector3(-8.62, 3.04, -9.47),
			Vector3(-9.97, 3.0, -6.46), Vector3(-7.5, 2.36, -5.2), Vector3(-7.12, 2.8, -2.2),
			Vector3(-11.65, 3.66, -1.38), Vector3(-9.77, 2.92, 2.3), Vector3(-8.6, 2.73, 6.11),
			Vector3(-11.87, 3.81, 9.83)]:
		for side in [-1, 1]:
			var start := tree - Vector3.UP * (1.80 if side < 0 else 1.56)
			var end := tree + Vector3(0.13 * side, -0.32, 0.56 * side)
			var up := (end - start).normalized()
			var front := Vector3.RIGHT.cross(up).normalized()
			var basis := Basis(up.cross(front), up, front).scaled_local(Vector3(0.108, start.distance_to(end), 0.108))
			_branches.append([Transform3D(basis, (start + end) * 0.5), Color("aa7e56")])
	for i in range(-15, 16):
		var center := Vector3(_random.randf_range(-19.1, -15.0), 0.21, i * 1.8)
		var height := _random.randf_range(1.3, 2.4)
		_crown(center, Vector3(4.2, height, 3.8), Color("7fb552") if i % 2 == 0 else Color("5f9a69"))
	for i in range(-15, 16):
		var center := Vector3(-9.19 + _random.randf_range(-0.16, 0.16), 0.29, i * 0.79)
		var height := _random.randf_range(0.77, 1.7)
		_crown(center, Vector3(1.38, height, 1.66), Color("7ea94f") if i % 3 == 0 else Color("66994e"))
	# Beds of pale flowers along the low garden wall.
	for i in range(-28, 29):
		var at := Vector3(_random.randf_range(-7.94, -7.54), _random.randf_range(-0.14, 0.01), i * 0.34)
		_crown(at, Vector3(0.79, 0.83, 0.97), Color("79ad53") if i % 2 == 0 else Color("4c945f"))
		for j in 3:
			var offset := Vector3(_random.randf_range(0.0, 0.21), _random.randf_range(0.30, 0.43), _random.randf_range(-0.19, 0.19))
			_crown(at + offset, Vector3(0.11, 0.11, 0.11), Color("ffe67c") if i % 3 == 0 else Color("fffbe5"))


func _box(center: Vector3, size: Vector3, color: Color) -> void:
	_boxes.append([Transform3D(Basis.from_scale(size), center), color])


func _crown(center: Vector3, size: Vector3, color: Color) -> void:
	var yaw := Basis(Vector3.UP, _random.randf_range(-0.7, 0.7))
	_crowns.append([Transform3D(yaw.scaled_local(size), center), color])
