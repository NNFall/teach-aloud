extends Node3D

signal changed(index: int, total: int, title: String)
signal feedback(message: String)
signal dialog_open(value: bool)

const CACHE = "user://presentations"
const MANIFEST = CACHE + "/current.cfg"
const RASTER_EXTENSIONS = ["png", "jpg", "jpeg", "webp"]
const DOCUMENT_EXTENSIONS = ["pdf", "pptx"]
const SCREEN_IDS = ["board", "laptop"]
const IMPORT_MAX_EDGE = 1920
const ANALYSIS_MAX_EDGE = 960
const DEFAULT_QUESTION = "What can you tell us about this slide?"
const ROVER := preload("res://assets/slides/rover_diagrams.gd")
const DEMO = [
	{
		"diagram": ROVER.PARTS,
		"title": "Детали робота",
		"description": "A head with two round sensors sits above a white robot base. There is a loose wheel on each side.",
		"question": "What parts do we need?",
	},
	{
		"diagram": ROVER.WHEELS,
		"title": "Установка колёс",
		"description": "The head is on the base. Two arrows show where to fit the wheels onto the axles.",
		"question": "Where do the wheels go?",
	},
	{
		"diagram": ROVER.MOTION,
		"title": "Робот едет",
		"description": "A side view shows the robot with its green light on. The wheel turns and the robot moves to the right.",
		"question": "Which way is the robot moving?",
	},
]

var active: bool = false
var deck_revision: int = 0

var _slides: Array = []
var _index: int = 0
var _current_image: Image
var _slide_texture: ImageTexture
var _broadcast: Texture2D
var _pointer := Vector2.INF
var _pointed_picture: Image
var _pointed_note := {}
var enlarged := false
var focus_revision := 0
var _front_material: StandardMaterial3D
var _surfaces: Array[Dictionary] = []
var _picker: FileDialog
var _picker_open: bool = false
var _worker: Thread
var _discard_import: bool = false
var _deck_id: String = ""
var _saved_id: String = ""
var _persist: bool = true
var _cache_root: String = CACHE


func setup(screens: Dictionary, persist: bool = true) -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	_persist = persist
	if not _persist:
		_cache_root = OS.get_temp_dir().path_join("teach_aloud_slides_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	_build_screens(screens)
	_build_picker()
	_slides = DEMO.duplicate(true)
	if _persist:
		_restore_deck()
	deck_revision += 1
	_refresh_slide()


func set_active(value: bool) -> void:
	if active == value:
		return
	active = value
	if not active:
		enlarged = false
		if pointer_visible():
			_clear_mark()
			_display_surfaces()
	_update_visibility()
	_emit_current()


func step(delta: int) -> void:
	if _slides.is_empty():
		return
	var next = clampi(_index + delta, 0, _slides.size() - 1)
	if _index != next:
		_index = next
		_refresh_slide()


func open_import() -> void:
	if _picker_open or _picker == null:
		return
	if _worker != null:
		feedback.emit("Импорт презентации уже идёт.")
		return
	_picker_open = true
	dialog_open.emit(true)
	_picker.popup_centered_ratio(0.75)


func load_files(paths: PackedStringArray) -> void:
	if paths.is_empty():
		return
	if _worker != null:
		feedback.emit("Импорт презентации уже идёт.")
		return

	var deck_id = "deck_%d_%d_%d" % [OS.get_process_id(), int(Time.get_unix_time_from_system()), Time.get_ticks_usec()]
	var cache_path = ProjectSettings.globalize_path(_cache_root)
	var helper_path = _repository().path_join("tools/present.py")
	var inputs = PackedStringArray()
	for path in paths:
		inputs.append(ProjectSettings.globalize_path(path))
	_discard_import = false
	_worker = Thread.new()
	if _worker.start(_prepare_import.bind(inputs, cache_path, deck_id, helper_path)) != OK:
		_worker = null
		feedback.emit("Не удалось запустить импорт презентации.")
		return
	set_process(true)
	feedback.emit("Готовлю слайды на этом компьютере…")


func reset_demo() -> void:
	_discard_import = _worker != null
	var removed_manifest = not _persist or not FileAccess.file_exists(MANIFEST) or DirAccess.remove_absolute(MANIFEST) == OK
	if removed_manifest:
		_remove_deck(_saved_id)
		_saved_id = ""
	if _deck_id != _saved_id:
		_remove_deck(_deck_id)
	_deck_id = ""
	_slides = DEMO.duplicate(true)
	_index = 0
	deck_revision += 1
	_refresh_slide()
	if removed_manifest:
		feedback.emit("Открыты демонстрационные слайды.")
	else:
		feedback.emit("Открыты демонстрационные слайды. Удалить сохранённую подборку не удалось.")


func picture() -> Texture2D:
	return _front_material.albedo_texture if active and _broadcast == null else null


# Students look at the same detail on the board, even when the teacher
# placed the mark on the laptop. Respect the letterboxing on each panel.
func board_focus(centre: Vector3) -> Vector3:
	if not active or not pointer_visible() or _broadcast != null or _current_image == null:
		return centre
	for surface in _surfaces:
		var front: MeshInstance3D = surface.front
		if front.name != &"board_slide":
			continue
		var aspect := float(_current_image.get_width()) / maxf(1, _current_image.get_height())
		var fit := Vector2(minf(1.0, aspect / surface.aspect), minf(1.0, surface.aspect / aspect))
		var uv := (_pointer - Vector2(.5, .5)) * fit + Vector2(.5, .5)
		var corners: PackedVector3Array = surface.corners
		var point := corners[0].lerp(corners[1], uv.x) + (corners[3] - corners[0]) * (1.0 - uv.y)
		return front.to_global(point)
	return centre


func pointer_visible() -> bool:
	return _pointer.is_finite() and _pointed_picture != null


func _clear_mark() -> void:
	# Page and deck changes also pass through here. Only the current
	# illustration (including its marker) survives a camera broadcast.
	_slide_texture = null
	focus_revision += 1
	_pointer = Vector2.INF
	_pointed_picture = null
	_pointed_note.clear()


func point_at(uv: Vector2) -> void:
	if not active or _broadcast != null or _current_image == null:
		return
	_clear_mark()
	if uv.is_finite():
		_pointer = uv.clamp(Vector2.ZERO, Vector2.ONE)
		_pointed_picture = preload("res://scripts/slide_pointer.gd").mark(_current_image, _pointer)
		var page: Dictionary = _slides[_index]
		if page.has("diagram"):
			var detail := ROVER.detail_at(page.diagram, _pointer)
			if not detail.is_empty():
				_pointed_note["detail"] = detail
	_display_surfaces()
	_emit_current()


func point_from_camera(camera: Camera3D) -> bool:
	if not active or _current_image == null or _broadcast != null:
		return false
	var centre := camera.get_viewport().get_visible_rect().get_center()
	var hit: Vector2 = preload("res://scripts/slide_pointer.gd").hit(camera, centre, _surfaces, _current_image.get_size())
	if not hit.is_finite():
		return false
	point_at(hit)
	return true


func context() -> Dictionary:
	var slide: Dictionary = _slides[_index] if not _slides.is_empty() else {}
	var info := {
		"active": active and _broadcast == null,
		"index": _index + 1,
		"total": _slides.size(),
		"title": slide.get("title", ""),
		"description": slide.get("description", ""),
		"question": slide.get("question", DEFAULT_QUESTION),
	}
	if info.active and pointer_visible():
		info["pointer"] = [roundi(_pointer.x * 100), roundi(_pointer.y * 100)]
		info.merge(_pointed_note, true)
	return info


func image_base64() -> String:
	if not active or _current_image == null or _broadcast != null:
		return ""
	var image: Image = (_pointed_picture if pointer_visible() else _current_image).duplicate()
	if image.is_compressed() and image.decompress() != OK:
		return ""
	image.clear_mipmaps()
	# Built-in diagrams are opaque 1440 × 810. Halve them exactly for a
	# compact PNG with the voice turn. Keep finer text in imported slides.
	if _slides[_index].has("diagram"):
		image.resize(720, 405, Image.INTERPOLATE_BILINEAR)
		image.convert(Image.FORMAT_RGB8)
	else:
		_fit_image(image, ANALYSIS_MAX_EDGE)
	return Marshalls.raw_to_base64(image.save_png_to_buffer())


func set_analysis(index: int, description: String, question: String) -> void:
	if _slides.is_empty() or index != _index + 1:
		return
	# A comment on a highlighted detail belongs only to that marker. Never
	# save it as the general description of an imported slide.
	var slide: Dictionary = _pointed_note if pointer_visible() else _slides[_index]
	var details = description.strip_edges()
	var prompt = question.strip_edges().replace("\r", " ").replace("\n", " ")
	var question_end = prompt.find("?")
	if question_end >= 0:
		prompt = prompt.left(question_end + 1)
	if not details.is_empty():
		slide["description"] = details.left(1000)
	if not prompt.is_empty() and prompt.length() <= 180:
		slide["question"] = prompt if prompt.ends_with("?") else prompt.trim_suffix(".") + "?"
	if not pointer_visible() and _deck_id == _saved_id and not _saved_id.is_empty() and not _save_deck():
		feedback.emit("Описание открыто. Сохранить его для следующего запуска не удалось.")


func _process(_delta: float) -> void:
	if _worker == null or _worker.is_alive():
		return
	var result: Dictionary = _worker.wait_to_finish()
	_worker = null
	set_process(false)
	if _discard_import:
		_remove_deck(result["id"])
		return
	var errors: Array = result["errors"]
	var prepared: Array = result["slides"]
	if prepared.is_empty():
		var error = "Не удалось открыть выбранные файлы." if errors.is_empty() else str(errors[0])
		feedback.emit(error)
		return

	var previous = _deck_id
	_deck_id = result["id"]
	_slides = prepared
	_index = 0
	active = true
	deck_revision += 1
	var saved = _persist and _save_deck()
	if saved:
		_remove_deck(_saved_id)
		_saved_id = _deck_id
	if previous != _saved_id:
		_remove_deck(previous)
	_refresh_slide()

	var message = "Слайды загружены (%d)." % _slides.size()
	if not errors.is_empty():
		message += " Пропущено: %d. %s" % [errors.size(), errors[0]]
	if _persist and not saved:
		message += " Сохранить их для следующего запуска не удалось."
	feedback.emit(message)


func _exit_tree() -> void:
	if _worker != null:
		var result: Dictionary = _worker.wait_to_finish()
		_worker = null
		_remove_deck(result["id"])
	if _deck_id != _saved_id:
		_remove_deck(_deck_id)
	if not _persist:
		DirAccess.remove_absolute(_cache_root)


func _build_picker() -> void:
	_picker = FileDialog.new()
	_picker.title = "Открыть слайды"
	_picker.ok_button_text = "Открыть"
	_picker.use_native_dialog = true
	_picker.access = FileDialog.ACCESS_FILESYSTEM
	_picker.file_mode = FileDialog.FILE_MODE_OPEN_FILES
	_picker.filters = PackedStringArray([
		"*.png, *.jpg, *.jpeg, *.webp, *.pdf, *.pptx ; Слайды и презентации",
		"*.png, *.jpg, *.jpeg, *.webp ; Изображения",
		"*.pdf, *.pptx ; PDF и PowerPoint",
	])
	_picker.files_selected.connect(_picked_files)
	_picker.canceled.connect(_close_picker)
	add_child(_picker)


func _picked_files(paths: PackedStringArray) -> void:
	_close_picker()
	load_files(paths)


func _close_picker() -> void:
	if _picker_open:
		_picker_open = false
		dialog_open.emit(false)


func _build_screens(screens: Dictionary) -> void:
	_front_material = StandardMaterial3D.new()
	_front_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_front_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_front_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	var backing_material = StandardMaterial3D.new()
	backing_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	backing_material.albedo_color = Color("#171a20")

	for id in SCREEN_IDS:
		var raw = screens.get(id, [])
		if raw is Dictionary:
			raw = raw.get("vertices", [])
		if (not raw is Array and not raw is PackedVector3Array) or raw.size() != 4:
			continue
		var corners = PackedVector3Array()
		for point in raw:
			if point is Vector3:
				corners.append(point)
			elif point is Array and point.size() == 3:
				corners.append(Vector3(float(point[0]), float(point[1]), float(point[2])))
		if corners.size() != 4:
			continue
		var across: Vector3 = corners[1] - corners[0]
		var up: Vector3 = corners[3] - corners[0]
		var normal = across.cross(up).normalized()
		if normal.is_zero_approx():
			continue
		var backing = _new_surface(id + "_backing", backing_material)
		backing.mesh = _quad(corners, Vector2.ONE, normal * 0.001)
		var front = _new_surface(id + "_slide", _front_material)
		_surfaces.append({
			"corners": corners, "normal": normal, "aspect": across.length() / up.length(),
			"backing": backing, "front": front,
		})


func _new_surface(id: String, material: Material) -> MeshInstance3D:
	var surface = MeshInstance3D.new()
	surface.name = id
	surface.material_override = material
	surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	surface.hide()
	add_child(surface)
	return surface


func _quad(corners: PackedVector3Array, fit: Vector2, offset: Vector3) -> ArrayMesh:
	var mesh = SurfaceTool.new()
	mesh.begin(Mesh.PRIMITIVE_TRIANGLES)
	var coordinates = [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]
	# Godot's front face is clockwise when viewed from the audience side.
	for corner in [0, 2, 1, 0, 3, 2]:
		var uv: Vector2 = coordinates[corner]
		var position = Vector2(0.5, 0.5) + (uv - Vector2(0.5, 0.5)) * fit
		var bottom = corners[0].lerp(corners[1], position.x)
		var top = corners[3].lerp(corners[2], position.x)
		mesh.set_uv(Vector2(uv.x, 1.0 - uv.y))
		mesh.add_vertex(bottom.lerp(top, position.y) + offset)
	return mesh.commit()


func _refresh_slide() -> void:
	_clear_mark()
	_current_image = null
	if not _slides.is_empty():
		var page: Dictionary = _slides[_index]
		if page.has("diagram"):
			_current_image = ROVER.render(page.diagram)
		else:
			var image = Image.new()
			if image.load(page.path) == OK:
				_current_image = image
		if _current_image == null or _current_image.is_empty():
			_current_image = null
			feedback.emit("Не удалось открыть текущий слайд.")

	_display_surfaces()
	_emit_current()


func broadcast(feed: Texture2D) -> void:
	# Both screens share one GPU texture. Keep the underlying deck, selection
	# and on/off state intact so ending the demonstration is reversible.
	_broadcast = feed
	_display_surfaces()
	_emit_current()


func _display_surfaces() -> void:
	var source: Texture2D = _broadcast
	if source == null and _current_image != null:
		if _slide_texture == null:
			var preview: Image = (_pointed_picture if pointer_visible() else _current_image).duplicate()
			preview.generate_mipmaps()
			_slide_texture = ImageTexture.create_from_image(preview)
		source = _slide_texture
	if source != null:
		_front_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC if _broadcast == null else BaseMaterial3D.TEXTURE_FILTER_LINEAR
		_front_material.albedo_texture = source
		var aspect = float(source.get_width()) / maxf(1, source.get_height())
		for surface in _surfaces:
			var screen_aspect: float = surface["aspect"]
			var fit = Vector2(minf(1.0, aspect / screen_aspect), minf(1.0, screen_aspect / aspect))
			var normal: Vector3 = surface["normal"]
			surface["front"].mesh = _quad(surface["corners"], fit, normal * 0.002)
	else:
		_front_material.albedo_texture = null
	_update_visibility()


func _update_visibility() -> void:
	var showing = _broadcast != null or (active and _current_image != null)
	for surface in _surfaces:
		surface["backing"].visible = showing
		surface["front"].visible = showing


func _emit_current() -> void:
	var state = context()
	changed.emit(state["index"], state["total"], state["title"])


func _repository() -> String:
	if OS.has_feature("editor"):
		return ProjectSettings.globalize_path("res://").trim_suffix("/").trim_suffix("\\").get_base_dir()
	return OS.get_executable_path().get_base_dir().get_base_dir()


func _restore_deck() -> void:
	var config = ConfigFile.new()
	if not FileAccess.file_exists(MANIFEST) or config.load(MANIFEST) != OK:
		return
	var id = config.get_value("deck", "id", "")
	var rows = config.get_value("deck", "slides", [])
	if not id is String or not _is_deck_id(id) or not rows is Array or rows.is_empty():
		return
	_saved_id = id
	var restored: Array = []
	for index in rows.size():
		var row = rows[index]
		if not row is Dictionary:
			continue
		var filename = str(row.get("file", _slide_filename(index)))
		var number = filename.trim_prefix("slide_").trim_suffix(".png")
		if not number.is_valid_int() or not filename.begins_with("slide_") or not filename.ends_with(".png"):
			continue
		var path = CACHE.path_join(id).path_join(filename)
		if not FileAccess.file_exists(path):
			continue
		restored.append({
			"path": path,
			"title": str(row.get("title", "Слайд %d" % (index + 1))),
			"description": str(row.get("description", "")),
			"question": str(row.get("question", DEFAULT_QUESTION)),
		})
	if not restored.is_empty():
		_deck_id = id
		_slides = restored


func _save_deck() -> bool:
	var rows: Array = []
	for slide in _slides:
		rows.append({
			"file": str(slide["path"]).get_file(),
			"title": slide["title"], "description": slide["description"], "question": slide["question"],
		})
	var config = ConfigFile.new()
	config.set_value("deck", "id", _deck_id)
	config.set_value("deck", "slides", rows)
	var temp = CACHE.path_join(_deck_id + ".cfg.tmp")
	if config.save(temp) != OK:
		return false
	if DirAccess.rename_absolute(temp, MANIFEST) != OK:
		DirAccess.remove_absolute(temp)
		return false
	return true


func _prepare_import(paths: PackedStringArray, cache_path: String, id: String, helper_path: String) -> Dictionary:
	var slides: Array = []
	var errors: Array[String] = []
	var result = {"id": id, "slides": slides, "errors": errors}
	var directory = cache_path.path_join(id)
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		errors.append("Не удалось создать локальную папку для слайдов.")
		return result

	var sorted_paths: Array = Array(paths)
	sorted_paths.sort_custom(_name_precedes)
	var seen: Dictionary = {}
	for path in sorted_paths:
		if seen.has(path):
			continue
		seen[path] = true
		var ext: String = path.get_extension().to_lower()
		var title: String = path.get_file().get_basename()
		if ext in RASTER_EXTENSIONS:
			var error = _append_image(slides, directory, path, title)
			if not error.is_empty():
				errors.append(error)
		elif ext in DOCUMENT_EXTENSIONS:
			_convert_document(slides, errors, directory, path, title, helper_path)
		else:
			errors.append("Формат файла «%s» не поддерживается." % path.get_file())

	if slides.is_empty():
		_remove_flat_directory(directory)
	return result


func _convert_document(slides: Array, errors: Array[String], directory: String, path: String,
		title: String, helper_path: String) -> void:
	if not FileAccess.file_exists(helper_path):
		errors.append("Локальный конвертер для PDF и PowerPoint недоступен.")
		return
	var output_dir = directory.path_join("_converted")
	if DirAccess.make_dir_absolute(output_dir) != OK:
		errors.append("Не удалось создать временную папку конвертации.")
		return
	var output: Array = []
	var arguments = PackedStringArray([helper_path, "--input", path, "--output", output_dir, "--json-errors"])
	var code: int
	if OS.get_name() == "Windows":
		var launcher_args = PackedStringArray(["-3"])
		launcher_args.append_array(arguments)
		code = OS.execute("py", launcher_args, output, true)
		if code == -1:
			output.clear()
			code = OS.execute("python", arguments, output, true)
	else:
		code = OS.execute("python3", arguments, output, true)

	if code == 0:
		var pages = Array(DirAccess.get_files_at(output_dir))
		pages.sort_custom(_name_precedes)
		var page_index = 0
		for page in pages:
			if not page.begins_with("slide-") or page.get_extension().to_lower() != "png":
				continue
			page_index += 1
			var error = _append_image(slides, directory, output_dir.path_join(page), "%s · %d" % [title, page_index])
			if not error.is_empty():
				errors.append(error)
		if page_index == 0:
			errors.append("В файле «%s» не найдено слайдов." % path.get_file())
	else:
		var lines = str(output[0]).strip_edges().split("\n", false) if not output.is_empty() else PackedStringArray()
		var reason: String = lines[-1].strip_edges() if not lines.is_empty() else ""
		if reason.begins_with('"'):
			var decoded: Variant = JSON.parse_string(reason)
			reason = decoded if decoded is String else ""
		reason = reason.left(180)
		if reason.is_empty():
			reason = "Проверь, что доступны Python и локальные средства конвертации."
		errors.append("Не удалось открыть «%s». %s" % [path.get_file(), reason])
	_remove_flat_directory(output_dir)


func _append_image(slides: Array, directory: String, source: String, title: String) -> String:
	var image = Image.new()
	if not FileAccess.file_exists(source) or image.load(source) != OK or image.is_empty():
		return "Не удалось прочитать изображение «%s»." % source.get_file()
	_fit_image(image, IMPORT_MAX_EDGE)
	var filename = _slide_filename(slides.size())
	if image.save_png(directory.path_join(filename)) != OK:
		return "Не удалось сохранить копию слайда «%s»." % title
	slides.append({
		"path": directory.path_join(filename),
		"title": title,
		"description": "This is a slide provided by the teacher.",
		"question": DEFAULT_QUESTION,
	})
	return ""


static func _name_precedes(left: String, right: String) -> bool:
	var order = left.get_file().naturalnocasecmp_to(right.get_file())
	return order < 0 or (order == 0 and left < right)


static func _slide_filename(index: int) -> String:
	return "slide_%04d.png" % (index + 1)


static func _fit_image(image: Image, limit: int) -> void:
	var width = image.get_width()
	var height = image.get_height()
	var longest = maxi(width, height)
	if longest > limit:
		var scale = float(limit) / longest
		image.resize(maxi(1, roundi(width * scale)), maxi(1, roundi(height * scale)), Image.INTERPOLATE_LANCZOS)


static func _is_deck_id(id: String) -> bool:
	if not id.begins_with("deck_"):
		return false
	var parts = id.trim_prefix("deck_").split("_")
	if parts.size() != 3:
		return false
	for part in parts:
		if not part.is_valid_int() or part.begins_with("-"):
			return false
	return true


func _remove_deck(id: String) -> void:
	if _is_deck_id(id):
		_remove_flat_directory(ProjectSettings.globalize_path(_cache_root).path_join(id))


static func _remove_flat_directory(path: String) -> void:
	var directory = DirAccess.open(path)
	if directory == null:
		return
	for filename in directory.get_files():
		directory.remove(filename)
	DirAccess.remove_absolute(path)
