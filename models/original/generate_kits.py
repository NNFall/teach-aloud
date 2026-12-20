import bpy
import math
from mathutils import Vector
from pathlib import Path

import argparse
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from model_utils import output_directory, prepare_portable_save

HERE=output_directory()
HERE.mkdir(parents=True, exist_ok=True)
bpy.ops.object.select_all(action='SELECT')
bpy.ops.object.delete(use_global=False)
bpy.context.scene.unit_settings.system='METRIC'
bpy.context.scene.unit_settings.scale_length=1.0

def mat(name,color,roughness=.76,metallic=0):
    m=bpy.data.materials.new(name)
    m.diffuse_color=(*color,1)
    m.use_nodes=True
    b=m.node_tree.nodes.get('Principled BSDF')
    b.inputs['Base Color'].default_value=(*color,1)
    b.inputs['Roughness'].default_value=roughness
    b.inputs['Metallic'].default_value=metallic
    return m

birch=mat('Birch · pale warm wood',(.72,.58,.40))
birch_light=mat('Birch · shelf face',(.83,.71,.52))
birch_back=mat('Birch · back panel',(.79,.70,.55))
teal=mat('Storage · turquoise',(.07,.53,.53))
mustard=mat('Storage · mustard',(.88,.58,.13))
navy=mat('Storage · dark navy',(.055,.15,.23))
white=mat('Storage · soft white',(.87,.86,.78))
coral=mat('Storage · coral',(.87,.33,.23))
label_bg=mat('Labels · ivory',(.96,.95,.85))
ink=mat('Labels · deep blue ink',(.035,.10,.14))
tray_insert=mat('Tray lining · soft warm gray',(.41,.44,.40))
beam_gray=mat('Beams · warm gray',(.58,.61,.58))
beam_blue=mat('Beams · ocean blue',(.09,.36,.53))
beam_red=mat('Beams · coral',(.82,.19,.12))
tire=mat('Wheels · rubber',(.035,.052,.061))
hub=mat('Wheels · pale hubs',(.69,.73,.68))
motor_white=mat('Motors · light gray',(.79,.82,.79))
motor_dark=mat('Motors · charcoal caps',(.16,.22,.24))
pcb=mat('Circuit board · teal',(.025,.35,.30))
chip=mat('Circuit board · black chip',(.035,.053,.055))
gold=mat('Circuit board · gold pins',(.82,.55,.13),.42,.4)
metal=mat('Tool shafts · brushed metal',(.56,.64,.65),.37,.6)

root=bpy.data.objects.new('Kits',None)
bpy.context.collection.objects.link(root)
root.empty_display_type='PLAIN_AXES'
root.empty_display_size=.18
root['description']='Robotics classroom storage; front -Y, up +Z, origin at floor.'
root['nominal_cabinet_width_m']=1.3
root['nominal_cabinet_depth_m']=.4
root['nominal_cabinet_height_m']=1.65

def own(obj,name,material):
    obj.name=name
    obj.parent=root
    obj.data.materials.append(material)
    return obj

def box(name,loc,size,radius,material):
    bpy.ops.mesh.primitive_cube_add(size=1,location=loc)
    obj=own(bpy.context.object,name,material)
    obj.dimensions=size
    bpy.ops.object.transform_apply(location=False,rotation=False,scale=True)
    bevel=obj.modifiers.new('Softened edges','BEVEL')
    bevel.width=radius
    bevel.segments=3
    obj.modifiers.new('Weighted normals','WEIGHTED_NORMAL')
    return obj

def sphere(name,loc,scale,material):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=24,ring_count=14,location=loc)
    obj=own(bpy.context.object,name,material)
    obj.scale=scale
    for p in obj.data.polygons:
        p.use_smooth=True
    return obj

def cylinder(name,loc,radius,depth,material,orientation='Z'):
    bpy.ops.mesh.primitive_cylinder_add(vertices=24,radius=radius,depth=depth,location=loc)
    obj=own(bpy.context.object,name,material)
    if orientation=='Y':
        obj.rotation_euler[0]=math.pi/2
    bevel=obj.modifiers.new('Softened ends','BEVEL')
    bevel.width=.002
    bevel.segments=3
    obj.modifiers.new('Weighted normals','WEIGHTED_NORMAL')
    return obj

def text_mesh(name,body,loc,size,material):
    curve=bpy.data.curves.new(name,'FONT')
    curve.body=body
    curve.align_x='CENTER'
    curve.align_y='CENTER'
    curve.size=size
    curve.extrude=.0007
    obj=bpy.data.objects.new(name,curve)
    bpy.context.collection.objects.link(obj)
    obj.location=loc
    obj.rotation_euler=(math.pi/2,0,0)
    obj.parent=root
    curve.materials.append(material)
    bpy.ops.object.select_all(action='DESELECT')
    obj.select_set(True)
    bpy.context.view_layer.objects.active=obj
    bpy.ops.object.convert(target='MESH')
    return obj

def bin(name,label,x,y,z,width,depth,colour):
    t=.012
    front=y-depth/2
    # Low front and taller back make the stored parts visible.
    box(name+' bottom',(x,y,z+.009),(width,depth,.018),.005,colour)
    # A shallow insert physically supports the parts near the open rim.
    box(name+' internal insert',(x,y,z+.129),(width-.028,depth-.028,.014),.003,tray_insert)
    box(name+' left',(x-width/2+t/2,y,z+.085),(t,depth,.17),.004,colour)
    box(name+' right',(x+width/2-t/2,y,z+.085),(t,depth,.17),.004,colour)
    box(name+' back',(x,y+depth/2-t/2,z+.085),(width,t,.17),.004,colour)
    box(name+' front',(x,front+t/2,z+.069),(width,t,.138),.005,colour)
    box(name+' label plate',(x,front-.002,z+.072),(.312,.009,.071),.009,label_bg)
    text_mesh(name+' label',label,(x,front-.0075,z+.073),.050,ink)
    # Short rounded handle complements the label but does not touch it.
    box(name+' pull handle',(x,front-.006,z+.126),(.085,.012,.014),.006,ink)

def beam(name,loc,length,width,thickness,holes,material,angle=0):
    # Each ring is real mesh geometry with a through-hole, not a painted circle.
    segments=16
    pitch=length/holes
    radius=min(width*.31,pitch*.27)
    vertices=[]
    faces=[]
    for h in range(holes):
        cx=-length/2+(h+.5)*pitch
        off=len(vertices)
        for layer in (0,1):
            zz=(-thickness/2,thickness/2)[layer]
            for ring in (0,1):
                for i in range(segments):
                    a=2*math.pi*i/segments
                    c,s=math.cos(a),math.sin(a)
                    if ring==0:
                        fac=min(pitch/2/max(abs(c),1e-8),width/2/max(abs(s),1e-8))
                    else:
                        fac=radius
                    vertices.append((cx+fac*c,fac*s,zz))
        # indices: bottom outer, bottom inner, top outer, top inner
        for i in range(segments):
            j=(i+1)%segments
            bo,bi,to,ti=off,off+segments,off+2*segments,off+3*segments
            faces.extend([(to+i,to+j,ti+j,ti+i),
                          (bo+j,bo+i,bi+i,bi+j),
                          (bi+i,ti+i,ti+j,bi+j),
                          (bo+i,bo+j,to+j,to+i)])
    mesh=bpy.data.meshes.new(name+' perforated mesh')
    mesh.from_pydata(vertices,[],faces)
    mesh.update()
    obj=bpy.data.objects.new(name,mesh)
    bpy.context.collection.objects.link(obj)
    obj.location=loc
    obj.rotation_euler[2]=angle
    own(obj,name,material)
    obj.data.materials.append(motor_dark)
    for i,polygon in enumerate(obj.data.polygons):
        if i%4==2:
            polygon.material_index=1
    bevel=obj.modifiers.new('Beam edge bevel','BEVEL')
    bevel.width=.0012
    bevel.segments=2
    return obj

def wheel(name,x,y,z,r=.056):
    bpy.ops.mesh.primitive_torus_add(major_segments=32,minor_segments=12,location=(x,y,z),major_radius=r*.70,minor_radius=r*.30)
    obj=own(bpy.context.object,name+' tyre',tire)
    obj.rotation_euler[0]=math.pi/2
    for p in obj.data.polygons:
        p.use_smooth=True
    cylinder(name+' hub',(x,y-.003,z),r*.48,r*.48,hub,'Y')
    cylinder(name+' axle',(x,y-r*.27,z),r*.12,.005,motor_dark,'Y')

def motor(name,x,y,z,scale=1):
    # z is base height.
    box(name+' body',(x,y,z+.041*scale),(.106*scale,.075*scale,.082*scale),.012*scale,motor_white)
    box(name+' stripe',(x,y-.039*scale,z+.041*scale),(.070*scale,.005,.014*scale),.002,beam_gray)
    cylinder(name+' drive',(x,y-.044*scale,z+.048*scale),.024*scale,.015*scale,motor_dark,'Y')
    cylinder(name+' axle',(x,y-.054*scale,z+.048*scale),.009*scale,.008*scale,hub,'Y')

def circuit_board(x,y,z):
    box('Arduino-style board',(x,y,z),(.125,.075,.009),.004,pcb)
    box('Board microcontroller',(x+.003,y,z+.008),(.050,.027,.008),.002,chip)
    box('Board USB socket',(x-.057,y,z+.012),(.021,.022,.018),.002,metal)
    for side in (-1,1):
        box('Pin header',(x,y+side*.029,z+.009),(.094,.008,.008),.001,chip)
        for i in range(8):
            cylinder('Golden header pin',(x-.04+i*.0115,y+side*.029,z+.016),.0022,.010,gold)
    for dx,dy in [(-.038,-.012),(.043,.008),(.035,-.009)]:
        cylinder('Board component',(x+dx,y+dy,z+.009),.004,.008,motor_white)

# A five-level birch shelf, with the bottom of its sides exactly on the floor.
box('Cabinet back',(0,.193,.825),(1.24,.014,1.58),.004,birch_back)
for sign in (-1,1):
    box('Cabinet side',(sign*.635,0,.825),(.03,.40,1.65),.005,birch)
for index,z in enumerate((.065,.445,.825,1.205,1.635),1):
    box('Birch shelf %d' % index,(0,0,z),(1.25,.39,.03),.005,birch_light)

# Two containers on each upper tier, a larger electronics tray below.
bin('Technic tray','Technic',-.300,-.045,1.221,.51,.30,mustard)
bin('SPIKE tray','SPIKE',.300,-.008,1.221,.51,.30,teal)
bin('EV3 tray','EV3',-.300,-.008,.841,.51,.30,navy)
bin('WeDo tray','WeDo',.300,-.075,.841,.51,.30,coral)
bin('Arduino tray','Arduino',-.300,-.045,.461,.51,.30,white)

# Parts peeking from the open trays.
beam('Technic beam A',(-.31,-.075,1.364),.31,.036,.014,7,beam_gray,.12)
beam('Technic beam B',(-.33,.012,1.364),.24,.034,.014,6,beam_red,-.17)
beam('Technic beam C',(-.28,.070,1.364),.22,.034,.014,5,beam_blue,.10)
motor('SPIKE motor 1',.19,-.040,1.357,.79)
motor('SPIKE motor 2',.39,.015,1.357,.74)
beam('SPIKE beam',(.30,.085,1.364),.29,.033,.014,7,beam_gray,-.11)
motor('EV3 motor',-.395,-.035,.977,.88)
wheel('EV3 wheel',-.19,-.04,1.024,.047)
beam('EV3 beam',(-.28,.078,.984),.26,.033,.014,6,beam_gray,.09)
beam('WeDo beam A',(.30,-.10,.984),.28,.033,.014,7,beam_blue,.12)
beam('WeDo beam B',(.32,-.02,.984),.24,.033,.014,6,beam_red,-.14)
wheel('WeDo wheel',.19,.015,1.017,.040)
circuit_board(-.30,-.065,.602)
beam('Electronics beam',(-.31,.050,.604),.25,.032,.014,6,beam_gray,.08)

# Neatly arranged extras on the two open shelves.
motor('Spare motor A',.19,-.025,.461,.82)
motor('Spare motor B',.40,.035,.461,.75)
beam('Shelf spare beam',(.30,.105,.477),.29,.034,.014,7,beam_blue,.02)
wheel('Large spare wheel',-.42,-.025,.138,.061)
wheel('Small spare wheel',-.22,-.015,.121,.045)
motor('Bottom shelf motor',-.02,.02,.081,.95)
beam('Bottom shelf beam',(.12,.07,.092),.27,.033,.014,7,beam_red,.05)
box('Tool stand',(.40,-.015,.123),(.15,.115,.084),.015,navy)
for i,(x,col) in enumerate(((.365,coral),(.435,mustard)),1):
    cylinder('Screwdriver %d shaft'%i,(x,-.015,.212),.004,.13,metal)
    cylinder('Screwdriver %d handle'%i,(x,-.015,.305),.013,.09,col)
    sphere('Screwdriver %d end'%i,(x,-.015,.35),(.013,.013,.012),col)

for obj in bpy.context.scene.objects:
    obj.select_set(False)
root.select_set(True)
bpy.context.view_layer.objects.active=root
for material in list(bpy.data.materials):
    if material.users==0 or material.name in {'Material','Dots Stroke'}:
        bpy.data.materials.remove(material)
prepare_portable_save()
bpy.ops.wm.save_as_mainfile(filepath=str(HERE/'Kits.generated.blend'))
print('KITS_ASSET',HERE/'Kits.generated.blend')
