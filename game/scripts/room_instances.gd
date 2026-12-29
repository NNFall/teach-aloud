extends RefCounted

# A single draw per primitive, with local transforms and individual paint colors.
static func attach(parent: Node3D, id: String, mesh: Mesh, records: Array, material: Material) -> void:
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = true
	batch.mesh = mesh
	batch.instance_count = records.size()
	for i in records.size():
		batch.set_instance_transform(i, records[i][0])
		batch.set_instance_color(i, records[i][1])
	records.clear()
	var node := MultiMeshInstance3D.new()
	node.name = id
	node.multimesh = batch
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(node)
