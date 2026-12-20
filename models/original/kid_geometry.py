"""Mesh and material helpers for the articulated student models."""

import bpy
from mathutils import Vector


def rename_material(name, colour):
    mat = bpy.data.materials[name]
    mat.diffuse_color = (*colour, 1)
    mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (*colour, 1)
    return mat


def own(obj, name, material):
    obj.name = name
    obj.parent = bpy.data.objects.get("Leo") or bpy.data.objects.get("Max")
    obj.data.materials.append(material)
    return obj


def sphere(name, loc, scale, material, segments=32, rings=20):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=segments, ring_count=rings, location=loc)
    ob = own(bpy.context.object, name, material)
    ob.scale = scale
    for p in ob.data.polygons:
        p.use_smooth = True
    return ob


def capsule(name, a, b, radius, material, extra=.008):
    a, b = Vector(a), Vector(b)
    obj = sphere(name, (a+b)/2, (radius, radius, (b-a).length/2+extra), material)
    obj.rotation_mode = "QUATERNION"
    obj.rotation_quaternion = (b-a).to_track_quat("Z", "Y")
    return obj


def rounded_box(name, loc, size, radius, material):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc)
    obj = own(bpy.context.object, name, material)
    obj.dimensions = size
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    bevel = obj.modifiers.new("Soft edge", "BEVEL")
    bevel.width = radius
    bevel.segments = 3
    obj.modifiers.new("Weighted normals", "WEIGHTED_NORMAL")
    return obj


def remove(name):
    obj = bpy.data.objects.get(name)
    if obj:
        bpy.data.objects.remove(obj, do_unlink=True)


def simple_material(name, colour, roughness=.8):
    existing = bpy.data.materials.get(name)
    if existing is not None:
        return existing
    mat = bpy.data.materials.new(name)
    mat.diffuse_color = (*colour,1)
    mat.use_nodes = True
    shader = mat.node_tree.nodes["Principled BSDF"]
    shader.inputs["Base Color"].default_value = (*colour,1)
    shader.inputs["Roughness"].default_value = roughness
    return mat


def line(name, points, thickness, material):
    curve = bpy.data.curves.new(name, "CURVE")
    curve.dimensions = "3D"
    curve.resolution_u = 16
    curve.bevel_depth = thickness
    curve.bevel_resolution = 3
    spline = curve.splines.new("BEZIER")
    spline.bezier_points.add(len(points)-1)
    for point, co in zip(spline.bezier_points, points):
        point.co = co
        point.handle_left_type = "AUTO"
        point.handle_right_type = "AUTO"
    obj = bpy.data.objects.new(name,curve)
    bpy.context.collection.objects.link(obj)
    return own(obj,name,material)


def remove_prefixes(prefixes):
    for obj in list(bpy.context.scene.objects):
        if any(obj.name.startswith(prefix) for prefix in prefixes):
            bpy.data.objects.remove(obj,do_unlink=True)
