extends RefCounted
class_name BlockSelection

var world_instance: Node

func init(world: Node):
	world_instance = world
	print("--- BlockSelection initialized ---")

func select_block(block_id: String):
	if world_instance == null: return
	
	_clear_outlines()
	
	for child in world_instance.get_children():
		if child is MeshInstance3D and child.has_meta("id") and child.get_meta("id") == block_id:
			_create_outline(child)
			return

func _create_outline(block: MeshInstance3D):
	var outline = MeshInstance3D.new()
	outline.mesh = block.mesh.duplicate()
	var mat = StandardMaterial3D.new()
	mat.albedo_color = Color(1, 0.8, 0)
	outline.material_override = mat
	outline.position = block.position + Vector3(0, 0.01, 0)
	world_instance.add_child(outline)

func _clear_outlines():
	for child in world_instance.get_children():
		if child is MeshInstance3D and child.material_override != null:
			child.queue_free()
