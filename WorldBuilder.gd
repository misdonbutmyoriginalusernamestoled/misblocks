extends Object
class_name WorldBuilder

# Форма SpawnBlock: тонкая площадка появления с рисунком сверху.
const BlockPhysics = preload("res://BlockPhysics.gd")
const SpawnBlock = preload("res://SpawnBlock.gd")
# Форма SeatBlock: сиденье, на которое садится игрок.
const SeatBlock = preload("res://SeatBlock.gd")
# Геометрия блоков — единый источник для редактора и игры.
const BlockShapes = preload("res://BlockShapes.gd")

# ==================== WorldBuilder.gd ====================
# Общая утилита построения 3D-блоков из данных (JSON/snapshot).
# Используется И редактором, И игровым режимом (Game.tscn), чтобы мир
# выглядел одинаково в обоих режимах.
#
# Формат записи (как пишет GameMain._get_all_blocks_data):
#   Id, Name, Type, Color, Transparency,
#   X, Y, Z, SizeX, SizeY, SizeZ, RotX, RotY, RotZ
# Загрузчик принимает и нижний регистр (x/y/z/size_x/...) для совместимости.

# Данные мира, переданные из редактора при нажатии Play
static var pending_world_blocks: Array = []

# ==================== КЭШ ЗАПЕЧЁННЫХ СКУЛЬПТУР ====================
#
# Запекание CSG-скульптуры — самая дорогая операция загрузки мира: одна
# скульптура из 48 кусков держит кадр сотни миллисекунд (CSG строит дерево
# в главном потоке). Результат полностью определяется операциями, режимом
# цвета и положением скульптуры, поэтому его можно один раз сохранить на
# диск и переиспользовать при следующих запусках редактора и клиента.
#
# Версию поднимать, если меняется логика материалов/геометрии скульптур:
# старые файлы тогда просто перестают находиться.
const SCULPT_CACHE_VERSION := 2
static var _sculpture_mesh_cache: Dictionary = {}

static func sculpture_cache_path(ops: Array, use_single: bool, center: Vector3) -> String:
	var payload := JSON.stringify(ops) + "|" + ("1" if use_single else "0") + "|"
	payload += "%.4f,%.4f,%.4f" % [center.x, center.y, center.z]
	return "user://sculpt_cache/v%d_%s.res" % [SCULPT_CACHE_VERSION, payload.sha256_text()]

static func load_cached_sculpture(path: String) -> ArrayMesh:
	if _sculpture_mesh_cache.has(path):
		var hit = _sculpture_mesh_cache[path]
		return hit if hit is ArrayMesh else null
	if not FileAccess.file_exists(path):
		return null
	var res = ResourceLoader.load(path, "ArrayMesh", ResourceLoader.CACHE_MODE_IGNORE)
	if res is ArrayMesh and (res as ArrayMesh).get_surface_count() > 0:
		_sculpture_mesh_cache[path] = res
		return res
	return null

static func save_cached_sculpture(path: String, mesh: ArrayMesh) -> void:
	if mesh == null or mesh.get_surface_count() == 0:
		return
	_sculpture_mesh_cache[path] = mesh
	var dir_path := path.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir_path):
		DirAccess.make_dir_recursive_absolute(dir_path)
	ResourceSaver.save(mesh, path)
	_prune_sculpture_cache(dir_path)

# Кэш не должен расти бесконечно: при редактировании скульптуры каждая
# версия даёт новый ключ. Держим не больше ~160 файлов, удаляя самые старые.
static func _prune_sculpture_cache(dir_path: String) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	var files: Array = []
	dir.list_dir_begin()
	var fname := dir.get_next()
	while fname != "":
		if not dir.current_is_dir() and fname.begins_with("v%d_" % SCULPT_CACHE_VERSION) and fname.ends_with(".res"):
			files.append(fname)
		fname = dir.get_next()
	dir.list_dir_end()
	if files.size() <= 160:
		return
	files.sort_custom(func(a, b):
		return FileAccess.get_modified_time(dir_path.path_join(a)) < FileAccess.get_modified_time(dir_path.path_join(b)))
	var remove_count := files.size() - 120
	for i in range(remove_count):
		DirAccess.remove_absolute(dir_path.path_join(files[i]))

# СНИМОК РЕДАКТОРА НА МОМЕНТ ЗАПУСКА ПЛЕЙТЕСТА.
#
# Возврат из Play не должен забирать ЖИВОЙ мир игры: за время теста блоки
# падают, Anchor снимается, позиции меняются. Редактору нужно ровно то
# состояние, которое было до нажатия Play. Снимок делается в
# EditorUIBuilder.play_game() и используется в GameRoot.back_to_editor().
static var pending_editor_snapshot: Dictionary = {}

# Скрипты MisLua, переданные из редактора при нажатии Play
static var pending_world_scripts: Array = []

# Сущности (Model/Group/Light), переданные из редактора при нажатии Play
static var pending_world_entities: Array = []

# Освещение из раздела Lighting проекта (время суток и т.п.). Передаётся
# в плейтест, иначе игра всегда стартовала с дефолтным временем.
static var pending_world_lighting: Dictionary = {}

# Путь к проекту (.mbproj) при переходе из редактора: нужен игровому режиму,
# чтобы находить звуковые файлы рядом с проектом (папка sounds/).
static var pending_project_path: String = ""

# Путь к стартовому миру (платформа в любом пустом мире)
const DEFAULT_WORLD_PATH := "res://default_world.json"

# Читает блоки из JSON-файла (формат проекта: {"blocks": [...]}).
static func read_blocks_from_json(path: String) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var file = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return []
	var parsed = JSON.parse_string(file.get_as_text())
	if typeof(parsed) == TYPE_DICTIONARY and parsed.has("blocks"):
		var blocks = parsed["blocks"]
		if typeof(blocks) == TYPE_ARRAY:
			return blocks
	return []

# Читает скрипты из JSON-файла (формат проекта: {"scripts": [...]}).
static func read_scripts_from_json(path: String) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var file = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return []
	var parsed = JSON.parse_string(file.get_as_text())
	if typeof(parsed) == TYPE_DICTIONARY and parsed.has("scripts"):
		var scripts = parsed["scripts"]
		if typeof(scripts) == TYPE_ARRAY:
			return scripts
	return []

# Строит все блоки из массива словарей. parent - Node3D, куда добавляются блоки.
# Возвращает массив созданных MeshInstance3D.
static func build_world_from_data(parent: Node3D, blocks_data: Array) -> Array:
	var _perf_t0 := Time.get_ticks_msec()
	var created = []
	for item in blocks_data:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var block = build_block(parent, item)
		if block != null:
			created.append(block)
	var sculpture_blocks: Array = []
	for b in created:
		if b != null and is_instance_valid(b) and str(b.get_meta("type", "")) == "Sculpture":
			sculpture_blocks.append(b)
	_rebuild_sculptures_serial(sculpture_blocks)
	print("[PERF] WorldBuilder.build_world_from_data: blocks=", created.size(), " ms=", Time.get_ticks_msec() - _perf_t0)
	return created

# One sculpture per frame. Baking all of them in the same frame produced a
# noticeable freeze at the start of a world with many CSG sculptures.
static func _rebuild_sculptures_serial(blocks: Array) -> void:
	for b in blocks:
		if b == null or not is_instance_valid(b):
			continue
		await b.get_tree().process_frame
		await _rebuild_sculpture_runtime(b)

# Создаёт ОДИН блок из словаря данных.
static func build_block(parent: Node3D, data: Dictionary) -> MeshInstance3D:
	var shape = str(data.get("Type", data.get("type", "Cube")))
	var mat_name := str(data.get("Material", data.get("material", "Plastic")))
	var mesh = BlockShapes.create_mesh(shape)
	if mesh == null:
		return null
	
	var block = MeshInstance3D.new()
	block.mesh = mesh
	
	var pos = Vector3(
		float(data.get("X", data.get("x", 0.0))),
		float(data.get("Y", data.get("y", 0.0))),
		float(data.get("Z", data.get("z", 0.0)))
	)
	var size = Vector3(
		maxf(float(data.get("SizeX", data.get("size_x", 1.0))), 0.001),
		maxf(float(data.get("SizeY", data.get("size_y", 1.0))), 0.001),
		maxf(float(data.get("SizeZ", data.get("size_z", 1.0))), 0.001)
	)
	var rot = Vector3(
		float(data.get("RotX", data.get("rot_x", 0.0))),
		float(data.get("RotY", data.get("rot_y", 0.0))),
		float(data.get("RotZ", data.get("rot_z", 0.0)))
	)
	
	block.position = pos
	block.scale = size
	block.rotation = rot

	# Distance LOD: tiny decorations are culled much earlier than big builds.
	# This keeps phones from drawing thousands of tiny cubes in the distance.
	var span := maxf(size.x, maxf(size.y, size.z))
	if span <= 0.4:
		block.visibility_range_end = 45.0
	elif span <= 1.0:
		block.visibility_range_end = 75.0
	elif span <= 2.5:
		block.visibility_range_end = 120.0
	elif span <= 6.0:
		block.visibility_range_end = 200.0

	# МИГРАЦИЯ СТАРЫХ ПРОЕКТОВ.
	#
	# Раньше у SpawnBlock и SeatBlock тонкость была в МЕШЕ, а SizeY = 1.0.
	# Теперь меш единичный, и толщину задаёт масштаб. Старый файл с
	# SizeY = 1.0 превратил бы площадку в обычный куб — подставляем
	# правильную толщину.
	if shape == "SpawnBlock" and absf(size.y - 1.0) < 0.001:
		size.y = SpawnBlock.THICKNESS
		block.scale = size
	elif shape == "SeatBlock" and absf(size.y - 1.0) < 0.001:
		size.y = SeatBlock.SEAT_THICKNESS
		block.scale = size
	
	# Материал: цвет + прозрачность + корректный culling
	apply_material(block, str(data.get("Color", data.get("color", "#FFFFFF"))),
			float(data.get("Transparency", data.get("transparency", 0.0))), shape, mat_name)
	
	# Коллайдер (StaticBody3D на слое 1 - как в редакторе)
	add_collider(block, shape, bool(data.get("CanCollide", data.get("can_collide", true))))
	
	# Мета для удобства (id/имя/материал)
	var bid = str(data.get("Id", data.get("id", "")))
	if bid != "":
		block.set_meta("id", bid)
	block.set_meta("name", str(data.get("Name", data.get("name", shape))))
	block.set_meta("material", mat_name)
	# Тип блока: по нему ищется SpawnBlock при выборе точки появления игрока.
	block.set_meta("type", shape)
	# РОДИТЕЛЬ (модель/другой блок). Без этой меты связь терялась при
	# возврате из плейтеста: collect_blocks_from_nodes читает parent_id,
	# а build_block его не выставлял — модели в редакторе оставались
	# пустыми, хотя их дети существовали и были видны.
	block.set_meta("parent_id", str(data.get("ParentId", data.get("parent_id", ""))))
	# Anchor / Lock flags travel with the block. Old projects have no key,
	# so the default is anchored (no physics) — exactly the new-build rule.
	var anchored := bool(data.get("Anchored", data.get("anchored", true)))
	var locked := bool(data.get("Locked", data.get("locked", false)))
	var can_collide := bool(data.get("CanCollide", data.get("can_collide", true)))
	block.set_meta("anchored", anchored)
	block.set_meta("locked", locked)
	# CanCollide=false: блок виден и его можно выделять, но он не участвует
	# в столкновениях. В игровом мире коллайдер выключен полностью.
	block.set_meta("can_collide", can_collide)
	block.set_meta("sculpt_negate", bool(data.get("SculptNegate", data.get("sculpt_negate", false))))
	block.set_meta("sculpt_role", str(data.get("SculptRole", data.get("sculpt_role", ""))))
	var sops = data.get("SculptureOps", data.get("sculpture_ops", []))
	if typeof(sops) == TYPE_ARRAY:
		block.set_meta("sculpture_ops", (sops as Array).duplicate(true))
	var has_sep = data.has("SculptureSeparatedColors") or data.has("sculpture_separated_colors")
	var use_single = bool(data.get("SculptureUseSingleColor", data.get("sculpture_use_single_color", (not bool(data.get("SculptureSeparatedColors", data.get("sculpture_separated_colors", false)))) if has_sep else false)))
	block.set_meta("sculpture_use_single_color", use_single)
	# Only game worlds own a live physics body; the editor keeps flags only.
	block.set_meta("runtime_physics", true)

	# SPAWNBLOCK: рисунок человечка на верхней грани (игровой режим).
	if shape == "SpawnBlock":
		SpawnBlock.attach_decal(block)
	if bool(block.get_meta("sculpt_negate", false)) and shape != "Sculpture":
		var nmat := StandardMaterial3D.new()
		nmat.albedo_color = Color(0.9, 0.2, 0.2, 0.45)
		nmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		nmat.cull_mode = BaseMaterial3D.CULL_DISABLED
		block.set_surface_override_material(0, nmat)

	parent.add_child(block)
	# Unfrozen blocks become real rigid bodies in the running game.
	if not anchored:
		BlockPhysics.set_anchored(block, false)
	return block

static func apply_material(block: MeshInstance3D, color_str: String, transparency: float, shape: String, material_name: String = "Plastic"):
	var mat = StandardMaterial3D.new()
	mat.albedo_color = Color(color_str) if color_str != "" else Color.WHITE
	var alpha = clampf(1.0 - transparency, 0.0, 1.0)
	if alpha < 1.0:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color.a = alpha
	else:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
		mat.albedo_color.a = 1.0
	# ОТСЕЧЕНИЕ ЗАДНИХ ГРАНЕЙ — обычное, как у куба.
	#
	# CULL_DISABLED для Wedge давал инверсию освещения: задние грани
	# рисовались с обратной нормалью, и сторона, обращённая к свету,
	# выглядела затемнённой. Меш клина замкнут — дыр не будет.
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	# Материал поверхности (Plastic/Concrete/Metal/...) поверх цвета блока.
	# Bricks: CPU-bake — цвет кирпича и нейтральный раствор в одной текстуре,
	# материал остаётся StandardMaterial3D (белый albedo).
	var mat_out: Material = Materials.apply(mat, material_name, block.scale)
	# Цвет/прозрачность в мету: у запечённого Bricks albedo белый, поэтому
	# block_to_data при возврате из игры читает их именно отсюда.
	block.set_meta("color", color_str)
	block.set_meta("transparency", transparency)
	block.set_surface_override_material(0, mat_out)

static func add_collider(block: MeshInstance3D, shape_name: String = "Cube", can_collide: bool = true):
	var body = StaticBody3D.new()
	body.name = "BlockBody"
	body.input_ray_pickable = true
	body.collision_layer = 1 if can_collide else 0
	body.collision_mask = 1 if can_collide else 0
	var shape = CollisionShape3D.new()
	# Коллизия строится там же, где меши: точная по форме (Sphere/Cylinder/
	# Wedge/Torus), единичного размера — масштаб даёт block.scale.
	shape.shape = BlockShapes.create_collision_shape(shape_name)
	shape.position = Vector3.ZERO
	body.add_child(shape)
	block.add_child(body)

static func _sculpture_rebuild_sculpture_runtime(block: MeshInstance3D) -> void:
	_rebuild_sculpture_runtime(block)

static func _rebuild_sculpture_runtime(block: MeshInstance3D) -> void:
	var ops_v = block.get_meta("sculpture_ops", [])
	if typeof(ops_v) != TYPE_ARRAY or (ops_v as Array).is_empty():
		return
	var ops: Array = ops_v
	var use_single: bool = bool(block.get_meta("sculpture_use_single_color", false))
	var origin := block.global_position
	var scene := block.get_tree().current_scene if block.get_tree() != null else null
	if scene == null:
		return

	var cache_path := sculpture_cache_path(ops, use_single, origin)
	var cached := load_cached_sculpture(cache_path)
	if cached != null:
		block.mesh = cached
		block.scale = Vector3.ONE
		block.rotation = Vector3.ZERO
		if use_single:
			for i in range(cached.get_surface_count()):
				block.set_surface_override_material(i, null)
			_apply_runtime_sculpture_material(block)
		else:
			for i in range(cached.get_surface_count()):
				block.set_surface_override_material(i, cached.surface_get_material(i))
		_refresh_runtime_collision(block)
		return

	var root := _build_runtime_sculpture_csg(ops, not use_single)
	root.visible = false
	scene.add_child(root)
	await scene.get_tree().process_frame
	# CSG перестраивает дерево не всегда за один кадр: при большой скульптуре
	# один кадр давал «рваные» шевроны на union-поверхностях. Ждём ещё кадр,
	# чтобы bake брал полностью готовую геометрию.
	await scene.get_tree().process_frame
	var final_baked: ArrayMesh = root.bake_static_mesh()
	root.queue_free()
	if final_baked == null or final_baked.get_surface_count() == 0:
		return

	# ОДИН МАТЕРИАЛ НА ВСЕ КУСКИ — БЕЗ CSG-ПЕРЕСЕЧЕНИЙ.
	#
	# В игровом клиенте каждый union-операнд раньше пересекался с общим
	# мешем в отдельном CSGCombiner3D с ожиданием кадра: 48 кусков =
	# 48 кадров на скульптуру, а на старте мира их 14. Игрок видел
	# многосекундную заморозку при загрузке. Если материал у всех кусков
	# одинаковый, достаточно назначить его общему запечённому мешу.
	var shared_entry: Dictionary = {}
	var shared_sig := ""
	var uniform_material := true
	for entry in ops:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var ue: Dictionary = entry
		if str(ue.get("op", "union")) == "subtract":
			continue
		var sig := _runtime_sculpture_material_signature(ue)
		if shared_sig == "":
			shared_sig = sig
			shared_entry = ue
		elif sig != shared_sig:
			uniform_material = false
			break
	if uniform_material and shared_sig != "":
		var local := ArrayMesh.new()
		for si in range(final_baked.get_surface_count()):
			var arrays := final_baked.surface_get_arrays(si)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for i in verts.size():
				verts[i] = verts[i] - origin
			arrays[Mesh.ARRAY_VERTEX] = verts
			local.add_surface_from_arrays(final_baked.surface_get_primitive_type(si), arrays)
		var shared_mat := _runtime_sculpture_op_material(shared_entry)
		for i in range(local.get_surface_count()):
			local.surface_set_material(i, shared_mat)
		save_cached_sculpture(cache_path, local)
		block.mesh = local
		block.scale = Vector3.ONE
		block.rotation = Vector3.ZERO
		for i in range(local.get_surface_count()):
			block.set_surface_override_material(i, local.surface_get_material(i))
		_refresh_runtime_collision(block)
		return

	if use_single:
		var local := ArrayMesh.new()
		for si in range(final_baked.get_surface_count()):
			var arrays := final_baked.surface_get_arrays(si)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for i in verts.size():
				verts[i] = verts[i] - origin
			arrays[Mesh.ARRAY_VERTEX] = verts
			local.add_surface_from_arrays(final_baked.surface_get_primitive_type(si), arrays)
		save_cached_sculpture(cache_path, local)
		block.mesh = local
		block.scale = Vector3.ONE
		block.rotation = Vector3.ZERO
		for i in range(local.get_surface_count()):
			block.set_surface_override_material(i, null)
		_apply_runtime_sculpture_material(block)
		_refresh_runtime_collision(block)
		return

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
		var piece := _runtime_csg_shape(str(bm.get("type", "Cube")))
		comb.add_child(piece)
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
		scene.add_child(comb)
		await scene.get_tree().process_frame
		await scene.get_tree().process_frame
		var part_mesh: ArrayMesh = comb.bake_static_mesh()
		comb.queue_free()
		if part_mesh == null or part_mesh.get_surface_count() == 0:
			continue
		var mat2 := _runtime_sculpture_op_material(e)
		for si in range(part_mesh.get_surface_count()):
			var arrays := part_mesh.surface_get_arrays(si)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for i in verts.size():
				verts[i] = verts[i] - origin
			arrays[Mesh.ARRAY_VERTEX] = verts
			out.add_surface_from_arrays(part_mesh.surface_get_primitive_type(si), arrays)
			var idx := out.get_surface_count() - 1
			out.surface_set_material(idx, mat2)
	if out.get_surface_count() == 0:
		return
	save_cached_sculpture(cache_path, out)
	block.mesh = out
	block.scale = Vector3.ONE
	block.rotation = Vector3.ZERO
	for i in range(out.get_surface_count()):
		block.set_surface_override_material(i, out.surface_get_material(i))
	_refresh_runtime_collision(block)

static func _runtime_csg_shape(shape_name: String) -> CSGShape3D:
	var csg: CSGShape3D = CSGBox3D.new()
	match shape_name:
		"Sphere":
			csg = CSGSphere3D.new()
			(csg as CSGSphere3D).radius = 0.5
			(csg as CSGSphere3D).radial_segments = 24
			(csg as CSGSphere3D).rings = 12
		"Cylinder":
			csg = CSGCylinder3D.new()
			(csg as CSGCylinder3D).radius = 0.5
			(csg as CSGCylinder3D).height = 1.0
			(csg as CSGCylinder3D).sides = 24
		"Wedge":
			csg = CSGPolygon3D.new()
			var p := csg as CSGPolygon3D
			p.polygon = PackedVector2Array([Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5)])
			p.depth = 1.0
			p.position = Vector3(0, 0, 0.5)
		"Torus":
			csg = CSGTorus3D.new()
			var t := csg as CSGTorus3D
			t.inner_radius = 0.35
			t.outer_radius = 0.55
			t.sides = 24
			t.ring_sides = 16
		_:
			var box := CSGBox3D.new()
			box.size = Vector3.ONE
			csg = box
	return csg

static func _build_runtime_sculpture_csg(ops: Array, with_materials: bool) -> CSGCombiner3D:
	var root := CSGCombiner3D.new()
	root.operation = CSGShape3D.OPERATION_UNION
	for entry in ops:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var e: Dictionary = entry
		var b: Dictionary = e.get("block", {})
		if b.is_empty():
			continue
		var csg := _runtime_csg_shape(str(b.get("type", "Cube")))
		root.add_child(csg)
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
		if with_materials and op != "subtract":
			csg.material = _runtime_sculpture_op_material(e)
	return root

static func _runtime_sculpture_material_signature(op: Dictionary) -> String:
	var bm: Dictionary = op.get("block", {}) as Dictionary
	var sc = bm.get("world_scale", {})
	var sx := float(sc.get("x", bm.get("size_x", 1.0))) if typeof(sc) == TYPE_DICTIONARY else float(bm.get("size_x", 1.0))
	var sy := float(sc.get("y", bm.get("size_y", 1.0))) if typeof(sc) == TYPE_DICTIONARY else float(bm.get("size_y", 1.0))
	var sz := float(sc.get("z", bm.get("size_z", 1.0))) if typeof(sc) == TYPE_DICTIONARY else float(bm.get("size_z", 1.0))
	return "%s|%s|%.4f|%.3f,%.3f,%.3f" % [
		str(bm.get("material", "Plastic")),
		str(bm.get("color", "#FFFFFF")),
		float(bm.get("transparency", 0.0)),
		sx, sy, sz
	]

static func _runtime_sculpture_op_material(op: Dictionary) -> Material:
	var bm: Dictionary = op.get("block", {}) as Dictionary
	var color := Color(str(bm.get("color", "#FFFFFF")))
	var alpha := 1.0 - float(bm.get("transparency", 0.0))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(color.r, color.g, color.b, clampf(alpha, 0.0, 1.0))
	if alpha < 1.0:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	var sc := Vector3(float(bm.get("world_scale", {}).get("x", bm.get("size_x", 1.0))), float(bm.get("world_scale", {}).get("y", bm.get("size_y", 1.0))), float(bm.get("world_scale", {}).get("z", bm.get("size_z", 1.0))))
	return Materials.apply(mat, str(bm.get("material", "Plastic")), sc)

static func _apply_runtime_sculpture_material(block: MeshInstance3D) -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(str(block.get_meta("color", "#FFFFFF")))
	var alpha := 1.0 - float(block.get_meta("transparency", 0.0))
	if alpha < 1.0:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color.a = alpha
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	var out: Material = Materials.apply(mat, str(block.get_meta("material", "Plastic")), Vector3.ONE)
	if block.mesh != null:
		for i in range(block.mesh.get_surface_count()):
			block.set_surface_override_material(i, out)
	else:
		block.set_surface_override_material(0, out)

static func _refresh_runtime_collision(block: MeshInstance3D) -> void:
	for child in block.get_children():
		if child is StaticBody3D:
			for sc in child.get_children():
				if sc is CollisionShape3D and block.mesh != null and block.mesh.get_surface_count() > 0:
					var shape = block.mesh.create_trimesh_shape()
					if shape != null:
						(sc as CollisionShape3D).shape = shape
						sc.position = Vector3.ZERO
						sc.scale = Vector3.ONE

# Собирает ВСЕ блоки-дети (MeshInstance3D) в данные формата редактора
# (верхний регистр ключей). Используется при возврате из игры в редактор.
static func collect_blocks_from_nodes(parent: Node3D) -> Array:
	var out = []
	for child in parent.get_children():
		if child is MeshInstance3D:
			out.append(block_to_data(child))
	return out

static func block_to_data(block: MeshInstance3D) -> Dictionary:
	# Тип берём из меты, если он там есть: у SpawnBlock меш — обычный BoxMesh,
	# и по типу меша он распознался бы как Cube. Остальные формы меты не
	# имеют и определяются по классу меша, как раньше.
	var shape_name = str(block.get_meta("type", ""))
	if shape_name == "":
		shape_name = "Cube"
		if block.mesh is SphereMesh:
			shape_name = "Sphere"
		elif block.mesh is CylinderMesh:
			shape_name = "Cylinder"
		elif block.mesh is PrismMesh:
			shape_name = "Wedge"
		elif block.mesh is CapsuleMesh:
			shape_name = "Capsule"
		elif block.mesh is TorusMesh:
			shape_name = "Torus"
	var color_str = "#FFFFFF"
	var transparency = 0.0
	var mat = block.get_surface_override_material(0)
	if mat == null and block.mesh and block.mesh.get_surface_count() > 0:
		mat = block.mesh.surface_get_material(0)
	if mat is StandardMaterial3D:
		var sm := mat as StandardMaterial3D
		# У запечённого Bricks albedo белый (цвет в текстуре) — берём из меты
		var baked := str(block.get_meta("material", "")) == "Bricks"
		if baked and not ResourceLoader.exists("res://textures/bricks_mortar.png"):
			baked = false
		if baked and block.has_meta("color"):
			color_str = str(block.get_meta("color"))
			transparency = clampf(float(block.get_meta("transparency", 0.0)), 0.0, 1.0)
		else:
			color_str = sm.albedo_color.to_html(false)
			transparency = clampf(1.0 - sm.albedo_color.a, 0.0, 1.0)
	return {
		"Id": str(block.get_meta("id", "")),
		"Name": str(block.get_meta("name", shape_name)),
		"Type": shape_name,
		"Material": str(block.get_meta("material", "Plastic")),
		"Color": color_str,
		"Transparency": transparency,
		"X": block.position.x,
		"Y": block.position.y,
		"Z": block.position.z,
		"SizeX": block.scale.x,
		"SizeY": block.scale.y,
		"SizeZ": block.scale.z,
		"RotX": block.rotation.x,
		"RotY": block.rotation.y,
		"RotZ": block.rotation.z,
		"Anchored": bool(block.get_meta("anchored", true)),
		"CanCollide": bool(block.get_meta("can_collide", true)),
		"Locked": bool(block.get_meta("locked", false)),
		"SculptNegate": bool(block.get_meta("sculpt_negate", false)),
		"SculptRole": str(block.get_meta("sculpt_role", "")),
		"SculptureOps": (block.get_meta("sculpture_ops", []) as Array).duplicate(true) if typeof(block.get_meta("sculpture_ops", null)) == TYPE_ARRAY else [],
		"SculptureUseSingleColor": bool(block.get_meta("sculpture_use_single_color", false)),
		# ParentId ОБЯЗАТЕЛЕН: без него после возврата из Play блоки
		# теряли родителя. Модели в редакторе оставались пустыми — их
		# дети существовали, но ни к чему не были привязаны.
		"ParentId": str(block.get_meta("parent_id", ""))
	}

# Очищает все блоки-дети (MeshInstance3D с meta "id") у родителя
static func clear_world(parent: Node3D):
	var to_free = []
	for child in parent.get_children():
		if child is MeshInstance3D and child.has_meta("id"):
			to_free.append(child)
	for node in to_free:
		node.queue_free()
