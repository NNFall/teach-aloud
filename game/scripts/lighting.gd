extends Node3D

# Window light supplies the direction. Cool ambient and two wide fills keep the
# shadow side readable without placing bright point sources next to the ceiling.
const CONTACT_SHADER = """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform float density = 0.18;

void fragment() {
	vec2 offset = UV * 2.0 - 1.0;
	float feather = 1.0 - smoothstep(0.10, 1.0, length(offset));
	ALBEDO = vec3(0.12, 0.13, 0.13);
	ALPHA = density * feather * feather;
}
"""

var _world: Node3D
var _ready_lights := false
var _floor_height := 0.0015
var _contact_shader: Shader
var _pupil_shadow_material: ShaderMaterial
var _pupil_shadows := {}


func setup() -> void:
	if _ready_lights:
		return
	_ready_lights = true
	_world = get_parent() as Node3D
	_add_environment()
	_add_daylight()
	_add_fill("WindowSkyBounce", Vector3(-3.57, 2.51, 0.32), Vector3(0.0, 0.75, -0.65), Color("e6f4ff"), 0.16, 5.3)
	_add_fill("RoomBounce", Vector3(0.10, 2.31, -3.69), Vector3(0.08, 1.12, 0.62), Color("eef5ff"), 0.19, 6.6)
	_add_fill("RearWallBounce", Vector3(-1.06, 2.42, 2.32), Vector3(0.10, 1.55, 5.85), Color("f5f8ff"), 0.24, 5.45)
	for depth: float in [-2.4, 2.6]:
		_add_fill("CeilingBounce", Vector3(-0.48, 0.89, depth), Vector3(0.50, 3.03, depth), Color("fff4df"), 0.19, 5.6)
	if _world != null:
		_retone_room(_world.get_node_or_null("Classroom"))
		_add_floor_contacts(_world.get("layout"))


func _add_environment() -> void:
	var world_environment := WorldEnvironment.new()
	world_environment.name = "ClassroomEnvironment"
	var sky := Environment.new()
	sky.background_mode = Environment.BG_COLOR
	sky.background_color = Color("c0d4e4")
	sky.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	sky.ambient_light_color = Color("f7f5f0")
	sky.ambient_light_energy = 0.58
	world_environment.environment = sky
	add_child(world_environment)


func _add_daylight() -> void:
	var sun := DirectionalLight3D.new()
	sun.name = "WindowDaylight"
	sun.light_color = Color("fff5e3")
	sun.light_energy = 0.51
	sun.light_specular = 0.20
	sun.shadow_enabled = true
	sun.shadow_blur = 1.55
	sun.shadow_bias = 0.138
	sun.shadow_normal_bias = 1.14
	sun.shadow_opacity = 0.76
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_split_1 = 0.17
	sun.directional_shadow_split_2 = 0.42
	sun.directional_shadow_split_3 = 0.73
	sun.directional_shadow_max_distance = 13.0
	sun.directional_shadow_blend_splits = true
	add_child(sun)
	sun.position = Vector3(-5.3, 4.65, 3.80)
	sun.look_at(Vector3(2.6, 0.45, -0.10))


func _add_fill(id: String, from: Vector3, to: Vector3, color: Color, strength: float, distance: float) -> void:
	var fill := SpotLight3D.new()
	fill.name = id
	fill.position = from
	fill.light_color = color
	fill.light_energy = strength
	fill.light_specular = 0.0
	fill.spot_range = distance
	fill.spot_angle = 69.0
	fill.spot_attenuation = 0.88
	fill.spot_angle_attenuation = 1.1
	add_child(fill)
	fill.look_at(to)


# The GLB is already split by material. Override only the specified room surfaces.
# Slides, characters, and the portable pieces retain their published colors.
func _retone_room(room: Node) -> void:
	if room == null:
		return
	for node in room.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		for surface_index in range(mesh_instance.mesh.get_surface_count()):
			var base := mesh_instance.get_active_material(surface_index) as StandardMaterial3D
			if base == null:
				continue
			var key := base.resource_name.to_lower()
			var adjusted: StandardMaterial3D
			if key.begins_with("floorboard"):
				# The floor still receives shadows. Removing its overlapping board
				# edges from shadow maps keeps shallow sunlight patches clean.
				mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				adjusted = base.duplicate()
				adjusted.albedo_color = base.albedo_color.lerp(Color("dec3a7"), 0.31)
				adjusted.roughness = 0.67
			elif key in ["birch", "maple"]:
				adjusted = base.duplicate()
				adjusted.albedo_color = base.albedo_color.lerp(Color("dcc4a6"), 0.42)
				adjusted.roughness = 0.69
			elif key in ["chalk wall", "warm white"]:
				adjusted = base.duplicate()
				adjusted.albedo_color = base.albedo_color.lerp(Color("f0ebe1"), 0.39)
				adjusted.roughness = 0.86
			elif key == "warm diffusion panel":
				adjusted = base.duplicate()
				adjusted.emission_energy_multiplier *= 0.72
			if adjusted != null:
				mesh_instance.set_surface_override_material(surface_index, adjusted)


func _add_floor_contacts(layout_value: Variant) -> void:
	if not layout_value is Dictionary:
		return
	var colliders: Array = layout_value.get("colliders", [])
	_contact_shader = Shader.new()
	_contact_shader.code = CONTACT_SHADER
	var table_shadow := _shadow_material(0.22)
	var chair_shadow := _shadow_material(0.17)
	var foot_shadow := _shadow_material(0.34)
	_pupil_shadow_material = _shadow_material(0.32)
	for collider: Dictionary in colliders:
		if collider.get("id") == "floor":
			_floor_height = float(collider["pos"][1]) + float(collider["size"][1]) * 0.5
			break
	for collider: Dictionary in colliders:
		var id := str(collider.get("id", ""))
		var at: Array = collider["pos"]
		var span: Array = collider["size"]
		var origin := Vector3(at[0], _floor_height + 0.003, at[2])
		if id.begins_with("desk_") or id == "teacher_desk":
			_place_contact(origin, Vector2(span[0] * 1.17, span[2] * 1.36), table_shadow)
			for side_x: float in [-1.0, 1.0]:
				for side_z: float in [-1.0, 1.0]:
					var offset := Vector3(side_x * (span[0] * 0.5 - 0.133), 0.0, side_z * (span[2] * 0.5 - 0.119))
					_place_contact(origin + offset, Vector2(0.33, 0.30), foot_shadow)
		elif id.begins_with("chair_") or id == "teacher_chair":
			_place_contact(origin, Vector2(span[0] * 1.7, span[2] * 1.7), chair_shadow)
		elif id in ["equipment_cabinet", "supply_cabinet", "printer_stand", "kit_shelf"]:
			_place_contact(origin, Vector2(span[0] * 1.6, span[2] * 1.35), table_shadow)


func _shadow_material(density: float) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = _contact_shader
	material.set_shader_parameter("density", density)
	return material


func _place_contact(at: Vector3, dimensions: Vector2, material: ShaderMaterial) -> MeshInstance3D:
	var mesh := PlaneMesh.new()
	mesh.size = dimensions
	var patch := MeshInstance3D.new()
	patch.mesh = mesh
	patch.material_override = material
	patch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(patch)
	patch.position = at
	return patch


func _process(_delta: float) -> void:
	if _pupil_shadow_material == null or not is_instance_valid(_world):
		return
	var pupils: Dictionary = _world.get("pupils")
	for id: String in pupils:
		var pupil := pupils[id] as Node3D
		if not is_instance_valid(pupil):
			continue
		if not _pupil_shadows.has(id):
			_pupil_shadows[id] = _find_sole_contacts(pupil)
		for contact: Dictionary in _pupil_shadows[id]:
			var sole: MeshInstance3D = contact["sole"]
			var shade: MeshInstance3D = contact["patch"]
			if not is_instance_valid(sole):
				shade.hide()
				continue
			var at := sole.to_global(sole.get_aabb().get_center())
			shade.visible = at.y < _floor_height + 0.25
			shade.global_position = Vector3(at.x, _floor_height + 0.004, at.z)


func _find_sole_contacts(pupil: Node3D) -> Array[Dictionary]:
	var contacts: Array[Dictionary] = []
	for child in pupil.find_children("*", "MeshInstance3D", true, false):
		var sole := child as MeshInstance3D
		if not sole.name.to_lower().contains("warm ivory"):
			continue
		var patch := _place_contact(Vector3.ZERO, Vector2(0.29, 0.35), _pupil_shadow_material)
		contacts.append({"sole": sole, "patch": patch})
	return contacts
