"""Generate the Teach Aloud tabletop rover with Blender, no external assets.

blender --background --factory-startup --python-exit-code 1 --python models/original/generate_rover.py
Pass -- --output <folder> to stage rover.glb elsewhere. All design measurements
are millimetres. Blender +Y faces forward, so glTF/Godot forward is -Z.
"""

import argparse
import math
import sys
from pathlib import Path

import bpy
from mathutils import Matrix, Vector

args = argparse.ArgumentParser()
args.add_argument("--output", type=Path,
                  default=Path(__file__).resolve().parents[2] / "build" / "model_sources")
out = args.parse_args(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []).output
out.mkdir(parents=True, exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.context.scene.unit_settings.system = "METRIC"


def paint(name, code, roughness=.37, metal=0, glow=0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    shader = mat.node_tree.nodes.get("Principled BSDF")
    rgb = [int(code[i:i+2], 16) / 255 for i in (0, 2, 4)]
    color = tuple(v / 12.92 if v <= .04045 else ((v + .055) / 1.055)**2.4 for v in rgb) + (1,)
    mat.diffuse_color = color
    shader.inputs["Base Color"].default_value = color
    shader.inputs["Roughness"].default_value = roughness
    shader.inputs["Metallic"].default_value = metal
    if glow:
        shader.inputs["Emission Color"].default_value = color
        shader.inputs["Emission Strength"].default_value = glow
    return mat


milk = paint("Porcelain", "f7faf4", .24)
honey = paint("Mango", "ffb420", .27)
orange = paint("Tangerine", "fb6a16")
ocean = paint("Lagoon", "075569", .31)
deep = paint("Midnight", "102f40")
ink = paint("Recess", "091925", .49)
rubber = paint("Rubber", "192633", .78)
tread = paint("Tread", "384b59", .67)
cyan = paint("Iris", "18bcc1", .26, .12)
glass = paint("OpticalGlass", "082235", .15, .16)
shine = paint("Catchlight", "efffff", .15, 0, .5)
steel = paint("BrushedSteel", "bdced0", .31, .55)
led = paint("LED", "33fed0", .25, 0, 1.4)
pi = math.pi
sin, cos = math.sin, math.cos
X = Matrix.Rotation(pi / 2, 3, 'Y')
Y = Matrix.Rotation(-pi / 2, 3, 'X')
Z = Matrix.Identity(3)


class Part:
    """One indexed mesh per rigid part, pivot in metres and no transform scale."""

    def __init__(self, name, origin=(0, 0, 0)):
        self.name, self.origin = name, Vector(origin)
        self.verts, self.faces, self.styles, self.materials = [], [], [], []

    def surface(self, center, basis, loops, mat, smooth=True):
        # Join counter-clockwise profile loops with outward-facing quads.
        if mat not in self.materials:
            self.materials.append(mat)
        index = self.materials.index(mat)
        n = len(loops[0])
        base = len(self.verts)
        for k, loop in enumerate(loops):
            self.verts.extend((Vector(center) - self.origin + basis @ Vector(v)) * .001 for v in loop)
            if k:
                for i in range(n):
                    a, b = base + i, base + (i + 1) % n
                    self.faces.append((a, b, b+n, a+n))
                    self.styles.append((index, smooth))
                base += n
        self.faces.append(tuple(range(base, base+n)))
        start = base - (len(loops)-1)*n
        self.faces.append(tuple(reversed(range(start, start+n))))
        self.styles.extend([(index, False)]*2)

    def disc(self, center, r, depth, mat, basis=Z, edge=.45, n=32):
        h = depth / 2
        e = min(edge, h * .95, r * .9)
        profile = [(r-e, -h), (r-e*.25, -h+e*.25), (r, -h+e),
                   (r, h-e), (r-e*.25, h-e*.25), (r-e, h)] if e else [(r, -h), (r, h)]
        self.surface(center, basis, [[(rad*cos(2*pi*i/n), rad*sin(2*pi*i/n), z)
                                     for i in range(n)] for rad, z in profile], mat, n > 8)

    def case(self, center, size, radius, mat, edge=.5, basis=Z, corners=5):
        w, d, h = (v / 2 for v in size)
        r = min(w, d, radius)
        e = min(h*.98, r*.98, edge)
        profile = [(e, -h), (.29*e, -h+.29*e), (0, -h+e),
                   (0, h-e), (.29*e, h-.29*e), (e, h)] if e else [(0, -h), (0, h)]
        loops = []
        for inset, z in profile:
            ring = []
            for side, (sx, sy) in enumerate(((1,1), (-1,1), (-1,-1), (1,-1))):
                for i in range(corners+1):
                    a = (side + i/corners) * pi / 2
                    ring.append(((w-r)*sx + (r-inset)*cos(a), (d-r)*sy + (r-inset)*sin(a), z))
            loops.append(ring)
        self.surface(center, basis, loops, mat)

    def oval(self, center, radii, mat, basis=Z, n=24):
        rx, ry, rz = radii
        self.surface(center, basis, [
            [(rx*cos(t)*cos(a), ry*cos(t)*sin(a), rz*sin(t)) for a in (2*pi*i/n for i in range(n))]
            for t in ((i / 10 - .5)*pi*.99 for i in range(11))], mat)

    def finish(self):
        mesh = bpy.data.meshes.new(self.name)
        mesh.from_pydata(self.verts, [], self.faces)
        for mat in self.materials:
            mesh.materials.append(mat)
        for poly, (index, smooth) in zip(mesh.polygons, self.styles):
            poly.material_index = index
            poly.use_smooth = smooth
        mesh.update()
        obj = bpy.data.objects.new(self.name, mesh)
        bpy.context.collection.objects.link(obj)
        obj.location = self.origin * .001


body = Part("Chassis")
# Ball support, gearboxes, bumper and removable ivory electronics cover.
body.oval((0, -60, 10), (10, 10, 10), steel)
body.disc((0, -60, 16), 13, 9, ink, edge=1.5)
body.case((0, -8, 24), (94, 135, 18), 24, deep, 5)
body.disc((0, 0, 36), 11, 126, steel, X)
body.case((0, -9, 36), (110, 142, 23), 25, ocean, 6)
body.case((0, -9, 46), (111, 143, 6), 25, orange, 2)
body.case((0, -9, 49), (112, 144, 6), 25, honey, 1.8)
body.case((0, -9, 52), (109, 141, 4), 24, deep, 1.2)
body.case((0, -9, 58), (108, 140, 13), 24, milk, 6)
for s in (-1, 1):
    for y in (-55, 37):
        pos = (s*40, y)
        body.disc((*pos, 64.5), 3.8, .8, deep, n=16, edge=.25)
        body.disc((*pos, 65.1), 3, 1.2, steel, n=16)
        body.disc((*pos, 65.7), 1.55, .25, ink, n=6, edge=0)
    for i in range(4):
        body.case((s*39, -37 + i*6, 64.5), (11, 3.4, .9), 1.6, ocean, .3, corners=3)

# A floating tail-light and the separate, runtime-controlled status dome.
body.case((0, -39, 65), (57, 34, 4), 15, ocean, 1.6)
body.case((0, -39, 67), (51, 29, 4), 13, honey, 1.7)
body.case((0, -39, 69), (46, 24, 4), 11, deep, 1.7)
lamp = Part("Lamp", (0, -39, 72))
lamp.case((0, -39, 72), (39, 18, 8), 8.8, led, 3.8)
lamp.finish()
body.case((0, -79.4, 36), (49, 13, 3), 6, deep, 1, Y)
body.case((0, -81, 36), (20, 7, 1.2), 3.2, steel, .5, Y)
body.case((0, -81.8, 36), (17, 4.8, .8), 2.2, ink, .25, Y)
body.case((0, -82.2, 36), (11, 1.4, .6), .6, orange, .2, Y)
for s in (-1, 1):
    body.disc((s*17, -81, 36), 2.4, 1.2, orange, Y, n=16)


# A warm chevron on the crown indicates the direction of travel.
arrow = [(0, 4), (-9, -1.5), (-7.3, -4.1), (0, .3), (7.3, -4.1), (9, -1.5)]
body.surface((0, -11, 64.5), Z, [[(x, y, z) for x, y in arrow] for z in (-.2, .5)],
             orange, False)

# A yaw collar under a two-tone, slightly upward-looking sensor head.
body.disc((0, 19, 65), 25, 4, deep, edge=1.3)
body.disc((0, 19, 68), 21, 5, orange, edge=1)
body.disc((0, 19, 71), 19, 6, steel, edge=1)
body.finish()

sensor = Part("Head", (0, 19, 71))
head = Matrix.Rotation(math.radians(11), 3, 'X')
front = head @ Y
def eye_pos(x, y, z):
    return Vector((0, 23, 97)) + head @ Vector((x, y, z))

sensor.case(eye_pos(0, -3, 0), (103, 47, 33), 21, ocean, 8, front, 8)
sensor.case(eye_pos(0, -19, 0), (89, 34, 5), 16, milk, 2.4, front, 8)
sensor.case(eye_pos(0, 9, 0), (105, 49, 9), 22, honey, 3.7, front, 8)
sensor.case(eye_pos(0, 13, 0), (101, 45, 7), 20, deep, 3, front, 8)
# Rear ribs on the sensor module and small, exposed side pivots.
for i in range(-2, 3):
    sensor.case(eye_pos(i*7, -21.5, 0), (3.4, 12, 1.3), 1.65, ocean, .4, front, 3)
for s in (-1, 1):
    sensor.disc(eye_pos(s*50, -3, 0), 10, 5, ocean, X, 1)
    sensor.disc(eye_pos(s*53, -3, 0), 7, 3, honey, X, 1)
    sensor.disc(eye_pos(s*54.5, -3, 0), 3.5, 2, deep, X, .4, 6)
    x = s*25
    sensor.disc(eye_pos(x, 17, 0), 21, 7, orange, front, 2, 48)
    sensor.disc(eye_pos(x, 20, 0), 20, 8, honey, front, 2.4, 48)
    sensor.disc(eye_pos(x, 23, 0), 16.9, 5, milk, front, 1.5, 48)
    sensor.disc(eye_pos(x, 25, 0), 13.7, 4, cyan, front, 1.3, 40)
    sensor.oval(eye_pos(x-s*1.1, 27, .7), (11.4, 11.4, 4), glass, front, 32)
    sensor.oval(eye_pos(x+3.4-s*1.1, 30.7, 5), (3.3, 3.3, .7), shine, front, 16)
    sensor.disc(eye_pos(x-3-s*1.1, 30.9, -1.6), 1.35, .65, shine, front, .2, 12)
# A shallow crescent under the optics.
for i in range(-5, 6):
    sensor.oval(eye_pos(i*1.33, 16.7, -14+.12*i*i), (1.55, 1.45, .55), milk, front, 10)
sensor.finish()

for s, name in ((-1, "WheelLeft"), (1, "WheelRight")):
    hub = s*71.5
    wheel = Part(name, (hub, 0, 36))
    def axle(offset):
        return (hub + s*offset, 0, 36)

    wheel.disc(axle(0), 34.1, 24, rubber, X, 3, 64)
    # Each angled half-block follows the circumference, including the contact
    # patch. Radial surfaces never exceed the nominal 36 mm rolling radius.
    for i in range(24):
        for side in (-1, 1):
            rings = []
            for r in (33, 36):
                ring = []
                for lateral, advance in ((.35,-1), (11.6,-1), (11.6,1), (.35,1)):
                    a = i*pi/12 + ((advance+1)*2.7 + .30*(lateral-.35)) / 36
                    ring.append((side*lateral, r*sin(a), r*cos(a)))
                rings.append(ring if side == 1 else ring[::-1])
            wheel.surface(axle(0), Z, rings, tread, False)
    wheel.disc(axle(11), 29, 3, rubber, X, .9, 48)
    wheel.disc(axle(12), 24, 3, honey, X, 1, 48)
    wheel.disc(axle(13), 20.8, 3, deep, X, .8, 48)
    wheel.disc(axle(14.5), 10.6, 4, orange, X, 1)
    for i in range(6):
        a = i*pi/3
        spoke = Matrix.Rotation(a, 3, 'X') @ X
        wheel.case((hub+s*14, -14*sin(a), 36+14*cos(a)), (17, 5.2, 3.5), 2.5, honey, .9, spoke, 3)
    wheel.disc(axle(16), 8.6, 2.5, milk, X, 1)
    wheel.disc(axle(17.5), 5, 2, steel, X, .6, 6)
    wheel.disc(axle(18.5), 2.4, .4, ink, X, .12, 6)
    wheel.finish()

bpy.ops.export_scene.gltf(filepath=str(out / "rover.glb"), export_format="GLB",
                          export_yup=True, export_animations=False, export_texcoords=False)
