"""Leo's sky blue pullover with a folded hood, robot patch and kangaroo pocket."""

import math

import bpy

from kid_geometry import (build_limbs, build_shoes, connect_rings, line, mesh_object,
                          remove_prefixes, rounded_box, signed_power, simple_material, sphere)


# Sections follow the original shoulder, waist, neck and reach clearances.
PULLOVER = (
    (.666, .145, .092), (.683, .161, .103), (.707, .170, .112),
    (.738, .171, .115), (.811, .174, .114), (.870, .178, .112),
    (.920, .188, .111), (.958, .192, .105), (.980, .191, .099),
    (.996, .183, .092), (1.007, .163, .086), (1.020, .123, .077),
    (1.033, .082, .064), (1.035, .032, .027),
)


def fabric_point(section, angle, offset=0):
    z, width, depth = section
    return ((width+offset) * signed_power(math.sin(angle), .76),
            -(depth+offset) * signed_power(math.cos(angle), .76), z)


def garment(name, sections, material):
    steps = 40
    vertices = [fabric_point(section, math.tau*i/steps) for section in sections for i in range(steps)]
    return mesh_object(name, vertices, connect_rings(len(sections), steps), material)


def build_hood(shade, fabric, seam, cord, dark, yellow):
    # The sides sit on the shoulders. The middle falls down the back in a fold.
    hood = sphere("Folded hood back", (0, .066, .992), (.137,.080,.098), fabric, 30, 18)
    hood.rotation_euler.x = -.38
    yoke = [(-.128,.052,1.020),(-.097,.094,1.046),(0,.105,1.053),
            (.097,.094,1.046),(.128,.052,1.020)]
    line("Folded hood lining", yoke, .024, shade)
    line("Folded hood back seam", [(0,.143,.994),(0,.140,.964),(0,.122,.932)], .002, seam)
    # One continuous curve keeps the front binding closed when the chin lifts.
    half = [(.075,.086,1.048),(.117,.031,1.035),(.109,-.051,1.012),
            (.064,-.086,.994),(.024,-.103,.977)]
    collar = [(-x,y,z) for x,y,z in half] + [(0,-.106,.973)] + list(reversed(half))
    line("Hood collar fold", collar, .024, shade)
    binding = [(.116,.011,1.055),(.119,-.058,1.031),(.064,-.100,1.013),(.024,-.120,.994)]
    binding = [(-x,y,z) for x,y,z in binding] + [(0,-.123,.990)] + list(reversed(binding))
    line("Hood collar binding", binding, .0042, seam)
    for sign in (-1, 1):
        x = sign*.065
        sphere("Hood string eyelet", (x,-.110,.993), (.007,.003,.007), dark, 16, 10)
        tip = .902 + sign*.009
        path = [(x,-.111,.993),(x*1.03,-.115,.972),(x*1.16,-.116,.942),
                (x*1.10,-.116,tip)]
        line("Hood string", path, .0031, cord)
        sphere("String tip", (x*1.10,-.116,tip), (.0038,.0038,.0085), yellow, 12, 8)


def build_pocket(rib, fabric, seam):
    # The pocket bridges the curved abdomen. Both edges share the same samples
    # as the raised seams, avoiding disconnected trim in a three-quarter view.
    rows = ((.700,.113),(.709,.119),(.740,.116),(.779,.092),(.807,.079),(.815,.078))
    columns = 17
    vertices = []
    for z, width in rows:
        for i in range(columns):
            x = width*(i/8-1)
            y = -.115*(1-(abs(x)/.172)**(2/.76))**(.76/2)
            y -= .003 + .004*math.sin(math.pi*(z-.700)/.115)
            vertices.append((x,y,z))
    obj = mesh_object("Kangaroo pocket", vertices, connect_rings(len(rows), columns, False), fabric)
    solidify = obj.modifiers.new("Pocket thickness", "SOLIDIFY")
    solidify.thickness = .004
    for side in (0,columns-1):
        edge = vertices[side::columns]
        line("Pocket welt", edge[1:], .0043, rib)
        line("Pocket topstitch", [(x*.955,y-.002,z) for x,y,z in edge[1:]], .00155, seam)
    line("Pocket binding", vertices[-columns::4], .0022, seam)
    line("Pocket bottom seam", vertices[:columns:4], .0018, rib)


def robot_patch(yellow, dark, ivory):
    # High-contrast two-tone emblem stays recognizable at a classroom distance.
    rounded_box("Robot embroidered border", (0,-.113,.882), (.090,.009,.062), .0045, dark)
    rounded_box("Robot badge head", (0,-.118,.882), (.083,.006,.055), .003, yellow)
    for sign in (-1, 1):
        rounded_box("Robot ear", (sign*.046,-.116,.883), (.011,.008,.021), .003, yellow)
        x = sign*.017
        sphere("Robot eye", (x,-.122,.886), (.0062,.0021,.0068), dark, 14, 8)
        sphere("Robot eye shine", (x-.0016,-.124,.888), (.0018,.001,.0018), ivory, 12, 6)
    line("Robot antenna", [(0,-.118,.910),(.002,-.117,.925)], .0027, dark)
    sphere("Robot antenna tip", (.002,-.118,.926), (.0065,.0035,.0065), yellow, 14, 10)
    line("Robot smile", [(-.012,-.122,.874),(0,-.122,.870),(.012,-.122,.874)], .0018, dark)


def build_leo_outfit():
    remove_prefixes(("Folded hood", "Hood collar", "Hood string", "String tip", "Robot ",
                     "Ribbed sweatshirt hem", "Hoodie torso", "Neck"))
    fabric = bpy.data.materials["Hoodie · sky blue"]
    rib = bpy.data.materials["Hoodie · rib knit"]
    seam = bpy.data.materials["Hoodie · seams"]
    cord = bpy.data.materials["Hoodie · cotton cords"]
    yellow = bpy.data.materials["Robot badge · golden yellow"]
    ink = simple_material("Leo · midnight embroidery", (.022,.073,.118))
    pants = bpy.data.materials["Trousers · deep navy"]
    denim = bpy.data.materials["Sneakers · denim"]
    ivory = bpy.data.materials["Sneakers · warm ivory"]
    skin = bpy.data.materials["Skin · warm peach"]
    sphere("Neck", (0, .004, 1.067), (.047,.043,.076), skin, 26, 16)
    garment("Hoodie torso", PULLOVER, fabric)
    garment("Ribbed sweatshirt hem", ((.637,.137,.086),(.642,.148,.094),
                                     (.669,.150,.095),(.681,.151,.093)), rib)
    neckline = [fabric_point((1.031,.066,.059), math.tau*i/24) for i in range(24)]
    neckband = line("Hoodie neckline", neckline, .0052, rib)
    neckband.data.splines[0].use_cyclic_u = True
    build_hood(rib, fabric, seam, cord, ink, yellow)
    build_pocket(rib, fabric, seam)
    for sign, side in ((-1,"L"),(1,"R")):
        # Sample the garment itself so each line stays on the cloth as the shoulder tapers.
        raglan = []
        for section, x in zip(reversed(PULLOVER[5:10]), (.109,.126,.143,.165,.178)):
            angle = sign * math.asin((x/section[1])**(1/.76))
            raglan.append(fabric_point(section, angle, .0010))
        line("Sweatshirt raglan seam." + side, raglan, .0021, rib)
    robot_patch(yellow, ink, ivory)
    build_limbs(fabric, rib, pants, seam, pullover=True)
    build_shoes(denim, ivory, ivory, ink, cord, yellow)
