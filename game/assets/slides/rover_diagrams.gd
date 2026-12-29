extends RefCounted

# Wordless diagrams. The first two share one front view so that a pupil
# can follow the same parts as the teacher turns the page.
enum { PARTS, WHEELS, MOTION }
const VIEW_BOX := Vector2(960, 540)
const HEAD_Y := [119, 169]

const SHEET := """
<svg xmlns="http://www.w3.org/2000/svg" width="1440" height="810" viewBox="0 0 960 540">
  <defs>
    <linearGradient id="shell" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0" stop-color="#ffffff"/><stop offset="1" stop-color="#dee9e9"/>
    </linearGradient>
    <linearGradient id="body" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0" stop-color="#2795a4"/><stop offset="1" stop-color="#11647a"/>
    </linearGradient>
  </defs>
  <rect width="960" height="540" fill="#fbf8ed"/>
  <g fill="none" stroke="#347577" stroke-width="1.5" opacity=".105">
    <path d="__GRID__"/>
  </g>
  <path d="M37 68V35h33m820 0h33v33M37 472v33h33m820 0h33v-33" stroke="#96b9b6" stroke-width="4" fill="none"/>
  <g stroke="#183848" stroke-width="7" stroke-linejoin="round" stroke-linecap="round">
    __FIGURE__
  </g>
  <g fill="#c6d9d4">
    <circle cx="451" cy="505" r="7"/><circle cx="480" cy="505" r="7"/><circle cx="509" cy="505" r="7"/>
    <circle cx="__DOT__" cy="505" r="10" fill="#117d82"/>
  </g>
</svg>
"""

const LENS := """
  <circle r="56" fill="#ffb24f" stroke="#ef873c" stroke-width="4"/>
  <circle r="48" fill="#fff9e8" stroke="none"/>
  <circle r="36" fill="#102c3e" stroke="#50c5c6" stroke-width="8"/>
  <circle cx="-11" cy="-12" r="10" fill="white" stroke="none"/>
  <circle cx="11" cy="8" r="4" fill="#bdf7f0" stroke="none"/>
"""

const HEAD := """
  <g transform="translate(480,__HEIGHT__)">
    <rect x="-52" y="58" width="104" height="39" rx="14" fill="url(#shell)"/>
    <rect x="-66" y="76" width="132" height="18" rx="9" fill="#ff9740" stroke-width="5"/>
    <rect x="-174" y="-75" width="348" height="150" rx="68" fill="#ffbd58"/>
    <rect x="-162" y="-63" width="324" height="126" rx="57" fill="#183848" stroke="none"/>
    <path d="M-16 29q16 17 32 0" fill="none" stroke="#fff9eb"/>
    <g transform="translate(-86,0)">__LENS__</g>
    <g transform="translate(86,0)">__LENS__</g>
  </g>
"""

const BASE := """
  <ellipse cx="480" cy="444" rx="179" ry="15" fill="#d9e3da" stroke="none"/>
  <rect x="260" y="337" width="440" height="27" rx="7" fill="#bed5d7"/>
  <rect x="324" y="351" width="312" height="70" rx="27" fill="#365564"/>
  <rect x="297" y="276" width="366" height="119" rx="35" fill="url(#body)"/>
  <rect x="297" y="271" width="366" height="72" rx="29" fill="#ffb746"/>
  <rect x="297" y="257" width="366" height="64" rx="26" fill="url(#shell)"/>
  <path d="M330 292h14m272 0h14" stroke="#7d9ca3" stroke-width="9"/>
  <path d="M397 367h166" stroke="#65c7c8" stroke-width="8"/>
  <rect x="401" y="251" width="158" height="27" rx="13" fill="#48636b"/>
"""

const TIRE := """
  <ellipse cy="451" rx="68" ry="11" fill="#d9e3da" stroke="none"/>
  <rect x="-47" y="247" width="95" height="207" rx="32" fill="#243f52"/>
  <path d="M-23 268l27 9 29-9M-23 299l27 9 29-9M-23 330l27 9 29-9M-23 361l27 9 29-9M-23 392l27 9 29-9M-23 423l27 9 29-9"
      fill="none" stroke="#577380" stroke-width="13"/>
  <ellipse cx="-38" cy="350" rx="26" ry="95" fill="#203647" stroke-width="5"/>
  <ellipse cx="-40" cy="350" rx="17" ry="68" fill="#ffb84f" stroke-width="4"/>
  <ellipse cx="-42" cy="350" rx="8" ry="23" fill="url(#shell)" stroke-width="4"/>
"""

const FIT := """
  <path d="M-43 332h39v-23l46 41-46 41v-23h-39z" fill="#ff9344" stroke-width="5"/>
"""

# Side elevation. The lamp sits behind the sensors, just as on the bench.
const PROFILE := """
  <ellipse cx="430" cy="450" rx="240" ry="16" stroke="none" fill="#d6e0d7"/>
  <path d="M86 305h94m-48 38h65m-83 38h62" stroke="#4aa5a7" stroke-width="12"/>
  <path d="M201 165v-38m38 52 20-30m-96 30-20-30" stroke="#17956c" stroke-width="10"/>
  <rect x="159" y="198" width="84" height="53" rx="24" fill="#52e498"/>
  <rect x="291" y="310" width="317" height="85" rx="33" fill="#365564"/>
  <rect x="146" y="255" width="494" height="111" rx="40" fill="url(#body)"/>
  <rect x="146" y="242" width="494" height="58" rx="28" fill="#ffb746"/>
  <rect x="146" y="222" width="494" height="55" rx="23" fill="url(#shell)"/>
  <path d="M181 246h36m347 0h36" stroke="#859da2" stroke-width="8"/>
  <g transform="translate(30,0)">
  <rect x="454" y="156" width="106" height="78" rx="17" fill="url(#shell)"/>
  <rect x="443" y="201" width="127" height="23" rx="11" fill="#ff9546" stroke-width="6"/>
  <rect x="411" y="50" width="220" height="139" rx="54" fill="url(#body)"/>
  <circle cx="457" cy="120" r="25" fill="#ffc76d"/>
  <circle cx="457" cy="120" r="9" fill="#496d78" stroke-width="4"/>
  <rect x="544" y="50" width="105" height="139" rx="52" fill="#ffbd58"/>
  <rect x="554" y="60" width="85" height="119" rx="42" fill="#183848" stroke="none"/>
  <g transform="translate(617,120) scale(.71,.91)">__LENS__</g>
  </g>
  <g transform="translate(365,331)">
    <circle r="117" fill="#253e4e"/>
    <circle r="104" fill="none" stroke="#54717f" stroke-width="13" stroke-dasharray="11 16" stroke-linecap="butt"/>
    <circle r="79" fill="#344e5c" stroke="#ffba59" stroke-width="13"/>
    <path d="M0-78V78M-68-39 68 39M-68 39 68-39" stroke="#ffba59" stroke-width="15"/>
    <circle r="33" fill="url(#shell)" stroke="#ff9442"/>
    <circle r="11" fill="#344e5c" stroke="none"/>
  </g>
  <path d="M285 183q53-38 114-16" stroke="#178283" stroke-width="16" fill="none"/>
  <path d="M394 139l36 45-59 3z" fill="#178283" stroke="none"/>
  <path d="M706 217h93v-47l92 76-92 76v-47h-93z" fill="#ff9344"/>
"""


# Use the centre of the teacher's marker in SVG coordinates, before the
# pointer percentages or the smaller image for analysis are rounded.
static func detail_at(step: int, uv: Vector2) -> String:
	if not uv.is_finite() or uv != uv.clamp(Vector2.ZERO, Vector2.ONE):
		return ""
	var p := uv * VIEW_BOX
	if step == MOTION:
		return _profile_detail(p)
	if step != PARTS and step != WHEELS:
		return ""
	# Both front views are mirrored around x=480. Test the actual silhouettes,
	# keeping the gaps, shadows and the blank corners outside each part.
	p.x = minf(p.x, VIEW_BOX.x - p.x)
	if _inside(p, Rect2(48, 247, 95, 207), 32) or _ellipse(p, Vector2(57, 350), Vector2(26, 95)):
		return "a wheel"
	if step == WHEELS and (Rect2(161, 332, 39, 36).has_point(p)
			or _arrow_tip(p, Vector2(200, 350), 46, 41)):
		return "an arrow"
	var head := p - Vector2(480, HEAD_Y[step])
	if head.distance_to(Vector2(-86, 0)) <= 56:
		return "an eye sensor"
	if _inside(head, Rect2(-174, -75, 348, 150), 68):
		return "the robot's head"
	if _inside(head, Rect2(-52, 58, 104, 39), 14) or _inside(head, Rect2(-66, 76, 132, 18), 9):
		return "the robot's neck"
	if _inside(p, Rect2(297, 257, 366, 64), 26) or _inside(p, Rect2(297, 276, 366, 119), 35) \
			or _inside(p, Rect2(324, 351, 312, 70), 27) or _inside(p, Rect2(401, 251, 158, 27), 13):
		return "the robot's base"
	if _inside(p, Rect2(260, 337, 440, 27), 7):
		return "an axle"
	return ""


static func _profile_detail(p: Vector2) -> String:
	# The wheel covers the lower chassis. The side lens has two nested
	# translations (30 + 617) and different horizontal and vertical scales.
	if p.distance_to(Vector2(365, 331)) <= 117:
		return "a wheel"
	if _ellipse(p, Vector2(647, 120), Vector2(.71, .91) * 56):
		return "an eye sensor"
	if _inside(p, Rect2(441, 50, 220, 139), 54) or _inside(p, Rect2(574, 50, 105, 139), 52):
		return "the robot's head"
	if _inside(p, Rect2(484, 156, 106, 78), 17) or _inside(p, Rect2(473, 201, 127, 23), 11):
		return "the robot's neck"
	if _inside(p, Rect2(146, 222, 494, 55), 23) or _inside(p, Rect2(146, 255, 494, 111), 40) \
			or _inside(p, Rect2(291, 310, 317, 85), 33):
		return "the robot's base"
	if p.y < 219 and _inside(p, Rect2(159, 198, 84, 53), 24):
		return "the green light"
	if Rect2(706, 217, 93, 58).has_point(p) or _arrow_tip(p, Vector2(799, 246), 92, 76):
		return "an arrow"
	if Rect2(277, 139, 154, 53).has_point(p):
		# Quadratic rotation arrow and its triangular tip in PROFILE.
		if Geometry2D.is_point_in_polygon(p, PackedVector2Array([Vector2(394, 139), Vector2(430, 184), Vector2(371, 187)])):
			return "an arrow"
		var last := Vector2(285, 183)
		for i in range(1, 9):
			var t := i / 8.0
			var next := Vector2(285 + 106 * t + 8 * t * t, 183 - 76 * t + 60 * t * t)
			if p.distance_to(Geometry2D.get_closest_point_to_segment(p, last, next)) < 7.5:
				return "an arrow"
			last = next
	return ""


static func _inside(p: Vector2, box: Rect2, radius: float) -> bool:
	var core := box.grow(-radius)
	return p.distance_to(p.clamp(core.position, core.end)) <= radius


static func _ellipse(p: Vector2, center: Vector2, radii: Vector2) -> bool:
	return ((p - center) / radii).length_squared() <= 1.0


static func _arrow_tip(p: Vector2, base: Vector2, width: float, half_height: float) -> bool:
	var delta := p - base
	return delta.x >= 0 and absf(delta.y) <= half_height * (1.0 - delta.x / width)


static func render(step: int) -> Image:
	var grid := ""
	for x in range(32, 960, 64):
		grid += "M%d 0v540" % x
	for y in range(14, 540, 64):
		grid += "M0 %dh960" % y
	var drawing := PROFILE
	if step != MOTION:
		drawing = BASE + HEAD.replace("__HEIGHT__", str(HEAD_Y[step]))
		# Mirror the tires and assembly arrows across the centre line.
		for side in [1, -1]:
			var wheel_x: int = 480 - side * 385
			drawing += '<g transform="translate(%d,0) scale(%d,1)">' % [wheel_x, side] + TIRE + "</g>"
			if step == WHEELS:
				drawing += '<g transform="translate(%d,0) scale(%d,1)">' % [480 - side * 276, side] + FIT + "</g>"
	var svg := SHEET.replace("__GRID__", grid).replace("__DOT__", str(451 + 29 * step))
	svg = svg.replace("__FIGURE__", drawing).replace("__LENS__", LENS)
	var image := Image.new()
	if image.load_svg_from_string(svg) != OK:
		return null
	return image
