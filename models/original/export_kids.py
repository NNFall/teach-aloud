
import bpy
import math
import json
import struct
from mathutils import Vector
from pathlib import Path

import argparse
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from kid_geometry import (capsule, line, own, remove, remove_prefixes, rename_material, rounded_box, simple_material, sphere)
from max_character import build_max_face, build_max_hair, build_max_outfit, max_face_depth, MAX_EYE_Z, MAX_EYE_X, MAX_MOUTH_Z
from model_utils import output_directory, prepare_portable_save

PROJECT = Path(__file__).resolve().parents[2]
arguments = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
source_parser = argparse.ArgumentParser(add_help=False)
source_parser.add_argument("--character", choices=("Leo", "Max"))
source_parser.add_argument("--source", type=Path, default=Path(__file__).resolve().parent / "Leo.blend")
source_options, _ = source_parser.parse_known_args(arguments)
SOURCE = source_options.source.resolve()
MODELS = output_directory() / "rigs"
ASSETS = output_directory() / "kids"
MODELS.mkdir(parents=True, exist_ok=True)
ASSETS.mkdir(parents=True, exist_ok=True)

def make_pivot(name, parent, absolute_position):
    obj = bpy.data.objects.new(name, None)
    bpy.context.collection.objects.link(obj)
    obj.empty_display_type = "PLAIN_AXES"
    obj.empty_display_size = .035
    obj.parent = parent
    bpy.context.view_layer.update()
    obj.location = Vector(absolute_position) - parent.matrix_world.translation
    obj.rotation_euler = (0, 0, 0)
    obj.scale = (1, 1, 1)
    bpy.context.view_layer.update()
    return obj


def face_depth(x,z):
    # Approximate the front of the stylized, gently tapered head ellipsoid.
    ratio = max(.01, 1-(x/.132)**2-((z-1.22)/.14)**2)
    return -.112*math.sqrt(ratio)

def setup_leo_palette():
    rename_material("Eyes · warm white",(.98,.955,.88))
    rename_material("Eyes · dark brown",(.115,.058,.031))
    rename_material("Hoodie · sky blue",(.10,.43,.70))
    rename_material("Hoodie · seams",(.26,.64,.82))
    rename_material("Hoodie · rib knit",(.065,.285,.48))
    rename_material("Hair · chestnut",(.15,.061,.029))
    rename_material("Hair · warm strands",(.215,.096,.047))
    rename_material("Sneakers · denim",(.075,.15,.22))


def build_leo_hair():
    remove_prefixes(("Hair lock ",))
    cap = bpy.data.objects["Chestnut hair cap"]
    cap.scale.x = .94
    cap.scale.y = .98
    for vertex in cap.data.vertices:
        front = max(0, min(1, (-vertex.co.y-.015)/.10))
        if vertex.co.z < 1.310:
            vertex.co.z += (1.310-vertex.co.z)*front
    hair = bpy.data.materials["Hair · chestnut"]
    strand = bpy.data.materials["Hair · warm strands"]
    locks = [
        ((-.087,-.077,1.306),(.025,.018,.043),-.25),
        ((-.055,-.095,1.318),(.031,.018,.047),-.34),
        ((-.015,-.105,1.325),(.033,.017,.046),-.40),
        (( .028,-.101,1.327),(.033,.017,.043),-.43),
        (( .070,-.085,1.314),(.028,.017,.040),-.38),
    ]
    for index, (loc, scale, rotation) in enumerate(locks, 1):
        loc = (loc[0], loc[1], loc[2]+.022)
        scale = (scale[0], scale[1], scale[2]*.72)
        lock = sphere("Face hair lock %d" % index, loc, scale, strand if index in (2,4) else hair)
        lock.rotation_euler[1] = rotation
    for sign in (-1, 1):
        x = sign*.074
        line("Face hair sheen %s" % sign, [(x*.75,-.080,1.362),
            (x,-.100,1.341),(x*1.04,-.102,1.323)], .0011, strand)


def skin_patch(name,cx,cz,rx,rz,material):
    # The patch follows the head rather than floating over it.
    seg=32
    verts=[(cx,face_depth(cx,cz)-.001,cz)]
    for i in range(seg):
        theta=2*math.pi*i/seg
        x=cx+rx*math.cos(theta)
        z=cz+rz*math.sin(theta)
        verts.append((x,face_depth(x,z)-.001,z))
    faces=[(0,i+1,(i+1)%seg+1) for i in range(seg)]
    mesh=bpy.data.meshes.new(name+" mesh")
    mesh.from_pydata(verts,[],faces)
    mesh.update()
    obj=bpy.data.objects.new(name,mesh)
    bpy.context.collection.objects.link(obj)
    return own(obj,name,material)

def lid_strip(name, x, eye_y, z, sign, material):
    # The eye group squashes vertically for blinks; this remains a soft upper lid.
    return line(name,[(x-.025,eye_y+sign*.30*(-.025)-.010,z-.012),
                      (x,eye_y-.012,z-.003),
                      (x+.025,eye_y+sign*.30*.025-.010,z-.012)],.002,material)

def build_leo_face():
    remove_prefixes(("Ear.","Ear inner.","Eye white.","Iris.","Eye catchlight.","Eyebrow.","Nose","Gentle smile"))
    head=bpy.data.objects["Head"]
    head.scale=(.132,.112,.14)
    head.location.z=1.22
    # Narrow the chin subtly, retaining the shared approved silhouette.
    for vertex in head.data.vertices:
        if vertex.co.z < 0:
            vertex.co.x *= 1-.04*min(1,-vertex.co.z)
    skin=bpy.data.materials["Skin · warm peach"]
    inner=bpy.data.materials["Skin · ear inner"]
    white=bpy.data.materials["Eyes · warm white"]
    iris=bpy.data.materials["Eyes · dark brown"]
    glint=bpy.data.materials["Eyes · catchlight"]
    hair=bpy.data.materials["Hair · chestnut"]
    blush=simple_material("Face · gentle blush",(.80,.43,.365))
    pupil=simple_material("Eyes · pupils",(.025,.018,.014),.45)
    for anatomy,sign in (("L",1),("R",-1)):
        sphere("Face ear."+anatomy,(sign*.128,.003,1.218),(.023,.020,.032),skin)
        sphere("Face ear inner."+anatomy,(sign*.143,-.013,1.218),(.007,.005,.018),inner,24,16)
        x=sign*.052
        z=1.244
        eye_y=face_depth(x,z)-.002
        angle=sign*.30
        eye=sphere("Face eye white."+anatomy,(x,eye_y,z),(.026,.0055,.020),white,40,24)
        eye.rotation_euler[2]=angle
        pupil_y=eye_y-.009
        i=sphere("Face iris."+anatomy,(x,pupil_y,z),(.0105,.0045,.0125),iris)
        i.rotation_euler[2]=angle
        d=sphere("Face pupil."+anatomy,(x,pupil_y-.004,z),(.0052,.003,.008),pupil)
        d.rotation_euler[2]=angle
        sphere("Face glint 1."+anatomy,(x-.003,pupil_y-.007,1.250),(.0032,.002,.0035),glint,20,12)
        sphere("Face glint 2."+anatomy,(x+.003,pupil_y-.006,1.240),(.0015,.0015,.0017),glint,16,8)
        # Upper lashes are fine warm-brown curves, matching the hair.
        line("Face eye line."+anatomy,[(x-.025,eye_y+sign*.30*(-.025)-.008,1.254),
             (x,eye_y-.010,1.263),(x+.025,eye_y+sign*.30*(.025)-.008,1.254)],.00115,hair)
        lid_strip("Face lid."+anatomy,x,eye_y,1.269,sign,skin)
        brow_y=face_depth(x,1.285)-.005
        brow_peak=1.287
        line("Face brow."+anatomy,[(x-.024,brow_y+sign*.30*(-.024),1.280),
             (x,brow_y-.002,brow_peak),(x+.023,brow_y+sign*.30*.023,1.281)],.0023,hair)
        cheek_x=sign*.081
        cheek_z=1.197
        skin_patch("Face cheek."+anatomy,cheek_x,cheek_z,.013,.0052,blush)
    nose_y=face_depth(0,1.204)-.0015
    sphere("Face nose",(0,nose_y,1.204),(.008,.0055,.0095),skin,24,16)
    mouth=bpy.data.materials["Smile"]
    line("Face mouth smile",[(-.021,face_depth(-.021,1.165)-.002,1.165),
         (0,face_depth(0,1.159)-.002,1.159),(.021,face_depth(.021,1.165)-.002,1.165)],.00135,mouth)
    skin_patch("Face mouth open",0,1.160,.011,.0014,mouth)

def add_leo_clothing_details():
    shade=bpy.data.materials["Hoodie · rib knit"]
    seam=bpy.data.materials["Hoodie · seams"]
    fabric=bpy.data.materials["Hoodie · sky blue"]
    neck=bpy.data.objects["Neck"]
    neck.scale.x*=.72
    neck.scale.y*=.72
    sphere("Clothing soft neck collar",(0,-.004,1.033),(.090,.072,.036),shade)
    torso=bpy.data.objects["Hoodie torso"]
    torso.scale.x*=.96
    bpy.data.objects["Ribbed sweatshirt hem"].scale.x*=.96
    # A discreet kangaroo pocket and small shoulder seams add readable detail.
    line("Clothing pocket seam",[(-.115,-.112,.787),(-.103,-.113,.744),
         (0,-.115,.733),(.103,-.113,.744),(.115,-.112,.787)],.0018,shade)
    line("Clothing pocket hem",[(-.087,-.113,.789),(0,-.115,.795),(.087,-.113,.789)],.0012,seam)
    for side,sign in (("L",-1),("R",1)):
        sole=bpy.data.objects["Sole."+side]
        sole.scale.z*=.70
        sole.location.z=.024
        # Color accents sit on the outside of each shoe, and move with the foot.
        for j,yy in enumerate((-.070,-.042,-.014),1):
            boxobj=rounded_box("Shoe accent %d.%s"%(j,side),
                (sign*.064,yy+(0 if sign<0 else .013),.097),(.005,.014,.026),.002,seam)
        line("Clothing shoulder seam."+side,[(sign*.14,-.080,.986),
             (sign*.17,-.061,.955),(sign*.18,-.045,.928)],.0011,seam)


def build_articulated_parts():
    hoodie = bpy.data.materials["Hoodie · sky blue"]
    pants = bpy.data.materials["Trousers · deep navy"]
    for source_side, sign in (("L",-1),("R",1)):
        remove("Relaxed sleeve." + source_side)
        remove("Trouser leg." + source_side)
        shoulder=(sign*.174,.006,.977)
        elbow=(sign*.220,-.002,.847)
        wrist=(sign*.251,-.025,.688)
        for obj in bpy.context.scene.objects:
            if obj.name.endswith("."+source_side) and obj.name.startswith(("Cuff.","Palm.","Finger ","Thumb.")):
                obj.location.z-=.030
        capsule("Upper sleeve."+source_side, shoulder, elbow, .053, hoodie, .015)
        capsule("Lower sleeve."+source_side, elbow, wrist, .050, hoodie, .012)
        sphere("Elbow joint."+source_side, elbow, (.051,.051,.051), hoodie)
        x=sign*.089
        yy=.004+(0 if sign<0 else .013)
        rounded_box("Upper trouser leg."+source_side, (x,yy,.5125), (.135,.151,.245), .032, pants)
        rounded_box("Lower trouser leg."+source_side, (x,yy,.2625), (.135,.151,.255), .032, pants)
        sphere("Knee joint."+source_side, (x,yy,.39), (.067,.074,.050), pants)


def classify(name, pivots):
    if name.startswith("Face mouth smile"):
        return pivots["MouthSmile"]
    if name.startswith("Face mouth open"):
        return pivots["MouthOpen"]
    if name.startswith(("Face eye white.","Face eye line.")):
        return pivots["Eye"+name[-1]]
    if name.startswith(("Face iris.","Face pupil.","Face glint ")):
        return pivots["Pupil"+name[-1]]
    if name.startswith("Face lid."):
        return pivots["Lid"+name[-1]]
    if name.startswith("Face brow."):
        return pivots["Brow"+name[-1]]
    head_prefixes=("Face ","Chestnut hair cap")
    if name in {"Head original","Neck"} or name.startswith(head_prefixes):
        return pivots["Head"]
    source_side=None
    if name.endswith(".L"):
        source_side="L"
    elif name.endswith(".R"):
        source_side="R"
    elif name.startswith("Lace L "):
        source_side="L"
    elif name.startswith("Lace R "):
        source_side="R"
    anatomy={"L":"R","R":"L"}.get(source_side)
    if anatomy:
        if name.startswith(("Upper sleeve.","Elbow joint.","Jacket upper detail ")):
            return pivots["Arm"+anatomy]
        if name.startswith(("Lower sleeve.","Cuff.","Jacket cuff detail ")):
            return pivots["Elbow"+anatomy]
        if name.startswith(("Palm.","Finger ","Thumb.")):
            return pivots["Hand"+anatomy]
        if name.startswith(("Upper trouser leg.","Knee joint.","Trouser pocket ")):
            return pivots["Leg"+anatomy]
        if name.startswith(("Lower trouser leg.","Trouser hem.")):
            return pivots["Knee"+anatomy]
        if name.startswith(("Sole.","Shoe.","Shoe accent ","Toe cap.","Lace ")):
            return pivots["Foot"+anatomy]
    return pivots["Body"]

def aggregate_by_pivot_and_material(source_objects,pivots):
    bpy.context.view_layer.update()
    depsgraph = bpy.context.evaluated_depsgraph_get()
    combined={}
    for obj in source_objects:
        if obj.type not in {"MESH","CURVE"}:
            continue
        if not obj.data.materials:
            raise RuntimeError("Missing material: " + obj.name)
        pivot = classify(obj.name,pivots)
        eval_obj=obj.evaluated_get(depsgraph)
        mesh=eval_obj.to_mesh()
        if mesh is None:
            raise RuntimeError("Cannot evaluate " + obj.name)
        matrix=pivot.matrix_world.inverted() @ obj.matrix_world
        vertex_maps = {}
        for poly in mesh.polygons:
            index=min(poly.material_index,len(obj.data.materials)-1)
            material=obj.data.materials[index]
            key=(pivot.name,material.name)
            if key not in combined:
                combined[key]={"vertices":[],"faces":[],"smooth":[],"material":material,"pivot":pivot}
            group=combined[key]
            vertex_map = vertex_maps.setdefault(key, {})
            face = []
            for i in poly.vertices:
                if i not in vertex_map:
                    vertex_map[i] = len(group["vertices"])
                    group["vertices"].append(tuple(matrix @ mesh.vertices[i].co))
                face.append(vertex_map[i])
            group["faces"].append(tuple(face))
            group["smooth"].append(poly.use_smooth)
        eval_obj.to_mesh_clear()
    for obj in source_objects:
        if obj.type in {"MESH","CURVE"}:
            bpy.data.objects.remove(obj,do_unlink=True)
    for (pivot_name, material_name), group in combined.items():
        mesh=bpy.data.meshes.new(pivot_name+" | "+material_name)
        mesh.from_pydata(group["vertices"], [], group["faces"])
        mesh.update()
        for polygon, smooth in zip(mesh.polygons,group["smooth"]):
            polygon.use_smooth=smooth
        mesh.materials.append(group["material"])
        obj=bpy.data.objects.new(pivot_name+" | "+material_name,mesh)
        bpy.context.collection.objects.link(obj)
        obj.parent=group["pivot"]
        obj.location=(0,0,0)
        obj.rotation_euler=(0,0,0)
        obj.scale=(1,1,1)
    return combined

def inspect_glb(path):
    with open(path,"rb") as f:
        header=f.read(12)
        magic,version,total=struct.unpack("<4sII",header)
        assert magic==b"glTF" and version==2
        n,kind=struct.unpack("<I4s",f.read(8))
        assert kind==b"JSON"
        doc=json.loads(f.read(n).decode("utf-8").rstrip(" \t\r\n\x00"))
    nodes={n["name"]:n for n in doc["nodes"] if "name" in n}
    expected=["Body","Head","ArmL","ArmR","ElbowL","ElbowR","HandL","HandR","GripL","GripR","LegL","LegR","KneeL","KneeR","FootL","FootR","EyeL","EyeR","PupilL","PupilR","LidL","LidR","BrowL","BrowR","MouthSmile","MouthOpen"]
    for name in expected:
        assert name in nodes, (path,name)
        node=nodes[name]
        assert node.get("rotation",[0,0,0,1]) == [0,0,0,1],(name,node)
        assert node.get("scale",[1,1,1]) == [1,1,1],(name,node)
        assert "mesh" not in node,(name,node)
    print("GLB_OK",path,"nodes",len(doc["nodes"]),"meshes",len(doc.get("meshes",[])),"materials",len(doc.get("materials",[])))
    for name in expected:
        print("PIVOT",name,nodes[name].get("translation",[0,0,0]))
    return doc

def build(character):
    bpy.ops.wm.open_mainfile(filepath=str(SOURCE))
    root=bpy.data.objects["Leo"]
    root.name=character
    root["face_godot"]="+Z"
    root["up_godot"]="+Y"
    root["nominal_height_m"]=1.4
    if character == "Max":
        build_articulated_parts()
        build_max_face()
        build_max_hair()
        build_max_outfit()
        eye_distance, eye_height, mouth_height = MAX_EYE_X, MAX_EYE_Z, MAX_MOUTH_Z
        depth = max_face_depth
    else:
        setup_leo_palette()
        build_leo_hair()
        build_leo_face()
        add_leo_clothing_details()
        build_articulated_parts()
        eye_distance, eye_height, mouth_height = .052, 1.244, 1.160
        depth = face_depth
    bpy.data.objects["Head"].name = "Head original"
    source_objects=[obj for obj in bpy.context.scene.objects if obj.type in {"MESH","CURVE"}]
    pivots={}
    pivots["Body"]=make_pivot("Body",root,(0,0,.65))
    pivots["Head"]=make_pivot("Head",pivots["Body"],(0,0,1.05))
    pivots["MouthSmile"]=make_pivot("MouthSmile",pivots["Head"],(0,depth(0,mouth_height)-.002,mouth_height))
    pivots["MouthOpen"]=make_pivot("MouthOpen",pivots["Head"],(0,depth(0,mouth_height)-.001,mouth_height))
    for anatomy,sign in (("L",1),("R",-1)):
        eye_x=sign*eye_distance
        eye_y=depth(eye_x,eye_height)-.002
        pivots["Eye"+anatomy]=make_pivot("Eye"+anatomy,pivots["Head"],(eye_x,eye_y,eye_height))
        pivots["Pupil"+anatomy]=make_pivot("Pupil"+anatomy,pivots["Eye"+anatomy],(eye_x,eye_y-.009,eye_height))
        pivots["Lid"+anatomy]=make_pivot("Lid"+anatomy,pivots["Head"],(eye_x,eye_y-.015,eye_height+.025))
        pivots["Brow"+anatomy]=make_pivot("Brow"+anatomy,pivots["Head"],(eye_x,depth(eye_x,eye_height+.041)-.005,eye_height+.041))
        pivots["Arm"+anatomy]=make_pivot("Arm"+anatomy,pivots["Body"],(sign*.174,.006,.977))
        pivots["Elbow"+anatomy]=make_pivot("Elbow"+anatomy,pivots["Arm"+anatomy],(sign*.220,-.002,.847))
        pivots["Hand"+anatomy]=make_pivot("Hand"+anatomy,pivots["Elbow"+anatomy],(sign*.251,-.025,.688))
        pivots["Grip"+anatomy]=make_pivot("Grip"+anatomy,pivots["Hand"+anatomy],(sign*.253,-.055,.641))
        y=.004+(0 if sign<0 else .013)
        pivots["Leg"+anatomy]=make_pivot("Leg"+anatomy,root,(sign*.089,y,.61))
        pivots["Knee"+anatomy]=make_pivot("Knee"+anatomy,pivots["Leg"+anatomy],(sign*.089,y,.39))
        pivots["Foot"+anatomy]=make_pivot("Foot"+anatomy,pivots["Knee"+anatomy],(sign*.089,y,.14))
    groups=aggregate_by_pivot_and_material(source_objects,pivots)
    bpy.context.view_layer.update()
    for obj in bpy.context.scene.objects:
        obj.select_set(False)
    root.select_set(True)
    bpy.context.view_layer.objects.active=root
    prepare_portable_save()
    bpy.ops.wm.save_as_mainfile(filepath=str(MODELS/(character.lower()+"-rig.blend")))
    bpy.ops.export_scene.gltf(filepath=str(ASSETS/(character.lower()+".glb")),export_format="GLB",
                              export_yup=True,export_apply=True,export_animations=False,export_extras=True,
                              export_cameras=False,export_lights=False)
    doc=inspect_glb(ASSETS/(character.lower()+".glb"))
    print("EXPORT_FINISHED",character,"grouped_meshes",len(groups))

for character in ((source_options.character,) if source_options.character else ("Leo", "Max")):
    build(character)
