extends SceneTree

# Godot --headless --audio-driver Dummy --path game --script ../tests/slides_classroom.gd -- --no-service
var game
var slides
var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
	print("PASS " if ok else "FAIL ", label)


func _run() -> void:
	if "--no-service" not in OS.get_cmdline_user_args() or AudioServer.get_driver_name() != "Dummy":
		printerr("Run with --audio-driver Dummy and --no-service.")
		quit(2)
		return
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	if not game._ready_for_play:
		quit(2)
		return
	slides = game.slides
	_check(not slides.active and slides.image_base64().is_empty(), "Hidden pages send no image")
	game._shortcut(KEY_P)
	game._shortcut(KEY_LEFT)
	var questions: Array[String] = []
	var images: Array[int] = []
	for index in range(1, 4):
		var page: Dictionary = slides.context()
		var prompt: String = page.question
		_check(page.active and page.index == index and page.total == 3 and not page.description.is_empty(),
			"Page %d of three has a description" % index)
		_check(prompt.ends_with("?") and prompt.count("?") == 1 and prompt.split(" ", false).size() <= 8
				and prompt not in questions, "Page %d asks one short, distinct question" % index)
		questions.append(prompt)
		_check(game.session.history.size() == index - 1 and game.ui._slide_label.text == "Слайд %d / 3" % index,
			"Opening page %d gives no answer or automatic question" % index)
		var fingerprint := _check_screens(index)
		_check(fingerprint not in images, "Page %d sends a new diagram for analysis" % index)
		images.append(fingerprint)
		_check_details(index)
		game._shortcut(KEY_TAB)
		var actor: String = game.session.active_student
		game._shortcut(KEY_Q)
		var reply: Dictionary = game.session.history.back() if not game.session.history.is_empty() else {}
		_check(game.session.history.size() == index and reply.get("text") == prompt and reply.get("actor") == actor,
			"Q lets %s ask about page %d" % [actor, index])
		game._shortcut(KEY_RIGHT)
	_check(slides.context().index == 3, "The last page does not wrap")
	game._shortcut(KEY_PAGEUP)
	slides.set_analysis(3, "Stale", "Wrong page?")
	_check(slides.context().question == questions[1], "A late reply cannot replace another page's question")
	slides.set_analysis(2, "Two wheels.", "Can I help? Is that right?")
	_check(slides.context().question == "Can I help?", "Analysis keeps a single question")
	_check_texture_lifetime()
	await _check_import(questions, images)
	game._shortcut(KEY_P)
	_check(not slides.get_node("laptop_slide").visible and not slides.get_node("board_slide").visible
			and slides.image_base64().is_empty(), "P hides both classroom screens and the analysis image")
	game._shutdown_voice()
	print("QA_RESULT failures=%d checks=%d" % [failures, checks])
	quit(1 if failures else 0)


func _check_screens(index: int) -> int:
	var board: MeshInstance3D = slides.get_node("board_slide")
	var laptop: MeshInstance3D = slides.get_node("laptop_slide")
	var material := board.material_override as StandardMaterial3D
	_check(board.visible and laptop.visible and board.mesh != null and laptop.mesh != null
			and material == laptop.material_override and material.albedo_texture != null,
			"Page %d uses the same visible texture on both screens" % index)
	var image := Image.new()
	var data := Marshalls.base64_to_raw(slides.image_base64())
	_check(image.load_png_from_buffer(data) == OK and image.get_size() == Vector2i(720, 405),
			"Page %d is a 16:9 PNG at the analysis size" % index)
	return hash(data)


func _point(uv: Vector2, expected: String) -> void:
	slides.point_at(uv)
	var page: Dictionary = slides.context()
	var matches: bool = not page.has("detail") if expected.is_empty() else page.get("detail", "") == expected
	_check(matches and page.has("pointer"), "Slide %d at %s: %s" % [
		page.index, uv, expected if not expected.is_empty() else "no named part"])


func _check_details(index: int) -> void:
	_check(not slides.context().has("detail"), "No detail before pointing")
	_point(Vector2(0.03, 0.8), "")
	if index < 3:
		var height := 119 if index == 1 else 169
		_point(Vector2(566, height) / Vector2(960, 540), "an eye sensor")
		_point(Vector2(480, height) / Vector2(960, 540), "the robot's head")
		_point(Vector2(480, 345) / Vector2(960, 540), "the robot's base")
		_point(Vector2(865, 350) / Vector2(960, 540), "a wheel")
		_point(Vector2(55, 350) / Vector2(960, 540), "a wheel")
		_point(Vector2(270, 350) / Vector2(960, 540), "an axle")
		_point(Vector2(204, 350) / Vector2(960, 540), "an arrow" if index == 2 else "")
		_point(Vector2(756, 350) / Vector2(960, 540), "an arrow" if index == 2 else "")
		_point(Vector2(480, height + 86) / Vector2(960, 540), "the robot's neck")
		_point(Vector2(50, 452) / Vector2(960, 540), "")
		_point(Vector2(480, 233) / Vector2(960, 540), "the robot's head" if index == 2 else "")
		# Same spoken question, two different targets on the assembly diagram.
		if index == 2:
			game._shortcut(KEY_X)
		_point(Vector2(0.087, 0.65), "a wheel")
		if index == 2:
			_check(game.session.get_context().slide.get("detail") == "a wheel", "Session receives the wheel")
			slides.set_analysis(index, "Wheel note.", "Is it round?")
		_point(Vector2(0.405, 0.357), "an eye sensor" if index == 2 else "the robot's head")
		if index == 2:
			var page: Dictionary = game.session.get_context().slide
			_check(page.get("detail") == "an eye sensor" and page.description != "Wheel note.",
				"Session switches to the sensor without retaining the wheel note")
			game._shortcut(KEY_X)
			_check(not game.session.get_context().slide.has("detail") and slides.pointer_visible(),
				"A marker elsewhere in the room cannot identify the teacher's current target")
	else:
		_point(Vector2(365, 331) / Vector2(960, 540), "a wheel")
		_point(Vector2(647, 120) / Vector2(960, 540), "an eye sensor")
		_point(Vector2(201, 210) / Vector2(960, 540), "the green light")
		_point(Vector2(201, 247) / Vector2(960, 540), "the robot's base")
		_point(Vector2(494, 120) / Vector2(960, 540), "the robot's head")
		_point(Vector2(512, 209) / Vector2(960, 540), "the robot's neck")
		_point(Vector2(841, 242) / Vector2(960, 540), "an arrow")
		_point(Vector2(340, 160) / Vector2(960, 540), "an arrow")
		_point(Vector2(403, 180) / Vector2(960, 540), "an arrow")
		_point(Vector2(340, 185) / Vector2(960, 540), "")
		_point(Vector2(838, 314) / Vector2(960, 540), "")
		_point(Vector2(365, 458) / Vector2(960, 540), "")
	slides.point_at(Vector2.INF)
	_check(not slides.context().has("detail") and not slides.context().has("pointer"),
		"Clearing the marker also clears the part name")


func _check_broadcast(label: String) -> void:
	var page: Texture2D = slides.picture()
	var material := slides.get_node("board_slide").material_override as StandardMaterial3D
	var camera := ImageTexture.create_from_image(Image.create(64, 48, false, Image.FORMAT_RGB8))
	var feed: WeakRef = weakref(camera)
	slides.broadcast(camera)
	_check(material.albedo_texture == camera and slides.picture() == null and slides.image_base64().is_empty()
			and not slides.context().has("detail"),
		label + ": the camera replaces the slide on screen only")
	camera = null
	slides.broadcast(null)
	_check(slides.picture() == page and material.albedo_texture == page
			and material.texture_filter == BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC,
		label + ": the original slide texture returns without another upload")
	_check(feed.get_ref() == null, label + ": the slide keeps no reference to the camera feed")


func _check_texture_lifetime() -> void:
	_check_broadcast("Diagram")
	var old: WeakRef = weakref(slides.picture())
	slides.point_at(Vector2(0.405, 0.357))
	_check(old.get_ref() == null and slides.pointer_visible(), "The marker replaces the plain texture")
	_check_broadcast("Marked diagram")
	_check(slides.context().get("detail") == "an eye sensor", "Ending the broadcast restores the marked sensor")
	old = weakref(slides.picture())
	slides.point_at(Vector2(0.7, 0.3))
	_check(old.get_ref() == null, "Moving the marker releases its previous texture")
	old = weakref(slides.picture())
	slides.point_at(Vector2.INF)
	_check(old.get_ref() == null and not slides.pointer_visible(), "Clearing the marker releases its texture")
	old = weakref(slides.picture())
	slides.broadcast(ImageTexture.create_from_image(Image.create(64, 48, false, Image.FORMAT_RGB8)))
	slides.step(-1)
	_check(old.get_ref() == null, "Changing pages during a broadcast releases the hidden page")
	slides.broadcast(null)
	_check(slides.context().index == 1 and slides.picture().get_size() == Vector2(1440, 810),
		"The new page is restored at display resolution")


func _check_import(questions: Array[String], images: Array[int]) -> void:
	var revision: int = slides.deck_revision
	var old: WeakRef = weakref(slides.picture())
	# Existing classroom samples double as read-only fixtures. No user deck is opened.
	var samples := ProjectSettings.globalize_path("res://").get_base_dir().get_base_dir().path_join("slides")
	var first := samples.path_join("slide-1.png")
	var last := samples.path_join("slide-3.png")
	slides.load_files(PackedStringArray([last, first, first]))
	var deadline := Time.get_ticks_msec() + 5000
	while slides.deck_revision == revision and Time.get_ticks_msec() < deadline:
		await process_frame
	var page: Dictionary = slides.context()
	_check(page.total == 2 and page.index == 1 and page.title == "slide-1"
			and page.question == slides.DEFAULT_QUESTION and hash(Marshalls.base64_to_raw(slides.image_base64())) not in images,
			"Import still sorts and deduplicates files without adding demo questions or diagrams")
	var analysis := Image.new()
	_check(old.get_ref() == null and slides.picture().get_size() == Vector2(1280, 720)
			and analysis.load_png_from_buffer(Marshalls.base64_to_raw(slides.image_base64())) == OK
			and analysis.get_size() == Vector2i(960, 540), "Import replaces the texture and keeps the larger analysis size")
	_check_broadcast("Imported page")
	_point(Vector2(0.087, 0.65), "")
	_point(Vector2(0.405, 0.357), "")
	old = weakref(slides.picture())
	slides.reset_demo()
	_check(old.get_ref() == null, "Restoring the demo releases the imported texture")
	_check(slides.deck_revision == revision + 2 and slides.context().index == 1
			and hash(Marshalls.base64_to_raw(slides.image_base64())) == images[0], "Reset restores the first diagram")
	game._shortcut(KEY_PAGEDOWN)
	_check(slides.context().question == questions[1] and slides.context().total == 3,
			"Reset restores the original question after a server note and import")
