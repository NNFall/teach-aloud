# Original 3D models

This folder contains the editable Blender sources for Teach Aloud. The classroom
includes a set of presentation images packed into the `.blend`. The current
game renders its own diagrams from `game/assets/slides/rover_diagrams.gd`.
The appended models need no external Blender libraries. Dimensions are in
metres. Blender uses Z-up and the exported GLB files use glTF Y-up.

| Source | Contents |
| --- | --- |
| `Classroom.blend` | Classroom, furniture, props, staged characters, printer and equipment shelf. |
| `Leo.blend` | Leo's editable base and the shared student proportions and hand geometry. |
| `kid_portraits.py` | Heads, hair, glasses and independent facial controls for both students. |
| `kid_geometry.py` | Hands, limbs and shoes shared by both student rigs. |
| `leo_character.py`, `max_character.py` | Leo's hoodie and Max's jacket, student-specific clothing and details. |
| `generate_rover.py` | Two-wheel classroom rover with rotatable wheels, head and a separate lamp. |
| `Cube.blend` | Puzzle cube, with individually transformable pieces. |
| `Printer.blend` | Standalone open-frame 3D printer. |
| `Kits.blend` | Standalone robotics equipment shelf. |

`Classroom.blend` is the source scene, not an exact preview of the running game.
The classroom exporter removes staging characters, adjusts the teacher's area,
and generates the separate door, window, interactive objects and collision
layout. The printer and shelf also exist as independent source files; changing
one of those files does not automatically update its copy in the classroom.

## Export game assets

The scripts were checked with Blender 5.3.1 and its bundled Python, with no
additional Python packages. From the repository root, run:

```sh
blender --factory-startup --background --disable-autoexec --python-exit-code 1 --python models/original/export_room.py
blender --factory-startup --background --disable-autoexec --python-exit-code 1 --python models/original/export_cube.py
blender --factory-startup --background --disable-autoexec --python-exit-code 1 --python models/original/export_kids.py
```

The exports are written under `build/model_sources/`: `room/` contains the
classroom GLBs and `layout.json`, `cube.glb` is the puzzle, `kids/` contains
the two students, and `rigs/` contains editable rigged Blender files. These
commands do not overwrite `game/assets/`. Review and copy the generated files
there explicitly if you intend to replace the game's current assets.

To rebuild just Max, pass `-- --character Max` to the student exporter. It
creates `kids/max.glb` and the editable `rigs/max-rig.blend`. The two students
share the same named body joints and grip points. The game drives the posture,
hands, eyes and mouth at runtime.

To choose a different output directory, append `-- --output path/to/directory`
to any command. The cube and student exporters also accept `--source` after the
separator to choose a different `.blend` file. For example:

```sh
blender --factory-startup --background --disable-autoexec --python-exit-code 1 --python models/original/export_cube.py -- --output build/model_sources --source models/original/Cube.blend
```

## Robot experiment

Run the following command at the repository root to regenerate `build/model_sources/rover.glb`.

```sh
blender --factory-startup --background --disable-autoexec --python-exit-code 1 --python models/original/generate_rover.py
```

The game loads the reviewed copy in `game/assets/bench/`. The origin is at the
mat under the axle. Each wheel has a 36 mm radius and its centre is 71.5 mm
from the rover centreline. The wheels rotate around local X. The robot faces
−Z after export. `robot_table.gd` constructs the table, mat, cells and controls
at runtime from the `robot_lab` collider exported by `export_room.py`.
Use `-- --layout-only` with that exporter to check the table footprint without
regenerating the room meshes.

## Regenerate individual source models

`generate_leo.py`, `generate_cube.py`, `generate_printer.py` and
`generate_kits.py` create the corresponding standalone source models in the
same output directory. Substitute a script name in the Blender commands above;
the generated files have a `.generated.blend` suffix. The cube generator also
writes `cube.generated.glb`. The student and cube exporters can consume a
generated Blender file using `--source`.

The generators for individual props do not rebuild `Classroom.blend`; update
the classroom source separately when incorporating a redesigned prop.
