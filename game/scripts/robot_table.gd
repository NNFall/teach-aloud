extends Node3D

## The teaching prop lives in the same scene as the class. The close camera
## and the teacher both see this single rover and the same set of controls.
const ROVER := preload("res://assets/bench/rover.glb")
const TRACK := preload("res://assets/bench/track.svg")
const LAMPS := {"green": "42f884", "amber": "ffb82e", "red": "ff4336", "off": "5b7680"}
const KEYS := {
	"battery": [-0.62, 0.235], "left": [-0.38, 0.17], "straight": [-0.19, 0.176],
	"right": [0.0, 0.17], "speed": [0.209, 0.195], "start": [0.423, 0.19], "reset": [0.639, 0.185]
}

var rover: Node3D
var parts := preload("res://scripts/bench_parts.gd").new()
var _console := Node3D.new()
var _head: Node3D
var _left: Node3D
var _right: Node3D
var _lamp: StandardMaterial3D
var _reflect: MeshInstance3D
var _leds := {}
var _buttons := {}
var _press := {}
var _labels := {}
var _mats := {}
var _cell: Node3D
var _base: Node3D
var _time := 0.0
var _hover := ""
var _cache: Array = []
var _shade: MeshInstance3D
var _origin: Vector3
var _spin := 0.0
var _rolls := Vector2.ZERO
var returning := 0.0


func build(location: Vector3) -> void:
	position = location
	rotation.y = PI
	_frame()
	add_child(_console)
	var surface := PlaneMesh.new()
	surface.size = Vector2(1.6, 0.91)
	var material := StandardMaterial3D.new()
	material.albedo_texture = TRACK
	material.roughness = 0.87
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_mesh(_console, surface, material, Vector3(0, 0.004, 0)).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for key: String in KEYS:
		_button(key)
	for direction: String in ["left", "straight", "right"]:
		var goal: Vector2 = preload("res://scripts/robot_run.gd").GOALS[direction]
		var marker := Node3D.new()
		_console.add_child(marker)
		marker.position = Vector3(goal.x, 0.005, goal.y)
		for index in 4:
			var dot := _box(marker, "fff4c4", Vector3(.026, .002, .008), Vector3(0, 0, -.125).rotated(Vector3.UP, PI * index / 2.0))
			dot.rotation.y = PI * index / 2.0
			dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_leds[direction] = marker
	_cell_rack()
	_base = Node3D.new()
	add_child(_base)
	rover = ROVER.instantiate()
	_base.add_child(rover)
	_head = rover.get_node("Head")
	_left = rover.get_node("WheelLeft")
	_right = rover.get_node("WheelRight")
	_lamp = StandardMaterial3D.new()
	_lamp.emission_enabled = true
	rover.get_node("Lamp").material_override = _lamp
	# A second, top-facing diffuser keeps the same light visible from above.
	_reflect = _disc(rover, "304550", .013, .009, Vector3(0, .079, .04))
	_reflect.material_override = _lamp
	_shadow()
	add_child(parts)
	parts.setup(self)


func _frame() -> void:
	_slab(self, "a96839", 1.638, .97, .035, .039, Vector3(0, -.035, 0))
	_slab(self, "f3c27f", 1.65, .98, .023, .04, Vector3(0, -.0115, 0))
	_slab(self, "183841", 1.6, .91, .003, .044, Vector3(0, .0015, 0))
	for x: float in [-.73, .73]:
		for z: float in [-.397, .397]:
			_box(self, "184941", Vector3(.058, .72, .058), Vector3(x, -.41, z))
			_box(self, "293d42", Vector3(.068, .04, .068), Vector3(x, -.787, z))
			_box(self, "f2a444", Vector3(.06, .016, .06), Vector3(x, -.73, z))
		_box(self, "206157", Vector3(.048, .052, .81), Vector3(x, -.55, 0))
	for side: int in [-1, 1]:
		_box(self, "206157", Vector3(1.51, .063, .056), Vector3(0, -.08, side * .399))
		for i: int in range(3):
			var x := side * (.485 + .041 * i)
			_box(self, "f3b049", Vector3(.022, .045, .007), Vector3(x, -.08, .43)).rotation.z = -.37


func _button(key: String) -> void:
	var x: float = KEYS[key][0]
	var width: float = KEYS[key][1]
	_slab(_console, "0a2731", width + .008, .108, .011, .022, Vector3(x, .01, .35))
	var plate := _slab(_console, "e3ecde", width, .1, .018, .02, Vector3(x, .027, .35))
	var caption := Label3D.new()
	caption.font_size = 70
	caption.pixel_size = .00055
	caption.outline_size = 0
	caption.modulate = Color("163f42")
	caption.position = Vector3(0, .0105, 0)
	caption.rotation.x = -PI / 2
	caption.double_sided = false
	caption.alpha_cut = Label3D.ALPHA_CUT_DISABLED
	caption.render_priority = 2
	plate.add_child(caption)
	_buttons[key] = plate
	_labels[key] = caption


func _cell_rack() -> void:
	var tray := Node3D.new()
	_console.add_child(tray)
	tray.position = Vector3(-.585, .012, .147)
	_slab(tray, "0f3441", .288, .133, .014, .022, Vector3.ZERO)
	_slab(tray, "37797b", .268, .114, .008, .02, Vector3(0, .008, 0))
	for side: int in [-1, 1]:
		_box(tray, "142d37", Vector3(.019, .042, .097), Vector3(side * .116, .023, 0))
		_box(tray, "f9be54", Vector3(.005, .029, .054), Vector3(side * .104, .03, 0))
	_cell = Node3D.new()
	tray.add_child(_cell)
	_cell.position.y = .047
	_disc(_cell, "ffad2e", .036, .196, Vector3.ZERO).rotation.z = PI / 2
	_disc(_cell, "173846", .037, .059, Vector3(-.07, 0, 0)).rotation.z = PI / 2
	_disc(_cell, "eee2c9", .037, .01, Vector3(.086, 0, 0)).rotation.z = PI / 2
	_disc(_cell, "f6e8aa", .018, .013, Vector3(.1, 0, 0)).rotation.z = PI / 2
	_box(_cell, "ffffff", Vector3(.021, .002, .005), Vector3(-.07, .037, 0))
	_box(_cell, "323c40", Vector3(.022, .002, .005), Vector3(.056, .036, 0))
	_box(_cell, "323c40", Vector3(.005, .002, .022), Vector3(.056, .036, 0))


func _shadow() -> void:
	var gradient := Gradient.new()
	gradient.colors = PackedColorArray([Color(0, .025, .04, .56), Color(0, .025, .04, 0)])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(.5, .5)
	texture.fill_to = Vector2(.5, 0)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_texture = texture
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var plane := PlaneMesh.new()
	plane.size = Vector2(.265, .201)
	_shade = _mesh(_base, plane, mat, Vector3(0, -.0005, 0))
	_shade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func hit(camera: Camera3D, at: Vector2) -> String:
	# The projected screen point must agree with the rendered plane even
	# at a wide aspect ratio or high Windows DPI.
	var origin := to_local(camera.project_ray_origin(at))
	var dir := global_basis.inverse() * camera.project_ray_normal(at)
	var pos: Variant = Plane(Vector3.UP, .036).intersects_ray(origin, dir)
	if pos == null:
		return ""
	if absf(pos.z - .35) <= .061:
		for key: String in KEYS:
			if absf(pos.x - KEYS[key][0]) <= KEYS[key][1] * .5:
				return key
	if absf(pos.x + .585) < .15 and absf(pos.z - .147) < .076:
		return "battery"
	pos = Plane(Vector3.UP, .004).intersects_ray(origin, dir)
	if pos != null:
		for key: String in preload("res://scripts/robot_run.gd").GOALS:
			if Vector2(pos.x, pos.z).distance_to(preload("res://scripts/robot_run.gd").GOALS[key]) < .12:
				return key
	return ""


func highlight(key: String) -> void:
	_hover = key


func tap(key: String) -> void:
	if _buttons.has(key):
		_press[key] = .16


func rewind() -> void:
	returning = .62
	_origin = rover.position
	_spin = rover.rotation.y
	_rolls = Vector2(_left.rotation.x, _right.rotation.x)


func refresh(run, delta: float, animate: bool) -> void:
	if parts.active:
		parts.advance(delta)
		return
	_time += delta
	returning = maxf(0.0, returning - delta)
	var pos := Vector3(run.point.x, .0055, run.point.y)
	var travel := smoothstep(0, .62, returning)
	rover.position = pos.lerp(_origin, travel) + Vector3.UP * sin(PI * travel) * .082
	rover.rotation.y = lerp_angle(run.yaw, _spin, travel)
	_left.rotation.x = lerp_angle(run.left_roll, _rolls.x, travel)
	_right.rotation.x = lerp_angle(run.right_roll, _rolls.y, travel)
	_shade.position = Vector3(rover.position.x, .005, rover.position.z)
	_shade.rotation.y = rover.rotation.y
	var target_yaw := 0.0
	if run.battery and run.state == "ready":
		target_yaw = {"straight": 0.0, "left": .47, "right": -.47}[run.route]
	if run.state == "finished":
		target_yaw = -signf(run.yaw) * .44
	var idle := sin(_time * 2.8) * .055 if run.battery and animate and run.state != "running" else 0.0
	var pitch := .12 if run.battery else -.35
	_head.rotation = _head.rotation.lerp(Vector3(pitch + idle, target_yaw + idle, 0), 1.0 - exp(-delta * 9.0))
	var next := [run.battery, run.route, run.state, run.fast, _hover]
	if next != _cache:
		_cache = next
		_refresh_console(run)
	for key: String in _press.keys():
		_press[key] -= delta
		_buttons[key].position.y = .027 - sin(PI * clampf(_press[key] / .16, 0.0, 1.0)) * .009
		if _press[key] <= 0.0:
			_press.erase(key)


func _refresh_console(run) -> void:
	var captions := {"battery": "Снять" if run.battery else "Батарея", "left": "Влево",
		"straight": "Прямо", "right": "Вправо", "speed": "Быстро" if run.fast else "Медл.",
		"start": {"ready": "Пуск", "running": "Пауза", "paused": "Дальше", "finished": "Ещё раз"}[run.state],
		"reset": "Сброс"}
	_cell.visible = run.battery
	_lamp.albedo_color = Color(LAMPS[run.lamp()])
	_lamp.emission = _lamp.albedo_color
	_lamp.emission_energy_multiplier = 1.1 if run.battery else 0.0
	for key: String in _buttons:
		_labels[key].text = captions[key]
		var tint := "e7efe6"
		if key == run.route:
			tint = "ffa89a" if key == "left" else ("91d9ff" if key == "straight" else "ffcc65")
		if key == "start" or (key == "battery" and not run.battery):
			tint = "66efb2"
		if key == "speed" and run.fast:
			tint = "ffa354"
		if run.state != "ready" and key not in ["start", "reset"]:
			tint = "aecac8"
		_buttons[key].material_override = _paint("fffcd1" if _hover == key else tint)
		if _leds.has(key):
			_leds[key].visible = key == run.route or key == _hover


func _paint(code: String) -> Material:
	if not _mats.has(code):
		var value := StandardMaterial3D.new()
		value.albedo_color = Color(code)
		value.roughness = .67
		_mats[code] = value
	return _mats[code]


func _mesh(parent: Node3D, geometry: Mesh, surface: Material, at: Vector3) -> MeshInstance3D:
	var element := MeshInstance3D.new()
	element.mesh = geometry
	element.material_override = surface
	parent.add_child(element)
	element.position = at
	return element


func _disc(parent: Node3D, color: String, radius: float, height: float, at: Vector3) -> MeshInstance3D:
	var cylinder := CylinderMesh.new()
	cylinder.radial_segments = 24
	cylinder.rings = 1
	cylinder.height = height
	cylinder.top_radius = radius
	cylinder.bottom_radius = radius
	return _mesh(parent, cylinder, _paint(color), at)


func _box(parent: Node3D, tint: String, extent: Vector3, at: Vector3) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = extent
	return _mesh(parent, box, _paint(tint), at)


func _slab(parent: Node3D, tint: String, width: float, depth: float, height: float, radius: float, at: Vector3) -> MeshInstance3D:
	# Round corners on both desk and switches; the narrow lip catches the light.
	var ring := PackedVector3Array()
	var outer := PackedVector3Array()
	var lip := minf(height * .24, .004)
	var top := Vector3.UP * height * .5
	for quadrant in 4:
		var centre := Vector3((width * .5 - radius) * (1 if quadrant in [0, 3] else -1), 0,
			(depth * .5 - radius) * (1 if quadrant in [0, 1] else -1))
		for step in 7:
			var angle := (float(quadrant) + step / 6.0) * PI * .5
			var normal := Vector3(cos(angle), 0, sin(angle))
			ring.append(centre + normal * (radius - lip) + top)
			outer.append(centre + normal * radius + top - Vector3.UP * lip)
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_smooth_group(-1)
	for i in ring.size():
		var j := (i + 1) % ring.size()
		var p := Vector3(outer[i].x, -top.y, outer[i].z)
		var q := Vector3(outer[j].x, -top.y, outer[j].z)
		for point: Vector3 in [top, ring[i], ring[j], -top, q, p,
				ring[i], outer[i], outer[j], ring[i], outer[j], ring[j],
				outer[i], p, q, outer[i], q, outer[j]]:
			surface.add_vertex(point)
	surface.generate_normals()
	surface.index()
	return _mesh(parent, surface.commit(), _paint(tint), at)
