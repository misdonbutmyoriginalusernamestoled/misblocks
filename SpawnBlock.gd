extends Object
class_name SpawnBlock

# ==================== SpawnBlock.gd ====================
# Точка появления игрока: тонкая площадка с нанесённым сверху рисунком
# человечка. Игрок в игровом режиме появляется на первом по порядку
# SpawnBlock в мире.
#
# Форма — плоский бокс: ширина и длина равны единице, высота малая. Рисунок
# лежит на верхней грани отдельной плоскостью (как лицо у аватара), поэтому
# не растягивается и не зависит от материала блока.

const TEXTURE_DIR := "res://textures/"
const TEXTURE_NAME := "spawn"
const TEXTURE_EXT := ".png"

# Толщина площадки: блок «тонкий по высоте».
const THICKNESS := 0.1

# Зазор между верхней гранью и рисунком. Нужен, чтобы рисунок не совпадал
# с гранью пиксель-в-пиксель и не мерцал (z-fighting).
const DECAL_OFFSET := 0.006

# Порог «белизны»: пиксели светлее этого считаются фоном и становятся
# прозрачными. Рисунок чёрный на белом, поэтому порог высокий.
const WHITE_CUTOFF := 0.75

# Кэш текстур: обход 512x512 делается один раз, а не при каждом спавне.
static var _tex_cache: Dictionary = {}


# Меш площадки: единичный бокс, сплюснутый по высоте.
static func make_mesh() -> BoxMesh:
	var m := BoxMesh.new()
	m.size = Vector3(1.0, THICKNESS, 1.0)
	return m


# Коллизия — по той же сплюснутой коробке.
static func make_collision_shape() -> BoxShape3D:
	var s := BoxShape3D.new()
	s.size = Vector3(1.0, THICKNESS, 1.0)
	return s


# Текстура рисунка: белый фон -> прозрачность, линии остаются чёрными.
#
# Файл читается НАПРЯМУЮ (Image.load_from_file), а не через load(): нужна
# картинка ДО импортёра, в исходных пикселях, иначе VRAM-сжатие портит
# тонкие линии контура.
static func load_texture() -> Texture2D:
	if _tex_cache.has(TEXTURE_NAME):
		return _tex_cache[TEXTURE_NAME] as Texture2D
	var res_path := TEXTURE_DIR + TEXTURE_NAME + TEXTURE_EXT
	var abs_path := ProjectSettings.globalize_path(res_path)
	var img: Image = null
	if FileAccess.file_exists(abs_path):
		img = Image.load_from_file(abs_path)
	if img == null and ResourceLoader.exists(res_path):
		var src := load(res_path) as Texture2D
		if src != null:
			img = src.get_image()
	if img == null:
		push_warning("SpawnBlock: texture not found — " + res_path)
		return null
	img = img.duplicate() as Image
	img.convert(Image.FORMAT_RGBA8)
	var w := img.get_width()
	var h := img.get_height()
	for y in range(h):
		for x in range(w):
			var c := img.get_pixel(x, y)
			var lum := (c.r + c.g + c.b) / 3.0
			# Насколько пиксель НЕ белый: 0 — чистый белый, 1 — чёрный
			var ink := clampf((WHITE_CUTOFF - lum) / WHITE_CUTOFF, 0.0, 1.0)
			# Непрозрачность = исходная альфа × «чернильность». Так
			# обрабатываются и белый фон, и уже прозрачный фон с чёрным RGB.
			var out_a := c.a * ink
			if out_a <= 0.004:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
			else:
				img.set_pixel(x, y, Color(0, 0, 0, out_a))
	var tex := ImageTexture.create_from_image(img)
	_tex_cache[TEXTURE_NAME] = tex
	return tex


# Материал рисунка: без освещения, с прозрачностью, отсечение задних граней.
static func make_decal_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	# Рисунок участвует в буфере глубины: иначе он «всплывал» бы поверх
	# блоков, стоящих перед площадкой.
	mat.no_depth_test = false
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	mat.render_priority = 0
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	mat.albedo_texture = load_texture()
	return mat


# Накладывает рисунок на ВЕРХНЮЮ грань площадки.
#
# quad — квадратная плоскость со стороной, равной ширине блока: картинка
# 512x512 квадратная, и на квадратной грани не растягивается.
static func attach_decal(host: MeshInstance3D) -> MeshInstance3D:
	var quad := QuadMesh.new()
	var size := 1.0
	if host.mesh is BoxMesh:
		var b := host.mesh as BoxMesh
		# Сторона по МЕНЬШЕЙ из плановых сторон: рисунок должен помещаться
		# целиком и сохранять пропорции.
		size = minf(b.size.x, b.size.z)
	quad.size = Vector2(size, size)
	var decal := MeshInstance3D.new()
	decal.name = "Decal"
	decal.mesh = quad
	# PlaneMesh/QuadMesh смотрят в +Z, поэтому разворачиваем ЛИЦОМ ВВЕРХ:
	# поворот -90° вокруг X кладёт плоскость горизонтально.
	decal.rotation = Vector3(-PI / 2.0, 0, 0)
	decal.position = Vector3(0, THICKNESS * 0.5 + DECAL_OFFSET, 0)
	decal.material_override = make_decal_material()
	host.add_child(decal)
	return decal


# Ищет первый по порядку SpawnBlock в дереве мира.
#
# Обход идёт в том же порядке, в каком блоки лежат в списке мира, поэтому
# «первый созданный» определяется порядком загрузки. Возвращает узел
# MeshInstance3D с меткой spawn, либо null.
static func find_first_spawn(blocks: Array) -> MeshInstance3D:
	for b in blocks:
		if b != null and is_instance_valid(b) and b is MeshInstance3D:
			if str(b.get_meta("type", "")) == "SpawnBlock":
				return b
	return null
