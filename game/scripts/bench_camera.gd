extends SubViewport

## A document camera for the teacher's laptop and board. Only the bench
## renders into this feed. In particular no screen samples its own texture.
const BENCH_LAYER := 18
var lens: Camera3D
var _table: Node3D
var _last: Array = []


func setup(table: Node3D) -> void:
	_table = table
	world_3d = table.get_world_3d()
	size = Vector2i(928, 522)
	msaa_3d = Viewport.MSAA_2X
	gui_disable_input = true
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	for mesh: Node in table.find_children("*", "VisualInstance3D", true, false):
		mesh.set_layer_mask_value(BENCH_LAYER, true)
	lens = Camera3D.new()
	lens.name = "DocumentCamera"
	lens.cull_mask = 1 << (BENCH_LAYER - 1)
	lens.near = .02
	lens.far = 4.0
	add_child(lens)
	lens.make_current()
	_track_view()


func _track_view() -> void:
	lens.global_transform = _table.global_transform * Transform3D(Basis(Vector3.RIGHT, -PI / 2), Vector3(0, 1.6, 0))
	lens.set_orthogonal(.93, .05, 2.5)


func start() -> void:
	_last.clear()
	render_target_update_mode = SubViewport.UPDATE_ONCE


func frame(run, changing: bool, assembly = null) -> void:
	# Leave the still image on the GPU between movements.
	var now := [run.state, run.battery, run.fast, run.route]
	if assembly != null and assembly.active:
		assembly.feed(lens)
		now.append_array([assembly.pointed, assembly.busy(), assembly.installed.size()])
		changing = changing or assembly.busy()
	elif lens.projection != Camera3D.PROJECTION_ORTHOGONAL:
		_track_view()
	if changing or _last != now or run.state == "running":
		render_target_update_mode = SubViewport.UPDATE_ONCE
	_last = now


func stop() -> void:
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	_last.clear()
