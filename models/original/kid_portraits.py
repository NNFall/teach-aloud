"""Sculpted student heads, painted features and expression geometry for the runtime rig."""

import math

import bpy
from mathutils import Vector

from kid_geometry import (connect_rings, gaussian, line, mesh_object, remove_prefixes,
                          rename_material, signed_power, simple_material, sphere, tapered_line)

MAX_EYE_X = .054
MAX_EYE_Z = 1.241
MAX_MOUTH_Z = 1.160
HEAD_CENTER = 1.215
HEAD_HEIGHT = .139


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
        sphere("Face glasses rivet." + side, (sign*.089, -.1177, 1.246),
               (.0019,.0015,.0019), temple, 12, 8)
        line("Face glasses temple." + side, [(sign * .088, -.114, 1.246),
             (sign * .119, -.082, 1.245), (sign * .131, -.031, 1.238),
             (sign * .137, .010, 1.224)], .0025, frame)
        line("Face glasses hinge." + side, [(sign * .088, -.115, 1.2465),
             (sign * .097, -.111, 1.247), (sign * .103, -.106, 1.2465)], .00135, temple)
        sphere("Face glasses nose pad." + side, (sign * .0175, -.123, 1.235),
               (.0040, .0030, .0070), pad, 18, 12)
    line("Face glasses bridge", [(-.019, -.127, 1.241), (0, -.130, 1.250),
                                 (.019, -.127, 1.241)], .0024, frame)



def leo_section(z):
    h = (z - 1.22) / .140
    ring = max(0, 1 - h*h) ** .47
    # A softer, rounder jaw than Max, tapering to a small chin.
    jaw = 1 - .115 * max(0, -h)**1.55
    return max(.0001, .132 * ring * jaw), .112 * ring


def leo_relief(x, z):
    bridge = .0068 * gaussian(x, z, 0, 1.222, .014, .037)
    nose = .0128 * gaussian(x, z, 0, 1.205, .0165, .012)
    cheeks = .0052 * gaussian(abs(x), z, .074, 1.192, .032, .027)
    chin = .0038 * gaussian(x, z, 0, 1.122, .042, .022)
    return bridge + nose + cheeks + chin


def leo_depth(x, z):
    width, depth = leo_section(z)
    return -depth * math.sqrt(max(0, 1 - (x / width)**2)) - leo_relief(x, z)


def build_head(skin, leo):
    section, relief = (leo_section, leo_relief) if leo else (head_section, face_relief)
    center, height = (1.220, .140) if leo else (HEAD_CENTER, HEAD_HEIGHT)
    exponent = 1 if leo else .88
    # Color the skin continuously. A pasted-on cheek decal breaks the silhouette
    # and casts a dark line when the face turns away from the window.
    vertices, colors = [], []
    samples, rings = 80, 62
    for ring in range(rings + 1):
        z = center + height * math.cos(math.pi * (.0001 + .9998 * ring / rings))
        width, depth = section(z)
        for i in range(samples):
            angle = math.tau * i / samples
            x = width * signed_power(math.cos(angle), exponent)
            y = depth * signed_power(math.sin(angle), exponent)
            front = min(1, max(0, -math.sin(angle) * 3))
            vertices.append((x, y - relief(x, z) * front, z))
            cheeks = (.153 if leo else .112) * gaussian(abs(x), z, .075, 1.198, .029, .019)
            nose = .089 * gaussian(x, z, 0, 1.200, .019, .011)
            socket = .114 * gaussian(abs(x), z, .051, 1.254, .034, .024)
            mouth = .060 * gaussian(x, z, 0, 1.158, .031, .012)
            blush = (cheeks + nose + mouth) * front
            shade = 1 - socket * front - .16 * max(0, (z - 1.275) / .09)
            colors.append((shade, shade*(1 - blush), shade*(1 - blush*.82)))
    faces = connect_rings(rings + 1, samples, reverse=True)
    faces.append(tuple(range(samples)))
    faces.append(tuple(range((rings + 1)*samples - 1, rings*samples - 1, -1)))
    mesh_object("Head", vertices, faces, skin, colors)


def disk(name, material, point, paint=None, rings=5, steps=32):
    """Elliptical patch on a curved surface, clockwise rings viewed from +Y."""
    vertices = [point(0, 0, 0)]
    colors = [paint(0, 0, 0)] if paint else None
    for k in range(1, rings+1):
        r = k/rings
        for j in range(steps):
            angle = math.tau * j/steps
            u, v = r * math.cos(angle), r * math.sin(angle)
            vertices.append(point(u, v, r))
            if paint:
                colors.append(paint(u, v, r))
    faces = [(0, 1+i, 1+(i+1) % steps) for i in range(steps)]
    faces += [tuple(i+1 for i in face) for face in connect_rings(rings, steps, reverse=True)]
    return mesh_object(name, vertices, faces, material, colors)


def build_eye(side, sign, leo, depth, lash, skin, white, lens):
    cx, cz = (sign*.052, 1.244) if leo else (sign * MAX_EYE_X, MAX_EYE_Z)
    span, height = (.027, .0206) if leo else (.0258, .0185)
    tilt = sign * (.0011 if leo else .0018)

    def contour(u, v, r):
        x = cx + span * u
        arch = (1 - .18*u*u) if leo else (1 - .09*u*u - .04*v)
        z = cz + height * v * arch + u*tilt
        y = depth(x, z) - .0013 - .0065 * (1 - r*r)
        return x, y, z

    def eye_tint(u, v, r):
        shade = 1 - .20 * max(0, v)**2 - .09 * r*r
        return shade, shade, shade

    disk("Face eye white." + side, white, contour, eye_tint, rings=7, steps=40)
    upper = [contour(-math.cos(i*math.pi/10), math.sin(i*math.pi/10), 1) for i in range(11)]
    tapered_line("Face eye line." + side, [(x, y - .001, z) for x, y, z in upper], .00195, lash,
                 (.13, .57, .86, 1.06, 1.12, 1.12, 1.10, .96, .76, .52, .12))
    tapered_line("Face lid." + side, [(x, y - .0003, z + .0034) for x, y, z in upper[2:-2]],
                 .00165, skin, (.14, .70, .90, 1, .90, .70, .14))
    closed = []
    for i in range(7):
        t = i/3 - 1
        x, z = cx + span*.94*t, cz - .0032*(1 - t*t) + t*tilt
        closed.append((x, depth(x, z) - .0025, z))
    tapered_line("Face blink." + side, closed, .0022, lash, (.12, .7, .94, 1, .94, .7, .12))

    # All three concentric rings, the amber lower iris and the tiny reflections
    # are a single moving pupil. Keep enough clearance for the full gaze range.
    ix, iz = cx - .0011*sign, cz + .00035
    rx, rz = (.0143, .0161) if leo else (.0136, .0147)

    def iris_point(u, v, r):
        x, z = ix + u*rx, iz + v*rz
        return x, depth(x, z) - .0093 - .0028*(1-r*r), z

    def iris_paint(u, v, r):
        if r < .61:
            return (.092, .058, .042)
        if r > .91:
            return (.165, .089, .050)
        warmth = .39 + .61 * (1 - v) / 2
        if leo:
            return .525*warmth, .316*warmth, .156*warmth
        return .603*warmth, .398*warmth, .183*warmth

    disk("Face iris." + side, lens, iris_point, iris_paint, rings=12, steps=32)
    for i, (du, dv, radius) in enumerate(((-.32, .36, .0037), (.38, -.28, .00165))):
        x, y, z = iris_point(du, dv, math.hypot(du, dv))
        dot = sphere(f"Face glint {i}." + side, (x, y - .0008, z),
                     (radius, radius*.49, radius), lens, 16, 10)
        dot.rotation_euler.z = sign * .33

    # Asymmetric arches read as attention at desk distance. The expression
    # controller can still lift them independently by several millimetres.
    raise_by = .0015 if leo and sign < 0 else 0
    brow = ((.027, .035), (.037, .040), (.052, .043), (.067, .042), (.080, .036))
    points = []
    for dx, dz in brow:
        x = sign*dx
        z = cz + dz + raise_by - (.0025 if leo else 0)
        points.append((x, depth(x, z) - .0032, z))
    tapered_line("Face brow." + side, points, .0039, lash, (.52, 1.04, 1.02, .76, .12))


def build_mouth(leo, depth):
    crease = simple_material("Expression · warm smile", (.17, .044, .026))
    lip = simple_material("Expression · rose lip", (.53, .186, .126))
    mouth = simple_material("Expression · speaking", (1, 1, 1), .64)
    center = 1.160
    width = .030 if leo else .027
    smile = []
    for i in range(9):
        t = i/4 - 1
        x = width*t
        z = center - .003 + (.011 if leo else .009)*t*t + (.001 if leo else .002)*t
        smile.append((x, depth(x,z) - .0021, z))
    tapered_line("Face mouth smile", smile, .00205, crease, (.29,.76,.98,1,1,1,.98,.79,.24))
    lip_points = [(x, depth(x,z) - .0013, z) for x, z in
                  ((-.014, 1.155), (-.004, 1.1528), (.006, 1.153), (.014, 1.1555))]
    tapered_line("Face mouth smile lower lip", lip_points, .00155, lip, (.11,1,.92,.11))

    # Runtime scales the speaking shape around MouthOpen by 1.0 to 5.2 in Y.
    # A shared strip carries the tooth edge, inside of mouth and tongue: no
    # transparent overlays or geometry outside the lip corners when stretched.
    rows = (0, .05, .19, .23, .53, .67, .72, .89, .96, 1)
    palette = ((.40,.186,.166), (.94,.897,.81), (.95,.908,.836), (.263,.097,.097),
               (.273,.093,.119), (.34,.108,.107), (.686,.284,.243),
               (.756,.351,.320), (.526,.206,.164), (.374,.172,.158))
    vertices, colors = [], []
    columns = 25
    for row, color in zip(rows, palette):
        for i in range(columns):
            t = (i - 12) / 12
            x = (.020 if leo else .019) * t
            h = max(.001, 1 - t*t)**.64
            v = .17*t*t + h * (1 - 2*row)
            z = center + .00235*v
            # At the smallest and largest openings the face recedes by
            # different amounts around the chin. Cover both without clipping.
            y = depth(x, center + max(0, .012*v)) - .0027
            vertices.append((x, y, z))
            colors.append(tuple(c * (1 - .59 * t**4) for c in color))
    mesh_object("Face mouth open", vertices, connect_rings(len(rows), columns, False, True),
                mouth, colors)


def build_portrait(character):
    remove_prefixes(("Head", "Ear.", "Ear inner.", "Eye white.", "Iris.", "Eye catchlight.",
                     "Eyebrow.", "Nose", "Gentle smile"))
    leo = character == "Leo"
    depth = leo_depth if leo else max_face_depth
    skin = rename_material("Skin · warm peach", (.79,.46,.31) if leo else (.66,.35,.203))
    ear_inner = rename_material("Skin · ear inner", (.63,.252,.177) if leo else (.50,.214,.146))
    white = simple_material("Expression · ivory sclera", (.96,.91,.80), .47)
    lens = simple_material("Expression · glossy iris", (1,1,1), .285)
    lash = simple_material("Expression · brow", (.084,.030,.016) if leo else (.046,.018,.009))
    freckle = simple_material("Max · freckles", (.319,.124,.058))
    build_head(skin, leo)
    for side, sign in (("L", 1), ("R", -1)):
        x, z = (.13, 1.213) if leo else (.126, 1.207)
        ear = sphere("Face ear." + side, (sign*x, -.002, z), (.024,.022,.033), skin, 24, 16)
        ear.rotation_euler.y = sign * .17
        inner = sphere("Face ear concha." + side, (sign*(x+.013), -.019, z),
                       (.0115,.0045,.020), ear_inner, 20, 12)
        inner.rotation_euler.z = -sign * .4
        tapered_line("Face ear fold." + side,
                     [(sign*(x+.016), -.023, z+.012), (sign*(x+.010), -.024, z+.007),
                      (sign*(x+.012), -.024, z-.004)], .0028, skin, (.26, 1, .65))
        build_eye(side, sign, leo, depth, lash, skin, white, lens)
        if not leo:
            freckles = ((.040,1.199,.0015),(.052,1.196,.0017),(.061,1.202,.0014),
                        (.069,1.194,.00125),(.079,1.198,.00155))
            for i, (u, v, radius) in enumerate(freckles):
                fx = u*sign
                fz = v + .0013*math.sin(3.2*i + sign)
                def freckle_point(a, b, r):
                    px, pz = fx+a*radius, fz+b*radius*.84
                    return px, depth(px, pz)-.0007, pz
                disk(f"Face freckle {i}." + side, freckle, freckle_point, rings=1, steps=12)
    build_mouth(leo, depth)
    if not leo:
        build_glasses()


def swept_lock(name, control, width, thickness, material):
    """Variable-section Bézier locks with a broad root, curved ridge and fine tip."""
    p, q, r, s = (Vector(co) for co in control)
    vertices, colors = [], []
    count, sides = 17, 12
    for i in range(count + 1):
        t = i/count
        u = 1 - t
        center = u**3*p + 3*u*u*t*q + 3*u*t*t*r + t**3*s
        tangent = (u*u*(q-p) + 2*u*t*(r-q) + t*t*(s-r)).normalized()
        radial = (center - Vector((0, .010, 1.22))).normalized()
        across = tangent.cross(radial).normalized()
        normal = across.cross(tangent).normalized()
        taper = max(.018, math.sin(math.pi * (.26 + .74*t)) ** .63)
        for j in range(sides):
            angle = math.tau*j/sides
            a, b = math.cos(angle), math.sin(angle)
            ridge = 1 + .095*math.exp(-((a-.34)/.23)**2)
            v = center + taper*(across*width*a + normal*thickness*b*ridge)
            vertices.append(tuple(v))
            lit = .75 + .14*b + .11*math.exp(-((a-.42)/.24)**2)
            lit *= .92 + .08*math.sin(math.pi*t)
            colors.append((lit, lit**1.12, lit**1.21))
    faces = connect_rings(count + 1, sides, reverse=True)
    faces += [tuple(range(sides)), tuple(range((count+1)*sides-1, count*sides-1, -1))]
    mesh_object(name, vertices, faces, material, colors)


# Leo has loose, swept chestnut bangs, Max has a neat side part going the other way.
# Control points sink into the crown, so the tufts stay attached in profile too.
LEO_HAIR = (
    ((.059,-.023,1.350), (.091,-.054,1.383), (.115,-.060,1.317), (.110,-.046,1.273), .030,.018),
    ((.041,-.028,1.357), (.075,-.080,1.377), (.104,-.098,1.340), (.094,-.078,1.297), .029,.019),
    ((.048,-.037,1.362), (.068,-.088,1.389), (.086,-.113,1.346), (.049,-.106,1.300), .028,.020),
    ((.047,-.045,1.351), (.033,-.099,1.397), (.005,-.137,1.336), (-.027,-.105,1.299), .036,.022),
    ((.047,-.001,1.352), (.013,-.092,1.412), (-.054,-.120,1.352), (-.098,-.084,1.306), .037,.022),
    ((.039,.021,1.358), (-.036,-.018,1.418), (-.105,-.091,1.343), (-.108,-.065,1.284), .033,.021),
    ((.017,.043,1.351), (-.070,.040,1.405), (-.137,-.025,1.332), (-.125,-.021,1.266), .032,.020),
    ((.036,.063,1.349), (.007,.025,1.390), (-.097,.045,1.384), (-.113,.058,1.308), .031,.019),
    ((.012,.013,1.363), (.027,.012,1.392), (.001,.006,1.406), (-.027,-.015,1.408), .013,.010),
    ((.058,.056,1.342), (.096,.045,1.370), (.147,.024,1.296), (.127,.037,1.263), .025,.019),
)

MAX_HAIR = (
    ((-.072,-.021,1.325), (-.099,-.045,1.354), (-.119,-.065,1.303), (-.110,-.047,1.273), .031,.019),
    ((-.070,-.039,1.337), (-.085,-.081,1.360), (-.107,-.090,1.326), (-.087,-.080,1.302), .030,.019),
    ((-.071,-.034,1.340), (-.041,-.114,1.378), (-.003,-.117,1.335), (.048,-.097,1.308), .033,.020),
    ((-.069,-.010,1.351), (-.021,-.085,1.399), (.043,-.114,1.350), (.099,-.078,1.299), .037,.021),
    ((-.064,.022,1.349), (.015,-.020,1.407), (.095,-.078,1.337), (.118,-.049,1.279), .035,.018),
    ((-.047,.050,1.344), (.026,.044,1.393), (.109,-.009,1.343), (.126,-.013,1.273), .031,.017),
    ((-.020,.079,1.335), (.058,.083,1.371), (.117,.048,1.305), (.123,.034,1.258), .028,.016),
    ((-.072,.018,1.330), (-.118,-.012,1.337), (-.127,.004,1.288), (-.125,.018,1.260), .024,.015),
)


def build_hair(character):
    remove_prefixes(("Chestnut hair cap", "Hair lock "))
    leo = character == "Leo"
    if leo:
        hair = rename_material("Hair · chestnut", (.159,.064,.027))
        strand = rename_material("Hair · warm strands", (.225,.089,.037))
    else:
        hair = simple_material("Max · deep walnut hair", (.056,.026,.014), .62)
        strand = simple_material("Max · walnut at crown", (.092,.044,.023), .61)
    vertices, colors = [], []
    sides, rings = 68, 20
    for row in range(rings + 1):
        t = .001 + .999*row/rings
        for j in range(sides):
            angle = math.tau*j/sides
            front, rear = max(0, -math.sin(angle)), max(0, math.sin(angle))
            temple = math.exp(-((front-.42)/.15)**2)
            edge = 1.48 - .53*front**1.32 + .60*rear + .22*temple
            edge += (-.055 if leo else .043) * front*math.cos(angle)
            edge += .012 * math.cos(angle*13) * (1-front)
            theta = t*edge
            exponent = .96 if leo else .88
            x = (.139 if leo else .134)*math.sin(theta)*signed_power(math.cos(angle), exponent)
            y = (.123 if leo else .118)*math.sin(theta)*signed_power(math.sin(angle), exponent)+.006
            z = (1.219 if leo else 1.214) + (.166 if leo else .157)*math.cos(theta)
            vertices.append((x, y, z))
            value = .96 - .19*t**3 + t*.038*math.sin(11*angle+2*t)
            colors.append((value, value**1.09, value**1.15))
    faces = connect_rings(rings+1, sides, reverse=True)
    faces.append(tuple(range(sides)))
    cap = mesh_object("Face shaped hair cap", vertices, faces, hair, colors)
    thickness = cap.modifiers.new("Close scalp edge", "SOLIDIFY")
    thickness.thickness = .012
    locks = LEO_HAIR if leo else MAX_HAIR
    for i, (*control, width, thickness) in enumerate(locks):
        light = i in ((1, 3, 5, 8) if leo else (1, 2, 4))
        swept_lock(f"Face swept lock {i}", control, width, thickness, strand if light else hair)
