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
		
		# Поддержка обоих форматов ключей: верхний регистр (Roblox-style,
		# пишется сохранением) и нижний (старые/внешние файлы).
		var pos = Vector3(
			float(item.get("X", item.get("x", 0))),
			float(item.get("Y", item.get("y", 0))),
			float(item.get("Z", item.get("z", 0)))
		)
		var shape_type = str(item.get("Type", item.get("type", "Cube")))
		var block = _create_block_mesh(pos, shape_type)
		
		var block_id = str(item.get("Id", item.get("id", "")))
		if block_id != "":
			block.set_meta("id", block_id)
		block.set_meta("name", str(item.get("Name", item.get("name", "Brick"))))
		
		var metadata = {
			"id": block_id,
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
			"name": str(item.get("Name", item.get("name", "Brick")))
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
		block_metadata[block] = metadata
		_apply_properties_to_block(block, metadata)
		blocks.append(block)

func _create_block_mesh(pos, shape_name: String = "Cube"):
	var block = MeshInstance3D.new()
	var mesh = _create_shape_mesh(shape_name)
	block.mesh = mesh
	block.position = pos
	
	var body = StaticBody3D.new()
	body.name = "BlockBody"
	body.input_ray_pickable = true
	body.collision_layer = 1
	body.collision_mask = 1
	
	var shape = CollisionShape3D.new()
	shape.shape = _create_collision_shape(shape_name, mesh)
	shape.position = Vector3.ZERO
	body.add_child(shape)
	block.add_child(body)
	
	parent.add_child(block)
	return block

var _id_counter = 0
func _generate_unique_id() -> String:
	_id_counter += 1
	return str(Time.get_ticks_usec()) + "_" + str(_id_counter)

# Буфер «скопированной модели» (Ctrl+C / Ctrl+V): сериализованное поддерево
var entity_clipboard: Dictionary = {}
# Смещение «гусенички» при повторных вставках модели, чтобы копии не накладывались
var _entity_paste_offset := 1

func _create_shape_mesh(shape_name: String) -> Mesh:
	match shape_name:
		"Sphere":
			var m = SphereMesh.new()
			m.radius = 0.5
			m.height = 1.0
			return m
		"Cylinder":
			var m = CylinderMesh.new()
			m.top_radius = 0.5
			m.bottom_radius = 0.5
			m.height = 1.0
			return m
		"Wedge":
			return _make_wedge_mesh()
		"Capsule":
			var m = CapsuleMesh.new()
			# Классическая капсула ~1x1: цилиндр высотой 0.5 + две полусферы 0.25
			m.radius = 0.25
			m.height = 0.5
			return m
		"Torus":
			var m = TorusMesh.new()
			# Больше сегментов - гладкое кольцо без «рваного» шва.
			# Внутренний/внешний радиус подобраны так, чтобы диаметр был ~1.
			m.rings = 64
			m.ring_segments = 32
			m.inner_radius = 0.35
			m.outer_radius = 0.55
			return m
		"SpawnBlock":
			# ЕДИНИЧНЫЙ БОКС: толщина задаётся МАСШТАБОМ, а не мешем.
			#
			# Раньше меш был сплюснутым (0.1 по высоте), а scale оставался
			# 1.0. Из-за этого ЛЮБАЯ логика, которая считает «масштаб =
			# метры», работала неверно: ресайз полз в 10 раз медленнее,
			# ручки улетали в стратосферу, позиция при растяжении
			# считалась от неверной полувысоты.
			#
			# Теперь как у куба: меш 1x1x1, а реальная толщина живёт в
			# block.scale.y (см. HALF_HEIGHT_* ниже и add_block).
			return BoxMesh.new()
		"SeatBlock":
			# ЕДИНИЧНЫЙ БОКС по той же причине, что и SpawnBlock:
			# толщина сиденья задаётся масштабом, а не формой меша.
			return BoxMesh.new()
		_:
			var m = BoxMesh.new()
			m.size = Vector3(1, 1, 1)
			return m

# Создаёт коллизию точно по форме блока (вместо «квадратного» бокса для всех):
# Cube -> Box, Sphere -> Sphere, Cylinder -> Cylinder,
# Wedge -> выпуклая оболочка вершин PrismMesh,
# Torus -> тримеш низкополигонального тора (у выпуклой оболочки дырка кольца
# залилась бы диском). Форма всегда единичного размера — масштаб даёт block.scale.
func _create_collision_shape(shape_name: String, mesh: Mesh = null) -> Shape3D:
	match shape_name:
		"Sphere":
			var s = SphereShape3D.new()
			s.radius = 0.5
			return s
		"Cylinder":
			var s = CylinderShape3D.new()
			s.radius = 0.5
			s.height = 1.0
			return s
		"Wedge":
			if mesh != null:
				var convex = mesh.create_convex_shape()
				if convex != null:
					return convex
		"Torus":
			var tm = TorusMesh.new()
			tm.rings = 24
			tm.ring_segments = 12
			tm.inner_radius = 0.35
			tm.outer_radius = 0.55
			var tri = tm.create_trimesh_shape()
			if tri != null:
				return tri
		"SpawnBlock":
			# Единичная коробка: толщина приходит от block.scale.y.
			# Коллайдер масштабируется вместе с блоком, поэтому тонкость
			# задаётся масштабом, а не размером шейпа.
			var spawn_box = BoxShape3D.new()
			spawn_box.size = Vector3.ONE
			return spawn_box
		"SeatBlock":
			# Единичная коробка по той же причине: толщина из масштаба.
			var seat_box = BoxShape3D.new()
			seat_box.size = Vector3.ONE
			return seat_box
		_:
			pass
	# Fallback (Cube, Capsule и неизвестные формы): единичный бокс
	var box = BoxShape3D.new()
	box.size = Vector3.ONE
	return box

# ==================== WEDGE ====================
# Клин строится вручную, ЗАМКНУТЫМ (5 граней).
#
# У PrismMesh нет нижнего основания, поэтому блок просвечивал — приходилось
# ставить CULL_DISABLED, а он ломал тени.
#
# ОБХОД ВЕРШИН ПРОВЕРЯЕТСЯ АВТОМАТИЧЕСКИ. Ручной подбор дважды дал неверный
# результат, поэтому здесь нормаль каждого треугольника СРАВНИВАЕТСЯ с
# направлением от центра фигуры: если нормаль смотрит внутрь, порядок вершин
# треугольника меняется на обратный. Такой меш корректен независимо от
# принятого в движке направления обхода.
func _make_wedge_mesh() -> ArrayMesh:
	var h := 0.5
	var v0 := Vector3(-h, -h, -h)   # низ перед лево
	var v1 := Vector3( h, -h, -h)   # низ перед право
	var v2 := Vector3( h, -h,  h)   # низ зад  право
	var v3 := Vector3(-h, -h,  h)   # низ зад  лево
	var v4 := Vector3(-h,  h,  h)   # верх зад лево
	var v5 := Vector3( h,  h,  h)   # верх зад право

	# Каждая грань — два треугольника. Порядок вершин здесь произвольный:
	# он будет проверен и при необходимости исправлен ниже.
	var tris := [
		# нижнее основание
		[v0, v1, v2], [v0, v2, v3],
		# задняя стенка
		[v3, v2, v5], [v3, v5, v4],
		# наклонная плоскость
		[v0, v4, v5], [v0, v5, v1],
		# боковая левая
		[v0, v3, v4],
		# боковая правая
		[v1, v5, v2],
	]

	# ОРИЕНТАЦИЯ ГРАНЕЙ — ЕДИНЫЙ ПОДХОД.
	#
	# В Godot лицевой считается сторона, обходимая ПО ЧАСОВОЙ стрелке при
	# взгляде снаружи. Векторное произведение (b-a)x(c-a) даёт нормаль для
	# обхода ПРОТИВ часовой, то есть для лицевой стороны Godot его нужно
	# БРАТЬ С ОБРАТНЫМ ЗНАКОМ.
	#
	# Отсюда и брались «внутренности»: нормаль по cross смотрела наружу,
	# но сам треугольник был ориентирован как задний и отсекался.
	# Поэтому разворачиваем обход так, чтобы cross смотрел ВНУТРЬ — тогда
	# лицевая сторона Godot оказывается снаружи. Нормаль для освещения
	# задаём явно и направляем НАРУЖУ.
	var inner := Vector3(0.0, -0.25, 0.15)
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	for t in tris:
		var a: Vector3 = t[0]
		var b: Vector3 = t[1]
		var c: Vector3 = t[2]
		var mid := (a + b + c) / 3.0
		var outward := (mid - inner).normalized()
		var n := (b - a).cross(c - a)
		if n.dot(outward) > 0.0:
			# cross смотрит наружу -> обход разворачиваем, иначе Godot
			# посчитает грань задней и отсечёт её
			var tmp := b
			b = c
			c = tmp
			n = (b - a).cross(c - a)
		# Нормаль для освещения — перпендикуляр к грани, направленный
		# наружу. Нормируем и при необходимости меняем знак.
		n = n.normalized()
		if n.dot(outward) < 0.0:
			n = -n
		verts.append(a); verts.append(b); verts.append(c)
		norms.append(n); norms.append(n); norms.append(n)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	var uvs := PackedVector2Array()
	uvs.resize(verts.size())
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# Создаёт новый блок выбранной формы в сцене и добавляет в blocks/metadata.
func add_block(shape_name: String = "Cube", pos: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var block = MeshInstance3D.new()
	var mesh = _create_shape_mesh(shape_name)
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
	shape.shape = _create_collision_shape(shape_name, mesh)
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
		"name": shape_name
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
					pd_now.size(), " block(s). Файл НЕ перезаписан, чтобы не "
					+ "уничтожить мир. Если пустой мир действительно нужен — "
					+ "File -> New Project.")
			return false
		var saved_count := _blocks_in_file()
		if saved_count > 0:
			print("🛑 SAVE BLOCKED: blocks in scene = 0, but file has ",
					saved_count, " block(s). Файл НЕ перезаписан.")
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
	var known := ["Model", "Folder", "Light", "Sound", "TextLabel", "ClickDetector"]
	if not known.has(type):
		type = "Model"
	# Компоненты ОБЯЗАНЫ быть прикреплены к объекту (блок/модель)
	var needs_parent := ["Light", "Sound", "TextLabel", "ClickDetector"]
	if needs_parent.has(type) and parent_id == "":
		print("❌ ", type, " requires a parent object (block/model)")
		return {}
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
		# Playing — запущен ли прямо сейчас (не сохраняется в проект).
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
		# Visible — показывать ли подпись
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
	return (e as Dictionary).duplicate(true)

func get_entity(entity_id: String) -> Dictionary:
	for e in entities:
		if str(e.get("Id", "")) == entity_id:
			return (e as Dictionary).duplicate(true)
	return {}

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
	var range := float(entity.get("Range", 10.0))
	if existing is OmniLight3D:
		(existing as OmniLight3D).omni_range = range
	elif existing is SpotLight3D:
		var spot := existing as SpotLight3D
		spot.spot_range = range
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
	if node == null or not is_instance_valid(node):
		return
	var bulb: MeshInstance3D = node.get_node_or_null("Bulb") as MeshInstance3D
	if bulb == null:
		bulb = MeshInstance3D.new()
		bulb.name = "Bulb"
		var mesh := SphereMesh.new()
		mesh.radius = 0.16
		mesh.height = 0.32
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = col
		mat.emission_enabled = true
		mat.emission = col
		mat.emission_energy_multiplier = 2.0
		mesh.material = mat
		bulb.mesh = mesh
		bulb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(bulb)
		return
	# БАЛЛОН УЖЕ ЕСТЬ — обновляем ЦВЕТ.
	#
	# ЗАЩИТА ОТ КРАША: bulb.mesh может быть null (например, узел пришёл из
	# сохранения без меша, или материал не назначен). Прямое обращение
	# `bulb.mesh.material` на null валило ДВИЖОК целиком — приложение
	# «вылетало пулей» при загрузке мира с источником света.
	if bulb.mesh == null:
		return
	var mat2 := bulb.mesh.surface_get_material(0) as StandardMaterial3D
	if mat2 != null:
		mat2.albedo_color = col
		mat2.emission = col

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
	for e in entities:
		match str(e.get("Type", "")):
			"Sound":
				sync_sound_node(e)
			"TextLabel":
				sync_text_node(e)
			"ClickDetector":
				sync_click_node(e)

# Синхронизирует ноды компонентов с текущими данными сущностей. Вызывается
# после массовых операций (дублирование блоков/моделей, вставка из буфера).
func _sync_component_nodes() -> void:
	for e in entities:
		match str(e.get("Type", "")):
			"Sound":
				sync_sound_node(e)
			"TextLabel":
				sync_text_node(e)
			"ClickDetector":
				sync_click_node(e)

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
	_attach_component_to_parent(existing, entity)
	existing.apply(entity)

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
			var aabb := (owner as MeshInstance3D).get_aabb()
			half = aabb.size * owner.scale * 0.5
			block_size = aabb.size * owner.scale
		existing.set_parent_half(half)
		if existing.has_method("set_block_size"):
			existing.set_block_size(block_size)
	existing.apply(entity)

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

# --- управление воспроизведением звука (для скриптов и панели свойств) ---

func sound_play(entity_id: String) -> bool:
	if not sound_nodes.has(entity_id):
		return false
	var n: Node = sound_nodes[entity_id]
	if n == null or not is_instance_valid(n):
		return false
	n.play_once()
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
	var stack: Array = [entity_id]
	while not stack.is_empty():
		var cur := str(stack.pop_back())
		for b in blocks:
			if is_instance_valid(b) and b.has_meta("id") and b.has_meta("parent_id"):
				if str(b.get_meta("parent_id")) == cur:
					var bid := str(b.get_meta("id"))
					out.append(bid)
					# Блок-родитель: его блоки-дети тоже члены модели
					stack.append(bid)
		for e in entities:
			if str(e.get("ParentId", "")) == cur:
				stack.append(str(e.get("Id", "")))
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
				print("❌ PrimaryPart: блок ", block_id, " не входит в модель ", entity_id)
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
				e["ParentId"] = parent_id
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
				return true
	return false

func _sync_entities_to_project():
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
func duplicate_entity(entity_id: String) -> String:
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
		"Name": ename + " Copy",
		"ParentId": str(src.get("ParentId", ""))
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
			if not ["Light", "Sound", "TextLabel", "ClickDetector"].has(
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
		"nested": []
	}
	# Полная копия записи: свойства компонентов (Sound/TextLabel/ClickDetector)
	# при Ctrl+C/Ctrl+V восстанавливаются вместе с сущностью.
	out["entity"] = (e as Dictionary).duplicate(true)
	var eid := str(e.get("Id", ""))
	for bid in get_direct_entity_member_ids(eid):
		var b = get_block_by_id(bid)
		if b == null or not block_metadata.has(b):
			continue
		out["blocks"].append(block_metadata[b].duplicate(true))
	for e2 in entities:
		if str(e2.get("Id", "")) != eid and str(e2.get("ParentId", "")) == eid:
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

# Вставка модели из буфера: новая сущность со свежими id.
func paste_entity_from_clipboard() -> String:
	if entity_clipboard.is_empty():
		return ""
	var new_id := _deserialize_entity(entity_clipboard)
	if new_id != "":
		_entity_paste_offset += 1
	return new_id

func _deserialize_entity(data: Dictionary, parent_id: String = "") -> String:
	var new_id := _generate_unique_id()
	var src_id := str(data.get("Id", ""))
	entities.append({
		"Id": new_id,
		"Type": str(data.get("Type", "Model")),
		"Name": str(data.get("Name", "Model")),
		"ParentId": parent_id if parent_id != "" else str(data.get("ParentId", ""))
	})
	# Восстанавливаем свойства компонентов из полной копии записи
	# (Sound/TextLabel/ClickDetector, а также PrimaryPart-настройки модели
	# исключаем — их id не переносятся).
	var src_extra: Variant = data.get("entity", {})
	if typeof(src_extra) == TYPE_DICTIONARY:
		for k in src_extra.keys():
			if k == "Id" or k == "Type" or k == "Name" or k == "ParentId" or k == "PrimaryPart":
				continue
			entities.back()[k] = src_extra[k]
	# Блоки: сначала сопоставляем старые id -> новые (сохраняем блок-в-блок)
	var blocks_arr: Array = data.get("blocks", [])
	var id_map := {}
	for meta in blocks_arr:
		if typeof(meta) != TYPE_DICTIONARY:
			continue
		id_map[str(meta.get("id", ""))] = _generate_unique_id()
	for meta in blocks_arr:
		if typeof(meta) != TYPE_DICTIONARY:
			continue
		var m: Dictionary = (meta as Dictionary).duplicate(true)
		var old_parent := str(m.get("parent_id", ""))
		m["id"] = id_map[str(meta.get("id", ""))]
		# Копия смещается от оригинала («гусеничка» — каждая вставка дальше)
		var off_e = 1.0 * _entity_paste_offset
		m["x"] = float(m.get("x", 0.0)) + off_e
		m["z"] = float(m.get("z", 0.0)) + off_e
		if old_parent == src_id:
			m["parent_id"] = new_id
		elif id_map.has(old_parent):
			m["parent_id"] = id_map[old_parent]
		else:
			m["parent_id"] = ""
		add_block_from_metadata(m)
	# Вложенные сущности — копия с новым родителем
	for ndata in data.get("nested", []):
		if typeof(ndata) == TYPE_DICTIONARY:
			_deserialize_entity(ndata, new_id)
	_sync_entities_to_project()
	_sync_blocks_to_project()
	_sync_component_nodes()
	return new_id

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
	var ids: Array = []
	for raw in block_ids:
		var sid := str(raw)
		# Пустые id и сущности пропускаем: в модель попадают только блоки
		if sid == "" or sid.begins_with("E:"):
			continue
		ids.append(sid)
	if ids.is_empty():
		return ""
	var g = add_entity("Model")
	if g.is_empty():
		return ""
	var gid := str(g.get("Id", ""))
	for sid in ids:
		set_parent(sid, gid, "block")
	print("📦 Model created with ", ids.size(), " block(s): ", gid)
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
		elif etype in ["Sound", "TextLabel", "ClickDetector"] \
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
	print("🔬 duplicate_block: скопировано скриптов = ", copied_scripts)
	var entity_snapshot: Array = []
	for e in entities:
		if typeof(e) == TYPE_DICTIONARY:
			entity_snapshot.append((e as Dictionary).duplicate(true))
	for e in entity_snapshot:
		if not ["Light", "Sound", "TextLabel", "ClickDetector"].has(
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
	# Только память - файл пишется по Ctrl+S
	_sync_blocks_to_project()
	return block

func _apply_properties_to_block(block, metadata):
	if not is_instance_valid(block): return
	
	# Материал ставим на ИНСТАНС (override), а не в меш: блоки могут делить
	# ресурс меша (добавки/инстансы), и мутация shared-ресурса красила бы
	# все блоки одной формы разом.
	var mat = StandardMaterial3D.new()
	var color = Color(metadata["color"])
	mat.albedo_color = color
	var alpha = 1.0 - metadata["transparency"]
	if alpha < 1.0:
		# Действительно прозрачный блок - используем alpha-блендинг
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color.a = alpha
	else:
		# Непрозрачный блок: обычный материал с записью в буфер глубины.
		# У прозрачных материалов depth write отключён, поэтому у тора/
		# капсулы/клина задние грани просвечивали сквозь передние и были
		# видны «внутренности».
		mat.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
		mat.albedo_color.a = 1.0
	# ОТСЕЧЕНИЕ ЗАДНИХ ГРАНЕЙ — обычное, как у куба.
	#
	# CULL_DISABLED для Wedge давал инверсию освещения: задние грани
	# рисовались с обратной нормалью, и сторона, обращённая к свету,
	# выглядела затемнённой. Меш клина замкнут, поэтому дыр без
	# двустороннего рендера не будет.
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	# Материал поверхности (Plastic/Concrete/Metal/...) поверх цвета блока.
	# Bricks: CPU-bake склеивает кирпич (с тинтом) и нейтральный раствор в
	# одну текстуру — материал остаётся StandardMaterial3D (белый albedo).
	var mat_name := str(metadata.get("material", "Plastic"))
	var mat_out: Material = Materials.apply(mat, mat_name, Vector3(
		float(metadata.get("size_x", 1.0)),
		float(metadata.get("size_y", 1.0)),
		float(metadata.get("size_z", 1.0))
	))
	block.set_meta("material", mat_name)
	# Neon — только самосветящийся материал (эмиссия), БЕЗ источника света:
	# светом управляет отдельный компонент Light.
	# Цвет/прозрачность храним в мете: у запечённого Bricks albedo белый
	# (цвет в текстуре), поэтому панель свойств и сохранение читают цвет
	# именно отсюда.
	block.set_meta("color", color.to_html(false))
	block.set_meta("transparency", float(metadata["transparency"]))
	block.set_meta("parent_id", str(metadata.get("parent_id", "")))
	# ТИП БЛОКА В МЕТЕ — НУЖЕН ДЛЯ ПОИСКА ОСОБЫХ БЛОКОВ.
	#
	# Player._find_nearest_seat ищет сиденья по meta("type") == "SeatBlock",
	# а SpawnBlock ищется так же в GameRoot. Без этой строки мета не
	# выставлялась, и сиденья «не находились» (в логе «No seat nearby» на
	# каждом нажатии E, хотя блок в мире есть).
	block.set_meta("type", str(metadata.get("type", "Cube")))
	block.set_surface_override_material(0, mat_out)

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
	match shape_name:
		"SpawnBlock":
			return SpawnBlock.THICKNESS * 0.5
		"SeatBlock":
			return SeatBlock.SEAT_THICKNESS * 0.5
		_:
			# Все остальные меши единичные и центрированные
			return 0.5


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
		print("⚠️ remove_script: ", script_id, " — это ",
				"блок" if is_block else "сущность",
				", а не скрипт. Объект НЕ удалён.")
		return false
	print("⚠️ remove_script: скрипт ", script_id, " не найден")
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
	if project_manager:
		project_manager.update_scripts(_duplicate_scripts())


# ==================== СНИМКИ МИРА (для Undo/Redo) ====================

# Полное состояние мира в виде словаря: блоки + сущности + скрипты.
#
# Формат совпадает с тем, что уходит в проект, поэтому восстановление
# идёт обычными load_*_from_data — никакого отдельного загрузчика не
# нужно, и Undo гарантированно даёт такое же состояние, как сохранение.
func get_world_snapshot() -> Dictionary:
	return {
		"blocks": _get_all_blocks_data().duplicate(true),
		"entities": entities.duplicate(true),
		"scripts": _duplicate_scripts()
	}


# Восстанавливает мир из снимка.
#
# ВАЖНО: сначала сбрасываем LIVE-ссылки на старые ноды. _clear_blocks()
# помечает их на удаление, но в этом же кадре они ещё живы — если не
# очистить block_metadata/light_nodes, восстановление работало бы со
# смесью старых и новых объектов.
func restore_world_snapshot(snapshot: Dictionary) -> void:
	if snapshot.is_empty():
		return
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
		print("🛑 UNDO BLOCKED: снимок содержит 0 блоков, а в сцене ",
				blocks.size(), ". Мир НЕ тронут, чтобы не уничтожить его. ",
				"Скорее всего шаг истории собран некорректно.")
		return
	# ВОССТАНОВЛЕНИЕ В ДВА ШАГА: блоки, потом сущности.
	#
	# _apply_blocks_data создаёт блоки уже с parent_id из снимка, поэтому
	# вложенность Model после отмены восстанавливается как была.
	_apply_blocks_data(blocks_data)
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
	_sync_blocks_to_project()
	_sync_entities_to_project()
	_sync_scripts_to_project()
	print("♻️ World restored: ", blocks.size(), " blocks, ", entities.size(),
			" entities, ", scripts.size(), " scripts")

func _get_all_blocks_data() -> Array:
	# Собирает данные ВСЕХ блоков из живой сцены. Параметры позиции/размера/
	# поворота берутся напрямую из ноды; остальное - из метаданных (с
	# запасным чтением из самой ноды). Формат ключей - ВЕРХНИЙ регистр,
	# который понимает загрузчик (_apply_blocks_data).
	var blocks_data = []
	for b in blocks:
		if not is_instance_valid(b):
			continue
		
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
			"_meta": b_meta.duplicate(true)
		}
		blocks_data.append(entry)
	return blocks_data

func get_all_blocks_data() -> Array:
	return _get_all_blocks_data()

func set_camera(cam):
	camera = cam

func _sync_blocks_to_project():
	# Обновляет блоки в ProjectManager (память) БЕЗ записи файла.
	# Запись на диск происходит только в save_project() (Ctrl+S / Save),
	# иначе каждое движение мыши перезаписывало бы файл, и «открыть проект»
	# возвращало бы текущее состояние вместо последней сохранённой версии.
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
