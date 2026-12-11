extends Node3D
class_name AvatarRig

const Materials = preload("res://Materials.gd")

# ==================== AvatarRig.gd ====================
# Разбирает ГОТОВУЮ модель (Model из .mbproj) на анимируемый скелет.
#
# Части тела узнаются ПО ИМЕНИ (Head/Torso/LeftArm/RightArm/LeftLeg/RightLeg),
# поэтому модель можно лепить в редакторе как угодно — важно лишь назвать
# блоки. Пропорции берутся ИЗ САМОЙ МОДЕЛИ, а не из констант: риг работает
# с любым телосложением.
#
# Иерархия: каждая часть тела становится Node3D-«шарниром» в точке
# сочленения, а блок — его ребёнком со смещением вниз. Вращая шарнир,
# получаем поворот конечности ВОКРУГ ПЛЕЧА/БЕДРА, а не вокруг её центра
# (иначе руки-ноги «плавают» на месте, как в старых поделках).

# Имена частей (совпадают с Player.mbproj). Сравнение регистронезависимое.
const PART_HEAD := "head"
const PART_TORSO := "torso"
const PART_LEFT_ARM := "leftarm"
const PART_RIGHT_ARM := "rightarm"
const PART_LEFT_LEG := "leftleg"
const PART_RIGHT_LEG := "rightleg"

# Слои физики: аватар = 2, мир = 1 (как в Player.gd)
const LAYER_AVATAR := 2
const LAYER_WORLD := 1

# Части тела по именам блоков: имя_нижним_регистром -> MeshInstance3D
var parts: Dictionary = {}
# Шарниры: имя_нижним_регистром -> Node3D (точка вращения)
var joints: Dictionary = {}

# Габариты, снятые с модели (мировые, до пересборки)
var height := 1.2          # от низа ступней до верха головы
var foot_y := 0.0          # Y низа ступней в исходной модели
# Верх и низ ОТНОСИТЕЛЬНО ЦЕНТРА ТОРСА (центр торса = ноль аватара).
# Нужны Player-у: по ним строится капсула, выровненная по центру модели.
var top_from_center := 0.6
var bottom_from_center := -0.6
var head_local_y := 0.0    # смещение шарнира головы от корня
var torso_local_y := 0.0
var arm_span := 0.0        # половина расстояния между плечами

# Accessory projects live next to the site's mbproj folder.
const ACCESSORY_DIR := "res://mbproj/"
const ACCESSORY_FILES := {
	"hat": {"cap": "hat-cap", "tophat": "hat-tophat", "crown": "hat-crown"},
	"glasses": {"shades": "glasses-shades", "specs": "glasses-specs"},
	"mask": {"bandana": "mask-bandana", "visor": "mask-visor"},
	"back": {"backpack": "back-backpack", "wings": "back-wings"},
}
# Some art was drawn facing the opposite way. Keep the correction here so the
# original project files stay untouched.
const ACCESSORY_YAW := {"hat:crown": PI}
var accessory_nodes: Array = []
static var _accessory_cache: Dictionary = {}

# Центр торса в координатах .mbproj. Корень сдвигается на -ref_pos, поэтому
# в системе аватара центр торса оказывается в нуле.
var ref_pos := Vector3.ZERO

# Корень модели: дети задаются в ЕГО системе координат, а сдвиг к мировым
# координатам аватара применяет сам корень.
var root: Node3D = null

# Исходные данные модели (пригодятся для пересоздания/клонирования)
var source_blocks: Array = []


# ---------------------------------------------------------------- построение

# Собирает риг из списка блоков (формат .mbproj: Dictionary с Name/X/Y/Z/Size*).
# Возвращает true, если найдены хотя бы Torso и голова/ноги.
func build_from_blocks(blocks: Array) -> bool:
	source_blocks = blocks.duplicate(true)
	_clear()

	# 1) Отбираем части тела по именам
	var found: Dictionary = {}
	for b in blocks:
		if typeof(b) != TYPE_DICTIONARY:
			continue
		# Явное приведение: элемент массива приходит как Variant, и вызов
		# .get() прямо на нём рискован.
		var bd := b as Dictionary
		var key := str(bd.get("Name", "")).to_lower()
		if _is_body_part(key) and not found.has(key):
			found[key] = bd
	if found.is_empty():
		push_warning("AvatarRig: no body parts matched the expected names")
		return false

	# 2) Меряем модель: низ ступней и верх головы (в координатах .mbproj)
	var bottom := INF
	var top := -INF
	for key in found:
		var bd2 := found[key] as Dictionary
		var y := float(bd2.get("Y", 0.0))
		var h := float(bd2.get("SizeY", 1.0))
		bottom = minf(bottom, y - h * 0.5)
		top = maxf(top, y + h * 0.5)
	if bottom == INF:
		return false
	foot_y = bottom
	height = top - bottom

	# Верх/низ ОТНОСИТЕЛЬНО ЦЕНТРА ТОРСА — по ним строится капсула.
	# Центр торса становится нулём аватара, поэтому:
	#   top_from_center    — насколько голова выше центра (обычно +0.375);
	#   bottom_from_center — насколько ступни ниже центра (обычно -0.700).
	var torso_ref := found.get(PART_TORSO) as Dictionary
	if torso_ref != null:
		var ty := float(torso_ref.get("Y", 0.0))
		top_from_center = top - ty
		bottom_from_center = bottom - ty
	else:
		top_from_center = height * 0.5
		bottom_from_center = -height * 0.5

	# 3) ЦЕНТР МОДЕЛИ = ЦЕНТР ТОРСА.
	#
	# Запоминаем позицию торса в координатах .mbproj: относительно неё
	# пересчитываются все части (см. _make_part), поэтому центр торса
	# оказывается ровно в нуле аватара. По тому же нулю Player ставит
	# капсулу — модель и коллайдер совпадают без подгонок.
	#
	# Тернарник здесь нельзя: он даёт Variant, и := не может вывести тип.
	var ref_key: String = PART_TORSO
	if not found.has(PART_TORSO):
		var keys: Array = found.keys()
		ref_key = str(keys[0])
	var ref_b := found[ref_key] as Dictionary
	ref_pos = Vector3(
		float(ref_b.get("X", 0.0)),
		float(ref_b.get("Y", 0.0)),
		float(ref_b.get("Z", 0.0))
	)

	root = Node3D.new()
	root.name = "RigRoot"
	# Корень стоит В НУЛЕ аватара. Координаты детей уже пересчитаны
	# относительно центра торса (см. _make_part: pos - ref_pos), поэтому
	# никакого дополнительного сдвига корню не нужно.
	root.position = Vector3.ZERO
	# РАЗВОРОТ МОДЕЛИ.
	#
	# В .mbproj модель собрана лицом к +Z, а Player по стандарту Godot
	# смотрит в -Z. Без разворота лицо оказывалось на затылке, руки при
	# анимации уходили к камере, и вся ориентация читалась зеркально.
	# Поворот на 180° вокруг вертикали приводит модель к системе игрока.
	root.rotation = Vector3(0, PI, 0)
	add_child(root)

	# 4) Создаём части и шарниры
	for key in found:
		var part_data := found[key] as Dictionary
		_make_part(str(key), part_data)

	# 5) Запоминаем опорные высоты шарниров (для процедурной анимации)
	if joints.has(PART_HEAD):
		head_local_y = (joints[PART_HEAD] as Node3D).position.y
	if joints.has(PART_TORSO):
		torso_local_y = (joints[PART_TORSO] as Node3D).position.y
	if joints.has(PART_LEFT_ARM) and joints.has(PART_RIGHT_ARM):
		var la := (joints[PART_LEFT_ARM] as Node3D).position.x
		var ra := (joints[PART_RIGHT_ARM] as Node3D).position.x
		arm_span = absf(la - ra) * 0.5
	return not parts.is_empty()


# Строит одну часть: шарнир в точке сочленения + блок-ребёнок.
func _make_part(key: String, data: Dictionary) -> void:
	var pos := Vector3(
		float(data.get("X", 0.0)),
		float(data.get("Y", 0.0)),
		float(data.get("Z", 0.0))
	)
	var size := Vector3(
		float(data.get("SizeX", 1.0)),
		float(data.get("SizeY", 1.0)),
		float(data.get("SizeZ", 1.0))
	)
	# Позиция .mbproj -> СИСТЕМА КОРНЯ.
	#
	# Корень уже сдвинут на -ref_pos (центр торса в нуле), а Godot применит
	# этот сдвиг к детям САМ. Поэтому здесь вычитаем ровно ref_pos, а не
	# root.position: если вычесть root.position (он равен -ref_pos), сдвиг
	# сложится и модель уедет от игрока вдвое.
	var local := pos - ref_pos

	var joint := Node3D.new()
	joint.name = "Joint_" + key
	joint.position = _joint_pivot(key, local, size)
	root.add_child(joint)

	var mesh := _make_mesh(data, size)
	# Блок смещаем от шарнира к его центру: шарнир стоит в точке вращения
	# (плечо/бедро/шея), а меш — там, где он был в модели.
	mesh.position = local - joint.position
	mesh.rotation = Vector3(
		float(data.get("RotX", 0.0)),
		float(data.get("RotY", 0.0)),
		float(data.get("RotZ", 0.0))
	)
	joint.add_child(mesh)

	parts[key] = mesh
	joints[key] = joint

	# ЛИЦО — только на голову. Отдельный слой поверх передней грани,
	# поэтому материал головы не затрагивается и лицо можно менять на ходу.
	if key == PART_HEAD:
		_attach_face(mesh, size)


# Точка вращения части в локальных координатах корня.
#
# Голова  — низ (шея), руки/ноги — ВЕРХ (плечо/бедро), торс — центр.
# Именно это даёт правильное вращение: рука качается от плеча, а не от
# своего центра, и не «отрывается» от тела.
func _joint_pivot(key: String, local: Vector3, size: Vector3) -> Vector3:
	var half_y := size.y * 0.5
	match key:
		PART_HEAD:
			return Vector3(local.x, local.y - half_y, local.z)
		PART_LEFT_ARM, PART_RIGHT_ARM:
			# Плечо: чуть ниже верха руки, ближе к торсу по X
			return Vector3(local.x, local.y + half_y, local.z)
		PART_LEFT_LEG, PART_RIGHT_LEG:
			# Бедро: верх ноги
			return Vector3(local.x, local.y + half_y, local.z)
		_:
			# Торс и прочее — центр
			return local


# ==================== ЛИЦО ====================
# Лицо — ОТДЕЛЬНЫЙ слой на передней грани головы (+Z). Материал самой
# головы не трогается, поэтому лицо можно менять на ходу.
#
# ВАЖНО: PNG читается НАПРЯМУЮ через Image.load_from_file, а НЕ через
# load(path)/ResourceLoader. Импортированная текстура в 3D-проекте проходит
# VRAM-сжатие (detect_3d/compress_to=1), и альфа-канал теряется — на голове
# появлялся чёрный квадрат. Прямое чтение файла сохраняет альфу, а
# ImageTexture.create_from_image() сжатия не делает.

const FACE_DIR := "res://textures/"
const FACE_EXT := ".png"
const FACE_DEFAULT := "happy_smiley"# Яркость выше порога считается фоном и становится прозрачной
const FACE_WHITE_CUTOFF := 0.75
# Зазор между лицом и гранью головы.
#
# Раньше от z-fighting защищал no_depth_test, но с ним лицо просвечивало
# сквозь стены. Теперь защита геометрическая: плоскость вынесена за грань
# на 8 мм — при габаритах головы 0.15-0.35 м это незаметно, а мерцания нет.
const FACE_OFFSET := 0.008

# Имя текущего лица
var face_name := ""
# Плоскость лица — ребёнок меша головы
var face_node: MeshInstance3D = null
# Габариты головы (для пересборки плоскости при смене лица)
var _head_size := Vector3(0.35, 0.25, 0.15)
# Кэш подготовленных текстур: имя -> ImageTexture с прозрачным фоном
static var _face_cache: Dictionary = {}

# ---- Футболки -------------------------------------------------------------
# Покупные принты лежат в items/<id>.png и накладываются на переднюю грань
# торса отдельной плоскостью. Читаем исходный PNG напрямую, чтобы сохранить
# альфа-канал, и кэшируем готовые ImageTexture.
const SHIRT_DIR := "res://items/"
const SHIRT_EXT := ".png"
var shirt_design_node: MeshInstance3D = null
static var _shirt_cache: Dictionary = {}


# Ширина головы = ширине лица.
#
# Лицо квадратное и берётся по МЕНЬШЕЙ стороне головы (обычно это высота).
# Прежняя голова была шире (0.35 при высоте 0.25), поэтому по бокам лица
# оставались пустые поля. Здесь сужаем голову по X до размера лица, чтобы
# картинка занимала всю переднюю грань.
const HEAD_MATCH_FACE := true
# Доля грани, которую занимает лицо (остальное — отступ по краям)
const FACE_FILL := 0.90

# Ставит плоскость лица на переднюю грань головы.
func _attach_face(head_mesh: MeshInstance3D, size: Vector3) -> void:
	_head_size = size
	# Сужаем голову под лицо: размер по X приравниваем к меньшей стороне.
	if HEAD_MATCH_FACE:
		var side: float = minf(size.x, size.y)
		if absf(side - size.x) > 0.001:
			var box := head_mesh.mesh as BoxMesh
			if box != null:
				box.size = Vector3(side, size.y, size.z)
				_head_size = box.size
	face_node = MeshInstance3D.new()
	face_node.name = "Face"
	var quad := QuadMesh.new()
	# ЛИЦО КВАДРАТНОЕ, потому что текстура квадратная (512x512).
	#
	# Если растянуть её на прямоугольник, рисунок сплющивается: улыбка
	# становится шире и ниже. Берём сторону по МЕНЬШЕМУ габариту головы —
	# после сужения выше это и есть ширина головы.
	var side: float = minf(_head_size.x, _head_size.y) * FACE_FILL
	quad.size = Vector2(side, side)
	face_node.mesh = quad
	# Передняя грань головы (+Z) плюс зазор
	face_node.position = Vector3(0, 0, _head_size.z * 0.5 + FACE_OFFSET)
	head_mesh.add_child(face_node)
	set_face(FACE_DEFAULT)


# Облик персонажа из аккаунта: кожа на голову/руки/ноги, рубашка на торс,
# лицо — на голову. Пустые поля оставляют значения из Player.mbproj.
func apply_appearance(skin_color: String, shirt_color: String, face: String = "", accessories: Dictionary = {}, worn_shirt: String = "") -> void:
	var skin := skin_color.strip_edges()
	var shirt := shirt_color.strip_edges()
	var wanted_face := face.strip_edges()
	print("🧍 Appearance: skin=", skin, " shirt=", shirt, " face=", wanted_face)
	if not skin.is_empty():
		for key in [PART_HEAD, PART_LEFT_ARM, PART_RIGHT_ARM, PART_LEFT_LEG, PART_RIGHT_LEG]:
			set_part_color(key, skin)
	if not shirt.is_empty():
		set_part_color(PART_TORSO, shirt)
	if not wanted_face.is_empty():
		set_face(wanted_face)
	apply_accessories(accessories)
	_apply_shirt_design(worn_shirt)


# Adds the equipped hat/glasses/mask/back projects to the head/torso. The
# accessory .mbproj files use coordinates relative to the part centre, exactly
# like the website customizer, so the meshes can be parented to the part mesh.
func apply_accessories(accessories: Dictionary) -> void:
	for node in accessory_nodes:
		if node != null and is_instance_valid(node):
			node.queue_free()
	accessory_nodes.clear()
	if root == null:
		return
	var acc := accessories if typeof(accessories) == TYPE_DICTIONARY else {}
	var equipped: Array = []
	for category in ["hat", "glasses", "mask", "back"]:
		var value := str(acc.get(category, "none"))
		if value.is_empty() or value == "none":
			continue
		var files: Dictionary = ACCESSORY_FILES.get(category, {})
		var file_name := str(files.get(value, ""))
		var blocks: Array
		if value.begins_with("u_"):
			blocks = _load_custom_accessory_blocks(value)
		else:
			if file_name.is_empty():
				continue
			blocks = _load_accessory_blocks(file_name)
		if blocks.is_empty():
			push_warning("AvatarRig: accessory model not found or empty: " + (value if value.begins_with("u_") else file_name))
			continue
		var anchor: MeshInstance3D = parts.get(PART_HEAD if category != "back" else PART_TORSO)
		if anchor == null or not is_instance_valid(anchor):
			continue
		equipped.append(category + "=" + value)
		var holder := Node3D.new()
		holder.name = "Accessory_" + category
		holder.rotation.y = float(ACCESSORY_YAW.get(category + ":" + value, 0.0))
		anchor.add_child(holder)
		for b in blocks:
			if typeof(b) != TYPE_DICTIONARY:
				continue
			var bd := b as Dictionary
			var mesh := MeshInstance3D.new()
			var box := BoxMesh.new()
			box.size = Vector3(
				maxf(float(bd.get("SizeX", 0.1)), 0.001),
				maxf(float(bd.get("SizeY", 0.1)), 0.001),
				maxf(float(bd.get("SizeZ", 0.1)), 0.001))
			mesh.mesh = box
			mesh.position = Vector3(float(bd.get("X", 0.0)), float(bd.get("Y", 0.0)), float(bd.get("Z", 0.0)))
			mesh.rotation = Vector3(float(bd.get("RotX", 0.0)), float(bd.get("RotY", 0.0)), float(bd.get("RotZ", 0.0)))
			var mat := StandardMaterial3D.new()
			var color := _parse_color(str(bd.get("Color", "#FFFFFF")))
			var transparency := clampf(float(bd.get("Transparency", 0.0)), 0.0, 1.0)
			color.a = 1.0 - transparency
			mat.albedo_color = color
			if transparency > 0.001:
				mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			mesh.material_override = mat
			# Small cosmetic parts disappear earlier than the body.
			mesh.visibility_range_end = 90.0
			holder.add_child(mesh)
		accessory_nodes.append(holder)
	if equipped.is_empty():
		print("🧍 Accessories: none equipped")
	else:
		print("🧍 Accessories: ", ", ".join(equipped))


func _load_accessory_blocks(file_name: String) -> Array:
	if _accessory_cache.has(file_name):
		return _accessory_cache[file_name]
	var path := ACCESSORY_DIR + file_name + ".mbproj"
	if not FileAccess.file_exists(path):
		_accessory_cache[file_name] = []
		return []
	var text := FileAccess.get_file_as_string(path)
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY or not parsed.has("blocks"):
		_accessory_cache[file_name] = []
		return []
	var blocks = parsed["blocks"]
	if typeof(blocks) != TYPE_ARRAY:
		_accessory_cache[file_name] = []
		return []
	var visible: Array = []
	for block in blocks:
		if typeof(block) == TYPE_DICTIONARY and _is_reference_block(block):
			continue
		visible.append(block)
	_accessory_cache[file_name] = visible
	return visible

# Guide blocks (the player model embedded in an accessory project so it can be
# fitted in the editor) are marked in the file and must never render at runtime.
func _is_reference_block(block: Dictionary) -> bool:
	if bool(block.get("Reference", block.get("reference", false))):
		return true
	var meta = block.get("_meta", null)
	return typeof(meta) == TYPE_DICTIONARY and bool((meta as Dictionary).get("reference", false))

# Перекрасить одну часть тела. Цвет — "#d0b76b" или "d0b76b", как на сайте.
# Материал собирается тем же plain-путём, что и при сборке из .mbproj:
# у мелких частей тела не должно быть тайла текстуры.
func set_part_color(key: String, color_text: String) -> bool:
	var mesh = parts.get(key)
	if mesh == null or not is_instance_valid(mesh):
		return false
	var mat := StandardMaterial3D.new()
	mat.albedo_color = _parse_color(color_text)
	mesh.set_surface_override_material(0, Materials.apply(mat, "Plastic", Vector3.ONE, true))
	return true

# Сменить лицо: rig.set_face("happy_smiley")
func set_face(name_no_ext: String) -> bool:
	face_name = name_no_ext
	if face_node == null or not is_instance_valid(face_node):
		return false
	var tex := _load_face_texture(name_no_ext)
	if tex == null:
		push_warning("AvatarRig: face not found: " + name_no_ext)
		face_node.visible = false
		return false
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# CULL_BACK: лицо видно только СНАРУЖИ. С CULL_DISABLED оно читалось
	# и с затылка (текстура рисовалась на обе стороны плоскости).
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	# no_depth_test ВЫКЛЮЧЕН: с ним лицо просвечивало сквозь стены и другие
	# объекты. От z-fighting защищает геометрический зазор FACE_OFFSET,
	# вынесенный за пределы грани головы.
	mat.no_depth_test = false
	# depth_draw_opaque: лицо участвует в буфере глубины, поэтому корректно
	# перекрывается блоками и не «всплывает» поверх них.
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	mat.render_priority = 0
	# Фильтрация линейная: иначе края линий рвутся
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	face_node.material_override = mat
	face_node.visible = true
	return true


# Загрузка текстуры лица: белый фон -> прозрачность.
#
# Файл читается НАПРЯМУЮ (Image.load_from_file), а не через load(): нужна
# картинка ДО импортёра, в исходных пикселях. Результат кэшируется —
# обход 512x512 делается один раз на лицо, а не при каждом спавне.
func _load_face_texture(name_no_ext: String) -> Texture2D:
	if _face_cache.has(name_no_ext):
		return _face_cache[name_no_ext] as Texture2D
	# Player-made faces are downloaded by ClientSession and used as-is: the
	# white-to-alpha conversion below is only for the black-on-white built-ins.
	if name_no_ext.begins_with("u_"):
		var custom_face := _load_custom_texture(name_no_ext)
		if custom_face != null:
			_face_cache[name_no_ext] = custom_face
		return custom_face
	# Путь к РЕАЛЬНОМУ файлу на диске (res:// -> filesystem)
	var res_path := FACE_DIR + name_no_ext + FACE_EXT
	var abs_path := ProjectSettings.globalize_path(res_path)
	var img: Image = null
	if FileAccess.file_exists(abs_path):
		img = Image.load_from_file(abs_path)
	if img == null:
		# Запасной путь: обычная загрузка ресурса
		if ResourceLoader.exists(res_path):
			var src := load(res_path) as Texture2D
			if src != null:
				img = src.get_image()
	if img == null:
		return null
	img = img.duplicate() as Image
	img.convert(Image.FORMAT_RGBA8)
	# БЕЛЫЙ ФОН -> ПРОЗРАЧНОСТЬ.
	#
	# Два случая, и оба надо учесть:
	#   1) фон БЕЛЫЙ (RGB ~1,1,1) — убираем по яркости;
	#   2) фон УЖЕ ПРОЗРАЧНЫЙ (alpha 0), но RGB у него чёрный (0,0,0).
	#      По одной яркости такой пиксель выглядит как чёрная линия и
	#      оставался непрозрачным — получался чёрный квадрат.
	# Поэтому непрозрачность считаем как произведение исходной альфы и
	# «небелизны» пикселя.
	var w := img.get_width()
	var h := img.get_height()
	for y in range(h):
		for x in range(w):
			var c := img.get_pixel(x, y)
			var lum := (c.r + c.g + c.b) / 3.0
			# НАСЫЩЕННОСТЬ отличает цветной рисунок (cheburek) от чёрных
			# линий. Раньше КАЖДЫЙ пиксель красился в чёрный, а альфа
			# считалась по яркости: светлый чебурек получал альфу 0.1 и
			# сквозь него просвечивала кожа головы — «лицо цвета кожи».
			var mx := maxf(c.r, maxf(c.g, c.b))
			var mn := minf(c.r, minf(c.g, c.b))
			var sat := mx - mn
			# Насколько пиксель НЕ белый (0 — чистый белый, 1 — чёрный)
			var ink := clampf((FACE_WHITE_CUTOFF - lum) / FACE_WHITE_CUTOFF, 0.0, 1.0)
			var out_a: float
			if sat > 0.06:
				# Цветной рисунок: сохраняем и цвет, и исходную альфу.
				out_a = c.a
			else:
				# Чёрные линии: альфа по «чернилам», цвет чёрный.
				out_a = c.a * ink
			if out_a <= 0.004:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
			elif sat > 0.06:
				img.set_pixel(x, y, Color(c.r, c.g, c.b, out_a))
			else:
				img.set_pixel(x, y, Color(0, 0, 0, out_a))
	# create_from_image НЕ сжимает — альфа сохраняется
	var tex := ImageTexture.create_from_image(img)
	_face_cache[name_no_ext] = tex
	return tex


# Накладывает принт футболки на переднюю грань торса. Пустой id убирает принт.
func _apply_shirt_design(item_id: String) -> void:
	if shirt_design_node != null and is_instance_valid(shirt_design_node):
		shirt_design_node.queue_free()
	shirt_design_node = null
	var id := item_id.strip_edges()
	if id.is_empty():
		return
	# Идентификаторы каталога — [a-z0-9_], как у имён файлов на сайте.
	if id.length() > 32:
		return
	for i in id.length():
		var code := id.unicode_at(i)
		var ok := (code >= 97 and code <= 122) or (code >= 48 and code <= 57) or code == 95
		if not ok:
			return
	var texture := _load_shirt_texture(id)
	if texture == null:
		push_warning("AvatarRig: shirt design not found: " + id)
		return
	var torso = parts.get(PART_TORSO)
	if torso == null or not is_instance_valid(torso):
		return
	var aspect := float(texture.get_width()) / maxf(1.0, float(texture.get_height()))
	var width := 0.34
	var height := width / maxf(aspect, 0.01)
	if height > 0.46:
		height = 0.46
		width = height * aspect
	var quad := QuadMesh.new()
	quad.size = Vector2(width, height)
	var node := MeshInstance3D.new()
	node.name = "ShirtDesign"
	node.mesh = quad
	var box := torso.mesh as BoxMesh
	var depth := box.size.z if box != null else 0.15
	node.position = Vector3(0, 0, depth * 0.5 + 0.002)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = texture
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	node.material_override = mat
	torso.add_child(node)
	shirt_design_node = node


# Читает PNG принта напрямую (сохраняет альфу), с запасным путём через импорт.
func _load_shirt_texture(item_id: String) -> Texture2D:
	if _shirt_cache.has(item_id):
		return _shirt_cache[item_id] as Texture2D
	if item_id.begins_with("u_"):
		var custom_shirt := _load_custom_texture(item_id)
		if custom_shirt != null:
			_shirt_cache[item_id] = custom_shirt
		return custom_shirt
	var res_path := SHIRT_DIR + item_id + SHIRT_EXT
	var abs_path := ProjectSettings.globalize_path(res_path)
	var img: Image = null
	if FileAccess.file_exists(abs_path):
		img = Image.load_from_file(abs_path)
	if img == null and ResourceLoader.exists(res_path):
		var src := load(res_path) as Texture2D
		if src != null:
			img = src.get_image()
	if img == null:
		return null
	img = img.duplicate() as Image
	img.convert(Image.FORMAT_RGBA8)
	var tex := ImageTexture.create_from_image(img)
	_shirt_cache[item_id] = tex
	return tex


func _session_node():
	if not is_inside_tree():
		return null
	return get_node_or_null("/root/ClientSession")

func _load_custom_texture(id: String) -> Texture2D:
	var session = _session_node()
	if session == null or not session.has_method("ensure_custom_asset"):
		return null
	var path := str(session.ensure_custom_asset(id))
	if path.is_empty():
		return null
	var img: Image = Image.load_from_file(ProjectSettings.globalize_path(path))
	if img == null:
		return null
	img = img.duplicate() as Image
	img.convert(Image.FORMAT_RGBA8)
	return ImageTexture.create_from_image(img)

# Собирает все блоки модели .mbmodel (включая вложенные) в формат, который
# использует apply_accessories. Координаты уже заданы относительно головы или
# торса — так их сохраняет редактор при публикации аксессуара.
func _load_custom_accessory_blocks(id: String) -> Array:
	if _accessory_cache.has(id):
		return _accessory_cache[id]
	var session = _session_node()
	if session == null or not session.has_method("ensure_custom_asset"):
		return []
	var path := str(session.ensure_custom_asset(id))
	if path.is_empty() or not FileAccess.file_exists(path):
		return []
	var text := FileAccess.get_file_as_string(path)
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return []
	var entity = parsed.get("entity", parsed)
	if typeof(entity) != TYPE_DICTIONARY:
		return []
	var out: Array = []
	_collect_custom_accessory_blocks(entity, out)
	if not out.is_empty():
		_accessory_cache[id] = out
	return out

func _collect_custom_accessory_blocks(entity: Dictionary, out: Array) -> void:
	for raw in entity.get("blocks", []):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var b: Dictionary = raw
		if bool(b.get("Reference", b.get("reference", false))):
			continue
		var meta = b.get("_meta", null)
		if typeof(meta) == TYPE_DICTIONARY and bool((meta as Dictionary).get("reference", false)):
			continue
		out.append({
			"SizeX": float(b.get("size_x", b.get("SizeX", 0.1))),
			"SizeY": float(b.get("size_y", b.get("SizeY", 0.1))),
			"SizeZ": float(b.get("size_z", b.get("SizeZ", 0.1))),
			"X": float(b.get("x", b.get("X", 0.0))),
			"Y": float(b.get("y", b.get("Y", 0.0))),
			"Z": float(b.get("z", b.get("Z", 0.0))),
			"RotX": float(b.get("rot_x", b.get("RotX", 0.0))),
			"RotY": float(b.get("rot_y", b.get("RotY", 0.0))),
			"RotZ": float(b.get("rot_z", b.get("RotZ", 0.0))),
			"Color": str(b.get("color", b.get("Color", "#FFFFFF"))),
			"Transparency": float(b.get("transparency", b.get("Transparency", 0.0))),
		})
	for nested in entity.get("nested", []):
		if typeof(nested) == TYPE_DICTIONARY:
			_collect_custom_accessory_blocks(nested, out)

# Доступные лица — по файлам textures/*_smiley.png (читаем диск напрямую).
func available_faces() -> Array:
	var out: Array = []
	var abs_dir := ProjectSettings.globalize_path(FACE_DIR)
	var dir := DirAccess.open(abs_dir)
	if dir == null:
		return out
	for f in dir.get_files():
		var base := f
		if base.ends_with(".import"):
			continue
		if not base.ends_with(FACE_EXT):
			continue
		out.append(base.trim_suffix(FACE_EXT))
	return out


# Меш части: коробка нужного размера с цветом из .mbproj.
func _make_mesh(data: Dictionary, size: Vector3) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	mesh.name = str(data.get("Name", "Part"))
	var box := BoxMesh.new()
	box.size = size
	var col := _parse_color(str(data.get("Color", "#FFFFFF")))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	var transp := float(data.get("Transparency", 0.0))
	if transp > 0.0:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color.a = clampf(1.0 - transp, 0.0, 1.0)
	# Материал поверхности: БЕЗ ТЕКСТУРЫ (plain = true).
	#
	# Части тела мелкие (рука 0.075 м, голова 0.25 м). Любой тайл текстуры
	# на них выглядит либо рябью, либо грубым крупным узором — тело
	# персонажа должно быть ГЛАДКИМ. Поэтому берём только параметры
	# поверхности (блик, шероховатость) и цвет, а текстуру не накладываем.
	#
	# Neon остаётся светящимся: его эмиссия задаётся в параметрах, а не в
	# текстуре, и через plain-режим тоже применяется.
	var mat_name := str(data.get("Material", "Plastic"))
	var out: Material = Materials.apply(mat, mat_name, Vector3.ONE, true)
	mesh.mesh = box
	mesh.set_surface_override_material(0, out)
	return mesh


func _parse_color(text: String) -> Color:
	var t := text.strip_edges()
	if t.begins_with("#"):
		t = t.substr(1)
	if t.length() == 6:
		return Color(t)
	# "r,g,b"
	var parts_arr := t.split(",")
	if parts_arr.size() == 3:
		return Color(
			float(parts_arr[0]) / 255.0,
			float(parts_arr[1]) / 255.0,
			float(parts_arr[2]) / 255.0
		)
	return Color.WHITE


func _is_body_part(key: String) -> bool:
	return key in [PART_HEAD, PART_TORSO, PART_LEFT_ARM, PART_RIGHT_ARM,
			PART_LEFT_LEG, PART_RIGHT_LEG]


func _clear() -> void:
	for c in get_children():
		c.queue_free()
	parts.clear()
	joints.clear()
	accessory_nodes.clear()
	root = null


# ---------------------------------------------------------------- анимация

# ==================== АНИМАЦИЯ ====================
# Процедурная (без файлов .anim): углы считаются из скорости и времени.
# Такой подход не требует Blender и работает с ЛЮБЫМИ пропорциями.

# Фаза шага (растёт при движении) и сглаженные входные значения.
var _walk_phase := 0.0
var _arm_swing := 0.0        # текущая амплитуда качания рук, 0..1
var _leg_swing := 0.0
var _head_pitch := 0.0       # наклон головы (по взгляду вверх/вниз)
# Знак «вперёд» для позы в воздухе: +1 / -1. 0 — ещё не определён.
# Подбирается замером (см. _air_sign), потому что ориентация модели из
# .mbproj заранее неизвестна.
var _forward_sign := 0.0
# Текущий замах рук в позе полёта. Сглаживается, чтобы даже шумный вход
# (например, вертикальная скорость от сети) не дёргал руки покадрово.
var _air_reach := 1.75

const WALK_FREQ := 9.0       # частота шага (рад/с при полной скорости)
const ARM_AMPLITUDE := 0.75  # размах рук (рад)
const LEG_AMPLITUDE := 0.85  # размах ног (рад)
const SWING_SMOOTH := 8.0    # скорость выхода на полную амплитуду
const AIR_REACH_SMOOTH := 10.0  # скорость изменения замаха в полёте

# Обновление анимации. Вызывается каждый кадр из Player.
#   speed01     — доля от максимальной скорости (0..1)
#   on_floor    — стоит ли на земле (в воздухе — поза прыжка)
#   vertical    — вертикальная скорость (для позы полёта)
#   look_pitch  — наклон взгляда (рад), для поворота головы
func animate(delta: float, speed01: float, on_floor: bool,
		vertical: float = 0.0, look_pitch: float = 0.0) -> void:
	if joints.is_empty():
		return
	# Фаза шага: при движении растёт, стоя — плавно замирает
	if speed01 > 0.05 and on_floor:
		_walk_phase += delta * WALK_FREQ * speed01
	var target_swing := clampf(speed01, 0.0, 1.0) if on_floor else 0.0
	_arm_swing = move_toward(_arm_swing, target_swing, delta * SWING_SMOOTH)
	_leg_swing = move_toward(_leg_swing, target_swing, delta * SWING_SMOOTH)
	# Голова слегка следует за взглядом (ограниченно, чтобы не свернуть шею)
	var want_head := clampf(look_pitch, -0.5, 0.5) * 0.6
	_head_pitch = move_toward(_head_pitch, want_head, delta * 6.0)

	# Плавный вход/выход из позы сидения: без этого персонаж «щёлкал» бы
	# из стойки в сидение за один кадр.
	var want_blend := 1.0 if _sitting else 0.0
	_sit_blend = move_toward(_sit_blend, want_blend, delta * SIT_BLEND_SPEED)

	var s := sin(_walk_phase)
	if _sitting or _sit_blend > 0.01:
		_apply_sit()
	elif on_floor:
		_apply_walk(s)
	else:
		_apply_air(vertical, delta)
	_apply_head()


# ==================== СИДЕНИЕ ====================
# Поза «на стуле»: бёдра согнуты под 90° (ноги вперёд), руки опущены вдоль
# корпуса и чуть согнуты, голова выпрямлена.
#
# Углы подобраны по осям шарниров (см. _joint_pivot): у ног ось X качает
# ногу в плоскости «вперёд-назад», у рук — тоже X. Знаки выбраны так, чтобы
# при положительном угле нога уходила ВПЕРЁД относительно корпуса.

# Сидит ли персонаж. Включается игроком при посадке на SeatBlock.
var _sitting := false
# Плавность перехода в позу сидения (0 — стоит, 1 — сидит)
var _sit_blend := 0.0
const SIT_BLEND_SPEED := 8.0
# Угол сгиба бёдер: 90° — колени вперёд, как на стуле
const SIT_LEG_ANGLE := PI * 0.5
# Руки чуть отведены назад и вниз — лежат на коленях
const SIT_ARM_ANGLE := PI * 0.12


# Включает/выключает позу сидения. Персонаж плавно переходит между
# стойкой и сидением, резкого щелчка нет.
func set_sitting(value: bool) -> void:
	_sitting = value


func is_sitting() -> bool:
	return _sitting


# Поза сидения: бёдра подняты к горизонтали, руки вдоль корпуса.
#
# ЗНАК УГЛА НОГ — ОТРИЦАТЕЛЬНЫЙ. Ось X шарнира бедра: в анимации ходьбы
# нога идёт ВПЕРЁД при `-s * LEG_AMPLITUDE`, то есть вперёд = минус по X.
# С положительным углом ноги складывались НАЗАД (за спину) — с этого и было
# «ноги складываются назад». Для сидения берём тот же знак, что у «вперёд».
func _apply_sit() -> void:
	var b := _sit_blend
	# Ноги: сгибаются ВПЕРЁД на SIT_LEG_ANGLE
	_rotate_joint(PART_LEFT_LEG, Vector3(-SIT_LEG_ANGLE * b, 0, 0))
	_rotate_joint(PART_RIGHT_LEG, Vector3(-SIT_LEG_ANGLE * b, 0, 0))
	# Руки: к коленям — тоже вперёд, но на меньший угол
	_rotate_joint(PART_LEFT_ARM, Vector3(-SIT_ARM_ANGLE * b, 0, 0))
	_rotate_joint(PART_RIGHT_ARM, Vector3(-SIT_ARM_ANGLE * b, 0, 0))
	# Корпус строго вертикально
	_rotate_joint(PART_TORSO, Vector3.ZERO)


# Стойка/ходьба: руки и ноги качаются в противофазе, как при шаге.
func _apply_walk(s: float) -> void:
	_rotate_joint(PART_LEFT_ARM, Vector3(s * ARM_AMPLITUDE * _arm_swing, 0, 0))
	_rotate_joint(PART_RIGHT_ARM, Vector3(-s * ARM_AMPLITUDE * _arm_swing, 0, 0))
	_rotate_joint(PART_LEFT_LEG, Vector3(-s * LEG_AMPLITUDE * _leg_swing, 0, 0))
	_rotate_joint(PART_RIGHT_LEG, Vector3(s * LEG_AMPLITUDE * _leg_swing, 0, 0))
	# Корпус чуть покачивается в такт
	_rotate_joint(PART_TORSO, Vector3(0, 0, sin(_walk_phase * 0.5) * 0.05 * _leg_swing))


# Поза в воздухе: руки ВЫТЯНУТЫ ВПЕРЁД.
#
# Ось поворота — локальная X шарнира плеча (плечо качает руку в плоскости
# «вперёд-назад»), ось Z оставлена нулевой, чтобы руки НЕ расходились вбок.
#
# ЗНАК не угадываем: у модели из .mbproj своя ориентация. Один раз делаем
# пробный поворот и смотрим, в какую сторону по Z ушёл конец руки.
func _air_sign() -> float:
	if _forward_sign != 0.0:
		return _forward_sign
	var arm := parts.get(PART_LEFT_ARM) as MeshInstance3D
	var j := joints.get(PART_LEFT_ARM) as Node3D
	if arm == null or j == null:
		_forward_sign = -1.0
		return _forward_sign
	# Поворот на пробный угол и смещение точки меша относительно шарнира
	var trial := Basis(Vector3.RIGHT, 0.5)
	var moved := trial * arm.position
	# Рука должна уйти ВПЕРЁД (к -Z, куда смотрит игрок)
	_forward_sign = -1.0 if moved.z < 0.0 else 1.0
	print("🦾 Air pose: forward sign = ", _forward_sign, " (moved.z=", moved.z, ")")
	return _forward_sign


func _apply_air(vertical: float, delta: float) -> void:
	# up: +1 при быстром подъёме, -1 при быстром падении
	var up := clampf(vertical / 6.0, -1.0, 1.0)
	# Вперёд: при падении вытягиваем сильнее, при подъёме чуть меньше.
	var target_reach := 1.75
	if up < 0.0:
		target_reach = 1.75 + 0.35 * (-up)   # падение: руки максимально вперёд
	else:
		target_reach = 1.75 - 0.45 * up      # подъём: ближе к телу
	# Сглаживаем сам замах: вход может быть шумным (сеть, край кадра), но
	# поза не должна дёргаться. Это страховка поверх сглаженной скорости.
	_air_reach = move_toward(_air_reach, target_reach, delta * AIR_REACH_SMOOTH)
	var s := _air_sign()
	_rotate_joint(PART_LEFT_ARM, Vector3(s * _air_reach, 0, 0))
	_rotate_joint(PART_RIGHT_ARM, Vector3(s * _air_reach, 0, 0))
	# Ноги: та же плоскость, что и руки (вбок не уводим)
	_rotate_joint(PART_LEFT_LEG, Vector3(-s * 0.35, 0, 0))
	_rotate_joint(PART_RIGHT_LEG, Vector3(s * 0.2, 0, 0))
	_rotate_joint(PART_TORSO, Vector3.ZERO)


func _apply_head() -> void:
	if joints.has(PART_HEAD):
		var j: Node3D = joints[PART_HEAD]
		j.rotation.x = _head_pitch


func _rotate_joint(key: String, rot: Vector3) -> void:
	if not joints.has(key):
		return
	var j: Node3D = joints[key]
	j.rotation = rot


# Мгновенно вернуть нейтральную позу (например, при респавне).
func reset_pose() -> void:
	_walk_phase = 0.0
	_arm_swing = 0.0
	_leg_swing = 0.0
	_head_pitch = 0.0
	_air_reach = 1.75
	for key in joints:
		(joints[key] as Node3D).rotation = Vector3.ZERO


# Мировые позиции частей — для сетевой интерполяции/эффектов.
func part_position(key: String) -> Vector3:
	if not parts.has(key):
		return global_position
	return (parts[key] as MeshInstance3D).global_position


# Высота камеры (уровень глаз) относительно центра аватара.
#
# Считаем через part_center_local, а НЕ через head.position.y: меш лежит
# внутри шарнира, и его position — локальный для шарнира. Из-за этого
# камера оказывалась заметно ниже головы.
func eye_height() -> float:
	if parts.has(PART_HEAD):
		var head := parts[PART_HEAD] as MeshInstance3D
		if head != null and head.mesh != null:
			var h: float = head.mesh.get_aabb().size.y * head.scale.y
			return part_center_local(PART_HEAD).y + h * 0.5 - h * 0.15
	return height * 0.5


# Позиция центра части ОТНОСИТЕЛЬНО АВАТАРА (то есть относительно корня).
#
# Идём по цепочке родителей ВВЕРХ, но останавливаемся на root: сам корень
# несёт смещение модели (-ref_x/-ref_y/-ref_z), и добавлять его нельзя —
# координаты шарниров уже заданы в системе корня, где центр торса в нуле.
#
# Раньше цикл доходил до self и прибавлял root.position — из-за этого
# уровень глаз выходил отрицательным (-1.24 вместо +0.39), и камера
# первого лица оказывалась под игроком.
func part_center_local(key: String) -> Vector3:
	if not parts.has(key):
		return Vector3.ZERO
	var m := parts[key] as MeshInstance3D
	if m == null:
		return Vector3.ZERO
	var p := m.position
	var stop: Node = root if root != null else self
	var parent := m.get_parent()
	while parent != null and parent != stop and parent != self:
		if parent is Node3D:
			p += (parent as Node3D).position
		parent = parent.get_parent()
	return p


# Размер конкретной части тела (мировые габариты). Vector3.ZERO — нет части.
func part_size(key: String) -> Vector3:
	if not parts.has(key):
		return Vector3.ZERO
	var m := parts[key] as MeshInstance3D
	if m == null or m.mesh == null:
		return Vector3.ZERO
	return m.mesh.get_aabb().size * m.scale


# Габарит всего аватара (для капсулы коллизии).
#
# Меши лежат ВНУТРИ шарниров, поэтому их position — локальный для шарнира,
# а не для аватара. Складываем смещения по цепочке до корня (сам корень не
# считаем: он несёт мировой сдвиг модели, а нужны координаты аватара).
#
# global_position здесь не годится: риг строится ДО add_child, глобальные
# координаты ещё не посчитаны.
func body_size() -> Vector3:
	if parts.is_empty():
		return Vector3(0.6, 1.8, 0.6)
	var mn := Vector3(INF, INF, INF)
	var mx := Vector3(-INF, -INF, -INF)
	for key in parts:
		var m := parts[key] as MeshInstance3D
		if m == null or m.mesh == null:
			continue
		var sz: Vector3 = m.mesh.get_aabb().size * m.scale
		# Позиция меша ОТНОСИТЕЛЬНО АВАТАРА: складываем смещения по цепочке
		# шарнир -> меш, но НЕ доходим до корня — его смещение относится к
		# миру модели, а нам нужны координаты в системе аватара.
		var p := m.position
		var stop: Node = root if root != null else self
		var parent := m.get_parent()
		while parent != null and parent != stop and parent != self:
			if parent is Node3D:
				var p3 := parent as Node3D
				p += p3.position
				sz *= p3.scale
			parent = parent.get_parent()
		mn = mn.min(p - sz * 0.5)
		mx = mx.max(p + sz * 0.5)
	if mn.x == INF:
		return Vector3(0.6, 1.8, 0.6)
	return mx - mn


# ---------------------------------------------------------------- статика
# Разбор модели БЕЗ создания нод: нужно, чтобы узнать пропорции ДО спавна
# игрока (например, на какую высоту поднимать центр аватара).

# Расстояние от ЦЕНТРА ТОРСА до СТУПНЕЙ (положительное).
# 0.0 — модель не распознана (нет частей тела по именам).
static func measure_foot_offset(blocks: Array) -> float:
	var m := measure_model(blocks)
	return float(m.get("foot_offset", 0.0))


# Полный разбор пропорций. Возвращает:
#   foot_offset  — от центра торса до ступней (вниз, положительное);
#   head_offset  — от центра торса до макушки (вверх);
#   torso_size   — габариты торса (для радиуса капсулы).
static func measure_model(blocks: Array) -> Dictionary:
	var out := {"foot_offset": 0.0, "head_offset": 0.0, "torso_size": Vector3.ZERO}
	if blocks.is_empty():
		return out
	var bottom := INF
	var top := -INF
	var torso_y := 0.0
	var have_torso := false
	var torso_size := Vector3.ZERO
	for b in blocks:
		if typeof(b) != TYPE_DICTIONARY:
			continue
		var bd := b as Dictionary
		var key := str(bd.get("Name", "")).to_lower()
		if not _is_body_part_static(key):
			continue
		var y := float(bd.get("Y", 0.0))
		var h := float(bd.get("SizeY", 1.0))
		bottom = minf(bottom, y - h * 0.5)
		top = maxf(top, y + h * 0.5)
		if key == PART_TORSO:
			torso_y = y
			have_torso = true
			torso_size = Vector3(
				float(bd.get("SizeX", 1.0)),
				float(bd.get("SizeY", 1.0)),
				float(bd.get("SizeZ", 1.0))
			)
	if bottom == INF:
		return out
	# Без торса центром считаем середину фигуры
	if not have_torso:
		torso_y = (bottom + top) * 0.5
	out["foot_offset"] = maxf(torso_y - bottom, 0.0)
	out["head_offset"] = maxf(top - torso_y, 0.0)
	out["torso_size"] = torso_size
	return out


static func _is_body_part_static(key: String) -> bool:
	return key in [PART_HEAD, PART_TORSO, PART_LEFT_ARM, PART_RIGHT_ARM,
			PART_LEFT_LEG, PART_RIGHT_LEG]
