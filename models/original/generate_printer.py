import bpy
import json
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
os.makedirs(WORK, exist_ok=True)
OUTPUT = os.path.join(WORK, 'Printer.generated.blend')
bpy.ops.object.select_all(action='SELECT')
bpy.ops.object.delete(use_global=False)
bpy.context.scene.world = None
bpy.context.scene.unit_settings.system = 'METRIC'
bpy.context.preferences.filepaths.save_version = 0

def lin(c):
    c /= 255.0
    return c/12.92 if c <= .04045 else ((c+.055)/1.055)**2.4

def mat(name, rgb, roughness=.5, metallic=.0):
    m = bpy.data.materials.new(name)
    m.diffuse_color = (*map(lin, rgb), 1)
    m.use_nodes = True
    p = m.node_tree.nodes.get('Principled BSDF')
    p.inputs['Base Color'].default_value = m.diffuse_color
    p.inputs['Roughness'].default_value = roughness
    p.inputs['Metallic'].default_value = metallic
    return m

dark = mat('Printer_Graphite', (43, 51, 61), .49)
deep = mat('Printer_Deep_Charcoal', (24, 29, 34), .52)
rubber = mat('Printer_Rubber', (26, 29, 31), .82)
metal = mat('Printer_Silver', (165, 181, 184), .36, .35)
steel = mat('Printer_Dark_Steel', (91, 105, 112), .4, .45)
bed = mat('Printer_Build_Surface', (49, 61, 68), .62)
hot = mat('Printer_Filament_Orange', (246, 122, 43), .42)
hot_lite = mat('Printer_Filament_Highlight', (255, 164, 64), .42)
teal = mat('Printer_Print_Teal', (35, 183, 174), .43)
teal_lite = mat('Printer_Print_Light', (62, 208, 192), .4)
screen = mat('Printer_Display', (58, 197, 216), .32)
icon = mat('Printer_Display_Indicators', (178, 238, 233), .45)
cream = mat('Printer_Filament_Tube', (224, 225, 203), .6)
brass = mat('Printer_Nozzle', (201, 161, 96), .38, .35)

root = bpy.data.objects.new('Printer', None)
bpy.context.collection.objects.link(root)
root.empty_display_size = .08
root['description'] = 'Open-frame tabletop 3D printer. Z up, front is -Y, origin at table surface.'

def attach(obj, name, material):
    obj.name = name
    obj.parent = root
    obj.data.materials.append(material)
    return obj

def soften(obj, width=.002):
    if width:
        modifier = obj.modifiers.new('Softened edges', 'BEVEL')
        modifier.width = width
        modifier.segments = 2
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.modifier_apply(modifier=modifier.name)
    for face in obj.data.polygons:
        face.use_smooth = True
    modifier = obj.modifiers.new('Weighted normals', 'WEIGHTED_NORMAL')
    modifier.keep_sharp = True
    bpy.ops.object.modifier_apply(modifier=modifier.name)

def box(name, loc, size, material, bevel=.002):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc)
    obj = bpy.context.object
    obj.dimensions = size
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    attach(obj, name, material)
    soften(obj, bevel)
    return obj

def cylinder(name, loc, radius, depth, material, axis='Z', vertices=24, bevel=.001):
    rot = (math.pi/2, 0, 0) if axis == 'Y' else (0, math.pi/2, 0) if axis == 'X' else (0, 0, 0)
    bpy.ops.mesh.primitive_cylinder_add(vertices=vertices, radius=radius, depth=depth, location=loc, rotation=rot)
    obj = attach(bpy.context.object, name, material)
    soften(obj, bevel)
    return obj

def rod(name, start, end, radius, material):
    a, b = Vector(start), Vector(end)
    obj = cylinder(name, (a+b)/2, radius, (b-a).length, material, vertices=12, bevel=.0005)
    obj.rotation_euler = (b-a).to_track_quat('Z', 'Y').to_euler()
    return obj

def torus(name, loc, major, minor, material):
    bpy.ops.mesh.primitive_torus_add(major_segments=32, minor_segments=8,
        location=loc, rotation=(math.pi/2, 0, 0), major_radius=major, minor_radius=minor)
    obj = attach(bpy.context.object, name, material)
    for face in obj.data.polygons:
        face.use_smooth = True
    return obj

# Chassis and feet. The lowest face of each foot is exactly Z=0.
for x in (-.175, .175):
    for y in (-.135, .135):
        cylinder('Foot_%s_%s' % (x,y), (x,y,.009), .020, .018, rubber, vertices=16, bevel=.002)
box('Main_Base', (0,0,.043), (.420,.360,.060), dark, .006)
box('Base_Front_Inset', (0,-.181,.044), (.395,.006,.034), deep, .002)
box('Base_Left_Inset', (-.211,0,.045), (.005,.315,.030), deep, .002)
box('Base_Right_Inset', (.211,0,.045), (.005,.315,.030), deep, .002)

# Open back frame, two uprights, top crossbar and useful visible guide rails.
for x, name in ((-.184,'Left'),(.184,'Right')):
    box('Frame_%s_Upright' % name, (x,.112,.235), (.036,.036,.362), dark, .003)
    box('Frame_%s_Groove' % name, (x,.091,.235), (.008,.006,.324), deep, .001)
    cylinder('Vertical_Guide_%s' % name, (x*.825,.091,.230), .0045, .325, metal, bevel=.0005)
box('Frame_Top_Crossbar', (0,.112,.425), (.405,.036,.036), dark, .003)
box('Top_Crossbar_Groove', (0,.091,.425), (.370,.006,.008), deep, .001)
box('Gantry_Crossbar', (0,.071,.294), (.340,.029,.030), steel, .002)
box('Gantry_Front_Guide', (0,.054,.294), (.315,.006,.008), metal, .001)
for x, name in ((-.148,'Left'),(.148,'Right')):
    box('Gantry_%s_Slider' % name, (x,.070,.294), (.024,.042,.050), deep, .002)

# Build plate rides above the base and faces the viewer (-Y).
box('Bed_Support', (0,-.028,.082), (.306,.260,.016), deep, .003)
box('Build_Plate', (0,-.028,.094), (.296,.250,.014), metal, .002)
box('Build_Surface', (0,-.028,.103), (.282,.238,.006), bed, .001)
for x in (-.122,.122):
    for y in (-.127,.071):
        cylinder('Bed_Mount_%s_%s' % (x,y), (x,y,.108), .005, .004, deep, vertices=12, bevel=.0005)

# Stylized partially printed vase, made from rounded profile rings.
profile = [(.108,.017),(.110,.020),(.116,.024),(.125,.027),(.137,.029),
           (.148,.027),(.158,.023),(.168,.018),(.175,.017),(.178,.019),(.180,.019)]
segments = 24
vertices = []
for z, radius in profile:
    for i in range(segments):
        angle = 2*math.pi*i/segments
        vertices.append((.015+radius*math.cos(angle), -.006+radius*math.sin(angle), z))
faces = [tuple(reversed(range(segments)))]
for ring in range(len(profile)-1):
    for i in range(segments):
        j=(i+1)%segments
        faces.append((ring*segments+i,ring*segments+j,(ring+1)*segments+j,(ring+1)*segments+i))
faces.append(tuple((len(profile)-1)*segments+i for i in range(segments)))
mesh = bpy.data.meshes.new('Printed_Vase_Mesh')
mesh.from_pydata(vertices,[],faces)
mesh.update()
vase = bpy.data.objects.new('Printed_Teal_Vase', mesh)
bpy.context.collection.objects.link(vase)
attach(vase, 'Printed_Teal_Vase', teal)
vase.data.materials.append(teal_lite)
for face in vase.data.polygons:
    # Subtle layer bands make the small printed object easy to read.
    if face.center.z and int(face.center.z*1000) % 10 == 0:
        face.material_index = 1
    face.use_smooth = True

# X carriage, fan, nozzle and a restrained cyan accent.
box('Print_Head_Carriage', (.015,.038,.278), (.102,.046,.078), dark, .004)
box('Print_Head_Front', (.015,-.004,.269), (.084,.042,.086), deep, .005)
box('Print_Head_Accent', (.015,-.027,.294), (.058,.004,.006), teal, .001)
cylinder('Fan_Outer_Ring', (.015,-.026,.260), .023, .004, steel, axis='Y', bevel=.0007)
cylinder('Fan_Core', (.015,-.029,.260), .018, .003, deep, axis='Y', bevel=.0005)
cylinder('Fan_Hub', (.015,-.031,.260), .005, .004, metal, axis='Y', vertices=16, bevel=.0004)
for i in range(4):
    a = math.pi*i/2
    rod('Fan_Spoke_%d' % i, (.015,-.031,.260),
        (.015+.015*math.cos(a),-.031,.260+.015*math.sin(a)), .0012, steel)
box('Heater_Block', (.015,-.006,.217), (.029,.027,.018), metal, .002)
bpy.ops.mesh.primitive_cone_add(vertices=16, radius1=.0028, radius2=.009,
    depth=.018, location=(.015,-.006,.199))
nozzle = attach(bpy.context.object, 'Brass_Nozzle', brass)
soften(nozzle,.0005)

# Bracket and spool on top. Axis along Y so its rings face the front.
box('Spool_Mount', (-.107,.112,.447), (.022,.025,.046), steel, .002)
cylinder('Spool_Axle', (-.107,.105,.490), .008, .076, steel, axis='Y', vertices=16, bevel=.001)
cylinder('Orange_Filament_Coil', (-.107,.105,.490), .040, .040, hot, axis='Y', vertices=32, bevel=.001)
for offset, which in ((-.022,'Front'),(.022,'Back')):
    torus('Spool_%s_Rim' % which, (-.107,.105+offset,.490), .043, .003, deep)
    cylinder('Spool_%s_Hub' % which, (-.107,.105+offset,.490), .010, .004, deep, axis='Y', vertices=16, bevel=.0006)
    for i in range(6):
        angle=2*math.pi*i/6
        rod('Spool_%s_Spoke_%d' % (which,i),
            (-.107,.105+offset,.490),
            (-.107+.043*math.cos(angle),.105+offset,.490+.043*math.sin(angle)),
            .0025, deep)
for offset in (-.013,0,.013):
    torus('Filament_Rim_%s' % offset, (-.107,.105+offset,.490), .0398, .0011, hot_lite)

# Lightweight bowed feed tube, with all objects parented directly to Printer.
curve = bpy.data.curves.new('Filament_Feed_Curve', 'CURVE')
curve.dimensions = '3D'
curve.resolution_u = 12
curve.bevel_depth = .002
curve.bevel_resolution = 2
spline = curve.splines.new('BEZIER')
spline.bezier_points.add(3)
for point, co in zip(spline.bezier_points,
    [(-.107,.080,.481),(-.068,.060,.458),(.015,.045,.400),(.015,.040,.319)]):
    point.co = co
    point.handle_left_type = point.handle_right_type = 'AUTO'
tube = bpy.data.objects.new('Filament_Feed_Tube', curve)
bpy.context.collection.objects.link(tube)
attach(tube, tube.name, cream)

# Small front control panel and screen details, no text or branding.
box('Control_Panel', (.132,-.183,.074), (.116,.035,.060), deep, .004)
box('Control_Screen', (.122,-.203,.082), (.073,.004,.032), screen, .002)
for z, width in ((.090,.046),(.082,.032),(.074,.042)):
    box('Display_Line_%s' % z, (.116,-.206,z), (width,.002,.002), icon, .0005)
cylinder('Control_Knob', (.177,-.204,.081), .008, .006, metal, axis='Y', vertices=16, bevel=.001)

# Reject accidental cameras, lights or unparented model parts.
all_objects = list(bpy.context.scene.objects)
assert all(obj == root or obj.parent == root for obj in all_objects)
assert not any(obj.type in {'LIGHT','CAMERA'} for obj in all_objects)
bpy.context.view_layer.update()
points = []
for obj in root.children:
    if obj.type in {'MESH','CURVE'}:
        points.extend(obj.matrix_world @ Vector(v) for v in obj.bound_box)
lo = [min(v[i] for v in points) for i in range(3)]
hi = [max(v[i] for v in points) for i in range(3)]
dimensions = [hi[i]-lo[i] for i in range(3)]
assert abs(lo[2]) < 1e-6 and dimensions[0] <= .68 and dimensions[1] <= .60 and dimensions[2] <= .56, (lo, hi)
assert all(abs((hi[i]+lo[i])/2) < .02 for i in (0,1)), (lo,hi)

report = {'path':os.path.basename(OUTPUT),'bounds_min_m_xyz':lo,'bounds_max_m_xyz':hi,
          'dimensions_m_xyz':dimensions,'parts':len(root.children),
          'cameras_lights':0,'world':None}
with open(os.path.join(WORK,'printer-validation.json'),'w',encoding='utf-8') as f:
    json.dump(report,f,indent=2)
bpy.ops.object.select_all(action='DESELECT')
root.select_set(True)
bpy.context.view_layer.objects.active = root
prepare_portable_save()
bpy.ops.wm.save_as_mainfile(filepath=OUTPUT)
print('PRINTER_READY',json.dumps(report),flush=True)
