extends Node3D

# The rear wall's inner face is at Z 5.94. These sit slightly proud of it.
const FRAME_DIMENSIONS := Vector2(1.19, 1.04)
const REAR_WALL_Z := 5.94
const ART_HEIGHT := 2.04
const ART_SPACING := 1.48

const GEAR_ART := """
<svg xmlns="http://www.w3.org/2000/svg" width="384" height="336" viewBox="0 0 192 168">
  <path d="M0 0h192v168H0z" fill="#d5e4d7"/>
  <circle cx="96" cy="83" r="63" fill="none" stroke="#a9c2b9" stroke-width="2.6"/>
  <path d="M96 17v15m0 102v17M28 83h18m101 0h17" fill="none" stroke="#8daea5" stroke-width="2.8" stroke-linecap="round"/>
  <polygon points="134.7,73.1 147.5,75.7 147.5,90.3 134.7,92.9 134.5,93.8 144.2,102.4 136.9,115.1 124.6,111.0 124.0,111.6 128.1,123.9 115.4,131.2 106.8,121.5 105.9,121.7 103.3,134.5 88.7,134.5 86.1,121.7 85.2,121.5 76.6,131.2 63.9,123.9 68.0,111.6 67.4,111.0 55.1,115.1 47.8,102.4 57.5,93.8 57.3,92.9 44.5,90.3 44.5,75.7 57.3,73.1 57.5,72.2 47.8,63.6 55.1,50.9 67.4,55.0 68.0,54.4 63.9,42.1 76.6,34.8 85.2,44.5 86.1,44.3 88.7,31.5 103.3,31.5 105.9,44.3 106.8,44.5 115.4,34.8 128.1,42.1 124.0,54.4 124.6,55.0 136.9,50.9 144.2,63.6 134.5,72.2" fill="#84a99c" stroke="#335858" stroke-width="3.8" stroke-linejoin="round"/>
  <circle cx="96" cy="83" r="32" fill="#d8e6db" stroke="#335858" stroke-width="3.3"/>
  <circle cx="96" cy="83" r="13" fill="#e1ae6e" stroke="#335858" stroke-width="3.6"/>
  <path d="M96 55v13m0 29v14M68 83h13m30 0h13" fill="none" stroke="#6b9187" stroke-width="3.5" stroke-linecap="round"/>
</svg>
"""

const CIRCUIT_ART := """
<svg xmlns="http://www.w3.org/2000/svg" width="384" height="336" viewBox="0 0 192 168">
  <path d="M0 0h192v168H0z" fill="#efe1c7"/>
  <rect x="27" y="33" width="138" height="102" rx="14" fill="#b9c9ae" stroke="#456266" stroke-width="4"/>
  <path d="M46 69h23l14 14m70 20h-21l-14-14M90 64V53h31m-19 51v11H70" fill="none" stroke="#63847d" stroke-width="4.3" stroke-linejoin="round" stroke-linecap="round"/>
  <g fill="#e0ae78" stroke="#547069" stroke-width="2.5">
    <circle cx="46" cy="69" r="5.6"/><circle cx="148" cy="103" r="5.6"/>
    <circle cx="125" cy="53" r="5.6"/><circle cx="67" cy="115" r="5.6"/>
  </g>
  <rect x="78" y="65" width="38" height="38" rx="7" fill="#43686b" stroke="#354d53" stroke-width="3"/>
  <path d="M82 61v-5m10 5v-5m10 5v-5m10 5v-5m-30 51v5m10-5v5m10-5v5m10-5v5m-38-44h-5m5 10h-5m5 10h-5m5 10h-5m51-30h5m-5 10h5m-5 10h5m-5 10h5" fill="none" stroke="#e9eee1" stroke-width="3.1" stroke-linecap="round"/>
  <circle cx="87.5" cy="75" r="3" fill="#d7bb93"/>
  <path d="M42 47h9m88 0h9M42 121h9m88 0h9" fill="none" stroke="#6d8d85" stroke-width="3.8" stroke-linecap="round"/>
</svg>
"""

const ROBOT_ART := """
<svg xmlns="http://www.w3.org/2000/svg" width="384" height="336" viewBox="0 0 192 168">
  <path d="M0 0h192v168H0z" fill="#d8e4e6"/>
  <path d="M27 128h138M38 43h19m79 0h19" fill="none" stroke="#a0b9bf" stroke-width="3" stroke-linecap="round"/>
  <path d="M74 66l8-21h41l11 22z" fill="#85a6a8" stroke="#395B63" stroke-width="3.8" stroke-linejoin="round"/>
  <path d="M63 63h70l18 13-6 28H48l-4-22z" fill="#d7b478" stroke="#395B63" stroke-width="4" stroke-linejoin="round"/>
  <path d="M47 84h98m-84-9h19m31 0h18" fill="none" stroke="#f1dfb8" stroke-width="3.8" stroke-linecap="round"/>
  <circle cx="67" cy="111" r="17" fill="#537683" stroke="#395B63" stroke-width="4"/>
  <circle cx="129" cy="111" r="17" fill="#537683" stroke="#395B63" stroke-width="4"/>
  <circle cx="67" cy="111" r="6.8" fill="#c2d9d7"/>
  <circle cx="129" cy="111" r="6.8" fill="#c2d9d7"/>
  <path d="M92 57v-6m16 6v-6" fill="none" stroke="#e4ede6" stroke-width="3.5" stroke-linecap="round"/>
  <path d="M104 44v-9l10-7" fill="none" stroke="#395B63" stroke-width="3.5" stroke-linecap="round"/>
  <circle cx="116" cy="27" r="4.3" fill="#d7b478" stroke="#395B63" stroke-width="2.8"/>
</svg>
"""


func _ready() -> void:
	name = "RearWallArt"
	var rim := StandardMaterial3D.new()
	rim.albedo_color = Color("987453")
	rim.roughness = 0.79
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color("cda686")
	wood.roughness = 0.73
	# On this wall the teacher sees the negative-X position on the right.
	_add_poster("Gear", ART_SPACING, GEAR_ART, rim, wood)
	_add_poster("Circuit", 0.0, CIRCUIT_ART, rim, wood)
	_add_poster("Rover", -ART_SPACING, ROBOT_ART, rim, wood)


func _add_poster(id: String, x: float, svg: String, rim: Material, wood: Material) -> void:
	var image := Image.new()
	if image.load_svg_from_string(svg) != OK:
		push_warning("Classroom poster failed to load: %s" % id)
		return
	image.generate_mipmaps()
	var frame := Node3D.new()
	frame.name = id
	frame.position = Vector3(x, ART_HEIGHT, REAR_WALL_Z)
	add_child(frame)
	_frame_layer(frame, FRAME_DIMENSIONS, 0.048, -0.024, rim)
	_frame_layer(frame, FRAME_DIMENSIONS - Vector2(0.028, 0.028), 0.018, -0.048, wood)

	var sheet := StandardMaterial3D.new()
	sheet.albedo_texture = ImageTexture.create_from_image(image)
	sheet.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	sheet.roughness = 0.90
	var print_face := QuadMesh.new()
	print_face.size = FRAME_DIMENSIONS - Vector2(0.105, 0.105)
	var visible_print := MeshInstance3D.new()
	visible_print.name = "Print"
	visible_print.mesh = print_face
	visible_print.material_override = sheet
	visible_print.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	frame.add_child(visible_print)
	visible_print.rotation.y = PI
	visible_print.position.z = -0.058


func _frame_layer(parent: Node3D, size: Vector2, thickness: float, depth: float, material: Material) -> void:
	var layer := BoxMesh.new()
	layer.size = Vector3(size.x, size.y, thickness)
	var instance := MeshInstance3D.new()
	instance.mesh = layer
	instance.material_override = material
	parent.add_child(instance)
	instance.position.z = depth
