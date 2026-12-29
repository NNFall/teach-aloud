extends Node3D

# Compatibility renderer: the room has no lightmap or screen-space occlusion.
# Window light sets the direction; broad fills keep faces and desk props legible.
const ROOM_FINISHES := preload("res://scripts/room_finishes.gd")
const SCHOOL_GARDEN := preload("res://scripts/school_garden.gd")
const CONTACT_SHADER = """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

// x: density, y: solid core, z: round-to-square footprint.
uniform vec3 profile = vec3(0.27, 0.12, 0.0);
uniform bool batch = false;
uniform vec4 bounds = vec4(-20.0, -20.0, 20.0, 20.0);
varying vec3 shape;
varying vec2 position_xz;

void vertex() {
	shape = batch ? INSTANCE_CUSTOM.xyz : profile;
	position_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	vec2 offset = abs(UV * 2.0 - 1.0);
	float radius = mix(length(offset), max(offset.x, offset.y), shape.z);
	vec2 edge = min(position_xz - bounds.xy, bounds.zw - position_xz);
	float feather = 1.0 - smoothstep(shape.y, 1.0, radius);
	ALBEDO = vec3(0.12, 0.10, 0.13);
	ALPHA = shape.x * feather * smoothstep(0.0, 0.016, min(edge.x, edge.y));
}
"""

var _world: Node3D
var _ready_lights := false
var _floor_height := 0.0015
var _contact_shader: Shader
var _pupil_shadows := {}
var _item_shadows := {}
var _supports: Array[AABB] = []
var _static_transforms: Array[Transform3D] = []
var _static_profiles: Array[Color] = []


func setup() -> void:
	if _ready_lights:
		return
	_ready_lights = true
	_world = get_parent() as Node3D
	var environment := _add_environment()
	_add_daylight()
	_add_fill("WindowSkyBounce", Vector3(-3.90, 2.37, 1.8), Vector3(-0.2, 0.4, 1.08), Color("def2ff"), 0.39, 6.6)
	_add_fill("RoomBounce", Vector3(-0.66, 2.48, -3.69), Vector3(0.08, 0.72, 0.62), Color("fff7ec"), 0.25, 6.6)
	_add_fill("RearWallBounce", Vector3(-1.06, 2.42, 2.32), Vector3(0.10, 1.55, 5.85), Color("fff9ef"), 0.40, 5.45)
	for depth: float in [-2.4, 2.6]:
		_add_fill("CeilingBounce", Vector3(-0.48, 0.89, depth), Vector3(0.50, 3.03, depth), Color("fff3db"), 0.37, 5.6)
	_add_fill("DeskLamp", Vector3(-0.27, 1.14, -2.93), Vector3(-0.20, 0.80, -2.88), Color("ffdda5"), 0.17, 0.57)
	if _world != null:
		var room := _world.get_node_or_null("Classroom")
		ROOM_FINISHES.apply(room)
		if room != null:
			var garden := SCHOOL_GARDEN.new()
			add_child(garden)
			garden.build(room, environment)
		_add_floor_contacts(_world.get("layout"))


func _add_environment() -> Environment:
	var world_environment := WorldEnvironment.new()
	world_environment.name = "ClassroomEnvironment"
	var sky := Environment.new()
	sky.background_mode = Environment.BG_COLOR
	sky.background_color = Color("c0d4e4")
	sky.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	sky.ambient_light_color = Color("edf4ff")
	sky.ambient_light_energy = 0.56
	world_environment.environment = sky
	add_child(world_environment)
	return sky


func _add_daylight() -> void:
	var sun := DirectionalLight3D.new()
	sun.name = "WindowDaylight"
	sun.light_color = Color("fff3d8")
	sun.light_energy = 0.49
	sun.light_specular = 0.12
	sun.shadow_enabled = true
	sun.shadow_blur = 1.9
	sun.shadow_bias = 0.10
	sun.shadow_normal_bias = 0.95
	sun.shadow_opacity = 0.89
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_split_1 = 0.17
	sun.directional_shadow_split_2 = 0.42
	sun.directional_shadow_split_3 = 0.73
	sun.directional_shadow_max_distance = 13.0
	sun.directional_shadow_blend_splits = true
	add_child(sun)
	sun.position = Vector3(-5.3, 4.40, 3.15)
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


func _add_floor_contacts(layout_value: Variant) -> void:
	if not layout_value is Dictionary:
		return
	var colliders: Array = layout_value.get("colliders", [])
	_contact_shader = Shader.new()
	_contact_shader.code = CONTACT_SHADER
	var table_shadow := Color(0.25, 0.24, 0.22)
	var chair_shadow := Color(0.17, 0.11, 0.1)
	var foot_shadow := Color(0.39, 0.14, 0.0)
	var chair_tip := Color(0.30, 0.09, 0.0)
	for collider: Dictionary in colliders:
		if collider.get("id") == "floor":
			_floor_height = float(collider["pos"][1]) + float(collider["size"][1]) * 0.5
			break
	for collider: Dictionary in colliders:
		var id := str(collider.get("id", ""))
		var at: Array = collider["pos"]
		var span: Array = collider["size"]
		var origin := Vector3(at[0], _floor_height + 0.003, at[2])
		if id.begins_with("desk_") or id in ["teacher_desk", "robot_lab"]:
			var top := Vector3(at[0], float(at[1]) + float(span[1]) * 0.5, at[2])
			var area := Vector3(span[0], 0, span[2])
			_supports.append(AABB(top - area * 0.5, area))
			_fixed_contact(origin, Vector2(span[0] * 1.45, span[2] * 1.85), table_shadow)
			var legs := Vector2(span[0] * 0.5 - 0.133, span[2] * 0.5 - 0.119)
			if id == "robot_lab":
				legs = Vector2(0.73, 0.397)
			for side_x: float in [-1.0, 1.0]:
				for side_z: float in [-1.0, 1.0]:
					var offset := Vector3(side_x * legs.x, 0.0, side_z * legs.y)
					_fixed_contact(origin + offset, Vector2(0.32, 0.30), foot_shadow)
		elif id.begins_with("chair_") or id == "teacher_chair":
			_fixed_contact(origin, Vector2(span[0] * 1.95, span[2] * 1.95), chair_shadow)
			for side_x: float in [-1.0, 1.0]:
				for side_z: float in [-1.0, 1.0]:
					var offset := Vector3(0.208 * side_x, 0, 0.195 * side_z + (0.017 if id == "teacher_chair" else -0.017))
					_fixed_contact(origin + offset, Vector2(0.20, 0.18), chair_tip)
		elif id in ["equipment_cabinet", "supply_cabinet", "printer_stand", "kit_shelf"]:
			_fixed_contact(origin, Vector2(span[0] * 1.85, span[2] * 1.75), table_shadow)
		elif id in ["laptop", "teacher_book", "teacher_stack", "teacher_notes"]:
			origin.y = 0.806
			_fixed_contact(origin, Vector2(span[0] * 1.36, span[2] * 1.37), Color(0.31, 0.55, 0.64))
		elif id.begins_with("desktop_monitor_") or id.begins_with("tablet_"):
			origin.y = 0.782
			_fixed_contact(origin, Vector2(0.48, 0.26), chair_shadow)
	# Small fixed props are batched into the room GLB. Their pivot points are
	# independent of the larger interaction boxes around them.
	_fixed_contact(Vector3(-0.556, 0.806, -2.866), Vector2(0.35, 0.35), Color(0.38, 0.4, 0.0))
	_fixed_contact(Vector3(3.964, 0.953, 4.46), Vector2(0.51, 0.51), Color(0.38, 0.3, 0.0))
	_fixed_contact(Vector3(3.75, 0.98, -1.68), Vector2(0.61, 0.60), table_shadow)
	for position_xz: Vector2 in [Vector2(-2.45, -1.45), Vector2(-2.28, 2.19), Vector2(2.71, 0.46)]:
		_fixed_contact(Vector3(position_xz.x, 0.782, position_xz.y), Vector2(0.46, 0.33), Color(0.33, 0.20, 0.10))
	_commit_fixed_contacts()
	var items: Dictionary = _world.get("items")
	for id: String in items:
		var size: Vector3 = items[id]["size"]
		var span := Vector2(size.x, size.z) * 1.33 + Vector2(0.055, 0.055)
		_item_shadows[id] = _moving_contact(span, Vector3(0.37, 0.49, 0.58))


func _fixed_contact(at: Vector3, size: Vector2, profile: Color) -> void:
	_static_transforms.append(Transform3D(Basis.from_scale(Vector3(size.x, 1.0, size.y)), at))
	_static_profiles.append(profile)


# All desk, chair and cabinet feet share one draw call.
func _commit_fixed_contacts() -> void:
	var mesh := PlaneMesh.new()
	mesh.size = Vector2.ONE
	var contacts := MultiMesh.new()
	contacts.mesh = mesh
	contacts.transform_format = MultiMesh.TRANSFORM_3D
	contacts.use_custom_data = true
	contacts.instance_count = _static_transforms.size()
	for i in contacts.instance_count:
		contacts.set_instance_transform(i, _static_transforms[i])
		contacts.set_instance_custom_data(i, _static_profiles[i])
	_static_transforms.clear()
	_static_profiles.clear()
	var material := ShaderMaterial.new()
	material.shader = _contact_shader
	material.set_shader_parameter("batch", true)
	var group := MultiMeshInstance3D.new()
	group.name = "FurnitureContacts"
	group.multimesh = contacts
	group.material_override = material
	group.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(group)


func _moving_contact(dimensions: Vector2, profile: Vector3) -> MeshInstance3D:
	var material := ShaderMaterial.new()
	material.shader = _contact_shader
	material.set_shader_parameter("profile", profile)
	var mesh := PlaneMesh.new()
	mesh.size = dimensions
	var patch := MeshInstance3D.new()
	patch.mesh = mesh
	patch.material_override = material
	patch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(patch)
	patch.hide()
	return patch


func _process(_delta: float) -> void:
	if _contact_shader == null or not is_instance_valid(_world):
		return
	var items: Dictionary = _world.get("items")
	for id: String in _item_shadows:
		var patch: MeshInstance3D = _item_shadows[id]
		if not items.has(id) or not str(items[id]["holder"]).is_empty():
			patch.hide()
			continue
		var item: Node3D = items[id]["node"]
		if not patch.visible or patch.global_position.distance_squared_to(item.global_position) > 0.0001:
			_resting_shadow(item.global_position, patch)
	var pupils: Dictionary = _world.get("pupils")
	for id: String in pupils:
		var pupil := pupils[id] as Node3D
		if not is_instance_valid(pupil):
			continue
		if not _pupil_shadows.has(id):
			_pupil_shadows[id] = _find_sole_contacts(pupil)
		for contact: Dictionary in _pupil_shadows[id]:
			var sole: Node3D = contact["sole"]
			var shade: MeshInstance3D = contact["patch"]
			if not is_instance_valid(sole) or not sole.is_visible_in_tree():
				shade.hide()
				continue
			var at := sole.to_global(contact["offset"])
			var lift := smoothstep(0.01, 0.17, at.y - _floor_height)
			shade.visible = lift < 1.0
			if not shade.visible:
				continue
			shade.global_position = Vector3(at.x, _floor_height + 0.004, at.z)
			shade.rotation.y = sole.global_rotation.y
			var material := shade.material_override as ShaderMaterial
			material.set_shader_parameter("profile", Vector3(0.39 * (1.0 - lift), 0.21, 0.0))


func _resting_shadow(at: Vector3, patch: MeshInstance3D) -> void:
	var top := _floor_height
	var bounds := Vector4(-20.0, -20.0, 20.0, 20.0)
	for surface in _supports:
		if surface.grow(0.012).has_point(at):
			top = surface.position.y
			bounds = Vector4(surface.position.x, surface.position.z, surface.end.x, surface.end.z)
			break
	# A carried item, or one above a gap, casts no detached contact patch.
	patch.visible = absf(at.y - top) < 0.012
	if patch.visible:
		patch.global_position = Vector3(at.x, top + 0.0016, at.z)
		(patch.material_override as ShaderMaterial).set_shader_parameter("bounds", bounds)


func _find_sole_contacts(pupil: Node3D) -> Array[Dictionary]:
	var contacts: Array[Dictionary] = []
	for part: String in ["FootL", "FootR"]:
		var shoe := pupil.find_child(part, true, false) as Node3D
		if shoe == null:
			continue
		# Use the foot's complete local outline. Color and trim differ by pupil.
		var outline := AABB()
		var to_local_foot := shoe.global_transform.affine_inverse()
		for mesh: MeshInstance3D in shoe.find_children("*", "MeshInstance3D", true, false):
			var bounds := (to_local_foot * mesh.global_transform) * mesh.get_aabb()
			outline = outline.merge(bounds) if outline.has_volume() else bounds
		if not outline.has_volume():
			continue
		var offset := outline.get_center()
		offset.y = outline.position.y
		var size := Vector2(outline.size.x + 0.17, outline.size.z + 0.15)
		var patch := _moving_contact(size, Vector3(0.39, 0.21, 0.0))
		contacts.append({"sole": shoe, "patch": patch, "offset": offset})
	return contacts
