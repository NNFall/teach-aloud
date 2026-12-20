# Classroom navigation test

Run from the repository root with Godot 4 available as `godot`. Import the classroom and character assets before running the headless test.

```sh
godot --headless --path game --import
godot --headless --path game --fixed-fps 60 --script ../tests/navigation.gd
```

The test uses the game's classroom and character models. It checks delivery from two box positions, placement in both corners, ownership changes during pickup, handoff, sitting and standing, a raised hand, cancellation, and two pupils passing in the aisle. Failures produce a nonzero exit code.
