extends Node
class_name Selection

const UndoHistory = preload("res://UndoHistory.gd")

# ==================== Selection.gd ====================
# Выделение блоков - ЧИСТАЯ ОБВОДКА по рёбрам (12 толстых линий-боксов на
# блок), которая синхронизируется с блоком КАЖДЫЙ КАДР (move/resize/rotate).
# Поддерживает НЕСКОЛЬКО обводок сразу (выделение всей Model/Group).
#
# Рёбра строятся в ЛОКАЛЬНЫХ координатах обводки с ФИКСИРОВАННОЙ толщиной:
# - outline НЕ масштабируется вместе с блоком (scale = 1), поэтому при
#   ресайзе толщина линии остаётся постоянной (не «жирнеет»);
# - длина ребра = длина грани + EDGE_THICKNESS, поэтому торцы соседних
#   рёбер перекрываются в углах - пустот на стыках не остаётся.

# Толщина рёбер обводки (в мировых единицах, постоянная).
# Уменьшена с 0.06 до 0.03 — линия аккуратнее и не «съедает» мелкие блоки,
# оставаясь при этом хорошо различимой.
const EDGE_THICKNESS = 0.03
# Толщина рёбер обводки в пикселях. Постоянная на экране: вблизи линия
# тонкая, вдали — толще в метрах, но такой же тонкой остаётся на экране.
const OUTLINE_PIXELS = 1.4
# Обводка ровно по габаритам блока (factor = 1.0). Наружу выступает
# только половина толщины ребра - так выделение НЕ выглядит больше блока,
# а z-fighting не возникает (внутренняя половина перекрыта самим блоком).
const OUTLINE_SCALE_FACTOR = 1.0

var parent
var camera
var highlight_path
var blocks = []
var last_highlight_id = ""
var file_io

# Несколько обводок: [{node: Node3D, block: MeshInstance3D, edges: Array}]
var _outlines: Array = []

func init(parent_node, cam, h_path, file_io_instance):
	parent = parent_node
	camera = cam
	highlight_path = h_path
	file_io = file_io_instance
	set_process(true)
	_update_blocks()

func _update_blocks():
	if parent == null:
		return
	if not parent.has_method("get_blocks"):
		return
	blocks = parent.get_blocks()

func on_selection_changed(id: String):
	if id == "CLEAR" or id.is_empty():
		clear_selection()
		return
	
	_update_blocks()
	last_highlight_id = id
	var b = _find_block_by_id(id)
	if b:
		print("🟦 Selection: block found -> ", id, " pos=", b.position, " scale=", b.scale, " aabb=", b.get_aabb())
		select_blocks([b])
	else:
		print("🟥 Selection: block NOT found -> ", id, " (blocks=", blocks.size(), ")")

# Выделить несколько блоков сразу (мультивыбор из Explorer)
func select_blocks(list: Array):
	_remove_outline()
	var valid := []
	for b in list:
		if b != null and is_instance_valid(b):
			valid.append(b)
	for b in valid:
		_create_outline(b)

# Единая обводка вокруг ВСЕХ блоков (модель целиком): один каркас по
# общему AABB вместо отдельных рамок на каждый блок. Центр/размер
# пересчитываются каждый кадр, поэтому обводка едет вместе с моделью.
func select_blocks_unified(list: Array, ref_block: Node3D = null, precomputed_frame: Dictionary = {}):
	_remove_outline()
	var valid := []
	for b in list:
		if b != null and is_instance_valid(b):
			valid.append(b)
	if valid.is_empty():
		return
	var outline_mesh = Node3D.new()
	outline_mesh.name = "OutlineMesh"
	parent.add_child(outline_mesh)
	var entry := {
		"node": outline_mesh, "block": null, "edges": [],
		"unified": true, "list": valid, "ref_block": ref_block,
		"dirty": precomputed_frame.is_empty(), "_rev": -1
	}
	if not precomputed_frame.is_empty():
		entry["_xf"] = precomputed_frame["xf"]
		entry["_size"] = precomputed_frame["size"]
		entry["_rev"] = _blocks_revision()
	var corners = [
		Vector3(-0.5, -0.5, -0.5), Vector3(0.5, -0.5, -0.5),
		Vector3(0.5, 0.5, -0.5), Vector3(-0.5, 0.5, -0.5),
		Vector3(-0.5, -0.5, 0.5), Vector3(0.5, -0.5, 0.5),
		Vector3(0.5, 0.5, 0.5), Vector3(-0.5, 0.5, 0.5)
	]
	var edges = [
		[0, 1], [1, 2], [2, 3], [3, 0],
		[4, 5], [5, 6], [6, 7], [7, 4],
		[0, 4], [1, 5], [2, 6], [3, 7]
	]
	var color = Color(1.0, 0.85, 0.25)
	for e in edges:
		entry["edges"].append(_make_edge(outline_mesh, corners[e[0]], corners[e[1]], color))
	_outlines.append(entry)
	if not precomputed_frame.is_empty():
		outline_mesh.global_transform = precomputed_frame["xf"]
		_update_edge_sizes(entry, precomputed_frame["size"], true)
	else:
		_update_outline(entry, true)
	if _outlines.size() == 1 and parent.has_method("set_outline_mesh"):
		parent.set_outline_mesh(outline_mesh)

# Обводка ВОКРУГ ПРОИЗВОЛЬНОГО ОБЪЕКТА (компонента): каркас по его
# мировому габариту. Компоненты (TextLabel/Decal/…) не являются блоками,
# поэтому обычный select_blocks() для них не работает и рамка не появлялась.
func select_entity_box(xf: Transform3D, size: Vector3, ref_node: Node3D = null):
	_remove_outline()
	if parent == null:
		return
	var outline_mesh = Node3D.new()
	outline_mesh.name = "OutlineMesh"
	parent.add_child(outline_mesh)
	var entry := {
		"node": outline_mesh, "block": null, "edges": [],
		"static": true, "xf": xf, "size": size, "ref_node": ref_node
	}
	var corners = [
		Vector3(-0.5, -0.5, -0.5), Vector3(0.5, -0.5, -0.5),
		Vector3(0.5, 0.5, -0.5), Vector3(-0.5, 0.5, -0.5),
		Vector3(-0.5, -0.5, 0.5), Vector3(0.5, -0.5, 0.5),
		Vector3(0.5, 0.5, 0.5), Vector3(-0.5, 0.5, 0.5)
	]
	var edges = [
		[0, 1], [1, 2], [2, 3], [3, 0],
		[4, 5], [5, 6], [6, 7], [7, 4],
		[0, 4], [1, 5], [2, 6], [3, 7]
	]
	var color = Color(1.0, 0.85, 0.25)
	for e in edges:
		entry["edges"].append(_make_edge(outline_mesh, corners[e[0]], corners[e[1]], color))
	_outlines.append(entry)
	_update_outline(entry)
	if _outlines.size() == 1 and parent.has_method("set_outline_mesh"):
		parent.set_outline_mesh(outline_mesh)

func _find_block_by_id(id: String):
	for block in blocks:
		if is_instance_valid(block):
			if not block.has_meta("id"):
				continue
			if str(block.get_meta("id")) == id:
				return block
	return null

func frame_from_blocks(list: Array, ref_block: Node3D = null) -> Dictionary:
	return _frame_from_blocks(list, ref_block)

func _blocks_revision() -> int:
	if parent == null or not parent.has_method("get_game_main"):
		return -1
	var gm = parent.get_game_main()
	if gm == null:
		return -1
	var rv = gm.get("blocks_revision")
	return rv if typeof(rv) == TYPE_INT else -1

func _frame_from_blocks(list: Array, ref_block: Node3D = null) -> Dictionary:
	var ref_basis := Basis.IDENTITY
	if ref_block != null and is_instance_valid(ref_block):
		var candidate := ref_block.global_transform.basis
		if _basis_is_finite(candidate):
			var orth := candidate.orthonormalized()
			if _basis_is_finite(orth) and absf(orth.determinant()) > 0.00001:
				ref_basis = orth
	var inv_basis := ref_basis.transposed()
	var mn := Vector3(INF, INF, INF)
	var mx := Vector3(-INF, -INF, -INF)
	var any := false
	for b in list:
		if b == null or not is_instance_valid(b) or not (b is MeshInstance3D):
			continue
		var mi := b as MeshInstance3D
		if mi.mesh == null:
			continue
		var gt: Transform3D = mi.global_transform
		if not _basis_is_finite(gt.basis) or not _vec_is_finite(gt.origin):
			continue
		var aabb: AABB = mi.get_aabb()
		if not _vec_is_finite(aabb.position) or not _vec_is_finite(aabb.size):
			continue
		for i in range(8):
			var p_local: Vector3 = inv_basis * (gt * aabb.get_endpoint(i))
			if not _vec_is_finite(p_local):
				continue
			if not any:
				mn = p_local
				mx = p_local
				any = true
			else:
				mn = mn.min(p_local)
				mx = mx.max(p_local)
	if not any:
		return {}
	var center_local := (mn + mx) * 0.5
	return {
		"xf": Transform3D(ref_basis, ref_basis * center_local),
		"size": (mx - mn).abs()
	}

func _vec_is_finite(v: Vector3) -> bool:
	return is_finite(v.x) and is_finite(v.y) and is_finite(v.z)

func _basis_is_finite(b: Basis) -> bool:
	return is_finite(b.x.x) and is_finite(b.x.y) and is_finite(b.x.z) \
		and is_finite(b.y.x) and is_finite(b.y.y) and is_finite(b.y.z) \
		and is_finite(b.z.x) and is_finite(b.z.y) and is_finite(b.z.z)

func _create_outline(block):
	if not is_instance_valid(block):
		print("🟥 Selection._create_outline: block invalid!")
		return
	
	var outline_mesh = Node3D.new()
	outline_mesh.name = "OutlineMesh"
	parent.add_child(outline_mesh)
	
	var entry := {"node": outline_mesh, "block": block, "edges": [], "dirty": true}
	
	# 8 вершин единичного куба (-0.5..0.5)
	var corners = [
		Vector3(-0.5, -0.5, -0.5), Vector3(0.5, -0.5, -0.5),
		Vector3(0.5, 0.5, -0.5), Vector3(-0.5, 0.5, -0.5),
		Vector3(-0.5, -0.5, 0.5), Vector3(0.5, -0.5, 0.5),
		Vector3(0.5, 0.5, 0.5), Vector3(-0.5, 0.5, 0.5)
	]
	# 12 рёбер куба
	var edges = [
		[0, 1], [1, 2], [2, 3], [3, 0],
		[4, 5], [5, 6], [6, 7], [7, 4],
		[0, 4], [1, 5], [2, 6], [3, 7]
	]
	
	# Обводка по габаритам блока (контрастный жёлтый — как в Roblox Studio)
	var color = Color(1.0, 0.85, 0.25)
	for e in edges:
		entry["edges"].append(_make_edge(outline_mesh, corners[e[0]], corners[e[1]], color))
	
	_outlines.append(entry)
	
	# Сразу выставляем позицию/размеры (не ждём первый кадр _process) —
	# иначе при незапущенном _process рёбра висят в (0,0,0) единичного
	# размера и обводка не видна.
	_update_outline(entry, true)
	
	# Обратная совместимость: Connector хранит ссылку на первую обводку
	if _outlines.size() == 1 and parent.has_method("set_outline_mesh"):
		parent.set_outline_mesh(outline_mesh)

func _make_edge(parent_node, a: Vector3, b: Vector3, color: Color) -> Dictionary:
	var node = MeshInstance3D.new()
	var box = BoxMesh.new()
	box.size = Vector3.ONE  # реальные размеры выставит _update_edge_sizes()
	
	var mat = StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color.a = 1.0
	# no_depth_test=true: рёбра рисуются ПОВЕРХ блоков при любом ракурсе
	# (задние рёбра просвечивают сквозь куб — как выделение в Roblox Studio).
	# Гарантирует видимость обводки даже при z-fighting на гранях блока.
	mat.no_depth_test = true
	mat.render_priority = 20
	box.surface_set_material(0, mat)
	node.mesh = box
	parent_node.add_child(node)
	
	var d: Vector3 = b - a
	var axis: int = d.abs().max_axis_index()
	return {"a": a, "b": b, "node": node, "axis": axis}

func _process(delta):
	var live := UndoHistory.has_pending()
	for entry in _outlines:
		_update_outline(entry, live)

func invalidate() -> void:
	for entry in _outlines:
		entry["dirty"] = true

func _update_outline(entry: Dictionary, force: bool = false):
	var node = entry["node"]
	if node == null or not is_instance_valid(node):
		return
	if entry.get("static", false):
		var ref = entry.get("ref_node")
		if ref != null and is_instance_valid(ref) and ref.has_method("get_editor_box"):
			var live: Dictionary = ref.get_editor_box()
			if not live.is_empty():
				entry["xf"] = live.get("transform", entry.get("xf", Transform3D.IDENTITY))
				entry["size"] = live.get("size", entry.get("size", Vector3.ONE))
		var xf: Transform3D = entry.get("xf", Transform3D.IDENTITY)
		node.global_transform = Transform3D(xf.basis.orthonormalized(), xf.origin)
		_update_edge_sizes(entry, entry.get("size", Vector3.ONE).abs(), force)
		return
	if entry.get("unified", false):
		var rev := _blocks_revision()
		if not force and not bool(entry.get("dirty", false)) and int(entry.get("_rev", -2)) == rev:
			_update_edge_sizes(entry, entry.get("_size", Vector3.ONE), false)
			return
		var frame: Dictionary = _frame_from_blocks(entry.get("list", []), entry.get("ref_block"))
		if frame.is_empty():
			return
		entry["dirty"] = false
		entry["_rev"] = rev
		entry["_xf"] = frame["xf"]
		entry["_size"] = frame["size"]
		node.global_transform = frame["xf"]
		_update_edge_sizes(entry, frame["size"], force)
		return
	var block = entry["block"]
	if block == null or not is_instance_valid(block):
		return
	if not force and block is Node3D:
		var bgt: Transform3D = (block as Node3D).global_transform
		if entry.has("_block_gt") and (entry["_block_gt"] as Transform3D).is_equal_approx(bgt):
			_update_edge_sizes(entry, entry.get("_size", Vector3.ONE), false)
			return
		entry["_block_gt"] = bgt
	var frame: Dictionary = _frame_from_blocks([block], block)
	if frame.is_empty():
		return
	entry["_xf"] = frame["xf"]
	entry["_size"] = frame["size"]
	node.global_transform = frame["xf"]
	_update_edge_sizes(entry, frame["size"], force)

func _update_edge_sizes(entry: Dictionary, s: Vector3, force: bool = false):
	# ТОЛЩИНА ОБВОДКИ — ПО РАССТОЯНИЮ ДО КАМЕРЫ.
	var min_dim: float = minf(s.x, minf(s.y, s.z))
	var thickness: float = clampf(min_dim * 0.06, 0.004, EDGE_THICKNESS)
	var node_ref = entry.get("node")
	if camera != null and is_instance_valid(camera) and node_ref != null \
			and is_instance_valid(node_ref):
		var d: float = camera.global_position.distance_to(node_ref.global_position)
		var vp_h: float = 900.0
		var vp = camera.get_viewport()
		if vp != null:
			vp_h = maxf(vp.get_visible_rect().size.y, 1.0)
		var tan_half: float = tan(deg_to_rad(camera.fov) * 0.5)
		var per_px: float = 2.0 * d * tan_half / vp_h
		thickness = per_px * OUTLINE_PIXELS
		thickness = clampf(thickness, 0.0015, maxf(min_dim * 0.25, 0.004))
	var last_size: Vector3 = entry.get("_last_size", Vector3(INF, INF, INF))
	var last_thickness: float = float(entry.get("_last_thickness", -1.0))
	if not force and last_size.is_equal_approx(s) and absf(thickness - last_thickness) < 0.00001:
		return
	entry["_last_size"] = s
	entry["_last_thickness"] = thickness
	for ed in entry["edges"]:
		var node: MeshInstance3D = ed["node"]
		if node == null or not is_instance_valid(node):
			continue
		var a = ed["a"] * s
		var b = ed["b"] * s
		# + thickness, чтобы торцы соседних рёбер перекрывались в углах
		var len = (b - a).length() + thickness
		var size = Vector3(thickness, thickness, thickness)
		match ed["axis"]:
			0:
				size.x = len
			1:
				size.y = len
			2:
				size.z = len
		node.mesh.size = size
		node.position = (a + b) / 2.0

func _remove_outline():
	# Удаляем СРАЗУ из дерева, а не только queue_free().
	#
	# queue_free() удаляет узел в КОНЦЕ кадра. Если выделение меняется
	# несколько раз за кадр (а это типично: клик, подсветка, обновление
	# Explorer), старые обводки ещё живы, новые уже добавлены — в сцене
	# накапливались СОТНИ каркасов (в логе был спам на 78+ строк).
	for entry in _outlines:
		var node = entry["node"]
		if node != null and is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.queue_free()
	_outlines.clear()
	if parent != null and is_instance_valid(parent) and parent.has_method("set_outline_mesh"):
		parent.set_outline_mesh(null)
	# Страховка: подчищаем каркасы, оставшиеся от прошлых вызовов.
	if parent != null and is_instance_valid(parent):
		for child in parent.get_children():
			if child.name.begins_with("Outline"):
				parent.remove_child(child)
				child.queue_free()

func clear_selection():
	_remove_outline()
	last_highlight_id = ""
	if file_io:
		file_io.write_highlight("CLEAR")

func update_outline_position(block):
	invalidate()

func get_outline_count() -> int:
	return _outlines.size()
