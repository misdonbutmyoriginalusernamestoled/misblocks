extends Object
class_name SnapModes

# ==================== SnapModes.gd ====================
# Дополнительные режимы привязки (раздел Snap → Snap Settings).
#
# Основной режим (поле шага в тулбаре) двигает объект по узлам сетки. Этот
# модуль добавляет привязку К ДРУГИМ ОБЪЕКТАМ — так блоки стыкуются между
# собой без зазоров и без ручной подгонки координат.
#
# Три независимых режима, каждый можно включить отдельно:
#
#   slope  — ПРИВЯЗКА ПО НАКЛОНАМ. Блок ложится на наклонную поверхность
#            (клин) и повторяет её угол.
#   edge   — ПРИВЯЗКА ПО КРАЯМ. Края блока стыкуются с краями соседних
#            блоков: двигаешь — блок «прилипает» грань к грани.
#   length — ПРИВЯЗКА ПО ДЛИНЕ. Во время ресайза размер копируется у
#            ближайшего блока — как только размер совпал, привязка
#            отпускает и дальше ресайзишь свободно.
#
# Модуль статический (как Units/Settings): значения читаются без создания
# экземпляра, а настройки переживают перезапуск через ConfigFile.

const CONFIG_PATH := "user://settings.cfg"
const SECTION := "snap"

# Режимы привязки К ОБЪЕКТАМ — ПО УМОЛЧАНИЮ ВЫКЛЮЧЕНЫ.
#
# Раньше все три были включены. Каждый кадр перетаскивания это:
#   * обход ВСЕХ блоков мира (для каждого двигаемого блока отдельно);
#   * проверка объёмных пересечений и граней с каждым соседом.
# На сцене с десятками блоков это давало заметные лаги — особенно при
# попытке засунуть объект внутрь другого, когда привязка срабатывала
# постоянно.
#
# Теперь работает только СЕТКА (поле Snap в тулбаре) — предсказуемо и
# быстро. Привязка к краям/склонам/длинам включается ЯВНО через
# snap_to_objects_enabled (см. Settings) и по умолчанию не мешает.
static var slope_enabled := false
static var edge_enabled := true
static var length_enabled := false

# ГЛАВНЫЙ ПЕРЕКЛЮЧАТЕЛЬ «прилипание к объектам».
#
# false — работает только привязка к сетке (по умолчанию).
# true  — дополнительно включаются режимы, отмеченные выше.
# Проверяется в MoveTool/ResizeTool перед обращением к snap_edge и пр.,
# поэтому при false тяжёлый обход соседей НЕ ВЫПОЛНЯЕТСЯ вовсе.
static var snap_to_objects_enabled := true

# Допуск привязки в метрах: на каком расстоянии блок считается «соседним».
# 0.12 м — примерно 12 см: на глаз стык выглядит прилипшим, но блок не
# цепляется к далёким объектам.
static var tolerance := 0.25

# Допуск по углу для наклонов (градусы): насколько угол грани должен
# совпасть с углом блока, чтобы наклон считался подходящим.
static var slope_angle_tolerance := 6.0

# Допуск привязки размера при ресайзе (метры): насколько размер должен
# быть близок к размеру соседа, чтобы «прилипнуть» к нему ровно.
# 0.06 м — 6 см: тянёшь ручку, размер подходит к чужому — цепляется.
static var length_tolerance := 0.06

static var _loaded := false


# Читаем настройки ОДИН РАЗ при первом обращении к скрипту.
#
# ВАЖНО: _ensure_loaded() вызывается только из get_mode/set_mode, а сами
# режимы (SnapModes.edge_enabled и т.д.) читаются НАПРЯМУЮ из MoveTool и
# ResizeTool. Без этого вызова сохранённые настройки из файла не попадали
# бы в статические поля — режимы «не работали», хотя флажки в меню стоят.
static func _static_init() -> void:
	_ensure_loaded()


static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) != OK:
		return
	# ГЛАВНЫЙ ФЛАГ ЧИТАЕТСЯ ПЕРВЫМ.
	#
	# В старых файлах настроек лежит edge_enabled=true (режимы когда-то
	# были включены по умолчанию). Прилипание к объектам теперь отдельная
	# опция и по умолчанию ВЫКЛЮЧЕНА, поэтому без явной записи в конфиге
	# флаг остаётся false — и режимы не включаются сами.
	#
	# Это же убирает лаги: при false MoveTool/ResizeTool не обходят соседей.
	# v2: привязка к краям теперь включена по умолчанию. Старые файлы
	# хранят snap_to_objects_enabled=false (режим когда-то гасили из-за
	# лагов), поэтому читаем НОВЫЙ ключ, а старый остаётся совместимым.
	snap_to_objects_enabled = bool(cfg.get_value(
			SECTION, "snap_to_objects_v2", true))
	slope_enabled = bool(cfg.get_value(SECTION, "slope_enabled_v2", false))
	edge_enabled = bool(cfg.get_value(SECTION, "edge_enabled_v2", true))
	length_enabled = bool(cfg.get_value(SECTION, "length_enabled_v2", false))
	# Если прилипание к объектам выключено — гасим и режимы, даже если в
	# конфиге они записаны как включённые.
	if not snap_to_objects_enabled:
		slope_enabled = false
		edge_enabled = false
		length_enabled = false


# Включает/выключает режим и сохраняет выбор в файл настроек.
#   mode — "slope" | "edge" | "length"
static func set_mode(mode: String, enabled: bool) -> void:
	_ensure_loaded()
	match mode:
		"slope":
			slope_enabled = enabled
		"edge":
			edge_enabled = enabled
		"length":
			length_enabled = enabled
	var cfg := ConfigFile.new()
	cfg.load(CONFIG_PATH)
	cfg.set_value(SECTION, mode + "_enabled", enabled)
	cfg.set_value(SECTION, mode + "_enabled_v2", enabled)
	cfg.save(CONFIG_PATH)


static func get_mode(mode: String) -> bool:
	_ensure_loaded()
	match mode:
		"slope":
			return slope_enabled
		"edge":
			return edge_enabled
		"length":
			return length_enabled
	return false


# ВКЛЮЧЕНИЕ/ВЫКЛЮЧЕНИЕ ПРИЛИПАНИЯ К ОБЪЕКТАМ (главный переключатель).
#
# Когда включено — активируются все три режима (склоны, края, длина) и
# Move/Resize начинают обходить соседей. Когда выключено — работает только
# сетка, и тяжёлый обход не выполняется вовсе (это и убирает лаги).
#
# Выбор сохраняется в файл настроек, поэтому переживает перезапуск.
static func set_snap_to_objects(enabled: bool) -> void:
	_ensure_loaded()
	snap_to_objects_enabled = enabled
	slope_enabled = enabled
	edge_enabled = enabled
	length_enabled = enabled
	var cfg := ConfigFile.new()
	cfg.load(CONFIG_PATH)
	cfg.set_value(SECTION, "snap_to_objects_enabled", enabled)
	cfg.set_value(SECTION, "snap_to_objects_v2", enabled)
	cfg.set_value(SECTION, "slope_enabled", enabled)
	cfg.set_value(SECTION, "edge_enabled", enabled)
	cfg.set_value(SECTION, "edge_enabled_v2", enabled)
	cfg.set_value(SECTION, "length_enabled", enabled)
	cfg.save(CONFIG_PATH)


static func is_snap_to_objects() -> bool:
	_ensure_loaded()
	return snap_to_objects_enabled


# ==================== ПРИВЯЗКА ПО КРАЯМ ====================

# Заполняет ли форма свой AABB целиком (то есть «коробка» ли это).
#
# Для Cube/SpawnBlock/SeatBlock AABB совпадает с реальной геометрией, и
# привязка по верхней/нижней грани корректна. У клина (Wedge), тора,
# сферы и цилиндра AABB включает ПУСТОЕ пространство: «верх» коробки
# клина существует только на задней кромке, а спереди под наклонной
# плоскостью места полно. Из-за этого блок, который двигали в проём рядом
# с клином, «подпрыгивал» на невидимый верх AABB — выглядело как
# привязка к несуществующей щели.
static func _shape_is_box(shape: String) -> bool:
	return shape == "" or shape == "Cube" or shape == "SpawnBlock" \
			or shape == "SeatBlock" or shape == "Block"


# Полу-размеры блока ПО МИРОВЫМ ОСЯМ с учётом поворота.
#
# Раньше привязка использовала `scale * 0.5`, то есть локальные размеры.
# У повёрнутого клина это давало совсем другие числа: клин в проекте
# повёрнут на 90° вокруг Y, его локальные полуоси (0.5, 0.07, 0.05), а
# мировые — (0.05, 0.07, 0.5). Привязка по X опиралась на 0.5 вместо
# 0.05 и «приклеить» тонкий край к боку соседа было невозможно —
# блок останавливался почти в полуметре от цели.
#
# `global_transform.basis.abs()` даёт масштаб с учётом поворота и
# родительских трансформов, `mesh AABB` — реальные полу-габариты формы.
static func world_half(block: Node3D) -> Vector3:
	if block == null or not is_instance_valid(block):
		return Vector3.ZERO
	var size := Vector3.ONE
	if block is MeshInstance3D:
		var mi := block as MeshInstance3D
		var aabb: AABB = mi.get_aabb()
		if aabb.size.length_squared() > 0.0:
			size = aabb.size
	var h: Vector3 = size * 0.5
	var b: Basis = block.global_transform.basis
	# Мировой AABB повёрнутой коробки: сумма модулей вкладов каждой
	# локальной полуоси. b.x/y/z — локальные оси в мировых координатах.
	return Vector3(
			absf(b.x.x) * h.x + absf(b.y.x) * h.y + absf(b.z.x) * h.z,
			absf(b.x.y) * h.x + absf(b.y.y) * h.y + absf(b.z.y) * h.z,
			absf(b.x.z) * h.x + absf(b.y.z) * h.y + absf(b.z.z) * h.z)


# ВЫТАЛКИВАНИЕ БЛОКА НАВЕРХ, ЧТОБЫ ОН НЕ ОКАЗАЛСЯ ВНУТРИ СОСЕДА.
#
# Причина бага «модель проваливается в блок»: горизонтальная привязка
# (snap_edge по X/Z) двигает блок ВПЛОТНУЮ к соседу, а высота Y при этом
# остаётся той, куда её притащила мышь. Если по Y блоки перекрывались,
# после сдвига он оказывался ВНУТРИ соседа — визуально «утоплен в блок».
#
# Здесь проверяем объёмное пересечение с каждым соседом: если блоки
# перекрываются по X и Z, поднимаем двигаемый блок так, чтобы его низ лёг
# на ВЕРХ соседа. Это и есть «касаться поверхности», а не тонуть в ней.
#
# candidate — позиция центра двигаемого блока (после привязки по X/Z).
# half      — половина размера двигаемого блока.
# others    — массив {block, position, half, shape} соседей.
# moving_shape — тип двигаемой формы. Если это не коробка (клин и т.п.),
#               AABB тоже обманчив, и «выталкивание» не выполняем.
#
# Возвращает скорректированную координату Y.
static func avoid_inside(candidate: Vector3, half: Vector3,
		others: Array, moving_shape: String = "Cube") -> float:
	if not _shape_is_box(moving_shape):
		return candidate.y
	var y: float = candidate.y
	var my_top: float = y + half.y
	for entry in others:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var d := entry as Dictionary
		# НЕ-коробки пропускаем: их AABB не соответствует геометрии.
		if not _shape_is_box(str(d.get("shape", "Cube"))):
			continue
		var pos: Vector3 = d.get("position", Vector3.ZERO)
		var ohalf: Vector3 = d.get("half", Vector3.ZERO)
		# Пересечение по X и Z с небольшим допуском. Если блоки стоят
		# ровно встык (край в край), перекрытия нет — поднимать не нужно.
		var overlap_x: bool = absf(candidate.x - pos.x) < (half.x + ohalf.x - 0.02)
		var overlap_z: bool = absf(candidate.z - pos.z) < (half.z + ohalf.z - 0.02)
		if not (overlap_x and overlap_z):
			continue
		var other_bottom: float = pos.y - ohalf.y
		var other_top: float = pos.y + ohalf.y
		# Блок уже стоит ПОД соседом (или на нём) — не трогаем
		if my_top <= other_bottom + 0.001:
			continue
		# Блок ниже верха соседа — значит, он внутри. Поднимаем на верх.
		if y - half.y < other_top - 0.001:
			var lifted: float = other_top + half.y
			if lifted > y:
				y = lifted
	return y

# Подбирает позицию по оси axis так, чтобы грань двигаемого блока СТЫКОВАЛАСЬ
# с гранью ближайшего соседнего блока.
#
# candidate — позиция центра блока (уже с учётом драга).
# half      — половина размера двигаемого блока.
# others    — массив {block, position, half} соседей (текущие позиции).
#
# Возвращает скорректированнуию координату по оси (X или Z).
#
# Логика: у соседа две грани (min и max). Двигаемый блок может прилипнуть
# своей гранью к любой из них: своя min к чужой max и наоборот. Выбираем
# ближайшее совпадение, если оно в пределах допуска.
#
# ВАЖНО: сосед проверяется только если блоки РЯДОМ по двум другим осям.
# Без этого блок «прилипал» к случайному объекту на другом конце карты,
# у которого просто совпала одна координата — выглядело как странная
# привязка на ровном месте.
static func _near_on_other_axes(candidate: Vector3, half: Vector3,
		pos: Vector3, ohalf: Vector3, axis: int, tol: float) -> bool:
	for a in [0, 1, 2]:
		if a == axis:
			continue
		var reach: float = half[a] + ohalf[a] + tol
		if absf(candidate[a] - pos[a]) > reach:
			return false
	return true


static func snap_edge(candidate: Vector3, half: Vector3, axis: int,
		others: Array, tol: float) -> float:
	# ВСЕ переменные с ЯВНЫМ типом: индексация Vector3 по [axis] и элементы
	# массивов возвращают Variant, поэтому `var x := ...` не выводит тип и
	# компиляция падает с «Cannot infer the type».
	var value: float = candidate[axis]
	var my_half: float = half[axis]
	var best: float = value
	var best_dist: float = tol
	for entry in others:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var d := entry as Dictionary
		var pos: Vector3 = d.get("position", Vector3.ZERO)
		var ohalf: Vector3 = d.get("half", Vector3.ZERO)
		var other_half: float = ohalf[axis]
		var pos_axis: float = pos[axis]
		if not _near_on_other_axes(candidate, half, pos, ohalf, axis, tol):
			continue
		# Проверяем обе грани каждого соседа
		for edge in [pos_axis - other_half, pos_axis + other_half]:
			var edge_f: float = edge
			# Своя грань = value ± my_half; подгоняем так, чтобы совпала
			var snapped_min: float = edge_f + my_half   # своей min-гранью к чужой
			var snapped_max: float = edge_f - my_half   # своей max-гранью к чужой
			for cand in [snapped_min, snapped_max]:
				var cand_f: float = cand
				var dist: float = absf(cand_f - value)
				if dist < best_dist:
					best_dist = dist
					best = cand_f
	return best


# То же по ВЫСОТЕ (Y): блок ставится НА верхнюю грань соседа.
static func snap_vertical(candidate: Vector3, half: Vector3,
		others: Array, tol: float) -> float:
	var value: float = candidate.y
	var my_half: float = half.y
	var best: float = value
	var best_dist: float = tol
	for entry in others:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var d := entry as Dictionary
		# У клина/тора/сферы верх AABB — не реальная поверхность.
		if not _shape_is_box(str(d.get("shape", "Cube"))):
			continue
		var pos: Vector3 = d.get("position", Vector3.ZERO)
		var ohalf: Vector3 = d.get("half", Vector3.ZERO)
		# Ставим на соседа только если он под/над блоком, а не в стороне.
		if not _near_on_other_axes(candidate, half, pos, ohalf, 1, tol):
			continue
		# Верх соседа
		var top: float = pos.y + ohalf.y
		var cand: float = top + my_half
		var dist: float = absf(cand - value)
		if dist < best_dist:
			best_dist = dist
			best = cand
		# Низ соседа: блок повисает под ним
		var bottom: float = pos.y - ohalf.y
		var cand_b: float = bottom - my_half
		var dist_b: float = absf(cand_b - value)
		if dist_b < best_dist:
			best_dist = dist_b
			best = cand_b
	return best


# ==================== ПРИВЯЗКА ПО ДЛИНЕ (ресайз) ====================

# Подбирает размер по оси axis, копируя его у БЛИЖАЙШЕГО блока, если
# текущий размер к нему близок.
#
# size      — текущий вектор размера (уже после изменения ручкой).
# axis      — 0 = X, 1 = Y, 2 = Z.
# others    — массив {block, position, half} соседей.
# tol       — допуск: насколько меньше размера соседа ещё «прилипаем».
#
# Возвращает новое значение размера по этой оси.
#
# Принцип: как только размер в пределах допуска равен размеру соседа, мы
# фиксируем ровно его значение. Потянешь дальше — размер выйдет из допуска
# и привязка ОТПУСТИТ, ресайз продолжается свободно.
static func snap_length(size: Vector3, axis: int, others: Array,
		tol: float) -> float:
	var value: float = size[axis]
	var best: float = value
	var best_dist: float = tol
	for entry in others:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var d := entry as Dictionary
		var ohalf: Vector3 = d.get("half", Vector3.ZERO)
		var other_size: float = ohalf[axis] * 2.0
		if other_size <= 0.0001:
			continue
		var dist: float = absf(other_size - value)
		if dist < best_dist:
			best_dist = dist
			best = other_size
	return best


# ==================== ПРИВЯЗКА ПО НАКЛОНАМ ====================

# Подбирает ПОВОРОТ блока под наклон ближайшего соседа.
#
# Работает по принципу «ближайший наклонный блок рядом»: если под нижней
# гранью двигаемого блока оказывается наклонная поверхность (клин), блок
# повторяет её угол.
#
# near_entry — {block, position, half} ближайшего соседа (может быть {})
# current_rot — текущий поворот блока
# axis — ось поворота (0=X, 1=Y, 2=Z)
#
# Возвращает скорректированный поворот. Если сосед не наклонный — поворот
# не меняется.
static func snap_slope_rotation(current_rot: Vector3, near_entry: Dictionary,
		tol_deg: float) -> Vector3:
	if near_entry.is_empty():
		return current_rot
	var rot: Vector3 = near_entry.get("rotation", Vector3.ZERO)
	# Берём наклон только по X и Z (Y — это поворот вокруг вертикали, к
	# склону отношения не имеет).
	for axis_v in [0, 2]:
		var axis: int = axis_v
		var near_angle: float = rad_to_deg(rot[axis])
		var my_angle: float = rad_to_deg(current_rot[axis])
		# Нормализуем к (-180, 180]
		near_angle = fposmod(near_angle + 180.0, 360.0) - 180.0
		my_angle = fposmod(my_angle + 180.0, 360.0) - 180.0
		# Малые наклоны не считаем: пол/обычный блок = не склон
		if absf(near_angle) < 1.0:
			continue
		var diff: float = absf(near_angle - my_angle)
		if diff <= tol_deg:
			var out: Vector3 = current_rot
			if axis == 0:
				out.x = deg_to_rad(near_angle)
			else:
				out.z = deg_to_rad(near_angle)
			return out
	return current_rot
