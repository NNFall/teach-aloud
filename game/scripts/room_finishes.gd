extends RefCounted

# Room geometry is batched by finish, with no UVs. Work in metres so the timber
# has the same grain scale at each desk and the room edges keep a soft penumbra.
const FINISH_SHADER := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;
uniform vec4 tint : source_color;
uniform bool wood = false;
uniform bool floorboards = false;
uniform bool ceiling = false;
varying vec3 p;

void vertex() {
	p = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float grain(vec2 coord) {
	float across = coord.y + 0.013 * sin(coord.x * 2.4 + coord.y * 8.0)
		+ 0.005 * sin(coord.x * 4.1 + coord.y * 5.2);
	float fade = 1.0 - smoothstep(0.002, 0.019, fwidth(across));
	float fine = sin(393.0 * across + 2.0 * sin(across * 79.0));
	float broad = sin(133.0 * across + 3.0 * sin(across * 23.0));
	float coarse = 1.0 - smoothstep(0.018, 0.073, fwidth(across));
	return 0.996 + fade * (0.010 * fine + 0.012 * broad) + coarse * 0.009 * sin(49.0 * across + sin(across * 19.0));
}

float wall_contact(vec2 offset, vec2 extent) {
	float dist = length(max(abs(offset) - extent, vec2(0.0)));
	return 0.84 + 0.16 * smoothstep(0.0, 0.089, dist);
}

void fragment() {
	vec3 base = tint.rgb;
	float side = 4.28 - abs(p.x);
	float end = min(p.z + 4.48, 5.94 - p.z);
	float edge = min(side, end);
	float west = 1.0 - smoothstep(-4.3, 2.5, p.x);
	if (wood) {
		base *= grain(vec2(p.x + p.y * 0.43, p.z + p.y * 0.66));
		base *= mix(0.94, 1.06, west);
		if (floorboards) {
			base *= 0.80 + 0.20 * smoothstep(0.0, 0.51, edge);
			base *= 0.94 + 0.06 * smoothstep(0.0, 2.8, end);
		}
	} else if (ceiling) {
		base *= 0.86 + 0.14 * smoothstep(0.0, 0.63, edge);
		base *= mix(1.02, 1.12, west);
		vec4 d = abs(vec4(p.z) - vec4(-3.18, -0.36, 2.42, 5.0));
		float beam = min(min(d.x, d.y), min(d.z, d.w));
		base *= 0.92 + 0.08 * smoothstep(0.01, 0.185, beam);
	} else {
		float corner = max(side, end);
		float lip = 3.1 - p.y;
		base *= 0.86 + 0.14 * smoothstep(0.0, 0.46, corner);
		base *= 0.88 + 0.12 * smoothstep(0.0, 0.44, lip);
		base *= 0.87 + 0.13 * smoothstep(0.0, 0.68, p.y);
		base *= mix(0.91, 1.08, west);
		if (p.x > 4.25) {
			base *= wall_contact(p.zy - vec2(1.988, 1.836), vec2(1.38, 0.64));
			base *= wall_contact(p.zy - vec2(-1.33, 2.11), vec2(0.838, 0.47));
		} else if (p.z < -4.46) {
			base *= wall_contact(p.xy - vec2(0.144, 1.99), vec2(1.69, 1.0));
			base *= wall_contact(p.xy - vec2(-2.87, 0.86), vec2(0.53, 0.90));
		} else if (p.z > 5.91) {
			base *= wall_contact(p.xy - vec2(0.025, 1.85), vec2(3.022, 0.942));
		}
	}
	ALBEDO = base;
	ROUGHNESS = 0.82;
}
"""


static func apply(room: Node) -> void:
	if room == null:
		return
	var finish := Shader.new()
	finish.code = FINISH_SHADER
	for node: MeshInstance3D in room.find_children("*", "MeshInstance3D", true, false):
		if node.name.begins_with("Exterior"):
			continue
		# With the current window head (2.71 m) and sun slope (1:2), the
		# direct beam meets the floor at X=1.16. Batches entirely east of
		# this margin (printer, kit parts, labels) only need to receive light.
		var bounds := node.global_transform * node.get_aabb()
		if bounds.position.x > 2.2:
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for surface in node.mesh.get_surface_count():
			var base := node.get_active_material(surface) as StandardMaterial3D
			if base == null:
				continue
			var key := base.resource_name.to_lower()
			var floorboards := key.begins_with("floorboard")
			var wood := floorboards or key in ["birch", "maple"]
			if wood or key in ["chalk wall", "warm white", "sage"]:
				var material := ShaderMaterial.new()
				material.shader = finish
				var tint := base.albedo_color
				if floorboards:
					node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
					tint = tint.lerp(Color("d4b28e"), 0.20)
				elif wood:
					tint = tint.lerp(Color("ebcca2"), 0.61)
				elif key == "sage":
					tint = Color("98bcb0")
				else:
					tint = Color("fff7e9") if key == "warm white" else Color("f5efdf")
				material.set_shader_parameter("tint", tint)
				material.set_shader_parameter("wood", wood)
				material.set_shader_parameter("floorboards", floorboards)
				material.set_shader_parameter("ceiling", key == "warm white")
				node.set_surface_override_material(surface, material)
				if key == "chalk wall":
					_join_rear_corner(room, material)
			elif key == "warm diffusion panel":
				var glow := base.duplicate() as StandardMaterial3D
				glow.emission_energy_multiplier *= 0.81
				node.set_surface_override_material(surface, glow)


static func _join_rear_corner(room: Node, wall: Material) -> void:
	# The east plaster in the GLB stops at Z=5.8475, leaving daylight in the
	# joint with the rear wall (Z=5.94). The return fits inside the wall collider.
	var corner := MeshInstance3D.new()
	corner.name = "PlasterReturn"
	var block := BoxMesh.new()
	block.size = Vector3(0.21, 3.10, 0.12)
	corner.mesh = block
	corner.material_override = wall
	corner.position = Vector3(4.39, 1.55, 5.90)
	room.add_child(corner)
