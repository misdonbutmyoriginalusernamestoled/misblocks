extends SceneTree
func _initialize() -> void:
	var l := Label3D.new()
	l.text = "A"
	l.font_size = 64
	l.pixel_size = 0.01
	root.add_child(l)
	var m: TriangleMesh = l.generate_triangle_mesh()
	var arrays = m.surface_get_arrays(0)
	var verts = arrays[Mesh.ARRAY_VERTEX]
	var norms = arrays[Mesh.ARRAY_NORMAL]
	var v0 = verts[0]
	var n0 = norms[0]
	var minz = 1e9; var maxz = -1e9
	for v in verts:
		minz = min(minz, v.z); maxz = max(maxz, v.z)
	print("LABEL v0=", v0, " n0=", n0, " zrange=", minz, "..", maxz)
	quit(0)
