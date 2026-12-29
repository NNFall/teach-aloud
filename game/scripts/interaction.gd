extends Node3D

signal event_happened(event: Dictionary)

const REACH := 2.45
const POINT_SECONDS := 8.0
const PICKUP_SECONDS := 0.30
const SHOW_SECONDS := 0.24
const RUSSIAN := {
	"blue_box": "синяя коробка", "red_box": "красная коробка", "cube": "кубик", "wheel": "колесо",
	"motor": "мотор", "board_chip": "плата Arduino", "robot_lab": "полигон робота",
	"teacher_desk": "учительский стол", "teacher_chair": "учительский стул",
	"desk_1": "первая парта", "desk_2": "вторая парта", "desk_3": "третья парта", "desk_4": "четвёртая парта",
	"desk_5": "пятая парта", "leo": "Лео", "max": "Макс", "laptop": "ноутбук", "board": "доска",
	"floor": "пол", "corner_1": "передний левый угол", "corner_2": "дальний правый угол",
	"corner_3": "дальний левый угол", "corner_4": "дальний правый угол", "door": "дверь", "window": "окно",
}


# Screen-space cues never alter the models or their materials. The wide dark
# stroke keeps the finer mint line legible against both pale desks and props.
class InteractionCues:
	extends Control
	var markers: Array[Vector2] = []
	var focus_bounds := Rect2()
	var focused := false
	var reticle_state := 0 # 1: interaction, 2: open or close

	func _draw() -> void:
		var dark := Color(0.06, 0.21, 0.17, 0.94)
		var light := Color(0.76, 1.0, 0.88, 1.0)
		if focused:
			for corner in 4:
				_draw_corner(focus_bounds, corner, dark, 5.5)
				_draw_corner(focus_bounds, corner, light, 2.2)
		for point in markers:
			draw_circle(point, 11.0, dark, true, -1.0, true)
			draw_arc(point, 10.0, 0.0, TAU, 28, Color(0.76, 1.0, 0.88, 0.95), 1.4, true)
			draw_string(ThemeDB.fallback_font, point + Vector2(-7.0, 5.0), "E",
				HORIZONTAL_ALIGNMENT_CENTER, 14.0, 14, Color.WHITE)
		if reticle_state != 0:
			var center := size * 0.5
			var accent := light if reticle_state == 1 else Color(1.0, 0.81, 0.48, 1.0)
			draw_arc(center, 13.0, 0.0, TAU, 32, dark, 5.0, true)
			draw_arc(center, 13.0, 0.0, TAU, 32, accent, 2.0, true)

	func _draw_corner(bounds: Rect2, corner: int, tint: Color, width: float) -> void:
		var right := corner == 1 or corner == 2
		var bottom := corner >= 2
		var radius := minf(6.0, minf(bounds.size.x, bounds.size.y) * 0.18)
		var length := clampf(minf(bounds.size.x, bounds.size.y) * 0.28, 14.0, 26.0)
		var x := bounds.end.x if right else bounds.position.x
		var y := bounds.end.y if bottom else bounds.position.y
		var sx := -1.0 if right else 1.0
		var sy := -1.0 if bottom else 1.0
		var center := Vector2(x + sx * radius, y + sy * radius)
		var angle: float = [PI, PI * 1.5, 0.0, PI * 0.5][corner]
		draw_arc(center, radius, angle, angle + PI * 0.5, 8, tint, width, true)
		draw_line(Vector2(x + sx * radius, y), Vector2(x + sx * length, y), tint, width, true)
		draw_line(Vector2(x, y + sy * radius), Vector2(x, y + sy * length), tint, width, true)


var world
var player
var ui
var hit: Dictionary = {}
var pointed := ""
var showing := false
var _point_time := 0.0
var _point_marker: MeshInstance3D
var _marker_material: StandardMaterial3D
var _cues: InteractionCues
var _held := ""
var _holding_rot := Basis.IDENTITY
var _display_rot := Basis.IDENTITY
var _pickup_from := Transform3D.IDENTITY
var _pickup_time := 0.0
var _show_amount := 0.0
var _face_clearance := Vector2.ZERO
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
	_cues = InteractionCues.new()
	_cues.name = "InteractionCues"
	_cues.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var hud_root: Control = ui.get("_root")
	hud_root.add_child(_cues)
	_cues.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud_root.move_child(_cues, 0)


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
	_update_cues(enabled)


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
	if world.items.has(id) and str(world.items[id]["holder"]).is_empty():
		var distance: float = player.camera.global_position.distance_to(Vector3(hit["position"]))
		var meters := ("%.1f" % distance).replace(".", ",")
		if _in_reach():
			return "E Взять  ·  %s  ·  %s м  ·  ЛКМ указать" % [label(id), meters]
		return "%s  ·  %s м  ·  Подойдите ближе, чтобы взять" % [label(id), meters]
	if _in_reach() and id in ["laptop", "teacher_chair", "teacher_desk"]:
		return "P Презентация  ·  F Сесть / встать" if id == "laptop" else "F Сесть / встать  ·  ЛКМ указать"
	if _in_reach() and world.is_openable(id):
		return "E Открыть / закрыть  ·  %s  ·  ЛКМ указать" % label(id)
	if id in ["leo", "max"]:
		var lesson := get_parent().get_node_or_null("Lesson")
		var active := str(lesson.get("active_student")) if lesson != null else ""
		if id == active:
			var slides := get_parent().get_node_or_null("Slides")
			var presenting := slides != null and bool(slides.get("active"))
			var question := "Q вопрос по слайду" if presenting else "Q попросить ученика задать вопрос"
			return "%s  ·  выбран  ·  %s" % [label(id), question]
		if _in_reach():
			return "%s  ·  E выбрать ученика" % label(id)
		return "%s  ·  Tab выбрать ученика" % label(id)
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
			_sync_hold(id)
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
			_sync_hold("")
			_emit("give", held, id)
			return ""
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
	_sync_hold("")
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
	var was_showing := showing
	showing = value and not held.is_empty()
	if showing and not was_showing:
		_emit("show", held)


func rotate_held(motion: Vector2) -> void:
	var held: String = world.held_by("teacher")
	if held.is_empty():
		return
	if held != _held:
		_sync_hold(held)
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


func _sync_hold(held: String) -> void:
	_held = held
	_holding_rot = Basis.IDENTITY
	_display_rot = Basis.IDENTITY
	_pickup_time = 0.0
	_show_amount = 0.0
	player.set_hand_visible(not held.is_empty())
	if held.is_empty():
		showing = false
		return
	var source: Dictionary = world.items[held]
	player.set_held_size(source.size)
	_face_clearance = _face_in_view()
	# Rotate about the centre. The game stores the pivot on the bottom.
	_pickup_from = player.camera.global_transform.affine_inverse() * source.node.global_transform
	_pickup_from.origin += _pickup_from.basis.y * source.size.y * 0.5


func _update_hold(delta: float) -> void:
	var held: String = world.held_by("teacher")
	if held != _held:
		_sync_hold(held)
	if held.is_empty():
		return
	_pickup_time = minf(_pickup_time + delta, PICKUP_SECONDS)
	_show_amount = move_toward(_show_amount, float(showing), delta / SHOW_SECONDS)
	_display_rot = _display_rot.slerp(_holding_rot, 1.0 - exp(-27.0 * delta)).orthonormalized()
	_face_clearance = _face_clearance.lerp(_face_in_view(), 1.0 - exp(-9.0 * delta))
	var grip: Transform3D = player.get_hold_transform(showing, smoothstep(0.0, 1.0, _show_amount),
		_display_rot, smoothstep(0.0, 1.0, _face_clearance.x), _face_clearance.y)
	var entry: Dictionary = world.items[held]
	var node: Node3D = entry["node"]
	var size: Vector3 = entry["size"]
	var progress := _pickup_time / PICKUP_SECONDS
	if progress < 1.0:
		grip = _reach_for(grip, size, smoothstep(0.15, 1.0, progress))
	player.follow_grip(grip, progress)
	grip.origin -= grip.basis.y * size.y * 0.5
	node.global_transform = grip


func _reach_for(grip: Transform3D, size: Vector3, progress: float) -> Transform3D:
	# Apply camera motion immediately. For a pupil behind us, receive the
	# prop from below the frame rather than dragging it through the eye.
	var camera: Camera3D = player.camera
	var depth := -camera.to_local(grip.origin).z
	var from_depth := -_pickup_from.origin.z
	if from_depth <= camera.near + size.length() * 0.5:
		grip.origin -= camera.global_basis.y * depth * (1.0 - progress)
		return grip
	var start := camera.global_transform * _pickup_from
	# Ease in projected space: a tiny part on a distant table would otherwise
	# cover most of its screen travel in just the last few frames.
	var t := progress * from_depth / lerpf(depth, from_depth, progress)
	var pose := start.interpolate_with(grip, t)
	pose.origin.y += sin(PI * progress) * minf(0.065, depth * 0.14)
	return pose


func _face_in_view() -> Vector2:
	var camera: Camera3D = player.camera
	var frame := camera.get_viewport().get_visible_rect().size
	var clearance := Vector2.ZERO
	for pupil in world.pupils.values():
		var eyes: Vector3 = pupil.eyes_transform().origin
		if camera.is_position_behind(eyes):
			continue
		var point := camera.unproject_position(eyes) / frame
		var across := smoothstep(0.52, 0.65, point.x) * (1.0 - smoothstep(0.86, 1.03, point.x))
		var height := smoothstep(0.31, 0.48, point.y) * (1.0 - smoothstep(0.84, 1.03, point.y))
		clearance.x = maxf(clearance.x, across * height)
		# When looking up past a seated pupil, lowering the item alone can
		# still cover their eyes. Use the wider side of the remaining space.
		var chin := camera.unproject_position(eyes - Vector3.UP * 0.14).y / frame.y
		var overlap := smoothstep(0.55, 0.61, chin) * across * height
		if overlap > absf(clearance.y):
			clearance.y = overlap if point.x < 0.78 else -overlap
	return clearance


func _update_cues(enabled: bool) -> void:
	if not is_instance_valid(_cues):
		return
	_cues.markers.clear()
	_cues.focused = false
	_cues.reticle_state = 0
	var slides := get_parent().get_node_or_null("Slides")
	var presenting := slides != null and bool(slides.get("active"))
	if not enabled or showing or not str(world.held_by("teacher")).is_empty():
		_cues.queue_redraw()
		return
	var id := selected()
	var free_item: bool = world.items.has(id) and str(world.items[id]["holder"]).is_empty()
	if _in_reach():
		if world.is_openable(id) or id == "robot_lab":
			_cues.reticle_state = 2
		elif free_item or id in ["leo", "max", "laptop", "teacher_chair"]:
			_cues.reticle_state = 1
	var screen := Rect2(Vector2.ZERO, _cues.size)
	var safe := screen.grow_individual(-24.0, -72.0, -24.0, -86.0)
	var occupied: Array[Rect2] = []
	if free_item and _in_reach():
		var bounds := _projected_bounds(id)
		if bounds.size != Vector2.ZERO:
			bounds = _minimum_bounds(bounds.grow(8.0), 34.0)
			if safe.encloses(bounds):
				_cues.focus_bounds = bounds
				_cues.focused = true
				var marker := Vector2(bounds.get_center().x, bounds.position.y - 14.0)
				var marker_rect := Rect2(marker - Vector2(12, 12), Vector2(24, 24))
				if safe.encloses(marker_rect):
					_cues.markers.append(marker)
					occupied.append(marker_rect)
	# A focused prop stays usable while teaching with slides, but the extra
	# nearby badges are hidden so the lesson screen stays uncluttered.
	if presenting:
		_cues.queue_redraw()
		return
	for item_id: String in world.items:
		if item_id == id or not str(world.items[item_id]["holder"]).is_empty():
			continue
		var ray := _visible_item_hit(item_id)
		if ray.is_empty() or player.camera.global_position.distance_to(Vector3(ray["position"])) > REACH:
			continue
		var bounds := _projected_bounds(item_id)
		if bounds.size == Vector2.ZERO:
			continue
		var marker := Vector2(bounds.get_center().x, bounds.position.y - 14.0)
		var marker_rect := Rect2(marker - Vector2(12, 12), Vector2(24, 24))
		if not safe.encloses(marker_rect):
			continue
		var overlaps := false
		for other in occupied:
			if other.intersects(marker_rect):
				overlaps = true
				break
		if not overlaps:
			occupied.append(marker_rect)
			_cues.markers.append(marker)
	_cues.queue_redraw()


func _visible_item_hit(id: String) -> Dictionary:
	var entry: Dictionary = world.items[id]
	var bounds: AABB = world.box_for(id)
	var center := bounds.get_center()
	if player.camera.is_position_behind(center):
		return {}
	var origin: Vector3 = player.camera.global_position
	var query := PhysicsRayQueryParameters3D.create(origin, center, 1 | 2 | 4, [player.get_rid()])
	query.collide_with_bodies = true
	query.collide_with_areas = true
	var ray := get_world_3d().direct_space_state.intersect_ray(query)
	return ray if ray.get("collider") == entry["body"] else {}


func _projected_bounds(id: String) -> Rect2:
	var bounds: AABB = world.box_for(id)
	var first := Vector2.ZERO
	var last := Vector2.ZERO
	for i in 8:
		var point := bounds.get_endpoint(i)
		if player.camera.is_position_behind(point):
			return Rect2()
		var projected: Vector2 = player.camera.unproject_position(point)
		if i == 0:
			first = projected
			last = projected
		else:
			first = first.min(projected)
			last = last.max(projected)
	return Rect2(first, last - first)


func _minimum_bounds(bounds: Rect2, minimum: float) -> Rect2:
	var target_size := bounds.size.max(Vector2.ONE * minimum)
	return Rect2(bounds.get_center() - target_size * 0.5, target_size)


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
