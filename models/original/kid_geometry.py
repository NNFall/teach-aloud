"""Mesh and material helpers for the articulated student models."""

import math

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
    # The spline already defines the contour. Keep trim economical even on glasses.
    curve.resolution_u = 2 if len(points) > 16 else 5
    curve.use_fill_caps = True
    curve.bevel_depth = thickness
    curve.bevel_resolution = 2 if thickness >= .004 else 1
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


def signed_power(value, exponent):
    return math.copysign(abs(value) ** exponent, value)


def mesh_object(name, vertices, faces, material, colors=None):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    if colors is not None:
        set_colors(mesh, colors)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    for face in mesh.polygons:
        face.use_smooth = True
    return own(obj, name, material)


def connect_rings(ring_count, samples, closed=True, reverse=False):
    faces = []
    for row in range(ring_count - 1):
        for i in range(samples if closed else samples - 1):
            a = row * samples + i
            b = row * samples + (i + 1) % samples
            face = (a, b, b + samples, a + samples)
            faces.append(face[::-1] if reverse else face)
    return faces


def gaussian(x, z, center_x, center_z, width, height):
    return math.exp(-((x - center_x) / width) ** 2 - ((z - center_z) / height) ** 2)


def loft_limb(name, start, end, sections, material, exponent=.88):
    # The boundary closest to each joint is deliberately inside the adjacent mesh
    # so the fabric remains closed through the character's bend and reach poses.
    start, end = Vector(start), Vector(end)
    tangent = (end - start).normalized()
    side = tangent.cross(Vector((0, -1, 0))).normalized()
    front = side.cross(tangent).normalized()
    samples = 24
    vertices = []
    for amount, width, depth in sections:
        center = start.lerp(end, amount)
        for i in range(samples):
            angle = math.tau * i / samples
            vertices.append(tuple(center + side * (width * signed_power(math.cos(angle), exponent))
                                  + front * (depth * signed_power(math.sin(angle), exponent))))
    faces = connect_rings(len(sections), samples, reverse=True)
    faces.append(tuple(range(samples)))
    faces.append(tuple(range(len(sections)*samples - 1, (len(sections)-1)*samples - 1, -1)))
    mesh_object(name, vertices, faces, material)


def set_colors(mesh, colors):
    """Linear RGB multipliers. Unpainted sections retain the material base color."""
    layer = mesh.color_attributes.new(name="Color", type="FLOAT_COLOR", domain="POINT")
    assert len(layer.data) == len(colors), (mesh.name, len(layer.data), len(colors))
    layer.data.foreach_set("color", [v for color in colors for v in (*color, 1.0)])
    mesh.color_attributes.active_color = layer


def tapered_line(name, points, thickness, material, radii):
    obj = line(name, points, thickness, material)
    bezier = obj.data.splines[0].bezier_points
    assert len(bezier) == len(radii)
    for bp, radius in zip(bezier, radii):
        bp.radius = radius
    return obj


def build_limbs(fabric, rib, pants, trim, pullover=False):
    remove_prefixes(("Relaxed sleeve.", "Trouser leg.", "Upper sleeve.", "Lower sleeve.", "Elbow joint.", "Cuff.", "Upper trouser leg.",
                     "Lower trouser leg.", "Knee joint.", "Trouser waist", "Trouser hem."))
    for side, sign in (("L", -1), ("R", 1)):
        shoulder = (sign*.174, .006, .977)
        elbow = (sign*.220, -.002, .847)
        wrist = (sign*.251, -.025, .688)
        # A soft shoulder cap turns with the upper arm and closes the underarm
        # through overhead gestures. The raglan seam belongs to the torso.
        sphere("Upper sleeve.cap." + side, shoulder, (.045,.047,.032), fabric, 20, 12)
        loft_limb("Upper sleeve." + side, shoulder, elbow,
                  ((-.175, .017, .017), (-.12, .035, .033), (-.038, .049, .046),
                   (.12, .058, .057),
                   (.47, .054, .052), (.73, .049, .049), (.99, .045, .045), (1.13, .032, .031)),
                  fabric)
        if not pullover:
            # One broad stripe and a thin companion, both following the upper arm.
            for index, strip in enumerate((((.24,.0583,.0569),(.34,.0575,.0558)),
                                           ((.386,.0565,.055),(.421,.0560,.0546)))):
                loft_limb(f"Jacket upper detail stripe {index}." + side, shoulder, elbow, strip, trim)
        loft_limb("Lower sleeve." + side, elbow, wrist,
                  ((-.12, .031, .031), (0, .043, .043), (.25, .045, .047), (.55, .046, .047),
                   (.74, .044, .044), (.81, .046 if pullover else .042, .043),
                   (.86, .039, .039), (.94, .036, .035), (1, .033, .032)), fabric)
        loft_limb("Cuff." + side, elbow, wrist,
                  ((.84, .032, .033), (.87, .041, .040), (.95, .040, .039),
                   (1.03, .038, .038), (1.062, .034, .034)), rib)
        loft_limb("Jacket cuff detail band." + side, elbow, wrist,
                  ((.915, .0416, .0408), (.947, .0411, .0403)), trim)
        sphere("Elbow joint." + side, elbow, (.043, .043, .043), fabric, 20, 12)

        x = sign*.089
        y = .004 + (0 if sign < 0 else .013)
        hip, knee, ankle = (x, y, .61), (x, y, .39), (x, y, .14)
        loft_limb("Upper trouser leg." + side, hip, knee,
                  ((-.20, .067, .055), (-.09, .074, .069), (.14, .073, .074),
                   (.43, .068, .069), (.73, .059, .062), (.99, .054, .057), (1.15, .041, .047)),
                  pants, exponent=.72)
        loft_limb("Lower trouser leg." + side, knee, ankle,
                  ((-.14, .040, .044), (-.02, .053, .055), (.19, .053, .062), (.43, .054, .066),
                   (.75, .052, .057), (.95, .049, .052), (1.03, .045, .048)), pants, exponent=.71)
        loft_limb("Trouser hem." + side, knee, ankle,
                  ((.88, .048, .050), (.92, .053, .056), (1.014, .052, .055),
                   (1.06, .048, .052)), pants, exponent=.72)
        sphere("Knee joint." + side, knee, (.051, .056, .055), pants, 24, 16)
    loft_limb("Trouser waist", (0, .008, .58), (0, .008, .68),
              ((-.04,.119,.060), (.05,.141,.073), (.19,.150,.080),
               (.55,.151,.083), (1,.139,.076)), pants, exponent=.64)


def build_shoes(uppers, toe, rubber, outsole, laces, accent):
    remove_prefixes(("Sole.", "Shoe.", "Toe cap.", "Lace "))
    for side, sign in (("L", -1), ("R", 1)):
        x = sign * .089
        shift = 0 if sign < 0 else .013
        rounded_box("Sole.outsole." + side, (x, -.043 + shift, .012), (.133, .232, .024), .010, outsole)
        rounded_box("Sole.midsole." + side, (x, -.043 + shift, .031), (.132, .230, .029), .013, rubber)
        rounded_box("Shoe.upper." + side, (x, -.039 + shift, .080), (.124, .213, .080), .031, uppers)
        rounded_box("Shoe.heel collar." + side, (x, .008 + shift, .112), (.113, .115, .066), .026, uppers)
        rounded_box("Toe cap." + side, (x, -.120 + shift, .069), (.118, .068, .046), .018, toe)
        rounded_box("Shoe.heel counter." + side, (x, .060 + shift, .073), (.116, .025, .049), .012, toe)
        rounded_box("Shoe.pull tab." + side, (x, .060 + shift, .130), (.026, .011, .040), .0045, accent)
        tongue = rounded_box("Shoe.tongue." + side, (x, -.058 + shift, .123),
                             (.071,.091,.013), .006, uppers)
        tongue.rotation_euler.x = .33
        for i, (y, z) in enumerate(((-.086,.122), (-.070,.128), (-.054,.133), (-.038,.141))):
            line(f"Lace {side} {i}", [(x - .031, y + shift, z), (x - .009, y + shift - .005, z + .006),
                                     (x + .030, y + shift - .004, z + .002)], .00235, laces)
        for sign_x in (-1, 1):
            line(f"Shoe accent runner {sign_x}.{side}", [(x + sign_x*.058, -.098 + shift, .076),
                 (x + sign_x*.063, -.050 + shift, .081), (x + sign_x*.060, .011 + shift, .112),
                 (x + sign_x*.055, .048 + shift, .113)], .0032, laces)
            line(f"Shoe accent sole seam {sign_x}.{side}", [(x + sign_x*.064, -.103 + shift, .033),
                 (x + sign_x*.066, -.030 + shift, .031), (x + sign_x*.063, .050 + shift, .033)], .0011, toe)


def build_hands():
    """Relaxed palms and rounded, slightly curled fingers around the shared grips."""
    remove_prefixes(("Palm.", "Finger ", "Thumb."))
    skin = bpy.data.materials["Skin · warm peach"]
    for side, sign in (("L", -1), ("R", 1)):
        cx = sign*.253
        # The forearm continues into the cuff even when the wrist bends.
        loft_limb("Palm." + side, (cx,-.027,.692), (cx,-.031,.610),
                  ((-.11,.023,.019), (.08,.027,.022), (.30,.034,.024),
                   (.65,.040,.024), (.81,.039,.022), (.96,.033,.016),
                   (1,.024,.012)), skin, exponent=.87)
        # In Godot, the relaxed fingertips point down, palm normals point +Z
        # and thumbs face outwards. The wrist rotates the palm onto the box.
        for i, (offset, length, radius) in enumerate((
                (-.026,.047,.0105), (-.008,.052,.0107), (.010,.048,.010), (.027,.039,.009))):
            x = cx - sign*offset
            z = .629 - length
            start = (x*.996,-.030,.631)
            end = (x-.052*sign*offset,-.039,z)
            loft_limb(f"Finger {i}." + side, start, end,
                      ((-.11,radius*.79,.011),(.19,radius,.012),(.58,radius*.89,.010),
                       (.83,radius*.82,.008),(.96,radius*.63,.006),(1,radius*.24,.002)), skin)
        loft_limb("Thumb." + side, (cx+sign*.022,-.038,.660), (cx+sign*.045,-.055,.616),
                  ((-.14,.010,.008),(.13,.014,.013),(.40,.014,.013),
                   (.70,.012,.011),(.92,.010,.009),(1,.005,.004)), skin)
