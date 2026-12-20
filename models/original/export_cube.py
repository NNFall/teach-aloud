"""Export the editable puzzle model without modifying the checked-in assets."""

import argparse
import sys
from pathlib import Path

import bpy


ROOT = Path(__file__).resolve().parents[2]
arguments = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
parser = argparse.ArgumentParser()
parser.add_argument("--output", type=Path, default=ROOT / "build" / "model_sources")
parser.add_argument("--source", type=Path, default=Path(__file__).resolve().parent / "Cube.blend")
options = parser.parse_args(arguments)
output = options.output.resolve()
output.mkdir(parents=True, exist_ok=True)

bpy.ops.wm.open_mainfile(filepath=str(options.source.resolve()), load_ui=False)
root = bpy.data.objects.get("LeoCube")
if root is None:
    raise RuntimeError("The source scene does not contain the LeoCube root")
bpy.ops.object.select_all(action="DESELECT")
root.select_set(True)
for obj in root.children_recursive:
    obj.select_set(True)
bpy.context.view_layer.objects.active = root
bpy.ops.export_scene.gltf(
    filepath=str(output / "cube.glb"),
    export_format="GLB",
    use_selection=True,
    export_yup=True,
    export_animations=False,
    export_cameras=False,
    export_lights=False,
)
print("EXPORTED", output / "cube.glb")
