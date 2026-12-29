extends Node3D

# An original front elevation of the two-wheel rover, shared by both displays.
# It remains behind the opaque backing that slides.gd shows during a lesson.
const PRINT := """
<svg xmlns="http://www.w3.org/2000/svg" width="1440" height="810" viewBox="0 0 960 540">
  <defs>
    <linearGradient id="glass" x1="0%" y1="0%" x2="95%" y2="100%">
      <stop offset="0" stop-color="#285766"/><stop offset="1" stop-color="#102c3c"/>
    </linearGradient>
  </defs>
  <rect width="960" height="540" fill="url(#glass)"/>
  <g stroke="#83cfcb" stroke-width="1" opacity=".12"><path d="__GRID__"/></g>
  <g fill="none" stroke="#69adb3" stroke-width="3" stroke-linecap="round" stroke-linejoin="round">
    <path d="M56 98V55h43m762 0h43v43m0 344v43h-43M99 485H56v-43"/>
    <path d="M385 83h190M385 73v20m190-20v20M278 452h404M278 442v20m404-20v20"/>
    <path d="M195 198h43l57 85M766 332h-40l-61-65" stroke="#9cd8d0" stroke-width="4"/>
    <path d="M254 428h452" opacity=".65"/>
  </g>
  <!-- Rubber wheel and six-spoke hub, isolated from the front elevation. -->
  <g transform="translate(143,198)" fill="none" stroke="#9cd8d0" stroke-width="5">
    <circle r="53"/><circle r="38"/><circle r="11" stroke="#ffc75a"/>
    <path d="M0-11v-27M0 11v27M10-5l23-14M-10 5l-23 14M10 5l23 14M-10-5l-23-14"/>
  </g>
  <g transform="translate(817,332)" fill="none" stroke="#9cd8d0" stroke-width="5" stroke-linecap="round">
    <rect x="-51" y="-40" width="102" height="80" rx="8"/>
    <rect x="-17" y="-17" width="34" height="34" rx="4" stroke="#ffc75a"/>
    <path d="M-39-22h14l6 6M-39 17h8l6-6h8M17-10h18M18 9l8 9h11M-8-17v-10M7 17v10"/>
  </g>
  <g transform="translate(480,0)" stroke="#102c3c" stroke-linejoin="round">
    <rect x="-61" y="215" width="122" height="63" rx="20" fill="#abcacb" stroke-width="8"/>
    <rect x="-73" y="241" width="146" height="22" rx="8" fill="#ff9d27" stroke-width="7"/>
    <rect x="-144" y="260" width="288" height="123" rx="34" fill="#0c6872" stroke-width="9"/>
    <rect x="-144" y="259" width="288" height="59" rx="22" fill="#ffad2d" stroke-width="6"/>
    <rect x="-144" y="257" width="288" height="37" rx="15" fill="#fff5de" stroke-width="6"/>
    <path d="M-96 343h192M-65 358h130" fill="none" stroke="#54b0ae" stroke-width="7" stroke-linecap="round"/>
    __WHEELS__
    <rect x="-140" y="114" width="280" height="130" rx="57" fill="#fcb338" stroke-width="9"/>
    <rect x="-128" y="126" width="256" height="107" rx="51" fill="#133b48" stroke-width="3"/>
    __LENSES__
    <path d="M-15 204q15 18 30 0" fill="none" stroke="#fff9df" stroke-width="7" stroke-linecap="round"/>
  </g>
  <g fill="#ffd265"><circle cx="294" cy="282" r="6"/><circle cx="665" cy="267" r="6"/></g>
</svg>
"""

const WHEEL := """
  <g transform="translate(__X__,0)">
    <rect x="-33" y="241" width="66" height="184" rx="18" fill="#122d39" stroke="#8ac4c3" stroke-width="4"/>
    <g fill="none" stroke="#44707a" stroke-width="8" stroke-linecap="round">
      <path d="M-20 262l20 7 20-7M-20 289l20 7 20-7M-20 316l20 7 20-7M-20 343l20 7 20-7M-20 370l20 7 20-7M-20 397l20 7 20-7"/>
    </g>
  </g>
"""

const LENS := """
  <g transform="translate(__X__,178)" stroke="none">
    <circle r="54" fill="#ff9b23"/><circle r="47" fill="#fff8e4"/>
    <circle r="37" fill="#35babc"/><circle r="30" fill="#092333"/>
    <circle cx="-10" cy="-12" r="10" fill="#ffffff"/><circle cx="11" cy="9" r="4" fill="#88e9df"/>
  </g>
"""


func build(screens: Dictionary) -> void:
	name = "StandbyIllustration"
	var grid := ""
	for x in range(0, 960, 42):
		grid += "M%d 0v540" % x
	for y in range(0, 540, 42):
		grid += "M0 %dh960" % y
	var svg := PRINT.replace("__GRID__", grid)
	svg = svg.replace("__WHEELS__", WHEEL.replace("__X__", "-179") + WHEEL.replace("__X__", "179"))
	svg = svg.replace("__LENSES__", LENS.replace("__X__", "-65") + LENS.replace("__X__", "65"))
	var image := Image.new()
	if image.load_svg_from_string(svg) != OK:
		push_warning("Could not draw the classroom standby illustration.")
		return
	image.generate_mipmaps()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_texture = ImageTexture.create_from_image(image)
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	for id: String in ["board", "laptop"]:
		var corners: Variant = screens.get(id, [])
		if corners is Dictionary:
			corners = corners.get("vertices", [])
		if not corners is Array and not corners is PackedVector3Array:
			continue
		if corners.size() != 4:
			continue
		var bottom_left := _point(corners[0])
		var across := _point(corners[1]) - bottom_left
		var up := _point(corners[3]) - bottom_left
		var front := across.cross(up).normalized()
		if not front.is_finite() or front.is_zero_approx():
			continue
		var surface := QuadMesh.new()
		surface.size = Vector2(across.length(), up.length()) * 0.996
		var display := MeshInstance3D.new()
		display.name = id
		display.mesh = surface
		display.material_override = material
		display.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		display.basis = Basis(across.normalized(), up.normalized(), front)
		display.position = bottom_left + (across + up) * 0.5 - front * 0.003
		add_child(display)


func _point(coords: Variant) -> Vector3:
	if coords is Vector3:
		return coords
	if coords is Array and coords.size() == 3:
		return Vector3(coords[0], coords[1], coords[2])
	return Vector3.INF
