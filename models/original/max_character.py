"""Max: ochre bomber jacket, forest tee, sneakers and electronics patch."""

import math

import bpy

from kid_geometry import (build_limbs, build_shoes, connect_rings, line, mesh_object, remove_prefixes,
                          rename_material, rounded_box, signed_power, simple_material, sphere)


# Cross-section of the bomber, from the ribbed waistband to the neckline.
JACKET_SECTIONS = (
    (.655, .138, .084, .014), (.683, .159, .104, .010),
    (.720, .166, .111, .011), (.786, .170, .112, .013),
    (.854, .181, .110, .022), (.918, .190, .107, .037),
    (.959, .193, .102, .051), (.982, .191, .096, .062),
    (.996, .182, .090, .068), (1.006, .163, .085, .072),
    (1.018, .117, .074, .077), (1.033, .074, .056, .064),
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
    rounded_box("Jacket zipper pull", (-.014, -.117, .738), (.013, .008, .024), .003, seam)
    rounded_box("Jacket zipper inlay", (-.014, -.121, .738), (.005, .002, .010), .001, rib)

    undershirt = [jacket_vertex(section, math.tau*i/samples, inset=.010)
                  for section in JACKET_SECTIONS for i in range(samples)]
    shirt_faces = connect_rings(len(JACKET_SECTIONS), samples)
    # Close the collar around the animated neck, including when the head tilts.
    inner = [jacket_vertex((1.035,.030,.026,0), math.tau*i/samples) for i in range(samples)]
    top = len(undershirt) - samples
    shirt_faces += [tuple(v+top for v in face) for face in connect_rings(2,samples)]
    mesh_object("Dark green T-shirt", undershirt+inner, shirt_faces, lining)
    crew = line("T-shirt crewneck", [(-.056, -.038, 1.029), (-.035, -.050, 1.025),
                (0, -.055, 1.022), (.035, -.050, 1.025), (.056, -.038, 1.029)], .006, lining)
    crew.data.use_fill_caps = True


def add_electronics_badge(fabric, board, mint, brass):
    # A small sew-on PCB emblem, rather than Leo's centered robot badge.
    x, y, z = -.103, -.1015, .897
    patch = rounded_box("Jacket PCB patch backing", (x, y, z), (.074, .011, .063), .007, fabric)
    patch.rotation_euler.z = -.085
    badge = rounded_box("Jacket PCB patch", (x, y - .007, z), (.061, .006, .050), .0038, board)
    badge.rotation_euler.z = -.085
    rounded_box("Jacket PCB processor", (x - .002, y - .011, z), (.019, .004, .016), .0015, fabric)
    for dx, dz in ((-.021, .014), (.020, .014), (-.021, -.011), (.020, -.011)):
        sphere("Jacket PCB pad", (x + dx, y - .011, z + dz), (.0032,.0020,.0032), brass, 16, 10)
        line("Jacket PCB trace", [(x + dx, y - .0115, z + dz),
             (x + dx*.65, y - .0115, z + dz*.58), (x + dx*.45, y - .0115, z + dz*.58)], .00135, mint)
    for dx in (-.010, -.005, 0, .005, .010):
        rounded_box("Jacket PCB connector", (x + dx, y - .010, z - .020), (.0031, .0030, .0053), .0005, brass)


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
    sphere("Neck", (0, .004, 1.066), (.045, .043, .079), skin, 28, 16)
    build_bomber(main, rib, seam, shirt)
    build_limbs(main, rib, pants, seam)
    add_electronics_badge(rib, board, mint, brass)
    samples = 32
    waist = ((.641,.136,.080,0), (.646,.145,.090,0), (.661,.147,.093,0), (.677,.148,.094,0))
    vertices = [jacket_vertex(section, math.tau*i/samples) for section in waist for i in range(samples)]
    mesh_object("Jacket ribbed waistband", vertices, connect_rings(len(waist), samples), rib)
    piping = line("Jacket waist stripe", [jacket_vertex((.653,.147,.093,0),math.tau*i/24)
                                       for i in range(24)], .002, seam)
    piping.data.splines[0].use_cyclic_u = True
    for sign, side in ((-1, "L"), (1, "R")):
        y = 0 if sign < 0 else .013
        x = sign*.089
        line("Trouser pocket slash." + side, [(x + sign*.059, -.052 + y, .587),
             (x + sign*.046, -.061 + y, .568), (x + sign*.033, -.065 + y, .540)], .0022, trouser_seam)
        line("Trouser pocket topstitch." + side, [(x + sign*.064, -.048 + y, .556),
             (x + sign*.061, -.046 + y, .522), (x + sign*.056, -.046 + y, .484)], .0014, trouser_seam)

    build_shoes(shoe_teal, toe, rubber, deep, laces, main)
