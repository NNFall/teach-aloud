extends Node3D

const WARM := 23
const COOL := 17
const RATE := float(WARM - COOL) / 15.0
const ROWS := WARM - COOL + 1
const DIGITS := {
	0: "M0 39 Q0 0 36 0 Q72 0 72 39 V91 Q72 130 36 130 Q0 130 0 91 Z",
	1: "M7 25 L39 0 V130 M9 130 H69",
	2: "M0 28 C6 -11 72 -10 72 29 C72 48 62 59 42 74 Q0 104 0 130 H74",
	3: "M0 0 H68 L28 54 C89 46 86 130 34 130 Q9 130 -2 111",
	7: "M0 0 H72 L17 130",
	8: "M36 60 C-7 60 -7 0 36 0 C79 0 79 60 36 60 C-15 60 -15 130 36 130 C87 130 87 60 36 60",
	9: "M72 42 C72 -14 0 -14 0 42 C0 92 61 88 72 53 V42 V82 Q72 143 9 127",
}

# Each streamer starts at a fixed clip. Bend its centre line along an arc,
# with a travelling ripple and a slight phase difference between the two.
const WIND := """
shader_type spatial;
render_mode cull_disabled, unshaded;
uniform vec2 breeze = vec2(0.0);
void vertex() {
	float t = UV.y;
	float shorter = step(0.0, VERTEX.x);
	float phase = 5.0 * breeze.x - 3.0 * t + shorter * 0.51;
	float gust = 0.93 + 0.19 * sin(phase) + 0.12 * cos(9.0 * breeze.x + 2.0 * t);
	float angle = breeze.y * t * gust * (1.0 - 0.32 * shorter);
	float half_bend = 0.5 * angle;
	float len = -VERTEX.y;
	float chord = len * (1.0 - half_bend * half_bend / 6.0);
	float swing = chord * sin(half_bend);
	VERTEX.y = -chord * cos(half_bend);
	VERTEX.x -= 0.91 * swing;
	VERTEX.z += 0.41 * swing + breeze.y * t * (0.012 * sin(phase + 2.0 * t)
		+ 0.013 * (UV.x - 0.5) * cos(phase));
	COLOR.rgb *= 0.94 + 0.06 * cos(phase) * breeze.y;
}
void fragment() {
	float stripe = 1.0 - smoothstep(0.019, 0.023, abs(UV.y - 0.821));
	ALBEDO = mix(COLOR.rgb, vec3(1.0, 0.97, 0.84), stripe * 0.82);
}
"""

var _game
var _temperature := float(WARM)
var _reading := WARM
var _draft := false
var _flow := 0.0
var _phase := 0.0
var _display: StandardMaterial3D
var _wind: ShaderMaterial


func setup(game) -> void:
	if _game != null:
		return
	set_process(false)
	if not is_instance_valid(game) or not is_instance_valid(game.world) or not game.world.is_openable("window"):
		return
	_game = game
	# The fixed plaster pier to the left of the opening sash. Local +Z points into the room.
	var hinge: Vector3 = game.world.target_position("window")
	global_transform = Transform3D(Basis(Vector3.UP, PI * 0.5), hinge + Vector3(0.044, 0.194, 0.976))
	_build_display()
	if _display == null:
		return
	_build_case()
	_build_streamers()
	game.world.opening_changed.connect(_opening)
	_opening("window", game.world._window_open)


func facts() -> Dictionary:
	return {"temperature_c": _reading, "draft": _draft}


func _opening(id: String, opened: bool) -> void:
	if id != "window":
		return
	_draft = opened
	set_process(opened or _temperature < WARM or _flow > 0.0)


func _process(delta: float) -> void:
	if not is_instance_valid(_game) or not _game._in_focus or _game.ui.is_menu():
		return
	if _draft or _flow > 0.0:
		_flow = move_toward(_flow, 1.0 if _draft else 0.0, delta * (1.4 if _draft else 0.9))
		_phase = fmod(_phase + delta, TAU) if _flow > 0.0 else 0.0
		_wind.set_shader_parameter("breeze", Vector2(_phase, smoothstep(0.0, 1.0, _flow)))
	# Keep the answer true for the whole spoken exchange. Paper still reacts
	# to the sash while the class discusses the temperature.
	var target := COOL if _draft else WARM
	if _temperature != target and not _during_turn():
		_temperature = move_toward(_temperature, target, RATE * delta)
		var degrees := roundi(_temperature)
		if degrees != _reading:
			_reading = degrees
			_display.uv1_offset.y = float(_reading - COOL) / ROWS
	if not _draft and _temperature == WARM and _flow == 0.0:
		set_process(false)


func _during_turn() -> bool:
	return _game.ui.is_editing() or _game.voice.recording or _game.session.thinking() or _game.voice.playing_speech()


func _build_case() -> void:
	var shell := SurfaceTool.new()
	shell.begin(Mesh.PRIMITIVE_TRIANGLES)
	var teal := Color("255963")
	var cream := Color("fff3d8")
	_slab(shell, Vector3(0, -0.024, 0.007), Vector3(0.104, 0.367, 0.018), 0.017, teal)
	_slab(shell, Vector3(0, 0, 0.036), Vector3(0.424, 0.275, 0.046), 0.038, teal)
	_slab(shell, Vector3(0, 0, 0.061), Vector3(0.426, 0.277, 0.022), 0.038, cream)
	_slab(shell, Vector3(0, 0.008, 0.073), Vector3(0.38, 0.222, 0.009), 0.018, Color("153441"))
	for i in range(-2, 3):
		_slab(shell, Vector3(i * 0.026, -0.119, 0.072), Vector3(0.018, 0.005, 0.002), 0.002, teal)
	_slab(shell, Vector3(0, -0.19, 0.038), Vector3(0.098, 0.032, 0.051), 0.009, cream)
	_slab(shell, Vector3(0, -0.19, 0.064), Vector3(0.082, 0.014, 0.004), 0.006, teal)
	var paint := StandardMaterial3D.new()
	paint.vertex_color_use_as_albedo = true
	paint.vertex_color_is_srgb = true
	paint.roughness = 0.74
	_attach("Thermometer", shell.commit(), paint)


# Round the corners and bevel the front edge. The bracket, bezel and vents
# share one static mesh, independent of both the digits and the ribbons.
func _slab(mesh: SurfaceTool, center: Vector3, size: Vector3, radius: float, color: Color) -> void:
	var front := center + Vector3.BACK * (size.z * 0.5)
	var back := center - Vector3.BACK * (size.z * 0.5)
	var bevel := minf(radius * 0.32, size.z * 0.29)
	var rim := PackedVector3Array()
	var inset := PackedVector3Array()
	var steps := 5 if radius > 0.01 else 2
	for corner in 4:
		var anchor := Vector3(1 if corner in [0, 3] else -1, 1 if corner < 2 else -1, 0)
		anchor *= size * 0.5 - Vector3.ONE * radius
		for i in steps + 1:
			var angle := (corner + float(i) / steps) * PI * 0.5
			var normal := Vector3(cos(angle), sin(angle), 0)
			rim.append(anchor + normal * radius)
			inset.append(anchor + normal * (radius - bevel))
	mesh.set_color(color)
	var edge := front - Vector3.BACK * bevel
	for i in rim.size():
		var j := (i + 1) % rim.size()
		_triangle(mesh, front, front + inset[j], front + inset[i])
		_triangle(mesh, back, back + rim[i], back + rim[j])
		_triangle(mesh, back + rim[i], edge + rim[i], edge + rim[j])
		_triangle(mesh, back + rim[i], edge + rim[j], back + rim[j])
		_triangle(mesh, edge + rim[i], front + inset[i], front + inset[j])
		_triangle(mesh, edge + rim[i], front + inset[j], edge + rim[j])


func _triangle(mesh: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	mesh.set_normal((c - a).cross(b - a).normalized())
	mesh.add_vertex(a)
	mesh.add_vertex(b)
	mesh.add_vertex(c)


func _build_display() -> void:
	# Bake the seven faces just once. A degree change only switches atlas rows.
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="396" height="%d">' % (224 * ROWS)
	for value in range(COOL, WARM + 1):
		var row := value - COOL
		var tint := Color("62e4ed").lerp(Color("ff9960"), row / 6.0).to_html(false)
		svg += '<g transform="translate(0 %d)">' % (224 * row)
		svg += '<rect width="396" height="224" fill="#153441"/>'
		svg += '<path d="M50 166V46" stroke="#607e82" stroke-width="31" stroke-linecap="round"/>'
		svg += '<path d="M50 166V%d" stroke="#%s" stroke-width="17" stroke-linecap="round"/>' % [131 - 13 * row, tint]
		svg += '<circle cx="50" cy="166" r="26" fill="#%s"/>' % tint
		svg += '<path d="M76 46h13M76 72h8M76 98h13M76 124h8" stroke="#bce2da" stroke-width="6"/>'
		svg += '<g fill="none" stroke="#fff9e8" stroke-linecap="round" stroke-linejoin="round">'
		svg += '<path transform="translate(118 47)" d="%s" stroke-width="22"/>' % DIGITS[int(value / 10.0)]
		svg += '<path transform="translate(231 47)" d="%s" stroke-width="22"/>' % DIGITS[value % 10]
		svg += '<circle cx="339" cy="51" r="12" stroke-width="8"/>'
		svg += '<path d="M373 85C336 58 324 142 373 118" stroke-width="10"/></g></g>'
	var atlas := Image.new()
	if atlas.load_svg_from_string(svg + "</svg>") != OK:
		return
	atlas.generate_mipmaps()
	_display = StandardMaterial3D.new()
	_display.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_display.albedo_texture = ImageTexture.create_from_image(atlas)
	_display.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_display.uv1_scale = Vector3(1, 1.0 / ROWS, 1)
	_display.uv1_offset.y = float(WARM - COOL) / ROWS
	var face := QuadMesh.new()
	face.size = Vector2(0.352, 0.199)
	_attach("DegreesCelsius", face, _display).position = Vector3(0, 0.008, 0.078)


func _build_streamers() -> void:
	var paper := SurfaceTool.new()
	paper.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side in [-1, 1]:
		paper.set_color(Color("ffa634") if side < 0 else Color("1cb6b5"))
		var length := 0.338 if side < 0 else 0.276
		for row in 16:
			for col in 2:
				for v: Vector2 in [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.ZERO, Vector2.ONE, Vector2.DOWN]:
					var uv := Vector2((v.x + col) * 0.5, (v.y + row) / 16.0)
					var notch := 0.019 if uv == Vector2(0.5, 1.0) else 0.0
					paper.set_uv(uv)
					paper.add_vertex(Vector3(side * 0.026 + (uv.x - 0.5) * 0.039, -length * uv.y + notch, 0))
	_wind = ShaderMaterial.new()
	_wind.shader = Shader.new()
	_wind.shader.code = WIND
	var tails := _attach("PaperStreamers", paper.commit(), _wind)
	tails.position = Vector3(0, -0.203, 0.046)
	tails.extra_cull_margin = 0.3


func _attach(id: String, mesh: Mesh, material: Material) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = id
	node.mesh = mesh
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	return node
