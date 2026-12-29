extends RefCounted

## Drawings are authored in the same 640×360 space as the live map.
## No font dependencies or answer text on the pupils' screens.
const PAPER := """
<svg xmlns="http://www.w3.org/2000/svg" width="640" height="360" viewBox="0 0 640 360">
  <defs>
    <linearGradient id="glass" x2="95%" y2="100%">
      <stop stop-color="#23576a"/><stop offset="1" stop-color="#102f40"/>
    </linearGradient>
  </defs>
  <rect width="640" height="360" fill="url(#glass)"/>
  <path d="__GRID__" stroke="#90d5d1" stroke-width="1.5" opacity=".14"/>
"""

const RULER := """
  <g stroke="#87c7c4" stroke-width="4" fill="none" stroke-linecap="round">
    <path d="M29 70V31h37m508 0h37v39m0 220v39h-37m-508 0H29v-39"/>
    <path d="M82 309h240m-240-9v18m240-18v18M413 70h139m-139-9v18m139-18v18" opacity=".8"/>
  </g>
"""

const WHEEL := """
  <g transform="translate(201,165)" fill="none" stroke-linejoin="round">
    <circle r="115" fill="#112d3b" stroke="#81c6c7" stroke-width="5"/>
    <circle r="99" stroke="#447281" stroke-width="15" stroke-dasharray="11 8"/>
    <circle r="78" fill="#193e4d" stroke="#ffb641" stroke-width="11"/>
    <path d="M0-74V74M64-37L-64 37M64 37L-64-37" stroke="#ffb641" stroke-width="14"/>
    <circle r="26" fill="#ffb641"/><circle r="13" fill="#142f3e" stroke="#ffe8a6" stroke-width="5"/>
    <path d="M-138 0h57M81 0h57M0-145v63M0 81v49" stroke="#96dace" stroke-width="3"/>
  </g>
  <g fill="none" stroke-linejoin="round">
    <path d="M300 112h66l39 39h48" stroke="#81c6c7" stroke-width="4"/>
    <circle cx="300" cy="112" r="7" fill="#ffcb64"/>
    <rect x="441" y="95" width="87" height="192" rx="20" fill="#132f40" stroke="#92ceca" stroke-width="5"/>
    <path d="M417 181h24v30h-24zm111 0h43v30h-43z" fill="#ffbc47"/>
    <path d="M456 115l28 12 28-12m-56 29l28 12 28-12m-56 29l28 12 28-12m-56 29l28 12 28-12m-56 29l28 12 28-12m-56 29l28 12 28-12" stroke="#52949b" stroke-width="9"/>
  </g>
"""

const CIRCUIT := """
  <g fill="none" stroke-linejoin="round">
    <rect x="57" y="61" width="306" height="221" rx="20" fill="#147477" stroke="#9cdcca" stroke-width="5"/>
    <path d="M104 149h39l26 26m-29 63v-32h42m105 32v-39h-68m66-95v34h-57m-110-31h43l20 20v17M225 165h48l16-16h38" stroke="#81cdb9" stroke-width="5"/>
    <path d="M96 85h229m-229 173h229" stroke="#112f3e" stroke-width="23"/>
    <path d="M102 85h220m-220 173h220" stroke="#ffcf68" stroke-width="10" stroke-dasharray="10 10"/>
    <path d="M167 144v-15m19 15v-15m19 15v-15m19 15v-15m-57 67v15m19-15v15m19-15v15m19-15v15" stroke="#fbdf98" stroke-width="9"/>
    <rect x="154" y="138" width="85" height="63" rx="7" fill="#102c3c" stroke="#a9d8ca" stroke-width="4"/>
    <circle cx="171" cy="156" r="6" fill="#ffcc58"/>
    <rect x="44" y="137" width="60" height="62" rx="7" fill="#c1dfd7" stroke="#163648" stroke-width="5"/>
    <path d="M51 148h32v39H51" stroke="#527b83" stroke-width="6"/>
    <circle cx="326" cy="150" r="13" stroke="#bbf5c0" stroke-width="6" fill="#62df96"/>
    <circle cx="326" cy="201" r="13" stroke="#ffdc8c" stroke-width="6" fill="#f69732"/>
    <path d="M364 132h29l25-25h42" stroke="#98dcd0" stroke-width="5"/>
    <path d="M420 146v94m24-94v94m24-94v94m24-94v94m24-94v94m24-94v94" stroke="#49808c" stroke-width="2"/>
    <path d="M396 215h29v-62h52v62h52v-62h50" stroke="#ffbc49" stroke-width="8"/>
    <path d="M396 258h187" stroke="#97ccc5" stroke-width="4"/>
  </g>
"""

const MOTOR := """
  <g stroke-linejoin="round" fill="none">
    <path d="M304 144c82 0 44-50 123-28s87-23 119 23" stroke="#ff8c65" stroke-width="9"/>
    <path d="M304 207c51 1 43 58 99 55s22-47 60-47" stroke="#93dccc" stroke-width="9"/>
    <rect x="55" y="152" width="74" height="43" rx="7" fill="#bbd9d2" stroke="#467883" stroke-width="4"/>
    <rect x="105" y="106" width="201" height="134" rx="18" fill="#ffb443" stroke="#ffe0a2" stroke-width="5"/>
    <rect x="213" y="100" width="95" height="146" rx="14" fill="#b5d6d4" stroke="#d7f0e2" stroke-width="5"/>
    <rect x="288" y="100" width="28" height="146" rx="10" fill="#377789"/>
    <path d="M236 132h29m-29 21h29m-29 41h29m-29 21h29" stroke="#316176" stroke-width="9"/>
    <path d="M133 133h48v81h-48z" fill="#dc8732"/>
    <circle cx="156" cy="174" r="17" stroke="#fff1c1" stroke-width="7"/>
    <rect x="416" y="142" width="161" height="72" rx="12" fill="#ffa72b" stroke="#fff2c0" stroke-width="5"/>
    <rect x="417" y="143" width="53" height="70" rx="8" fill="#112f3b"/>
    <path d="M579 164h11v28h-11" fill="#d2ded2"/>
    <path d="M430 178h25m72 0h31m-15-16v32" stroke="#fff9cd" stroke-width="7"/>
  </g>
"""

const HEADER := """
  <path d="M0 0h640v72H0z" fill="#0c2737"/>
  <path d="M0 72h640" stroke="#437982" stroke-width="3"/>
  <g transform="translate(64,37)" fill="none" stroke="#a5deda" stroke-width="5">
    <rect x="-32" y="-16" width="64" height="34" rx="13"/>
    <path d="M-41-6V8M41-6V8M0-16v-8"/>
    <path d="M-11-5V6M11-5V6" stroke="#ffce6d" stroke-linecap="round" stroke-width="7"/>
  </g>
  <rect x="532" y="21" width="62" height="30" rx="6" fill="none" stroke="#bce0d4" stroke-width="5"/>
  <path d="M602 29v14" stroke="#bce0d4" stroke-width="6"/>
"""

const TRACK := """
  <g fill="none" stroke-linecap="round">
    <path d="M125 218H515M320 127V306" stroke="#7ab5b6" stroke-width="48"/>
    <path d="M125 218H515M320 127V306" stroke="#102a39" stroke-width="40"/>
    <path d="M125 218H515M320 127V306" stroke="#789d9c" stroke-width="6" stroke-dasharray="10 14"/>
    <path d="M320 306V218__TURN__" stroke="#ffdf91" stroke-width="10"/>
  </g>
  <g stroke="#143544" stroke-width="8">
    <circle cx="125" cy="218" r="42" fill="#ed604c"/>
    <circle cx="320" cy="127" r="42" fill="#328feb"/>
    <circle cx="515" cy="218" r="42" fill="#f7ad28"/>
  </g>
  <path d="M125 199l17 30h-34zM501 204h28v28h-28z" stroke="#fff8df" stroke-width="6" fill="none" stroke-linejoin="round"/>
  <circle cx="320" cy="127" r="15" stroke="#fff8df" stroke-width="6" fill="none"/>
"""

const ARROW := """
<svg xmlns="http://www.w3.org/2000/svg" width="112" height="112" viewBox="-28 -28 56 56">
  <circle r="25" fill="#103344" stroke="#82f5bc" stroke-width="5"/>
  <path d="M0-17L15 13 0 8-15 13Z" fill="#e1fff0" stroke="#e1fff0" stroke-linejoin="round" stroke-width="2"/>
</svg>
"""

const CHASSIS := """
  <g stroke-width="5" stroke-linecap="round" fill="none">
    <path d="M112 237h416" stroke="#86c8c0" stroke-dasharray="8 12"/>
    <path d="M274 140h92v49h-92z" fill="#6ba2ac" stroke="#142e3d"/>
    <rect x="199" y="173" width="242" height="97" rx="21" fill="#167076" stroke="#79c5bb"/>
    <rect x="199" y="173" width="242" height="39" rx="16" fill="#fff5da" stroke="#f3b041" stroke-width="8"/>
    <path d="M273 237h94m-73 14h52" stroke="#76bdbf"/>
  </g>
"""

const TIRE := """
    <rect x="-36" y="-70" width="72" height="140" rx="16" fill="#0f2d3f"/>
    <path d="M-20-45L0-35 20-45M-20-16L0-6 20-16M-20 13L0 23 20 13M-20 42L0 52 20 42" stroke-width="8"/>
"""
const SENSOR := """
    <rect x="-78" y="-35" width="156" height="70" rx="31" fill="#102a3b"/>
    <circle cx="-37" r="22"/><circle cx="37" r="22"/>
    <circle cx="-42" cy="-4" r="4"/><circle cx="32" cy="-4" r="4"/>
"""
const BATTERY := """
    <rect x="-67" y="-23" width="131" height="46" rx="9" fill="#143445"/>
    <path d="M67-7h7V7h-7M-48 0h16M26 0h19M35-9V9M-14-20v40"/>
"""

const NAME := {
	"leo": "M111 22v44h31m47-44h-29v44h29m-29-23h24M227 21a19 19 0 0 0-19 19v8a19 19 0 0 0 38 0v-8a19 19 0 0 0-19-19Z",
	"max": "M100 66V22l20 29 20-29v44m17 0 19-44 19 44m-30-13h22m24-31 34 44m0-44-34 44"
}
const PAD := """
  <path d="M21 58l6-25q2-9 12-9h24q10 0 12 9l6 25c1 8-6 10-12 5l-9-10H42l-9 10q-12 8-12-5Z"/>
  <path d="M33 39h12m-6-6v12m20-3h.1m7-7h.1"/>
"""
const EYE := """
  <path d="M21 44Q50 7 80 44 50 81 21 44Z"/><circle cx="50" cy="44" r="10"/>
"""


static func sheet(art: String) -> String:
	var grid := ""
	for x in range(0, 640, 32):
		grid += "M%d 0v360" % x
	for y in range(0, 360, 32):
		grid += "M0 %dh640" % y
	return PAPER.replace("__GRID__", grid) + art + "</svg>"


static func badge(actor: String, driving: bool) -> String:
	var fill := "#79f2b1" if driving else "#254c60"
	var line := "#0f3743" if driving else "#b1d1d6"
	return """
<svg xmlns="http://www.w3.org/2000/svg" width="560" height="176" viewBox="0 0 280 88">
  <rect width="280" height="88" rx="16" fill="%s"/>
  <g fill="none" stroke="%s" stroke-width="6" stroke-linecap="round" stroke-linejoin="round">
    %s
    <path d="%s" stroke-width="10"/>
  </g>
</svg>""" % [fill, line, PAD if driving else EYE, NAME[actor]]


static func dashboard(run, assembly) -> String:
	var art := HEADER
	var powered: bool = "battery" in assembly.installed if assembly.active else run.battery
	if powered:
		art += '<path d="M541 36h45" stroke="#79f2b1" stroke-width="16" stroke-dasharray="11 6"/>'
	if assembly.active:
		# The pupil sees the front of the chassis, just as on the bench.
		art += CHASSIS
		art += _part(assembly, "right_wheel", TIRE, 132, 232)
		art += _part(assembly, "left_wheel", TIRE, 508, 232)
		art += _part(assembly, "sensor", SENSOR, 320, 127)
		art += _part(assembly, "battery", BATTERY, 320, 311)
	else:
		var turn: String = {"left": "H125", "straight": "V127", "right": "H515"}[run.route]
		art += TRACK.replace("__TURN__", turn)
	return sheet(art)


static func _part(assembly, id: String, outline: String, x: int, y: int) -> String:
	var stroke := "#79f2b1" if id in assembly.installed else "#698d9a"
	var mark := ""
	if id == assembly.pointed:
		var bounds := Vector2i(49, 83) if id.ends_with("wheel") else Vector2i(91, 48)
		if id == "battery":
			bounds = Vector2i(85, 36)
		for edge: int in [-bounds.x, bounds.x]:
			for end: int in [-bounds.y, bounds.y]:
				mark += '<path d="M%d %dh%dM%d %dv%d" stroke="#ffbb40" stroke-width="8"/>' % [
					edge, end, -signi(edge) * 13, edge, end, -signi(end) * 13]
	return '<g transform="translate(%d,%d)" fill="none" stroke="%s" stroke-width="6" stroke-linejoin="round" stroke-linecap="round">%s%s</g>' % [x, y, stroke, outline, mark]
