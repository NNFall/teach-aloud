extends Node3D

## A service cradle for the actual rover. All assembly poses use the table's
## coordinate system. The rover's own mesh pivots stay intact for driving.
signal settled(id: String, install: bool)

const Station := preload("res://scripts/bench_parts_station.gd")
# Left and right belong to the robot. We are looking at it from the front.
const IDS := ["right_wheel", "sensor", "battery", "left_wheel"]
const MOUNT := Vector3(0, .033, .085)
const TRAY_Z := -.102
const RACK := {
	"right_wheel": Vector3(.173, .038, TRAY_Z),
	"sensor": Vector3(.055, .030, TRAY_Z - .011),
	"battery": Vector3(-.069, .040, TRAY_Z),
	"left_wheel": Vector3(-.173, .038, TRAY_Z)
}
const DURATION := .76

var active := false
var _table
var _station: Station
var _nodes := {}
var _targets := {}
var _saved := {}
var _fitted := {}
var _power_light: StandardMaterial3D
var _hover := ""
var _moving := ""
var _installing := false
var _elapsed := 0.0


func setup(table: Node3D) -> void:
	name = "Assembly"
	_table = table
	visible = false
	_nodes = {"right_wheel": table._right, "sensor": table._head, "left_wheel": table._left}
	for id: String in _nodes:
		var mesh: MeshInstance3D = _nodes[id]
		_targets[id] = mesh.transform
	_targets.sensor.basis = Basis(Vector3.RIGHT, .23)


func _build() -> void:
	# The external power demonstrator uses a large cell. Its miniature
	# counterpart fits between the two brass contacts on the rover's tail.
	var battery := Node3D.new()
	battery.name = "PowerCell"
	_table.rover.add_child(battery)
	var cell: Node3D = _table._cell.duplicate()
	battery.add_child(cell)
	cell.visible = true
	cell.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * .375), Vector3.ZERO)
	_nodes.battery = battery
	_targets.battery = Transform3D(Basis.IDENTITY, Vector3(0, .081, .064))
	_power_light = _table._lamp.duplicate()
	_station = Station.new()
	add_child(_station)
	_station.build(_table, _nodes, _targets, RACK, MOUNT)
	# Support a document camera that was set up before the first assembly.
	for root: Node3D in [_station, _table.rover]:
		for mesh: VisualInstance3D in root.find_children("*", "VisualInstance3D", true, false):
			mesh.set_layer_mask_value(preload("res://scripts/bench_camera.gd").BENCH_LAYER, true)


func open(installed_ids: Array) -> void:
	if active:
		close()
	if _station == null:
		_build()
	active = true
	visible = true
	_saved.rover = _table.rover.transform
	_table.rover.transform = Transform3D(Basis.IDENTITY, MOUNT)
	_table._console.visible = false
	_table._shade.visible = false
	_table.rover.get_node("Lamp").material_override = _power_light
	_table._reflect.material_override = _power_light
	_nodes.battery.visible = true
	for id: String in IDS:
		_saved[id] = _nodes[id].transform
		_fitted[id] = id in installed_ids
		_pose(id, 1.0 if _fitted[id] else 0.0)
	_update_marks()


func close() -> void:
	if not active:
		return
	active = false
	visible = false
	_hover = ""
	_moving = ""
	_station.clear_highlight()
	_table.rover.transform = _saved.rover
	for id: String in IDS:
		_nodes[id].transform = _saved[id]
	_nodes.battery.visible = false
	_table.rover.get_node("Lamp").material_override = _table._lamp
	_table._reflect.material_override = _table._lamp
	_table._console.visible = true
	_table._shade.visible = true
	_table._cache.clear()


func busy() -> bool:
	return not _moving.is_empty()


func installed(id: String) -> bool:
	return _fitted.get(id, false)


func move_part(id: String, install: bool) -> bool:
	if not active or busy() or id not in IDS or installed(id) == install:
		return false
	_moving = id
	_installing = install
	_elapsed = 0.0
	_hover = ""
	_update_marks()
	return true


func advance(delta: float) -> void:
	if not active or delta <= 0.0:
		return
	_station.advance(delta)
	if not busy():
		return
	_elapsed = minf(_elapsed + delta, DURATION)
	var progress := _elapsed / DURATION
	_pose(_moving, progress if _installing else 1.0 - progress)
	if _elapsed >= DURATION:
		var id := _moving
		_moving = ""
		_fitted[id] = _installing
		_update_marks()
		settled.emit(id, _installing)


func _pose(id: String, t: float) -> void:
	# Reverse the very same curve for removal. Lift clear of the tray before
	# turning the tyre, line up outside the axle, then slide straight inward.
	var part: Node3D = _nodes[id]
	var target: Transform3D = _targets[id]
	var from: Vector3 = RACK[id]
	var start := Basis.IDENTITY
	var approach := Vector3.UP * .037
	var height := .059
	if id.ends_with("_wheel"):
		var side := signf(from.x)
		start = Basis(Vector3.BACK, side * PI * .5)
		approach = Vector3.RIGHT * side * .044
		height = .047
	elif id == "sensor":
		start = Basis(Vector3.RIGHT, .58)
	else:
		# Approach from beside the rover, even with its sensor already fitted.
		approach = Vector3.UP * .022
		height = .061
	var u := smoothstep(.10, .82, t)
	var turn := smoothstep(.19, .78, t)
	var up := smoothstep(.0, .25, t)
	var dock := smoothstep(.78, 1.0, t)
	var at := (from + Vector3.UP * .036 * up).lerp(MOUNT + target.origin + (1.0 - dock) * approach, u)
	at.y += sin(PI * u) * height
	if id == "battery":
		at.x -= .112 * sin(PI * u) * smoothstep(.10, .45, u)
	part.transform = Transform3D(start.slerp(target.basis, turn), at - MOUNT)
	if t >= 1.0:
		part.transform = target
	_station.shadow(id, at, t)


func _update_marks() -> void:
	var powered := installed("battery") and _moving != "battery"
	_power_light.albedo_color = Color("41eed1" if powered else "586779")
	_power_light.emission = _power_light.albedo_color
	_power_light.emission_energy_multiplier = .68 if powered else 0.0
	_station.mark(_fitted, _moving if busy() else _hover, busy())


func highlight(id: String) -> void:
	if not active or busy() or _hover == id:
		return
	_hover = id if id in IDS else ""
	_update_marks()


func hit(camera: Camera3D, at: Vector2) -> String:
	# Test the original surfaces, including each part's current tilt. Empty
	# cells and the translucent installation preview are not buttons.
	if not active or busy():
		return ""
	var origin := camera.project_ray_origin(at)
	var dir := camera.project_ray_normal(at)
	var closest := INF
	var result := ""
	for id: String in IDS:
		var part: Node3D = _nodes[id]
		var local := part.to_local(origin)
		var distance := _station.hit_distance(id, local, part.global_basis.inverse() * dir)
		if distance < closest:
			closest = distance
			result = id
	return result


func frame_camera(camera: Camera3D, side_fraction: float) -> void:
	# The left card reserves a width measured in viewport heights. Shift the
	# camera itself so picking works on the same rays at every aspect ratio.
	var viewport := get_viewport().get_visible_rect().size
	var free_width := maxf(.5, viewport.aspect() - side_fraction - .075)
	var centre := Vector3(0, .052, -.023)
	var eye := centre + Vector3(.046, .684, -.489)
	var half_height := .5 * maxf(.487, .590 / free_width)
	var pose := Transform3D(Basis.IDENTITY, eye).looking_at(centre)
	pose.origin -= pose.basis.x * half_height * side_fraction
	camera.transform = pose
	camera.h_offset = 0.0
	camera.fov = rad_to_deg(2.0 * atan2(half_height, eye.distance_to(centre)))
