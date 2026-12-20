import bpy
import math
from mathutils import Vector
from pathlib import Path

import argparse
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from model_utils import output_directory, prepare_portable_save

HERE = output_directory()
HERE.mkdir(parents=True, exist_ok=True)
bpy.ops.object.select_all(action='SELECT')
bpy.ops.object.delete(use_global=False)
for datablocks in (bpy.data.meshes, bpy.data.curves, bpy.data.materials, bpy.data.cameras, bpy.data.lights):
    for datablock in list(datablocks):
        if datablock.users == 0:
            datablocks.remove(datablock)

bpy.context.scene.unit_settings.system = 'METRIC'
bpy.context.scene.unit_settings.scale_length = 1.0

def material(name, color, roughness=0.78):
    m = bpy.data.materials.new(name)
    m.diffuse_color = (*color, 1)
    m.use_nodes = True
    bsdf = m.node_tree.nodes.get('Principled BSDF')
    bsdf.inputs['Base Color'].default_value = (*color, 1)
    bsdf.inputs['Roughness'].default_value = roughness
    return m

skin = material('Skin · warm peach', (0.77, 0.48, 0.33))
skin_light = material('Skin · ear inner', (0.69, 0.36, 0.28))
hair = material('Hair · chestnut', (0.18, 0.073, 0.036))
hair_light = material('Hair · warm strands', (0.23, 0.10, 0.052))
hoodie = material('Hoodie · sky blue', (0.20, 0.55, 0.73))
hoodie_light = material('Hoodie · seams', (0.31, 0.66, 0.82))
hoodie_dark = material('Hoodie · rib knit', (0.13, 0.42, 0.61))
cord = material('Hoodie · cotton cords', (0.81, 0.91, 0.90))
pants = material('Trousers · deep navy', (0.055, 0.095, 0.145))
shoe = material('Sneakers · denim', (0.115, 0.21, 0.27))
sole = material('Sneakers · warm ivory', (0.83, 0.81, 0.73))
white = material('Eyes · warm white', (0.96, 0.94, 0.84))
iris = material('Eyes · dark brown', (0.10, 0.055, 0.033), 0.4)
highlight = material('Eyes · catchlight', (1.0, 0.98, 0.90), 0.3)
mouth = material('Smile', (0.26, 0.105, 0.083))
yellow = material('Robot badge · golden yellow', (1.0, 0.69, 0.12))
yellow_dark = material('Robot badge · dark details', (0.15, 0.30, 0.34))

root = bpy.data.objects.new('Leo', None)
bpy.context.collection.objects.link(root)
root.empty_display_type = 'PLAIN_AXES'
root.empty_display_size = 0.16
root['description'] = 'Stylized pupil Leo; forward is -Y, up is +Z, origin is on floor.'
root['nominal_height_m'] = 1.40
root['eye_height_m'] = 1.245

def own(obj, name, mat=None):
    obj.name = name
    obj.parent = root
    if mat:
        obj.data.materials.append(mat)
    return obj

def sphere(name, loc, scale, mat, seg=32, rings=20):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=seg, ring_count=rings, location=loc)
    obj = own(bpy.context.object, name, mat)
    obj.scale = scale
    for polygon in obj.data.polygons:
        polygon.use_smooth = True
    return obj

def rounded_box(name, loc, size, radius, mat, segments=3):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc)
    obj = own(bpy.context.object, name, mat)
    obj.dimensions = size
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    bevel = obj.modifiers.new('Soft edges', 'BEVEL')
    bevel.width = radius
    bevel.segments = segments
    bevel.affect = 'EDGES'
    obj.modifiers.new('Weighted corner normals', 'WEIGHTED_NORMAL')
    return obj

def tube(name, points, radius, mat, resolution=12):
    curve = bpy.data.curves.new(name, 'CURVE')
    curve.dimensions = '3D'
    curve.resolution_u = resolution
    curve.resolution_u = 16
    curve.bevel_depth = radius
    curve.bevel_resolution = 3
    spl = curve.splines.new('BEZIER')
    spl.bezier_points.add(len(points)-1)
    for bp, point in zip(spl.bezier_points, points):
        bp.co = point
        bp.handle_left_type = 'AUTO'
        bp.handle_right_type = 'AUTO'
    obj = bpy.data.objects.new(name, curve)
    bpy.context.collection.objects.link(obj)
    return own(obj, name, mat)

def capsule(name, start, end, radius, mat, extra=0.01):
    a, b = Vector(start), Vector(end)
    mid = (a+b)/2
    length = (b-a).length
    obj = sphere(name, mid, (radius, radius, length/2+extra), mat)
    obj.rotation_mode = 'QUATERNION'
    obj.rotation_quaternion = (b-a).to_track_quat('Z', 'Y')
    return obj

def cylinder_between(name, start, end, radius, mat, verts=24):
    a, b = Vector(start), Vector(end)
    d = b - a
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=radius, depth=d.length, location=(a+b)/2)
    obj = own(bpy.context.object, name, mat)
    obj.rotation_mode = 'QUATERNION'
    obj.rotation_quaternion = d.to_track_quat('Z', 'Y')
    bevel = obj.modifiers.new('Rounded ends', 'BEVEL')
    bevel.width = min(0.006, radius/2)
    bevel.segments = 3
    obj.modifiers.new('Weighted normals', 'WEIGHTED_NORMAL')
    return obj

# Shoes, trousers and a subtle asymmetric stance.
for side, sign in [('L', -1), ('R', 1)]:
    x = sign * 0.089
    offset_y = 0.0 if sign < 0 else 0.013
    rounded_box('Sole.' + side, (x, -0.037+offset_y, 0.034), (0.132, 0.225, 0.068), 0.022, sole)
    rounded_box('Shoe.' + side, (x, -0.035+offset_y, 0.091), (0.125, 0.211, 0.085), 0.035, shoe)
    rounded_box('Toe cap.' + side, (x, -0.119+offset_y, 0.083), (0.126, 0.055, 0.052), 0.021, sole)
    for i, yy in enumerate((-0.075, -0.047, -0.019)):
        tube('Lace %s %d' % (side, i+1), [(x-0.032, yy+offset_y, 0.132), (x, yy+offset_y, 0.137), (x+0.032, yy+offset_y, 0.132)], 0.0024, sole)
    rounded_box('Trouser leg.' + side, (x, 0.004+offset_y, 0.379), (0.135, 0.151, 0.505), 0.035, pants)
    rounded_box('Trouser hem.' + side, (x, 0.003+offset_y, 0.152), (0.138, 0.153, 0.058), 0.014, pants)
rounded_box('Trouser waist', (0, 0.006, 0.607), (0.315, 0.17, 0.16), 0.04, pants)

# Torso: gently tapered from chest to waist, then softened at the silhouette.
levels = [(.641, .162, .102), (.72, .176, .11), (.96, .195, .108), (1.025, .15, .09)]
verts = []
for z, x, y in levels:
    verts += [(-x, -y, z), (x, -y, z), (x, y, z), (-x, y, z)]
faces = [(3,2,1,0)]
for i in range(len(levels)-1):
    b = i*4
    faces += [(b, b+1, b+5, b+4), (b+1,b+2,b+6,b+5), (b+2,b+3,b+7,b+6), (b+3,b,b+4,b+7)]
faces += [(12,13,14,15)]
mesh = bpy.data.meshes.new('Hoodie torso mesh')
mesh.from_pydata(verts, [], faces)
mesh.update()
obj = bpy.data.objects.new('Hoodie torso', mesh)
bpy.context.collection.objects.link(obj)
own(obj, 'Hoodie torso', hoodie)
bevel = obj.modifiers.new('Soft hoodie silhouette', 'BEVEL')
bevel.width = .035
bevel.segments = 4
obj.modifiers.new('Weighted normals', 'WEIGHTED_NORMAL')
rounded_box('Ribbed sweatshirt hem', (0, 0.001, 0.653), (.32, .20, .061), .019, hoodie_dark)

# Sleeves and hands.
for side, sign in [('L', -1), ('R', 1)]:
    shoulder = (sign*.174, .006, .977)
    wrist = (sign*.251, -.025, .718)
    capsule('Relaxed sleeve.'+side, shoulder, wrist, .054, hoodie, .018)
    cylinder_between('Cuff.'+side, (sign*.248, -.024, .727), (sign*.253, -.027, .696), .047, hoodie_dark)
    sphere('Palm.'+side, (sign*.253, -.028, .671), (.041, .031, .052), skin)
    # Together but distinct rounded fingers, not a featureless glove.
    for i, dx in enumerate((-.024, -.008, .008, .024)):
        height = [.031, .037, .038, .032][i]
        x = sign*.253 + dx
        capsule('Finger %d.%s' % (i+1, side), (x, -.032, .646), (x, -.032, .646-height), .0087, skin, .003)
    capsule('Thumb.'+side, (sign*.222, -.049, .68), (sign*.21, -.055, .653), .013, skin, .005)

# Hood sits behind the neck and collar, as folded cloth rather than a second head.
sphere('Folded hood back', (0, .055, 1.025), (.147, .084, .097), hoodie_dark)
cylinder_between('Neck', (0, 0, 1.00), (0, 0, 1.115), .064, skin)
tube('Hood collar', [(-.14,-.066,1.015), (-.09,-.103,1.003), (0,-.116,.982), (.09,-.103,1.003), (.14,-.066,1.015)], .009, hoodie_light)
for side, x in [('L', -.057), ('R', .057)]:
    tube('Hood string.'+side, [(x,-.11,.998), (x,-.113,.961), (x*1.03,-.112,.922)], .0023, cord)
    sphere('String tip.'+side, (x*1.03,-.112,.922), (.0035,.0035,.006), cord, 16, 8)

# Small yellow robot emblem on the chest (no text).
rounded_box('Robot badge head', (0, -.114, .894), (.065, .007, .045), .008, yellow)
cylinder_between('Robot antenna', (0,-.12,.916), (0,-.12,.929), .0021, yellow)
sphere('Robot antenna tip', (0,-.12,.93), (.004,.003,.004), yellow, 16, 8)
for x in (-.014,.014):
    sphere('Robot eye', (x,-.12,.9), (.0035,.002,.0035), yellow_dark, 16, 8)
tube('Robot smile', [(-.012,-.12,.885), (0,-.121,.882), (.012,-.12,.885)], .0016, yellow_dark)

# Head and ears: eyes look towards the player in front (-Y).
sphere('Head', (0, 0, 1.22), (.14, .12, .165), skin, 48, 32)
for side, sign in [('L', -1), ('R', 1)]:
    sphere('Ear.'+side, (sign*.139, .002, 1.217), (.025, .022, .038), skin)
    sphere('Ear inner.'+side, (sign*.155, -.014, 1.217), (.008, .007, .020), skin_light, 24, 16)
    x = sign*.057
    sphere('Eye white.'+side, (x, -.112, 1.246), (.028, .011, .031), white)
    sphere('Iris.'+side, (x, -.123, 1.244), (.013, .007, .019), iris)
    sphere('Eye catchlight.'+side, (x-.004, -.130, 1.252), (.0045, .003, .005), highlight, 20, 12)
    tube('Eyebrow.'+side, [(x-.026,-.105,1.286), (x,-.113,1.292), (x+.025,-.105,1.286)], .0032, hair)
sphere('Nose', (0, -.123, 1.210), (.016, .017, .021), skin, 24, 16)
tube('Gentle smile', [(-.028,-.116,1.183), (0,-.125,1.174), (.028,-.116,1.183)], .0028, mouth)

# Curved hair cap; front hairline rises clear of the eyes, with a fuller back.
seg, rings = 48, 16
verts = [(0, 0, 1.4)]
for j in range(1, rings+1):
    t = j/rings
    for i in range(seg):
        phi = 2*math.pi*i/seg
        front = max(0.0, -math.sin(phi))
        back = max(0.0, math.sin(phi))
        theta_max = 1.53 - .36*front + .30*back
        theta = theta_max*t
        verts.append((.145*math.sin(theta)*math.cos(phi), .123*math.sin(theta)*math.sin(phi), 1.215+.185*math.cos(theta)))
faces = []
for i in range(seg):
    faces.append((0, 1+i, 1+(i+1)%seg))
for j in range(rings-1):
    a = 1+j*seg
    b = a+seg
    for i in range(seg):
        ni = (i+1)%seg
        faces.append((a+i, b+i, b+ni, a+ni))
mesh = bpy.data.meshes.new('Hair cap mesh')
mesh.from_pydata(verts, [], faces)
mesh.update()
obj = bpy.data.objects.new('Chestnut hair cap', mesh)
bpy.context.collection.objects.link(obj)
own(obj, 'Chestnut hair cap', hair)
for p in obj.data.polygons:
    p.use_smooth = True
for i, (x,y,z,sz,rot) in enumerate([
    (-.095,-.079,1.303,.046,-.48),
    (-.057,-.102,1.315,.054,-.35),
    (-.012,-.111,1.323,.053,-.26),
    (.035,-.106,1.320,.050,-.17),
    (.081,-.085,1.306,.044,-.1),
]):
    part = sphere('Hair lock %d' % (i+1), (x,y,z), (.034,.024,sz), hair_light if i in (1,3) else hair)
    part.rotation_euler[1] = rot

# The clean, reusable asset is saved before adding any render-only objects.
for obj in bpy.context.scene.objects:
    obj.select_set(False)
root.select_set(True)
bpy.context.view_layer.objects.active = root
prepare_portable_save()
bpy.ops.wm.save_as_mainfile(filepath=str(HERE/'Leo.generated.blend'))

print("LEO_ASSET", HERE/"Leo.generated.blend")
