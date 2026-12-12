extends Node
class_name GameMain

# Форма SpawnBlock: тонкая площадка появления с рисунком сверху.
# Явный preload, а не только class_name — не зависит от кэша классов.
const SpawnBlock = preload("res://SpawnBlock.gd")
# Форма SeatBlock: сиденье, на которое садится игрок.
const SeatBlock = preload("res://SeatBlock.gd")
# Компоненты объектов (Sound / TextLabel / ClickDetector) — те же preload-ы,
# что используют ноды компонентов в игре.
const SoundNodeScript = preload("res://SoundNode.gd")
const TextLabelNodeScript = preload("res://TextLabelNode.gd")
const ClickDetectorNodeScript = preload("res://ClickDetectorNode.gd")
const DecalNodeScript = preload("res://DecalNode.gd")
# Геометрия блоков (меш/коллизия/полувысота) — вынесена из этого файла.
const BlockShapes = preload("res://BlockShapes.gd")

var parent
var camera
var blocks = []
var block_metadata = {}
# Скрипты MisLua (объекты-скрипты, формат: Id/Name/ParentId/Source/Enabled).
# Хранятся в памяти как массив словарей; файл пишется по Ctrl+S (save_project).
var scripts: Array = []
# Сущности Model/Group/Light (связки блоков и компоненты света):
# {Id, Type, Name, ParentId}. Light дополнительно хранит
# LightType/Range/Brightness/Color/Angle.
var entities: Array = []
# Ноды реальных источников света в сцене: entity_id -> Light3D
var light_nodes: Dictionary = {}
# Ноды компонентов объектов: entity_id -> SoundNode / TextLabelNode / ClickDetectorNode.
# Создаются/обновляются в sync_*_node (см. ниже), как light_nodes для света.
var sound_nodes: Dictionary = {}
var text_nodes: Dictionary = {}
var click_nodes: Dictionary = {}
var decal_nodes: Dictionary = {}
var physicsmove_nodes: Dictionary = {}
var weld_nodes: Dictionary = {}
var project_manager: ProjectManager
var file_io: FileInteractions

func init(parent_node, cam, pm: ProjectManager, io: FileInteractions = null):
	parent = parent_node
	camera = cam
	project_manager = pm
	file_io = io
	
	if project_manager == null:
		# Страховка: если Connector не нашёл ProjectManager на момент _ready,
		# ищем его самостоятельно по дереву.
		project_manager = _find_project_manager()
		if project_manager:
			print("✅ GameMain: ProjectManager found by self-search")
	
	if file_io == null:
		file_io = FileInteractions.new()
		add_child(file_io)
	
	if project_manager:
		project_manager.project_loaded.connect(_on_project_loaded)
		project_manager.project_saved.connect(_on_project_saved)

func _on_project_loaded(data: Dictionary):
	print("Project loaded in GameMain")
	# ЗАЩИТА ОТ ДВОЙНОЙ ЗАГРУЗКИ.
	#
	# На сигнал project_loaded подписаны И GameMain, И Connector. Connector
	# теперь тоже грузит мир (блоки + скрипты + СУЩНОСТИ), потому что сразу
	# после этого он перестраивает дерево Explorer: без сущностей там не
	# появлялись модели и свет.
	#
	# Если загрузить здесь повторно, _rebuild_light_nodes уничтожит только
	# что созданные источники и создаст вторые — свет мигал бы на каждой
	# загрузке. Поэтому при загрузке ИЗ CONNECTOR тело обработчика
	# пропускаем: Connector уже всё сделал.
	if bool(data.get("_loaded_by_connector", false)):
		print("GameMain: project already loaded by Connector, skipping")
		return
	load_blocks_from_data(data)
	load_scripts_from_data(data)
	load_entities_from_data(data)

func _on_project_saved(data: Dictionary):
	print("Project saved in GameMain")

func load_blocks_from_json():
	print("load_blocks_from_json called")
	if file_io == null:
		print("ERROR: FileIO is null!")
		return
	
	var data = file_io.load_json()
	if data.is_empty():
		print("No data loaded from JSON")
		return
	
	var blocks_data = []
	
	if typeof(data) == TYPE_ARRAY:
		blocks_data = data
	elif typeof(data) == TYPE_DICTIONARY and data.has("blocks"):
		var temp = data.get("blocks", [])
		if typeof(temp) == TYPE_ARRAY:
			blocks_data = temp
	else:
		print("ERROR: Unknown data format")
		return
	
	_apply_blocks_data(blocks_data)
	# СУЩНОСТИ ИЗ ТОГО ЖЕ ФАЙЛА.
	#
	# Раньше из JSON читались только блоки. Модели и источники света в том
	# же файле оставались невостребованными: блоки получались без родителя,
	# и в Explorer не было ни моделей, ни их детей.
	if typeof(data) == TYPE_DICTIONARY:
		load_entities_from_data(data)
	print("Loaded " + str(blocks.size()) + " blocks from JSON")

func load_blocks_from_data(data: Dictionary):
	print("load_blocks_from_data called")
	
	var blocks_data = []
	
	if data.has("blocks"):
		var temp = data.get("blocks", [])
		if typeof(temp) == TYPE_ARRAY:
			blocks_data = temp
	elif typeof(data) == TYPE_ARRAY:
		blocks_data = data
	else:
		print("ERROR: Unknown data format")
		return
	
	_apply_blocks_data(blocks_data)
	# СУЩНОСТИ — В ТОМ ЖЕ ВЫЗОВЕ.
	#
	# load_blocks_from_data используется несколькими путями загрузки (в т.ч.
	# отложенным _load_blocks в Connector). Если не читать здесь entities,
	# модели и свет остаются пустыми, а блоки — без родителя.
	load_entities_from_data(data)
	print("Loaded " + str(blocks.size()) + " blocks from ProjectManager")

func _apply_blocks_data(blocks_data: Array):
	_clear_blocks()
	blocks = []
	block_metadata = {}
	
	for item in blocks_data:
		if typeof(item) != TYPE_DICTIONARY:
			print("WARNING: Skipping non-dictionary item")
			continue
		_create_block_from_entry(item)

# Создаёт ОДИН блок из словаря проекта/снимка и добавляет его в мир.
# Вынесено из _apply_blocks_data, чтобы Team Create могла применить
# отдельный блок (upsert), не пересобирая весь мир.
func _create_block_from_entry(item: Dictionary) -> MeshInstance3D:
	var meta := _metadata_from_entry(item)
	var block = _create_block_mesh(Vector3(float(meta["x"]), float(meta["y"]), float(meta["z"])), str(meta["type"]))
	var block_id := str(meta["id"])
	if block_id != "":
		block.set_meta("id", block_id)
	block.set_meta("name", str(meta.get("name", "Brick")))
	block_metadata[block] = meta
	_apply_properties_to_block(block, meta)
	blocks.append(block)
	if str(meta.get("type", "")) == "Sculpture" and typeof(meta.get("sculpture_ops", null)) == TYPE_ARRAY:
		call_deferred("_deferred_rebuild_sculpture", str(block.get_meta("id", "")))
	return block

# Единый разбор словаря блока (верхний или нижний регистр ключей).
func _metadata_from_entry(item: Dictionary) -> Dictionary:
	var pos = Vector3(
		float(item.get("X", item.get("x", 0))),
		float(item.get("Y", item.get("y", 0))),
		float(item.get("Z", item.get("z", 0)))
	)
	var shape_type = str(item.get("Type", item.get("type", "Cube")))
	var metadata = {
		"id": str(item.get("Id", item.get("id", ""))),
		"type": shape_type,
		"material": item.get("Material", item.get("material", "Plastic")),
		"color": item.get("Color", item.get("color", "#FFFFFF")),
		"transparency": item.get("Transparency", item.get("transparency", 0.0)),
		"parent_id": item.get("ParentId", item.get("parent_id", "")),
		"rot_x": item.get("RotX", item.get("rot_x", 0.0)),
		"rot_y": item.get("RotY", item.get("rot_y", 0.0)),
		"rot_z": item.get("RotZ", item.get("rot_z", 0.0)),
		"size_x": item.get("SizeX", item.get("size_x", 1.0)),
		"size_y": item.get("SizeY", item.get("size_y", 1.0)),
		"size_z": item.get("SizeZ", item.get("size_z", 1.0)),
		"x": pos.x,
		"y": pos.y,
		"z": pos.z,
		"name": str(item.get("Name", item.get("name", "Brick"))),
		"anchored": bool(item.get("Anchored", item.get("anchored", true))),
		"can_collide": bool(item.get("CanCollide", item.get("can_collide", true))),
		"locked": bool(item.get("Locked", item.get("locked", false))),
		"sculpt_negate": bool(item.get("SculptNegate", item.get("sculpt_negate", false))),
		"sculpt_role": str(item.get("SculptRole", item.get("sculpt_role", ""))),
		"sculpture_ops": (item.get("SculptureOps", item.get("sculpture_ops", [])) as Array).duplicate(true) if typeof(item.get("SculptureOps", item.get("sculpture_ops", null))) == TYPE_ARRAY else [],
		"sculpture_use_single_color": bool(item.get("SculptureUseSingleColor", item.get("sculpture_use_single_color", (not bool(item.get("SculptureSeparatedColors", item.get("sculpture_separated_colors", false)))) if (item.has("SculptureSeparatedColors") or item.has("sculpture_separated_colors")) else false)))
	}
	# ДОП. МЕТАДАННЫЕ ИЗ СНИМКА (Undo/Redo).
	#
	# Ключ "_meta" присутствует только в снимках (см. _get_all_blocks_data).
	# Сначала укладываем его ПОЛНОСТЬЮ, затем известные ключи выше
	# перекрывают актуальными значениями. Так пользовательские и
	# служебные свойства блока переживают Ctrl+Z, а позиция/размер/
	# поворот остаются взятыми из снимка.
	var extra_meta = item.get("_meta", null)
	if typeof(extra_meta) == TYPE_DICTIONARY:
		var merged: Dictionary = (extra_meta as Dictionary).duplicate(true)
		for k in metadata.keys():
			merged[k] = metadata[k]
		metadata = merged
	# МИГРАЦИЯ СТАРЫХ ПРОЕКТОВ.
	#
	# Тонкость SpawnBlock/SeatBlock раньше жила в МЕШЕ, а SizeY был 1.0.
	# Теперь меш единичный, и толщину задаёт масштаб: старый файл с
	# SizeY = 1.0 сделал бы площадку обычным кубом.
	if shape_type == "SpawnBlock" and absf(float(metadata["size_y"]) - 1.0) < 0.001:
		metadata["size_y"] = SpawnBlock.THICKNESS
	elif shape_type == "SeatBlock" and absf(float(metadata["size_y"]) - 1.0) < 0.001:
		metadata["size_y"] = SeatBlock.SEAT_THICKNESS
	return metadata

# Публичная точка для Team Create: применить один блок (создать или
# обновить существующий с тем же id). Возвращает ноду блока.
func apply_block_data(item: Dictionary) -> MeshInstance3D:
	if typeof(item) != TYPE_DICTIONARY:
		return null
	var block_id = str(item.get("Id", item.get("id", "")))
	var existing = get_block_by_id(block_id) if not block_id.is_empty() else null
	if existing == null:
		return _create_block_from_entry(item)
	# Обновление на месте: не пересоздаём ноду, чтобы выделение и ссылки
	# (Connector, панель свойств) не «отваливались» на каждом изменении.
	var meta := _metadata_from_entry(item)
	block_metadata[existing] = meta
	existing.set_meta("name", str(meta.get("name", "Brick")))
	_apply_properties_to_block(existing, meta)
	if str(meta.get("type", "")) == "Sculpture" and typeof(meta.get("sculpture_ops", null)) == TYPE_ARRAY:
		call_deferred("_deferred_rebuild_sculpture", str(existing.get_meta("id", "")))
	return existing

func _create_block_mesh(pos, shape_name: String = "Cube"):
	var block = MeshInstance3D.new()
	var mesh = BlockShapes.create_mesh(shape_name)
	block.mesh = mesh
	block.position = pos
	
	var body = StaticBody3D.new()
	body.name = "BlockBody"
	body.input_ray_pickable = true
	body.collision_layer = 1
	body.collision_mask = 1
	
	var shape = CollisionShape3D.new()
	shape.shape = BlockShapes.create_collision_shape(shape_name, mesh)
	shape.position = Vector3.ZERO
	body.add_child(shape)
	block.add_child(body)
	
	parent.add_child(block)
	return block

# ==================== GAP FILL ====================
#
# Закрывает проём между двумя блоками треугольной призмой.
# points: 6 мировых точек — нижний треугольник (3) + верхний (3).
# В метаданные пишутся ЛОКАЛЬНЫЕ точки (относительно центра блока), чтобы
# меш корректно переживал перемещение/поворот и сохранение в JSON.
func add_gap_fill_block(points: PackedVector3Array,
		color_html: String = "#FF8C00", mat_name: String = "Plastic") -> MeshInstance3D:
	if points.size() != 6:
		return null
	var centroid := Vector3.ZERO
	for p in points:
		centroid += p
	centroid /= 6.0
	var flat: Array = []
	for p in points:
		var local: Vector3 = p - centroid
		flat.append(local.x)
		flat.append(local.y)
		flat.append(local.z)

	var block = _create_block_mesh(centroid, "GapFill")
	var block_id := _generate_unique_id()
	block.set_meta("id", block_id)
	block.set_meta("name", "GapFill")
	var metadata := {
		"id": block_id,
		"type": "GapFill",
		"material": mat_name,
		"color": color_html,
		"transparency": 0.0,
		"parent_id": "",
		"rot_x": 0.0,
		"rot_y": 0.0,
		"rot_z": 0.0,
		"size_x": 1.0,
		"size_y": 1.0,
		"size_z": 1.0,
		"x": centroid.x,
		"y": centroid.y,
		"z": centroid.z,
		"name": "GapFill",
		"anchored": true,
		"can_collide": true,
		"locked": false,
		"gap_points": flat
	}
	block_metadata[block] = metadata
	_apply_properties_to_block(block, metadata)
	blocks.append(block)
	_sync_blocks_to_project()
	print("🔺 GapFill created: ", block_id)
	return block

# Перестраивает меш и коллизию GapFill из gap_points. Вызывается при
# создании, загрузке проекта и восстановлении из Undo.
func _rebuild_gap_fill_geometry(block, metadata: Dictionary) -> bool:
	var pts := BlockShapes.points_from_flat(metadata.get("gap_points", []))
	if pts.size() != 6:
		return false
	var mesh := BlockShapes.make_prism_mesh(pts)
	block.mesh = mesh
	for child in block.get_children():
		if child is StaticBody3D:
			for shape_child in child.get_children():
				if shape_child is CollisionShape3D:
					var convex: Shape3D = mesh.create_convex_shape()
					if convex != null:
						(shape_child as CollisionShape3D).shape = convex
	return true

func _is_sculpture_block(block) -> bool:
	return block != null and is_instance_valid(block) and str(block.get_meta("type", "")) == "Sculpture"

func _is_negated_block(block) -> bool:
	if block == null or not is_instance_valid(block):
		return false
	if bool(block.get_meta("sculpt_negate", false)):
		return true
	if block_metadata.has(block):
		return bool((block_metadata[block] as Dictionary).get("sculpt_negate", false))
	return false

func _set_block_negated(block, negated: bool) -> void:
	if block == null or not is_instance_valid(block) or not block_metadata.has(block):
		return
	var meta: Dictionary = block_metadata[block]
	meta["sculpt_negate"] = negated
	meta["sculpt_role"] = "negate" if negated else ""
	block.set_meta("sculpt_negate", negated)
	block.set_meta("sculpt_role", meta["sculpt_role"])
	_apply_properties_to_block(block, meta)
	_sync_blocks_to_project()

func _shape_to_csg(shape_name: String, parent_node: Node3D):
	var n: CSGShape3D = null
	match shape_name:
		"Sphere":
			n = CSGSphere3D.new()
			(n as CSGSphere3D).radius = 0.5
		"Cylinder":
			n = CSGCylinder3D.new()
			var c := n as CSGCylinder3D
			c.radius = 0.5
			c.height = 1.0
			c.sides = 24
		"Wedge":
			n = CSGPolygon3D.new()
			var p := n as CSGPolygon3D
			p.polygon = PackedVector2Array([Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5)])
			p.depth = 1.0
			p.position = Vector3(0, 0, 0.5)
		"Torus":
			n = CSGTorus3D.new()
			var t := n as CSGTorus3D
			t.inner_radius = 0.35
			t.outer_radius = 0.55
			t.sides = 24
			t.ring_sides = 16
		_:
			n = CSGBox3D.new()
			(n as CSGBox3D).size = Vector3.ONE
	n.operation = CSGShape3D.OPERATION_UNION
	if parent_node != null:
		parent_node.add_child(n)
	return n

func _block_csg_transform(block) -> Transform3D:
	return block.global_transform

func _sculpture_snapshot_block(block) -> Dictionary:
	if block == null or not is_instance_valid(block) or not block_metadata.has(block):
		return {}
	var meta: Dictionary = (block_metadata[block] as Dictionary).duplicate(true)
	var xf: Transform3D = block.global_transform
	meta["world_pos"] = {"x": xf.origin.x, "y": xf.origin.y, "z": xf.origin.z}
	var basis := xf.basis.orthonormalized()
	meta["world_basis"] = [
		basis.x.x, basis.x.y, basis.x.z,
		basis.y.x, basis.y.y, basis.y.z,
		basis.z.x, basis.z.y, basis.z.z
	]
	meta["world_scale"] = {"x": block.scale.x, "y": block.scale.y, "z": block.scale.z}
	return meta

func _sculpture_operand_from_snapshot(snap: Dictionary, op: String) -> Dictionary:
	return {"op": op, "block": snap.duplicate(true)}

func _build_sculpture_csg(ops: Array, with_materials: bool = false) -> CSGCombiner3D:
	var root := CSGCombiner3D.new()
	root.operation = CSGShape3D.OPERATION_UNION
	for entry in ops:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var e: Dictionary = entry
		var b: Dictionary = e.get("block", {})
		if b.is_empty():
			continue
		var shape_name := str(b.get("type", "Cube"))
		var csg = _shape_to_csg(shape_name, root)
		var pos_d = b.get("world_pos", {})
		var sc_d = b.get("world_scale", {})
		var pos := Vector3(float(pos_d.get("x", b.get("x", 0))), float(pos_d.get("y", b.get("y", 0))), float(pos_d.get("z", b.get("z", 0))))
		var sc := Vector3(float(sc_d.get("x", b.get("size_x", 1))), float(sc_d.get("y", b.get("size_y", 1))), float(sc_d.get("z", b.get("size_z", 1))))
		var basis := Basis.IDENTITY
		var wb = b.get("world_basis", null)
		if typeof(wb) == TYPE_ARRAY and (wb as Array).size() == 9:
			var a: Array = wb
			basis = Basis(Vector3(float(a[0]), float(a[1]), float(a[2])), Vector3(float(a[3]), float(a[4]), float(a[5])), Vector3(float(a[6]), float(a[7]), float(a[8])))
		elif typeof(wb) == TYPE_DICTIONARY and wb.has("x") and wb.has("y") and wb.has("z"):
			basis = Basis(Vector3(float(wb.x.x),float(wb.x.y),float(wb.x.z)), Vector3(float(wb.y.x),float(wb.y.y),float(wb.y.z)), Vector3(float(wb.z.x),float(wb.z.y),float(wb.z.z)))
		else:
			basis = Basis.from_euler(Vector3(deg_to_rad(float(b.get("rot_x", 0))), deg_to_rad(float(b.get("rot_y", 0))), deg_to_rad(float(b.get("rot_z", 0)))))
		csg.transform = Transform3D(basis.scaled(sc), pos)
		var op := str(e.get("op", "union"))
		csg.operation = CSGShape3D.OPERATION_SUBTRACTION if op == "subtract" else CSGShape3D.OPERATION_UNION
		if with_materials:
			csg.material = _sculpture_op_material(e)
	return root

# Ключ материала операнда скульптуры: только то, что влияет на внешний вид
# (цвет, прозрачность, материал поверхности, масштаб текстуры). Позиция и
# форма куска в подпись не входят — они влияют только на геометрию.
func _sculpture_material_signature(op: Dictionary) -> String:
	var bm: Dictionary = op.get("block", {}) as Dictionary
	# Baked CSG meshes use local vertex coordinates in world units and the
	# sculpture block itself is forced to scale 1, so the material no longer
	# depends on the original block size. Keeping size here made identical
	# materials split into separate surfaces for no visual reason.
	return "%s|%s|%.4f" % [
		str(bm.get("material", "Plastic")),
		str(bm.get("color", "#FFFFFF")),
		float(bm.get("transparency", 0.0)),
	]

func _sculpture_op_material(op: Dictionary) -> Material:
	var bm: Dictionary = op.get("block", {}) as Dictionary
	var color := Color(str(bm.get("color", "#FFFFFF")))
	var alpha := 1.0 - float(bm.get("transparency", 0.0))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(color.r, color.g, color.b, clampf(alpha, 0.0, 1.0))
	if alpha < 1.0:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	var mat_name := str(bm.get("material", "Plastic"))
	# The baked sculpture mesh already stores vertices in world units, and the
	# final block is scale 1. Passing the original block size here multiplied
	# the triplanar projection twice (e.g. a 10x10 wall got a 10x finer
	# texture). ONE keeps one texture tile per world unit, like the source
	# blocks.
	return Materials.apply(mat, mat_name, Vector3.ONE)

func _sculpture_arrays_to_local(arrays: Array, center: Vector3) -> Array:
	var out := arrays.duplicate()
	var verts: PackedVector3Array = out[Mesh.ARRAY_VERTEX]
	for i in verts.size():
		verts[i] = verts[i] - center
	out[Mesh.ARRAY_VERTEX] = verts
	return out

func _bake_sculpture_mesh(ops: Array, use_single_color: bool = false, local_center: Vector3 = Vector3.ZERO) -> ArrayMesh:
	var _perf_t0 := Time.get_ticks_msec()
	var _perf_bake := 0
	if ops.is_empty() or parent == null or not is_instance_valid(parent):
		return null
	var cache_path := WorldBuilder.sculpture_cache_path(ops, use_single_color, local_center)
	var cached := WorldBuilder.load_cached_sculpture(cache_path)
	if cached != null:
		return cached
	if use_single_color:
		var root := _build_sculpture_csg(ops, false)
		root.visible = false
		parent.add_child(root)
		await get_tree().process_frame
		var _t := Time.get_ticks_msec()
		var mesh: ArrayMesh = root.bake_static_mesh() if is_instance_valid(root) else null
		_perf_bake += Time.get_ticks_msec() - _t
		if is_instance_valid(root):
			root.queue_free()
		print("[PERF] _bake_sculpture_mesh single: ops=", ops.size(), " bake_ms=", _perf_bake, " total_ms=", Time.get_ticks_msec() - _perf_t0)
		var single_local := _mesh_to_local(mesh, local_center)
		WorldBuilder.save_cached_sculpture(cache_path, single_local)
		return single_local
	var final_root := _build_sculpture_csg(ops, false)
	final_root.visible = false
	parent.add_child(final_root)
	await get_tree().process_frame
	var _t2 := Time.get_ticks_msec()
	var final_baked: ArrayMesh = final_root.bake_static_mesh() if is_instance_valid(final_root) else null
	_perf_bake += Time.get_ticks_msec() - _t2
	if is_instance_valid(final_root):
		final_root.queue_free()
	if final_baked == null or final_baked.get_surface_count() == 0:
		return null
	# ВСЕ ОПЕРАЦИИ С ОДНИМ МАТЕРИАЛОМ — БЕЗ 48 ПЕРЕСЕЧЕНИЙ.
	#
	# Раньше для каждого union-операнда строился отдельный CSGCombiner3D
	# (запечённый общий меш ∩ операнд) и ждалось по кадру. Скульптура из
	# 48 кусков — 48 кадров, а при 14 скульптурах в проекте — почти 700
	# CSG-построений: редактор замирал на несколько секунд после каждого
	# Ctrl+Z (см. отчёт [PERF] _bake_sculpture_mesh parts total_ms≈4100).
	# Если материал у всех кусков одинаковый (типичный случай: стекло,
	# один цвет), пересечения не нужны вовсе: общий запечённый меш УЖЕ
	# содержит всю геометрию, достаточно назначить ему этот материал.
	var shared_entry: Dictionary = {}
	var shared_sig := ""
	var uniform_material := true
	for entry in ops:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var ue: Dictionary = entry
		if str(ue.get("op", "union")) == "subtract":
			continue
		var sig := _sculpture_material_signature(ue)
		if shared_sig == "":
			shared_sig = sig
			shared_entry = ue
		elif sig != shared_sig:
			uniform_material = false
			break
	if uniform_material and shared_sig != "":
		var local_mesh := _mesh_to_local(final_baked, local_center)
		if local_mesh != null:
			var shared_mat := _sculpture_op_material(shared_entry)
			for si in range(local_mesh.get_surface_count()):
				local_mesh.surface_set_material(si, shared_mat)
		print("[PERF] _bake_sculpture_mesh uniform: ops=", ops.size(),
				" bake_ms=", _perf_bake, " total_ms=", Time.get_ticks_msec() - _perf_t0)
		WorldBuilder.save_cached_sculpture(cache_path, local_mesh)
		return local_mesh
	var out := ArrayMesh.new()
	for entry in ops:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var e: Dictionary = entry
		if str(e.get("op", "union")) == "subtract":
			continue
		var bm: Dictionary = e.get("block", {})
		var comb := CSGCombiner3D.new()
		comb.operation = CSGShape3D.OPERATION_UNION
		var baked_csg := CSGMesh3D.new()
		baked_csg.mesh = final_baked
		baked_csg.operation = CSGShape3D.OPERATION_UNION
		comb.add_child(baked_csg)
		var piece: CSGShape3D = _shape_to_csg(str(bm.get("type", "Cube")), comb)
		if piece == null:
			comb.queue_free()
			continue
		var pos_d = bm.get("world_pos", {})
		var sc_d = bm.get("world_scale", {})
		var pos := Vector3(float(pos_d.get("x", bm.get("x", 0))), float(pos_d.get("y", bm.get("y", 0))), float(pos_d.get("z", bm.get("z", 0))))
		var sc := Vector3(float(sc_d.get("x", bm.get("size_x", 1))), float(sc_d.get("y", bm.get("size_y", 1))), float(sc_d.get("z", bm.get("size_z", 1))))
		var basis := Basis.IDENTITY
		var wb = bm.get("world_basis", null)
		if typeof(wb) == TYPE_ARRAY and (wb as Array).size() == 9:
			var a: Array = wb
			basis = Basis(Vector3(float(a[0]), float(a[1]), float(a[2])), Vector3(float(a[3]), float(a[4]), float(a[5])), Vector3(float(a[6]), float(a[7]), float(a[8])))
		elif typeof(wb) == TYPE_DICTIONARY and wb.has("x") and wb.has("y") and wb.has("z"):
			basis = Basis(Vector3(float(wb.x.x),float(wb.x.y),float(wb.x.z)), Vector3(float(wb.y.x),float(wb.y.y),float(wb.y.z)), Vector3(float(wb.z.x),float(wb.z.y),float(wb.z.z)))
		else:
			basis = Basis.from_euler(Vector3(deg_to_rad(float(bm.get("rot_x", 0))), deg_to_rad(float(bm.get("rot_y", 0))), deg_to_rad(float(bm.get("rot_z", 0)))))
		piece.transform = Transform3D(basis.scaled(sc), pos)
		piece.operation = CSGShape3D.OPERATION_INTERSECTION
		comb.visible = false
		parent.add_child(comb)
		await get_tree().process_frame
		var _t3 := Time.get_ticks_msec()
		var part_mesh: ArrayMesh = comb.bake_static_mesh() if is_instance_valid(comb) else null
		_perf_bake += Time.get_ticks_msec() - _t3
		if is_instance_valid(comb):
			comb.queue_free()
		if part_mesh == null or part_mesh.get_surface_count() == 0:
			continue
		var mat := _sculpture_op_material(e)
		for si in range(part_mesh.get_surface_count()):
			var arrays := part_mesh.surface_get_arrays(si)
			arrays = _sculpture_arrays_to_local(arrays, local_center)
			out.add_surface_from_arrays(part_mesh.surface_get_primitive_type(si), arrays)
			out.surface_set_material(out.get_surface_count() - 1, mat)
	print("[PERF] _bake_sculpture_mesh parts: ops=", ops.size(), " bake_ms=", _perf_bake, " total_ms=", Time.get_ticks_msec() - _perf_t0)
	WorldBuilder.save_cached_sculpture(cache_path, out)
	return out

func _mesh_to_local(mesh: ArrayMesh, center: Vector3) -> ArrayMesh:
	if mesh == null:
		return null
	var out := ArrayMesh.new()
	for si in range(mesh.get_surface_count()):
		var arrays := mesh.surface_get_arrays(si)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for i in verts.size():
			verts[i] = verts[i] - center
		arrays[Mesh.ARRAY_VERTEX] = verts
		out.add_surface_from_arrays(mesh.surface_get_primitive_type(si), arrays)
		var mat = mesh.surface_get_material(si)
		if mat != null:
			out.surface_set_material(out.get_surface_count() - 1, mat)
	return out

func _apply_sculpture_mesh(block, mesh: ArrayMesh, has_per_surface_materials: bool = false) -> void:
	if block == null or not is_instance_valid(block):
		return
	block.mesh = mesh if mesh != null else BoxMesh.new()
	block.set_meta("_sculpture_mesh_has_materials", has_per_surface_materials)
	if has_per_surface_materials and mesh != null:
		for i in range(mesh.get_surface_count()):
			block.set_surface_override_material(i, null)
	for child in block.get_children():
		if child is StaticBody3D:
			for sc in child.get_children():
				if sc is CollisionShape3D:
					if mesh != null and mesh.get_surface_count() > 0:
						var shape = mesh.create_trimesh_shape()
						if shape != null:
							(sc as CollisionShape3D).shape = shape
							sc.position = Vector3.ZERO
							sc.scale = Vector3.ONE
					else:
						var box := BoxShape3D.new()
						box.size = Vector3.ONE
						(sc as CollisionShape3D).shape = box

func _sculpture_center(ops: Array) -> Vector3:
	var c := Vector3.ZERO
	var n := 0
	for entry in ops:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var b: Dictionary = (entry as Dictionary).get("block", {})
		var p = b.get("world_pos", {})
		if typeof(p) == TYPE_DICTIONARY:
			c += Vector3(float(p.get("x", 0)), float(p.get("y", 0)), float(p.get("z", 0)))
			n += 1
	if n > 0:
		c /= float(n)
	return c

func _sculpture_rebase_ops(ops: Array, from_origin: Vector3, to_origin: Vector3, from_basis: Basis, to_basis: Basis) -> Array:
	var delta_basis := to_basis * from_basis.inverse()
	var out: Array = []
	for raw in ops:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var e: Dictionary = (raw as Dictionary).duplicate(true)
		var bm: Dictionary = (e.get("block", {}) as Dictionary).duplicate(true)
		if bm.is_empty():
			out.append(e)
			continue
		var wpv = bm.get("world_pos", {})
		var wp := Vector3(float(wpv.get("x", bm.get("x", 0))), float(wpv.get("y", bm.get("y", 0))), float(wpv.get("z", bm.get("z", 0)))) if typeof(wpv) == TYPE_DICTIONARY else Vector3(float(bm.get("x",0)),float(bm.get("y",0)),float(bm.get("z",0)))
		wp = to_origin + delta_basis * (wp - from_origin)
		var wbv = bm.get("world_basis", null)
		var wb := Basis.IDENTITY
		if typeof(wbv) == TYPE_ARRAY and (wbv as Array).size() == 9:
			var a: Array = wbv
			wb = Basis(Vector3(float(a[0]),float(a[1]),float(a[2])), Vector3(float(a[3]),float(a[4]),float(a[5])), Vector3(float(a[6]),float(a[7]),float(a[8])))
		elif typeof(wbv) == TYPE_DICTIONARY and wbv.has("x") and wbv.has("y") and wbv.has("z"):
			wb = Basis(Vector3(float(wbv.x.x),float(wbv.x.y),float(wbv.x.z)), Vector3(float(wbv.y.x),float(wbv.y.y),float(wbv.y.z)), Vector3(float(wbv.z.x),float(wbv.z.y),float(wbv.z.z)))
		else:
			wb = Basis.from_euler(Vector3(deg_to_rad(float(bm.get("rot_x",0))), deg_to_rad(float(bm.get("rot_y",0))), deg_to_rad(float(bm.get("rot_z",0)))))
		wb = (delta_basis * wb).orthonormalized()
		bm["world_pos"] = {"x": wp.x, "y": wp.y, "z": wp.z}
		bm["world_basis"] = [wb.x.x,wb.x.y,wb.x.z, wb.y.x,wb.y.y,wb.y.z, wb.z.x,wb.z.y,wb.z.z]
		bm["x"] = wp.x; bm["y"] = wp.y; bm["z"] = wp.z
		var eu := wb.get_euler()
		bm["rot_x"] = rad_to_deg(eu.x); bm["rot_y"] = rad_to_deg(eu.y); bm["rot_z"] = rad_to_deg(eu.z)
		e["block"] = bm
		out.append(e)
	return out

func _sculpture_mesh_key(ops: Array, use_single: bool, center: Vector3) -> String:
	var payload := JSON.stringify(ops) + "|" + ("1" if use_single else "0") + "|"
	payload += "%.4f,%.4f,%.4f" % [center.x, center.y, center.z]
	return payload.sha256_text()

func _rebuild_sculpture_geometry(block, metadata: Dictionary, serial: int = -1) -> bool:
	var ops = metadata.get("sculpture_ops", [])
	if typeof(ops) != TYPE_ARRAY or (ops as Array).is_empty():
		return false
	var target_pos := Vector3(float(metadata.get("x", block.position.x)), float(metadata.get("y", block.position.y)), float(metadata.get("z", block.position.z)))
	var target_rot := Vector3(deg_to_rad(float(metadata.get("rot_x", 0.0))), deg_to_rad(float(metadata.get("rot_y", 0.0))), deg_to_rad(float(metadata.get("rot_z", 0.0))))
	# Sculpture ops store position, rotation and size separately. The origin
	# basis below is rotation only; comparing it with a basis that includes
	# block scale made the first Union on a scaled wall (10x10x1) "rebase" all
	# operands by that scale, which moved the hole far below its real spot.
	var target_rot_basis := Basis.from_euler(target_rot)
	var has_origin := metadata.has("sculpt_origin_x") and metadata.has("sculpt_origin_y") and metadata.has("sculpt_origin_z")
	var old_origin := Vector3(float(metadata.get("sculpt_origin_x", target_pos.x)), float(metadata.get("sculpt_origin_y", target_pos.y)), float(metadata.get("sculpt_origin_z", target_pos.z)))
	var old_basis := Basis.IDENTITY
	if metadata.has("sculpt_origin_basis") and typeof(metadata.get("sculpt_origin_basis")) == TYPE_ARRAY and (metadata.get("sculpt_origin_basis") as Array).size() == 9:
		var a: Array = metadata.get("sculpt_origin_basis")
		old_basis = Basis(Vector3(float(a[0]),float(a[1]),float(a[2])), Vector3(float(a[3]),float(a[4]),float(a[5])), Vector3(float(a[6]),float(a[7]),float(a[8])))
	elif has_origin:
		old_basis = target_rot_basis
	var origin_changed := (not has_origin) or old_origin.distance_to(target_pos) > 0.0001 or not old_basis.is_equal_approx(target_rot_basis)
	if has_origin and origin_changed:
		ops = _sculpture_rebase_ops(ops, old_origin, target_pos, old_basis, target_rot_basis)
	if not has_origin:
		metadata["sculpt_origin_x"] = target_pos.x
		metadata["sculpt_origin_y"] = target_pos.y
		metadata["sculpt_origin_z"] = target_pos.z
		metadata["sculpt_origin_basis"] = [1,0,0,0,1,0,0,0,1]
	metadata["sculpture_ops"] = (ops as Array).duplicate(true)
	block.set_meta("sculpture_ops", (ops as Array).duplicate(true))
	var use_single_color := bool(metadata.get("sculpture_use_single_color", false))
	# ПОВТОРНЫЙ ПЕРЕСЧЁТ НЕ НУЖЕН, ЕСЛИ ГЕОМЕТРИЯ НЕ ИЗМЕНИЛАСЬ.
	#
	# Отмена действия восстанавливает мир и заново ставит в очередь
	# пересборку КАЖДОЙ скульптуры. До этой проверки 14 скульптур по 48
	# кусков заново пеклись на каждый Ctrl+Z (несколько секунд фриза),
	# хотя меш уже лежит на блоке и совпадает с метаданными. Ключ
	# учитывает операции, центр и режим цвета: изменение формы, цвета
	# кусков или перемещение скульптуры его меняет и пересборка идёт.
	var mesh_key := _sculpture_mesh_key(ops, use_single_color, target_pos)
	if str(block.get_meta("_sculpt_mesh_hash", "")) == mesh_key:
		var cur_mesh = block.mesh
		if cur_mesh is Mesh and (cur_mesh as Mesh).get_surface_count() > 0:
			return true
	var mesh: ArrayMesh = await _bake_sculpture_mesh(ops, use_single_color, target_pos)
	if not is_instance_valid(block):
		return false
	if serial >= 0 and int(block.get_meta("_sculpt_rebuild_serial", -1)) != serial:
		return false
	if mesh == null or mesh.get_surface_count() == 0:
		return false
	var final_origin := target_pos
	if not has_origin:
		var aabb := mesh.get_aabb()
		var center_offset := aabb.position + aabb.size * 0.5
		if center_offset.length() > 0.001:
			final_origin = target_pos + center_offset
			mesh = _mesh_to_local(mesh, center_offset)
	_apply_sculpture_mesh(block, mesh, not use_single_color)
	if use_single_color:
		var color := Color(str(metadata.get("color", "#FFFFFF")))
		var alpha := 1.0 - float(metadata.get("transparency", 0.0))
		var smat := StandardMaterial3D.new()
		smat.albedo_color = Color(color.r, color.g, color.b, clampf(alpha, 0.0, 1.0))
		if alpha < 1.0:
			smat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		smat.cull_mode = BaseMaterial3D.CULL_BACK
		var mat_out: Material = Materials.apply(smat, str(metadata.get("material", "Plastic")), Vector3.ONE)
		for i in range(block.mesh.get_surface_count()):
			block.set_surface_override_material(i, mat_out)
	block.position = final_origin
	block.scale = Vector3.ONE
	block.rotation = Vector3.ZERO
	metadata["x"] = final_origin.x
	metadata["y"] = final_origin.y
	metadata["z"] = final_origin.z
	metadata["size_x"] = 1.0
	metadata["size_y"] = 1.0
	metadata["size_z"] = 1.0
	metadata["rot_x"] = 0.0
	metadata["rot_y"] = 0.0
	metadata["rot_z"] = 0.0
	metadata["sculpt_origin_x"] = final_origin.x
	metadata["sculpt_origin_y"] = final_origin.y
	metadata["sculpt_origin_z"] = final_origin.z
	metadata["sculpt_origin_basis"] = [1,0,0,0,1,0,0,0,1]
	block.set_meta("_sculpt_mesh_hash", mesh_key)
	return true

func _deferred_rebuild_sculpture(block_id: String) -> void:
	if block_id.is_empty():
		return
	_sculpt_rebuild_queue.append(block_id)
	if _sculpt_rebuild_running:
		return
	_sculpt_rebuild_running = true
	_process_sculpt_rebuild_queue()

var _sculpt_rebuild_queue: Array = []
var _sculpt_rebuild_running := false

# One sculpture per frame: CSG building is expensive and running all queued
# sculptures at once produced a visible 200-300 ms freeze on world load.
func _process_sculpt_rebuild_queue() -> void:
	while not _sculpt_rebuild_queue.is_empty():
		var next_id := str(_sculpt_rebuild_queue.pop_front())
		await get_tree().process_frame
		await _rebuild_sculpture_one(next_id)
	_sculpt_rebuild_running = false

func _rebuild_sculpture_one(block_id: String) -> void:
	var _perf_t0 := Time.get_ticks_msec()
	var block = get_block_by_id(block_id)
	if block == null or not block_metadata.has(block):
		return
	var meta: Dictionary = block_metadata[block]
	if str(meta.get("type", "")) != "Sculpture":
		return
	var hash_before := str(block.get_meta("_sculpt_mesh_hash", ""))
	var serial := int(block.get_meta("_sculpt_rebuild_serial", 0)) + 1
	block.set_meta("_sculpt_rebuild_serial", serial)
	await _rebuild_sculpture_geometry(block, meta, serial)
	if not is_instance_valid(block) or not block_metadata.has(block):
		return
	if int(block.get_meta("_sculpt_rebuild_serial", -1)) != serial:
		return
	block_metadata[block] = meta
	var changed := str(block.get_meta("_sculpt_mesh_hash", "")) != hash_before
	if changed:
		_sync_blocks_to_project()
		print("[PERF] _deferred_rebuild_sculpture: id=", block_id,
				" ops=", (meta.get("sculpture_ops", []) as Array).size(),
				" ms=", Time.get_ticks_msec() - _perf_t0)

var _id_counter = 0
func _generate_unique_id() -> String:
	_id_counter += 1
	return str(Time.get_ticks_usec()) + "_" + str(_id_counter)

# Буфер «скопированной модели» (Ctrl+C / Ctrl+V): сериализованное поддерево
var entity_clipboard: Dictionary = {}
# Смещение «гусенички» при повторных вставках модели, чтобы копии не накладывались
var _entity_paste_offset := 1
# Буфер скрипта (Copy/Cut/Paste)
var script_clipboard: Dictionary = {}
var _script_paste_offset := 1
# Глубина массовой синхронизации. Пока > 0, промежуточные вызовы
# _sync_*_to_project() не сериализуют весь мир. Раньше duplicate_entity()
# на каждый добавленный блок заново собирал ВСЕ блоки сцены — на большой
# модели это давало квадратичную задержку (Curve «дико лагал»).
var _bulk_sync_depth := 0
# Коалесценция синхронизации блоков с ProjectManager: при серии изменений
# за кадр полный снимок всех блоков собирается ОДИН раз, а не на каждое
# действие. Иначе добавление объектов на большом мире заметно фризило.
var _blocks_sync_queued := false
var _blocks_sync_flush_scheduled := false
var _component_sync_queued := false
var _block_material_cache: Dictionary = {}

var blocks_revision := 0
var entities_revision := 0
var scripts_revision := 0

func begin_bulk_sync() -> void:
	_bulk_sync_depth += 1

func end_bulk_sync() -> void:
	if _bulk_sync_depth > 0:
		_bulk_sync_depth -= 1
	if _bulk_sync_depth == 0:
		_sync_blocks_to_project()
		_sync_entities_to_project()
		_sync_scripts_to_project()
		if _component_sync_queued:
			_component_sync_queued = false
			_flush_component_nodes()

# Создаёт новый блок выбранной формы в сцене и добавляет в blocks/metadata.
func add_block(shape_name: String = "Cube", pos: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var block = MeshInstance3D.new()
	var mesh = BlockShapes.create_mesh(shape_name)
	block.mesh = mesh
	block.position = pos
	
	var body = StaticBody3D.new()
	body.name = "BlockBody"
	body.input_ray_pickable = true
	body.collision_layer = 1
	body.collision_mask = 1
	
	# Коллизия повторяет форму блока (Sphere/Cylinder/Wedge/Torus — точная,
	# а не «квадратная»). Форма единичная — масштаб даёт block.scale.
	var shape = CollisionShape3D.new()
	shape.shape = BlockShapes.create_collision_shape(shape_name, mesh)
	shape.position = Vector3.ZERO
	body.add_child(shape)
	block.add_child(body)
	
	parent.add_child(block)
	
	var block_id = _generate_unique_id()
	block.set_meta("id", block_id)
	block.set_meta("name", shape_name)
	
	var metadata = {
		"id": block_id,
		"type": shape_name,
		"material": "Plastic",
		# Седушка — чёрная по умолчанию (цвет «Black» из палитры Roblox,
		# #111111 — не абсолютный 0,0,0, иначе грани не различить).
		"color": "#111111" if shape_name == "SeatBlock" else "#FF8C00",
		"transparency": 0.0,
		"parent_id": "",
		"rot_x": 0.0,
		"rot_y": 0.0,
		"rot_z": 0.0,
		"size_x": 1.0,
		"size_y": 1.0,
		"size_z": 1.0,
		"x": pos.x,
		"y": pos.y,
		"z": pos.z,
		"name": shape_name,
		# Anchor tool: new blocks start frozen (no rigid-body simulation).
		"anchored": true,
		"can_collide": true,
		"locked": false
	}
	# НАЧАЛЬНЫЙ РАЗМЕР ОСОБЫХ ФОРМ — ЧЕРЕЗ МАСШТАБ.
	#
	# Все меши теперь ЕДИНИЧНЫЕ (1x1x1), поэтому толщина площадок задаётся
	# масштабом по Y. Так «scale = метры» выполняется для ВСЕХ форм, и
	# ресайз, ручки, snap и позиционирование работают одинаково.
	match shape_name:
		"SpawnBlock":
			metadata["size_y"] = SpawnBlock.THICKNESS
		"SeatBlock":
			metadata["size_y"] = SeatBlock.SEAT_THICKNESS
	block_metadata[block] = metadata
	_apply_properties_to_block(block, metadata)
	# Позиция по Y ПЕРЕСЧИТЫВАЕТСЯ: центр должен стоять так, чтобы НИЗ блока
	# касался поверхности. Позиция пришла уже с учётом полувысоты, но
	# теперь полувысота = size_y / 2 (0.05 вместо 0.5).
	block.position.y = pos.y
	blocks.append(block)
	return block

# Сохраняет ВСЕ блоки в проект (вызывается отложенно, чтобы не блокировать UI)
func save_project() -> bool:
	# Сохраняет ВСЕ блоки проекта. Сначала обновляет данные из живой сцены,
	# затем пишет файл. Возвращает false, если файл ещё не выбран (тогда UI
	# предложит «Save As»).
	if project_manager == null:
		print("⚠️ No ProjectManager - cannot save (blocks in scene: ", blocks.size(), ")")
		return false
	# Тихий ранний выход: файл ещё не выбран (не было Save/Save As).
	# Без этого каждое движение мыши спамило «No project loaded».
	if project_manager.get_project_path().is_empty():
		return false
	var blocks_data = _sanitize_blocks_data(_get_all_blocks_data())

	# ====================================================================
	# ЗАЩИТА ОТ УНИЧТОЖЕНИЯ МИРА ПУСТЫМ СОХРАНЕНИЕМ.
	#
	# Была опасная ошибка: если мир по какой-то причине не загрузился
	# (сбой загрузки, выход из игры до готовности сцены, гонка при
	# старте), массив blocks оказывался ПУСТ, и save_project честно
	# записывал пустой файл — мир уничтожался навсегда. Открыв проект
	# снова, пользователь видел пустую сцену.
	#
	# Правило: НЕ записываем пустой список блоков, если в файле уже
	# есть блоки. Пустой мир можно сохранить только осознанно — через
	# «New Project» (там файл ещё не существует) или Save As в новый путь.
	# ====================================================================
	if blocks_data.is_empty():
		var pd_now = _project_blocks_in_memory()
		if not pd_now.is_empty():
			print("🛑 SAVE BLOCKED: blocks in scene = 0, but project has ",
					pd_now.size(), " block(s). The file was NOT overwritten to avoid ",
					"destroying the world. If an empty world is really intended, use ",
					"File -> New Project.")
			return false
		var saved_count := _blocks_in_file()
		if saved_count > 0:
			print("🛑 SAVE BLOCKED: blocks in scene = 0, but file has ",
					saved_count, " block(s). The file was NOT overwritten.")
			return false
		# И в памяти, и в файле пусто — сохранять нечего, но и вреда нет.

	project_manager.update_blocks(blocks_data)
	project_manager.update_scripts(_duplicate_scripts())
	# МОДЕЛИ И КОМПОНЕНТЫ (Light) ТОЖЕ ЗАПИСЫВАЮТСЯ.
	#
	# Раньше сохранялись только блоки и скрипты: при перезагрузке проекта
	# пропадали все Model и источники света, а блоки теряли принадлежность
	# к модели. Теперь сущности пишутся отдельным списком
	# (Id/Type/Name/ParentId + свойства Light).
	#
	# Пишем НАПРЯМУЮ в данные проекта: у ProjectManager может не быть
	# метода update_entities, а формат known — ключ "entities".
	var pd = project_manager.get_project_data() \
			if project_manager.has_method("get_project_data") else null
	if typeof(pd) == TYPE_DICTIONARY:
		(pd as Dictionary)["entities"] = entities.duplicate(true)
	return project_manager.save_project()


# Блоки, которые уже лежат в памяти проекта (загруженные из файла).
# Нужны, чтобы отличить «мир действительно пуст» от «мир не загрузился».
func _project_blocks_in_memory() -> Array:
	if project_manager == null:
		return []
	if project_manager.has_method("get_project_data"):
		var pd = project_manager.get_project_data()
		if typeof(pd) == TYPE_DICTIONARY:
			var arr = (pd as Dictionary).get("blocks", [])
			if typeof(arr) == TYPE_ARRAY:
				return arr
	return []


# Сколько блоков записано в файле проекта (читаем с диска).
# Используется как последняя страховка: даже если в памяти пусто,
# смотрим, что уже сохранено, и не затираем непустой файл пустым.
func _blocks_in_file() -> int:
	if project_manager == null:
		return 0
	var path := str(project_manager.get_project_path())
	if path == "" or not FileAccess.file_exists(path):
		return 0
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return 0
	var txt := f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(txt)
	if typeof(parsed) != TYPE_DICTIONARY:
		return 0
	var arr = (parsed as Dictionary).get("blocks", [])
	if typeof(arr) != TYPE_ARRAY:
		return 0
	return arr.size()

# Приводит числовые поля метаданных к безопасным float (защита от NaN/строк,
# из-за которых JSON.stringify/загрузка могут падать).
func _sanitize_blocks_data(blocks_data: Array) -> Array:
	var numeric_keys = ["X", "Y", "Z", "RotX", "RotY", "RotZ",
			"SizeX", "SizeY", "SizeZ", "Transparency"]
	for meta in blocks_data:
		if typeof(meta) != TYPE_DICTIONARY:
			continue
		for key in numeric_keys:
			if not meta.has(key):
				continue
			var v = meta[key]
			if typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT:
				if not is_finite(float(v)):
					meta[key] = 0.0
			elif typeof(v) == TYPE_STRING:
				var f = v.to_float()
				meta[key] = f if is_finite(f) else 0.0
	return blocks_data

# Обновляет одно свойство блока (color/transparency/x/y/z/...) и применяет
# его к сцене через _apply_properties_to_block. Файл на диск НЕ пишется -
# только Ctrl+S (save_project) записывает проект.
func update_block_property(block, prop: String, value):
	if block == null or not is_instance_valid(block):
		return
	if not block_metadata.has(block):
		return
	# Защита от «мусорных» чисел (NaN/Inf) - иначе сцена зависает
	if typeof(value) == TYPE_FLOAT or typeof(value) == TYPE_INT:
		if not is_finite(float(value)):
			return
	block_metadata[block][prop] = value
	_apply_properties_to_block(block, block_metadata[block])
	blocks_revision += 1
	# СИНХРОНИЗАЦИЮ С ПРОЕКТОМ ЗДЕСЬ НЕ ДЕЛАЕМ.
	#
	# Раньше вызывался _sync_blocks_to_project(), который заново собирал
	# данные ВСЕХ блоков мира на КАЖДОЕ движение ползунка прозрачности или
	# смену цвета. На большом мире это давало заметный фриз.
	#
	# Данные и так лежат в block_metadata в актуальном виде, а в проект они
	# попадут при сохранении (save_project обходит блоки один раз) или при
	# Play (get_all_blocks_data). Для мгновенной реакции сцены этого
	# достаточно — _apply_properties_to_block уже применил изменение.

func get_block_by_id(block_id: String):
	for block in blocks:
		if is_instance_valid(block) and block.has_meta("id"):
			if str(block.get_meta("id")) == block_id:
				return block
	return null

# Team Create: удалить блок по id, не трогая остальной мир.
func remove_block_by_id(block_id: String) -> bool:
	var block = get_block_by_id(block_id)
	if block == null:
		return false
	remove_block(block)
	return true

# Team Create: заменить сущности/скрипты снимком, не пересобирая блоки.
func apply_entities_and_scripts(entities_data: Array, scripts_data: Array) -> void:
	entities = []
	for e in entities_data:
		if typeof(e) == TYPE_DICTIONARY:
			entities.append((e as Dictionary).duplicate(true))
	scripts = []
	for s in scripts_data:
		if typeof(s) == TYPE_DICTIONARY:
			scripts.append((s as Dictionary).duplicate(true))
	if has_method("_rebuild_light_nodes"):
		call("_rebuild_light_nodes")
	_sync_entities_to_project()
	if project_manager:
		project_manager.update_scripts(_duplicate_scripts())

# ------------------------------------------------- MisLua: обход дерева
# Единый контракт для MisLuaAPI.bind_hierarchy(): блоки, Model/Folder,
# компоненты и скрипты — все дети видны FindFirstChild/GetChildren.

func mislua_get_instance(target_id: String) -> Dictionary:
	for block in blocks:
		if is_instance_valid(block) and block.has_meta("id") \
				and str(block.get_meta("id")) == target_id:
			var meta: Dictionary = block_metadata.get(block, {})
			return {
				"Id": target_id,
				"Name": str(meta.get("Name", meta.get("name", block.get_meta("name", "Block")))),
				"Type": "Block",
				"ParentId": str(meta.get("parent_id", block.get_meta("parent_id", ""))),
			}
	for e in entities:
		if str(e.get("Id", "")) == target_id:
			return (e as Dictionary).duplicate(true)
	for s in scripts:
		if str(s.get("Id", "")) == target_id:
			return {
				"Id": target_id,
				"Name": str(s.get("Name", "Script")),
				"Type": "Script",
				"ParentId": str(s.get("ParentId", "")),
			}
	return {}

func mislua_get_children(target_id: String) -> Array:
	var out: Array = []
	for block in blocks:
		if is_instance_valid(block) and block.has_meta("id") \
				and str(block.get_meta("parent_id", "")) == target_id:
			out.append(str(block.get_meta("id")))
	for e in entities:
		if str(e.get("ParentId", "")) == target_id:
			out.append(str(e.get("Id", "")))
	for s in scripts:
		if str(s.get("ParentId", "")) == target_id:
			out.append(str(s.get("Id", "")))
	return out

func mislua_get_block_node(block_id: String):
	return get_block_by_id(block_id)

func mislua_get_block_meta(block_id: String) -> Dictionary:
	var block = get_block_by_id(block_id)
	return block_metadata[block] if block != null and block_metadata.has(block) else {}

func mislua_block_changed(block_id: String) -> Callable:
	var block = get_block_by_id(block_id)
	if block == null:
		return Callable()
	return Callable(self, "refresh_block_from_meta").bind(block)

# Пересоздаёт материал/геометрию блока из его метаданных (используется
# apperance-адаптером MisLua после изменения цвета/прозрачности/позиции).
func refresh_block_from_meta(block) -> void:
	if block == null or not is_instance_valid(block):
		return
	if block_metadata.has(block):
		_apply_properties_to_block(block, block_metadata[block])
		# Скрипт мог изменить цвет/прозрачность/позицию — обновляем память
		# ProjectManager (файл по-прежнему пишется только по Ctrl+S), чтобы
		# Play и следующий Save брали актуальные данные.
		_sync_blocks_to_project()

func get_block_metadata(block) -> Dictionary:
	if block_metadata.has(block):
		return block_metadata[block]
	return {}

# ------------------------------------------------- сущности (Model/Group)

func load_entities_from_data(data: Dictionary):
	entities = []
	# Новый формат (.mproj) пишет ключ в нижнем регистре «entities»,
	# старый — «Entities»; читаем оба.
	var ent = data.get("entities", data.get("Entities", []))
	if typeof(ent) == TYPE_ARRAY:
		for e in ent:
			if typeof(e) == TYPE_DICTIONARY:
				entities.append((e as Dictionary).duplicate(true))
	# ДИАГНОСТИКА: видно, что реально пришло из файла и сколько
	# источников света будет создано. Без неё «сущности не грузятся»
	# невозможно отличить от «в файле их нет».
	var light_count := 0
	for e2 in entities:
		if str(e2.get("Type", "")) == "Light":
			light_count += 1
	print("📦 load_entities_from_data: ", entities.size(), " entities (",
			light_count, " lights), keys in data: ", data.keys())
	# Старые проекты могли сохранить TextLabel/Decal/ClickDetector с
	# ParentId модели. Такие компоненты «висели» в центре модели; при
	# загрузке перевешиваем их на реальный блок, чтобы подпись снова
	# стояла на грани.
	_normalize_component_parents()
	_rebuild_light_nodes()
	# Компоненты Sound/TextLabel/ClickDetector — ноды пересоздаются вместе
	# со светом, чтобы сцена и при перезагрузке соответствовала данным.
	_rebuild_component_nodes()

func get_entities() -> Array:
	return _duplicate_entities()

func _duplicate_entities() -> Array:
	var out: Array = []
	for e in entities:
		out.append((e as Dictionary).duplicate(true))
	return out

# Создаёт сущность Model/Folder/Light. Light — компонент источника света
# (Point/Spot) со свойствами Range/Brightness/Color/Angle.
#
# Тип "Group" БОЛЬШЕ НЕ СОЗДАЁТСЯ: он дублировал Model и путал дерево.
# Старые проекты с Group продолжают работать — при загрузке такой тип
# приводится к Model (существующие данные не ломаются).
#
# Свет ОБЯЗАН быть прикреплён к объекту (блок/модель): parent_id пуст —
# сущность не создаётся. Возвращает копию записи ({} — не удалось).
func add_entity(type: String, name: String = "", parent_id: String = "") -> Dictionary:
	if type == "Group":
		type = "Model"
	var known := ["Model", "Folder", "Light", "Sound", "TextLabel", "ClickDetector", "TouchDetector", "Decal", "PhysicsMove", "Weld", "Value"]
	if not known.has(type):
		type = "Model"
	# Компоненты ОБЯЗАНЫ быть прикреплены к объекту (блок/модель)
	var needs_parent := ["Light", "Sound", "TextLabel", "ClickDetector", "TouchDetector", "Decal", "PhysicsMove", "Weld", "Value"]
	if needs_parent.has(type) and parent_id == "":
		print("❌ ", type, " requires a parent object (block/model)")
		return {}
	# TextLabel/Decal/ClickDetector позиционируются от ГРАНИ блока. Если
	# выбран родитель-модель, сразу цепляем к её блоку, иначе компонент
	# окажется в центре модели вместо поверхности.
	if _component_needs_block(type):
		var parent_entity := get_entity(parent_id)
		if not parent_entity.is_empty():
			var pt := str(parent_entity.get("Type", ""))
			if pt == "Model" or pt == "Folder":
				var member_block := _first_block_in_entity(parent_id)
				if member_block == "":
					print("❌ ", type, " cannot be added to an empty model — put a block inside first")
					return {}
				parent_id = member_block
	var e := {
		"Id": _generate_unique_id(),
		"Type": type,
		"Name": name if name != "" else type,
		"ParentId": parent_id,
	}
	# PrimaryPart — «главный» блок модели (как PrimaryPart в Roblox Studio).
	# ПО УМОЛЧАНИЮ НЕ ЗАДАН (пустая строка): тогда все действия с моделью
	# идут через её ГЕОМЕТРИЧЕСКИЙ ЦЕНТР. Если пользователь назначит
	# PrimaryPart, центр вращения сместится в него — см. get_entity_pivot().
	if type == "Model" or type == "Group":
		e["PrimaryPart"] = ""
	if type == "Light":
		e["LightType"] = "Point"
		e["Range"] = 10.0
		e["Brightness"] = 2.0
		e["Color"] = "#FFFFFF"
		# Полный угол конуса Spot: 89° (half ≈ 44.5°) — широкий и сразу заметный,
		# как дефолтный свет в Roblox Studio. Узкий 45° выглядит «пятном».
		e["Angle"] = 89.0
		# Направление луча Spot относительно родителя (грань объекта)
		e["Facing"] = "Top"
		# Свободный угол луча поверх Facing: RotX — наклон, RotY — доворот
		e["RotX"] = 0.0
		e["RotY"] = 0.0
	elif type == "Sound":
		# SOUND: файл из папки проекта, громкость, дальность, вкл/выкл.
		#
		# Path — путь ОТНОСИТЕЛЬНО res:// (например "sounds/click.wav").
		# Хранится относительным, чтобы проект переносился на другую машину:
		# абсолютные пути сломались бы сразу после переноса.
		e["Path"] = ""
		# Volume — множитель громкости 0..1 (1 = как записан файл).
		e["Volume"] = 1.0
		# Range — дальность слышимости в метрах (0 = слышно везде, без затухания).
		e["Range"] = 30.0
		# Enabled — выключённый звук не играет, но настройки сохраняются.
		e["Enabled"] = true
		# Looped — повторять ли файл по кругу.
		e["Looped"] = false
		# Playing — служебный флаг из старых проектов. В игре звук стартует
		# автоматически при включённом Enabled, в редакторе молчит.
		e["Playing"] = false
	elif type == "TextLabel":
		# TEXT LABEL: объёмная подпись рядом с объектом.
		e["Text"] = "Text"
		# Face — к какой грани прикреплена: Top/Bottom/Front/Back/Left/Right
		e["Face"] = "Top"
		e["Color"] = "#FFFFFF"
		# Font — семейство шрифта: default/mono/serif/hand
		e["Font"] = "default"
		# FontSize — размер шрифта в пикселях; масштабируется с расстоянием.
		e["FontSize"] = 48
		# Bold / Italic — начертание
		e["Bold"] = false
		e["Italic"] = false
		# Offset — отступ от грани (текст и так приподнят на половину глифа)
		e["Offset"] = 0.02
		# Rotation — поворот подписи вокруг нормали грани, в градусах.
		e["Rotation"] = 0.0
		# Stretch — растянуть подпись на всю ширину грани (по умолчанию нет,
		# чтобы буквы сохраняли форму и не искажались).
		e["Stretch"] = false
		# AutoScale — вписать подпись в грань с сохранением пропорций.
		e["AutoScale"] = false
		# Visible — показывать ли подпись
		e["Visible"] = true
	elif type == "Decal":
		# DECAL: картинка из библиотеки MisCreate по ссылке astid:<число>.
		# Пока AssetId пуст, на грани видна полупрозрачная заглушка.
		e["AssetId"] = ""
		e["Face"] = "Front"
		# Size — доля грани (0.05..1.0). Stretch — растянуть картинку на всю
		# выбранную область без сохранения пропорций (по умолчанию включено:
		# декаль должна закрывать грань парта целиком).
		e["Size"] = 1.0
		e["Stretch"] = true
		e["Transparency"] = 0.0
		e["Offset"] = 0.005
		e["Visible"] = true
	elif type == "ClickDetector":
		# CLICK DETECTOR: посылает сигналы скриптам при клике по объекту.
		#
		# Настройки — какие кнопки отслеживать. Скрипт подписывается на
		# события click / rightclick / wheelclick (см. MisLua).
		e["LeftClick"] = true
		e["RightClick"] = true
		e["WheelClick"] = false
		# MaxDistance — с какого расстояния клик ещё засчитывается (метры).
		e["MaxDistance"] = 50.0
	elif type == "TouchDetector":
		# TOUCH DETECTOR: помечает блок/модель зоной касания. В отличие от
		# ClickDetector ничего не перехватывает мышью — нужен только чтобы
		# Touched(target) / OnTouch срабатывали именно на этой зоне.
		e["Enabled"] = true
	elif type == "PhysicsMove":
		# PHYSICS MOVE: постоянная сила, тянущая блок/модель.
		# LookVector — направление, Force — сила (Н), Speed — предел скорости.
		e["LookVector"] = {"x": 0.0, "y": 1.0, "z": 0.0}
		e["Force"] = 50.0
		e["Speed"] = 10.0
		e["Enabled"] = true
		# UseOwnDirection — тянуть вдоль локальной -Z самого блока
		# (аналог part.CFrame.LookVector в Roblox).
		e["UseOwnDirection"] = false
	elif type == "Weld":
		# WELD: жёсткая сварка двух блоков. C0 — опорный блок, C1 — тот,
		# который крепится к C0.
		e["C0"] = ""
		e["C1"] = ""
	elif type == "Value":
		# VALUE: пользовательское значение компонента. Хранит тип
		# (Bool/Int/String) и само значение. Меняется из Properties и
		# из скриптов (script.parent.value.value / .type).
		e["ValueType"] = "Bool"
		e["Value"] = false
	entities.append(e)
	_sync_entities_to_project()
	# Синхронизация ноды компонента: свет, звук, подпись и детектор кликов
	# создаются/обновляются сразу, а не при следующей перезагрузке проекта.
	match type:
		"Light":
			sync_light_node((e as Dictionary).duplicate(true))
		"Sound":
			sync_sound_node((e as Dictionary).duplicate(true))
		"TextLabel":
			sync_text_node((e as Dictionary).duplicate(true))
		"ClickDetector":
			sync_click_node((e as Dictionary).duplicate(true))
		"Decal":
			sync_decal_node((e as Dictionary).duplicate(true))
		"PhysicsMove":
			sync_physicsmove_node((e as Dictionary).duplicate(true))
		"Weld":
			sync_weld_node((e as Dictionary).duplicate(true))
	return (e as Dictionary).duplicate(true)

func get_entity(entity_id: String) -> Dictionary:
	for e in entities:
		if str(e.get("Id", "")) == entity_id:
			return (e as Dictionary).duplicate(true)
	return {}

# Сценическая нода компонента по id (TextLabel/Decal/Light/Sound/ClickDetector).
# Нужна редактору для рамки выделения: компонент — не блок, у него нет
# записи в block_metadata, но его нода знает свой мировой габарит.
func get_entity_node(entity_id: String) -> Node3D:
	var maps: Array = [text_nodes, decal_nodes, light_nodes, sound_nodes, click_nodes]
	for m in maps:
		var n = (m as Dictionary).get(entity_id)
		if n != null and is_instance_valid(n) and n is Node3D:
			return n as Node3D
	return null

func rename_entity(entity_id: String, new_name: String):
	for e in entities:
		if str(e.get("Id", "")) == entity_id:
			e["Name"] = new_name
			_sync_entities_to_project()
			return

# Имя объекта по id (сущность или блок) — для отображения «Parent» в панели
func get_object_name(target_id: String) -> String:
	for e in entities:
		if str(e.get("Id", "")) == target_id:
			return str(e.get("Name", "?"))
	for b in blocks:
		if is_instance_valid(b) and b.has_meta("id") and str(b.get_meta("id")) == target_id:
			return str(b.get_meta("name", "?"))
	return ""

func remove_entity(entity_id: String):
	# Свет-нода Light-сущности удаляется вместе с сущностью
	var rem_light: Light3D = light_nodes.get(entity_id)
	if rem_light != null and is_instance_valid(rem_light):
		rem_light.queue_free()
	light_nodes.erase(entity_id)
	# Ноды компонентов Sound/TextLabel/ClickDetector тоже удаляются
	for i2 in range(entities.size() - 1, -1, -1):
		var e2: Dictionary = entities[i2]
		if str(e2.get("Id", "")) == entity_id:
			_remove_component_entity(entity_id, str(e2.get("Type", "")))
			break
	# Удаляем сущность и отвязываем её детей (блоки и скрипты — обратно в мир)
	for i in range(entities.size() - 1, -1, -1):
		if str(entities[i].get("Id", "")) == entity_id:
			entities.remove_at(i)
	for b in blocks:
		if is_instance_valid(b) and block_metadata.has(b):
			if str(block_metadata[b].get("parent_id", "")) == entity_id:
				block_metadata[b]["parent_id"] = ""
				b.set_meta("parent_id", "")
	for s in scripts:
		if str(s.get("ParentId", "")) == entity_id:
			s["ParentId"] = ""
	_sync_entities_to_project()
	_sync_blocks_to_project()

# ==================== Компонент Light ====================

# Создаёт/обновляет реальный источник света в сцене для сущности Light.
# Вызывается при создании, изменении свойств и перестроении мира.
func sync_light_node(entity: Dictionary) -> void:
	if str(entity.get("Type", "")) != "Light":
		return
	# ЗАЩИТА: без родительского узла создавать свет некуда. Раньше
	# parent.add_child(null) валил движок целиком — приложение вылетало при
	# загрузке мира, если источник света восстанавливался раньше сцены.
	if parent == null or not is_instance_valid(parent):
		print("⚠️ sync_light_node: parent is null, skipping light ", entity.get("Id", ""))
		return
	var eid := str(entity.get("Id", ""))
	var ltype := str(entity.get("LightType", "Point"))
	# Смена типа (Point/Spot) — пересоздаём ноду
	var existing: Light3D = light_nodes.get(eid)
	if existing != null and is_instance_valid(existing) \
			and str(existing.get_meta("light_type", "")) != ltype:
		existing.queue_free()
		light_nodes.erase(eid)
		existing = null
	if existing == null or not is_instance_valid(existing):
		match ltype:
			"Spot": existing = SpotLight3D.new()
			_: existing = OmniLight3D.new()
		existing.name = "Light_" + eid
		existing.set_meta("light_type", ltype)
		existing.shadow_enabled = false
		light_nodes[eid] = existing
		parent.add_child(existing)
	# Цвет через единый парсер: он принимает "#rrggbb", "rrggbb", имена и
	# "r,g,b". Прямой Color(str(...)) давал чёрный на "255,128,0" и ругался
	# в лог «Invalid color name» — свет вместо цвета становился чёрным.
	existing.light_color = MisLuaAPI.parse_color(str(entity.get("Color", "#FFFFFF")))
	existing.light_energy = float(entity.get("Brightness", 2.0))
	# МЯГКИЙ СВЕТ КАК В ROBLOX.
	#
	# specular = 0 убирает зеркальный блик от источника: именно он рисовал
	# на потолке яркие ровные круги вокруг ламп. Диффузное пятно остаётся,
	# но без «глянцевой» точки.
	existing.light_specular = 0.0
	var range := float(entity.get("Range", 10.0))
	if existing is OmniLight3D:
		var omni := existing as OmniLight3D
		omni.omni_range = range
		# Затухание < 1 = плавное рассеивание, без резкой границы пятна.
		omni.omni_attenuation = 0.5
	elif existing is SpotLight3D:
		var spot := existing as SpotLight3D
		spot.spot_range = range
		spot.spot_attenuation = 0.5
		# spot_angle в Godot задаётся в ГРАДУСАХ и является ПОЛУ-углом конуса
		# (дефолт движка — 45.0). В панели Angle — полный угол (1..89),
		# поэтому делим ровно на 2 и НЕ переводим в радианы.
		# Раньше сюда передавали deg_to_rad(...) — движок читал 0.78 как
		# «0.78°», конус сжимался в точку, и Spot не светил.
		spot.spot_angle = clampf(float(entity.get("Angle", 89.0)), 1.0, 89.0) * 0.5
	# «Лампочка» у источника света: маленький самосветящийся шарик, чтобы
	# свет был виден в воздухе (Godot не рисует сам свет — только результат).
	_update_light_bulb(existing, existing.light_color)
	# --- родитель и позиция ---
	var pid := str(entity.get("ParentId", ""))
	var owner = get_block_by_id(pid)
	if owner != null and is_instance_valid(owner):
		if existing.get_parent() != owner:
			if existing.get_parent() != null:
				existing.get_parent().remove_child(existing)
			owner.add_child(existing)
		existing.position = Vector3.ZERO
	else:
		if existing.get_parent() != parent:
			if existing.get_parent() != null:
				existing.get_parent().remove_child(existing)
			parent.add_child(existing)
		existing.global_position = _light_anchor_position(entity)
	# --- направление: Facing (грань) + свободный угол RotX/RotY ---
	var dir := _facing_local_dir(str(entity.get("Facing", "Top")))
	if owner == null or not is_instance_valid(owner):
		dir = _light_facing_dir(entity)
	var final_basis := Basis.IDENTITY
	if dir.length_squared() > 0.0001:
		final_basis = _basis_from_dir(dir.normalized())
		# RotX — наклон луча (вверх/вниз), RotY — доворот (влево/вправо),
		# оба вокруг ЛОКАЛЬНЫХ осей света, поверх базового Facing.
		var rotx := deg_to_rad(clampf(float(entity.get("RotX", 0.0)), -90.0, 90.0))
		var roty := deg_to_rad(float(entity.get("RotY", 0.0)))
		final_basis = final_basis * Basis(Vector3.RIGHT, rotx) * Basis(Vector3.UP, roty)
		existing.basis = final_basis
	# Спот на блоке: источник смещаем на ГРАНЬ в сторону луча (как прожектор
	# на стене/потолке в Roblox), чтобы свет не «сидел» в центре блока.
	if existing is SpotLight3D and owner != null and is_instance_valid(owner):
		var beam_local := final_basis * Vector3(0, 0, -1)
		existing.position = _light_face_offset_local(owner, beam_local)
	print("[LIGHT] ", ltype, " ", eid, ": color=", entity.get("Color", "#FFFFFF"),
			" dir=", dir.normalized(), " facing=", entity.get("Facing", "Top"),
			" rot=(", entity.get("RotX", 0.0), ", ", entity.get("RotY", 0.0), ")",
			" pos=", existing.global_position,
			" parent=", (existing.get_parent().name if existing.get_parent() != null else "null"))

# «Лампочка»-маркер источника: маленький самосветящийся шарик (виден в воздухе)
func _update_light_bulb(node: Node3D, col: Color):
	# Видимой «лампочки» в редакторе больше нет: свет показывает только
	# gizmo направления, а не светящийся шар. Старые Bulb удаляем.
	if node == null or not is_instance_valid(node):
		return
	# Удаляем ЛЮБЫЕ визуальные меши-маркеры, оставшиеся от старых версий.
	# Раньше шар назывался "Bulb", но в промежуточных сборках имя могло
	# отличаться ("LightBulb", "BulbMesh"). Внутри ноды света пользовательских
	# блоков нет — там живут только служебные маркеры, поэтому чистим все
	# MeshInstance3D-дети, а не только узел с конкретным именем.
	for child in node.get_children():
		if child is MeshInstance3D:
			child.queue_free()
		elif child is Node3D and (child.name == "Bulb" or child.name == "LightBulb"):
			child.queue_free()

# Смещение источника на грань блока: локальный вектор от центра до грани,
# в которую светит луч (dir_local — направление в локальных осях блока)
func _light_face_offset_local(block: Node3D, dir_local: Vector3) -> Vector3:
	# get_aabb() есть у VisualInstance3D (MeshInstance3D), а не у Node3D
	var vi := block as VisualInstance3D
	if vi == null:
		return Vector3.ZERO
	var half := vi.get_aabb().size * 0.5
	var off := Vector3.ZERO
	if absf(dir_local.x) > 0.0001:
		off.x = half.x * signf(dir_local.x)
	if absf(dir_local.y) > 0.0001:
		off.y = half.y * signf(dir_local.y)
	if absf(dir_local.z) > 0.0001:
		off.z = half.z * signf(dir_local.z)
	return off

# Ортонормированный базис ноды, где локальная -Z смотрит вдоль dir
# (SpotLight3D светит вдоль -Z). Рецепт как у Node3D.look_at.
func _basis_from_dir(dir: Vector3) -> Basis:
	var d := dir.normalized()
	var up := Vector3.UP
	if absf(d.dot(Vector3.UP)) > 0.99:
		up = Vector3.FORWARD
	var z := -d
	var x := up.cross(z).normalized()
	var y := z.cross(x)
	return Basis(x, y, z)

# Точка, где висит свет: центр блока-родителя; иначе центр членов
# родительской Model/Group; иначе центр мира (y=3).
func _light_anchor_position(entity: Dictionary) -> Vector3:
	var pid := str(entity.get("ParentId", ""))
	if pid == "":
		return Vector3(0, 3, 0)
	var b = get_block_by_id(pid)
	if b != null and is_instance_valid(b):
		return b.global_position
	if not get_entity(pid).is_empty():
		var members := get_entity_member_ids(pid)
		var acc := Vector3.ZERO
		var n := 0
		for bid in members:
			var mb = get_block_by_id(bid)
			if mb != null and is_instance_valid(mb):
				acc += mb.global_position
				n += 1
		if n > 0:
			return acc / n
	return Vector3(0, 3, 0)

# Направление луча Spot в ЛОКАЛЬНЫХ осях родителя (по Facing, как грань
# объекта: Top/Bottom/Front/Back/Left/Right). Мир — по умолчанию вниз.
func _facing_local_dir(facing: String) -> Vector3:
	match facing:
		"Bottom":
			return Vector3.DOWN
		"Front":
			return Vector3.FORWARD
		"Back":
			return Vector3.BACK
		"Left":
			return Vector3.LEFT
		"Right":
			return Vector3.RIGHT
		_:
			return Vector3.UP

# Мировое направление луча света: локальное направление Facing, повёрнутое
# вместе с блоком-родителем (свет следует за поворотом объекта). Если
# родитель — Model/Group, берём первый блок-член для ориентации.
func _light_facing_dir(entity: Dictionary) -> Vector3:
	var pid := str(entity.get("ParentId", ""))
	var local := _facing_local_dir(str(entity.get("Facing", "Top")))
	var b = get_block_by_id(pid)
	if (b == null or not is_instance_valid(b)) and not get_entity(pid).is_empty():
		var members := get_entity_member_ids(pid)
		for bid in members:
			var mb = get_block_by_id(bid)
			if mb != null and is_instance_valid(mb):
				b = mb
				break
	if b != null and is_instance_valid(b) and b is Node3D:
		return (b as Node3D).global_basis * local
	return local

# Публичное мировое направление луча для индикатора дальности в редакторе
func get_light_facing_dir(entity_id: String) -> Vector3:
	for e in entities:
		if str(e.get("Id", "")) == entity_id and str(e.get("Type", "")) == "Light":
			return _light_facing_dir(e)
	return Vector3.DOWN

# Пересоздаёт все световые ноды (при загрузке проекта)
func _rebuild_light_nodes() -> void:
	for eid in light_nodes:
		var n: Light3D = light_nodes[eid]
		if n != null and is_instance_valid(n):
			n.queue_free()
	light_nodes.clear()
	for e in entities:
		if str(e.get("Type", "")) == "Light":
			sync_light_node(e)

# ==================== Компоненты Sound / TextLabel / ClickDetector ====================
#
# Те же узоры, что у Light: у каждой сущности-компонента есть нода в сцене
# (SoundNode/TextLabelNode/ClickDetectorNode), которая пересоздаётся при
# загрузке проекта и обновляется при изменении свойств. В РЕДАКТОРЕ детектор
# кликов неактивен (editor mode), чтобы не мешать выделению объектов.

# Удаляет ноду компонента по id сущности (при удалении блока/модели/сущности).
func _remove_component_entity(eid: String, etype: String) -> void:
	var d: Dictionary
	match etype:
		"Sound":
			d = sound_nodes
		"TextLabel":
			d = text_nodes
		"ClickDetector":
			d = click_nodes
		"Decal":
			d = decal_nodes
		_:
			return
	if d.has(eid):
		var n: Node = d[eid]
		if n != null and is_instance_valid(n):
			n.queue_free()
		d.erase(eid)

# Пересоздаёт ВСЕ ноды компонентов (при загрузке проекта).
func _rebuild_component_nodes() -> void:
	for eid in sound_nodes:
		var sn: Node = sound_nodes[eid]
		if sn != null and is_instance_valid(sn):
			sn.queue_free()
	sound_nodes.clear()
	for eid in text_nodes:
		var tn: Node = text_nodes[eid]
		if tn != null and is_instance_valid(tn):
			tn.queue_free()
	text_nodes.clear()
	for eid in click_nodes:
		var cn: Node = click_nodes[eid]
		if cn != null and is_instance_valid(cn):
			cn.queue_free()
	click_nodes.clear()
	for eid in decal_nodes:
		var dn: Node = decal_nodes[eid]
		if dn != null and is_instance_valid(dn):
			dn.queue_free()
	decal_nodes.clear()
	for e in entities:
		match str(e.get("Type", "")):
			"Sound":
				sync_sound_node(e)
			"TextLabel":
				sync_text_node(e)
			"ClickDetector":
				sync_click_node(e)
			"Decal":
				sync_decal_node(e)
			"PhysicsMove":
				sync_physicsmove_node(e)
			"Weld":
				sync_weld_node(e)

# Синхронизирует ноды компонентов с текущими данными сущностей. Вызывается
# после массовых операций (дублирование блоков/моделей, вставка из буфера).
func _sync_component_nodes() -> void:
	if _bulk_sync_depth > 0:
		_component_sync_queued = true
		return
	_flush_component_nodes()

func _flush_component_nodes() -> void:
	for e in entities:
		match str(e.get("Type", "")):
			"Light":
				sync_light_node(e)
			"Sound":
				sync_sound_node(e)
			"TextLabel":
				sync_text_node(e)
			"ClickDetector":
				sync_click_node(e)
			"Decal":
				sync_decal_node(e)
			"PhysicsMove":
				sync_physicsmove_node(e)
			"Weld":
				sync_weld_node(e)

func _flush_component_nodes_chunked() -> void:
	var non_light := 0
	for e in entities:
		var kind := str(e.get("Type", ""))
		if kind == "Light":
			sync_light_node(e)
			await get_tree().process_frame
			continue
		match kind:
			"Sound":
				sync_sound_node(e)
			"TextLabel":
				sync_text_node(e)
			"ClickDetector":
				sync_click_node(e)
			"Decal":
				sync_decal_node(e)
			"PhysicsMove":
				sync_physicsmove_node(e)
			"Weld":
				sync_weld_node(e)
		non_light += 1
		if non_light % MODEL_COMPONENT_CHUNK == 0:
			await get_tree().process_frame

# Создаёт/обновляет ноду Sound. Звук привязан к блоку-родителю и следует за ним.
func sync_sound_node(entity: Dictionary) -> void:
	if str(entity.get("Type", "")) != "Sound":
		return
	if parent == null or not is_instance_valid(parent):
		print("⚠️ sync_sound_node: parent is null, skipping ", entity.get("Id", ""))
		return
	var eid := str(entity.get("Id", ""))
	var existing: Node = sound_nodes.get(eid)
	if existing == null or not is_instance_valid(existing):
		existing = SoundNodeScript.new()
		existing.name = "Sound_" + eid
		sound_nodes[eid] = existing
	# Папка проекта — для поиска звукового файла по относительному пути
	var pp := ""
	if project_manager != null and project_manager.has_method("get_project_path"):
		pp = str(project_manager.get_project_path())
	existing.project_path = pp
	# В редакторе звук молчит: это игровой компонент, а не превью.
	existing.editor_mode = true
	_attach_component_to_parent(existing, entity)
	existing.apply(entity)

# Живой пересчёт размеров компонентов, привязанных к блоку. Вызывается
# инструментом Resize на каждом кадре драга, чтобы AutoScale/Stretch
# применялись к НОВОМУ размеру блока, а не к размеру на момент загрузки.
func refresh_component_fit_for_block(block_id: String) -> void:
	if block_id.is_empty():
		return
	var owner: Node = get_block_by_id(block_id)
	if not (owner is MeshInstance3D):
		return
	var mesh_owner := owner as MeshInstance3D
	var world_size: Vector3 = mesh_owner.get_aabb().size * mesh_owner.scale
	for e in entities:
		if str(e.get("ParentId", "")) != block_id:
			continue
		var eid := str(e.get("Id", ""))
		var etype := str(e.get("Type", ""))
		if etype == "TextLabel" and text_nodes.has(eid):
			var tn = text_nodes[eid]
			if tn != null and is_instance_valid(tn) and tn.has_method("set_block_size"):
				tn.set_block_size(world_size)
				if tn.has_method("apply"):
					tn.apply(e)
		elif etype == "Decal" and decal_nodes.has(eid):
			var dn = decal_nodes[eid]
			if dn != null and is_instance_valid(dn) and dn.has_method("set_block_size"):
				dn.set_block_size(world_size)

# Создаёт/обновляет ноду TextLabel. Подпись висит у грани блока-родителя.
func sync_text_node(entity: Dictionary) -> void:
	if str(entity.get("Type", "")) != "TextLabel":
		return
	if parent == null or not is_instance_valid(parent):
		return
	var eid := str(entity.get("Id", ""))
	var existing: Node = text_nodes.get(eid)
	if existing == null or not is_instance_valid(existing):
		existing = TextLabelNodeScript.new()
		existing.name = "TextLabel_" + eid
		text_nodes[eid] = existing
	_attach_component_to_parent(existing, entity)
	# Полуразмер родительского блока — от него считается позиция у грани
	var owner: Node3D = get_block_by_id(str(entity.get("ParentId", ""))) as Node3D
	if owner != null and is_instance_valid(owner):
		var half := Vector3(0.5, 0.5, 0.5)
		var block_size := owner.scale
		if owner is MeshInstance3D:
			# Локальный габарит: нода — ребёнок блока и наследует его scale.
			var aabb := (owner as MeshInstance3D).get_aabb()
			half = aabb.size * 0.5
			# Подписи нужен РЕАЛЬНЫЙ мировой размер грани: компенсация
			# неравномерного масштаба возвращает глифам натуральный размер,
			# поэтому autoscale/stretch считаются от мировых габаритов.
			block_size = aabb.size * owner.scale
		existing.set_parent_half(half)
		if existing.has_method("set_block_size"):
			existing.set_block_size(block_size)
	if existing.has_method("set_editor_mode"):
		existing.set_editor_mode(true)
	existing.apply(entity)

# Создаёт/обновляет ноду Decal. Картинка висит у грани блока-родителя.
func sync_decal_node(entity: Dictionary) -> void:
	if str(entity.get("Type", "")) != "Decal":
		return
	if parent == null or not is_instance_valid(parent):
		return
	var eid := str(entity.get("Id", ""))
	var existing: Node = decal_nodes.get(eid)
	if existing == null or not is_instance_valid(existing):
		existing = DecalNodeScript.new()
		existing.name = "Decal_" + eid
		decal_nodes[eid] = existing
	_attach_component_to_parent(existing, entity)
	var owner: Node3D = get_block_by_id(str(entity.get("ParentId", ""))) as Node3D
	if owner != null and is_instance_valid(owner):
		var half := Vector3(0.5, 0.5, 0.5)
		var block_size := owner.scale
		if owner is MeshInstance3D:
			# Полуразмер для позиции — локальный (нода-ребёнок наследует
			# scale блока). А размер грани передаётся МИРОВЫМ: DecalNode
			# компенсирует масштаб родителя, как TextLabel. Раньше сюда шёл
			# локальный AABB, и в плейтесте (где передаётся мировой) декаль
			# масштабировалась дважды — растягивалась на километры.
			var aabb := (owner as MeshInstance3D).get_aabb()
			half = aabb.size * 0.5
			block_size = aabb.size * owner.scale.abs()
		existing.set_parent_half(half)
		if existing.has_method("set_block_size"):
			existing.set_block_size(block_size)
	if existing.has_method("set_editor_mode"):
		existing.set_editor_mode(true)
	existing.apply(entity)

# PhysicsMove/Weld — игровые компоненты. В редакторе блоки статичны, поэтому
# ноды не создаются: настройки хранятся в сущности и попадут в мир при Play.
func sync_physicsmove_node(_entity: Dictionary) -> void:
	pass

func sync_weld_node(_entity: Dictionary) -> void:
	pass

# Создаёт/обновляет ноду ClickDetector. В редакторе детектор «спит», чтобы
# не перехватывать клики выделения (работает только в игровом режиме).
func sync_click_node(entity: Dictionary) -> void:
	if str(entity.get("Type", "")) != "ClickDetector":
		return
	if parent == null or not is_instance_valid(parent):
		return
	var eid := str(entity.get("Id", ""))
	var existing: Node = click_nodes.get(eid)
	if existing == null or not is_instance_valid(existing):
		existing = ClickDetectorNodeScript.new()
		existing.name = "ClickDetector_" + eid
		click_nodes[eid] = existing
	_attach_component_to_parent(existing, entity)
	existing.parent_block_id = str(entity.get("ParentId", ""))
	existing.apply(entity)
	if existing.has_method("set_editor_mode"):
		existing.set_editor_mode(true)


# Общая привязка ноды компонента к родителю: блок (тогда нода ребёнок блока,
# позиция локальная) или мир (позиция по якорю — как у света).
func _attach_component_to_parent(node: Node3D, entity: Dictionary) -> void:
	var owner: Node3D = get_block_by_id(str(entity.get("ParentId", ""))) as Node3D
	if owner != null and is_instance_valid(owner):
		if node.get_parent() != owner:
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			owner.add_child(node)
		node.position = Vector3.ZERO
	else:
		if node.get_parent() != parent:
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			parent.add_child(node)
		node.global_position = _light_anchor_position(entity)

# --- изменение свойств компонентов (панель свойств + MisLua) ---

func update_sound_property(entity_id: String, prop: String, value) -> bool:
	for i in entities.size():
		if str(entities[i].get("Id", "")) == entity_id:
			if str(entities[i].get("Type", "")) != "Sound":
				return false
			entities[i][prop] = value
			sync_sound_node(entities[i])
			_sync_entities_to_project()
			return true
	return false

func update_text_property(entity_id: String, prop: String, value) -> bool:
	for i in entities.size():
		if str(entities[i].get("Id", "")) == entity_id:
			if str(entities[i].get("Type", "")) != "TextLabel":
				return false
			entities[i][prop] = value
			sync_text_node(entities[i])
			_sync_entities_to_project()
			return true
	return false

func update_click_property(entity_id: String, prop: String, value) -> bool:
	for i in entities.size():
		if str(entities[i].get("Id", "")) == entity_id:
			if str(entities[i].get("Type", "")) != "ClickDetector":
				return false
			entities[i][prop] = value
			sync_click_node(entities[i])
			_sync_entities_to_project()
			return true
	return false

func update_decal_property(entity_id: String, prop: String, value) -> bool:
	for i in entities.size():
		if str(entities[i].get("Id", "")) == entity_id:
			if str(entities[i].get("Type", "")) != "Decal":
				return false
			entities[i][prop] = value
			sync_decal_node(entities[i])
			_sync_entities_to_project()
			return true
	return false

func update_physicsmove_property(entity_id: String, prop: String, value) -> bool:
	for i in entities.size():
		if str(entities[i].get("Id", "")) == entity_id:
			if str(entities[i].get("Type", "")) != "PhysicsMove":
				return false
			entities[i][prop] = value
			sync_physicsmove_node(entities[i])
			_sync_entities_to_project()
			return true
	return false

func update_weld_property(entity_id: String, prop: String, value) -> bool:
	for i in entities.size():
		if str(entities[i].get("Id", "")) == entity_id:
			if str(entities[i].get("Type", "")) != "Weld":
				return false
			entities[i][prop] = value
			sync_weld_node(entities[i])
			_sync_entities_to_project()
			return true
	return false

# Value: тип и значение. Смена типа конвертирует текущее значение,
# чтобы Bool→Int→String не теряли данные.
func update_value_property(entity_id: String, prop: String, value) -> bool:
	for i in entities.size():
		if str(entities[i].get("Id", "")) == entity_id:
			if str(entities[i].get("Type", "")) != "Value":
				return false
			if prop == "ValueType":
				var t := _normalize_value_type(str(value))
				entities[i]["ValueType"] = t
				entities[i]["Value"] = _coerce_value(t, entities[i].get("Value"))
			elif prop == "Value":
				var t2 := _normalize_value_type(str(entities[i].get("ValueType", "Bool")))
				entities[i]["Value"] = _coerce_value(t2, value)
			else:
				entities[i][prop] = value
			_sync_entities_to_project()
			return true
	return false

static func _normalize_value_type(t: String) -> String:
	var s := t.strip_edges().capitalize()
	if s == "Int" or s == "Integer" or s == "Number":
		return "Int"
	if s == "String" or s == "Text":
		return "String"
	return "Bool"

static func _coerce_value(t: String, value):
	match t:
		"Int":
			if typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT:
				return int(value)
			if typeof(value) == TYPE_BOOL:
				return 1 if value else 0
			var s := str(value).strip_edges()
			return int(s) if s.is_valid_int() else 0
		"String":
			if typeof(value) == TYPE_BOOL:
				return "true" if value else "false"
			return str(value)
		_:
			if typeof(value) == TYPE_BOOL:
				return value
			if typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT:
				return float(value) != 0.0
			var ls := str(value).strip_edges().to_lower()
			return ls in ["true", "1", "yes", "on"]

# id Sound-сущности, прикреплённой к объекту (для скриптов: script.parent.sound)
func get_sound_entity_for_parent(parent_id: String) -> String:
	for e in entities:
		if str(e.get("Type", "")) == "Sound" and str(e.get("ParentId", "")) == parent_id:
			return str(e.get("Id", ""))
	return ""

# id TextLabel-сущности, прикреплённой к объекту (script.parent.textlabel)
func get_text_entity_for_parent(parent_id: String) -> String:
	for e in entities:
		if str(e.get("Type", "")) == "TextLabel" and str(e.get("ParentId", "")) == parent_id:
			return str(e.get("Id", ""))
	return ""

# id ClickDetector-сущности, прикреплённой к объекту (script.parent.detect)
func get_click_entity_for_parent(parent_id: String) -> String:
	for e in entities:
		if str(e.get("Type", "")) == "ClickDetector" and str(e.get("ParentId", "")) == parent_id:
			return str(e.get("Id", ""))
	return ""

func get_physicsmove_entity_for_parent(parent_id: String) -> String:
	for e in entities:
		if str(e.get("Type", "")) == "PhysicsMove" and str(e.get("ParentId", "")) == parent_id:
			return str(e.get("Id", ""))
	return ""

func get_weld_entity_for_parent(parent_id: String) -> String:
	for e in entities:
		if str(e.get("Type", "")) == "Weld" and str(e.get("ParentId", "")) == parent_id:
			return str(e.get("Id", ""))
	return ""

func get_value_entity_for_parent(parent_id: String) -> String:
	for e in entities:
		if str(e.get("Type", "")) == "Value" and str(e.get("ParentId", "")) == parent_id:
			return str(e.get("Id", ""))
	return ""

# --- управление воспроизведением звука (для скриптов и панели свойств) ---

func sound_play(entity_id: String) -> bool:
	if not sound_nodes.has(entity_id):
		return false
	var n: Node = sound_nodes[entity_id]
	if n == null or not is_instance_valid(n):
		return false
	n.play_once()
	return true

func sound_preview(entity_id: String) -> bool:
	# Play в панели свойств — только прослушивание в редакторе.
	if not sound_nodes.has(entity_id):
		return false
	var n: Node = sound_nodes[entity_id]
	if n == null or not is_instance_valid(n):
		return false
	n.preview()
	return true

func sound_stop(entity_id: String) -> bool:
	if not sound_nodes.has(entity_id):
		return false
	var n: Node = sound_nodes[entity_id]
	if n == null or not is_instance_valid(n):
		return false
	n.stop()
	return true

func sound_is_playing(entity_id: String) -> bool:
	if not sound_nodes.has(entity_id):
		return false
	var n: Node = sound_nodes[entity_id]
	return n != null and is_instance_valid(n) and n.is_playing()

# --- импорт звукового файла в проект (панель свойств -> Browse) ---

# Копирует выбранный пользователем файл в папку sounds рядом с .mbproj и
# возвращает ОТНОСИТЕЛЬНЫЙ путь ("sounds/name.wav") для поля Path сущности.
func import_sound_file(src_path: String) -> String:
	var pp := ""
	if project_manager != null and project_manager.has_method("get_project_path"):
		pp = str(project_manager.get_project_path())
	return ProjectSounds.import_sound(src_path, pp)

func get_project_path() -> String:
	if project_manager != null and project_manager.has_method("get_project_path"):
		return str(project_manager.get_project_path())
	return ""

# Позиция, где «висит» свет (для индикатора дальности в редакторе)
func get_light_anchor(entity_id: String) -> Vector3:
	for e in entities:
		if str(e.get("Id", "")) == entity_id and str(e.get("Type", "")) == "Light":
			return _light_anchor_position(e)
	return Vector3(0, 3, 0)

# Изменение свойства Light-сущности (Range/Brightness/Color/Angle/LightType)
func update_light_property(entity_id: String, prop: String, value) -> bool:
	for i in entities.size():
		if str(entities[i].get("Id", "")) == entity_id:
			if str(entities[i].get("Type", "")) != "Light":
				return false
			entities[i][prop] = value
			sync_light_node(entities[i])
			_sync_entities_to_project()
			return true
	return false

# Чтение свойства Light-сущности (Range/Brightness/Color/Angle/LightType)
func get_light_property(entity_id: String, prop: String):
	for e in entities:
		if str(e.get("Id", "")) == entity_id and str(e.get("Type", "")) == "Light":
			return e.get(prop, null)
	return null

# id Light-сущности, прикреплённой к объекту (блок/модель) — для скриптов
func get_light_entity_for_parent(parent_id: String) -> String:
	for e in entities:
		if str(e.get("Type", "")) == "Light" and str(e.get("ParentId", "")) == parent_id:
			return str(e.get("Id", ""))
	return ""

# Все id блоков внутри сущности: рекурсивно по вложенным сущностям И по
# вложенным блокам (блок может быть родителем другого блока — блок-в-блоке).
func get_entity_member_ids(entity_id: String) -> Array:
	var out: Array = []
	if entity_id == "":
		return out
	var child_blocks: Dictionary = {}
	for b in blocks:
		if not is_instance_valid(b) or not b.has_meta("id") or not b.has_meta("parent_id"):
			continue
		var pid := str(b.get_meta("parent_id"))
		if pid == "":
			continue
		var bid := str(b.get_meta("id"))
		if child_blocks.has(pid):
			(child_blocks[pid] as Array).append(bid)
		else:
			child_blocks[pid] = [bid]
	var child_entities: Dictionary = {}
	for e in entities:
		var epid := str(e.get("ParentId", ""))
		if epid == "":
			continue
		var eid := str(e.get("Id", ""))
		if eid == "":
			continue
		if child_entities.has(epid):
			(child_entities[epid] as Array).append(eid)
		else:
			child_entities[epid] = [eid]
	var stack: Array = [entity_id]
	var seen: Dictionary = {}
	while not stack.is_empty():
		var cur := str(stack.pop_back())
		if seen.has(cur):
			continue
		seen[cur] = true
		if child_blocks.has(cur):
			for bid in child_blocks[cur]:
				out.append(bid)
				stack.append(bid)
		if child_entities.has(cur):
			for eid in child_entities[cur]:
				stack.append(eid)
	return out

# ==================== PrimaryPart ====================
# «Главный» блок модели (аналог PrimaryPart в Roblox Studio).
# Вокруг него вращается вся Model/Group, и его оси задают ориентацию.

# Назначить PrimaryPart модели. block_id должен быть ЧЛЕНОМ этой модели —
# иначе оси поворота брались бы у чужого блока, и модель «уезжала».
func set_primary_part(entity_id: String, block_id: String) -> bool:
	for i in entities.size():
		if str(entities[i].get("Id", "")) != entity_id:
			continue
		var t := str(entities[i].get("Type", ""))
		if t != "Model" and t != "Group":
			return false
		# Проверяем, что блок действительно входит в модель
		if block_id != "":
			var members := get_entity_member_ids(entity_id)
			if not members.has(block_id):
				print("❌ PrimaryPart: block ", block_id, " is not part of model ", entity_id)
				return false
		entities[i]["PrimaryPart"] = block_id
		_sync_entities_to_project()
		return true
	return false

# PrimaryPart модели — ЗАДАННЫЙ пользователем блок.
#
# Возвращает "" если PrimaryPart не назначен (это нормальный режим по
# умолчанию). НЕ подставляем «первый блок»: без PrimaryPart все действия
# идут через ЦЕНТР МОДЕЛИ, а не через произвольный её блок — см.
# get_entity_pivot().
func get_primary_part(entity_id: String) -> String:
	for e in entities:
		if str(e.get("Id", "")) == entity_id:
			var declared := str(e.get("PrimaryPart", ""))
			if declared == "":
				return ""
			# Блок мог быть удалён — тогда считаем, что PrimaryPart не задан
			if get_block_by_id(declared) == null:
				return ""
			return declared
	return ""

# Центр вращения модели (и точка отсчёта для перемещения/поворота).
#
#   * PrimaryPart ЗАДАН  -> его позиция;
#   * PrimaryPart НЕ задан (по умолчанию) -> ЦЕНТР модели, то есть середину
#     габаритного бокса всех её блоков.
#
# Центр берём по ГАБАРИТАМ, а не по среднему позиций: у модели из блоков
# разного размера среднее позиций смещается к скоплению мелких блоков, и
# вращение выглядело бы «не вокруг модели».
func get_entity_pivot(entity_id: String) -> Vector3:
	var pid := get_primary_part(entity_id)
	if pid != "":
		var pb = get_block_by_id(pid)
		if pb != null and is_instance_valid(pb):
			return pb.global_position
	return get_entity_center(entity_id)

# Геометрический центр модели: середина объединённого AABB всех её блоков.
#
# ВАЖНО: блоки с неконечным transform (NaN/бесконечность) ПРОПУСКАЕМ.
# Если такой блок попадёт в расчёт, центр сам станет NaN, и тогда поворот
# утащит в NaN сразу всю модель — то есть одна испорченная координата
# заражает всё, и вернуть блоки потом можно только перезагрузкой.
func get_entity_center(entity_id: String) -> Vector3:
	var members := get_entity_member_ids(entity_id)
	var has := false
	var mn := Vector3.ZERO
	var mx := Vector3.ZERO
	for bid in members:
		var b = get_block_by_id(bid)
		if b == null or not is_instance_valid(b):
			continue
		var gt: Transform3D = b.global_transform
		if not _vec_is_finite(gt.origin):
			continue
		if not _basis_is_finite(gt.basis):
			continue
		# Границы блока в мировых осях (учитываем поворот и масштаб)
		var aabb: AABB = b.get_aabb()
		for i in range(8):
			var corner: Vector3 = aabb.get_endpoint(i)
			var w: Vector3 = gt * corner
			if not _vec_is_finite(w):
				continue
			if not has:
				mn = w
				mx = w
				has = true
			else:
				mn = mn.min(w)
				mx = mx.max(w)
	if not has:
		return Vector3.ZERO
	var center := (mn + mx) * 0.5
	if not _vec_is_finite(center):
		return Vector3.ZERO
	return center

# Устаревшее имя, оставлено для совместимости с прежними вызовами.
func get_primary_origin(entity_id: String) -> Vector3:
	return get_entity_pivot(entity_id)

# Точка отсчёта ОРИЕНТАЦИИ модели:
#   * PrimaryPart задан -> его поворот (остальные блоки считаются
#     относительно него, поэтому модель сохраняет взаимное расположение);
#   * PrimaryPart нет   -> нулевой поворот: блоки поворачиваются от своих
#     начальных значений, центр вращения при этом — центр модели.
func get_entity_rotation_ref(entity_id: String, from_rot: Dictionary) -> Vector3:
	var pid := get_primary_part(entity_id)
	if pid != "":
		var r: Vector3 = from_rot.get(pid, Vector3.ZERO)
		if _vec_is_finite(r):
			return r
	return Vector3.ZERO

# Поворот ВСЕЙ модели вокруг оси PrimaryPart.
#  axis        — ось вращения в МИРОВЫХ осях (X/Y/Z)
#  angle_rad   — угол
#  from_rot    — начальные повороты членов (словарь block -> Vector3)
#  from_pos    — начальные позиции членов (словарь block -> Vector3)
#
# Ключевой момент: члены не просто получают одинаковый поворот, а
# ПОВОРАЧИВАЮТСЯ ВОКРУГ ОБЩЕГО ЦЕНТРА — иначе модель рассыпалась бы:
# каждый блок остался бы на месте, лишь развернувшись сам по себе.
func rotate_entity(entity_id: String, axis: Vector3, angle_rad: float,
		from_rot: Dictionary, from_pos: Dictionary,
		from_scale: Dictionary = {}) -> void:
	# Страховка: NaN или бесконечность в угле/оси мгновенно «пуляют» модель
	# в несуществующие координаты, и вернуть её потом нельзя. Лучше просто
	# пропустить такой вызов.
	if is_nan(angle_rad) or is_inf(angle_rad):
		return
	if is_nan(axis.x) or is_nan(axis.y) or is_nan(axis.z):
		return
	if axis.length() < 0.0001:
		return
	if absf(angle_rad) < 0.0001:
		return
	# Центр вращения считается ОДИН РАЗ по начальным позициям из from_pos,
	# а НЕ по текущему состоянию сцены.
	#
	# Это принципиально: get_entity_pivot() читает global_transform блоков,
	# которые мы ЖЕ подвинули в прошлом кадре. Получалась обратная связь —
	# блок сдвинулся, центр уехал, следующий кадр сдвинул блок ещё сильнее,
	# и за десяток кадров координаты уходили в 1e23. Теперь точка опоры
	# постоянна на всё время вращения.
	var pivot := _pivot_from_positions(entity_id, from_pos)
	if not _vec_is_finite(pivot):
		return
	var basis := Basis(axis.normalized(), angle_rad)
	# Точка отсчёта ориентации: с PrimaryPart — его поворот, без него —
	# нулевой (блоки вращаются от своих начальных значений).
	var ref_rot: Vector3 = get_entity_rotation_ref(entity_id, from_rot)
	for bid in from_pos.keys():
		var b = get_block_by_id(str(bid))
		if b == null or not is_instance_valid(b):
			continue
		var p0: Vector3 = from_pos[bid]
		if not _vec_is_finite(p0):
			continue
		# 1) Новая позиция вокруг центра вращения (мировые координаты).
		var new_pos: Vector3 = pivot + basis * (p0 - pivot)
		# 2) Собственный поворот.
		#
		# КЛЮЧЕВОЕ: поворот считаем через BASIS, а не сложением углов Эйлера.
		# Покомпонентное `rotation.x += angle` верно ТОЛЬКО когда блок не
		# повёрнут и ось совпадает с мировой. При любом наклонённом блоке
		# оно давало сдвиг «куда-то вниз» — модель улетала.
		#
		# Относительный поворот блока к опорному сохраняем, а к опорному
		# применяем тот же basis, что и к позиции, — тогда вся модель
		# поворачивается как единое твёрдое тело.
		var r0: Vector3 = from_rot.get(bid, Vector3.ZERO)
		var b0 := Basis.from_euler(r0)          # начальный поворот блока
		var bref := Basis.from_euler(ref_rot)   # начальный поворот опоры
		# Относительный поворот сохраняется.
		#
		# ВАЖНО: используем transposed(), а НЕ inverse(). Для матрицы
		# поворота (ортонормальной) они равны, но inverse() считает обратную
		# через деление на определитель и на вырожденной/наклонённой матрице
		# даёт NaN или бесконечность — именно это «пуляло» модель в
		# миллиардные координаты. transposed() — просто перестановка
		# элементов, NaN получить невозможно.
		var rel_basis := bref.transposed() * b0
		# Новый мировой поворот = повёрнутая опора * относительный поворот.
		#
		# orthonormalized() убирает масштаб: он оставляет только поворот.
		# Это НУЖНО здесь — иначе масштаб, накопленный в basis от прошлых
		# кадров, умножался бы повторно и блоки «раздувались».
		var new_basis := (basis * bref * rel_basis).orthonormalized()
		# ФИНАЛЬНАЯ ПРОВЕРКА перед записью в сцену.
		#
		# Если хоть одна компонента не конечна, блок НЕ трогаем: пусть модель
		# останется на прежнем месте, чем улетит в NaN. Без этой проверки
		# одна «плохая» компонента заражает всю модель, и вернуть её потом
		# можно только перезагрузкой проекта.
		if not _vec_is_finite(new_pos):
			continue
		if not _basis_is_finite(new_basis):
			continue
		# МАСШТАБ БЛОКА СОХРАНЯЕМ — ИЗ СНИМКА, А НЕ ИЗ СЦЕНЫ.
		#
		# Transform3D(new_basis, new_pos) задаёт ТОЛЬКО поворот и позицию:
		# масштаб в нём единичный. Раньше размер терялся — у блока 3x0.2x1
		# он сбрасывался в 1x1x1, и модель «росла» при каждом повороте.
		#
		# Размер берём из СНИМКА, сделанного при захвате кольца. Если читать
		# b.scale из сцены, то после первого кадра (где размер уже сброшен)
		# значение станет неверным, и ошибка накопится за время вращения.
		# Если снимка нет — падаем на текущий размер блока.
		var sc: Vector3 = b.scale
		if from_scale.has(bid):
			var ss: Vector3 = from_scale[bid]
			if _vec_is_finite(ss) and ss.x > 0.0001 and ss.y > 0.0001 and ss.z > 0.0001:
				sc = ss
		# Вписываем масштаб в базис: каждая ось повёрнутого базиса
		# домножается на свою компоненту размера.
		var scaled_basis := Basis(
			new_basis.x * sc.x,
			new_basis.y * sc.y,
			new_basis.z * sc.z)
		# Позицию и поворот ставим ОДНИМ присваиванием.
		b.global_transform = Transform3D(scaled_basis, new_pos)

# Проверка векторa на конечность (не NaN и не бесконечность).
func _vec_is_finite(v: Vector3) -> bool:
	return is_finite(v.x) and is_finite(v.y) and is_finite(v.z)


# Поворот ОДНОГО блока вокруг вертикальной оси на точке pivot.
# Используется Curve Maker: копия поворачивается как твёрдое тело вокруг
# боковой грани оригинала, поэтому соседние копии стыкуются.
func rotate_block_around_pivot(block_id: String, pivot: Vector3, angle_rad: float,
		axis: Vector3 = Vector3.UP) -> void:
	if is_nan(angle_rad) or is_inf(angle_rad):
		return
	if absf(angle_rad) < 0.0001:
		return
	var b = get_block_by_id(block_id)
	if b == null or not is_instance_valid(b):
		return
	var gt: Transform3D = b.global_transform
	if not _vec_is_finite(gt.origin):
		return
	var basis := Basis(axis.normalized(), angle_rad)
	var new_origin: Vector3 = pivot + basis * (gt.origin - pivot)
	if not _vec_is_finite(new_origin):
		return
	b.global_transform = Transform3D(basis * gt.basis, new_origin)
	# Позиция/поворот для сохранения проекта и Undo берутся из трансформа.
	save_block_to_json(b)

# Центр вращения по СНИМКУ начальных позиций (from_pos), а не по сцене.
#
# Это избавляет от обратной связи: если считать центр по текущим
# global_transform, то после первого же кадра он «уезжает» вслед за блоками,
# и ошибка накапливается лавинообразно вплоть до 1e23.
#
# Логика та же, что в get_entity_pivot:
#   PrimaryPart задан -> его начальная позиция;
#   иначе             -> середина габаритов всех членов из снимка.
func _pivot_from_positions(entity_id: String, from_pos: Dictionary) -> Vector3:
	# 1) PrimaryPart, если задан и есть в снимке
	var pid := get_primary_part(entity_id)
	if pid != "" and from_pos.has(pid):
		var pp: Vector3 = from_pos[pid]
		if _vec_is_finite(pp):
			return pp
	# 2) Середина AABB по начальным позициям блоков.
	#
	# Размер блока берём из его текущего масштаба: масштаб мы не меняем при
	# повороте, поэтому он одинаков и в начале, и в конце.
	var has := false
	var mn := Vector3.ZERO
	var mx := Vector3.ZERO
	var acc := Vector3.ZERO
	var n := 0
	for bid in from_pos.keys():
		var p0: Vector3 = from_pos[bid]
		if not _vec_is_finite(p0):
			continue
		acc += p0
		n += 1
		var b = get_block_by_id(str(bid))
		var half := Vector3(0.5, 0.5, 0.5)
		if b != null and is_instance_valid(b):
			half = b.get_aabb().size * b.scale * 0.5
		if not has:
			mn = p0 - half
			mx = p0 + half
			has = true
		else:
			mn = mn.min(p0 - half)
			mx = mx.max(p0 + half)
	if has:
		var c := (mn + mx) * 0.5
		if _vec_is_finite(c):
			return c
	if n > 0:
		return acc / float(n)
	return Vector3.ZERO

# Проверка базиса на конечность по всем девяти компонентам.
func _basis_is_finite(b: Basis) -> bool:
	return is_finite(b.x.x) and is_finite(b.x.y) and is_finite(b.x.z) \
		and is_finite(b.y.x) and is_finite(b.y.y) and is_finite(b.y.z) \
		and is_finite(b.z.x) and is_finite(b.z.y) and is_finite(b.z.z)

# Назначить родителя (сущность) блоку или другой сущности.
# target_type: "block" / "entity" ("" — сначала ищем блок, потом сущность).
# Корневая сущность для id (блока ИЛИ сущности). "" — если элемента нет
# ни в одной сущности (обычный мировой блок).
func get_root_entity_id(target_id: String) -> String:
	var cur := str(target_id)
	var seen := {}
	while cur != "" and not seen.has(cur):
		seen[cur] = true
		var parent := _parent_of(cur)
		if parent == "":
			if _is_entity_id(cur):
				return cur
			return ""
		cur = parent
	return ""

# Ближайшая модель/группа вверх по дереву. В отличие от get_root_entity_id
# не уходит к самой внешней модели: для блока внутри вложенной модели
# возвращает именно вложенную, а не весь внешний assembly.
func get_nearest_entity_id(target_id: String) -> String:
	var cur := str(target_id)
	var seen := {}
	while cur != "" and not seen.has(cur):
		if _is_entity_id(cur):
			return cur
		seen[cur] = true
		cur = _parent_of(cur)
	return ""

func _parent_of(id: String) -> String:
	for b in blocks:
		if is_instance_valid(b) and b.has_meta("id") and str(b.get_meta("id")) == id:
			return str(b.get_meta("parent_id", ""))
	for e in entities:
		if str(e.get("Id", "")) == id:
			return str(e.get("ParentId", ""))
	return ""

func _is_entity_id(id: String) -> bool:
	for e in entities:
		if str(e.get("Id", "")) == id:
			return true
	return false

# true, если maybe_child находится в поддереве root_id (идём по родителям
# вверх). Защита от циклов в иерархии (блок-в-блок / сущность-в-сущности).
func _is_descendant_of(maybe_child: String, root_id: String) -> bool:
	var cur := str(maybe_child)
	var seen := {}
	while cur != "" and not seen.has(cur):
		seen[cur] = true
		if cur == root_id:
			return true
		cur = _parent_of(cur)
	return false

func set_parent(target_id: String, parent_id: String, target_type: String = "") -> bool:
	# Нельзя назначить родителем самого себя или собственного потомка — иначе
	# получится цикл, и обходы (get_root_entity_id и др.) зациклятся.
	if parent_id == target_id or _is_descendant_of(parent_id, target_id):
		return false
	if target_type == "" or target_type == "block":
		for b in blocks:
			if is_instance_valid(b) and b.has_meta("id") and str(b.get_meta("id")) == target_id and block_metadata.has(b):
				block_metadata[b]["parent_id"] = parent_id
				b.set_meta("parent_id", parent_id)
				_sync_blocks_to_project()
				return true
	if target_type == "" or target_type == "entity":
		for e in entities:
			if str(e.get("Id", "")) == target_id:
				var resolved_parent := parent_id
				# КОМПОНЕНТЫ, ПРИВЯЗАННЫЕ К ГРАНИ, НЕ МОГУТ ЖИТЬ ПРЯМО В МОДЕЛИ.
				#
				# TextLabel/Decal/ClickDetector считают позицию от грани
				# блока-родителя. Раньше им разрешалось переехать в Model:
				# ParentId становился id модели, get_block_by_id() возвращал
				# null, и нода падала в центр модели (или в начало мира) —
				# выглядело как «подпись уехала куда-то в другое место».
				#
				# Теперь при перетаскивании в Model/Folder компонент остаётся
				# на своём блоке, если этот блок уже внутри модели. Если
				# компонент тянут в модель снаружи — цепляем его к PrimaryPart
				# или первому блоку модели.
				var new_parent_entity := get_entity(resolved_parent)
				if not new_parent_entity.is_empty() and _component_needs_block(str(e.get("Type", ""))):
					var new_parent_type := str(new_parent_entity.get("Type", ""))
					if new_parent_type == "Model" or new_parent_type == "Folder":
						var current_parent := str(e.get("ParentId", ""))
						if current_parent != "" and get_block_by_id(current_parent) != null \
								and _is_inside_entity(current_parent, resolved_parent):
							resolved_parent = current_parent
						else:
							var member_block := _first_block_in_entity(resolved_parent)
							if member_block == "":
								print("❌ ", e.get("Type", ""), " cannot be placed in an empty model")
								return false
							resolved_parent = member_block
				e["ParentId"] = resolved_parent
				_sync_entities_to_project()
				# Компонент переносится на новый объект — сразу пересоздаём его
				# ноду (позиция/луч/подпись зависят от родителя).
				match str(e.get("Type", "")):
					"Light":
						sync_light_node(e)
					"Sound":
						sync_sound_node(e)
					"TextLabel":
						sync_text_node(e)
					"ClickDetector":
						sync_click_node(e)
					"Decal":
						sync_decal_node(e)
					"PhysicsMove":
						sync_physicsmove_node(e)
					"Weld":
						sync_weld_node(e)
				return true
	return false

# Компоненты, которым для позиции нужна ГРАНЬ блока, а не центр модели.
func _component_needs_block(entity_type: String) -> bool:
	return entity_type in ["TextLabel", "Decal", "ClickDetector"]

# Лежит ли блок/сущность внутри указанной сущности (по цепочке ParentId).
func _is_inside_entity(node_id: String, entity_id: String) -> bool:
	if node_id == "" or entity_id == "":
		return false
	var cur := node_id
	var guard := 0
	while cur != "" and guard < 10000:
		guard += 1
		if cur == entity_id:
			return true
		var b = get_block_by_id(cur)
		if b != null and b.has_meta("parent_id"):
			cur = str(b.get_meta("parent_id"))
			continue
		var e := get_entity(cur)
		if e.is_empty():
			return false
		cur = str(e.get("ParentId", ""))
	return false

# Первый подходящий блок модели: PrimaryPart, иначе первый блок-член.
func _first_block_in_entity(entity_id: String) -> String:
	var primary := get_primary_part(entity_id)
	if primary != "":
		return primary
	var members := get_entity_member_ids(entity_id)
	for m in members:
		var mid := str(m)
		if get_block_by_id(mid) != null:
			return mid
	return ""

# Чинит старые проекты: компонент, привязанный к Model/Folder (или к
# другому компоненту), перевешивается на ближайший реальный блок.
func _normalize_component_parents() -> void:
	var fixed := 0
	for e in entities:
		if not _component_needs_block(str(e.get("Type", ""))):
			continue
		var pid := str(e.get("ParentId", ""))
		if pid == "" or get_block_by_id(pid) != null:
			continue
		var target := _resolve_block_parent_for(pid)
		if target != "":
			e["ParentId"] = target
			fixed += 1
	if fixed > 0:
		print("🔧 Repaired ", fixed, " component parent(s) pointing at a model")
		_sync_entities_to_project()

func _resolve_block_parent_for(parent_id: String) -> String:
	var cur := parent_id
	var guard := 0
	while cur != "" and guard < 10000:
		guard += 1
		if get_block_by_id(cur) != null:
			return cur
		var ent := get_entity(cur)
		if ent.is_empty():
			return ""
		var t := str(ent.get("Type", ""))
		if t == "Model" or t == "Folder":
			var mb := _first_block_in_entity(cur)
			if mb != "":
				return mb
		cur = str(ent.get("ParentId", ""))
	return ""

func _sync_entities_to_project():
	entities_revision += 1
	# Массовая операция сама вызовет синхронизацию один раз в конце.
	if _bulk_sync_depth > 0:
		return
	# Пишем сущности в память проекта.
	#
	# СПОСОБ 1: update_entities() у ProjectManager — если он есть.
	# СПОСОБ 2: прямая запись ключа "entities" в get_project_data() —
	#           если метода нет. Без запасного пути вызов падал с
	#           «Nonexistent function», и модели/свет не сохранялись.
	if project_manager == null:
		return
	var ents := _duplicate_entities()
	if project_manager.has_method("update_entities"):
		project_manager.update_entities(ents)
		return
	if project_manager.has_method("get_project_data"):
		var pd = project_manager.get_project_data()
		if typeof(pd) == TYPE_DICTIONARY:
			(pd as Dictionary)["entities"] = ents

# Только блоки, принадлежащие сущности НАПРЯМУЮ (включая блок-в-блок),
# БЕЗ блоков вложенных сущностей — их копирует рекурсия duplicate_entity,
# иначе они дублировались дважды (первый цикл + рекурсия).
func get_direct_entity_member_ids(entity_id: String) -> Array:
	var out: Array = []
	var stack: Array = [entity_id]
	while not stack.is_empty():
		var cur := str(stack.pop_back())
		for b in blocks:
			if is_instance_valid(b) and b.has_meta("id") and b.has_meta("parent_id"):
				if str(b.get_meta("parent_id")) == cur:
					var bid := str(b.get_meta("id"))
					out.append(bid)
					stack.append(bid)
	return out

# Копия модели: новая сущность с именем «… Copy», все блоки-члены получают
# новые id и родителя-копию; вложенные модели копируются и перевешиваются.
# Иерархия блок-в-блоке сохраняется (ребёнок копии = ребёнок копии родителя).
# Возвращает id новой сущности ("" — если исходной нет).
func duplicate_entity(entity_id: String, top_level: bool = false) -> String:
	# Массовая операция: синхронизируем проект один раз после всех копий,
	# а не после каждого блока (иначе Curve растёт и лагает квадратично).
	begin_bulk_sync()
	var result := _duplicate_entity_impl(entity_id, top_level)
	end_bulk_sync()
	return result

func _duplicate_entity_impl(entity_id: String, top_level: bool = false) -> String:
	var src: Dictionary = {}
	for e in entities:
		if str(e.get("Id", "")) == entity_id:
			src = e
			break
	if src.is_empty():
		return ""
	var new_id := _generate_unique_id()
	var etype := str(src.get("Type", "Model"))
	var ename := str(src.get("Name", "Model"))
	entities.append({
		"Id": new_id,
		"Type": etype,
		"Name": ename,
		# Curve строит копии моделей на верхнем уровне, чтобы они не
		# оказывались внутри чужой модели. Обычное копирование сохраняет
		# исходного родителя.
		"ParentId": "" if top_level else str(src.get("ParentId", ""))
	})
	# Копия свойств компонентов (Sound/TextLabel/ClickDetector), иначе у копии
	# обнулялись бы Path/Volume/Range и т.п. PrimaryPart не переносим — он
	# ссылается на старые id блоков, а их копии получают новые.
	for k in src.keys():
		if k == "Id" or k == "Type" or k == "Name" or k == "ParentId" or k == "PrimaryPart":
			continue
		entities.back()[k] = src[k]
	# Блоки-члены напрямую (включая блок-в-блок). Сначала сопоставляем
	# старые id -> новые, чтобы сохранить иерархию при копировании.
	var member_ids := get_direct_entity_member_ids(entity_id)
	var id_map := {}
	for old_bid in member_ids:
		id_map[old_bid] = _generate_unique_id()
	for old_bid in member_ids:
		var b = get_block_by_id(old_bid)
		if b == null or not block_metadata.has(b):
			continue
		var meta: Dictionary = block_metadata[b].duplicate(true)
		var old_parent := str(meta.get("parent_id", ""))
		meta["id"] = id_map[old_bid]
		# ПОЗИЦИЯ КОПИИ = ПОЗИЦИЯ ОРИГИНАЛА.
		#
		# Раньше копия сдвигалась на полразмера группы + 0.5 м, и модель
		# появлялась «рядом со смещением». В редакторах дубликат встаёт
		# ровно на место оригинала — его и перетаскивают куда нужно.
		# Смещение делало это НЕВОЗМОЖНЫМ: копия сразу уезжала, и её
		# приходилось двигать обратно вручную.
		if old_parent == entity_id:
			meta["parent_id"] = new_id
		elif id_map.has(old_parent):
			# Родитель — блок внутри модели: цепляем к его копии
			meta["parent_id"] = id_map[old_parent]
		else:
			meta["parent_id"] = ""
		add_block_from_metadata(meta)
	# Вложенные сущности (ParentId == entity_id) — копия с новым родителем.
	#
	# СНИМОК ДО КОПИРОВАНИЯ: duplicate_entity() дописывает в entities новые
	# записи, и обход «живого» массива зацеплял только что созданные копии —
	# плодились дубликаты и терялись настоящие. Список собираем заранее.
	var nested_ids: Array = []
	for e2 in entities:
		if str(e2.get("Id", "")) != entity_id and str(e2.get("ParentId", "")) == entity_id:
			nested_ids.append(str(e2.get("Id", "")))
	for nid in nested_ids:
		var nested_new := duplicate_entity(nid)
		if nested_new != "":
			set_parent(nested_new, new_id, "entity")
	# СКРИПТЫ И LIGHT-КОМПОНЕНТЫ ДЕТЕЙ БЛОКОВ — ТОЖЕ В КОПИЮ.
	#
	# Раньше копировались только сами блоки: скрипт фонаря и его источник
	# света оставались привязанными к ОРИГИНАЛУ, а у копии их не было —
	# «при дублировании модели дочерние объекты блоков удаляются».
	#
	# СНИМКИ ДО КОПИРОВАНИЯ: иначе обход шёл бы и по только что добавленным
	# копиям, и они копировались бы бесконечно.
	var script_snapshot: Array = _duplicate_scripts()
	var entity_snapshot: Array = []
	for e in entities:
		if typeof(e) == TYPE_DICTIONARY:
			entity_snapshot.append((e as Dictionary).duplicate(true))
	for old_bid in id_map.keys():
		var new_bid := str(id_map[old_bid])
		# Скрипты блока
		for s in script_snapshot:
			if str(s.get("ParentId", "")) != str(old_bid):
				continue
			var sc: Dictionary = (s as Dictionary).duplicate(true)
			sc["Id"] = _generate_unique_id()
			sc["ParentId"] = new_bid
			scripts.append(sc)
		# Компоненты блока (Light/Sound/TextLabel/ClickDetector) тоже в копию
		for e in entity_snapshot:
			if not ["Light", "Sound", "TextLabel", "ClickDetector", "TouchDetector", "Decal", "PhysicsMove", "Weld", "Value"].has(
					str(e.get("Type", ""))):
				continue
			if str(e.get("ParentId", "")) != str(old_bid):
				continue
			var le: Dictionary = (e as Dictionary).duplicate(true)
			le["Id"] = _generate_unique_id()
			le["ParentId"] = new_bid
			entities.append(le)
	_sync_entities_to_project()
	_sync_blocks_to_project()
	_sync_scripts_to_project()
	_sync_component_nodes()
	return new_id

# ===== Буфер «скопированной модели» (Ctrl+C / Ctrl+V) =====
# Независимая сериализация поддерева: копию можно вставить даже после
# удаления оригинала. Иерархия блок-в-блоке и вложенные модели сохраняются.

func _serialize_entity(e: Dictionary) -> Dictionary:
	var out := {
		"Id": str(e.get("Id", "")),
		"Type": str(e.get("Type", "Model")),
		"Name": str(e.get("Name", "Model")),
		"ParentId": str(e.get("ParentId", "")),
		"blocks": [],
		"nested": [],
		"scripts": []
	}
	# Полная копия записи: свойства компонентов (Sound/TextLabel/ClickDetector)
	# при Ctrl+C/Ctrl+V восстанавливаются вместе с сущностью.
	out["entity"] = (e as Dictionary).duplicate(true)
	var eid := str(e.get("Id", ""))
	var member_set := {eid: true}
	for bid in get_direct_entity_member_ids(eid):
		member_set[str(bid)] = true
		var b = get_block_by_id(bid)
		if b == null or not block_metadata.has(b):
			continue
		out["blocks"].append(block_metadata[b].duplicate(true))
	# Скрипты, прикреплённые к самой сущности или её прямым блокам.
	for s in scripts:
		if typeof(s) != TYPE_DICTIONARY:
			continue
		var spid := str(s.get("ParentId", ""))
		if member_set.has(spid):
			out["scripts"].append((s as Dictionary).duplicate(true))
	# Вложенные сущности + компоненты, прикреплённые НЕ к модели, а к её
	# блокам (Weld/Light/Sound/Decal/...). Без этого компоненты блока
	# терялись при копировании модели и при экспорте в .mbmodel.
	for e2 in entities:
		if str(e2.get("Id", "")) == eid:
			continue
		var pid := str(e2.get("ParentId", ""))
		if pid == eid or member_set.has(pid):
			out["nested"].append(_serialize_entity(e2))
	return out

func copy_entity_to_clipboard(entity_id: String) -> bool:
	var src := get_entity(entity_id)
	if src.is_empty():
		return false
	_entity_paste_offset = 1
	entity_clipboard = _serialize_entity(src)
	return true

func has_entity_clipboard() -> bool:
	return not entity_clipboard.is_empty()

# true, если в буфере лежит компонент блока (TextLabel/Decal/...), а не
# модель. Таким компонентам при вставке нужен блок-получатель: иначе они
# возвращаются на прежнюю грань, и вторая подпись просто не видна.
func is_component_clipboard() -> bool:
	if entity_clipboard.is_empty():
		return false
	return _component_needs_block(str(entity_clipboard.get("Type", "")))

# Вставка модели/компонента из буфера: новая сущность со свежими id.
# target_block_id — блок, на который нужно повесить компонент. Для модели
# параметр игнорируется (родитель берётся из сериализованного дерева).
func paste_entity_from_clipboard(target_block_id: String = "") -> String:
	if entity_clipboard.is_empty():
		return ""
	var data: Dictionary = entity_clipboard
	var parent_arg := ""
	var is_component := _component_needs_block(str(data.get("Type", "")))
	if is_component:
		var old_parent := str(data.get("ParentId", ""))
		parent_arg = target_block_id
		# Тот же блок (или блок не выбран) — чуть отодвигаем копию от грани,
		# иначе новая подпись/декаль полностью перекрывает оригинал и
		# выглядит так, будто вставка ничего не создала.
		if parent_arg == "" or parent_arg == old_parent:
			data = data.duplicate(true)
			var extra: Dictionary = data.get("entity", {})
			var offset := float(extra.get("Offset", 0.02))
			offset += 0.08 * float(_entity_paste_offset)
			extra["Offset"] = offset
			data["entity"] = extra
			if data.has("Offset"):
				data["Offset"] = offset
	begin_bulk_sync()
	var new_id := _deserialize_entity(data, parent_arg)
	end_bulk_sync()
	if new_id != "":
		_entity_paste_offset += 1
	return new_id

# Предварительно назначает новые id ВСЕМ сущностям и блокам поддерева.
# Это нужно, чтобы ссылки (Weld.C0/C1, PrimaryPart) работали даже когда они
# указывают на объект из соседней ветки — например, Weld у корня модели
# соединяет блоки вложенной модели. Без общего прохода такие id ещё не были
# бы известны на момент восстановления свойств и ссылка обнулялась.
func _assign_serialized_ids(data: Dictionary, mapped: Dictionary) -> void:
	var old_eid := str(data.get("Id", ""))
	if old_eid != "" and not mapped.has(old_eid):
		mapped[old_eid] = _generate_unique_id()
	for meta in data.get("blocks", []):
		if typeof(meta) != TYPE_DICTIONARY:
			continue
		var old_bid := str((meta as Dictionary).get("id", ""))
		if old_bid != "" and not mapped.has(old_bid):
			mapped[old_bid] = _generate_unique_id()
	for ndata in data.get("nested", []):
		if typeof(ndata) == TYPE_DICTIONARY:
			_assign_serialized_ids(ndata, mapped)

func _deserialize_entity(data: Dictionary, parent_id: String = "",
		base_offset: Vector3 = Vector3.ZERO, id_map: Dictionary = {}) -> String:
	# id_map хранит СТАРЫЕ id -> НОВЫЕ id для сущностей и блоков. Он нужен,
	# чтобы Weld.C0/C1, PrimaryPart и компоненты блоков после вставки
	# указывали на копии, а не на удалённые/чужие объекты.
	var mapped: Dictionary = id_map
	# Корневой вызов: сначала сопоставляем id всего поддерева, чтобы ссылки
	# на блоки вложенных моделей тоже восстановились.
	if mapped.is_empty():
		_assign_serialized_ids(data, mapped)
	var old_eid := str(data.get("Id", ""))
	var new_id := str(mapped.get(old_eid, ""))
	if new_id == "":
		new_id = _generate_unique_id()
		mapped[old_eid] = new_id
	var resolved_parent := parent_id
	if resolved_parent == "":
		var old_parent := str(data.get("ParentId", ""))
		resolved_parent = str(mapped[old_parent]) if mapped.has(old_parent) else old_parent
	entities.append({
		"Id": new_id,
		"Type": str(data.get("Type", "Model")),
		"Name": str(data.get("Name", "Model")),
		"ParentId": resolved_parent
	})
	# Блоки: id уже назначены общим проходом (сохраняем блок-в-блок).
	var blocks_arr: Array = data.get("blocks", [])
	for meta in blocks_arr:
		if typeof(meta) != TYPE_DICTIONARY:
			continue
		var old_bid := str((meta as Dictionary).get("id", ""))
		if not mapped.has(old_bid):
			mapped[old_bid] = _generate_unique_id()
	for meta in blocks_arr:
		if typeof(meta) != TYPE_DICTIONARY:
			continue
		var m: Dictionary = (meta as Dictionary).duplicate(true)
		var old_parent := str(m.get("parent_id", ""))
		m["id"] = mapped[str(meta.get("id", ""))]
		# Копия смещается от оригинала («гусеничка» — каждая вставка дальше)
		var off_e = 1.0 * _entity_paste_offset
		m["x"] = float(m.get("x", 0.0)) + off_e + base_offset.x
		m["y"] = float(m.get("y", 0.0)) + base_offset.y
		m["z"] = float(m.get("z", 0.0)) + off_e + base_offset.z
		if old_parent == old_eid:
			m["parent_id"] = new_id
		elif mapped.has(old_parent):
			m["parent_id"] = str(mapped[old_parent])
		else:
			m["parent_id"] = ""
		add_block_from_metadata(m)
	# Скрипты сущности/блоков из сериализованного поддерева.
	# При дублировании/вставке модели скрипты должны копироваться вместе с ней.
	var scripts_arr: Array = data.get("scripts", [])
	for s in scripts_arr:
		if typeof(s) != TYPE_DICTIONARY:
			continue
		var sc: Dictionary = (s as Dictionary).duplicate(true)
		sc["Id"] = _generate_unique_id()
		var old_spid := str(sc.get("ParentId", ""))
		if old_spid == old_eid:
			sc["ParentId"] = new_id
		elif mapped.has(old_spid):
			sc["ParentId"] = str(mapped[old_spid])
		scripts.append(sc)
	# Восстанавливаем свойства компонентов из полной копии записи
	# (Sound/TextLabel/ClickDetector, а также PrimaryPart-настройки модели).
	# Ссылки на блоки/сущности переводим на новые id.
	var src_extra: Variant = data.get("entity", {})
	if typeof(src_extra) == TYPE_DICTIONARY:
		for k in src_extra.keys():
			if k == "Id" or k == "Type" or k == "Name" or k == "ParentId":
				continue
			var value: Variant = src_extra[k]
			if (k == "PrimaryPart" or k == "C0" or k == "C1") and value is String:
				value = str(mapped[str(value)]) if mapped.has(str(value)) else ""
			entities.back()[k] = value
	else:
		# Ручной/старый формат без полной копии записи: ссылки лежат прямо
		# в корне сериализованной сущности.
		for key in ["PrimaryPart", "C0", "C1"]:
			if not data.has(key):
				continue
			var ref_id := str(data.get(key, ""))
			entities.back()[key] = str(mapped[ref_id]) if mapped.has(ref_id) else ""
	# Вложенные сущности — копия с новым родителем. parent_id не задаём:
	# родитель берётся из общей карты id (модель или её блок).
	for ndata in data.get("nested", []):
		if typeof(ndata) == TYPE_DICTIONARY:
			_deserialize_entity(ndata, "", base_offset, mapped)
	_sync_entities_to_project()
	_sync_blocks_to_project()
	_sync_scripts_to_project()
	_sync_component_nodes()
	return new_id

# ==================== .mbmodel (готовые объекты AssetBox) ====================
#
# Формат — обычный JSON с обёрткой:
#   {"format":"mbmodel","version":1,"entity":<сериализованная сущность>}
# Внутри entity лежит полное поддерево (блоки, вложенные модели, компоненты),
# поэтому импорт переиспользует тот же _deserialize_entity, что и Ctrl+V.

const MBMODEL_FORMAT := "mbmodel"
const MBMODEL_VERSION := 1
const MODEL_IMPORT_CHUNK := 96
const MODEL_COMPONENT_CHUNK := 32

# Собирает позиции ВСЕХ блоков сериализованного поддерева (включая блоки
# вложенных моделей): old id -> Vector3. Нужно, чтобы перенести готовую
# модель в точку вставки, а не тащить её абсолютные координаты из мира-источника.
func _collect_serialized_block_positions(data: Dictionary, out: Dictionary) -> void:
	for meta in data.get("blocks", []):
		if typeof(meta) != TYPE_DICTIONARY:
			continue
		var meta_d: Dictionary = meta
		var bid := str(meta_d.get("id", ""))
		if bid == "":
			continue
		out[bid] = Vector3(
			float(meta_d.get("x", 0.0)),
			float(meta_d.get("y", 0.0)),
			float(meta_d.get("z", 0.0)))
	for ndata in data.get("nested", []):
		if typeof(ndata) == TYPE_DICTIONARY:
			_collect_serialized_block_positions(ndata, out)

# Точка отсчёта модели в файле: PrimaryPart, если он есть, иначе центр
# объединённого AABB по позициям блоков. Это аналог get_entity_pivot().
func _serialized_pivot(data: Dictionary) -> Vector3:
	var positions := {}
	_collect_serialized_block_positions(data, positions)
	if positions.is_empty():
		return Vector3.ZERO
	var pp := ""
	var extra: Variant = data.get("entity", {})
	if typeof(extra) == TYPE_DICTIONARY and (extra as Dictionary).has("PrimaryPart"):
		pp = str((extra as Dictionary).get("PrimaryPart", ""))
	elif data.has("PrimaryPart"):
		pp = str(data.get("PrimaryPart", ""))
	if pp != "" and positions.has(pp):
		return positions[pp]
	var values: Array = positions.values()
	var mn: Vector3 = values[0]
	var mx: Vector3 = mn
	for point in values:
		var p: Vector3 = point
		mn = mn.min(p)
		mx = mx.max(p)
	return (mn + mx) * 0.5

# Габариты блоков в сериализованной модели (учитывая вложенные модели).
# Нужно, чтобы вставить модель НА поверхность: низ — на точку луча курсора.
func _collect_serialized_block_bounds(data: Dictionary, bounds: Dictionary) -> void:
	for meta in data.get("blocks", []):
		if typeof(meta) != TYPE_DICTIONARY:
			continue
		var md: Dictionary = meta
		var p := Vector3(
			float(md.get("x", md.get("X", 0.0))),
			float(md.get("y", md.get("Y", 0.0))),
			float(md.get("z", md.get("Z", 0.0))))
		var s := Vector3(
			float(md.get("size_x", md.get("SizeX", 1.0))),
			float(md.get("size_y", md.get("SizeY", 1.0))),
			float(md.get("size_z", md.get("SizeZ", 1.0))))
		var mn := p - s * 0.5
		var mx := p + s * 0.5
		if bounds.is_empty():
			bounds["min"] = mn
			bounds["max"] = mx
		else:
			var cur_min: Vector3 = bounds["min"]
			var cur_max: Vector3 = bounds["max"]
			bounds["min"] = cur_min.min(mn)
			bounds["max"] = cur_max.max(mx)
	for ndata in data.get("nested", []):
		if typeof(ndata) == TYPE_DICTIONARY:
			_collect_serialized_block_bounds(ndata, bounds)

# Размещение модели из .mbmodel: размеры, точка отсчёта (pivot) и расстояние
# от pivot до низа модели. По нему AssetBox ставит модель на поверхность под
# курсором так же, как обычные фигуры.
func read_model_data(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var text := f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	return parsed

func get_model_placement_info(path: String, parsed_data: Dictionary = {}) -> Dictionary:
	var payload: Dictionary = parsed_data
	if payload.is_empty():
		payload = read_model_data(path)
	if payload.is_empty():
		return {}
	if payload.has("entity") and typeof(payload.get("entity")) == TYPE_DICTIONARY:
		payload = payload.get("entity")
	var bounds := {}
	_collect_serialized_block_bounds(payload, bounds)
	if bounds.is_empty():
		return {}
	var mn: Vector3 = bounds["min"]
	var mx: Vector3 = bounds["max"]
	var pivot := _serialized_pivot(payload)
	return {
		"pivot": pivot,
		"min": mn,
		"max": mx,
		"size": mx - mn,
		"bottom_offset": pivot.y - mn.y,
		"half_height": (mx.y - mn.y) * 0.5,
	}

# ==================== Экспорт выделенного объекта в JSON ====================
# Сохраняет выбранный блок/модель ВМЕСТЕ со всеми дочерними объектами:
# под-блоками, вложенными моделями, компонентами и скриптами.
# Формат совместим с миром редактора (blocks/entities/scripts), поэтому
# файл можно открыть как обычный проект.
func build_object_json_data(root_id: String) -> Dictionary:
	if root_id == "":
		return {}
	if get_block_by_id(root_id) == null and get_entity(root_id).is_empty():
		return {}
	# Обходим граф родителей: корень + всё, что на него ссылается.
	var included := {root_id: true}
	var changed := true
	while changed:
		changed = false
		for b in blocks:
			if not is_instance_valid(b) or not b.has_meta("id"):
				continue
			var bid := str(b.get_meta("id"))
			if included.has(bid):
				continue
			var pid := str(b.get_meta("parent_id", ""))
			if pid != "" and included.has(pid):
				included[bid] = true
				changed = true
		for e in entities:
			var eid := str(e.get("Id", ""))
			if eid == "" or included.has(eid):
				continue
			var epid := str(e.get("ParentId", ""))
			if epid != "" and included.has(epid):
				included[eid] = true
				changed = true
		for s in scripts:
			var sid := str(s.get("Id", ""))
			if sid == "" or included.has(sid):
				continue
			var spid := str(s.get("ParentId", ""))
			if spid != "" and included.has(spid):
				included[sid] = true
				changed = true
	var out_blocks: Array = []
	for entry in _get_all_blocks_data():
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		if included.has(str((entry as Dictionary).get("Id", ""))):
			out_blocks.append(entry)
	var out_entities: Array = []
	for e in entities:
		if included.has(str(e.get("Id", ""))):
			out_entities.append((e as Dictionary).duplicate(true))
	var out_scripts: Array = []
	for s in scripts:
		if included.has(str(s.get("Id", ""))):
			out_scripts.append((s as Dictionary).duplicate(true))
	return {
		"format": "misblocks-object",
		"version": 1,
		"root": root_id,
		"blocks": out_blocks,
		"entities": out_entities,
		"scripts": out_scripts,
	}

func export_object_json(root_id: String, path: String) -> bool:
	var data := build_object_json_data(root_id)
	if data.is_empty():
		return false
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "\t"))
	f.close()
	return true

func export_entity_model(entity_id: String, path: String) -> bool:
	var src := get_entity(entity_id)
	if src.is_empty():
		return false
	var serialized := _serialize_entity(src)
	# Корень .mbmodel всегда самостоятельный объект: его старый ParentId
	# относится к миру-источнику и после импорта стал бы «висячей» ссылкой.
	serialized["ParentId"] = ""
	if typeof(serialized.get("entity")) == TYPE_DICTIONARY:
		(serialized["entity"] as Dictionary)["ParentId"] = ""
	var payload := {
		"format": MBMODEL_FORMAT,
		"version": MBMODEL_VERSION,
		"entity": serialized,
	}
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(payload, "\t"))
	f.close()
	return true

# Импорт из распарсенного .mbmodel. Принимает и обёртку, и «голую»
# сериализованную сущность (на случай файлов, сохранённых вручную).
# base_offset — КУДА поставить модель (точка её PrimaryPart/центра), а не
# прибавка к старым координатам: иначе модель из далёкого места исходного
# мира появлялась бы далеко от камеры.
func _count_serialized_blocks(data: Dictionary) -> int:
	var total := 0
	for meta in data.get("blocks", []):
		if typeof(meta) == TYPE_DICTIONARY:
			total += 1
	for ndata in data.get("nested", []):
		if typeof(ndata) == TYPE_DICTIONARY:
			total += _count_serialized_blocks(ndata)
	return total

func _collect_model_import_tasks(data: Dictionary, mapped: Dictionary,
		parent_id: String, tasks: Array) -> void:
	var old_eid := str(data.get("Id", ""))
	var new_id := str(mapped.get(old_eid, ""))
	var resolved_parent := parent_id
	if resolved_parent == "":
		var old_parent := str(data.get("ParentId", ""))
		resolved_parent = str(mapped[old_parent]) if mapped.has(old_parent) else old_parent
	var entity := {
		"Id": new_id,
		"Type": str(data.get("Type", "Model")),
		"Name": str(data.get("Name", "Model")),
		"ParentId": resolved_parent
	}
	entities.append(entity)
	tasks.append({
		"data": data,
		"entity": entity,
		"old_eid": old_eid,
		"new_id": new_id
	})
	for ndata in data.get("nested", []):
		if typeof(ndata) == TYPE_DICTIONARY:
			_collect_model_import_tasks(ndata, mapped, "", tasks)

func _apply_serialized_entity_extras(task: Dictionary, mapped: Dictionary) -> void:
	var data: Dictionary = task["data"]
	var entity: Dictionary = task["entity"]
	var src_extra: Variant = data.get("entity", {})
	if typeof(src_extra) == TYPE_DICTIONARY:
		var extra: Dictionary = src_extra
		for k in extra.keys():
			if k == "Id" or k == "Type" or k == "Name" or k == "ParentId":
				continue
			var value: Variant = extra[k]
			if (k == "PrimaryPart" or k == "C0" or k == "C1") and value is String:
				value = str(mapped[str(value)]) if mapped.has(str(value)) else ""
			entity[k] = value
		return
	for key in ["PrimaryPart", "C0", "C1"]:
		if not data.has(key):
			continue
		var ref_id := str(data.get(key, ""))
		entity[key] = str(mapped[ref_id]) if mapped.has(ref_id) else ""

func _create_serialized_scripts(task: Dictionary, mapped: Dictionary) -> void:
	var data: Dictionary = task["data"]
	var old_eid := str(task["old_eid"])
	var new_id := str(task["new_id"])
	for s in data.get("scripts", []):
		if typeof(s) != TYPE_DICTIONARY:
			continue
		var sc: Dictionary = (s as Dictionary).duplicate(true)
		sc["Id"] = _generate_unique_id()
		var old_spid := str(sc.get("ParentId", ""))
		if old_spid == old_eid:
			sc["ParentId"] = new_id
		elif mapped.has(old_spid):
			sc["ParentId"] = str(mapped[old_spid])
		scripts.append(sc)

func import_model_data(data: Dictionary, base_offset: Vector3 = Vector3.ZERO,
		parent_id: String = "", on_progress: Callable = Callable()) -> String:
	var t0 := Time.get_ticks_msec()
	var payload: Dictionary = data
	if data.has("entity") and typeof(data.get("entity")) == TYPE_DICTIONARY:
		payload = data.get("entity")
	if payload.is_empty() or str(payload.get("Type", "")) == "":
		return ""
	begin_bulk_sync()
	var placement := base_offset - _serialized_pivot(payload)
	var mapped: Dictionary = {}
	_assign_serialized_ids(payload, mapped)
	var tasks: Array = []
	_collect_model_import_tasks(payload, mapped, parent_id, tasks)
	var total := _count_serialized_blocks(payload)
	print("[PERF] import_model_data: tasks=", tasks.size(), " blocks=", total, " prep_ms=", Time.get_ticks_msec() - t0)
	var done := 0
	if on_progress.is_valid():
		on_progress.call(0, total)
	var saved_offset := _entity_paste_offset
	_entity_paste_offset = 0
	var t_blocks := Time.get_ticks_msec()
	for task_variant in tasks:
		var task: Dictionary = task_variant
		_apply_serialized_entity_extras(task, mapped)
		_create_serialized_scripts(task, mapped)
		var old_eid := str(task["old_eid"])
		var new_id := str(task["new_id"])
		var task_data: Dictionary = task["data"]
		for meta_variant in task_data.get("blocks", []):
			if typeof(meta_variant) != TYPE_DICTIONARY:
				continue
			var meta: Dictionary = meta_variant
			var old_bid := str(meta.get("id", ""))
			if not mapped.has(old_bid):
				mapped[old_bid] = _generate_unique_id()
			var m: Dictionary = meta.duplicate(true)
			var old_parent := str(m.get("parent_id", ""))
			m["id"] = str(mapped[old_bid])
			var off_e := 1.0 * _entity_paste_offset
			m["x"] = float(m.get("x", 0.0)) + off_e + placement.x
			m["y"] = float(m.get("y", 0.0)) + placement.y
			m["z"] = float(m.get("z", 0.0)) + off_e + placement.z
			if old_parent == old_eid:
				m["parent_id"] = new_id
			elif mapped.has(old_parent):
				m["parent_id"] = str(mapped[old_parent])
			else:
				m["parent_id"] = ""
			add_block_from_metadata(m)
			done += 1
			if done % MODEL_IMPORT_CHUNK == 0:
				if on_progress.is_valid():
					on_progress.call(done, total)
				await get_tree().process_frame
		if on_progress.is_valid():
			on_progress.call(done, total)
		await get_tree().process_frame
	print("[PERF] import_model_data: blocks_ms=", Time.get_ticks_msec() - t_blocks, " done=", done)
	_entity_paste_offset = saved_offset
	_sync_component_nodes()
	var had_components := _component_sync_queued
	_component_sync_queued = false
	var t_end := Time.get_ticks_msec()
	end_bulk_sync()
	print("[PERF] import_model_data: end_bulk_sync_ms=", Time.get_ticks_msec() - t_end)
	if had_components:
		var t_comp := Time.get_ticks_msec()
		await _flush_component_nodes_chunked()
		print("[PERF] import_model_data: components_ms=", Time.get_ticks_msec() - t_comp)
	if on_progress.is_valid():
		on_progress.call(done, total)
	print("[PERF] import_model_data: total_ms=", Time.get_ticks_msec() - t0)
	return str(tasks[0]["new_id"]) if not tasks.is_empty() else ""

func import_model_file(path: String, base_offset: Vector3 = Vector3.ZERO,
		parent_id: String = "", parsed_data: Dictionary = {},
		on_progress: Callable = Callable()) -> String:
	var data: Dictionary = parsed_data
	if data.is_empty():
		data = read_model_data(path)
	if data.is_empty():
		return ""
	return await import_model_data(data, base_offset, parent_id, on_progress)

# Полное удаление модели: сущность + ВСЕ блоки поддерева (включая блоки
# вложенных моделей и блок-в-блок) + их скрипты. Для Delete по модели.
func delete_entity(entity_id: String) -> bool:
	if get_entity(entity_id).is_empty():
		return false
	var member_ids := get_entity_member_ids(entity_id)
	var all_eids := _collect_entity_subtree_ids(entity_id)
	for bid in member_ids:
		var b = get_block_by_id(bid)
		if b != null:
			remove_block(b)
	# Скрипты: родитель — сущность поддерева или блок поддерева
	var sids: Array = []
	for s in scripts:
		var pid := str(s.get("ParentId", ""))
		if pid == entity_id or member_ids.has(pid) or all_eids.has(pid):
			sids.append(str(s.get("Id", "")))
	for sid in sids:
		remove_script(sid)
	for eid in all_eids:
		for i in range(entities.size() - 1, -1, -1):
			if str(entities[i].get("Id", "")) == eid:
				# Ноды компонентов удаляются вместе с сущностью
				_remove_component_entity(eid, str(entities[i].get("Type", "")))
				entities.remove_at(i)
				break
	_sync_entities_to_project()
	_sync_blocks_to_project()
	return true

func _collect_entity_subtree_ids(entity_id: String) -> Array:
	var out: Array = []
	var stack: Array = [entity_id]
	while not stack.is_empty():
		var cur := str(stack.pop_back())
		out.append(cur)
		for e in entities:
			if str(e.get("Id", "")) != cur and str(e.get("ParentId", "")) == cur:
				stack.append(str(e.get("Id", "")))
	return out

# Разгруппировка (Ungroup): блоки и вложенные сущности перевешиваются на
# родителя группы (или в мир), сама сущность удаляется. Иерархия блок-в-блоке
# сохраняется (блок-родитель уходит вместе со своими детьми-блоками).
func ungroup_entity(entity_id: String) -> bool:
	if get_entity(entity_id).is_empty():
		return false
	var parent_of := ""
	for e in entities:
		if str(e.get("Id", "")) == entity_id:
			parent_of = str(e.get("ParentId", ""))
			break
	for b in blocks:
		if is_instance_valid(b) and b.has_meta("parent_id") and str(b.get_meta("parent_id")) == entity_id:
			block_metadata[b]["parent_id"] = parent_of
			b.set_meta("parent_id", parent_of)
	for e2 in entities:
		if str(e2.get("Id", "")) != entity_id and str(e2.get("ParentId", "")) == entity_id:
			e2["ParentId"] = parent_of
	for s in scripts:
		if str(s.get("ParentId", "")) == entity_id:
			s["ParentId"] = parent_of
	for i in range(entities.size() - 1, -1, -1):
		if str(entities[i].get("Id", "")) == entity_id:
			entities.remove_at(i)
			break
	_sync_entities_to_project()
	_sync_blocks_to_project()
	return true

# Группировка: создаёт MODEL и перевешивает в неё переданные блоки.
#
# Все блоки становятся ДЕТЬМИ модели (ParentId = id модели), поэтому в
# Explorer они переезжают внутрь неё, и дальше модель двигается целиком.
# Раньше создавался тип "Group" — он убран, его роль выполняет Model.
#
# PrimaryPart НЕ назначается: по умолчанию его нет, и модель работает по
# общему центру габаритов. Главный блок игрок выбирает сам (ПКМ -> Set
# PrimaryPart) — тогда вращение идёт вокруг его осей.
#
# Возвращает id новой модели ("" — если блоков нет).
func group_blocks(block_ids: Array) -> String:
	# В новую модель можно вложить И блоки, И уже существующие модели
	# (Model into Model). Сущности приходят с префиксом "E:" из Explorer.
	var blocks_to_group: Array = []
	var entities_to_group: Array = []
	for raw in block_ids:
		var sid := str(raw)
		if sid == "":
			continue
		if sid.begins_with("E:"):
			sid = sid.substr(2)
		if _is_entity_id(sid):
			if not entities_to_group.has(sid):
				entities_to_group.append(sid)
		elif get_block_by_id(sid) != null:
			if not blocks_to_group.has(sid):
				blocks_to_group.append(sid)
	# Блоки, которые уже входят в одну из выбранных моделей, не вырываем.
	for eid in entities_to_group:
		var members := get_entity_member_ids(eid)
		for b in members:
			blocks_to_group.erase(str(b))
	if blocks_to_group.is_empty() and entities_to_group.is_empty():
		return ""

	# ОБЩИЙ РОДИТЕЛЬ: новая модель должна появиться ТАМ ЖЕ, где лежат
	# выделенные объекты. Если собираем блоки внутри модели — новая модель
	# становится вложенной в неё (Model inside Model), а не уезжает в корень.
	var moving: Dictionary = {}
	for eid in entities_to_group:
		moving[eid] = true
	for sid in blocks_to_group:
		moving[sid] = true
	var common_parent := ""
	var have_parent := false
	var parents_agree := true
	for sid in blocks_to_group:
		var b = get_block_by_id(sid)
		var pid := ""
		if b != null and b.has_meta("parent_id"):
			pid = str(b.get_meta("parent_id"))
		if not have_parent:
			common_parent = pid
			have_parent = true
		elif pid != common_parent:
			parents_agree = false
	for eid in entities_to_group:
		var e := get_entity(eid)
		var pid := str(e.get("ParentId", "")) if not e.is_empty() else ""
		if not have_parent:
			common_parent = pid
			have_parent = true
		elif pid != common_parent:
			parents_agree = false
	# Если общий родитель сам входит в группу — получился бы цикл.
	if not parents_agree or common_parent == "" or moving.has(common_parent):
		common_parent = ""

	var g = add_entity("Model")
	if g.is_empty():
		return ""
	var gid := str(g.get("Id", ""))
	if common_parent != "":
		set_parent(gid, common_parent, "entity")
	for eid in entities_to_group:
		set_parent(eid, gid, "entity")
	for sid in blocks_to_group:
		set_parent(sid, gid, "block")
	print("📦 Model created with ", blocks_to_group.size(), " block(s) and ",
			entities_to_group.size(), " nested model(s): ", gid)
	return gid

# Group to Folder: создаёт сущность Folder; выделенная сущность/блок
# перевешивается внутрь неё. Возвращает id папки.
func group_to_folder(target_id: String) -> String:
	var f = add_entity("Folder")
	if target_id != "":
		if not get_entity(target_id).is_empty():
			set_parent(target_id, str(f["Id"]), "entity")
		else:
			set_parent(target_id, str(f["Id"]), "block")
	return str(f["Id"])

func remove_block(block):
	if block == null or not is_instance_valid(block):
		return
	# Компоненты, прикреплённые к этому блоку (Light/Sound/TextLabel/
	# ClickDetector), удаляются вместе с блоком — и их ноды тоже.
	var bid := str(block.get_meta("id", ""))
	for i in range(entities.size() - 1, -1, -1):
		var e = entities[i]
		var etype := str(e.get("Type", ""))
		if etype == "Light" and str(e.get("ParentId", "")) == bid:
			var rem_light: Light3D = light_nodes.get(str(e.get("Id", "")))
			if rem_light != null and is_instance_valid(rem_light):
				rem_light.queue_free()
			light_nodes.erase(str(e.get("Id", "")))
			entities.remove_at(i)
		elif etype in ["Sound", "TextLabel", "ClickDetector", "Decal", "PhysicsMove", "Weld", "Value"] \
				and str(e.get("ParentId", "")) == bid:
			_remove_component_entity(str(e.get("Id", "")), etype)
			entities.remove_at(i)
	if block_metadata.has(block):
		block_metadata.erase(block)
	blocks.erase(block)
	block.queue_free()
	# Только память - файл пишется по Ctrl+S
	_sync_blocks_to_project()
	_sync_entities_to_project()

func rename_block(block, new_name: String):
	if not block_metadata.has(block):
		return
	block_metadata[block]["name"] = new_name
	block.set_meta("name", new_name)
	# Только память - файл пишется по Ctrl+S
	_sync_blocks_to_project()

# Дублирует блок (at_original = true - копия на том же месте).
# offset: сдвиг копии от оригинала (по умолчанию +1,+0,+1).
#
# ВМЕСТЕ С БЛОКОМ КОПИРУЮТСЯ ЕГО ДЕТИ:
#   * скрипты (ParentId == id оригинала);
#   * Light-компоненты (ParentId == id оригинала).
# Раньше копировался только сам блок, и у копии не было скрипта — он
# появлялся лишь после ручного обновления дерева (или вообще не
# появлялся, если скрипт оставался привязан к оригиналу).
func duplicate_block(block, at_original: bool = false, offset := Vector3(1, 0, 1)) -> MeshInstance3D:
	if block == null or not is_instance_valid(block) or not block_metadata.has(block):
		return null
	var old_id := str(block.get_meta("id", ""))
	var meta = block_metadata[block].duplicate()
	var new_id := _generate_unique_id()
	meta["id"] = new_id
	if not at_original:
		meta["x"] = float(meta.get("x", 0.0)) + offset.x
		meta["y"] = float(meta.get("y", 0.0)) + offset.y
		meta["z"] = float(meta.get("z", 0.0)) + offset.z
	var new_block = add_block_from_metadata(meta)
	if new_block == null or old_id == "":
		return new_block
	# ФАКТИЧЕСКИЙ id копии — с самой ноды, а не из нашей переменной:
	# add_block_from_metadata может заменить id, и тогда скрипты/свет
	# привязались бы к несуществующему родителю.
	var actual_new_id := str(new_block.get_meta("id", ""))
	if actual_new_id == "":
		actual_new_id = new_id
	# СНИМКИ ДО КОПИРОВАНИЯ: иначе обход зацепил бы только что добавленные
	# копии и скопировал бы их повторно.
	var script_snapshot: Array = _duplicate_scripts()
	# ДИАГНОСТИКА: видно, какие скрипты есть и к чему привязаны.
	print("🔬 duplicate_block: old_id='", old_id, "', scripts in GameMain=",
			script_snapshot.size())
	for s in script_snapshot:
		print("      script id=", s.get("Id", "?"), " name=", s.get("Name", "?"),
				" ParentId='", s.get("ParentId", ""), "'")
	var copied_scripts := 0
	for s in script_snapshot:
		if str(s.get("ParentId", "")) != old_id:
			continue
		var sc: Dictionary = (s as Dictionary).duplicate(true)
		sc["Id"] = _generate_unique_id()
		sc["ParentId"] = actual_new_id
		scripts.append(sc)
		copied_scripts += 1
	print("🔬 duplicate_block: scripts copied = ", copied_scripts)
	var entity_snapshot: Array = []
	for e in entities:
		if typeof(e) == TYPE_DICTIONARY:
			entity_snapshot.append((e as Dictionary).duplicate(true))
	for e in entity_snapshot:
		if not ["Light", "Sound", "TextLabel", "ClickDetector", "TouchDetector", "Decal", "PhysicsMove", "Weld", "Value"].has(
				str(e.get("Type", ""))):
			continue
		if str(e.get("ParentId", "")) != old_id:
			continue
		var le: Dictionary = (e as Dictionary).duplicate(true)
		le["Id"] = _generate_unique_id()
		le["ParentId"] = actual_new_id
		entities.append(le)
	# Скрипты/компоненты изменились — обновляем данные проекта и ноды.
	_sync_scripts_to_project()
	_sync_entities_to_project()
	_sync_component_nodes()
	print("📋 Block duplicated: ", old_id, " -> ", actual_new_id)
	return new_block

# Создаёт блок из словаря параметров (JSON) с новым id
func add_block_from_metadata(meta: Dictionary) -> MeshInstance3D:
	if typeof(meta) != TYPE_DICTIONARY:
		return null
	var pos = Vector3(
		float(meta.get("x", 0)),
		float(meta.get("y", 0)),
		float(meta.get("z", 0))
	)
	var shape = str(meta.get("type", "Cube"))
	var block = _create_block_mesh(pos, shape)
	# СОХРАНЯЕМ ПЕРЕДАННЫЙ id, ЕСЛИ ОН ЗАДАН.
	#
	# Раньше здесь ВСЕГДА генерировался новый id, даже если meta уже
	# содержала готовый (duplicate_block передаёт его заранее, чтобы
	# привязать к копии её скрипты и свет). Из-за этого скрипт-копия
	# ссылался на несуществующий id родителя и не появлялся в дереве.
	var block_id := str(meta.get("id", ""))
	if block_id == "":
		block_id = _generate_unique_id()
	meta = meta.duplicate()
	meta["id"] = block_id
	block.set_meta("id", block_id)
	block.set_meta("name", str(meta.get("name", "Block")))
	block_metadata[block] = meta
	_apply_properties_to_block(block, meta)
	blocks.append(block)
	if str(meta.get("type", "")) == "Sculpture" and typeof(meta.get("sculpture_ops", null)) == TYPE_ARRAY:
		call_deferred("_deferred_rebuild_sculpture", str(block.get_meta("id", "")))
	# Только память - файл пишется по Ctrl+S
	_sync_blocks_to_project()
	return block

func _apply_properties_to_block(block, metadata):
	if not is_instance_valid(block): return
	# GAP FILL: меш и коллизия строятся из сохранённых треугольных точек.
	# Делаем это ДО материала/масштаба: тип блока уже известен из metadata.
	if str(metadata.get("type", "")) == "GapFill":
		_rebuild_gap_fill_geometry(block, metadata)
	if str(metadata.get("type", "")) == "Sculpture":
		block.set_meta("sculpture_ops", (metadata.get("sculpture_ops", []) as Array).duplicate(true))
		block.set_meta("sculpture_use_single_color", bool(metadata.get("sculpture_use_single_color", false)))
		if typeof(metadata.get("sculpture_ops", null)) == TYPE_ARRAY and not (metadata.get("sculpture_ops", []) as Array).is_empty():
			pass

	# Материал ставим на ИНСТАНС (override), а не в меш: блоки могут делить
	# ресурс меша (добавки/инстансы), и мутация shared-ресурса красила бы
	# все блоки одной формы разом.
	var color = Color(metadata["color"])
	var alpha = 1.0 - metadata["transparency"]
	var mat_sx := float(metadata.get("size_x", 1.0))
	var mat_sy := float(metadata.get("size_y", 1.0))
	var mat_sz := float(metadata.get("size_z", 1.0))
	var mat_name := str(metadata.get("material", "Plastic"))
	var color_hex := color.to_html(false)
	var mat_key := "%s|%s|%.3f|%.3f,%.3f,%.3f" % [mat_name, color_hex, alpha, mat_sx, mat_sy, mat_sz]
	var cached: Variant = _block_material_cache.get(mat_key)
	var mat_out: Material = null
	if cached is Material:
		mat_out = (cached as Material).duplicate() as Material
	else:
		var mat = StandardMaterial3D.new()
		mat.albedo_color = color
		if alpha < 1.0:
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			mat.albedo_color.a = alpha
		else:
			mat.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
			mat.albedo_color.a = 1.0
		mat.cull_mode = BaseMaterial3D.CULL_BACK
		var base: Material = Materials.apply(mat, mat_name, Vector3(mat_sx, mat_sy, mat_sz))
		_block_material_cache[mat_key] = base
		mat_out = base.duplicate() as Material
	block.set_meta("material", mat_name)
	# Neon — только самосветящийся материал (эмиссия), БЕЗ источника света:
	# светом управляет отдельный компонент Light.
	# Цвет/прозрачность храним в мете: у запечённого Bricks albedo белый
	# (цвет в текстуре), поэтому панель свойств и сохранение читают цвет
	# именно отсюда.
	block.set_meta("color", color_hex)
	block.set_meta("transparency", float(metadata["transparency"]))
	block.set_meta("parent_id", str(metadata.get("parent_id", "")))
	block.set_meta("sculpt_negate", bool(metadata.get("sculpt_negate", false)))
	block.set_meta("sculpt_role", str(metadata.get("sculpt_role", "")))
	if str(metadata.get("type", "")) == "Sculpture":
		block.set_meta("sculpture_ops", (metadata.get("sculpture_ops", []) as Array).duplicate(true))
		block.set_meta("sculpture_use_single_color", bool(metadata.get("sculpture_use_single_color", false)))
	# ТИП БЛОКА В МЕТЕ — НУЖЕН ДЛЯ ПОИСКА ОСОБЫХ БЛОКОВ.
	#
	# Player._find_nearest_seat ищет сиденья по meta("type") == "SeatBlock",
	# а SpawnBlock ищется так же в GameRoot. Без этой строки мета не
	# выставлялась, и сиденья «не находились» (в логе «No seat nearby» на
	# каждом нажатии E, хотя блок в мире есть).
	block.set_meta("type", str(metadata.get("type", "Cube")))
	# Anchor / Lock: defaults keep old projects and freshly added blocks
	# frozen, exactly as the editor expects.
	block.set_meta("anchored", bool(metadata.get("anchored", true)))
	block.set_meta("can_collide", bool(metadata.get("can_collide", true)))
	block.set_meta("locked", bool(metadata.get("locked", false)))
	var use_single_color := bool(metadata.get("sculpture_use_single_color", false)) and str(metadata.get("type", "")) == "Sculpture"
	var has_per_surface := bool(block.get_meta("_sculpture_mesh_has_materials", false)) and str(metadata.get("type", "")) == "Sculpture"
	if str(metadata.get("type", "")) == "Sculpture" and block.mesh != null and block.mesh.get_surface_count() > 0:
		if use_single_color or not has_per_surface:
			for i in range(block.mesh.get_surface_count()):
				block.set_surface_override_material(i, mat_out)
		else:
			for i in range(block.mesh.get_surface_count()):
				block.set_surface_override_material(i, null)
	else:
		block.set_surface_override_material(0, mat_out)
	if bool(metadata.get("sculpt_negate", false)) and str(metadata.get("type", "")) != "Sculpture":
		var nmat := StandardMaterial3D.new()
		nmat.albedo_color = Color(0.9, 0.2, 0.2, 0.45)
		nmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		nmat.cull_mode = BaseMaterial3D.CULL_DISABLED
		block.set_surface_override_material(0, nmat)

	# SPAWNBLOCK: рисунок человечка на ВЕРХНЕЙ грани.
	#
	# Отдельная плоскость, а не текстура материала: рисунок не растягивается
	# вместе с блоком, не зависит от выбранного материала поверхности и
	# рисуется поверх грани с небольшим зазором.
	if str(metadata.get("type", "")) == "SpawnBlock":
		_ensure_spawn_decal(block)

	var sx = metadata["size_x"]
	var sy = metadata["size_y"]
	var sz = metadata["size_z"]
	block.scale = Vector3(sx, sy, sz)
	
	for child in block.get_children():
		if child is StaticBody3D:
			for shape_child in child.get_children():
				if shape_child is CollisionShape3D:
					# ЕДИНИЧНЫЙ ШЕЙП + МАСШТАБ БЛОКА.
					#
					# Коллайдер — ребёнок блока, поэтому масштабируется
					# ВМЕСТЕ с ним (block.scale). Значит форма должна быть
					# единичной, иначе размер применится дважды.
					#
					# ПРИЧИНА «СТРАННОЙ КОЛЛИЗИИ» У СИДЕНЬЯ была другая:
					# у BoxShape3D оставался старый НЕединичный size от
					# прежней версии кода, где коробка была сплюснутой. При
					# ресайзе это давало двойной масштаб по Y и коллизия
					# съезжала.
					#
					# Теперь шейп всегда приводится к единичному размеру, и
					# фактический габарит задаёт только block.scale.
					var s: Shape3D = shape_child.shape
					if s is BoxShape3D:
						(s as BoxShape3D).size = Vector3.ONE
					elif s is SphereShape3D:
						(s as SphereShape3D).radius = 0.5
					elif s is CylinderShape3D:
						var cs := s as CylinderShape3D
						cs.radius = 0.5
						cs.height = 1.0
					shape_child.position = Vector3.ZERO
					shape_child.scale = Vector3.ONE
			break
	
	block.rotation = Vector3(
		metadata["rot_x"],
		metadata["rot_y"],
		metadata["rot_z"]
	)
	block.position = Vector3(
		metadata["x"],
		metadata["y"],
		metadata["z"]
	)


# Полувысота формы в МЕТРАХ — на сколько поднять центр, чтобы низ лёг на
# поверхность.
#
# Теперь ВСЕ МЕШИ ЕДИНИЧНЫЕ (1x1x1) и центрированы в origin, поэтому у
# любой формы половина высоты равна 0.5 — ровно как у куба, который
# работал правильно с самого начала.
#
# Исключение — SpawnBlock и SeatBlock: их тонкость задаётся МАСШТАБОМ
# (block.scale.y = 0.1 / 0.12), а не мешем, поэтому полувысота берётся из
# той же константы.
func get_shape_half_height(shape_name: String) -> float:
	# Публичная точка входа для остальных модулей (Connector, инструменты):
	# сама математика живёт в BlockShapes.
	return BlockShapes.get_half_height(shape_name)


# Рисунок на верхней грани SpawnBlock. Создаётся один раз.
#
# Повторный вызов (панель свойств обновляет блок при каждом изменении)
# НЕ создаёт второй рисунок: если ребёнок с именем Decal уже есть, выходим.
# Иначе на площадке копились бы десятки наложенных картинок.
func _ensure_spawn_decal(block: MeshInstance3D) -> void:
	if block == null or not is_instance_valid(block):
		return
	if block.get_node_or_null("Decal") != null:
		return
	SpawnBlock.attach_decal(block)

func _clear_blocks():
	for block in blocks:
		if is_instance_valid(block):
			block.queue_free()
	blocks.clear()
	block_metadata.clear()

func save_block_to_json(block: MeshInstance3D):
	if block == null or not block.has_meta("id"):
		return
	
	if not block_metadata.has(block):
		return
	
	# Печать только при значимых изменениях размера/позиции, чтобы не спамить
	if abs(block.scale.x - block_metadata[block].get("size_x", 1.0)) > 0.001 \
			or abs(block.position.x - block_metadata[block].get("x", 0.0)) > 0.001 \
			or abs(block.position.z - block_metadata[block].get("z", 0.0)) > 0.001:
		print("💾 save_block_to_json: id=", str(block.get_meta("id")), " scale=", block.scale, " pos=", block.position)
	
	var metadata = block_metadata[block]
	metadata["x"] = block.position.x
	metadata["y"] = block.position.y
	metadata["z"] = block.position.z
	metadata["size_x"] = block.scale.x
	metadata["size_y"] = block.scale.y
	metadata["size_z"] = block.scale.z
	metadata["rot_x"] = block.rotation.x
	metadata["rot_y"] = block.rotation.y
	metadata["rot_z"] = block.rotation.z
	blocks_revision += 1

	# СИНХРОНИЗАЦИЮ С ПРОЕКТОМ ЗДЕСЬ НЕ ДЕЛАЕМ.
	#
	# save_block_to_json вызывается после КАЖДОГО драга (Move/Resize/Rotate),
	# и полный обход всех блоков мира на каждое отпускание мыши давал
	# заметную задержку на больших сценах. Данные уже обновлены в
	# block_metadata; в проект они попадут при Ctrl+S или при Play.

func _duplicate_scripts() -> Array:
	var out: Array = []
	for s in scripts:
		if typeof(s) == TYPE_DICTIONARY:
			out.append((s as Dictionary).duplicate(true))
	return out

func get_scripts() -> Array:
	return scripts

# Создаёт новый скрипт (в памяти; файл — по Ctrl+S).
func add_script(script_name: String, parent_id: String = "", source: String = "") -> Dictionary:
	var script := {
		"Id": _generate_unique_id(),
		"Name": script_name,
		"ParentId": parent_id,
		"Source": source,
		"Enabled": true
	}
	scripts.append(script)
	_sync_scripts_to_project()
	return script

# Обновляет поля существующего скрипта (без записи файла).
func update_script(script_id: String, changes: Dictionary) -> bool:
	for s in scripts:
		if str(s.get("Id", "")) == script_id:
			for k in changes:
				s[k] = changes[k]
			_sync_scripts_to_project()
			return true
	return false

func rename_script(script_id: String, new_name: String) -> bool:
	return update_script(script_id, {"Name": new_name})

func remove_script(script_id: String) -> bool:
	# ====================================================================
	# ЗАЩИТА: УДАЛЯЕМ ТОЛЬКО СКРИПТ, НИКОГДА — БЛОК ИЛИ МОДЕЛЬ.
	#
	# Была опасная ошибка: при удалении дочернего скрипта в Explorer
	# удалялся сам РОДИТЕЛЬ (блок фонаря). Причина — в обработчик удаления
	# мог приходить id не скрипта, а его родителя, либо id скрипта
	# совпадал с id объекта.
	#
	# Теперь проверяем: если переданный id принадлежит скрипту, удаляем
	# только его. Если это блок или сущность — НИЧЕГО не делаем и пишем
	# в лог: удалить объект должен соответствующий обработчик.
	# ====================================================================
	for s in scripts:
		if str(s.get("Id", "")) == script_id:
			for i in range(scripts.size()):
				if str(scripts[i].get("Id", "")) == script_id:
					scripts.remove_at(i)
					_sync_scripts_to_project()
					print("🗑️ Script removed: ", script_id)
					return true
			return false
	# Не скрипт — проверяем, не блок/сущность ли это (тогда молчим)
	var is_block := get_block_by_id(script_id) != null
	var is_entity := not get_entity(script_id).is_empty()
	if is_block or is_entity:
		print("⚠️ remove_script: ", script_id, " — this is a ",
				"block" if is_block else "entity",
				", not a script. The object was NOT deleted.")
		return false
	print("⚠️ remove_script: script ", script_id, " not found")
	return false

func get_script_by_id(script_id: String) -> Dictionary:
	for s in scripts:
		if str(s.get("Id", "")) == script_id:
			return s
	return {}

# Загружает скрипты из данных проекта (вызывается при открытии проекта).
func load_scripts_from_data(data: Dictionary):
	var arr = data.get("scripts", [])
	if typeof(arr) != TYPE_ARRAY:
		arr = []
	scripts = []
	for item in arr:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		scripts.append((item as Dictionary).duplicate(true))

func _sync_scripts_to_project():
	scripts_revision += 1
	if _bulk_sync_depth > 0:
		return
	if project_manager:
		project_manager.update_scripts(_duplicate_scripts())

# Буфер скрипта: копировать/вырезать/вставить (как блоки и модели).
func copy_script_to_clipboard(script_id: String) -> bool:
	var src := get_script_by_id(script_id)
	if src.is_empty():
		return false
	script_clipboard = (src as Dictionary).duplicate(true)
	_script_paste_offset = 1
	return true

func cut_script_to_clipboard(script_id: String) -> bool:
	if not copy_script_to_clipboard(script_id):
		return false
	return remove_script(script_id)

func has_script_clipboard() -> bool:
	return not script_clipboard.is_empty()

func paste_script_from_clipboard(target_parent_id: String = "") -> String:
	if script_clipboard.is_empty():
		return ""
	var sc: Dictionary = script_clipboard.duplicate(true)
	sc["Id"] = _generate_unique_id()
	var src_parent := str(script_clipboard.get("ParentId", ""))
	var dst_parent := target_parent_id
	if dst_parent == "":
		dst_parent = src_parent
	sc["ParentId"] = dst_parent
	sc["Name"] = str(sc.get("Name", "Script")) + " Copy"
	scripts.append(sc)
	_sync_scripts_to_project()
	_script_paste_offset += 1
	return str(sc.get("Id", ""))

func duplicate_script(script_id: String) -> String:
	var src := get_script_by_id(script_id)
	if src.is_empty():
		return ""
	var sc: Dictionary = (src as Dictionary).duplicate(true)
	sc["Id"] = _generate_unique_id()
	sc["Name"] = str(sc.get("Name", "Script")) + " Copy"
	scripts.append(sc)
	_sync_scripts_to_project()
	return str(sc.get("Id", ""))


# ==================== СНИМКИ МИРА (для Undo/Redo) ====================

# Полное состояние мира в виде словаря: блоки + сущности + скрипты.
#
# Формат совпадает с тем, что уходит в проект, поэтому восстановление
# идёт обычными load_*_from_data — никакого отдельного загрузчика не
# нужно, и Undo гарантированно даёт такое же состояние, как сохранение.
func get_world_snapshot() -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var blocks_data := _get_all_blocks_data()
	var out := {
		"blocks": blocks_data,
		"entities": entities.duplicate(true),
		"scripts": _duplicate_scripts()
	}
	print("[PERF] get_world_snapshot: blocks=", blocks_data.size(), " entities=", entities.size(), " scripts=", scripts.size(), " ms=", Time.get_ticks_msec() - t0)
	return out


# Восстанавливает мир из снимка.
#
# ВАЖНО: сначала сбрасываем LIVE-ссылки на старые ноды. _clear_blocks()
# помечает их на удаление, но в этом же кадре они ещё живы — если не
# очистить block_metadata/light_nodes, восстановление работало бы со
# смесью старых и новых объектов.
func restore_world_snapshot(snapshot: Dictionary) -> void:
	if snapshot.is_empty():
		return
	var _perf_t0 := Time.get_ticks_msec()
	var blocks_data = snapshot.get("blocks", [])
	var entities_data = snapshot.get("entities", [])
	var scripts_data = snapshot.get("scripts", [])
	if typeof(blocks_data) != TYPE_ARRAY:
		blocks_data = []
	if typeof(entities_data) != TYPE_ARRAY:
		entities_data = []
	if typeof(scripts_data) != TYPE_ARRAY:
		scripts_data = []
	# ====================================================================
	# ЗАЩИТА ОТ ВОССТАНОВЛЕНИЯ ПУСТОГО МИРА.
	#
	# Была опасная ошибка: снимок мог прийти с ПУСТЫМ списком блоков
	# (например, «до» было снято до загрузки проекта, или шаг собран
	# некорректно). _apply_blocks_data([]) уничтожал весь мир, и Ctrl+Z
	# вместо отмены удаления ОЧИЩАЛ сцену — мир терялся.
	#
	# Правило: если в снимке НЕТ блоков, а в сцене они ЕСТЬ — отменяем
	# восстановление. Пустой мир восстанавливаем только тогда, когда он
	# уже пуст (то есть ничего не потеряем).
	# ====================================================================
	if (blocks_data as Array).is_empty() and not blocks.is_empty():
		print("🛑 UNDO BLOCKED: snapshot contains 0 blocks, but the scene has ",
				blocks.size(), ". The world was NOT touched to avoid destroying it. ",
				"The history step was probably captured incorrectly.")
		return
	# ВОССТАНОВЛЕНИЕ В ДВА ШАГА: блоки, потом сущности.
	#
	# Блоки с теми же id и тем же типом обновляем НА МЕСТЕ. Полное
	# пересоздание сцены на каждый Ctrl+Z заставляло скульптуры на несколько
	# кадров показывать единичный BoxMesh, пока CSG пересобирал меш — визуально
	# это выглядело как «юнион исчез».
	_restore_blocks_reconcile(blocks_data)
	entities = []
	for e in entities_data:
		if typeof(e) == TYPE_DICTIONARY:
			entities.append((e as Dictionary).duplicate(true))
	scripts = []
	for s in scripts_data:
		if typeof(s) == TYPE_DICTIONARY:
			scripts.append((s as Dictionary).duplicate(true))
	# Источники света пересобираем ПОСЛЕ того, как восстановлены entities:
	# иначе они ссылались бы на удалённые объекты.
	if has_method("_rebuild_light_nodes"):
		call("_rebuild_light_nodes")
	# Компоненты (TextLabel/Sound/ClickDetector/Decal/Weld) тоже зависят от
	# блоков-родителей: после отмены их ноды нужно создать заново, иначе
	# подписи и звуки «пропадают» до перезагрузки проекта.
	if has_method("_rebuild_component_nodes"):
		call("_rebuild_component_nodes")
	_sync_blocks_to_project()
	_sync_entities_to_project()
	_sync_scripts_to_project()
	print("♻️ World restored: ", blocks.size(), " blocks, ", entities.size(),
			" entities, ", scripts.size(), " scripts")
	print("[PERF] restore_world_snapshot: ms=", Time.get_ticks_msec() - _perf_t0)

func _restore_blocks_reconcile(blocks_data: Array) -> void:
	var _perf_t0 := Time.get_ticks_msec()
	var old_blocks: Array = blocks.duplicate()
	var old_meta: Dictionary = block_metadata.duplicate()
	var old_by_id: Dictionary = {}
	for b in old_blocks:
		if is_instance_valid(b) and b.has_meta("id"):
			old_by_id[str(b.get_meta("id"))] = b
	blocks = []
	block_metadata = {}
	var kept: Dictionary = {}
	for item in blocks_data:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var meta := _metadata_from_entry(item)
		var bid := str(meta.get("id", ""))
		var old = old_by_id.get(bid, null) if bid != "" else null
		var can_reuse := old != null and is_instance_valid(old) and not kept.has(old)
		if can_reuse:
			var old_type := str((old_meta.get(old, {}) as Dictionary).get("type", old.get_meta("type", "")))
			if old_type != str(meta.get("type", "")):
				can_reuse = false
		if can_reuse:
			kept[old] = true
			block_metadata[old] = meta
			old.set_meta("id", bid)
			old.set_meta("name", str(meta.get("name", "Brick")))
			_apply_properties_to_block(old, meta)
			blocks.append(old)
			if str(meta.get("type", "")) == "Sculpture" and typeof(meta.get("sculpture_ops", null)) == TYPE_ARRAY:
				call_deferred("_deferred_rebuild_sculpture", bid)
		else:
			_create_block_from_entry(item)
	for b in old_blocks:
		if not kept.has(b) and is_instance_valid(b):
			b.queue_free()
	print("[PERF] _restore_blocks_reconcile: blocks=", blocks.size(), " ms=", Time.get_ticks_msec() - _perf_t0)

func _get_all_blocks_data() -> Array:
	# Собирает данные ВСЕХ блоков из живой сцены. Параметры позиции/размера/
	# поворота берутся напрямую из ноды; остальное - из метаданных (с
	# запасным чтением из самой ноды). Формат ключей - ВЕРХНИЙ регистр,
	# который понимает загрузчик (_apply_blocks_data).
	var blocks_data = []
	for b in blocks:
		if not is_instance_valid(b):
			continue
		blocks_data.append(_block_entry(b))
	return blocks_data

# Одна запись блока — для Team Create: отправляем только изменённые блоки,
# а не пересобираем весь мир на каждое движение.
func _block_entry(b) -> Dictionary:
	var b_meta: Dictionary = {}
	if block_metadata.has(b):
		b_meta = (block_metadata[b] as Dictionary).duplicate(true)
	
	# Живые параметры из ноды (всегда актуальны)
	var x = b.position.x
	var y = b.position.y
	var z = b.position.z
	var sx = b.scale.x
	var sy = b.scale.y
	var sz = b.scale.z
	var rx = b.rotation.x
	var ry = b.rotation.y
	var rz = b.rotation.z
	
	# Тип/имя/id: из меты или из ноды
	var bid = str(b_meta.get("id", b.get_meta("id", "")))
	var bname = str(b_meta.get("name", b.get_meta("name", "Brick")))
	var btype = str(b_meta.get("type", b.get_meta("name", "Cube")))
	
	# Цвет/прозрачность: из меты (всегда актуальна — ставится в
	# _apply_properties_to_block); из материала — как запасной вариант.
	# У запечённого Bricks albedo белый — читать только из меты.
	var color_str = str(b_meta.get("color", "#FFFFFF"))
	var transparency = float(b_meta.get("transparency", 0.0))
	if not b_meta.has("color") or not b_meta.has("transparency"):
		var mat = b.get_surface_override_material(0) if b is MeshInstance3D else null
		if mat == null and b.mesh and b.mesh.get_surface_count() > 0:
			mat = b.mesh.surface_get_material(0)
		if mat is StandardMaterial3D:
			color_str = mat.albedo_color.to_html(false)
			transparency = 1.0 - mat.albedo_color.a
	
	# В СНИМОК КЛАДЁМ ТОЛЬКО ДОПОЛНИТЕЛЬНЫЕ ПОЛЯ МЕТЫ.
	#
	# b_meta целиком дублировал все стандартные ключи (id/name/type/...),
	# которые и так уже есть в записи выше. На каждом действии снимок
	# мира вырастал почти вдвое, а Undo хранит десятки снимков — отсюда
	# рост памяти и постепенные зависания.
	var extra_meta: Dictionary = b_meta.duplicate(true)
	for std_key in ["id", "name", "type", "material", "color",
			"transparency", "parent_id", "x", "y", "z",
			"size_x", "size_y", "size_z", "rot_x", "rot_y", "rot_z",
			"anchored", "locked", "can_collide",
			"sculpt_negate", "sculpt_role", "sculpture_ops", "sculpture_use_single_color"]:
		extra_meta.erase(std_key)
	var entry := {
		"Id": bid,
		"Name": bname,
		"Type": btype,
		"Material": str(b_meta.get("material", "Plastic")),
		"Color": color_str,
		"Transparency": transparency,
		"ParentId": str(b_meta.get("parent_id", "")),
		"X": x,
		"Y": y,
		"Z": z,
		"SizeX": sx,
		"SizeY": sy,
		"SizeZ": sz,
		"RotX": rx,
		"RotY": ry,
		"RotZ": rz,
		"Anchored": bool(b.get_meta("anchored", b_meta.get("anchored", true))),
		"CanCollide": bool(b.get_meta("can_collide", b_meta.get("can_collide", true))),
		"Locked": bool(b.get_meta("locked", b_meta.get("locked", false))),
		"SculptNegate": bool(b_meta.get("sculpt_negate", b.get_meta("sculpt_negate", false))),
		"SculptRole": str(b_meta.get("sculpt_role", b.get_meta("sculpt_role", ""))),
		"SculptureOps": ((b_meta.get("sculpture_ops", [])) as Array).duplicate(true) if typeof(b_meta.get("sculpture_ops", null)) == TYPE_ARRAY else [],
		"SculptureUseSingleColor": bool(b_meta.get("sculpture_use_single_color", false)),
		# ПОЛНЫЙ СНИМОК МЕТАДАННЫХ.
		#
		# Каждый блок может нести доп. свойства (служебные метки,
		# пользовательские данные, поля от скриптов). Раньше снимок
		# брал только «стандартные» ключи выше, и при Ctrl+Z такие
		# свойства ТЕРЯЛИСЬ — блок возвращался, но «обеднённым».
		#
		# Здесь копируется весь словарь метаданных. При восстановлении
		# (add_block_from_metadata) он ложится в block_metadata, а
		# известные ключи ниже перекрывают его актуальными значениями
		# из ноды — поэтому позиция/размер/поворот всегда свежие.
		"_meta": extra_meta
	}
	return entry

func get_all_blocks_data() -> Array:
	return _get_all_blocks_data()

# Один блок по id — для точечной синхронизации Team Create.
func get_block_data(block_id: String) -> Dictionary:
	var b = get_block_by_id(block_id)
	return _block_entry(b) if b != null else {}

func _sculpture_selected_blocks() -> Array:
	return []

func sculpt_union_selected(selected_ids: Array) -> Dictionary:
	var ids: Array = []
	for r in selected_ids:
		var s := str(r)
		if s != "" and not ids.has(s):
			ids.append(s)
	var blocks_sel: Array = []
	for idv in ids:
		var b = get_block_by_id(str(idv))
		if b != null and is_instance_valid(b) and block_metadata.has(b):
			blocks_sel.append(b)
	if blocks_sel.size() < 2:
		return {}
	var sculptures: Array = []
	var negates: Array = []
	var solids: Array = []
	for b in blocks_sel:
		if _is_sculpture_block(b):
			sculptures.append(b)
		elif _is_negated_block(b):
			negates.append(b)
		else:
			solids.append(b)
	var ops: Array = []
	var base: MeshInstance3D = null
	var consumed: Array = []
	if not sculptures.is_empty():
		base = sculptures[0]
		var base_meta: Dictionary = block_metadata.get(base, {})
		var base_ops = base_meta.get("sculpture_ops", [])
		if typeof(base_ops) == TYPE_ARRAY:
			ops = (base_ops as Array).duplicate(true)
		for i in range(1, sculptures.size()):
			var sb = sculptures[i]
			var sm: Dictionary = block_metadata.get(sb, {})
			var sops = sm.get("sculpture_ops", [])
			if typeof(sops) == TYPE_ARRAY:
				var sb_basis: Basis = (sb.global_transform.basis as Basis).orthonormalized()
				var base_basis: Basis = (base.global_transform.basis as Basis).orthonormalized()
				var rebased: Array = _sculpture_rebase_ops(sops as Array, sb.global_position, base.global_position, sb_basis, base_basis)
				for e in rebased:
					ops.append((e as Dictionary).duplicate(true))
			consumed.append(sb)
	elif not solids.is_empty():
		base = solids[0]
		ops.append(_sculpture_operand_from_snapshot(_sculpture_snapshot_block(base), "union"))
	else:
		return {}
	for b in solids:
		if b == base:
			continue
		ops.append(_sculpture_operand_from_snapshot(_sculpture_snapshot_block(b), "union"))
		consumed.append(b)
	for b in negates:
		ops.append(_sculpture_operand_from_snapshot(_sculpture_snapshot_block(b), "subtract"))
		consumed.append(b)
	if base == null or ops.is_empty():
		return {}
	var base_meta: Dictionary = block_metadata.get(base, {})
	if str(base_meta.get("type", "")) != "Sculpture":
		base_meta = _sculpture_snapshot_block(base)
	base_meta["type"] = "Sculpture"
	if str(base_meta.get("name", "")) == "" or str(base_meta.get("name", "Block")) == "Block" or str(base_meta.get("name", "")).begins_with("Cube") or str(base_meta.get("name", "")).begins_with("Sphere") or str(base_meta.get("name", "")).begins_with("Cylinder") or str(base_meta.get("name", "")).begins_with("Wedge") or str(base_meta.get("name", "")).begins_with("Torus") or str(base_meta.get("name", "")).begins_with("SpawnBlock") or str(base_meta.get("name", "")).begins_with("SeatBlock"):
		base_meta["name"] = "Sculpture"
	base_meta["sculpture_ops"] = ops.duplicate(true)
	base_meta["sculpt_role"] = ""
	base_meta["sculpt_negate"] = false
	if not base_meta.has("sculpture_use_single_color"):
		base_meta["sculpture_use_single_color"] = false
	base_meta["name"] = "Sculpture" if str(base_meta.get("name", "")) == "" else str(base_meta.get("name", "Sculpture"))
	var bb := base.global_transform.basis.orthonormalized()
	base_meta["sculpt_origin_x"] = base.global_position.x
	base_meta["sculpt_origin_y"] = base.global_position.y
	base_meta["sculpt_origin_z"] = base.global_position.z
	base_meta["sculpt_origin_basis"] = [bb.x.x,bb.x.y,bb.x.z,bb.y.x,bb.y.y,bb.y.z,bb.z.x,bb.z.y,bb.z.z]
	base.set_meta("type", "Sculpture")
	base.set_meta("name", str(base_meta.get("name", "Sculpture")))
	base.set_meta("sculpture_ops", ops.duplicate(true))
	block_metadata[base] = base_meta
	await _rebuild_sculpture_geometry(base, base_meta)
	block_metadata[base] = base_meta
	_apply_properties_to_block(base, base_meta)
	for b in consumed:
		if b != base:
			remove_block(b)
	_sync_blocks_to_project()
	return {"id": str(base.get_meta("id", ""))}

func sculpt_negate_selected(selected_ids: Array) -> int:
	var changed := 0
	for r in selected_ids:
		var b = get_block_by_id(str(r))
		if b == null or not is_instance_valid(b) or not block_metadata.has(b):
			continue
		if _is_sculpture_block(b):
			continue
		if _is_negated_block(b):
			continue
		_set_block_negated(b, true)
		changed += 1
	return changed

func sculpt_separate_selected(selected_ids: Array) -> Dictionary:
	for r in selected_ids:
		var b = get_block_by_id(str(r))
		if b == null or not is_instance_valid(b) or not block_metadata.has(b):
			continue
		if not _is_sculpture_block(b):
			continue
		var meta: Dictionary = block_metadata[b]
		var ops = meta.get("sculpture_ops", [])
		if typeof(ops) != TYPE_ARRAY or (ops as Array).is_empty():
			continue
		var restored: Array = []
		for entry in ops:
			if typeof(entry) != TYPE_DICTIONARY:
				continue
			var e: Dictionary = entry
			var bm: Dictionary = (e.get("block", {}) as Dictionary).duplicate(true)
			if bm.is_empty():
				continue
			bm.erase("world_pos")
			bm.erase("world_basis")
			bm.erase("world_scale")
			bm["id"] = _generate_unique_id()
			bm["sculpt_negate"] = str(e.get("op", "union")) == "subtract"
			bm["sculpt_role"] = "negate" if bm["sculpt_negate"] else ""
			var nb = add_block_from_metadata(bm)
			if nb != null:
				restored.append(str(nb.get_meta("id", "")))
		var old_id := str(b.get_meta("id", ""))
		remove_block(b)
		_sync_blocks_to_project()
		return {"removed": old_id, "restored": restored}
	return {}

func set_camera(cam):
	camera = cam

func _sync_blocks_to_project():
	blocks_revision += 1
	if _bulk_sync_depth > 0:
		return
	# Обновляет блоки в ProjectManager (память) БЕЗ записи файла.
	# Запись на диск происходит только в save_project() (Ctrl+S / Save),
	# иначе каждое движение мыши перезаписывало бы файл, и «открыть проект»
	# возвращало бы текущее состояние вместо последней сохранённой версии.
	if project_manager == null:
		return
	_blocks_sync_queued = true
	if not _blocks_sync_flush_scheduled:
		_blocks_sync_flush_scheduled = true
		call_deferred("_flush_blocks_to_project")

# Отложенная синхронизация: несколько изменений за кадр склеиваются в одну
# сборку полного списка блоков.
func _flush_blocks_to_project():
	_blocks_sync_flush_scheduled = false
	if not _blocks_sync_queued:
		return
	_blocks_sync_queued = false
	if project_manager:
		project_manager.update_blocks(_sanitize_blocks_data(_get_all_blocks_data()))

func _find_project_manager():
	if parent == null or parent.get_tree() == null:
		return null
	# Надёжный поиск по классу во всём дереве
	var stack = []
	stack.append_array(parent.get_tree().root.get_children())
	while not stack.is_empty():
		var node = stack.pop_back()
		if node is ProjectManager:
			return node
		stack.append_array(node.get_children())
	return null

# ==================== ACCESSORY MANNEQUIN ====================
#
# The mannequin shows the player model (Player.mbproj) with a face so a
# custom accessory can be fitted in the editor. Its blocks are NOT added to
# blocks/block_metadata: they are never saved, exported or shown in the
# SceneExplorer. They only exist in the 3D view.

const MANNEQUIN_FACE_TEXTURE := "res://textures/happy_smiley.png"
const MANNEQUIN_FOOT_Y := 1.0

var mannequin_root: Node3D = null
var _mannequin_parts: Dictionary = {}

func is_mannequin_visible() -> bool:
	return mannequin_root != null and is_instance_valid(mannequin_root) and mannequin_root.visible

func toggle_mannequin() -> bool:
	set_mannequin_visible(not is_mannequin_visible())
	return is_mannequin_visible()

func set_mannequin_visible(on: bool) -> void:
	if on:
		_create_mannequin()
	else:
		_clear_mannequin()

func _clear_mannequin() -> void:
	if mannequin_root != null and is_instance_valid(mannequin_root):
		mannequin_root.queue_free()
	mannequin_root = null
	_mannequin_parts.clear()

func _create_mannequin() -> void:
	_clear_mannequin()
	if parent == null or not is_instance_valid(parent):
		return
	var path := "res://Player.mbproj"
	if not FileAccess.file_exists(path):
		push_warning("Mannequin: Player.mbproj not found")
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY or typeof(parsed.get("blocks", null)) != TYPE_ARRAY:
		push_warning("Mannequin: Player.mbproj has no blocks")
		return
	var root := Node3D.new()
	root.name = "Mannequin"
	var place := Vector3.ZERO
	if camera != null and is_instance_valid(camera):
		place = camera.global_position - camera.global_transform.basis.z * 6.0
		place.y = 0.0
	root.position = place
	parent.add_child(root)
	mannequin_root = root
	var head_size := Vector3(0.25, 0.25, 0.15)
	for raw in parsed.get("blocks", []):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var b: Dictionary = raw
		var data := {
			"X": float(b.get("X", 0.0)),
			"Y": float(b.get("Y", 0.0)) - MANNEQUIN_FOOT_Y,
			"Z": float(b.get("Z", 0.0)),
			"SizeX": float(b.get("SizeX", 1.0)),
			"SizeY": float(b.get("SizeY", 1.0)),
			"SizeZ": float(b.get("SizeZ", 1.0)),
			"RotX": float(b.get("RotX", 0.0)),
			"RotY": float(b.get("RotY", 0.0)),
			"RotZ": float(b.get("RotZ", 0.0)),
			"Type": str(b.get("Type", "Cube")),
			"Color": str(b.get("Color", "#FFFFFF")),
			"Material": str(b.get("Material", "Plastic")),
			"Transparency": float(b.get("Transparency", 0.0)),
			"Name": str(b.get("Name", "Part")),
			"CanCollide": false,
			"Anchored": true,
		}
		var block = WorldBuilder.build_block(root, data)
		if block == null:
			continue
		block.set_meta("mannequin", true)
		var part_name := str(b.get("Name", ""))
		_mannequin_parts[part_name] = block.position
		if part_name == "Head":
			head_size = Vector3(data["SizeX"], data["SizeY"], data["SizeZ"])
	_add_mannequin_face(head_size)
	print("Mannequin visible at ", place)

func _add_mannequin_face(head_size: Vector3) -> void:
	var head_local = _mannequin_parts.get("Head", null)
	if head_local == null or mannequin_root == null:
		return
	var img: Image = null
	var abs_path := ProjectSettings.globalize_path(MANNEQUIN_FACE_TEXTURE)
	if FileAccess.file_exists(abs_path):
		img = Image.load_from_file(abs_path)
	if img == null:
		return
	img = img.duplicate() as Image
	img.convert(Image.FORMAT_RGBA8)
	var tex := ImageTexture.create_from_image(img)
	var quad := QuadMesh.new()
	quad.size = Vector2(0.26, 0.26)
	var face := MeshInstance3D.new()
	face.name = "MannequinFace"
	face.mesh = quad
	face.position = (head_local as Vector3) + Vector3(0, 0, head_size.z * 0.5 + 0.002)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	face.material_override = mat
	mannequin_root.add_child(face)

# Attachment centre: head for hats/glasses/masks, torso for back items.
func accessory_anchor(category: String) -> Vector3:
	var base := mannequin_root.position if is_mannequin_visible() else Vector3.ZERO
	var head_default := Vector3(0.475, 2.075 - MANNEQUIN_FOOT_Y, -0.325)
	var torso_default := Vector3(0.475, 1.7 - MANNEQUIN_FOOT_Y, -0.325)
	if category == "back":
		return base + (_mannequin_parts.get("Torso", torso_default) as Vector3)
	return base + (_mannequin_parts.get("Head", head_default) as Vector3)

# Finds the entity that owns a block id (used when publishing an accessory).
func find_entity_for_block(block_id: String) -> String:
	var bid := block_id
	var guard := 0
	while bid != "" and guard < 64:
		guard += 1
		if not get_entity(bid).is_empty():
			return bid
		var b = get_block_by_id(bid)
		if b == null or not is_instance_valid(b):
			return ""
		bid = str(b.get_meta("parent_id", ""))
	return ""

# Serialises the selected model with head/torso-relative coordinates, matching
# the built-in accessories (.mbproj files shipped with the game).
func build_accessory_mbmodel(entity_id: String, category: String) -> Dictionary:
	var src := get_entity(entity_id)
	if src.is_empty():
		return {}
	var serialized := _serialize_entity(src)
	var anchor := accessory_anchor(category)
	var out_blocks: Array = []
	_collect_accessory_blocks(serialized, anchor, out_blocks)
	if out_blocks.is_empty():
		return {}
	return {
		"format": "mbmodel",
		"version": 1,
		"entity": {
			"Id": "accessory",
			"Type": "Model",
			"Name": str(src.get("Name", "Accessory")),
			"ParentId": "",
			"blocks": out_blocks,
			"nested": [],
			"scripts": [],
		},
	}

func _collect_accessory_blocks(data: Dictionary, anchor: Vector3, out: Array) -> void:
	for raw in data.get("blocks", []):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var b: Dictionary = raw
		var meta = b.get("_meta", null)
		if typeof(meta) == TYPE_DICTIONARY and bool((meta as Dictionary).get("reference", false)):
			continue
		if bool(b.get("Reference", b.get("reference", false))):
			continue
		var size := Vector3(
			float(b.get("size_x", 1.0)), float(b.get("size_y", 1.0)), float(b.get("size_z", 1.0)))
		if size.x <= 0.0001 or size.y <= 0.0001 or size.z <= 0.0001:
			continue
		out.append({
			"x": float(b.get("x", 0.0)) - anchor.x,
			"y": float(b.get("y", 0.0)) - anchor.y,
			"z": float(b.get("z", 0.0)) - anchor.z,
			"size_x": size.x,
			"size_y": size.y,
			"size_z": size.z,
			"rot_x": float(b.get("rot_x", 0.0)),
			"rot_y": float(b.get("rot_y", 0.0)),
			"rot_z": float(b.get("rot_z", 0.0)),
			"color": str(b.get("color", "#FFFFFF")),
			"transparency": float(b.get("transparency", 0.0)),
			"material": str(b.get("material", "Plastic")),
			"type": str(b.get("type", "Cube")),
		})
	for nested in data.get("nested", []):
		if typeof(nested) == TYPE_DICTIONARY:
			_collect_accessory_blocks(nested, anchor, out)
