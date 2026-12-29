import json
import math
import re
import struct
import sys
from array import array
from collections import defaultdict
from pathlib import Path

import bpy
from mathutils import Matrix, Vector

import argparse
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from model_utils import output_directory, prepare_portable_save


ROOT = Path(__file__).resolve().parents[2]
ASSETS = output_directory() / "room"
SOURCE = Path(__file__).resolve().parent / "Classroom.blend"
ASSETS.mkdir(parents=True, exist_ok=True)

bpy.ops.wm.open_mainfile(filepath=str(SOURCE))
scene = bpy.context.scene
scene.frame_set(1)
bpy.context.view_layer.update()
source_objects = list(scene.objects)
teacher_desk_center = Vector((.345, 2.62, 0))
desk_turn = (
    Matrix.Translation(teacher_desk_center)
    @ Matrix.Rotation(math.pi, 4, "Z")
    @ Matrix.Translation(-teacher_desk_center)
)

turned_prefixes = (
    "Teacher chair",
    "Teacher laptop",
    "Teacher's notes",
    "Teacher desk ",
    "Lamp pedestal",
    "Desk lamp ",
    "Green desk lamp shade",
)

def mesh_world(obj):
    matrix = obj.matrix_world.copy()
    if obj.name.startswith(turned_prefixes):
        matrix = desk_turn @ matrix
    if obj.name.startswith(("Lamp pedestal", "Desk lamp ", "Green desk lamp shade")):
        matrix.translation += Vector((0, .54, 0))
    if obj.name.startswith("Teacher's notes"):
        matrix.translation += Vector((1.45, -.464, 0))
    return matrix


def godot(vector):
    return [round(vector[0], 6), round(vector[2], 6), round(-vector[1], 6)]


def extent(points):
    values = list(points)
    if not values:
        raise ValueError("No vertices for bounds")
    return Vector(tuple(min(p[i] for p in values) for i in range(3))), Vector(tuple(max(p[i] for p in values) for i in range(3)))


def bounds(objects):
    return extent(mesh_world(obj) @ Vector(point) for obj in objects for point in obj.bound_box)


def by_prefix(*prefixes):
    return [obj for obj in source_objects if obj.name.startswith(prefixes)]


def dimensions_godot(lo, hi):
    diff = hi - lo
    return [round(diff.x, 6), round(diff.z, 6), round(diff.y, 6)]


def match_numbered_objects(name):
    return sorted(
        [obj for obj in source_objects if re.fullmatch(rf"{re.escape(name)}(?:\.\d+)?", obj.name)],
        key=lambda obj: (obj.location.y, obj.location.x),
    )


screen_sources = {
    "board": bpy.data.objects["Classroom presentation"],
    "laptop": bpy.data.objects["Teacher laptop, presentation feed"],
}
screens = {
    name: [godot(mesh_world(obj) @ vert.co) for vert in obj.data.vertices]
    for name, obj in screen_sources.items()
}

layout = {"colliders": [], "screens": screens, "seat": [], "items": []}
colliders = layout["colliders"]


def solid(identifier, objects, *, floor=None, cap=None, from_boundary=False):
    if not objects:
        raise ValueError(f"No source objects for collider {identifier}")
    lo, hi = bounds(objects)
    if floor is not None:
        lo.z = floor
    if cap is not None:
        hi.z = cap
    if from_boundary:
        lo.y = min(lo.y, -6.0)
    colliders.append({
        "id": identifier,
        "pos": godot((lo + hi) / 2),
        "size": dimensions_godot(lo, hi),
    })


floor_top = max(
    (mesh_world(obj) @ Vector(point)).z
    for obj in by_prefix("Staggered wood floor")
    for point in obj.bound_box
)
solid("floor", by_prefix("Floor substrate"), cap=floor_top)
solid("wall_east", by_prefix("Storage wall"), from_boundary=True)
solid("wall_entry", by_prefix("Entry wall"))
solid("window_sill", by_prefix("Window wall sill"))
solid("window_header", by_prefix("Window wall header"))
solid("ceiling", by_prefix("Ceiling"))

# Physical barriers in the glazing apertures. These have no visible mesh and admit light.
window_sections = [(-5.96, -4.86), (-4.72, -2.91), (-2.77, -.96), (-.82, .99), (1.13, 2.94), (3.08, 4.48)]
for index, (minimum, maximum) in enumerate(window_sections, start=1):
    colliders.append({
        "id": "window" if index == 4 else f"window_{index}",
        "pos": godot(Vector((-4.39, (minimum + maximum) / 2, 1.79))),
        "size": [.24, 1.84, round(maximum - minimum + .15, 6)],
    })
# Godot builds the movable parts and board feed around this shared footprint.
colliders.append({"id": "robot_lab", "pos": [-1.9, .405, 5.2], "size": [1.65, .81, .98]})
for index in range(1, 6):
    solid(f"desk_{index}", by_prefix(f"Robotics bench {index},"), floor=floor_top)
    for result, side in enumerate((-1, 1), start=1):
        solid(f"chair_{index}_{result}", by_prefix(f"Student chair {index}-{side},"), floor=floor_top)

solid("teacher_desk", by_prefix("Teacher's desk"), floor=floor_top)
solid("teacher_chair", by_prefix("Teacher chair,"), floor=floor_top)
solid("laptop", by_prefix("Teacher laptop computer", "Teacher laptop lid", "Teacher laptop hinge"))
solid("board", by_prefix("Presentation screen, wall plate", "Presentation screen, chamfered bezel"))
solid("teacher_lamp", by_prefix("Lamp pedestal", "Desk lamp ", "Green desk lamp shade"))
solid("teacher_book", by_prefix("Teacher desk clothbound notebook", "Teacher desk notebook cover"))
solid("teacher_stack", by_prefix("Teacher desk stack of exercise books"))
solid("teacher_notes", by_prefix("Teacher's notes"))
for index, device in enumerate(match_numbered_objects("Desktop monitor"), start=1):
    solid(f"desktop_monitor_{index}", [device])
for index, device in enumerate(match_numbered_objects("Tablet"), start=1):
    solid(f"tablet_{index}", [device])

solid("equipment_cabinet", by_prefix("Open equipment cabinet frame", "Cabinet upright"), floor=floor_top)
solid("supply_cabinet", by_prefix("Low supply cupboard", "Cupboard sliding door"), floor=floor_top)
solid("printer_stand", by_prefix("Dedicated printer stand side", "Dedicated printer stand top", "Printer stand drawer front"), floor=floor_top)
solid("printer", [obj for obj in bpy.data.objects["Printer"].children_recursive if obj.type in {"MESH", "CURVE"}])
solid("kit_shelf", [obj for obj in bpy.data.objects["Kits"].children_recursive if obj.type in {"MESH", "CURVE"}], floor=floor_top)

teacher_seat = bpy.data.objects["Teacher chair, molded seat"]
seat_center = mesh_world(teacher_seat) @ Vector((0, 0, 0))
seat_center.z = floor_top
layout["seat"] = godot(seat_center)
layout["drop_zones"] = {"teacher_desk": {"pos": [-.37, .804, -2.395], "size": [.55, .45]}}
layout["corners"] = {
    "corner_1": [-3.88, round(floor_top, 6), -3.86],
    "corner_2": [3.53, round(floor_top, 6), 5.55],
}

blue_parts = by_prefix("Blue parts box,")
red_parts = by_prefix("Red parts box,")
# Group the original classroom circuit components by their shared work area.
# This rig was near the far left bench, so move the portable version onto its top.
controller_names = ("Microcontroller ", "USB port", "Pin header", "Pin socket", "Indicator LED")
controller_parts = [
    obj for obj in source_objects
    if obj.name.startswith(controller_names) and abs(obj.location.y - .784) <= .075
]
assert blue_parts and red_parts and len(controller_parts) >= 20


def default_material():
    material = bpy.data.materials.new("Unpainted geometry")
    material.diffuse_color = (.46, .42, .37, 1)
    return material


UNPAINTED = default_material()


class MeshBucket:
    def __init__(self):
        self.vertices = []
        self.normals = []
        self.indices = []
        self.vertex_indices = {}

    def add_vertex(self, position, normal):
        co = tuple(round(axis, 6) for axis in position)
        direction = tuple(round(axis, 6) for axis in normal)
        key = co + direction
        index = self.vertex_indices.get(key)
        if index is None:
            index = len(self.vertices)
            self.vertices.append(co)
            self.normals.append(direction)
            self.vertex_indices[key] = index
        self.indices.append(index)


def batch(objects, label, origin=Vector((0, 0, 0)), separate_exterior=False):
    buckets = defaultdict(MeshBucket)
    seen_triangles = set()
    exterior = set(bpy.data.collections["Exterior"].objects)
    depsgraph = bpy.context.evaluated_depsgraph_get()
    for source in objects:
        evaluation = source.evaluated_get(depsgraph)
        mesh = evaluation.to_mesh()
        if mesh is None:
            continue
        mesh.calc_loop_triangles()
        transform = mesh_world(source)
        basis = transform.to_3x3()
        normal_transform = basis.inverted_safe().transposed()
        flipped = basis.determinant() < 0
        vertices = [transform @ vertex.co - origin for vertex in mesh.vertices]
        material_slots = list(mesh.materials)
        sector = "Exterior" if separate_exterior and source in exterior else label
        for triangle in mesh.loop_triangles:
            indices = list(triangle.vertices)
            loops = list(triangle.loops)
            if flipped:
                indices.reverse()
                loops.reverse()
            triangle_positions = [vertices[index] for index in indices]
            cross = (triangle_positions[1] - triangle_positions[0]).cross(triangle_positions[2] - triangle_positions[0])
            if cross.length_squared < 1e-18:
                continue
            signature = tuple(sorted(tuple(round(co, 6) for co in vec) for vec in triangle_positions))
            if signature in seen_triangles:
                continue
            seen_triangles.add(signature)
            material = material_slots[triangle.material_index] if triangle.material_index < len(material_slots) else UNPAINTED
            bucket = buckets[sector, material or UNPAINTED]
            for position, loop in zip(triangle_positions, loops):
                normal = normal_transform @ mesh.corner_normals[loop].vector
                normal = normal.normalized() if normal.length_squared > 1e-18 else cross.normalized()
                bucket.add_vertex(godot(position), godot(normal))
        evaluation.to_mesh_clear()
    print(f"{label}: {len(objects)} source objects -> {len(buckets)} batches, {sum(len(b.indices) // 3 for b in buckets.values())} triangles", flush=True)
    return buckets


def gltf_material(material):
    shader = None
    if material.node_tree:
        shader = next((node for node in material.node_tree.nodes if node.type == "BSDF_PRINCIPLED"), None)
    if shader:
        base_color = list(shader.inputs["Base Color"].default_value)
        base_color[3] = shader.inputs["Alpha"].default_value
        metallic = shader.inputs["Metallic"].default_value
        roughness = shader.inputs["Roughness"].default_value
        emission_color = list(shader.inputs["Emission Color"].default_value[:3])
        emission_strength = shader.inputs["Emission Strength"].default_value
    else:
        base_color = list(material.diffuse_color)
        metallic = material.metallic
        roughness = material.roughness
        emission_color = [0, 0, 0]
        emission_strength = 0
    result = {
        "name": material.name,
        "pbrMetallicRoughness": {
            "baseColorFactor": base_color,
            "metallicFactor": metallic,
            "roughnessFactor": roughness,
        },
        "emissiveFactor": [min(1.0, channel * emission_strength) for channel in emission_color],
        "doubleSided": not material.use_backface_culling,
    }
    if base_color[3] < .999:
        result["alphaMode"] = "BLEND"
    return result


def glb_write(buckets, destination):
    """Write indexed, material-batched geometry in Godot/glTF axes."""
    payload = bytearray()
    document = {
        "asset": {"version": "2.0", "generator": "Урок с Лео / Blender classroom export"},
        "scene": 0,
        "scenes": [{"nodes": []}],
        "nodes": [],
        "meshes": [],
        "materials": [],
        "accessors": [],
        "bufferViews": [],
        "buffers": [],
    }

    def write_accessor(values, fmt, component, name, target, limits=None):
        data = array(fmt, values).tobytes()
        view = len(document["bufferViews"])
        document["bufferViews"].append({"buffer": 0, "byteOffset": len(payload), "byteLength": len(data), "target": target})
        payload.extend(data)
        while len(payload) % 4:
            payload.append(0)
        accessor = {"bufferView": view, "componentType": component, "count": len(data) // (struct.calcsize(fmt) * (3 if name == "VEC3" else 1)), "type": name}
        if limits is not None:
            accessor["min"], accessor["max"] = limits
        document["accessors"].append(accessor)
        return len(document["accessors"]) - 1

    material_indices = {}
    for (sector, material), bucket in sorted(buckets.items(), key=lambda entry: (entry[0][0], entry[0][1].name)):
        if material not in material_indices:
            material_indices[material] = len(document["materials"])
            document["materials"].append(gltf_material(material))
        limit_min, limit_max = extent(bucket.vertices)
        positions = write_accessor(
            (axis for position in bucket.vertices for axis in position), "f", 5126, "VEC3", 34962,
            (list(limit_min), list(limit_max)),
        )
        normals = write_accessor((axis for normal in bucket.normals for axis in normal), "f", 5126, "VEC3", 34962)
        wide_indices = len(bucket.vertices) > 65536
        indices = write_accessor(bucket.indices, "I" if wide_indices else "H", 5125 if wide_indices else 5123, "SCALAR", 34963)
        name = f"{sector} | {material.name}"
        primitive = {"attributes": {"POSITION": positions, "NORMAL": normals}, "material": material_indices[material], "indices": indices}
        document["nodes"].append({"mesh": len(document["meshes"]), "name": name})
        document["meshes"].append({"name": name, "primitives": [primitive]})
    document["scenes"][0]["nodes"] = list(range(len(document["nodes"])))
    document["buffers"].append({"byteLength": len(payload)})
    metadata = json.dumps(document, ensure_ascii=False, separators=(",", ":"), allow_nan=False).encode("utf-8")
    metadata += b" " * (-len(metadata) % 4)
    header = struct.pack("<4sII", b"glTF", 2, 28 + len(metadata) + len(payload))
    content = header + struct.pack("<I4s", len(metadata), b"JSON") + metadata + struct.pack("<I4s", len(payload), b"BIN\x00") + payload
    temporary = destination.with_suffix(".glb.tmp")
    temporary.write_bytes(content)
    temporary.replace(destination)


def register_item(identifier, filename, objects, where=None):
    bpy.context.view_layer.update()
    depsgraph = bpy.context.evaluated_depsgraph_get()
    points = []
    for obj in objects:
        evaluated = obj.evaluated_get(depsgraph)
        mesh = evaluated.to_mesh()
        transform = mesh_world(obj)
        points.extend(transform @ vert.co for vert in mesh.vertices)
        evaluated.to_mesh_clear()
    lo, hi = extent(points)
    origin = Vector(((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, lo.z))
    layout["items"].append({
        "id": identifier,
        "pos": godot(origin if where is None else Vector(where)),
        "model": filename,
        "size": dimensions_godot(lo, hi),
    })
    return identifier, filename, objects, origin


def assign_mat(obj, name):
    material = bpy.data.materials.get(name)
    if material is None:
        raise KeyError(name)
    obj.data.materials.clear()
    obj.data.materials.append(material)
    return obj


def accessory_box(name, position, size, material, bevel_width=.004):
    bpy.ops.mesh.primitive_cube_add(size=1, location=position)
    obj = bpy.context.object
    obj.name = name
    for vert in obj.data.vertices:
        vert.co.x *= size[0]
        vert.co.y *= size[1]
        vert.co.z *= size[2]
    obj.data.update()
    bevel = obj.modifiers.new("Rounded molded edges", "BEVEL")
    bevel.width = bevel_width
    bevel.segments = 2
    return assign_mat(obj, material)


def accessory_cylinder(name, position, radius, length, material):
    bpy.ops.mesh.primitive_cylinder_add(vertices=24, radius=radius, depth=length, location=position)
    obj = bpy.context.object
    obj.name = name
    obj.rotation_euler.y = math.pi / 2
    bevel = obj.modifiers.new("Rounded radial edges", "BEVEL")
    bevel.width = .002
    bevel.segments = 2
    for polygon in obj.data.polygons:
        polygon.use_smooth = len(polygon.vertices) == 4
    return assign_mat(obj, material)


def make_wheel():
    parts = [accessory_cylinder("Wheel tire", (0, 0, .055), .053, .034, "tire")]
    for x in [-.016, .016]:
        parts.append(accessory_cylinder("Wheel colored hub", (x, 0, .055), .036, .008, "blue"))
        parts.append(accessory_cylinder("Wheel axle insert", (x * 1.30, 0, .055), .012, .008, "steel"))
    for wedge in range(18):
        theta = math.tau * wedge / 18
        tread = accessory_box("Wheel rubber tread", (0, math.cos(theta) * .052, .055 + math.sin(theta) * .052), (.033, .010, .013), "Rubber")
        tread.rotation_euler.x = theta
        parts.append(tread)
    return parts


def make_motor():
    parts = [accessory_box("Motor housing", (0, 0, .042), (.114, .076, .074), "rust")]
    parts.append(accessory_box("Motor end cap", (.052, 0, .042), (.018, .080, .076), "graphite"))
    parts.append(accessory_cylinder("Motor axle", (.081, 0, .043), .009, .039, "steel"))
    parts.append(accessory_box("Motor shaft key", (.090, 0, .043), (.023, .013, .013), "steel"))
    parts.append(accessory_box("Motor attachment foot", (-.014, 0, .008), (.077, .091, .016), "graphite"))
    for y in [-.015, .015]:
        parts.append(accessory_box("Motor terminal", (-.060, y, .039), (.021, .010, .020), "steel"))
    return parts


def wall_piece(name, material, x1, x2, y1, y2, z1, z2):
    location = ((x1 + x2) / 2, (y1 + y2) / 2, (z1 + z2) / 2)
    size = (x2 - x1, y2 - y1, z2 - z1)
    return accessory_box(name, location, size, material, bevel_width=.008)


def doorway():
    threshold = 2.875, 3.905
    top = 2.21
    geography = [
        ("wall_front_left", "chalk wall", -4.44, threshold[0], 4.48, 4.70, 0, 3.12),
        ("wall_front_right", "chalk wall", threshold[1], 4.44, 4.48, 4.70, 0, 3.12),
        ("wall_front_header", "chalk wall", *threshold, 4.48, 4.70, top, 3.12),
        ("door_jamb_left", "oak", threshold[0], 2.975, 4.251, 4.704, 0, top),
        ("door_jamb_right", "oak", 3.805, threshold[1], 4.251, 4.704, 0, top),
        ("door_jamb_header", "oak", *threshold, 4.251, 4.704, 2.158, top),
        ("hall_left", "chalk wall", 2.753, threshold[0], 4.70, 5.615, 0, 3.08),
        ("hall_right", "chalk wall", threshold[1], 4.027, 4.70, 5.615, 0, 3.08),
        ("hall_back", "chalk wall", 2.753, 4.027, 5.615, 5.745, 0, 3.08),
        ("hall_floor", "maple", 2.753, 4.027, 4.55, 5.745, -.11, floor_top),
        ("hall_ceiling", "warm white", 2.753, 4.027, 4.70, 5.745, 3.03, 3.15),
    ]
    manufactured = []
    for identifier, material, x1, x2, y1, y2, z1, z2 in geography:
        piece = wall_piece(identifier, material, x1, x2, y1, y2, z1, z2)
        manufactured.append(piece)
        colliders.append({
            "id": identifier,
            "pos": godot(((x1 + x2) / 2, (y1 + y2) / 2, (z1 + z2) / 2)),
            "size": [round(x2 - x1, 6), round(z2 - z1, 6), round(y2 - y1, 6)],
        })
    for name, material, y1, y2, z1, z2 in [
        ("Lower wall", "sage", 4.446, 4.486, 0, .66),
        ("Dado cap", "trim", 4.4135, 4.4625, .648, .694),
        ("Wall base rail", "oak", 4.3795, 4.4525, 0, .1135),
    ]:
        for x1, x2 in [(-4.27, threshold[0]), (threshold[1], 4.27)]:
            manufactured.append(wall_piece(name, material, x1, x2, y1, y2, z1, z2))
    manufactured.append(wall_piece("Hall wall base rail", "trim", *threshold, 5.58, 5.615, floor_top, .133))
    manufactured.append(wall_piece("Hall light cover", "lamp" if bpy.data.materials.get("lamp") else "Warm diffusion panel", 3.132, 3.653, 5.03, 5.24, 2.987, 3.039))

    leaf = by_prefix(
        "Workshop door", "Door window border", "Blue translucent-look inset",
        "Transom muntin", "Door kick plate", "Door lever",
    )
    lo, hi = bounds(leaf)
    hinge = Vector((2.967, 4.315, floor_top))
    closed_center = (lo + hi) / 2
    solid("door", leaf)
    layout["door"] = {
        "pos": godot(hinge),
        "model": "door.glb",
        "size": dimensions_godot(lo, hi),
        "angle": -95,
        "collider_offset": godot(closed_center - hinge),
    }
    return manufactured, leaf, hinge


def window_sash():
    # Physical glazing on a top pivot. Its lower edge swings inward when open.
    hinge = Vector((-4.309, .085, 1.728))
    x, y = hinge.x, hinge.y
    bottom, top = .984, 1.703
    width, rail = 1.642, .048
    parts = [
        accessory_box("Window sash bottom rail", (x, y, bottom + rail / 2), (.059, width, rail), "trim"),
        accessory_box("Window sash top rail", (x, y, top - rail / 2), (.059, width, rail), "trim"),
    ]
    for sign in (-1, 1):
        segment_y = y + sign * (width - rail) / 2
        parts.append(accessory_box("Window sash stile", (x, segment_y, (bottom + top) / 2), (.059, rail, top - bottom - 2 * rail), "trim"))
        parts.append(accessory_box("Window sash hinge plate", (x + .026, y + sign * .539, top - .015), (.016, .096, .039), "steel"))
    glass_material = bpy.data.materials.new("Clear window glazing")
    glass_material.use_nodes = True
    glass_material.diffuse_color = (.67, .84, .89, .14)
    glass_shader = glass_material.node_tree.nodes.get("Principled BSDF")
    glass_shader.inputs["Base Color"].default_value = (.67, .84, .89, 1)
    glass_shader.inputs["Alpha"].default_value = .14
    glass_shader.inputs["Roughness"].default_value = .29
    parts.append(accessory_box("Window sash glazing", (x - .008, y, (bottom + top) / 2), (.009, width - .075, top - bottom - .075), glass_material.name, bevel_width=.0012))
    parts.append(accessory_box("Window sash latch escutcheon", (x + .037, y, bottom + .042), (.018, .087, .069), "dark teal"))
    parts.append(accessory_box("Window sash latch", (x + .059, y + .021, bottom + .061), (.038, .122, .032), "steel"))
    bpy.context.view_layer.update()
    lo, hi = bounds(parts)
    layout["window"] = {
        "pos": godot(hinge),
        "model": "window.glb",
        "size": dimensions_godot(lo, hi),
        "axis": [0, 0, 1],
        "angle": 24,
        "approach": [-3.78, round(floor_top, 6), -.43],
    }
    return parts, hinge


def assembly_geometry(obj):
    removed_areas = {"Leo", "Teacher at work", "Cameras", "Lighting"}
    removed_details = ("Quiet device display", "Device abridged trace", "Device secondary trace")
    return (
        obj.type in {"MESH", "CURVE", "FONT"}
        and not any(coll.name in removed_areas for coll in obj.users_collection)
        and obj not in excluded
        and not obj.name.startswith(removed_details)
        and not obj.hide_render
    )


doorway_objects, door_parts, door_hinge = doorway()
window_parts, window_hinge = window_sash()
old_back_wall = by_prefix("Teaching wall", "Sage front dado", "High edge of dado", "Wood baseboard on front wall", "Door outer frame", "Door inset frame")
excluded = set(screen_sources.values()) | set(blue_parts) | set(red_parts) | set(controller_parts) | set(old_back_wall) | set(door_parts)
exports = [
    ("door", "door.glb", door_parts, door_hinge),
    ("window", "window.glb", window_parts, window_hinge),
    register_item("blue_box", "blue.glb", blue_parts),
    register_item("red_box", "red.glb", red_parts),
    register_item("wheel", "wheel.glb", make_wheel(), (-1.71, -.774, .78)),
    register_item("motor", "motor.glb", make_motor(), (1.517, -.625, .78)),
    register_item("board_chip", "board.glb", controller_parts, (-2.872, 1.130, .78)),
]
layout["items"].append({
    "id": "cube",
    "pos": godot(Vector((-1.659, -.375, .78))),
    "model": "../cube.glb",
    "size": [.066, .066, .066],
})

assert len({collider["id"] for collider in colliders}) == len(colliders)
assert all(min(collider["size"]) > 0 for collider in colliders)
text = json.dumps(layout, ensure_ascii=False, indent=2, allow_nan=False)
(ASSETS / "layout.json").write_text(text + "\n", encoding="utf-8")
print("Wrote layout with", len(colliders), "colliders and", len(layout["items"]), "objects.", flush=True)


if "--window-only" in sys.argv:
    glb_write(batch(window_parts, "window", origin=window_hinge), ASSETS / "window.glb")
elif "--layout-only" not in sys.argv:
    room_objects = [obj for obj in source_objects if assembly_geometry(obj)] + doorway_objects
    imported = set(bpy.data.objects["Printer"].children_recursive) | set(bpy.data.objects["Kits"].children_recursive)
    for obj in room_objects:
        if obj in imported:
            continue
        for modifier in obj.modifiers:
            if modifier.type == "BEVEL":
                modifier.segments = min(modifier.segments, 1 if modifier.width <= .006 else 2)
    bpy.context.view_layer.update()
    glb_write(batch(room_objects, "Classroom", separate_exterior=True), ASSETS / "classroom.glb")
    for identifier, filename, objects, origin in exports:
        glb_write(batch(objects, identifier, origin=origin), ASSETS / filename)
