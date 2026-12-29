extends RefCounted

# The display quad is two millimetres in front of the screen in slides._quad.
const FRONT_OFFSET := 0.002
const CORAL := Color("ff3455")
const INK := Color("241b33")


static func mark(image: Image, uv: Vector2) -> Image:
	if image == null:
		return null
	var copy: Image = image.duplicate()
	if copy.is_empty() or not uv.is_finite() or uv != uv.clamp(Vector2.ZERO, Vector2.ONE):
		return copy
	if copy.is_compressed() and copy.decompress() != OK:
		return copy
	var mipmaps := copy.has_mipmaps()
	copy.clear_mipmaps()
	if copy.get_format() not in [Image.FORMAT_RGBA8, Image.FORMAT_RGB8]:
		copy.convert(Image.FORMAT_RGBA8)

	# Keep the pointer roughly the same apparent size after fitting the image
	# to the 16:9 board. Only touch the small area surrounding the ring.
	var size := copy.get_size()
	var center := Vector2(size - Vector2i.ONE) * uv
	var unit := maxf(size.x / 1440.0, size.y / 810.0)
	var radius := maxf(4.0, 25.0 * unit)
	var core := maxf(0.9, 3.5 * unit)
	var rim := maxf(0.8, 1.8 * unit)
	var reach := radius + core + 2.0 * rim + 1.0
	for y in range(maxi(0, floori(center.y - reach)), mini(size.y, ceili(center.y + reach))):
		for x in range(maxi(0, floori(center.x - reach)), mini(size.x, ceili(center.x + reach))):
			var d := absf(center.distance_to(Vector2(x, y)) - radius)
			var coverage := clampf(core + 2.0 * rim - d + 0.5, 0.0, 1.0)
			if coverage <= 0.0:
				continue
			var color := INK.lerp(Color.WHITE, clampf(core + rim - d + 0.5, 0.0, 1.0))
			color = color.lerp(CORAL, clampf(core - d + 0.5, 0.0, 1.0))
			color.a = coverage
			copy.set_pixel(x, y, copy.get_pixel(x, y).blend(color))
	if mipmaps:
		copy.generate_mipmaps()
	return copy


static func hit(camera: Camera3D, screen_position: Vector2, surfaces: Array, image_size: Vector2i) -> Vector2:
	if not is_instance_valid(camera) or not camera.is_inside_tree() or image_size.x <= 0 or image_size.y <= 0:
		return Vector2.INF
	if not screen_position.is_finite() or not camera.get_viewport().get_visible_rect().has_point(screen_position):
		return Vector2.INF
	var origin := camera.project_ray_origin(screen_position)
	var ray := camera.project_ray_normal(screen_position)
	var eye := camera.get_camera_transform()
	var aspect := float(image_size.x) / image_size.y
	var best := Vector2.INF
	var closest := INF
	for surface: Dictionary in surfaces:
		var front := surface.get("front") as MeshInstance3D
		if not is_instance_valid(front) or not front.is_visible_in_tree() or front.mesh == null:
			continue
		if not (front.layers & camera.cull_mask) or front.get_world_3d() != camera.get_world_3d():
			continue
		# Local X/Y are fractions across/up the complete panel, even when
		# viewed obliquely or on the tilted, oppositely facing laptop.
		var corners: PackedVector3Array = surface["corners"]
		var normal: Vector3 = surface["normal"]
		var axes := Basis(corners[1] - corners[0], corners[3] - corners[0], normal)
		var panel := Transform3D(axes, corners[0] + normal * FRONT_OFFSET)
		var inverse := (front.global_transform * panel).affine_inverse()
		var local_ray := inverse.basis * ray
		if local_ray.z >= -0.000001:
			continue
		var start := inverse * origin
		var distance := -start.z / local_ray.z
		if distance <= 0.0 or distance >= closest:
			continue
		var point := origin + ray * distance
		var depth := (eye.origin - point).dot(eye.basis.z)
		if depth < camera.near or depth > camera.far:
			continue
		var local := start + local_ray * distance
		var panel_aspect: float = surface["aspect"]
		var fit := Vector2(minf(1.0, aspect / panel_aspect), minf(1.0, panel_aspect / aspect))
		var uv := (Vector2(local.x, 1.0 - local.y) - Vector2(0.5, 0.5)) / fit + Vector2(0.5, 0.5)
		var clamped := uv.clamp(Vector2.ZERO, Vector2.ONE)
		if uv.distance_to(clamped) > 0.00001:
			continue
		if _blocked(camera, origin, point, str(front.name).trim_suffix("_slide")):
			continue
		best = clamped
		closest = distance
	return best


static func _blocked(camera: Camera3D, origin: Vector3, point: Vector3, screen_id: String) -> bool:
	var excluded: Array[RID] = []
	var teacher := camera.get_parent() as CollisionObject3D
	if teacher != null:
		excluded.append(teacher.get_rid())
	var query := PhysicsRayQueryParameters3D.create(origin, point, 1 | 2 | 4, excluded)
	query.collide_with_areas = true
	query.hit_from_inside = true
	var space := camera.get_world_3d().direct_space_state
	var obstruction := space.intersect_ray(query)
	if obstruction.is_empty():
		return false
	# The laptop has a single box around the keyboard AND display. Continue
	# through that specific box only, so another object inside still blocks.
	if str(obstruction.collider.get_meta("id", "")) != screen_id:
		return true
	excluded.append(obstruction.rid)
	query.exclude = excluded
	return not space.intersect_ray(query).is_empty()
