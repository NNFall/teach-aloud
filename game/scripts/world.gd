extends Node3D

signal item_placed(id: String, pos: Vector3)
signal opening_changed(id: String, opened: bool)

const ROOM_DIR := "res://assets/room/"
const ROOM_LAYOUT := ROOM_DIR + "layout.json"
const LIGHTING := preload("res://scripts/lighting.gd")
const FIT_GAP := 0.015
const FALLBACK_CORNERS := {
	"corner_1": Vector3(-3.5, 0.01, -3.55),
	"corner_2": Vector3(3.47, 0.01, -3.48),
	"corner_3": Vector3(-3.52, 0.01, 5.26),
	"corner_4": Vector3(3.5, 0.01, 5.25),
}
const TARGET_INFO := {
	"teacher": ["teacher", "me", "us", "here"],
	"teacher_desk": ["teacher's desk", "teacher desk", "my desk", "my table", "teacher's table", "front desk"],
	"teacher_chair": ["teacher's chair", "chair", "my chair"],
	"desk_1": ["desk one", "first desk", "blue desk", "desk 1", "desk", "table"],
	"desk_2": ["desk two", "second desk", "red desk", "desk 2", "desk", "table"],
	"desk_3": ["desk three", "third desk", "desk 3", "desk", "table"],
	"desk_4": ["desk four", "fourth desk", "desk 4", "desk", "table"],
	"desk_5": ["desk five", "fifth desk", "desk 5", "desk", "table"],
	"corner_1": ["front left corner", "front window corner", "corner by the window", "corner", "corner 1"],
	"corner_2": ["back right corner", "far right corner", "corner by the cabinet", "corner", "corner 2"],
	"corner_3": ["back left corner", "rear window corner", "corner", "corner 3"],
	"corner_4": ["back right corner", "corner", "corner 4"],
	"robot_lab": ["robot test bench", "robot table", "test track", "robot station"],
	"printer": ["3D printer", "printer"],
	"kit_shelf": ["kit shelf", "shelf with kits"],
	"board": ["board", "whiteboard", "screen"],
	"laptop": ["laptop", "computer", "my laptop"],
	"leo": ["Leo"],
	"max": ["Max"],
	"door": ["door"],
	"window": ["window", "classroom window"],
	"floor": ["floor", "ground"],
}
const ITEM_INFO := {
	"blue_box": ["blue box", "box", "blue one", "blue", "blue parts box"],
	"red_box": ["red box", "box", "red one", "red", "red parts box"],
	"cube": ["cube", "puzzle cube", "Rubik's cube", "puzzle"],
	"wheel": ["wheel", "tire", "tyre"],
	"motor": ["motor", "engine", "electric motor"],
	"board_chip": ["circuit board", "Arduino", "Arduino board", "chip", "microcontroller"],
}

var layout: Dictionary = {}
var items: Dictionary = {}
var teacher: Node3D
var pupils: Dictionary = {}
var _colliders: Dictionary = {}
var _targets: Dictionary = {}
var _surfaces: Dictionary = {}
var _corners: Array[String] = []
var _door: Node3D
var _door_def: Dictionary = {}
var _door_open := false
var _door_motion: Tween
var _window: Node3D
var _window_def: Dictionary = {}
var _window_open := false
var _window_motion: Tween


func setup() -> bool:
	var file := FileAccess.open(ROOM_LAYOUT, FileAccess.READ)
	if file == null:
		push_error("Classroom layout is missing: %s" % ROOM_LAYOUT)
		return false
	var loaded: Variant = JSON.parse_string(file.get_as_text())
	if not loaded is Dictionary:
		push_error("Classroom layout is invalid.")
		return false
	layout = loaded
	var room := _model(_asset_path(str(layout.get("room", "classroom.glb"))))
	if room == null:
		return false
	room.name = "Classroom"
	add_child(room)
	add_child(preload("res://scripts/wall_art.gd").new())
	for entry: Dictionary in _records(layout.get("colliders", [])):
		_add_collider(entry)
	for entry: Dictionary in _records(layout.get("surfaces", [])):
		_add_surface(entry)
	for entry: Dictionary in _records(layout.get("targets", [])):
		_targets[str(entry.get("id", ""))] = read_vector(entry.get("pos"), Vector3.INF)
	var corner_defs: Dictionary = layout.get("corners", {})
	for id: String in (corner_defs if not corner_defs.is_empty() else FALLBACK_CORNERS):
		_corners.push_back(id)
		_targets[id] = read_vector(_corner_record(id), FALLBACK_CORNERS[id])
	for entry: Dictionary in _records(layout.get("items", [])):
		_add_item(entry)
	_setup_door()
	_setup_window()
	_add_lighting()
	return not items.is_empty()


func read_vector(value: Variant, fallback: Vector3 = Vector3.ZERO) -> Vector3:
	if value is Vector3:
		return value
	if value is Array and value.size() == 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	if value is Dictionary:
		return read_vector(value.get("pos", value.get("position", [])), fallback)
	return fallback


func has_target(id: String) -> bool:
	return target_position(id).is_finite()


func target_position(id: String) -> Vector3:
	if items.has(id):
		return items[id]["node"].global_position
	if id == "teacher" and is_instance_valid(teacher):
		return teacher.global_position
	if pupils.has(id) and is_instance_valid(pupils[id]):
		return pupils[id].global_position
	return _targets.get(id, Vector3.INF)


func item_label(id: String) -> String:
	return str(items.get(id, {}).get("label", id.replace("_", " ")))


func target_label(id: String) -> String:
	if items.has(id):
		return item_label(id)
	return str(TARGET_INFO.get(id, [id.replace("_", " ")])[0])


func claim(id: String, holder: String) -> bool:
	if holder.is_empty() or not items.has(id) or not str(items[id]["holder"]).is_empty():
		return false
	if not held_by(holder).is_empty():
		return false
	items[id]["holder"] = holder
	_set_item_collision(items[id], false)
	return true


func release_item(id: String, pos: Vector3) -> void:
	if not items.has(id) or not pos.is_finite():
		return
	var entry: Dictionary = items[id]
	var node: Node3D = entry["node"]
	var placed := not str(entry["holder"]).is_empty()
	node.global_transform = Transform3D(Basis.IDENTITY, pos)
	entry["holder"] = ""
	_set_item_collision(entry, true)
	if placed:
		item_placed.emit(id, pos)


func transfer_item(id: String, from: String, to: String) -> bool:
	if from.is_empty() or to.is_empty() or not items.has(id) or str(items[id]["holder"]) != from:
		return false
	if not held_by(to).is_empty():
		return false
	items[id]["holder"] = to
	return true


func held_by(actor: String) -> String:
	for id: String in items:
		if str(items[id]["holder"]) == actor:
			return id
	return ""


func place_position(target: String, item_id: String) -> Vector3:
	return place_near(target, item_id, Vector3.INF)


func place_near(target: String, item_id: String, preferred: Vector3) -> Vector3:
	if not items.has(item_id) or not has_target(target):
		return Vector3.INF
	var size: Vector3 = items[item_id]["size"]
	var origin: Vector3 = target_position(target)
	var surface: AABB
	if target.begins_with("corner_"):
		surface = AABB(origin - Vector3(0.35, 0.0, 0.35), Vector3(0.70, 0.0, 0.70))
	elif _surfaces.has(target):
		surface = _surfaces[target]
	else:
		return Vector3.INF
	var inset := size * 0.5 + Vector3(FIT_GAP, 0.0, FIT_GAP)
	var min_pos := surface.position + Vector3(inset.x, 0.0, inset.z)
	var max_pos := surface.end - Vector3(inset.x, surface.size.y, inset.z)
	if min_pos.x > max_pos.x or min_pos.z > max_pos.z:
		return Vector3.INF
	if preferred.is_finite():
		origin = preferred
	elif layout.get("drop_zones", {}).has(target):
		origin = read_vector(layout["drop_zones"][target], origin)
	elif target.begins_with("desk_"):
		origin.x = max_pos.x if origin.x < 0.0 else min_pos.x
	elif target == "teacher_desk":
		origin.z = max_pos.z
	var first := Vector3(clampf(origin.x, min_pos.x, max_pos.x), min_pos.y + 0.002, clampf(origin.z, min_pos.z, max_pos.z))
	if _fits(item_id, target, first, size):
		return first
	return _search_placement(target, item_id, size, min_pos, max_pos, first)


func corner_at(pos: Vector3) -> String:
	var nearest := 1.24
	var answer := ""
	for id in _corners:
		var corner: Vector3 = _targets[id]
		var distance := Vector2(pos.x - corner.x, pos.z - corner.z).length()
		if distance < nearest:
			nearest = distance
			answer = id
	return answer


func box_for(id: String) -> AABB:
	if items.has(id):
		var size: Vector3 = items[id]["size"]
		var pos := target_position(id)
		return AABB(pos - Vector3(size.x * 0.5, 0.0, size.z * 0.5), size)
	if _colliders.has(id):
		return _colliders[id]
	if id.begins_with("corner_") and has_target(id):
		return AABB(target_position(id) - Vector3(0.20, 0.0, 0.20), Vector3(0.40, 0.03, 0.40))
	return AABB()


func describe_items() -> Array:
	var result: Array = []
	for id: String in items:
		var entry: Dictionary = items[id]
		var pos := target_position(id)
		result.push_back({
			"id": id, "label": entry["label"], "aliases": entry["aliases"],
			"holder": entry["holder"], "position": vector_json(pos), "surface": _surface_at(pos) if entry["holder"] == "" else "",
		})
	return result


func describe_targets() -> Array:
	var result: Array = []
	for id: String in TARGET_INFO:
		if not has_target(id):
			continue
		var aliases: Array = TARGET_INFO[id]
		result.push_back({"id": id, "label": aliases[0], "aliases": aliases, "position": vector_json(target_position(id)),
			"placeable": _surfaces.has(id) or id.begins_with("corner_"), "kind": "corner" if id.begins_with("corner_") else "",
			"openable": is_openable(id), "open": _door_open if id == "door" else id == "window" and _window_open})
	return result


func vector_json(value: Vector3) -> Array:
	return [snappedf(value.x, 0.01), snappedf(value.y, 0.01), snappedf(value.z, 0.01)]


func _records(value: Variant) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if value is Array:
		for entry: Variant in value:
			if entry is Dictionary:
				result.push_back(entry)
	elif value is Dictionary:
		for id: String in value:
			var entry: Variant = value[id]
			if entry is Dictionary:
				var row: Dictionary = entry.duplicate()
				row["id"] = id
				result.push_back(row)
	return result


func _corner_record(id: String) -> Variant:
	var corners: Variant = layout.get("corners", {})
	if corners is Dictionary:
		return corners.get(id, _targets.get(id))
	for entry: Dictionary in _records(corners):
		if str(entry.get("id")) == id:
			return entry
	return _targets.get(id)


func _asset_path(path: String) -> String:
	if path.begins_with("res://"):
		return path
	return (ROOM_DIR + path).simplify_path()


func _model(path: String) -> Node3D:
	if not ResourceLoader.exists(path):
		push_error("Classroom model is missing: %s" % path)
		return null
	var model := load(path) as PackedScene
	return model.instantiate() as Node3D if model != null else null


func _add_collider(entry: Dictionary) -> void:
	var id := str(entry.get("id", ""))
	var pos := read_vector(entry.get("pos"))
	var size := read_vector(entry.get("size"))
	if id.is_empty() or size.x <= 0.0 or size.y <= 0.0 or size.z <= 0.0:
		return
	var body := _box_body(id, size, 1)
	body.name = id
	add_child(body)
	if id == "door":
		body.set_meta("static_door", true)
	body.position = pos
	_colliders[id] = AABB(pos - size * 0.5, size)
	_targets[id] = pos
	if id.begins_with("desk_") or id == "teacher_desk" or id == "floor":
		var top := pos.y + size.y * 0.5
		_add_surface({"id": id, "pos": [pos.x, top, pos.z], "size": [size.x, 0.0, size.z]})


func _add_surface(entry: Dictionary) -> void:
	var id := str(entry.get("id", ""))
	var pos := read_vector(entry.get("pos"), Vector3.INF)
	var size := read_vector(entry.get("size"))
	if id.is_empty() or not pos.is_finite() or size.x <= 0.0 or size.z <= 0.0:
		return
	_targets[id] = pos
	_surfaces[id] = AABB(pos - Vector3(size.x * 0.5, 0.0, size.z * 0.5), Vector3(size.x, 0.0, size.z))


func _add_item(entry: Dictionary) -> void:
	var id := str(entry.get("id", ""))
	var asset := str(entry.get("model", entry.get("file", "")))
	if id.is_empty() or asset.is_empty():
		push_error("Missing model path for classroom item: %s" % id)
		return
	var mesh := _model(_asset_path(asset))
	if mesh == null:
		return
	var holder := Node3D.new()
	holder.name = id
	add_child(holder)
	var pos := read_vector(entry.get("pos"))
	var size := read_vector(entry.get("size"), Vector3(0.1, 0.1, 0.1))
	holder.position = pos
	holder.add_child(mesh)
	if id == "cube" or str(entry.get("pivot", "")) == "center":
		mesh.position.y += size.y * 0.5
	var body := _box_body(id, size, 2)
	holder.add_child(body)
	body.position.y = size.y * 0.5
	var aliases: Array = entry.get("aliases", ITEM_INFO.get(id, [id.replace("_", " ")]))
	items[id] = {"node": holder, "mesh": mesh, "body": body, "holder": "", "size": size,
		"label": str(entry.get("label", aliases[0])), "aliases": aliases}


func _box_body(id: String, size: Vector3, layer: int) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.set_meta("id", id)
	body.collision_layer = layer
	body.collision_mask = 0
	var shape := BoxShape3D.new()
	shape.size = size
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)
	return body


func _set_item_collision(entry: Dictionary, enabled: bool) -> void:
	var body: StaticBody3D = entry["body"]
	body.set_deferred("collision_layer", 2 if enabled else 0)


func _surface_at(pos: Vector3) -> String:
	# A corner is a more useful answer than the underlying floor. Coordinates
	# alone are insufficient to locate an item carried past the corner.
	if pos.y < .06:
		var corner := corner_at(pos)
		if not corner.is_empty():
			return corner
	for id: String in _surfaces:
		var area: AABB = _surfaces[id]
		if area.grow(0.025).has_point(pos):
			return id
	return ""


func _fits(item_id: String, target: String, pos: Vector3, size: Vector3) -> bool:
	var region := AABB(pos - Vector3(size.x * 0.5, 0.0, size.z * 0.5), size).grow(FIT_GAP)
	for id: String in items:
		if id != item_id and str(items[id]["holder"]).is_empty() and region.intersects(box_for(id)):
			return false
	for id: String in _colliders:
		var bounds: AABB = _colliders[id]
		if id != target and bounds.end.y > pos.y + FIT_GAP and region.intersects(bounds):
			return false
	return true


func _search_placement(target: String, item_id: String, size: Vector3, min_pos: Vector3, max_pos: Vector3, origin: Vector3) -> Vector3:
	var divisions_x := clampi(ceili((max_pos.x - min_pos.x) / 0.10), 1, 30)
	var divisions_z := clampi(ceili((max_pos.z - min_pos.z) / 0.10), 1, 30)
	var best := Vector3.INF
	var best_distance := INF
	for x in range(divisions_x + 1):
		for z in range(divisions_z + 1):
			var pos := Vector3(lerpf(min_pos.x, max_pos.x, float(x) / divisions_x), origin.y,
				lerpf(min_pos.z, max_pos.z, float(z) / divisions_z))
			var distance := pos.distance_squared_to(origin)
			if distance < best_distance and _fits(item_id, target, pos, size):
				best = pos
				best_distance = distance
	return best


func _add_lighting() -> void:
	var rig := LIGHTING.new()
	rig.name = "ClassroomLighting"
	add_child(rig)
	rig.setup()


func _setup_door() -> void:
	_door_def = layout.get("door", {})
	var asset := str(_door_def.get("model", ""))
	if asset.is_empty() or not ResourceLoader.exists(_asset_path(asset)):
		return
	_door = _model(_asset_path(asset))
	if _door == null:
		return
	for child: Node in get_children():
		if bool(child.get_meta("static_door", false)):
			remove_child(child)
			child.queue_free()
	_door.name = "Door"
	add_child(_door)
	_door.position = read_vector(_door_def.get("pos"))
	var body := _box_body("door", read_vector(_door_def.get("size")), 1)
	_door.add_child(body)
	body.position = read_vector(_door_def.get("collider_offset"))
	_targets["approach_door"] = _door.global_position + Vector3(-0.49, 0.0, 0.64)


func _setup_window() -> void:
	_window_def = layout.get("window", {})
	var asset := str(_window_def.get("model", ""))
	if asset.is_empty() or not ResourceLoader.exists(_asset_path(asset)):
		return
	_window = _model(_asset_path(asset))
	if _window == null:
		return
	_window.name = "Window"
	add_child(_window)
	_window.position = read_vector(_window_def.get("pos"))
	_targets["window"] = _window.global_position
	_targets["approach_window"] = read_vector(_window_def.get("approach"), Vector3(-3.78, 0.002, -0.43))


func is_openable(id: String) -> bool:
	return (id == "door" and is_instance_valid(_door)) or (id == "window" and is_instance_valid(_window))


func open_approach_id(id: String) -> String:
	return "approach_" + id


func toggle_open(id: String) -> bool:
	return set_open(id, not _door_open if id == "door" else not _window_open)


func set_open(id: String, value: bool) -> bool:
	if id == "window":
		return _set_window_open(value)
	if id != "door" or not is_instance_valid(_door):
		return false
	if _door_motion != null and _door_motion.is_running():
		return false
	if _door_open == value:
		return true
	var angle := deg_to_rad(float(_door_def.get("angle", -95.0))) if value else 0.0
	var people: Array = pupils.values()
	people.push_back(teacher)
	var half_size := read_vector(_door_def.get("size")) * 0.5
	var center := read_vector(_door_def.get("collider_offset"))
	for person: Variant in people:
		if not is_instance_valid(person):
			continue
		var relative: Vector3 = person.global_position - _door.global_position
		for sample in 11:
			var yaw := lerpf(_door.rotation.y, angle, float(sample) / 10.0)
			var local := relative.rotated(Vector3.UP, -yaw) - center
			if absf(local.x) < half_size.x + 0.22 and absf(local.z) < half_size.z + 0.22:
				return false
	_door_open = value
	_door_motion = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_door_motion.set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	_door_motion.tween_method(_apply_door_angle, _door.rotation.y, angle, 0.68)
	opening_changed.emit("door", value)
	return true


func _apply_door_angle(value: float) -> void:
	_door.rotation.y = value
	var size := read_vector(_door_def.get("size"))
	var center := read_vector(_door_def.get("collider_offset"))
	var box := AABB(center - size * 0.5, size)
	var bounds: AABB = _door.global_transform * box
	_colliders["door"] = bounds
	_targets["door"] = bounds.get_center()


func _set_window_open(value: bool) -> bool:
	if not is_instance_valid(_window):
		return false
	if _window_motion != null and _window_motion.is_running():
		return false
	if _window_open == value:
		return true
	_window_open = value
	var axis := read_vector(_window_def.get("axis"), Vector3.BACK).normalized()
	var angle := deg_to_rad(float(_window_def.get("angle", 24.0)))
	_window_motion = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_window_motion.tween_method(_apply_window_angle.bind(axis), 0.0 if value else angle, angle if value else 0.0, 0.60)
	opening_changed.emit("window", value)
	return true


func opening_in_motion(id: String) -> bool:
	var motion := _door_motion if id == "door" else _window_motion
	return motion != null and motion.is_running()


func _apply_window_angle(value: float, axis: Vector3) -> void:
	_window.basis = Basis(axis, value)
