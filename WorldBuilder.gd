extends Object
class_name WorldBuilder

# Форма SpawnBlock: тонкая площадка появления с рисунком сверху.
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

# Скрипты MisLua, переданные из редактора при нажатии Play
static var pending_world_scripts: Array = []

# Сущности (Model/Group/Light), переданные из редактора при нажатии Play
static var pending_world_entities: Array = []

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
	var created = []
	for item in blocks_data:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var block = build_block(parent, item)
		if block != null:
			created.append(block)
	return created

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
	add_collider(block, shape)
	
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

	# SPAWNBLOCK: рисунок человечка на верхней грани (игровой режим).
	if shape == "SpawnBlock":
		SpawnBlock.attach_decal(block)

	parent.add_child(block)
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
	if block.mesh and block.mesh.get_surface_count() > 0:
		block.mesh.surface_set_material(0, mat_out)

static func add_collider(block: MeshInstance3D, shape_name: String = "Cube"):
	var body = StaticBody3D.new()
	body.name = "BlockBody"
	body.input_ray_pickable = true
	body.collision_layer = 1
	body.collision_mask = 1
	var shape = CollisionShape3D.new()
	# Коллизия строится там же, где меши: точная по форме (Sphere/Cylinder/
	# Wedge/Torus), единичного размера — масштаб даёт block.scale.
	shape.shape = BlockShapes.create_collision_shape(shape_name)
	shape.position = Vector3.ZERO
	body.add_child(shape)
	block.add_child(body)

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
