"""Shared helpers for standalone model generation and export."""

import argparse
import sys
from pathlib import Path


def output_directory():
    arguments = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument("--output", type=Path)
    options, _ = parser.parse_known_args(arguments)
    if options.output:
        return options.output.resolve()
    return Path(__file__).resolve().parents[2] / "build" / "model_sources"


def prepare_portable_save():
    """Clear local UI paths and weak references before writing generated .blend files."""
    import bpy

    bpy.context.preferences.filepaths.save_version = 0
    for scene in bpy.data.scenes:
        scene.render.filepath = "//renders/"
    for screen in bpy.data.screens:
        for area in screen.areas:
            for space in area.spaces:
                if space.type == "FILE_BROWSER" and space.params is not None:
                    space.params.directory = b"//"
    for prop in bpy.data.bl_rna.properties:
        if prop.type != "COLLECTION":
            continue
        collection = getattr(bpy.data, prop.identifier, None)
        if collection is None:
            continue
        try:
            for item in collection:
                reference = getattr(item, "library_weak_reference", None)
                if reference is not None and reference.filepath:
                    reference.filepath = ""
        except TypeError:
            continue
    for image in bpy.data.images:
        if image.packed_file:
            image.filepath = "//embedded/" + image.name
            for packed in image.packed_files:
                packed.filepath = "//embedded/" + image.name
