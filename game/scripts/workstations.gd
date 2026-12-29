extends Node3D

## The GLB contains the ten casings. These are inset prints on their flat
## faces. No physics bodies, input targets, lights, or additional viewports.
const Art := preload("res://scripts/workstation_art.gd")
const OWNERS := {3: "leo", 4: "max"}
const MONITORS := [Art.WHEEL, Art.MOTOR, Art.CIRCUIT, Art.WHEEL, Art.CIRCUIT]
const TABLETS := [Art.CIRCUIT, Art.WHEEL, "", "", Art.MOTOR]
# The exported tablet collision box is axis-aligned. The display itself
# leans back by 0.285 radians, with a 41 mm deep housing like the monitors.
const TILT := -.285
const FACE := .0212
const SIZE := Vector2(.306, .170)
const PIXEL := SIZE / Vector2(640, 360)

var _demo
var _assembly
var _driver := ""
var _badges := {}
var _plates := {}
var _map := StandardMaterial3D.new()
var _markers: Array[MeshInstance3D] = []
var _last_route := ""
var _last_power := false
var _last_fitted: Array = []
var _last_pointed := ""
var _assembling := false
var _last_point := Vector2.INF
var _last_yaw := INF


func setup(game: Node) -> void:
	name = "Workstations"
	_demo = game.robot_demo
	_assembly = _demo.assembly
	var prints := {}
	for design: String in [Art.WHEEL, Art.MOTOR, Art.CIRCUIT]:
		prints[design] = _ink(Art.sheet(Art.RULER + design))
	var arrow := _ink(Art.ARROW, true)
	_map.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_map.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	for i in range(1, 6):
		var monitor: AABB = game.world.box_for("desktop_monitor_%d" % i)
		var tablet: AABB = game.world.box_for("tablet_%d" % i)
		_panel(self, "Monitor%d" % i, Vector2(.389, .217),
			monitor.get_center() + Vector3.BACK * FACE, prints[MONITORS[i - 1]])
		var mount := Node3D.new()
		mount.name = "Tablet%d" % i
		add_child(mount)
		mount.position = tablet.get_center()
		mount.rotation.x = TILT
		var art: Material = _map if OWNERS.has(i) else prints[TABLETS[i - 1]]
		_panel(mount, "Screen", SIZE, Vector3.BACK * FACE, art)
		if OWNERS.has(i):
			_add_controls(mount, OWNERS[i], arrow)
	_sync()


func _add_controls(mount: Node3D, actor: String, arrow: Material) -> void:
	_badges[actor] = [_ink(Art.badge(actor, false), true), _ink(Art.badge(actor, true), true)]
	var front := _panel(mount, "Link", Vector2(.095, .030), Vector3(0, .068, FACE + .0007), _badges[actor][0])
	var rear := _panel(mount, "Nameplate", Vector2(.214, .067), Vector3(0, .044, -FACE), _badges[actor][0])
	rear.rotation.y = PI
	_plates[actor] = [front, rear]
	_markers.append(_panel(mount, "Rover", Vector2(.027, .027), Vector3.ZERO, arrow))


func set_driver(id: String) -> void:
	if _driver == id:
		return
	_driver = id
	for actor: String in _plates:
		for plate: MeshInstance3D in _plates[actor]:
			plate.material_override = _badges[actor][int(actor == id)]


func _process(_delta: float) -> void:
	_sync()


func _sync() -> void:
	# Both tablets share a single texture. Only a change to the diagram
	# redraws it. During motion just transform the two small arrow meshes.
	var run = _demo.run
	var assembling: bool = _assembly.active
	var redraw := assembling != _assembling
	if assembling:
		if _last_fitted != _assembly.installed or _last_pointed != _assembly.pointed:
			_last_fitted = _assembly.installed.duplicate()
			_last_pointed = _assembly.pointed
			redraw = true
	else:
		if _last_route != run.route or _last_power != run.battery:
			_last_route = run.route
			_last_power = run.battery
			redraw = true
		if _last_point != run.point or _last_yaw != run.yaw:
			_last_point = run.point
			_last_yaw = run.yaw
			# Same origin and scale as the T course in workstation_art.gd.
			var offset := (Vector2(0, 63) + _last_point * 360.0) * PIXEL
			for marker in _markers:
				marker.position = Vector3(offset.x, -offset.y, FACE + .0007)
				marker.rotation.z = _last_yaw
	if redraw:
		_assembling = assembling
		for marker in _markers:
			marker.visible = not assembling
		_map.albedo_texture = _texture(Art.dashboard(run, _assembly), _map.albedo_texture)


func _ink(svg: String, cutout := false) -> StandardMaterial3D:
	var ink := StandardMaterial3D.new()
	ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	if cutout:
		ink.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	ink.albedo_texture = _texture(svg)
	return ink


func _texture(svg: String, previous: ImageTexture = null) -> ImageTexture:
	var image := Image.new()
	if image.load_svg_from_string(svg) != OK:
		push_warning("Could not draw the workstation display.")
		return previous
	image.generate_mipmaps()
	if previous != null:
		previous.update(image)
		return previous
	return ImageTexture.create_from_image(image)


func _panel(mount: Node3D, title: String, size: Vector2, at: Vector3, ink: Material) -> MeshInstance3D:
	var panel := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = size
	panel.name = title
	panel.mesh = quad
	panel.material_override = ink
	panel.position = at
	panel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mount.add_child(panel)
	return panel
