extends Node3D

signal event_happened(event: Dictionary)

const REACH := 2.45
const POINT_SECONDS := 8.0
const RUSSIAN := {
	"blue_box": "синяя коробка", "red_box": "красная коробка", "cube": "кубик", "wheel": "колесо",
	"motor": "мотор", "board_chip": "плата Arduino", "teacher_desk": "учительский стол", "teacher_chair": "учительский стул",
	"desk_1": "первая парта", "desk_2": "вторая парта", "desk_3": "третья парта", "desk_4": "четвёртая парта",
	"desk_5": "пятая парта", "leo": "Лео", "max": "Макс", "laptop": "ноутбук", "board": "доска",
	"floor": "пол", "corner_1": "передний левый угол", "corner_2": "дальний правый угол",
	"corner_3": "дальний левый угол", "corner_4": "дальний правый угол", "door": "дверь", "window": "окно",
}

var world
var player
var ui
var hit: Dictionary = {}
var pointed := ""
var showing := false
var _point_time := 0.0
var _point_marker: MeshInstance3D
var _marker_material: StandardMaterial3D
var _outline: MeshInstance3D
var _outline_mesh: ImmediateMesh
var _outlined_id := ""
var _held := ""
var _holding_rot := Basis.IDENTITY
var _cube_turn: Tween


func setup(room, controller, interface) -> void:
	world = room
	player = controller
	ui = interface
	var bead := SphereMesh.new()
	bead.radius = 0.042
	bead.height = 0.084
	_point_marker = MeshInstance3D.new()
	_point_marker.mesh = bead
	_marker_material = _unlit(Color("f4be58"))
	_point_marker.material_override = _marker_material
	_point_marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_point_marker.hide()
	add_child(_point_marker)
	_outline = MeshInstance3D.new()
	_outline_mesh = ImmediateMesh.new()
	_outline.mesh = _outline_mesh
	_outline.material_override = _unlit(Color("8fe5cf"))
	_outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_outline)


func label(id: String) -> String:
	return str(RUSSIAN.get(id, world.item_label(id))) if not id.is_empty() else ""


func tick(delta: float, enabled: bool) -> void:
	if _point_time > 0.0:
		_point_time = maxf(_point_time - delta, 0.0)
		_point_marker.scale = Vector3.ONE * (0.92 + 0.16 * sin(_point_time * 7.0))
		if _point_time == 0.0:
			pointed = ""
			_point_marker.hide()
	if enabled:
		hit = player.query_hit(9.0)
	else:
		hit = {}
		showing = false
	_update_hold(delta)
	_update_outline()


func selected() -> String:
	var id := str(hit.get("id", ""))
	return id if world.has_target(id) else ""


func prompt() -> String:
	var id := selected()
	var held: String = world.held_by("teacher")
	if not held.is_empty():
		var held_text := "%s  ·  ПКМ показать  ·  R + мышь повернуть" % label(held)
		if held == "cube":
			held_text += "  ·  T повернуть верх"
		if _in_reach() and id in ["leo", "max"]:
			return "E Передать %s  ·  %s" % ["Максу" if id == "max" else label(id), held_text]
		if _in_reach() and (id == "floor" or id.begins_with("desk_") or id == "teacher_desk"):
			return "E Положить  ·  %s" % held_text
		return held_text
	if _in_reach() and world.items.has(id):
		if str(world.items[id]["holder"]).is_empty():
			return "E Взять  ·  %s  ·  ЛКМ указать" % label(id)
	if _in_reach() and id in ["laptop", "teacher_chair", "teacher_desk"]:
		return "P Презентация  ·  F Сесть / встать" if id == "laptop" else "F Сесть / встать  ·  ЛКМ указать"
	if _in_reach() and world.is_openable(id):
		return "E Открыть / закрыть  ·  %s  ·  ЛКМ указать" % label(id)
	if id in ["leo", "max"]:
		return "%s  ·  Q дать слово  ·  Enter написать" % label(id)
	if not pointed.is_empty():
		return "Указано: %s" % label(pointed)
	return "Enter Написать  ·  Пробел говорить  ·  Esc меню"


func interact() -> String:
	var id := selected()
	if not _in_reach():
		ui.notify("Подойдите ближе к предмету или месту.")
		return ""
	var held: String = world.held_by("teacher")
	if held.is_empty():
		if world.items.has(id) and world.claim(id, "teacher"):
			_emit("take", id)
		elif id == "laptop":
			return "present"
		elif id == "teacher_chair":
			return "seat"
		elif world.is_openable(id):
			if world.toggle_open(id):
				_emit("toggle", id)
			else:
				ui.notify("Освободите место или дождитесь завершения движения.")
		elif id in ["leo", "max"]:
			return id
		return ""
	if id in ["leo", "max"]:
		if world.transfer_item(held, "teacher", id):
			_emit("give", held, id)
			return id
		ui.notify("Руки ученика заняты.")
		return ""
	var pos: Vector3 = hit.get("position", Vector3.INF)
	var place_id := id
	if id == "floor":
		var corner: String = world.corner_at(pos)
		if not corner.is_empty():
			place_id = corner
	var destination: Vector3 = world.place_near(place_id, held, pos)
	if not destination.is_finite():
		ui.notify("Наведите на свободную поверхность стола или на пол.")
		return ""
	if destination.distance_to(pos) > 0.95 or destination.distance_to(player.camera.global_position) > REACH + 0.1:
		ui.notify("Здесь нет свободного места для предмета.")
		return ""
	world.release_item(held, destination)
	_emit("place", held, place_id)
	return ""


func point() -> String:
	if hit.is_empty():
		return ""
	var id := selected()
	var pos: Vector3 = hit["position"]
	if id == "floor" or id.begins_with("wall") or id.begins_with("window"):
		var corner: String = world.corner_at(pos)
		if not corner.is_empty():
			id = corner
	if id.is_empty():
		return ""
	pointed = id
	_point_time = POINT_SECONDS
	_point_marker.global_position = pos + Vector3(hit["normal"]) * 0.028
	_point_marker.show()
	_emit("point", id)
	return id


func set_showing(value: bool) -> void:
	var held: String = world.held_by("teacher")
	if value and not showing and not held.is_empty():
		_emit("show", held)
	showing = value and not held.is_empty()


func rotate_held(motion: Vector2) -> void:
	var held: String = world.held_by("teacher")
	if held.is_empty():
		return
	_holding_rot = (Basis(Vector3.UP, -motion.x * 0.009) * Basis(Vector3.RIGHT, -motion.y * 0.009) * _holding_rot).orthonormalized()


func turn_cube() -> void:
	if str(world.held_by("teacher")) != "cube" or (_cube_turn != null and _cube_turn.is_running()):
		return
	var mesh: Node3D = world.items["cube"]["mesh"]
	var pieces: Array = []
	for child: Node in mesh.find_children("Cubie_*", "Node3D", true, false):
		var piece := child as Node3D
		var model_transform := mesh.global_transform.affine_inverse() * piece.global_transform
		if model_transform.origin.y > 0.012:
			pieces.push_back([piece, model_transform])
	if pieces.size() != 9:
		ui.notify("Не удалось определить верхний слой кубика.")
		return
	_cube_turn = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	_cube_turn.tween_method(_apply_cube_turn.bind(mesh, pieces), 0.0, PI * 0.5, 0.52)
	_cube_turn.finished.connect(_emit.bind("turn", "cube", "", true, ""))


func _apply_cube_turn(radians: float, mesh: Node3D, pieces: Array) -> void:
	var rotation := Transform3D(Basis(Vector3.UP, radians), Vector3.ZERO)
	for pair: Array in pieces:
		var piece: Node3D = pair[0]
		piece.global_transform = mesh.global_transform * rotation * pair[1]


func _update_hold(delta: float) -> void:
	var held: String = world.held_by("teacher")
	if held != _held:
		_held = held
		_holding_rot = Basis.IDENTITY
		if player.has_method("set_hand_visible"):
			player.set_hand_visible(not held.is_empty())
		if not held.is_empty() and player.has_method("set_held_size"):
			player.set_held_size(world.items[held]["size"])
	if held.is_empty():
		return
	var grip: Transform3D = player.get_hold_transform(showing)
	var entry: Dictionary = world.items[held]
	var node: Node3D = entry["node"]
	var size: Vector3 = entry["size"]
	grip.basis = (grip.basis * _holding_rot).orthonormalized()
	grip.origin -= grip.basis.y * size.y * 0.5
	node.global_transform = node.global_transform.interpolate_with(grip, 1.0 - exp(-13.0 * delta))


func _update_outline() -> void:
	var id := selected()
	var emphasize: bool = _in_reach() and world.items.has(id)
	var wanted := id if emphasize else ""
	if wanted == _outlined_id:
		return
	_outlined_id = wanted
	_outline_mesh.clear_surfaces()
	if not emphasize:
		return
	var bounds: AABB = world.box_for(id).grow(0.007)
	_outline_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in 8:
		for bit in [1, 2, 4]:
			if (i & bit) == 0:
				_outline_mesh.surface_add_vertex(bounds.get_endpoint(i))
				_outline_mesh.surface_add_vertex(bounds.get_endpoint(i | bit))
	_outline_mesh.surface_end()


func _unlit(tint: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = tint
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return material


func _in_reach() -> bool:
	return not hit.is_empty() and player.camera.global_position.distance_to(Vector3(hit["position"])) <= REACH


func _emit(verb: String, object: String, target: String = "", ok: bool = true, reason: String = "") -> void:
	event_happened.emit({"type": "interaction", "actor": "teacher", "verb": verb,
		"object": object, "target": target, "ok": ok, "reason": reason})
