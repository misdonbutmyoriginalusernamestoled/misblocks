extends Node
class_name Selection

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
func select_blocks_unified(list: Array):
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
		"unified": true, "list": valid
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

func _create_outline(block):
	if not is_instance_valid(block):
		print("🟥 Selection._create_outline: block invalid!")
		return
	
	var outline_mesh = Node3D.new()
	outline_mesh.name = "OutlineMesh"
	parent.add_child(outline_mesh)
	
	var entry := {"node": outline_mesh, "block": block, "edges": []}
	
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
	_update_outline(entry)
	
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
	
	# Основная ось ребра (вдоль неё пойдёт длина бокса)
	var d = b - a
	var axis = 0
	if abs(d.y) >= abs(d.x) and abs(d.y) >= abs(d.z):
		axis = 1
	elif abs(d.z) >= abs(d.x) and abs(d.z) >= abs(d.y):
		axis = 2
	return {"a": a, "b": b, "node": node, "axis": axis}

func _process(delta):
	# Обводки всегда следуют за блоками: перетаскивание, поворот и ресайз
	# отражаются мгновенно.
	for entry in _outlines:
		_update_outline(entry)

func _update_outline(entry: Dictionary):
	var node = entry["node"]
	if node == null or not is_instance_valid(node):
		return
	# Единая обводка модели: центр/размер считаются по живым блокам,
	# поэтому каркас следует за моделью при её перемещении.
	if entry.get("unified", false):
		var list: Array = entry.get("list", [])
		# Обводка модели целиком считает габариты по МИРОВЫМ позициям, но
		# при этом должна ПОВОРАЧИВАТЬСЯ вместе с моделью — иначе после
		# поворота рамка остаётся «осевой» и не совпадает с выделением.
		#
		# Раньше здесь жёстко стояло rotation = Vector3.ZERO, поэтому
		# выделение модели не крутилось. Теперь берём поворот от её
		# первого блока (все блоки модели поворачиваются на один угол).
		var min_p := Vector3.ZERO
		var max_p := Vector3.ZERO
		var any := false
		var ref_rot := Vector3.ZERO
		var have_ref := false
		for b in list:
			if not is_instance_valid(b):
				continue
			var c = b.global_position
			var s = b.get_aabb().size * b.scale
			if not any:
				min_p = c - s * 0.5
				max_p = c + s * 0.5
				any = true
			else:
				min_p = min_p.min(c - s * 0.5)
				max_p = max_p.max(c + s * 0.5)
			if not have_ref:
				ref_rot = b.global_rotation
				have_ref = true
		if not any:
			return
		node.global_position = (min_p + max_p) * 0.5
		# Поворот модели: если все блоки повёрнуты одинаково — рамка идёт
		# по этому углу. Проверяем, что повороты действительно совпадают,
		# иначе (сложная модель) оставляем рамку осевой.
		var same_rot := true
		for b in list:
			if not is_instance_valid(b):
				continue
			if (b.global_rotation - ref_rot).length() > 0.01:
				same_rot = false
				break
		node.global_rotation = ref_rot if same_rot else Vector3.ZERO
		node.scale = Vector3.ONE
		_update_edge_sizes(entry, max_p - min_p)
		return
	var block = entry["block"]
	if block == null or not is_instance_valid(block):
		return
	node.position = block.position
	node.rotation = block.rotation
	# НЕ масштабируем обводку вместе с блоком: thickness рёбер должна
	# оставаться постоянной в мировых единицах при ресайзе. Вместо этого
	# КАЖДЫЙ КАДР пересчитываем длины и позиции рёбер под текущий размер
	# блока - это исключает любой дрейф/рассинхрон при ресайзе.
	node.scale = Vector3.ONE
	# Реальные мировые габариты: локальный AABB меша, умноженный на scale.
	# Для единичных мешей (1x1x1) это эквивалент block.scale, но корректно
	# работает и для мешей с собственным размером геометрии.
	var world_size: Vector3 = block.get_aabb().size * block.scale
	_update_edge_sizes(entry, world_size)

func _update_edge_sizes(entry: Dictionary, s: Vector3):
	for ed in entry["edges"]:
		var node: MeshInstance3D = ed["node"]
		if node == null or not is_instance_valid(node):
			continue
		var a = ed["a"] * s
		var b = ed["b"] * s
		# + EDGE_THICKNESS, чтобы торцы соседних рёбер перекрывались в углах
		var len = (b - a).length() + EDGE_THICKNESS
		var size = Vector3(EDGE_THICKNESS, EDGE_THICKNESS, EDGE_THICKNESS)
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
	# Обратная совместимость: MoveTool/RotateTool вызывали этот метод.
	# Обводки теперь обновляются сами в _process.
	pass

func get_outline_count() -> int:
	return _outlines.size()
