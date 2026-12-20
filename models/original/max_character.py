"""Original model for Max, using the game's shared student joint positions."""

import math

import bpy
from mathutils import Vector

from kid_geometry import line, own, remove, remove_prefixes, rename_material, rounded_box, simple_material, sphere

MAX_EYE_X = .054
MAX_EYE_Z = 1.241
MAX_MOUTH_Z = 1.160
HEAD_CENTER = 1.215
HEAD_HEIGHT = .139


def signed_power(value, exponent):
    return math.copysign(abs(value) ** exponent, value)


def mesh_object(name, vertices, faces, material):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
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


def head_section(z):
    height = (z - HEAD_CENTER) / HEAD_HEIGHT
    ring = max(0, 1 - height * height) ** .43
    width = .126 * ring * (1 + .040 * math.exp(-((height + .33) / .32) ** 2) + .038 * height)
    depth = .109 * ring * (1 + .024 * height)
    return max(.0001, width), depth


def face_relief(x, z):
    # Shape the nose and the pads of the cheeks directly into the face surface.
    bridge = .010 * gaussian(x, z, 0, 1.223, .013, .040)
    tip = .014 * gaussian(x, z, 0, 1.200, .0165, .012)
    cheeks = .004 * gaussian(abs(x), z, .077, 1.193, .032, .027)
    chin = .005 * gaussian(x, z, 0, 1.120, .043, .020)
    return bridge + tip + cheeks + chin


def max_face_depth(x, z):
    width, depth = head_section(z)
    ratio = max(0, 1 - (abs(x) / width) ** (2 / .88))
    return -depth * ratio ** .44 - face_relief(x, z)


def build_head(skin):
    vertices = []
    samples = 80
    rings = 68
    for ring in range(rings + 1):
        z = HEAD_CENTER + HEAD_HEIGHT * math.cos(math.pi * (.0001 + .9998 * ring / rings))
        width, depth = head_section(z)
        for i in range(samples):
            angle = math.tau * i / samples
            x = width * signed_power(math.cos(angle), .88)
            y = depth * signed_power(math.sin(angle), .88)
            if y < 0:
                y -= face_relief(x, z) * min(1, abs(math.sin(angle)) * 3)
            vertices.append((x, y, z))
    faces = connect_rings(rings + 1, samples, reverse=True)
    faces.append(tuple(range(samples)))
    faces.append(tuple(range((rings + 1) * samples - 1, rings * samples - 1, -1)))
    mesh_object("Head", vertices, faces, skin)


def surface_patch(name, cx, cz, rx, rz, material, depth_at, tilt=0):
    vertices = []
    samples = 40
    rings = 6
    for row in range(rings + 1):
        r = max(.001, row / rings)
        for i in range(samples):
            angle = math.tau * i / samples
            x = cx + rx * r * math.cos(angle)
            z = cz + rz * r * math.sin(angle) + (x - cx) * tilt
            vertices.append((x, depth_at(x, z, r), z))
    faces = connect_rings(rings + 1, samples, reverse=True)
    mesh_object(name, vertices, faces, material)


def build_eye(side, sign, white, lash, iris, iris_center, pupil, glint, skin):
    x = sign * MAX_EYE_X
    z = MAX_EYE_Z
    y = max_face_depth(x, z)
    tilt = sign * .095
    span = .025
    height = .016
    surface_patch("Face eye white." + side, x, z, span, height, white,
                  lambda px, pz, r: max_face_depth(px, pz) - .0014 - .008 * (1 - r*r), tilt)
    upper = []
    for i in range(11):
        angle = math.pi * i / 10
        px = x + span * math.cos(angle)
        pz = z + height * math.sin(angle) + (px - x) * tilt
        upper.append((px, max_face_depth(px, pz) - .0025, pz))
    line("Face eye line." + side, upper, .00115, lash)
    line("Face lid." + side, [(px, py + .0007, pz + .004) for px, py, pz in upper[1:-1]], .0013, skin)

    # All iris layers move together under the same animated pupil node.
    for name, material, offset, horizontal, vertical in [
        ("Face iris.", iris, .0100, .0116, .0124),
        ("Face iris.inner.", iris_center, .0119, .0094, .0103),
        ("Face pupil.", pupil, .0139, .0057, .0076),
    ]:
        shape = sphere(name + side, (x, y - offset, z), (horizontal, .0028, vertical), material, 28, 16)
        shape.rotation_euler.z = sign * .32
    sphere("Face glint main." + side, (x - .0032, y - .0173, z + .0048), (.0031, .0016, .0031), glint, 20, 12)
    sphere("Face glint small." + side, (x + .0034, y - .0164, z - .0034), (.0013, .001, .0013), glint, 16, 8)


def build_glasses():
    frame = simple_material("Max · dark pine acetate", (.022, .051, .043), .34)
    temple = simple_material("Max · amber temple tips", (.35, .154, .045), .42)
    pad = simple_material("Max · warm acetate nose pads", (.30, .175, .083), .46)
    # Open rims avoid a transparent surface over the animated eyes.
    for sign, side in ((-1, "R"), (1, "L")):
        x = sign * .054
        points = []
        for i in range(40):
            angle = math.tau * i / 40
            px = x + .036 * signed_power(math.cos(angle), .72)
            pz = 1.239 + .0255 * signed_power(math.sin(angle), .72)
            points.append((px, -.128 + .018 * (abs(px) / .104) ** 2, pz))
        rim = line("Face glasses rim." + side, points, .0028, frame)
        rim.data.splines[0].use_cyclic_u = True
        line("Face glasses temple." + side, [(sign * .088, -.114, 1.246),
             (sign * .119, -.082, 1.245), (sign * .131, -.031, 1.238),
             (sign * .137, .010, 1.224)], .0025, frame)
        line("Face glasses hinge." + side, [(sign * .088, -.115, 1.2465),
             (sign * .097, -.111, 1.247), (sign * .103, -.106, 1.2465)], .00135, temple)
        sphere("Face glasses nose pad." + side, (sign * .0175, -.123, 1.235),
               (.0040, .0030, .0070), pad, 18, 12)
    line("Face glasses bridge", [(-.019, -.127, 1.241), (0, -.130, 1.250),
                                 (.019, -.127, 1.241)], .0024, frame)


def build_max_face():
    remove_prefixes(("Head", "Ear.", "Ear inner.", "Eye white.", "Iris.", "Eye catchlight.", "Eyebrow.", "Nose", "Gentle smile"))
    skin = rename_material("Skin · warm peach", (.66, .35, .203))
    ear_inner = rename_material("Skin · ear inner", (.50, .214, .146))
    white = simple_material("Max · warm sclera", (.84, .79, .64), .31)
    lash = simple_material("Max · warm walnut brows", (.063, .030, .018), .65)
    iris = simple_material("Max · chestnut iris rim", (.094, .046, .021), .31)
    iris_center = simple_material("Max · amber iris", (.274, .129, .043), .33)
    pupil = simple_material("Max · deep brown pupil", (.021, .011, .008), .26)
    glint = bpy.data.materials["Eyes · catchlight"]
    freckle = simple_material("Max · freckles", (.385, .162, .086))
    smile = simple_material("Max · gentle smile", (.225, .087, .054))
    lip = simple_material("Max · lower lip", (.59, .246, .164))
    mouth = simple_material("Max · mouth interior", (.114, .026, .021), .51)
    build_head(skin)
    build_glasses()
    for side, sign in (("L", 1), ("R", -1)):
        ear = sphere("Face ear." + side, (sign * .126, -.003, 1.207), (.024, .023, .034), skin)
        ear.rotation_euler.y = sign * .20
        inner = sphere("Face ear concha." + side, (sign * .141, -.020, 1.208),
                       (.0115, .0045, .021), ear_inner, 28, 18)
        inner.rotation_euler.z = -sign * .38
        line("Face ear fold." + side, [(sign * .144, -.024, 1.220), (sign * .137, -.024, 1.214),
                                      (sign * .140, -.025, 1.204)], .0026, skin)
        sphere("Face ear tragus." + side, (sign * .135, -.024, 1.204), (.005, .004, .005), skin, 18, 12)
        build_eye(side, sign, white, lash, iris, iris_center, pupil, glint, skin)

        brow_points = [(sign * .029, 1.276), (sign * .044, 1.283), (sign * .059, 1.285),
                       (sign * .073, 1.283), (sign * .081, 1.278)]
        brow = line("Face brow." + side, [(x, max_face_depth(x, z) - .003, z) for x, z in brow_points], .0034, lash)
        for point, radius in zip(brow.data.splines[0].bezier_points, (.52, 1.08, .98, .73, .22)):
            point.radius = radius

        for i, (x, z, r) in enumerate(((.043, 1.199, .00135), (.057, 1.197, .00155),
                                       (.066, 1.202, .00115), (.077, 1.195, .00125))):
            x *= sign
            z += sign * .0009
            surface_patch(f"Face freckle {i}.{side}", x, z, r, r*.82, freckle,
                          lambda px, pz, _: max_face_depth(px, pz) - .0006)

    line("Face mouth smile", [(x, max_face_depth(x, z) - .0022, z) for x, z in
         ((-.023, 1.164), (-.014, 1.160), (0, 1.158), (.013, 1.160), (.024, 1.168))], .00145, smile)
    line("Face mouth smile lower lip", [(x, max_face_depth(x, z) - .0012, z) for x, z in
         ((-.012, 1.156), (0, 1.154), (.012, 1.157))], .0012, lip)
    # Pre-compress the vertical geometry for the runtime mouth-opening scale.
    surface_patch("Face mouth open", 0, MAX_MOUTH_Z, .016, .00235, mouth,
                  lambda px, pz, r: max_face_depth(px, MAX_MOUTH_Z + 4*(pz - MAX_MOUTH_Z)) - .0028)


def swept_lock(name, control, width, thickness, material):
    points = tuple(Vector(pos) for pos in control)
    vertices = []
    count = 22
    sides = 14
    for i in range(count + 1):
        t = i / count
        u = 1 - t
        center = u**3 * points[0] + 3*u*u*t * points[1] + 3*u*t*t * points[2] + t**3 * points[3]
        tangent = (3*u*u*(points[1]-points[0]) + 6*u*t*(points[2]-points[1]) + 3*t*t*(points[3]-points[2])).normalized()
        normal = (center - Vector((0, .015, 1.220))).normalized()
        cross = tangent.cross(normal).normalized()
        normal = cross.cross(tangent).normalized()
        taper = max(.035, math.sin(math.pi * (.22 + .78*t)) ** .63)
        for j in range(sides):
            angle = math.tau * j / sides
            co = center + taper * (cross * (width * math.cos(angle)) + normal * (thickness * math.sin(angle)))
            vertices.append(tuple(co))
    faces = connect_rings(count + 1, sides, reverse=True)
    faces.extend((tuple(range(sides)), tuple(range((count + 1) * sides - 1, count * sides - 1, -1))))
    mesh_object(name, vertices, faces, material)


def build_max_hair():
    remove_prefixes(("Chestnut hair cap", "Hair lock "))
    dark = simple_material("Max · deep walnut hair", (.051, .027, .015), .56)
    light = simple_material("Max · walnut at crown", (.072, .038, .021), .55)
    vertices = []
    sides, rings = 72, 26
    for row in range(rings + 1):
        t = .001 + .999 * row / rings
        for j in range(sides):
            angle = math.tau * j / sides
            front = max(0, -math.sin(angle))
            rear = max(0, math.sin(angle))
            # The crown is higher at the part and the cap narrows above the ears.
            temple = math.exp(-((front - .43) / .16) ** 2)
            line_end = 1.36 - .40 * front**1.25 + .40 * rear + .064 * front * math.cos(angle) + .12*temple
            theta = t * line_end
            vertices.append((.131 * math.sin(theta) * signed_power(math.cos(angle), .88),
                             .114 * math.sin(theta) * signed_power(math.sin(angle), .88) + .004,
                             1.213 + .156 * math.cos(theta)))
    faces = connect_rings(rings + 1, sides, reverse=True)
    faces.append(tuple(range(sides)))
    cap = mesh_object("Face shaped hair cap", vertices, faces, dark)
    thickness = cap.modifiers.new("Close scalp edge", "SOLIDIFY")
    thickness.thickness = .004

    for i, (control, width, thickness) in enumerate([
        (((-.094, -.033, 1.321), (-.098, -.083, 1.349), (-.080, -.120, 1.340), (-.051, -.113, 1.314)), .024, .015),
        (((-.087, -.019, 1.344), (-.074, -.084, 1.381), (-.012, -.132, 1.362), (.055, -.112, 1.318)), .029, .020),
        (((-.070, .003, 1.360), (-.036, -.050, 1.394), (.040, -.113, 1.371), (.093, -.090, 1.314)), .031, .018),
        (((-.059, .037, 1.359), (-.005, -.004, 1.390), (.077, -.071, 1.367), (.114, -.061, 1.300)), .030, .016),
        (((-.046, .066, 1.351), (.021, .042, 1.388), (.091, -.015, 1.347), (.119, -.016, 1.306)), .031, .014),
        (((-.012, .094, 1.332), (.044, .074, 1.367), (.102, .030, 1.337), (.111, .012, 1.305)), .031, .013),
    ], 1):
        swept_lock(f"Face combed lock {i}", control, width, thickness, light if i in (2, 4) else dark)


# Cross-section of the bomber, from the ribbed waistband to the neckline.
JACKET_SECTIONS = (
    (.655, .138, .084, .014), (.683, .159, .104, .010),
    (.720, .166, .111, .011), (.786, .170, .112, .013),
    (.854, .181, .110, .022), (.918, .190, .107, .037),
    (.964, .186, .100, .054), (.992, .155, .087, .067),
    (1.014, .114, .071, .078), (1.033, .074, .056, .064),
)


def jacket_vertex(section, angle, inset=0):
    z, width, depth, _ = section
    return ((width - inset) * signed_power(math.sin(angle), .72),
            -(depth - inset) * signed_power(math.cos(angle), .74), z)


def jacket_edge(section, sign):
    _, width, _, gap = section
    return jacket_vertex(section, sign * math.asin((gap / width) ** (1 / .72)))


def build_bomber(fabric, rib, seam, lining):
    samples = 48
    vertices = []
    for section in JACKET_SECTIONS:
        _, width, _, gap = section
        start = math.asin((gap / width) ** (1 / .72))
        for i in range(samples):
            vertices.append(jacket_vertex(section, start + (math.tau - 2*start) * i/(samples - 1)))
    garment = mesh_object("Jacket bomber", vertices, connect_rings(len(JACKET_SECTIONS), samples, False), fabric)
    solidify = garment.modifiers.new("Fabric thickness", "SOLIDIFY")
    solidify.thickness = .004
    for sign in (-1, 1):
        edge = [jacket_edge(section, sign) for section in JACKET_SECTIONS]
        line("Jacket ribbed front facing", edge, .0050, rib)
        line("Jacket zipper chain", [(x + sign * .0052, y - .0037, z) for x, y, z in edge[:-1]], .00185, seam)
        line("Jacket slanted welt pocket", [(sign * .104, -.100, .818),
             (sign * .096, -.106, .777), (sign * .085, -.107, .741)], .0057, rib)
        line("Jacket welt topstitch", [(sign * .110, -.100, .818),
             (sign * .103, -.106, .777), (sign * .091, -.107, .741)], .0013, seam)
    round_collar = [(jacket_vertex(JACKET_SECTIONS[-1], angle)) for angle in
                    (.99, 1.22, 1.57, 2.1, 2.7, math.pi, 3.60, 4.2, 4.7, 5.05, 5.29)]
    standing_collar = line("Jacket standing collar", round_collar, .0083, rib)
    standing_collar.data.use_fill_caps = True
    line("Jacket back yoke seam", [(-.137, .087, .947), (-.087, .099, .929),
         (0, .109, .919), (.085, .100, .930), (.136, .087, .949)], .00165, seam)
    rounded_box("Jacket zipper pull", (-.016, -.112, .733), (.010, .007, .019), .0025, seam)

    undershirt = [jacket_vertex(section, math.tau*i/samples, inset=.010)
                  for section in JACKET_SECTIONS for i in range(samples)]
    mesh_object("Dark green T-shirt", undershirt, connect_rings(len(JACKET_SECTIONS), samples), lining)
    crew = line("T-shirt crewneck", [(-.056, -.038, 1.029), (-.035, -.050, 1.025),
                (0, -.055, 1.022), (.035, -.050, 1.025), (.056, -.038, 1.029)], .006, lining)
    crew.data.use_fill_caps = True


def loft_limb(name, start, end, sections, material, exponent=.88):
    # The boundary closest to each joint is deliberately inside the adjacent mesh
    # so the fabric remains closed through the character's bend and reach poses.
    start, end = Vector(start), Vector(end)
    tangent = (end - start).normalized()
    side = tangent.cross(Vector((0, -1, 0))).normalized()
    front = side.cross(tangent).normalized()
    samples = 32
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


def build_max_limbs(fabric, rib, pants):
    remove_prefixes(("Upper sleeve.", "Lower sleeve.", "Elbow joint.", "Cuff.", "Upper trouser leg.",
                     "Lower trouser leg.", "Knee joint.", "Trouser waist", "Trouser hem."))
    for side, sign in (("L", -1), ("R", 1)):
        shoulder = (sign*.174, .006, .977)
        elbow = (sign*.220, -.002, .847)
        wrist = (sign*.251, -.025, .688)
        loft_limb("Upper sleeve." + side, shoulder, elbow,
                  ((-.24, .024, .027), (-.11, .049, .045), (.15, .057, .055),
                   (.47, .052, .050), (.73, .048, .047), (.99, .043, .042), (1.13, .032, .031)),
                  fabric)
        loft_limb("Lower sleeve." + side, elbow, wrist,
                  ((-.12, .031, .031), (0, .041, .041), (.25, .043, .045), (.55, .045, .046),
                   (.80, .040, .040), (1, .035, .034)), fabric)
        loft_limb("Cuff." + side, elbow, wrist,
                  ((.84, .032, .033), (.87, .041, .040), (.95, .040, .039),
                   (1.03, .038, .038), (1.062, .034, .034)), rib)
        sphere("Elbow joint." + side, elbow, (.039, .039, .039), fabric, 24, 16)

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
                  ((.88, .048, .050), (.92, .055, .058), (1.014, .053, .057),
                   (1.06, .048, .052)), pants, exponent=.72)
        sphere("Knee joint." + side, knee, (.051, .056, .055), pants, 24, 16)
    hips = rounded_box("Trouser waist", (0, .008, .628), (.291, .154, .089), .032, pants)
    for polygon in hips.data.polygons:
        polygon.use_smooth = True


def add_electronics_badge(fabric, board, mint, brass):
    # A small sew-on PCB emblem, rather than Leo's centered robot badge.
    x, y, z = -.105, -.1035, .898
    patch = rounded_box("Jacket PCB patch backing", (x, y, z), (.065, .011, .055), .007, fabric)
    patch.rotation_euler.z = -.15
    badge = rounded_box("Jacket PCB patch", (x, y - .007, z), (.050, .006, .041), .0038, board)
    badge.rotation_euler.z = -.15
    rounded_box("Jacket PCB processor", (x - .002, y - .011, z), (.016, .004, .014), .0015, fabric)
    for dx, dz in ((-.016, .011), (.015, .011), (-.016, -.010), (.015, -.010)):
        sphere("Jacket PCB pad", (x + dx, y - .011, z + dz), (.0028, .0018, .0028), brass, 16, 10)
        line("Jacket PCB trace", [(x + dx, y - .0115, z + dz),
             (x + dx*.65, y - .0115, z + dz*.58), (x + dx*.45, y - .0115, z + dz*.58)], .0009, mint)
    for dx in (-.010, -.005, 0, .005, .010):
        rounded_box("Jacket PCB connector", (x + dx, y - .010, z - .017), (.0025, .0022, .0043), .0005, brass)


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
        for i, (y, z) in enumerate(((-.080,.110), (-.060,.119), (-.040,.132), (-.021,.142))):
            line(f"Lace {side} {i}", [(x - .031, y + shift, z), (x - .009, y + shift - .005, z + .006),
                                     (x + .030, y + shift - .009, z + .002)], .00235, laces)
        for sign_x in (-1, 1):
            line(f"Shoe accent runner {sign_x}.{side}", [(x + sign_x*.058, -.098 + shift, .076),
                 (x + sign_x*.063, -.050 + shift, .081), (x + sign_x*.060, .011 + shift, .112),
                 (x + sign_x*.055, .048 + shift, .113)], .0032, laces)
            line(f"Shoe accent sole seam {sign_x}.{side}", [(x + sign_x*.064, -.103 + shift, .033),
                 (x + sign_x*.066, -.030 + shift, .031), (x + sign_x*.063, .050 + shift, .033)], .0011, toe)


def build_max_outfit():
    remove_prefixes(("Folded hood", "Hood collar", "Hood string", "String tip", "Robot ", "Ribbed sweatshirt hem", "Hoodie torso", "Neck"))
    main = rename_material("Hoodie · sky blue", (.53, .181, .055))
    main.name = "Max · ochre bomber twill"
    rib = rename_material("Hoodie · rib knit", (.221, .078, .030))
    rib.name = "Max · tobacco ribbing"
    seam = simple_material("Max · ochre topstitch and zipper", (.79, .399, .133))
    shirt = simple_material("Max · forest tee", (.026, .115, .093))
    pants = rename_material("Trousers · deep navy", (.104, .118, .084))
    pants.name = "Max · olive charcoal twill"
    trouser_seam = simple_material("Max · olive topstitch", (.168, .18, .122))
    brass = simple_material("Max · PCB brass", (.75, .48, .17), .39)
    mint = simple_material("Max · PCB silkscreen", (.41, .68, .47))
    board = simple_material("Max · PCB solder mask", (.043, .19, .123))
    deep = simple_material("Max · basalt sneaker outsole", (.041, .057, .050), .70)
    rubber = simple_material("Max · warm sneaker rubber", (.75, .69, .54), .64)
    shoe_teal = simple_material("Max · teal sneaker upper", (.029, .189, .155), .69)
    toe = simple_material("Max · sneaker suede panels", (.071, .126, .111), .82)
    laces = simple_material("Max · ivory laces and quarter stripe", (.88, .81, .63), .61)
    skin = bpy.data.materials["Skin · warm peach"]
    sphere("Neck", (0, .004, 1.066), (.051, .048, .067), skin, 44, 26)
    build_bomber(main, rib, seam, shirt)
    build_max_limbs(main, rib, pants)
    add_electronics_badge(rib, board, mint, brass)
    rounded_box("Jacket ribbed waistband", (0, .001, .668), (.293, .182, .043), .017, rib)
    for sign, side in ((-1, "L"), (1, "R")):
        y = 0 if sign < 0 else .013
        x = sign*.089
        line("Trouser pocket slash." + side, [(x + sign*.059, -.052 + y, .587),
             (x + sign*.046, -.061 + y, .568), (x + sign*.033, -.065 + y, .540)], .0022, trouser_seam)
        line("Trouser pocket topstitch." + side, [(x + sign*.064, -.048 + y, .556),
             (x + sign*.061, -.046 + y, .522), (x + sign*.056, -.046 + y, .484)], .0014, trouser_seam)
        line("Jacket upper detail shoulder." + side, [(sign*.172, -.039, .993),
             (sign*.209, -.032, .960), (sign*.226, -.028, .925)], .00155, seam)
    build_shoes(shoe_teal, toe, rubber, deep, laces, main)
