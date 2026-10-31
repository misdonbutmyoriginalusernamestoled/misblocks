extends CharacterBody3D

# ==================== Player.gd ====================
# Игровой персонаж: модель-аватар (AvatarRig) + физика + камера.
#
# МОДЕЛЬ берётся в таком порядке:
#   1) блок/модель с именем "Player" в загруженном мире;
#   2) файл res://Player.mbproj;
#   3) встроенная заглушка (простая фигурка), если ничего не найдено.
#
# ВИД КАМЕРЫ переключается клавишей V:
#   * третье лицо (по умолчанию) — камера за спиной, аватар виден;
#   * первое лицо — камера на уровне глаз.
# В первом лице модель скрывается, чтобы не загораживать обзор.
#
# Слои: персонаж = 2, коллизии — только блоки мира (слой 1).

const AvatarRigScript = preload("res://AvatarRig.gd")
const Materials = preload("res://Materials.gd")
# Сиденье: геометрия посадки (высота, толщина площадки)
const SeatBlock = preload("res://SeatBlock.gd")

const SPEED = 6.0
const RUN_MULT := 1.7          # Shift — бег
const JUMP_VELOCITY = 5.5
# Чувствительность мыши в ШУТЕРСКОМ режиме (lock / первое лицо).
const MOUSE_SENS := 0.0009
# Чувствительность ОРБИТЫ (облёт персонажа удержанием ПКМ).
const ORBIT_SENS := 0.0012
const GRAVITY = 18.0

# --- камера ---
const THIRD_PERSON_HEIGHT := 1.9
const CAM_SMOOTH := 12.0

# ЗУМ КОЛЕСОМ МЫШИ заменяет переключение первого лица.
#
# cam_zoom — текущая дистанция камеры. Камера отходит на неё, но не дальше
# ZOOM_MAX. На ZOOM_FIRST_PERSON камера входит внутрь головы — получается
# вид от первого лица. Плавно, без отдельной клавиши.
const ZOOM_MIN := 3.0          # минимальный отлёт (обычный вид)
const ZOOM_MAX := 12.0         # максимальный отлёт
const ZOOM_STEP := 0.8         # шаг колеса
const ZOOM_DEFAULT := 4.2      # стартовая дистанция
# Ближе этого значения камера считается «в голове» — первое лицо
const ZOOM_FIRST_PERSON := 0.6
# ПРЕДЕЛ ОБЛЁТА больше не нужен: облёт полный (360°), а от «упора в лицо»
# защищает рост дистанции — см. _orbit_distance_factor.
# Насколько камера отходит дальше на противоположной стороне (180°):
# 0.8 -> дистанция ×1.8, герой виден целиком со стороны.
const ORBIT_ZOOM := 0.8
# Скорость ДОВОРОТА ТЕЛА в lock-режиме (рад/с на 1 рад разницы).
# Мгновенный поворот выглядел рывком, поэтому тело догоняет цель плавно.
const BODY_TURN_SPEED := 14.0
# ПОДЪЁМ НА СТУПЕНЬКИ (см. _try_step_up):
#
# 0.4 м — предел шага. Блоки 0.5 м и выше требуют прыжка: раньше стояло
# 0.6, и игрок «взбирался» на полуметровые блоки как по лестнице.
const STEP_MAX := 0.4
const STEP_REACH := 0.4        # насколько далеко вперёд щупаем
# ПОРОГ АНИМАЦИИ ПАДЕНИЯ: пока тело пролетело меньше этого, поза падения
# не включается — играет обычная стойка/ходьба. Иначе сход со ступеньки
# или бордюра выглядел как падение с высоты.
#
# 20 см: стыки блоков и микро-перепады игнорируются, а настоящее падение
# с высоты включает позу.
const FALL_MIN_HEIGHT := 0.2
# ВРЕМЯ В ВОЗДУХЕ, после которого поза полёта держится гарантированно.
# Закрывает «мёртвую зону» в верхней точке прыжка: там скорость почти
# нулевая и высота ещё не набралась, и без этого правила поза на один кадр
# возвращалась в стойку — выглядело как резкое переключение.
const AIR_GRACE := 0.12
# Отступ камеры от стены: чтобы не «залипала» в поверхности блока
const CAMERA_MARGIN := 0.25
# Минимальная дистанция камеры (ближе — уже почти первое лицо)
const CAM_MIN_DIST := 0.6
# Скорости сглаживания дистанции: сокращается быстро, возвращается плавно
const CAM_IN_SPEED := 30.0
const CAM_OUT_SPEED := 6.0

# Текущая дистанция камеры (сглаженная) — гасит дёрганье у стен
var _cam_dist := ZOOM_DEFAULT
# Высота глаз в нейтральной позе (кэш) — точка обзора не дрожит от анимации
var _eye_base := 0.0

var camera: Camera3D
var rig: AvatarRig = null

var input_enabled := true
# Дистанция камеры, задаваемая колесом мыши. Заменяет переключение вида:
# на минимуме камера в голове (первое лицо), на максимуме — обзор со стороны.
var cam_zoom := ZOOM_DEFAULT
var look_pitch := 0.0          # накопленный наклон взгляда (рад)
# LOCK-РЕЖИМ: мышь свободна, камера вращается только при удержании ПКМ.
# Включается клавишей L или set_lock_mode() из UI.
var lock_mode := false

# --- углы обзора ---
# orbit_yaw — поворот КАМЕРЫ вокруг персонажа (обычный режим).
# В lock-режиме камера жёстко привязана к телу, и orbit_yaw следует за ним.
var orbit_yaw := 0.0
# body_yaw — куда повёрнуто ТЕЛО (меняется только в lock-режиме).
var body_yaw := 0.0

# Модель игрока: массив блоков в формате .mbproj
var _model_blocks: Array = []
# Имя, которое ищем в мире среди моделей/блоков
const PLAYER_MODEL_NAME := "Player"
const PLAYER_MODEL_PATH := "res://Player.mbproj"

# ==================== СИДЕНИЕ НА SeatBlock ====================
# Пока игрок сидит, управление движением отключено: он привязан к сиденью,
# анимация — поза «на стуле» (см. AvatarRig.set_sitting).
#
# _seat_node — блок-сиденье, на котором сидим (null — стоим).
# Space или движение снимает с сиденья.
var _seat_node: MeshInstance3D = null
# Точка посадки (мировые координаты центра игрока)
var _seat_anchor := Vector3.ZERO


func _ready():
	collision_layer = 2
	collision_mask = 1             # только блоки/земля мира
	_build_rig()
	_build_collision()
	_build_camera()


# ---------------------------------------------------------------- модель

# ==================== СИДЕНИЕ ====================

# Сиденье, с которого ТОЛЬКО ЧТО встала — пока персонаж над ним, автопосадка
# не срабатывает. Сбрасывается, как только он выйдет из габарита площадки.
var _cleared_seat: MeshInstance3D = null

# Садится на сиденье: игрок приклеивается к точке, движение отключается.
#
# ПОЗИЦИЯ СЧИТАЕТСЯ ПО МИРОВОМУ AABB СИДЕНЬЯ, а не по его центру плюс
# константа. Тогда:
#   * сиденье работает и ПОВЁРНУТЫМ, и НАКЛОНЁННЫМ — верхняя грань берётся
#     из фактического габарита в мире;
#   * персонаж садится РОВНО на поверхность, а не парит над ней.
#
# ТЕЛО ПОВОРАЧИВАЕТСЯ ПО СИДЕНЬЮ: global_basis сиденья копируется в
# поворот игрока, поэтому на наклонном сиденье он сидит под наклоном, а на
# повёрнутом — лицом в ту же сторону, что и сиденье.
func sit_on(seat: MeshInstance3D) -> void:
	if seat == null or not is_instance_valid(seat):
		return
	_seat_node = seat

	# ВЕРХ площадки в МИРОВЫХ координатах: верхняя точка AABB сиденья.
	# get_aabb() у MeshInstance3D уже учитывает масштаб, а global_position
	# смещает в мир; для повёрнутого блока AABB берём шире — верх от этого
	# не меняется, поэтому он корректен и при наклоне.
	var seat_aabb: AABB = seat.get_aabb()
	var seat_scale: Vector3 = seat.global_transform.basis.get_scale()
	var half_h: float = seat_aabb.size.y * absf(seat_scale.y) * 0.5
	var seat_center: Vector3 = seat.global_position
	var seat_top_y: float = seat_center.y + half_h

	# СИДЕНЬЕ ПОД ТАЗ, А НЕ ПОД СТУПНИ.
	#
	# В позе сидения бёдра поднимаются на 90°, ступни уходят ВПЕРЁД, и
	# опорой становится ТАЗ. Если посадить центр тела так, чтобы на
	# площадке были ступни (как при ходьбе), таз окажется на 0.7 м выше —
	# тело «парило» над сиденьем.
	#
	# Поэтому считаем отдельную высоту сидения: от центра торса вниз до
	# уровня бёдер (примерно треть высоты от центра до ступней).
	var seat_offset := 0.32
	if rig != null:
		# Расстояние от центра аватара до бёдер: берём половину «вниз от центра»
		# — у стандартной модели это ~0.32 м.
		var down: float = absf(rig.bottom_from_center)
		seat_offset = down * 0.46

	_seat_anchor = Vector3(
		seat_center.x,
		seat_top_y + seat_offset,
		seat_center.z
	)
	global_position = _seat_anchor
	velocity = Vector3.ZERO

	# ПОВОРОТ И НАКЛОН — ОТ СИДЕНЬЯ.
	#
	# YAW БЕРЁМ ПО ОСИ Z СИДЕНЬЯ, а не по X.
	# Поворот вокруг вертикали — это угол, куда смотрит ЛОКАЛЬНАЯ ОСЬ Z
	# объекта. Через X-ось (atan2(b.x.z, b.x.x)) получался поворот на 90°
	# в сторону: персонаж садился боком. Формула по Z:
	#     yaw = atan2(basis.z.x, basis.z.z)
	#
	# Наклон берём из ЭЙЛЕРОВЫХ углов сиденья по X и Z — тогда на наклонной
	# площадке персонаж сидит под тем же углом, что и она.
	var b := seat.global_transform.basis
	var yaw := atan2(b.z.x, b.z.z)
	rotation = Vector3(seat.rotation.x, yaw, seat.rotation.z)
	body_yaw = rotation.y
	# Камера не должна «съесть» новый поворот: обнуляем орбиту, иначе
	# взгляд остаётся с прежней стороны и персонаж кажется повёрнутым боком.
	orbit_yaw = 0.0

	if rig != null:
		rig.set_sitting(true)
	# Пауза, в течение которой клавиши движения НЕ снимают с сиденья:
	# игрок садится, ещё удерживая W после ходьбы.
	_sit_grace = SIT_GRACE
	print("🪑 Sat on SeatBlock at ", _seat_anchor, " rot=", rotation)


# Встаёт с сиденья. Дальше управление возвращается игроку.
#
# ЧТОБЫ СЕСТЬ СНОВА, НАДО СНАЧАЛА С НЕГО СЛЕЗТЬ.
#
# Условие посадки — не таймер, а ФАКТ ПОКИДАНИЯ площадки: пока персонаж
# физически находится над сиденьем, с которого встал, автопосадка не
# срабатывает. Как только он выйдет из его габарита, _cleared_seat
# сбрасывается, и посадка снова доступна — на это же или на любое другое
# сиденье. Таймер оставлен только как страховка от одного кадра запаздывания.
#
# Телепортировать персонажа НЕ нужно: он просто стоит на площадке, и
# посадка ждёт, пока он сам сойдёт.
func stand_up() -> void:
	if _seat_node == null:
		return
	# Запоминаем, с какого сиденья встали: пока игрок над ним, не садимся.
	_cleared_seat = _seat_node
	_seat_node = null
	_no_sit_timer = NO_SIT_AFTER_STAND
	if rig != null:
		rig.set_sitting(false)
	# Выпрямляем тело: наклон сиденья НЕ должен оставаться на ходьбе.
	rotation = Vector3(0, rotation.y, 0)
	print("🚶 Stood up")


func is_sitting() -> bool:
	return _seat_node != null


# АВТОМАТИЧЕСКАЯ ПОСАДКА.
#
# Клавиша E не нужна: персонаж сам садится, когда оказывается НА сиденье
# (как в Roblox Studio стоит наступить на Seat). Встаёт — при попытке идти
# или прыгнуть (см. блокировку в _physics_process).
#
# Проверка вызывается каждый физический кадр, но только если игрок НЕ
# сидит уже: иначе он «садился» бы бесконечно и не мог встать.
const SIT_RANGE := 0.7


# Садится автоматически, если игрок стоит НА сиденье.
#
# УСЛОВИЕ ПОВТОРНОЙ ПОСАДКИ — ПОКИНУТЬ ПЛОЩАДКУ.
# Если персонаж только что встал и всё ещё стоит на том же сиденье, посадка
# не срабатывает: нужно сначала сойти с него. Флаг _cleared_seat снимается
# сам, как только игрок выйдет из габарита площадки, — после этого сесть
# можно снова (на это же или на другое сиденье).
func _try_auto_sit() -> void:
	if is_sitting():
		return
	# Страховка от одного кадра запаздывания позиции после вставания
	if _no_sit_timer > 0.0:
		return
	# ПРОБЕЛ НЕ САДИТ: он нужен для прыжка и для того, чтобы ВСТАТЬ.
	# Если зажать пробел и проехать по сиденью, персонаж не должен на него
	# «прилипать» — прыжок важнее.
	if input_enabled and Input.is_physical_key_pressed(KEY_SPACE):
		return
	# Садимся только когда стоим на земле — в прыжке через сиденье
	# персонаж не должен «прилипать» к нему.
	if not is_on_floor():
		return
	var seat := _find_seat_under_feet()
	# СБРОС ПРЕПЯТСТВИЯ: если под ногами больше НЕТ того сиденья, с которого
	# встали, — персонаж сошёл с него, и посадка снова разрешена.
	if _cleared_seat != null:
		if not is_instance_valid(_cleared_seat):
			_cleared_seat = null
		elif seat != _cleared_seat:
			_cleared_seat = null
	if seat == null:
		return
	# Всё ещё стоим на том же сиденье — сначала надо сойти с него
	if _cleared_seat != null and seat == _cleared_seat:
		return
	sit_on(seat)


# Ищет SeatBlock ПРЯМО ПОД НОГАМИ: центр сиденья по XZ попадает в его
# горизонтальный габарит, а верх площадки близок к ступням.
#
# Радиус маленький (SIT_RANGE = 0.7 м): достаточно наступить на сиденье,
# но случайно пройти мимо — не садит.
func _find_seat_under_feet() -> MeshInstance3D:
	var tree := get_tree()
	if tree == null:
		return null
	var root := tree.current_scene
	if root == null:
		root = tree.root
	# Уровень ступней в мире
	var feet_y: float = global_position.y
	if rig != null:
		feet_y -= absf(rig.bottom_from_center)
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node != self:
			for c in node.get_children():
				stack.append(c)
		if not (node is MeshInstance3D):
			continue
		var m := node as MeshInstance3D
		if str(m.get_meta("type", "")) != "SeatBlock":
			continue
		# ГОРИЗОНТАЛЬНОЕ ПОПАДАНИЕ — СТРОГО ПО ГАБАРИТУ ПЛОЩАДКИ.
		#
		# Раньше к полуразмеру прибавлялся SIT_RANGE (0.7 м). При
		# площадке 1x1 это давало радиус 1.2 м: персонаж садился, просто
		# поравнявшись с сиденьем сбоку, хотя на него не вставал.
		#
		# Теперь садимся только когда ноги реально НА площадке (допуск
		# 0.1 м на погрешность коллайдера).
		var aabb: AABB = m.get_aabb()
		var sc: Vector3 = m.global_transform.basis.get_scale()
		var half_x: float = aabb.size.x * absf(sc.x) * 0.5 + 0.1
		var half_z: float = aabb.size.z * absf(sc.z) * 0.5 + 0.1
		if absf(m.global_position.x - global_position.x) > half_x:
			continue
		if absf(m.global_position.z - global_position.z) > half_z:
			continue
		# ВЫСОТА: площадка должна быть ПОД СТУПНЯМИ (на уровне пола или
		# чуть выше), а не рядом. Допуск вверх — 0.15 м (ступени), вниз —
		# 0.5 м (сиденье чуть ниже уровня колен).
		var seat_top: float = m.global_position.y + aabb.size.y * absf(sc.y) * 0.5
		if seat_top > feet_y + 0.15:
			continue
		if seat_top < feet_y - 0.5:
			continue
		return m
	return null


# Статический сбор блоков модели игрока — вызывается ДО создания Player
# (например, из GameRoot, чтобы узнать высоту спавна). Источники те же:
# модель "Player" в мире -> файл res://Player.mbproj -> заглушка.
static func collect_player_model_blocks(tree_root: Node) -> Array:
	var from_world := _scan_world_for_player(tree_root)
	if not from_world.is_empty():
		return from_world
	var from_file := _read_mbproj_static(PLAYER_MODEL_PATH)
	if not from_file.is_empty():
		return from_file
	return _fallback_model_static()


static func _scan_world_for_player(node: Node) -> Array:
	if node == null:
		return []
	var target := PLAYER_MODEL_NAME.to_lower()
	if (node.has_meta("name") and str(node.get_meta("name")).to_lower() == target) \
			or node.name.to_lower() == target:
		var out: Array = []
		_collect_blocks_static(node, out)
		if not out.is_empty():
			return out
	for child in node.get_children():
		var res := _scan_world_for_player(child)
		if not res.is_empty():
			return res
	return []


static func _collect_blocks_static(node: Node, out: Array) -> void:
	if node is MeshInstance3D and node.has_meta("id"):
		out.append(_block_to_dict_static(node))
	for child in node.get_children():
		_collect_blocks_static(child, out)


static func _block_to_dict_static(block: MeshInstance3D) -> Dictionary:
	var size := Vector3.ONE
	if block.mesh != null:
		size = block.mesh.get_aabb().size * block.scale
	return {
		"Name": str(block.get_meta("name", block.name)),
		"Color": str(block.get_meta("color", "ffffff")),
		"Material": str(block.get_meta("material", "Plastic")),
		"X": block.global_position.x,
		"Y": block.global_position.y,
		"Z": block.global_position.z,
		"SizeX": size.x, "SizeY": size.y, "SizeZ": size.z
	}


static func _read_mbproj_static(path: String) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return []
	var parsed = JSON.parse_string(f.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return []
	var blocks = (parsed as Dictionary).get("blocks", [])
	if typeof(blocks) != TYPE_ARRAY:
		return []
	return blocks


static func _fallback_model_static() -> Array:
	return [
		{"Name": "Torso", "Color": "8fd06b", "X": 0.0, "Y": 0.85, "Z": 0.0,
			"SizeX": 0.35, "SizeY": 0.5, "SizeZ": 0.15},
		{"Name": "Head", "Color": "d0b76b", "X": 0.0, "Y": 1.225, "Z": 0.0,
			"SizeX": 0.35, "SizeY": 0.25, "SizeZ": 0.15},
		{"Name": "LeftArm", "Color": "d0b76b", "X": -0.25, "Y": 0.85, "Z": 0.0,
			"SizeX": 0.15, "SizeY": 0.5, "SizeZ": 0.15},
		{"Name": "RightArm", "Color": "d0b76b", "X": 0.25, "Y": 0.85, "Z": 0.0,
			"SizeX": 0.15, "SizeY": 0.5, "SizeZ": 0.15},
		{"Name": "LeftLeg", "Color": "d0b76b", "X": -0.1, "Y": 0.375, "Z": 0.0,
			"SizeX": 0.15, "SizeY": 0.45, "SizeZ": 0.15},
		{"Name": "RightLeg", "Color": "d0b76b", "X": 0.1, "Y": 0.375, "Z": 0.0,
			"SizeX": 0.15, "SizeY": 0.45, "SizeZ": 0.15}
	]


# Собирает аватар. Порядок источников: мир -> файл -> заглушка.
func _build_rig() -> void:
	_model_blocks = _load_model_blocks()
	if _model_blocks.is_empty():
		_model_blocks = _fallback_model()
		print("🧍 Player: используется встроенная модель (файл не найден)")
	else:
		print("🧍 Player: модель из ", _model_blocks.size(), " частей")

	rig = AvatarRigScript.new()
	rig.name = "Rig"
	add_child(rig)
	if not rig.build_from_blocks(_model_blocks):
		push_warning("Player: не удалось собрать риг из модели")
	# Диагностика: видно, где оказались ступни и голова ОТНОСИТЕЛЬНО аватара.
	# Ступни должны быть примерно на -foot_offset, голова на +head_offset.
	print("🧍 Player rig: foot=", rig.bottom_from_center,
		" head=", rig.top_from_center,
		" torso_w=", rig.part_size("torso").x,
		" eye=", rig.eye_height())


# Ищет модель игрока: сначала в загруженном мире, потом файл.
func _load_model_blocks() -> Array:
	# 1) Модель "Player" в мире (её мог поставить пользователь в редакторе)
	var from_world := _find_player_model_in_world()
	if not from_world.is_empty():
		print("🧍 Player: модель найдена в мире")
		return from_world
	# 2) Файл res://Player.mbproj
	var from_file := _read_mbproj(PLAYER_MODEL_PATH)
	if not from_file.is_empty():
		print("🧍 Player: модель загружена из ", PLAYER_MODEL_PATH)
		return from_file
	return []


# Ищет в сцене модель/блок с именем Player (по мете name или по имени узла).
func _find_player_model_in_world() -> Array:
	var tree := get_tree()
	if tree == null:
		return []
	var found := _scan_for_player(tree.root)
	return found


func _scan_for_player(node: Node) -> Array:
	var target := PLAYER_MODEL_NAME.to_lower()
	# Совпадение по мете "name" (так называются блоки в редакторе)
	if node.has_meta("name") and str(node.get_meta("name")).to_lower() == target:
		var blocks := _collect_model_blocks(node)
		if not blocks.is_empty():
			return blocks
	if node.name.to_lower() == target:
		var blocks := _collect_model_blocks(node)
		if not blocks.is_empty():
			return blocks
	for child in node.get_children():
		var res := _scan_for_player(child)
		if not res.is_empty():
			return res
	return []


# Собирает блоки модели (или одиночный блок) в формат .mbproj.
func _collect_model_blocks(node: Node) -> Array:
	var out: Array = []
	_collect_blocks_recursive(node, out)
	return out


func _collect_blocks_recursive(node: Node, out: Array) -> void:
	if node is MeshInstance3D and node.has_meta("id"):
		out.append(_block_to_dict(node))
	for child in node.get_children():
		_collect_blocks_recursive(child, out)


# MeshInstance3D -> словарь в формате .mbproj (ключи как в JSON).
func _block_to_dict(block: MeshInstance3D) -> Dictionary:
	var size := Vector3.ONE
	if block.mesh != null:
		var aabb := block.mesh.get_aabb()
		size = aabb.size * block.scale
	return {
		"Name": str(block.get_meta("name", block.name)),
		"Color": str(block.get_meta("color", "ffffff")),
		"Material": str(block.get_meta("material", "Plastic")),
		"Transparency": float(block.get_meta("transparency", 0.0)),
		"X": block.global_position.x,
		"Y": block.global_position.y,
		"Z": block.global_position.z,
		"SizeX": size.x,
		"SizeY": size.y,
		"SizeZ": size.z,
		"RotX": block.global_rotation.x,
		"RotY": block.global_rotation.y,
		"RotZ": block.global_rotation.z,
		"Type": "Cube"
	}


# Чтение .mbproj / JSON и извлечение массива blocks.
func _read_mbproj(path: String) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return []
	var text := f.get_as_text()
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return []
	var blocks = (parsed as Dictionary).get("blocks", [])
	if typeof(blocks) != TYPE_ARRAY:
		return []
	return blocks


# Заглушка: простая фигурка, если модель не найдена. Собрана из тех же
# частей, что и настоящий аватар, поэтому риг строится без ошибок.
func _fallback_model() -> Array:
	return [
		{"Name": "Torso", "Color": "8fd06b", "X": 0.0, "Y": 0.85, "Z": 0.0,
			"SizeX": 0.35, "SizeY": 0.5, "SizeZ": 0.15},
		{"Name": "Head", "Color": "d0b76b", "X": 0.0, "Y": 1.225, "Z": 0.0,
			"SizeX": 0.35, "SizeY": 0.25, "SizeZ": 0.15},
		{"Name": "LeftArm", "Color": "d0b76b", "X": -0.25, "Y": 0.85, "Z": 0.0,
			"SizeX": 0.15, "SizeY": 0.5, "SizeZ": 0.15},
		{"Name": "RightArm", "Color": "d0b76b", "X": 0.25, "Y": 0.85, "Z": 0.0,
			"SizeX": 0.15, "SizeY": 0.5, "SizeZ": 0.15},
		{"Name": "LeftLeg", "Color": "d0b76b", "X": -0.1, "Y": 0.375, "Z": 0.0,
			"SizeX": 0.15, "SizeY": 0.45, "SizeZ": 0.15},
		{"Name": "RightLeg", "Color": "d0b76b", "X": 0.1, "Y": 0.375, "Z": 0.0,
			"SizeX": 0.15, "SizeY": 0.45, "SizeZ": 0.15}
	]


# ---------------------------------------------------------------- коллизия

# Капсула по габаритам аватара.
#
# ЦЕНТР КАПСУЛЫ СОВПАДАЕТ С ЦЕНТРОМ МОДЕЛИ: AvatarRig ставит центр торса
# в ноль аватара, капсула тоже центрируется в нуле. Высота берётся как
# сумма «вверх от центра» и «вниз от центра», а не как полный рост —
# иначе капсула свисала бы вниз от центра.
#
# Радиус — от ТОРСА: в общий габарит входят руки, и капсула получалась
# вдвое толще туловища, модель «тонула» внутри коллайдера.
func _build_collision() -> void:
	var top := 0.6
	var bot := -0.6
	var r := 0.25
	if rig != null:
		top = maxf(rig.top_from_center, 0.2)
		bot = minf(rig.bottom_from_center, -0.2)
		var torso_x := _torso_width()
		if torso_x > 0.01:
			r = torso_x * 0.5
		else:
			var size: Vector3 = rig.body_size()
			r = maxf(minf(size.x, size.z) * 0.35, 0.12)
	var h := maxf(top - bot, 0.4)
	# В Godot CapsuleShape3D.height — ОБЩАЯ высота (с полусферами),
	# поэтому радиус не может превышать её половину.
	r = clampf(r, 0.08, maxf(h * 0.5 - 0.01, 0.09))
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = r
	capsule.height = maxf(h, r * 2.0 + 0.01)
	shape.shape = capsule
	# Центр модели (торс) в нуле аватара -> капсула тоже в нуле.
	# Смещение = середина отрезка [bot, top] относительно центра.
	shape.position = Vector3(0, (top + bot) * 0.5, 0)
	add_child(shape)


# Ширина торса (по X) — по ней задаётся радиус капсулы.
func _torso_width() -> float:
	if rig == null:
		return 0.0
	var size: Vector3 = rig.part_size("torso")
	return size.x


# ---------------------------------------------------------------- камера

# Камера живёт ВНЕ тела (в родителе Player).
#
# Если оставить её ребёнком Player, мировая ориентация камеры складывается
# из поворота ТЕЛА и орбиты. Тогда любой доворот тела (при ходьбе или в
# lock-режиме) «съедал» орбиту: камера сама возвращалась за спину, и облёт
# на 360° становился невозможен во время движения.
#
# Теперь камера — отдельная нода, а её положение и угол считаются в МИРОВЫХ
# координатах: тело может крутиться как угодно, обзор это не затрагивает.
func _build_camera() -> void:
	camera = Camera3D.new()
	camera.name = "PlayerCamera"
	camera.current = true
	camera.fov = 75.0
	# Родитель — тот же, что у Player (мир), а не сам Player.
	# Сначала добавляем в дерево: global_position у ноды ВНЕ дерева
	# вызывает ошибку "!is_inside_tree()" и не применяется.
	var host := get_parent()
	if host == null:
		host = self
	host.add_child(camera)
	camera.global_position = global_position + Vector3(0, THIRD_PERSON_HEIGHT, cam_zoom)
	# Мышь НЕ захватывается при старте: в обычном режиме курсор свободен,
	# а обзор вращается удержанием ПКМ. Захват — только в lock-режиме.


# Уровень глаз ЖИВОЙ головы (учитывает анимацию) — для первого лица.
func _eye_y() -> float:
	if rig != null:
		var e: float = rig.eye_height()
		if e > 0.1:
			return e
	return 1.55


# Уровень глаз в НЕЙТРАЛЬНОЙ позе — для третьего лица.
#
# Голова покачивается вместе с анимацией ходьбы, и если брать её живую
# высоту, камера дрожит в такт шагам. Здесь считаем высоту один раз и
# запоминаем — точка обзора остаётся неподвижной.
func _eye_base_y() -> float:
	if _eye_base > 0.0:
		return _eye_base
	_eye_base = _eye_y()
	return _eye_base


# Вид от первого лица: камера в голове, модель скрываем.
#
# Скрывать ОБЯЗАТЕЛЬНО: иначе голова с лицом оказывается прямо перед
# объективом и закрывает весь обзор.
func _is_first_person() -> bool:
	return cam_zoom <= ZOOM_FIRST_PERSON + 0.001


func _update_rig_visibility() -> void:
	if rig == null or not is_instance_valid(rig):
		return
	var first := _is_first_person()
	# В первом лице скрываем только ГОЛОВУ: остальное тело в кадр не
	# попадает, но если камера внутри — руки/ноги тоже мешали бы.
	rig.visible = not first


func set_body_color(color: Color):
	# Оставлено для совместимости: перекрашивает все части аватара.
	if rig == null:
		return
	for key in rig.parts:
		var m: MeshInstance3D = rig.parts[key]
		m.set_surface_override_material(0, null)
		if m.mesh != null:
			m.mesh.surface_set_material(0, _flat_material(color))


func _flat_material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return mat


func set_input_enabled(enabled: bool):
	input_enabled = enabled


# ---------------------------------------------------------------- ввод

func _unhandled_input(event):
	if not input_enabled:
		return
	# КЛАВИШИ
	if event is InputEventKey and event.pressed and not event.echo:
		var key := event as InputEventKey
		# Клавиши E для сиденья БОЛЬШЕ НЕТ: посадка автоматическая, когда
		# персонаж оказывается на SeatBlock (см. _try_auto_sit).
		if key.keycode == KEY_L:
			_toggle_lock()
			return
		if key.keycode == KEY_F9:
			_debug_helicopter = not _debug_helicopter
			print("🚁 Helicopter debug: ", _debug_helicopter)
			return
	# КОЛЕСО МЫШИ — ЗУМ. Заменяет переключение первого лица: приближая
	# камеру к голове, игрок естественно переходит в вид от первого лица.
	if event is InputEventMouseButton:
		var wheel := event as InputEventMouseButton
		if wheel.pressed and wheel.button_index == MOUSE_BUTTON_WHEEL_UP:
			cam_zoom = clampf(cam_zoom - ZOOM_STEP, ZOOM_FIRST_PERSON, ZOOM_MAX)
			get_viewport().set_input_as_handled()
			return
		if wheel.pressed and wheel.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			cam_zoom = clampf(cam_zoom + ZOOM_STEP, ZOOM_FIRST_PERSON, ZOOM_MAX)
			get_viewport().set_input_as_handled()
			return
	# ПРАВЫЙ клик — ВРАЩЕНИЕ КАМЕРЫ (обычный режим).
	#
	# Как в редакторах и Roblox Studio: мышь свободна, а чтобы повернуть
	# обзор, надо УДЕРЖИВАТЬ ПКМ. Мышь захватывается только на время
	# удержания, поэтому курсор не «улетает» и доступен для UI.
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		var mb := event as InputEventMouseButton
		if not lock_mode:
			Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED if mb.pressed
					else Input.MOUSE_MODE_VISIBLE)
			get_viewport().set_input_as_handled()
			return
	# ЛЕВЫЙ клик захватывает мышь только в LOCK-режиме (шутерский обзор).
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		if lock_mode and Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED:
			Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
			get_viewport().set_input_as_handled()
			return
	# Движение мыши
	if event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		var mm := event as InputEventMouseMotion
		# В шутерском режиме и в виде от первого лица (камера в голове)
		# мышь вращает ТЕЛО. Дистанция камеры близка к нулю — определяем
		# первое лицо по зуму, а не по отдельному флагу.
		if lock_mode or cam_zoom <= ZOOM_FIRST_PERSON + 0.001:
			# ШУТЕРСКИЙ режим (или вид от первого лица): мышь задаёт ЦЕЛЬ
			# поворота тела, а догоняет тело в _physics_process — плавно.
			# Мгновенный rotate_y выглядел рывком при резком движении мыши.
			body_yaw -= mm.relative.x * MOUSE_SENS
			# Орбита ОБНУЛЯЕТСЯ: иначе поворот тела и орбита сложились бы,
			# и камера уехала бы вдвое дальше по кругу.
			orbit_yaw = 0.0
			look_pitch = clampf(look_pitch - mm.relative.y * MOUSE_SENS, -1.4, 1.4)
		else:
			# ОРБИТА — ПОЛНЫЙ ОБОРОТ 360° (вариант C).
			#
			# Угол не ограничивается: камера может облететь персонажа кругом.
			# Чтобы игрок не «уткнулся» себе в лицо, дистанция камеры растёт
			# с ростом угла (см. _orbit_distance_factor): на 180° камера
			# отходит дальше и показывает героя СО СТОРОНЫ, а не в упор.
			orbit_yaw -= mm.relative.x * ORBIT_SENS
			# Держим угол в пределах ±PI, чтобы число не росло бесконечно
			orbit_yaw = wrapf(orbit_yaw, -PI, PI)
			look_pitch = clampf(look_pitch - mm.relative.y * ORBIT_SENS, -1.2, 1.2)
		get_viewport().set_input_as_handled()


# Возврат в меню: ПКМ могла остаться зажатой, а мышь — захваченной.
# Вызывается из GameRoot при открытии Esc-меню.
func release_mouse() -> void:
	if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


# Переключение lock-режима (клавиша L).
#
# ОБЫЧНЫЙ режим: мышь СВОБОДНА. Обзор вращается удержанием ПКМ — камера
#                облетает персонажа на полный круг (360°), отходя дальше
#                на противоположной стороне (см. _orbit_distance_factor).
# LOCK-режим:    мышь ЗАХВАЧЕНА постоянно. Мышь вращает тело, камера жёстко
#                за спиной — классический шутерный обзор.
func set_lock_mode(enabled: bool) -> void:
	lock_mode = enabled
	if lock_mode:
		# Шутер: мышь захватываем сразу, курсор скрыт
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
		# Тело разворачиваем туда, куда смотрела камера: иначе при входе
		# в lock-режим обзор «прыгнет» в сторону.
		rotation.y = rotation.y + orbit_yaw
		body_yaw = rotation.y
		orbit_yaw = 0.0
	else:
		# Орбита: мышь свободна, поворот только по ПКМ
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	print("🔒 Mouse lock mode: ", enabled)


func _toggle_lock() -> void:
	set_lock_mode(not lock_mode)


# ---------------------------------------------------------------- движение

var _speed01 := 0.0        # сглаженная доля скорости (для анимации)
# Поднялись на ступеньку в этом кадре: тело на мгновение оказывается в
# воздухе, и без этого флага проигрывалась анимация падения.
var _stepped_up := false
# Высота, с которой началось падение (для порога анимации).
# -1e9 — «замер не идёт»: игрок на земле.
var _fall_start_y := -1e9
# Сколько времени тело уже в воздухе — для правила AIR_GRACE.
var _air_time := 0.0
# Отладка «вертолёта»: печатает углы тела/орбиты каждый кадр движения
# вперёд-назад. Включается клавишей F9.
var _debug_helicopter := false

# Слёз с сиденья: короткая пауза, в течение которой автопосадка НЕ
# срабатывает.
#
# Без этой паузы игрок не мог встать: он всё ещё стоит НА сиденье, и
# следующий _try_auto_sit() сразу садил его обратно — «встал и тут же сел».
# Пока таймер идёт, персонаж успевает сойти с площадки.
var _no_sit_timer := 0.0
const NO_SIT_AFTER_STAND := 0.45

# Пауза после ПОСАДКИ: столько секунд клавиши движения не снимают с
# сиденья. Игрок садится, ещё удерживая W, и без паузы персонаж «вставал»
# в тот же кадр (см. блок «СИДЕНИЕ» в _physics_process).
var _sit_grace := 0.0
const SIT_GRACE := 0.25


func _physics_process(delta):
	# Отсчитываем запрет автопосадки после вставания
	if _no_sit_timer > 0.0:
		_no_sit_timer = maxf(_no_sit_timer - delta, 0.0)

	# СИДЕНИЕ: игрок зафиксирован на сиденье, физика движения отключена.
	#
	# ВЫЙТИ С СИДЕНЬЯ — ПРОБЕЛ (см. подробнее в блоке ниже).
	#
	# ПОСЛЕ ПОСАДКИ НЕСКОЛЬКО КАДРОВ НЕ РЕАГИРУЕМ НА КЛАВИШИ: если пробел
	# был зажат в момент посадки, он не должен снимать с сиденья сразу.
	_sit_grace = maxf(_sit_grace - delta, 0.0)
	if is_sitting():
		# ВСТАЁМ ТОЛЬКО ПО ПРОБЕЛУ.
		#
		# Раньше снимали с сиденья любые клавиши движения (W/A/S/D), и это
		# мешало: персонаж садился, ещё удерживая W после ходьбы, — и
		# следующий кадр считал зажатую W командой «встать». Пробел же не
		# используется при ходьбе, поэтому случайно нажаться не может.
		#
		# После посадки есть короткая пауза (_sit_grace), чтобы зажатый
		# пробел не срабатывал в тот же кадр.
		var want_up := false
		if input_enabled and _sit_grace <= 0.0:
			if Input.is_physical_key_pressed(KEY_SPACE):
				want_up = true
		if want_up:
			stand_up()
			# Дальше идём обычным путём — автопосадка заблокирована, пока
			# персонаж не сойдёт с площадки.
		else:
			# Держим позицию жёстко и не двигаемся
			global_position = _seat_anchor
			velocity = Vector3.ZERO
			# Анимация сидения всё равно обновляется (для плавного перехода)
			if rig != null:
				rig.animate(delta, 0.0, true, 0.0, 0.0)
			_update_camera(delta)
			return

	if not is_on_floor():
		velocity.y -= GRAVITY * delta

	# АВТОМАТИЧЕСКАЯ ПОСАДКА: стоит на сиденье — сразу садится.
	# Проверяем до движения: если сели, дальше не идём (следующий кадр
	# обработается блоком «СИДЕНИЕ» выше).
	_try_auto_sit()
	if is_sitting():
		if rig != null:
			rig.animate(delta, 0.0, true, 0.0, 0.0)
		_update_camera(delta)
		return

	# ПОВОРОТ ТЕЛА.
	#
	# body_yaw — цель поворота, rotation.y — фактический угол. В шутерском
	# режиме цель задаёт мышь, в орбитальном — доворот по ходу движения
	# (см. блок движения ниже). Тело догоняет цель плавно, без рывка.
	rotation.y = lerp_angle(rotation.y, body_yaw,
			clampf(delta * BODY_TURN_SPEED, 0.0, 1.0))

	var max_speed := SPEED
	if input_enabled and Input.is_physical_key_pressed(KEY_SHIFT):
		max_speed = SPEED * RUN_MULT

	if input_enabled:
		if Input.is_physical_key_pressed(KEY_SPACE) and is_on_floor():
			velocity.y = JUMP_VELOCITY

		var input_dir := Vector2.ZERO
		if Input.is_physical_key_pressed(KEY_W):
			input_dir.y -= 1.0
		if Input.is_physical_key_pressed(KEY_S):
			input_dir.y += 1.0
		if Input.is_physical_key_pressed(KEY_A):
			input_dir.x -= 1.0
		if Input.is_physical_key_pressed(KEY_D):
			input_dir.x += 1.0
		if input_dir.length() > 0.0:
			input_dir = input_dir.normalized()

		# НАПРАВЛЕНИЕ ДВИЖЕНИЯ — от КАМЕРЫ.
		var view_yaw := body_yaw + orbit_yaw
		var cam_basis := Basis(Vector3.UP, view_yaw)
		var direction = (cam_basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()
		if direction:
			velocity.x = direction.x * max_speed
			velocity.z = direction.z * max_speed
			if not lock_mode:
				# РАЗВОРОТ ТЕЛА — ТОЛЬКО ВПЕРЁД (клавиша W).
				#
				# A/D — страйф: тело не крутится, игрок идёт боком.
				# S — игрок пятится, тело тоже не крутится.
				#
				# Раньше на S добавлялось PI, то есть разворот ровно на 180°.
				# Такой разворот НЕУСТОЙЧИВ: в компенсации считается
				#     delta = wrapf(orbit + PI, -PI, PI),
				# и при orbit около нуля результат прыгает между +PI и -PI.
				# Тело крутилось то в одну, то в другую сторону — «вертолёт».
				# Особенно заметно в первом лице с зажатой ПКМ, где мышь
				# постоянно сбрасывает orbit_yaw в ноль.
				var forward_amount: float = -input_dir.y      # W -> +1
				if forward_amount > 0.01:
					var delta_yaw := wrapf(view_yaw - body_yaw, -PI, PI)
					# Плавный доворот без рывка
					var step := delta_yaw * clampf(delta * BODY_TURN_SPEED, 0.0, 1.0)
					body_yaw += step
					# КОМПЕНСАЦИЯ: орбита уменьшается на тот же угол, поэтому
					# сумма body_yaw + orbit_yaw (взгляд камеры) не меняется.
					orbit_yaw -= step
					orbit_yaw = wrapf(orbit_yaw, -PI, PI)
					# Диагностика «вертолёта»: если body_yaw и orbit_yaw растут
					# вместе, значит компенсация не срабатывает.
					if _debug_helicopter:
						print("🚁 body=", rad_to_deg(body_yaw),
							" orbit=", rad_to_deg(orbit_yaw),
							" view=", rad_to_deg(body_yaw + orbit_yaw),
							" step=", rad_to_deg(step),
							" fwd=", forward_amount)
		else:
			velocity.x = move_toward(velocity.x, 0.0, max_speed)
			velocity.z = move_toward(velocity.z, 0.0, max_speed)
	else:
		velocity.x = move_toward(velocity.x, 0.0, SPEED * 4.0)
		velocity.z = move_toward(velocity.z, 0.0, SPEED * 4.0)

	move_and_slide()
	_try_step_up()
	_update_animation(delta, max_speed)
	_update_camera(delta)
	_update_rig_visibility()


# ПОДЪЁМ НА СТУПЕНЬКИ.
#
# CharacterBody3D сам не заходит на низкие выступы: он упирается в стенку
# и скользит вдоль неё. Здесь после каждого шага физики проверяем, не
# мешает ли впереди небольшой уступ, и если да — приподнимаем игрока.
#
# Алгоритм:
#   1) есть горизонтальное движение;
#   2) щуп вперёд на высоте STEP_MAX от низа — там СВОБОДНО;
#   3) щуп вниз с этой высоты — находится поверхность;
#   4) поднимаем тело на неё.
#
# Так работают ступеньки в шутерах: без прыжка и без лазания.
func _try_step_up() -> void:
	# ЗАЩИТА 1: поднимаемся только С ЗЕМЛИ.
	#
	# В воздухе (прыжок, падение) подъём бессмыслен: тело и так выше
	# препятствия. Без этой проверки после прыжка на куб щуп находил его
	# верхнюю грань, и игрок «взбирался» на блок как по лестнице.
	# _stepped_up исключает повторный подъём в том же кадре.
	if not is_on_floor() and not _stepped_up:
		return
	var space := get_world_3d().direct_space_state
	if space == null:
		return
	# ЗАЩИТА 2: движемся ГОРИЗОНТАЛЬНО и стоим на поверхности.
	var motion := Vector3(velocity.x, 0.0, velocity.z)
	if motion.length() < 0.05:
		return
	var dir := motion.normalized()
	var lo := _collision_bottom()
	# ЩУП 1: есть ли впереди препятствие на уровне НИЗА тела?
	#
	# Луч идёт горизонтально из точки чуть выше ступней. Если на пути
	# ничего нет — подниматься некуда (мы идём по ровному полу).
	# Луч поднят на 0.05 от низа, чтобы не задевать пол под ногами.
	var foot_y: float = lo + 0.05
	var foot_ahead := Vector3(global_position.x, foot_y, global_position.z) + dir * 0.1
	var wall := _ray(space, foot_ahead, foot_ahead + dir * STEP_REACH)
	if wall.is_empty():
		return                    # препятствия нет — подниматься некуда
	# Препятствие должно быть ВЕРТИКАЛЬНЫМ: нормаль почти горизонтальна.
	# Так отсекаются НАКЛОННЫЕ поверхности (клин, склон), по которым игрок
	# иначе «взбирался» бы с огромной скоростью.
	var wall_normal: Vector3 = wall["normal"]
	if absf(wall_normal.y) > 0.7:
		return                    # это пол или пологий склон, а не ступенька
	# ЩУП 2: свободно ли НАД уступом?
	#
	# Проверяем не «есть ли там что-то», а «ПРОЙДЁТ ЛИ ТЕЛО»: луч на высоте
	# STEP_MAX + запас от низа. Если он свободен — уступ ниже допустимого.
	var clearance_y: float = lo + STEP_MAX + 0.05
	var from_high := Vector3(global_position.x, clearance_y, global_position.z)
	var to_high := from_high + dir * STEP_REACH
	if not _ray(space, from_high, to_high).is_empty():
		return                    # стена выше уступа — не лезем
	# ЩУП 3: есть ли ОПОРА на уступе?
	var ahead := to_high
	var hit_down := _ray(space, ahead, ahead - Vector3(0, STEP_MAX + 0.2, 0))
	if hit_down.is_empty():
		return                    # опоры нет — это край, а не ступенька
	var ground: Vector3 = hit_down["position"]
	# Опора должна быть ГОРИЗОНТАЛЬНОЙ — иначе это склон, а не ступенька.
	var ground_normal: Vector3 = hit_down["normal"]
	if ground_normal.y < 0.7:
		return
	# 3) Поднимаемся так, чтобы низ тела встал на найденную поверхность.
	var lift := ground.y - lo
	if lift <= 0.02 or lift > STEP_MAX:
		return
	# Смещаемся на ступеньку: вверх и вперёд. Отступ вперёд берём МЕНЬШЕ
	# шага щупа, чтобы не перелететь площадку и не упереться в следующую.
	var step_forward := dir * 0.15
	global_position.y += lift + 0.01
	global_position.x += step_forward.x
	global_position.z += step_forward.z
	# Гасим вертикальную скорость: мы «встали» на ступеньку, а не прыгнули.
	velocity.y = 0.0
	# Помечаем кадр как «шаг на ступеньку»: иначе анимация приняла бы
	# мгновенный подъём за полёт и включила позу падения.
	_stepped_up = true


# Нижняя точка КОЛЛАЙДЕРА в мировых координатах.
#
# Учитываем смещение CollisionShape3D: у капсулы он стоит не в начале
# координат тела, а на середине роста. Без этого щуп уходил ниже ступеньки
# и подъём не срабатывал.
func _collision_bottom() -> float:
	for child in get_children():
		if not (child is CollisionShape3D):
			continue
		var cs := child as CollisionShape3D
		var s: Shape3D = cs.shape
		var half := 0.6
		if s is CapsuleShape3D:
			half = (s as CapsuleShape3D).height * 0.5
		elif s is BoxShape3D:
			half = (s as BoxShape3D).size.y * 0.5
		return global_position.y + cs.position.y - half
	return global_position.y


# Луч по миру, игнорируя собственное тело.
func _ray(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collision_mask = 1              # только блоки и земля
	q.collide_with_areas = false
	q.exclude = [get_rid()]
	return space.intersect_ray(q)


# Процедурная анимация: скорость -> размах рук/ног, прыжок -> поза полёта.
func _update_animation(delta: float, max_speed: float) -> void:
	if rig == null:
		return
	var planar := Vector2(velocity.x, velocity.z).length()
	var target01 := clampf(planar / maxf(max_speed, 0.01), 0.0, 1.0)
	_speed01 = move_toward(_speed01, target01, delta * 6.0)
	# АНИМАЦИЯ ПОЛЁТА — ЕДИНОЕ СОСТОЯНИЕ.
	#
	# Раньше состояние вычислялось по знаку velocity.y: подъём — одна поза,
	# падение — другая. В верхней точке прыжка скорость проходит через ноль,
	# и флаг щёлкал на ОДНОМ кадре: сначала поза прыжка, затем резко поза
	# падения. Отсюда «дёрганое» переключение.
	#
	# Теперь поза в воздухе ОДНА и плавно зависит от вертикальной скорости:
	# руки тянутся вперёд тем сильнее, чем быстрее падение; при подъёме —
	# ближе к телу. Никаких переключений между двумя разными позами.
	#
	# Порог нужен только для ОТРЫВА: сход со ступеньки в 10 см не должен
	# считаться полётом.
	var air := not is_on_floor() and not _stepped_up
	if air:
		# Запоминаем САМУЮ ВЫСОКУЮ точку полёта: от неё считаем падение
		if _fall_start_y < -1e9:
			_fall_start_y = global_position.y
		else:
			_fall_start_y = maxf(_fall_start_y, global_position.y)
		_air_time += delta
	else:
		_fall_start_y = -1e9
		_air_time = 0.0
	var fall_height := 0.0
	if _fall_start_y > -1e9:
		fall_height = _fall_start_y - global_position.y
	# Полёт = оторвались от земли И (поднимаемся ИЛИ пролетели достаточно
	# ИЛИ уже в воздухе дольше AIR_GRACE).
	#
	# AIR_GRACE закрывает «мёртвую зону» в верхней точке прыжка, где
	# скорость почти нулевая, а высота ещё не набралась: без него на этом
	# кадре поза на миг возвращалась в стойку — и было видно резкое
	# переключение посреди полёта.
	var flying := air and (velocity.y > 0.05
			or fall_height > FALL_MIN_HEIGHT
			or _air_time > AIR_GRACE)
	var grounded := not flying
	rig.animate(delta, _speed01, grounded, velocity.y, look_pitch)
	_stepped_up = false


# Камера считается в МИРОВЫХ координатах: body_yaw — куда повёрнуто тело,
# orbit_yaw — насколько камера облетела его. Дистанция управляется колесом
# мыши (зум): на минимуме камера входит в голову и получается вид от первого
# лица, на максимуме — обзор со стороны.
func _update_camera(delta: float) -> void:
	if camera == null:
		return
	var pivot := global_position + Vector3(0, _eye_base_y(), 0)
	# Вид от первого лица: камера строго в голове, БЕЗ сглаживания.
	#
	# Раньше позиция плавно догоняла голову (lerp), а угол ставился сразу —
	# из-за рассинхрона картинка дёргалась при резком повороте. Теперь при
	# минимальном зуме камера ставится жёстко: смотреть из глаз нужно точно.
	if cam_zoom <= ZOOM_FIRST_PERSON + 0.001:
		camera.global_position = global_position + Vector3(0, _eye_y(), 0)
		camera.rotation = Vector3(look_pitch, body_yaw + orbit_yaw, 0)
		return
	# Третье лицо: камера ПОЗАДИ и на высоте глаз.
	#
	# look_pitch > 0 — взгляд ВВЕРХ: камера опускается по дуге и смотрит
	# вверх. Поэтому берём -sin: при взгляде вверх камера уходит вниз.
	#
	# Высоту берём у НЕАНИМИРОВАННОЙ головы (_eye_base_y): шарнир головы
	# покачивается вместе с анимацией, и камера дрожала в такт шагам.
	var yaw := body_yaw + orbit_yaw
	var orbit := Vector3(0, -sin(look_pitch), cos(look_pitch))
	var spin := Basis(Vector3.UP, yaw)
	# СТЕНЫ: считаем ДОПУСТИМУЮ дистанцию и сглаживаем её ОТДЕЛЬНО.
	#
	# Если сглаживать саму позицию, при резком появлении стены камера
	# прыгает, а при уходе луча — так же резко возвращается. Держим плавную
	# величину _cam_dist: она быстро сокращается (чтобы не залезть в стену)
	# и медленно растёт обратно.
	#
	# Дистанцию ограничиваем ТЕКУЩИМ ЗУМОМ: колесо мыши задаёт, насколько
	# далеко камера может отойти от персонажа.
	var wanted: float = minf(_wall_distance(pivot), cam_zoom)
	_cam_dist = _smooth_cam_dist(_cam_dist, wanted, delta)
	# ВАРИАНТ C: на больших углах облёта камера отходит дальше.
	#
	# На 0° (за спиной) дистанция обычная. К 180° она растёт, и герой виден
	# СО СТОРОНЫ, а не в упор. Так облёт остаётся полным (360°), но игрок
	# не упирается взглядом в собственную голову.
	var dist_factor := _orbit_distance_factor(orbit_yaw)
	camera.global_position = pivot + (spin * orbit) * (_cam_dist * dist_factor)
	# Наклон задаём явно от look_pitch (иначе мышь работает наоборот),
	# а рыскание — полным углом обзора.
	camera.rotation = Vector3(look_pitch, yaw, 0)

# Множитель дистанции камеры в зависимости от угла облёта.
#
#   0°   -> 1.0  (обычный вид из-за спины)
#   90°  -> 1.35 (сбоку — чуть дальше, видно профиль)
#   180° -> 1.8  (спереди — камера отходит, герой виден целиком)
#
# Формула: 1 + ORBIT_ZOOM * (1 - cos(yaw)) / 2
#   cos(0)   = 1  -> 1 + 0        = 1.0
#   cos(90)  = 0  -> 1 + ZOOM/2
#   cos(180) = -1 -> 1 + ZOOM
func _orbit_distance_factor(yaw: float) -> float:
	var t: float = (1.0 - cos(yaw)) * 0.5
	return 1.0 + ORBIT_ZOOM * t


# Сглаживание дистанции камеры.
#
# Сокращение — БЫСТРОЕ (иначе камера успеет пройти сквозь стену), возврат —
# ПЛАВНЫЙ (иначе при выходе из-за угла камера «выстреливает» назад).
func _smooth_cam_dist(current: float, wanted: float, delta: float) -> float:
	if wanted < current:
		return move_toward(current, wanted, delta * CAM_IN_SPEED)
	return move_toward(current, wanted, delta * CAM_OUT_SPEED)


# Максимальная дистанция камеры без столкновения со стенами.
# Луч идёт из точки обзора (голова) назад, вдоль оси взгляда.
# pivot — МИРОВАЯ точка обзора, считаем и луч в мире.
func _wall_distance(pivot: Vector3) -> float:
	var world := get_world_3d()
	if world == null:
		return cam_zoom
	var space := world.direct_space_state
	if space == null:
		return cam_zoom
	# Направление «назад» вдоль взгляда: наклон по look_pitch и полный
	# угол обзора (тело + орбита). Без этого луч смотрел бы не туда, где
	# стоит камера, и проверка стен срабатывала бы не там.
	var back_dir := Basis(Vector3.UP, body_yaw + orbit_yaw) \
			* Vector3(0, -sin(look_pitch), cos(look_pitch)).normalized()
	# Луч пускаем на текущую дистанцию зума: дальше камера и не уйдёт
	var to_world := pivot + back_dir * cam_zoom
	var query := PhysicsRayQueryParameters3D.create(pivot, to_world)
	query.collision_mask = 1          # только мир (блоки/земля)
	query.collide_with_areas = false
	query.exclude = [get_rid()]       # сам игрок не мешает
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return cam_zoom
	var point: Vector3 = hit["position"]
	var dist := pivot.distance_to(point) - CAMERA_MARGIN
	return clampf(dist, CAM_MIN_DIST, cam_zoom)
