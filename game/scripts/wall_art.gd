extends Node3D

# The rear wall's inner face is at Z 5.94. These sit slightly proud of it.
const FRAME_DIMENSIONS := Vector2(1.25, 1.09)
const REAR_WALL_Z := 5.94
const ART_HEIGHT := 1.98
const ART_SPACING := 1.53
const PANEL_SHADER := """
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
uniform vec2 frame_half_size;
uniform float spacing;
uniform float frame_height;
varying vec3 pos;
void vertex() {
	pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	float nearest = clamp(round(pos.x / spacing), -1.0, 1.0) * spacing;
	vec2 offset = abs(pos.xy - vec2(nearest + 0.014, frame_height - 0.028));
	float d = length(max(offset - frame_half_size, vec2(0.0)));
	float shade = 0.79 + 0.21 * smoothstep(0.0, 0.082, d);
	float bounce = 1.0 - smoothstep(-2.45, 2.45, pos.x);
	ALBEDO = mix(vec3(0.23, 0.45, 0.43), vec3(0.34, 0.57, 0.52), bounce) * shade;
	ROUGHNESS = 0.89;
}
"""

const GEAR_ART := """
<svg xmlns="http://www.w3.org/2000/svg" width="384" height="336" viewBox="0 0 192 168">
  <path d="M0 0h192v168H0z" fill="#e0f0dc"/>
  <circle cx="96" cy="83" r="63" fill="none" stroke="#a9c2b9" stroke-width="2.6"/>
  <path d="M96 17v15m0 102v17M28 83h18m101 0h17" fill="none" stroke="#8daea5" stroke-width="2.8" stroke-linecap="round"/>
  <polygon points="134.7,73.1 147.5,75.7 147.5,90.3 134.7,92.9 134.5,93.8 144.2,102.4 136.9,115.1 124.6,111.0 124.0,111.6 128.1,123.9 115.4,131.2 106.8,121.5 105.9,121.7 103.3,134.5 88.7,134.5 86.1,121.7 85.2,121.5 76.6,131.2 63.9,123.9 68.0,111.6 67.4,111.0 55.1,115.1 47.8,102.4 57.5,93.8 57.3,92.9 44.5,90.3 44.5,75.7 57.3,73.1 57.5,72.2 47.8,63.6 55.1,50.9 67.4,55.0 68.0,54.4 63.9,42.1 76.6,34.8 85.2,44.5 86.1,44.3 88.7,31.5 103.3,31.5 105.9,44.3 106.8,44.5 115.4,34.8 128.1,42.1 124.0,54.4 124.6,55.0 136.9,50.9 144.2,63.6 134.5,72.2" fill="#84a99c" stroke="#335858" stroke-width="3.8" stroke-linejoin="round"/>
  <circle cx="96" cy="83" r="32" fill="#d8e6db" stroke="#335858" stroke-width="3.3"/>
  <circle cx="96" cy="83" r="13" fill="#e1ae6e" stroke="#335858" stroke-width="3.6"/>
  <path d="M96 55v13m0 29v14M68 83h13m30 0h13" fill="none" stroke="#6b9187" stroke-width="3.5" stroke-linecap="round"/>
</svg>
"""

const CIRCUIT_ART := """
<svg xmlns="http://www.w3.org/2000/svg" width="384" height="336" viewBox="0 0 192 168">
  <path d="M0 0h192v168H0z" fill="#ffefcd"/>
  <rect x="27" y="33" width="138" height="102" rx="14" fill="#b9c9ae" stroke="#456266" stroke-width="4"/>
  <path d="M46 69h23l14 14m70 20h-21l-14-14M90 64V53h31m-19 51v11H70" fill="none" stroke="#63847d" stroke-width="4.3" stroke-linejoin="round" stroke-linecap="round"/>
  <g fill="#e0ae78" stroke="#547069" stroke-width="2.5">
    <circle cx="46" cy="69" r="5.6"/><circle cx="148" cy="103" r="5.6"/>
    <circle cx="125" cy="53" r="5.6"/><circle cx="67" cy="115" r="5.6"/>
  </g>
  <rect x="78" y="65" width="38" height="38" rx="7" fill="#43686b" stroke="#354d53" stroke-width="3"/>
  <path d="M82 61v-5m10 5v-5m10 5v-5m10 5v-5m-30 51v5m10-5v5m10-5v5m10-5v5m-38-44h-5m5 10h-5m5 10h-5m5 10h-5m51-30h5m-5 10h5m-5 10h5m-5 10h5" fill="none" stroke="#e9eee1" stroke-width="3.1" stroke-linecap="round"/>
  <circle cx="87.5" cy="75" r="3" fill="#d7bb93"/>
  <path d="M42 47h9m88 0h9M42 121h9m88 0h9" fill="none" stroke="#6d8d85" stroke-width="3.8" stroke-linecap="round"/>
</svg>
"""

const ROBOT_ART := """
<svg xmlns="http://www.w3.org/2000/svg" width="384" height="336" viewBox="0 0 192 168">
  <path d="M0 0h192v168H0z" fill="#daedf3"/>
  <g stroke="#91b4ba" stroke-width="3" stroke-linecap="round" fill="none">
    <path d="M22 135h148M26 88h13M19 100h17M35 111h11"/>
    <path d="M148 34q11 6 13 16m-7-25q14 6 17 21"/>
  </g>
  <g stroke="#254e5c" stroke-width="4" stroke-linejoin="round">
    <ellipse cx="136" cy="106" rx="17" ry="25" fill="#345461"/>
    <rect x="44" y="78" width="104" height="38" rx="13" fill="#318280"/>
    <rect x="43" y="75" width="106" height="20" rx="9" fill="#efb34d"/>
    <rect x="46" y="71" width="101" height="16" rx="8" fill="#fbf8de"/>
    <rect x="88" y="59" width="29" height="15" rx="4" fill="#74a6a5"/>
    <g transform="rotate(-7 104 48)">
      <rect x="64" y="30" width="76" height="40" rx="18" fill="#3a7d80"/>
      <rect x="79" y="29" width="64" height="41" rx="19" fill="#efb34d"/>
      <rect x="84" y="34" width="54" height="31" rx="15" fill="#234757" stroke="none"/>
      <g fill="#f3f5e4" stroke="#6bcdc3" stroke-width="3">
        <circle cx="99" cy="49" r="10"/><circle cx="124" cy="49" r="10"/>
      </g>
      <g fill="#183c4d" stroke="none"><circle cx="101" cy="48" r="6"/><circle cx="126" cy="48" r="6"/></g>
    </g>
    <circle cx="76" cy="109" r="26" fill="#345461"/>
    <circle cx="76" cy="109" r="17" fill="#365465" stroke="#f7be57"/>
    <path d="M76 93v32M62 101l28 16M62 117l28-16" stroke="#f7be57"/>
    <circle cx="76" cy="109" r="6" fill="#f7ecdb" stroke-width="3"/>
  </g>
  <path d="M111 104h22" stroke="#acd8cc" stroke-width="4" stroke-linecap="round"/>
</svg>
"""


func _ready() -> void:
	name = "RearWallArt"
	var rim := StandardMaterial3D.new()
	rim.albedo_color = Color("987453")
	rim.roughness = 0.79
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color("e6c399")
	wood.roughness = 0.73
	_gallery(wood, rim)
	add_child(preload("res://scripts/printer_rack.gd").new())
	# On this wall the teacher sees the negative-X position on the right.
	_add_poster("Gear", ART_SPACING, GEAR_ART, rim, wood)
	_add_poster("Circuit", 0.0, CIRCUIT_ART, rim, wood)
	_add_poster("Rover", -ART_SPACING, ROBOT_ART, rim, wood)
	var layout: Variant = get_parent().get("layout")
	if layout is Dictionary and layout.get("screens") is Dictionary:
		var standby := preload("res://scripts/standby_display.gd").new()
		add_child(standby)
		standby.build(layout.screens)


func _gallery(wood: Material, rim: Material) -> void:
	# All trim stays within 6 cm of the wall, clear of the test bench and aisle.
	var panel := ShaderMaterial.new()
	panel.shader = Shader.new()
	panel.shader.code = PANEL_SHADER
	panel.set_shader_parameter("frame_half_size", FRAME_DIMENSIONS * 0.5)
	panel.set_shader_parameter("frame_height", ART_HEIGHT)
	panel.set_shader_parameter("spacing", ART_SPACING)
	var sage := StandardMaterial3D.new()
	sage.albedo_color = Color("98bcb0")
	var gallery := Node3D.new()
	gallery.name = "Gallery"
	gallery.position = Vector3(0.0, 1.88, REAR_WALL_Z)
	add_child(gallery)
	_frame_layer(gallery, Vector2(4.96, 1.87), 0.024, -0.012, panel)
	var rail := _frame_layer(gallery, Vector2(4.96, 0.055), 0.055, -0.028, wood)
	rail.position.y = -0.95
	var top := _frame_layer(gallery, Vector2(4.96, 0.042), 0.047, -0.024, wood)
	top.position.y = 0.935
	var plinth := _frame_layer(gallery, Vector2(8.53, 0.53), 0.028, -0.014, sage)
	plinth.position.y = 0.38 - gallery.position.y
	var cap := _frame_layer(gallery, Vector2(8.53, 0.044), 0.048, -0.024, wood)
	cap.position.y = 0.66 - gallery.position.y
	var slat := BoxMesh.new()
	slat.size = Vector3(0.063, 1.91, 0.041)
	slat.material = wood
	var bars := MultiMesh.new()
	bars.transform_format = MultiMesh.TRANSFORM_3D
	bars.mesh = slat
	bars.instance_count = 12
	for i in 2:
		var side := 1.0 if i == 0 else -1.0
		var back := _frame_layer(gallery, Vector2(0.56, 1.91), 0.012, -0.006, rim)
		back.position.x = side * 2.76
		for j in 6:
			bars.set_instance_transform(i * 6 + j, Transform3D(Basis.IDENTITY, Vector3(side * (2.53 + 0.092 * j), 0, -0.032)))
	var reeds := MultiMeshInstance3D.new()
	reeds.name = "OakSlats"
	reeds.multimesh = bars
	reeds.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gallery.add_child(reeds)


func _add_poster(id: String, x: float, svg: String, rim: Material, wood: Material) -> void:
	var image := Image.new()
	if image.load_svg_from_string(svg, 2.0) != OK:
		push_warning("Classroom poster failed to load: %s" % id)
		return
	image.generate_mipmaps()
	var frame := Node3D.new()
	frame.name = id
	frame.position = Vector3(x, ART_HEIGHT, REAR_WALL_Z)
	add_child(frame)
	_frame_layer(frame, FRAME_DIMENSIONS, 0.048, -0.024, rim)
	_frame_layer(frame, FRAME_DIMENSIONS - Vector2(0.028, 0.028), 0.018, -0.048, wood)

	var sheet := StandardMaterial3D.new()
	sheet.albedo_texture = ImageTexture.create_from_image(image)
	sheet.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	sheet.emission_enabled = true
	sheet.emission_texture = sheet.albedo_texture
	sheet.emission_energy_multiplier = 0.12
	sheet.roughness = 0.90
	var print_face := QuadMesh.new()
	print_face.size = FRAME_DIMENSIONS - Vector2(0.105, 0.105)
	var visible_print := MeshInstance3D.new()
	visible_print.name = "Print"
	visible_print.mesh = print_face
	visible_print.material_override = sheet
	visible_print.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	frame.add_child(visible_print)
	visible_print.rotation.y = PI
	visible_print.position.z = -0.058


func _frame_layer(parent: Node3D, size: Vector2, thickness: float, depth: float, material: Material) -> MeshInstance3D:
	var layer := BoxMesh.new()
	layer.size = Vector3(size.x, size.y, thickness)
	var instance := MeshInstance3D.new()
	instance.mesh = layer
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(instance)
	instance.position.z = depth
	return instance
