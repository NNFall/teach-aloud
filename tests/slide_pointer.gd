extends SceneTree

# Godot --headless --audio-driver Dummy --path game --script ../tests/slide_pointer.gd -- --no-service
const POINTER := preload("res://scripts/slide_pointer.gd")
const CENTER := Vector2(0.5, 0.5)
var game
var camera: Camera3D
var slides
var checks := 0
var failures := 0


func _initialize() -> void:
	if "--no-service" not in OS.get_cmdline_user_args() or AudioServer.get_driver_name() != "Dummy":
		printerr("Run with --audio-driver Dummy and --no-service.")
		quit(2)
		return
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL ", label)


func _run() -> void:
	_check_ring()
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	if not game._ready_for_play:
		quit(2)
		return
	camera = game.player.camera
	slides = game.slides
	await physics_frame
	await physics_frame
	var board: MeshInstance3D = slides.get_node("board_slide")
	var laptop: MeshInstance3D = slides.get_node("laptop_slide")
	var size: Vector2i = slides._current_image.get_size()
	var middle := root.get_visible_rect().get_center()
	_aim(_on_mesh(board, CENTER))
	_check(_cast(middle, size) == Vector2.INF, "hidden slides cannot be pointed at")
	slides.set_active(true)
	_check(_matches(_cast(middle, size), CENTER), "teacher can point from the entrance")
	_check_presentation(board)
	_check(_cast(Vector2(-1, 0), size) == Vector2.INF, "outside the viewport")
	_check(_cast(Vector2.INF, size) == Vector2.INF, "no pointer position")
	_check(_cast(middle, Vector2i.ZERO) == Vector2.INF, "empty image")
	_aim(_on_mesh(board, CENTER))
	var previous_far := camera.far
	camera.far = 2.0
	_check(_cast(middle, size) == Vector2.INF, "board clipped by camera far plane")
	camera.far = previous_far
	_aim(_on_mesh(board, Vector2(1.05, 0.5)))
	_check(_cast(middle, size) == Vector2.INF, "beside the board")
	_aim(_on_mesh(laptop, CENTER))
	_check(_cast(middle, size) == Vector2.INF, "back of laptop is not a screen")
	_aim(camera.global_position + Vector3.BACK)
	_check(_cast(middle, size) == Vector2.INF, "both displays behind viewer")

	game.player.global_position = Vector3(1.78, 0.01, -0.46)
	await physics_frame
	_check_aspects(board)
	var point := _on_mesh(board, CENTER)
	_aim(point)
	var box: Dictionary = game.world.items["blue_box"]
	var saved: Vector3 = box.node.global_position
	box.node.global_position = camera.global_position.lerp(point, 0.5) - box.body.position
	await physics_frame
	_check(_cast(middle, size) == Vector2.INF, "a real classroom item obstructs the board")
	box.node.global_position = saved
	await physics_frame
	_aim(point)
	_check(_matches(_cast(middle, size), CENTER), "moving the item releases the board")

	game.player.global_position = Vector3(0.94, 0.01, -3.71)
	await physics_frame
	game.player.set_seated(true)
	for frame in 55:
		await physics_frame
	_check(game.player.seated, "actual teacher seat reached")
	_check_aspects(laptop)
	_check_presentation(laptop)
	point = _on_mesh(laptop, CENTER)
	_aim(point)
	_check(_matches(_cast(middle, size), CENTER), "seated camera sees through the laptop's own collision box")
	# A second obstacle between the front of that box and the tilted screen
	# must still count, even if the ray hits the keyboard volume first.
	var blocker := StaticBody3D.new()
	blocker.collision_layer = 4
	var shape := CollisionShape3D.new()
	var cube := BoxShape3D.new()
	cube.size = Vector3.ONE * 0.05
	shape.shape = cube
	blocker.add_child(shape)
	game.world.add_child(blocker)
	blocker.global_position = point.move_toward(camera.global_position, 0.1)
	await physics_frame
	_check(_cast(middle, size) == Vector2.INF, "obstacle inside the laptop bounds")
	blocker.queue_free()
	await physics_frame
	_check(_matches(_cast(middle, size), CENTER), "laptop visible again")
	game._shutdown_voice()
	print("SLIDE_POINTER checks=%d failures=%d" % [checks, failures])
	quit(1 if failures else 0)


func _check_ring() -> void:
	for background: Color in [Color.WHITE, Color.RED, Color.BLACK, Color.TRANSPARENT]:
		var source := Image.create(1441, 811, false, Image.FORMAT_RGBA8)
		source.fill(background)
		var before := source.get_data()
		var marked := POINTER.mark(source, CENTER)
		_check(marked != source and marked.get_size() == source.get_size() and source.get_data() == before,
			"original image untouched")
		_check(marked.get_pixel(720, 405) == source.get_pixel(720, 405)
			and marked.get_pixel(720, 445) == source.get_pixel(720, 445), "empty center and untouched surroundings")
		var colors: Array[Color] = []
		for x in range(720, 760):
			colors.append(marked.get_pixel(x, 405))
		_check(Color("ff3455") in colors and Color("241b33") in colors and Color.WHITE in colors,
			"coral, dark and light outlines on %s" % background)
	var rgb := Image.create(320, 180, false, Image.FORMAT_RGB8)
	rgb.fill(Color.BLACK)
	var before := rgb.get_data()
	for uv: Vector2 in [Vector2.ZERO, Vector2.RIGHT, Vector2.DOWN, Vector2.ONE]:
		var corner := POINTER.mark(rgb, uv)
		var first := Vector2i(uv * Vector2(304, 164))
		_check(corner.get_region(Rect2i(first, Vector2i(16, 16))).get_data().count(0) < 16 * 16 * 3,
			"corner is clipped, not wrapped or mirrored %s" % uv)
	_check(POINTER.mark(rgb, Vector2.INF).get_data() == before and rgb.get_data() == before,
		"a miss cannot modify the image")
	var gray := Image.create(320, 180, false, Image.FORMAT_L8)
	gray.fill(Color.WHITE)
	gray.generate_mipmaps()
	var marked := POINTER.mark(gray, Vector2(0.25, 0.75))
	_check(marked.has_mipmaps() and marked.get_format() == Image.FORMAT_RGBA8
		and gray.get_format() == Image.FORMAT_L8, "colour on a copy of a grayscale image with mipmaps")
	_check(marked.get_pixel(85, 134).r > 0.9 and marked.get_pixel(85, 134).g < 0.5
		and marked.get_pixel(85, 45) == Color.WHITE, "image Y increases towards the bottom")


func _check_aspects(screen: MeshInstance3D) -> void:
	_aim(_on_mesh(screen, CENTER))
	for size: Vector2i in [Vector2i(960, 540), Vector2i(640, 480), Vector2i(450, 800), Vector2i(900, 220)]:
		var image := Image.create(size.x, size.y, false, Image.FORMAT_RGB8)
		slides.broadcast(ImageTexture.create_from_image(image))
		for uv: Vector2 in [CENTER, Vector2(0.17, 0.23), Vector2(0.85, 0.76), Vector2.ZERO, Vector2.ONE]:
			var pixel := camera.unproject_position(_on_mesh(screen, uv))
			var result := _cast(pixel, size)
			_check(_matches(result, uv), "%s %s expected %s, got %s" % [screen.name, size, uv, result])
		if size.x * 9 != size.y * 16:
			var margin := Vector2(-0.06, 0.5) if size.x * 9 < size.y * 16 else Vector2(0.5, -0.06)
			for uv: Vector2 in [margin, Vector2.ONE - margin]:
				var pixel := camera.unproject_position(_on_mesh(screen, uv))
				_check(_cast(pixel, size) == Vector2.INF, "%s %s blank margin %s" % [screen.name, size, uv])
	slides.broadcast(null)


func _check_presentation(screen: MeshInstance3D) -> void:
	var original: PackedByteArray = slides._current_image.get_data()
	var plain: String = slides.image_base64()
	var lens := Vector2(394.0 / 960.0, 119.0 / 540.0)
	_aim(_on_mesh(screen, lens))
	_check(slides.point_from_camera(camera) and slides.pointer_visible() and _matches(slides._pointer, lens),
		"%s marks the same sensor on the diagram" % screen.name)
	_check(slides.image_base64() != plain and slides._current_image.get_data() == original,
		"analysis gets the pointer on a copy")
	slides.point_at(Vector2.INF)
	_check(not slides.pointer_visible() and slides.image_base64() == plain, "clear restores the original diagram")


# Use the vertices actually drawn by slides._quad as independent ground truth.
func _on_mesh(screen: MeshInstance3D, uv: Vector2) -> Vector3:
	var points: PackedVector3Array = screen.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var top := points[4].lerp(points[1], uv.x)
	var bottom := points[0].lerp(points[2], uv.x)
	return screen.to_global(top.lerp(bottom, uv.y))


func _cast(pixel: Vector2, size: Vector2i) -> Vector2:
	return POINTER.hit(camera, pixel, slides._surfaces, size)


func _matches(actual: Vector2, expected: Vector2) -> bool:
	return actual.is_finite() and actual.distance_to(expected) < 0.00005


func _aim(point: Vector3) -> void:
	var direction := camera.global_position.direction_to(point)
	game.player.rotation.y = atan2(-direction.x, -direction.z)
	camera.rotation.x = asin(direction.y)
