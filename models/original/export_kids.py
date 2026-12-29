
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
from kid_geometry import build_hands, rename_material, set_colors
from kid_portraits import build_portrait, build_hair, max_face_depth, MAX_EYE_Z, MAX_EYE_X, MAX_MOUTH_Z
from max_character import build_max_outfit
from leo_character import build_leo_outfit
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
    # Keep Leo's original expression pivot depths independent of the sculpt.
    ratio = max(.01, 1-(x/.132)**2-((z-1.22)/.14)**2)
    return -.112*math.sqrt(ratio)

def setup_leo_palette():
    rename_material("Hoodie · sky blue",(.10,.43,.70))
    rename_material("Hoodie · seams",(.26,.64,.82))
    rename_material("Hoodie · rib knit",(.065,.285,.48))
    rename_material("Sneakers · denim",(.075,.15,.22))


def classify(name, pivots):
    if name.startswith("Face mouth smile"):
        return pivots["MouthSmile"]
    if name.startswith("Face mouth open"):
        return pivots["MouthOpen"]
    if name.startswith(("Face eye white.","Face eye line.")):
        return pivots["Eye"+name[-1]]
    if name.startswith(("Face iris.","Face pupil.","Face glint ")):
        return pivots["Pupil"+name[-1]]
    if name.startswith("Face blink."):
        return pivots["Blink"+name[-1]]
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
        paint = mesh.color_attributes.get("Color")
        vertex_maps = {}
        for poly in mesh.polygons:
            index=min(poly.material_index,len(obj.data.materials)-1)
            material=obj.data.materials[index]
            key=(pivot.name,material.name)
            if key not in combined:
                combined[key]={"vertices":[],"faces":[],"smooth":[],"colors":[],"painted":False,"material":material,"pivot":pivot}
            group=combined[key]
            vertex_map = vertex_maps.setdefault(key, {})
            face = []
            for i in poly.vertices:
                if i not in vertex_map:
                    vertex_map[i] = len(group["vertices"])
                    group["vertices"].append(tuple(matrix @ mesh.vertices[i].co))
                    if paint is not None:
                        group["painted"] = True
                        group["colors"].append(tuple(paint.data[i].color[:3]))
                    else:
                        group["colors"].append((1,1,1))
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
        if group["painted"]:
            set_colors(mesh, group["colors"])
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
    expected=["Body","Head","ArmL","ArmR","ElbowL","ElbowR","HandL","HandR","GripL","GripR","LegL","LegR","KneeL","KneeR","FootL","FootR","EyeL","EyeR","PupilL","PupilR","LidL","LidR","BlinkL","BlinkR","BrowL","BrowR","MouthSmile","MouthOpen"]
    for name in expected:
        assert name in nodes, (path,name)
        node=nodes[name]
        assert node.get("rotation",[0,0,0,1]) == [0,0,0,1],(name,node)
        assert node.get("scale",[1,1,1]) == [1,1,1],(name,node)
        assert "mesh" not in node,(name,node)
    # A missing paint layer yields white pupils and an unshaded mouth in game.
    for name in ("PupilL", "PupilR", "EyeL", "EyeR", "Head", "MouthOpen"):
        children = [doc["nodes"][i] for i in nodes[name].get("children", [])]
        assert any("COLOR_0" in primitive["attributes"]
                   for child in children if "mesh" in child
                   for primitive in doc["meshes"][child["mesh"]]["primitives"]), (path, name)
    for side in ("L", "R"):
        for parent, child in (("Head","Blink"), ("Eye"+side,"Pupil"), ("Hand"+side,"Grip")):
            assert any(doc["nodes"][i]["name"] == child+side
                       for i in nodes[parent].get("children", [])), (path, parent, child, side)
    print("GLB_OK",path,"nodes",len(doc["nodes"]),"meshes",len(doc.get("meshes",[])),"materials",len(doc.get("materials",[])))
    for name in expected:
        print("PIVOT",name,nodes[name].get("translation",[0,0,0]))
    return doc

def save_rig_preview(character):
    """Match the neutral game pose and show the painted surfaces in Blender."""
    materials = {}
    for ob in bpy.context.scene.objects:
        if ob.type != "MESH":
            continue
        if ob.parent.name in {"MouthOpen", "BlinkL", "BlinkR"}:
            ob.hide_set(True)
            ob.hide_render = True
        if ob.data.color_attributes.get("Color") is None:
            continue
        original = ob.data.materials[0]
        if original not in materials:
            material = original.copy()
            material.name = original.name + " (paint)"
            tree = material.node_tree
            base = tree.nodes["Principled BSDF"].inputs["Base Color"]
            color = tree.nodes.new("ShaderNodeVertexColor")
            color.layer_name = "Color"
            color.location = (-600, 300)
            multiply = tree.nodes.new("ShaderNodeMixRGB")
            multiply.blend_type = "MULTIPLY"
            multiply.location = (-370, 300)
            multiply.inputs[0].default_value = 1
            multiply.inputs[1].default_value = base.default_value
            tree.links.new(color.outputs["Color"], multiply.inputs[2])
            tree.links.new(multiply.outputs[0], base)
            materials[original] = material
        ob.data.materials[0] = materials[original]
    prepare_portable_save()
    bpy.ops.wm.save_as_mainfile(filepath=str(MODELS/(character.lower()+"-rig.blend")))


def build(character):
    bpy.ops.wm.open_mainfile(filepath=str(SOURCE))
    root=bpy.data.objects["Leo"]
    root.name=character
    root["face_godot"]="+Z"
    root["up_godot"]="+Y"
    root["nominal_height_m"]=1.4
    root["description"] = f"Stylized pupil {character}, forward -Y, up +Z, origin on floor."
    build_portrait(character)
    build_hair(character)
    if character == "Max":
        build_max_outfit()
        eye_distance, eye_height, mouth_height = MAX_EYE_X, MAX_EYE_Z, MAX_MOUTH_Z
        depth = max_face_depth
    else:
        setup_leo_palette()
        build_leo_outfit()
        eye_distance, eye_height, mouth_height = .052, 1.244, 1.160
        depth = face_depth
    root["eye_height_m"] = eye_height
    build_hands()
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
        pivots["Blink"+anatomy]=make_pivot("Blink"+anatomy,pivots["Head"],(eye_x,eye_y,eye_height))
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
    bpy.ops.export_scene.gltf(filepath=str(ASSETS/(character.lower()+".glb")),export_format="GLB",
                              export_yup=True,export_apply=True,export_animations=False,export_extras=True,
                              export_vertex_color="ACTIVE",
                              export_cameras=False,export_lights=False)
    inspect_glb(ASSETS/(character.lower()+".glb"))
    save_rig_preview(character)
    print("EXPORT_FINISHED",character,"grouped_meshes",len(groups))

for character in ((source_options.character,) if source_options.character else ("Leo", "Max")):
    build(character)
