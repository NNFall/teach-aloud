# Classroom navigation test

Run from the repository root with Godot 4 available as `godot`. Import the classroom and character assets before running the headless test.

```sh
godot --headless --path game --import
godot --headless --path game --fixed-fps 60 --script ../tests/navigation.gd
```

The test uses the game's classroom and character models. It checks delivery from two box positions, placement in both corners, ownership changes during pickup, handoff, sitting and standing, a raised hand, cancellation, and two pupils passing in the aisle. It also checks that the back edge of the blue box stays at least 1 cm ahead of Leo's hoodie during walking and turns. The test counts the pickup and placement phases separately. Failures produce a nonzero exit code.

The tabletop check measures the lowest part of the rotated box over each physical table footprint. It counts samples separately during pickup from a classroom desk, approach to the teacher's desk, and placement. Each phase must have samples, and the box may not sink more than 8 mm below the tabletop.

The head clearance check samples the actual head mesh once and checks it against the rotated box throughout pickup, carry, and placement. It includes frames before Leo claims the box and after he releases it. The check allows up to 4 mm of penetration for sampling tolerance.

Run the same route at several simulated frame rates after changing movement or object handling. At 30 frames per second, the engine can take two 60 Hz physics steps per rendered frame. The carried item must follow both steps.

```powershell
foreach ($fps in 24, 30, 60, 120) {
    & godot --headless --audio-driver Dummy --path game --fixed-fps $fps --script ../tests/navigation.gd -- --no-service
    if ($LASTEXITCODE -ne 0) { throw "Navigation failed at $fps fps" }
}
```
