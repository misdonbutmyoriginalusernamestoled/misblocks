extends RefCounted
class_name Materials

# ==================== Materials.gd ====================
# Материалы блоков (как Material в Roblox Studio). Базовые материалы —
# с простыми текстурами из res://textures/ (тинятся цветом блока через
# albedo_texture * albedo_color), Glass/Neon — только встроенные средства.
#
# Текстуры проецируются триангулярно в МИРОВЫХ координатах с единым тайлом
# ~1x1 м для ВСЕХ блоков (как сетка студа в Roblox): соседние блоки
# показывают продолжение одного и того же узора — швов между блоками нет.
#
# Bricks (кирпич) — цветной кирпич + НЕЙТРАЛЬНЫЙ раствор. Движок «склеивает»
# две PNG в одну запечённую текстуру: textures/bricks.png (кирпичи) и
# textures/bricks_mortar.png (белое = раствор). Раствор рисуется фиксированным
# серым, кирпич — с текущим цветом блока; получается ОДИН albedo_texture
# без шейдеров. Пока маски нет — кирпич просто тинтуется целиком (fallback).

# Порядок важен: используется и в панели свойств, и в скриптах.
const LIST := [
	"Plastic",
	"Smooth",
	"Concrete",
	"Bricks",
	"Wood",
	"Grass",
	"Wool",
	"Granite",
	"Dried Mud",
	"Platform Edge Line",
	"Glass",
	"Neon",
]

# Файл текстуры для текстурных материалов (путь от res://).
const TEXTURE_FILES := {
	"Plastic": "textures/plastic.png",
	"Concrete": "textures/concrete.png",
	"Bricks": "textures/bricks.png",
	"Wood": "textures/wood.png",
	"Grass": "textures/grass.png",
	"Wool": "textures/wool.png",
	"Granite": "textures/granite.png",
	"Dried Mud": "textures/dried mud.png",
	"Platform Edge Line": "textures/platform edge line.png",
}

# Маска раствора для кирпича (белое = раствор). Отдельный файл, чтобы
# раствор оставался нейтральным при любой окраске кирпича.
const MORTAR_FILES := {
	"Bricks": "textures/bricks_mortar.png",
}

# Масштаб тайла для отдельных материалов: 1.0 = один тайл на метр.
# Новые крупные текстуры (гранит, сухая грязь, кромка платформы) имеют
# мелкий рисунок, поэтому на блоке они выглядят «сыпью». 0.5 = один тайл
# на 2 метра, 0.35 — примерно на 2.9 метра.
const TEXTURE_SCALE := {
	"Granite": 0.5,
	"Dried Mud": 0.5,
	"Platform Edge Line": 0.35,
}

# Цвет раствора кирпичей (фиксированный, не тинтуется)
const BRICK_MORTAR_COLOR := Color(0.72, 0.71, 0.68)

# Применяет параметры материала. Возвращает материал для установки на блок.
#
# plain = true — БЕЗ ТЕКСТУРЫ: только цвет и параметры поверхности.
# Нужно для частей аватара: мелкие детали (рука 0.075 м) с тайлом на метр
# превращаются в рябь, а крупный узор выглядит грубо. Тело персонажа
# должно быть гладким, поэтому текстуру материала к нему не применяем.
static func apply(mat: BaseMaterial3D, name: String, block_size: Vector3 = Vector3.ONE,
		plain: bool = false) -> Material:
	if plain:
		# Только параметры поверхности, albedo_texture не трогаем
		_apply_surface_params(mat, name)
		return mat
	var tex_path: String = "res://" + str(TEXTURE_FILES.get(name, ""))
	if name == "Bricks":
		var mortar_path: String = "res://" + str(MORTAR_FILES.get(name, ""))
		if ResourceLoader.exists(tex_path) and ResourceLoader.exists(mortar_path):
			# Склейка двух текстур в одну (кирпич с тинтом + нейтральный раствор)
			_bake_bricks(mat, load(tex_path), load(mortar_path), block_size)
			return mat
	# Обычные материалы: текстура + триангулярная проекция
	if tex_path != "res://" and ResourceLoader.exists(tex_path):
		mat.albedo_texture = load(tex_path)
		_set_triplanar_world(mat, block_size, name)
	_apply_surface_params(mat, name)
	return mat


# Параметры поверхности материала (блик, шероховатость, эмиссия).
# Вынесены отдельно, потому что вызываются и с текстурой, и без неё
# (plain-режим для частей аватара).
static func _apply_surface_params(mat: BaseMaterial3D, name: String) -> void:
	# Классический Roblox: у пластика есть лёгкий блик, но не «мокрый»
	# металлический. Раньше блики давали белые пятна ЛАМПЫ-шарики; шарики
	# убраны, поэтому теперь включаем умеренный specular.
	mat.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
	mat.metallic = 0.0
	mat.metallic_specular = 0.0
	match name:
		"Smooth":
			# Гладкая поверхность без текстуры (чистый цвет, мягкий блик)
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			mat.metallic = 0.0
			mat.roughness = 0.12
			mat.metallic_specular = 0.7
		"Concrete":
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			mat.metallic = 0.0
			mat.roughness = 1.0
			mat.metallic_specular = 0.0
		"Bricks":
			# Fallback без маски: текстура тинтуется целиком
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			mat.metallic = 0.0
			mat.roughness = 0.95
			mat.metallic_specular = 0.1
		"Wood":
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			mat.metallic = 0.0
			mat.roughness = 0.9
			mat.metallic_specular = 0.2
		"Grass":
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			mat.metallic = 0.0
			mat.roughness = 1.0
			mat.metallic_specular = 0.0
		"Wool":
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			mat.metallic = 0.0
			mat.roughness = 1.0
			mat.metallic_specular = 0.0
		"Granite":
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			mat.metallic = 0.0
			mat.roughness = 0.82
			mat.metallic_specular = 0.18
		"Dried Mud":
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			mat.metallic = 0.0
			mat.roughness = 1.0
			mat.metallic_specular = 0.0
		"Platform Edge Line":
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			mat.metallic = 0.0
			mat.roughness = 0.72
			mat.metallic_specular = 0.28
		"Glass":
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			mat.metallic = 0.0
			mat.roughness = 0.05
			mat.metallic_specular = 1.0
		"Neon":
			# Светящийся материал: эмиссия цвета блока — блок «светится» сам.
			# Энергия 2.5 > HDR-порога glow (1.0), поэтому вокруг блока
			# появляется настоящий ореол свечения (см. Materials.enable_glow).
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			mat.metallic = 0.0
			mat.roughness = 0.35
			mat.metallic_specular = 0.2
			mat.emission_enabled = true
			mat.emission = mat.albedo_color
			mat.emission_energy_multiplier = 2.5
		"Metal": # legacy: старые проекты, в списке больше нет
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			mat.metallic = 1.0
			mat.roughness = 0.35
			mat.metallic_specular = 1.0
		"SmoothPlastic": # legacy
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			mat.metallic = 0.0
			mat.roughness = 0.3
			mat.metallic_specular = 0.5
		_: # Plastic и всё неизвестное
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			mat.metallic = 0.0
			mat.roughness = 0.8
			mat.metallic_specular = 0.5
	# Ограничиваем силу блика: полные 0.5–1.0 дают заметные белые пятна
	# на солнце, а нам нужен мягкий пластиковый отблеск.
	if mat.metallic_specular > 0.3:
		mat.metallic_specular = 0.3

# Проверка, что имя — известный материал (для скриптов и панели)
static func is_valid(name: String) -> bool:
	return LIST.has(name)

# Глобальный Glow (bloom) ОТКЛЮЧЁН по требованию: он заставлял «светиться»
# всё подряд (ручки, поверхности, солнце). Свечение Neon обеспечивается
# эмиссией материала + локальной лампой OmniLight на самом блоке, поэтому
# bloom не нужен. Функция оставлена для ручного включения при желании.
static func enable_glow(env: Environment) -> void:
	if env == null:
		return
	env.glow_enabled = false

# Триангулярная проекция текстуры: узор едет ВМЕСТЕ с блоком и НЕ растягивается.
#
# ПОЧЕМУ НЕ МИРОВАЯ ПРОЕКЦИЯ. uv1_world_triplanar привязывает узор к мировым
# координатам: при перемещении блока текстура остаётся на месте и «съезжает»
# по грани, будто движется сам материал.
#
# ПОЧЕМУ НЕ ПРОСТО ЛОКАЛЬНАЯ. Меш у всех блоков ЕДИНИЧНЫЙ (BoxMesh размером
# 1), а реальный размер задаётся через block.scale. Локальные UV всегда идут
# 0..1 и о масштабе не знают — поэтому у блока 3x1x1 текстура РАСТЯГИВАЛАСЬ
# в три раза.
#
# РЕШЕНИЕ. Проекция локальная (узор привязан к блоку), но uv1_scale
# домножается на размер блока: тайл остаётся ~1 метр независимо от размера.
# Узор едет с блоком И сохраняет масштаб.
static func _set_triplanar_world(mat: BaseMaterial3D, block_size: Vector3 = Vector3.ONE,
		material_name: String = "") -> void:
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = false
	# Размер блока не может быть нулевым: деление/умножение на ноль даёт
	# вырожденную матрицу UV и текстуру-«кашу».
	var sx: float = maxf(absf(block_size.x), 0.001)
	var sy: float = maxf(absf(block_size.y), 0.001)
	var sz: float = maxf(absf(block_size.z), 0.001)
	# Один тайл на метр по каждой оси, с поправкой TEXTURE_SCALE для
	# крупных материалов. У блока 3x1x1 при scale=1 — три тайла по X.
	var tile: float = float(TEXTURE_SCALE.get(material_name, 1.0))
	mat.set_meta("mb_texture_scale", tile)
	mat.uv1_scale = Vector3(sx, sy, sz) * tile
	# Имя из Godot 3.x — triplanar_sharpness — в Godot 4 не существует:
	# движок писал «remapped parameter not found» и на КАЖДОМ применении
	# материала уходил в перепаковку параметров. В Godot 4 свойство
	# называется uv1_triplanar_sharpness.
	mat.uv1_triplanar_sharpness = 4.0
	# Анизотропная фильтрация: земля/трава под острым углом не «плывёт»
	# и не мерцает вдалеке (мипмапы включаются на импорте текстур —
	# textures/*.png.import, mipmaps/generate=true).
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC

# Обновляет масштаб текстуры у УЖЕ созданного материала.
#
# Нужно при РЕСАЙЗЕ: uv1_scale задаётся один раз при создании материала, а
# размер блока потом меняется. Без пересчёта текстура растягивается или
# сжимается вместе с блоком.
#
# Возвращает true, если материал текстурированный и был обновлён.
static func refresh_uv_scale(mat: Material, block_size: Vector3) -> bool:
	if mat == null or not (mat is BaseMaterial3D):
		return false
	var m := mat as BaseMaterial3D
	if not m.uv1_triplanar or m.albedo_texture == null:
		return false
	var sx: float = maxf(absf(block_size.x), 0.001)
	var sy: float = maxf(absf(block_size.y), 0.001)
	var sz: float = maxf(absf(block_size.z), 0.001)
	var tile: float = float(m.get_meta("mb_texture_scale", 1.0))
	m.uv1_scale = Vector3(sx, sy, sz) * tile
	return true


# КЕШ ЗАПЕЧЁННЫХ КИРПИЧЕЙ: цвет -> ImageTexture.
#
# _bake_bricks обходит КАЖДЫЙ пиксель текстуры (256x256 = 65 536 шагов) и
# заново генерирует мипмапы. При движении ползунка прозрачности или смене
# цвета это вызывалось на каждый пиксель движения мыши и давало фриз.
#
# Запекание зависит ТОЛЬКО от цвета (тинт) и размера блока — его и кэшируем.
# При повторной установке того же цвета текстура берётся готовая.
static var _bricks_cache: Dictionary = {}
# Ограничение размера кеша: при переборе цветов он не должен расти вечно
const BRICKS_CACHE_MAX := 64

# «Склейка» кирпича и маски раствора в одну запечённую текстуру:
#   раствор (по маске) -> фиксированный серый,
#   кирпич -> текстура * текущий цвет блока.
# albedo_color после запекания белый — двойного тинта нет.
static func _bake_bricks(mat: BaseMaterial3D, brick_tex: Texture2D, mortar_tex: Texture2D,
		block_size: Vector3 = Vector3.ONE) -> void:
	var tint := mat.albedo_color
	var alpha := tint.a
	# Ключ кеша: цвет + размер (uv1_scale зависит от размера)
	var key := "%s|%.3f,%.3f,%.3f" % [
		tint.to_html(true),
		block_size.x, block_size.y, block_size.z]
	var cached = _bricks_cache.get(key)
	if cached is ImageTexture:
		mat.albedo_texture = cached
		mat.albedo_color = Color(1, 1, 1, alpha)
		_set_triplanar_world(mat, block_size)
		return
	var img: Image = (brick_tex.get_image() as Image).duplicate()
	var mask: Image = mortar_tex.get_image()
	var w := mini(img.get_width(), mask.get_width())
	var h := mini(img.get_height(), mask.get_height())
	var mr := BRICK_MORTAR_COLOR
	for y in range(h):
		for x in range(w):
			var m: float = mask.get_pixel(x, y).r
			var p: Color = img.get_pixel(x, y)
			img.set_pixel(x, y, Color(
				p.r * tint.r * (1.0 - m) + mr.r * m,
				p.g * tint.g * (1.0 - m) + mr.g * m,
				p.b * tint.b * (1.0 - m) + mr.b * m,
				alpha
			))
	# Мипмапы: ImageTexture без них мерцает/«сыпется» на дальних блоках
	img.generate_mipmaps()
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	# Кеш не должен расти бесконечно: чистим при переполнении
	if _bricks_cache.size() >= BRICKS_CACHE_MAX:
		_bricks_cache.clear()
	_bricks_cache[key] = tex
	mat.albedo_texture = tex
	mat.albedo_color = Color(1, 1, 1, alpha)
	_set_triplanar_world(mat, block_size)
