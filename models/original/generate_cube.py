import bpy
import math
import os
from mathutils import Vector
from pathlib import Path

import argparse
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from model_utils import output_directory, prepare_portable_save

WORK = str(output_directory())
OUT = WORK
os.makedirs(WORK, exist_ok=True)
os.makedirs(OUT, exist_ok=True)

# These dimensions are in metres. The tiny intersection between each tile and
# its body prevents visible cracks; the full outside extent is exactly 66 mm.
PITCH = 0.0219
BODY = 0.0210
TILE = 0.0191
TILE_THICKNESS = 0.0007
TILE_OVERLAP = 0.0001

bpy.ops.object.select_all(action='SELECT')
bpy.ops.object.delete(use_global=False)
bpy.context.scene.unit_settings.system = 'METRIC'
bpy.context.preferences.filepaths.save_version = 0

def lin(c):
    c /= 255.0
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4

def material(name, rgb, roughness):
    result = bpy.data.materials.new(name)
    result.use_nodes = True
    color = (*map(lin, rgb), 1.0)
    result.diffuse_color = color
    shader = result.node_tree.nodes.get('Principled BSDF')
    shader.inputs['Base Color'].default_value = color
    shader.inputs['Roughness'].default_value = roughness
    return result

graphite = material('Plastic_Graphite', (27, 30, 34), .57)
face_specs = [
    ('White',  'Top',    (0, 0, 1),  (239, 239, 232)),
    ('Yellow', 'Bottom', (0, 0, -1), (250, 208, 43)),
    ('Red',    'Front',  (0, -1, 0), (201, 46, 50)),
    ('Orange', 'Back',   (0, 1, 0),  (239, 119, 40)),
    ('Blue',   'Right',  (1, 0, 0),  (38, 101, 193)),
    ('Green',  'Left',   (-1, 0, 0), (38, 157, 85)),
]
materials = {name: material('Tile_' + name, rgb, .43)
             for name, _, _, rgb in face_specs}

# Bevel a single body and share its mesh across all 26 independently
# transformable objects. This retains a compact game asset.
bpy.ops.mesh.primitive_cube_add(size=BODY)
template = bpy.context.object
template.name = '_BodyTemplate'
bevel = template.modifiers.new('Rounded plastic', 'BEVEL')
bevel.width = 0.00155
bevel.segments = 3
bevel.affect = 'EDGES'
bpy.ops.object.modifier_apply(modifier=bevel.name)
for poly in template.data.polygons:
    poly.use_smooth = True
weighted = template.modifiers.new('Weighted corner normals', 'WEIGHTED_NORMAL')
weighted.keep_sharp = True
bpy.ops.object.modifier_apply(modifier=weighted.name)
template.data.name = 'Cubie_Graphite_Rounded'
template.data.materials.append(graphite)
body_mesh = template.data

def rounded_tile_mesh():
    # Four rings produce a gently rounded lip while allowing the corners to be
    # much rounder in plan than the thin depth of the tile would normally allow.
    half = TILE / 2
    corner = .00135
    lip = .00012
    depth = TILE_THICKNESS / 2
    rings = [(-depth, lip), (-depth + lip, 0),
             (depth - lip, 0), (depth, lip)]
    vertices = []
    centres = ((half-corner, half-corner, 0),
               (-half+corner, half-corner, 90),
               (-half+corner, -half+corner, 180),
               (half-corner, -half+corner, 270))
    corner_steps = 4
    for z, inset in rings:
        radius = corner - inset
        for cx, cy, angle in centres:
            for step in range(corner_steps + 1):
                a = math.radians(angle + 90 * step / corner_steps)
                vertices.append((cx + radius * math.cos(a),
                                 cy + radius * math.sin(a), z))
    n = 4 * (corner_steps + 1)
    faces = [tuple(reversed(range(n)))]
    for ring in range(len(rings)-1):
        for i in range(n):
            j = (i + 1) % n
            faces.append((ring*n+i, ring*n+j, (ring+1)*n+j, (ring+1)*n+i))
    faces.append(tuple((len(rings)-1)*n+i for i in range(n)))
    mesh = bpy.data.meshes.new('Tile_Rounded_White')
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    # Flat tile fronts and softly shaded narrow side/lip surfaces.
    for poly in mesh.polygons[1:-1]:
        poly.use_smooth = True
    return mesh

tile_base = rounded_tile_mesh()
tile_meshes = {}
for index, (name, _, _, _) in enumerate(face_specs):
    mesh = tile_base if index == 0 else tile_base.copy()
    mesh.name = 'Tile_Rounded_' + name
    mesh.materials.clear()
    mesh.materials.append(materials[name])
    tile_meshes[name] = mesh

root = bpy.data.objects.new('LeoCube', None)
bpy.context.collection.objects.link(root)
root.empty_display_type = 'PLAIN_AXES'
root.empty_display_size = 0.008
root['description'] = '26 cubies with attached face tiles; dimensions 0.066 m; Z up.'
root['dimensions_m'] = 0.066

axis_name = {-1: 'Neg', 0: 'Mid', 1: 'Pos'}
cube_count = 0
tile_count = 0
for x in (-1, 0, 1):
    for y in (-1, 0, 1):
        for z in (-1, 0, 1):
            if (x, y, z) == (0, 0, 0):
                continue
            suffix = 'X%s_Y%s_Z%s' % (axis_name[x], axis_name[y], axis_name[z])
            obj = bpy.data.objects.new('Cubie_' + suffix, body_mesh)
            bpy.context.collection.objects.link(obj)
            obj.parent = root
            obj.location = (x*PITCH, y*PITCH, z*PITCH)
            obj['grid'] = (x, y, z)
            cube_count += 1
            for color, face, normal, _ in face_specs:
                nx, ny, nz = normal
                if nx*x + ny*y + nz*z != 1:
                    continue
                tile = bpy.data.objects.new('Tile_%s_%s__%s' % (color, face, suffix), tile_meshes[color])
                bpy.context.collection.objects.link(tile)
                tile.parent = obj
                direction = Vector(normal)
                tile.location = direction * (BODY/2 - TILE_OVERLAP + TILE_THICKNESS/2)
                tile.rotation_mode = 'QUATERNION'
                tile.rotation_quaternion = Vector((0, 0, 1)).rotation_difference(direction)
                tile_count += 1

bpy.data.objects.remove(template, do_unlink=True)
assert cube_count == 26 and tile_count == 54, (cube_count, tile_count)
bpy.ops.object.select_all(action='DESELECT')
root.select_set(True)
for child in root.children_recursive:
    child.select_set(True)
bpy.context.view_layer.objects.active = root

blend = os.path.join(WORK, 'Cube.generated.blend')
glb = os.path.join(OUT, 'cube.generated.glb')
prepare_portable_save()
bpy.ops.wm.save_as_mainfile(filepath=blend)
print('MODEL_SAVED', blend, 'cubies', cube_count, 'tiles', tile_count, flush=True)

bpy.ops.export_scene.gltf(filepath=glb, export_format='GLB', use_selection=True,
                          export_yup=True, export_animations=False,
                          export_cameras=False, export_lights=False)
print('GLB_SAVED', glb, flush=True)
