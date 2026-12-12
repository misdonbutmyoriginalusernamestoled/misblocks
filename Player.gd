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
const ChatBubbleScript = preload("res://ChatBubble.gd")
const Materials = preload("res://Materials.gd")
# Пользовательские настройки камеры (чувствительность и инверсия осей).
const SettingsScript = preload("res://Settings.gd")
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
# Скорость АНИМИРОВАННОГО зума: камера не прыгает на новую дистанцию, а
# плавно догоняет цель (колесо/V). Больше — быстрее.
const ZOOM_ANIM_RATE := 14.0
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
# СИЛА ТОЛКАНИЯ. CharacterBody3D сам по себе не двигает RigidBody3D: игрок
# упирается в свободный блок и останавливается. Прикладываем горизонтальную
# силу к телу, в которое упёрлись. Масса блока = его объём, поэтому маленький
# блок легко катится, а большая плита или тяжёлая сварка двигаются медленно.
const PUSH_FORCE := 20.0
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
var chat_bubble = null

# ==================== ЗДОРОВЬЕ И СМЕРТЬ ====================
# Возможность умереть: здоровье, урон и смерть с разлётом частей тела.
# Смерть наступает от большого падения, падения в пустоту или от
# take_damage()/kill() (например, из скрипта или опасного блока).
signal died
signal respawned

# Dev console modes
var noclip := false
var flying := false

# Через сколько секунд после смерти персонаж возрождается сам.
const AUTO_RESPAWN_DELAY := 3.0
# Поколение смерти: респавн отменяет отложенный автовозврат.
var _death_gen := 0
signal health_changed(health: float, max_health: float)

const MAX_HEALTH := 100.0
# Упал ниже этой высоты — «пустота», страховка от бесконечного падения.
const VOID_KILL_Y := -60.0
const MAX_FALL_SPEED := 30.0

var health := MAX_HEALTH
var max_health := MAX_HEALTH
var is_dead := false
var _spawn_position := Vector3.ZERO
# Облик, чтобы вернуть его после респавна (риг пересобирается).
var _appearance_cache: Dictionary = {}
# Физические обломки после смерти (освобождаются через несколько секунд).
var _death_parts: Array = []

var input_enabled := true
# Дистанция камеры, задаваемая колесом мыши. Заменяет переключение вида:
# на минимуме камера в голове (первое лицо), на максимуме — обзор со стороны.
var cam_zoom := ZOOM_DEFAULT
# Цель анимации зума (колесо/V меняет её, cam_zoom плавно догоняет).
var zoom_target := ZOOM_DEFAULT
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

# --- мобильное управление ---
# Virtual joystick and touch buttons write here; keyboard/mouse still work.
# touch_move is local input (-1..1, forward = -y). touch_look is accumulated
# look delta in pixels and is consumed at the start of the physics frame.
var touch_move := Vector2.ZERO
var touch_look := Vector2.ZERO
var touch_jump := false
var touch_down := false
var touch_sprint := false

func set_touch_move(value: Vector2) -> void:
	touch_move = value.limit_length(1.0)

func set_touch_jump(pressed: bool) -> void:
	touch_jump = pressed

func set_touch_down(pressed: bool) -> void:
	touch_down = pressed

func set_touch_sprint(pressed: bool) -> void:
	touch_sprint = pressed

func add_touch_look(relative: Vector2) -> void:
	touch_look += relative

func zoom_by(amount: float) -> void:
	zoom_target = clampf(zoom_target + amount, ZOOM_FIRST_PERSON, ZOOM_MAX)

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
# Та же точка, но В ЛОКАЛЬНЫХ координатах сиденья. Пересчитывается каждый
# физический кадр из текущего трансформа сиденья, поэтому на движущемся
# объекте (поезд, платформа, лифт) игрок едет вместе с ним, а не остаётся
# висеть в воздухе там, где сел.
var _seat_local := Vector3.ZERO


func _ready():
	add_to_group("mb_players")
	collision_layer = 2
	collision_mask = 1
	safe_margin = 0.03
	floor_snap_length = 0.25             # только блоки/земля мира
	_spawn_position = global_position
	_build_rig()
	_build_chat_bubble()
	_build_collision()
	_build_camera()


func _build_chat_bubble() -> void:
	if chat_bubble != null and is_instance_valid(chat_bubble):
		chat_bubble.queue_free()
	var top := 2.4
	if rig != null:
		top = rig.top_from_center + 0.55
	chat_bubble = ChatBubbleScript.new()
	chat_bubble.name = "ChatBubble"
	chat_bubble.setup(top)
	add_child(chat_bubble)


func show_chat(text: String) -> void:
	if chat_bubble == null:
		return
	chat_bubble.say(text)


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
	# Запоминаем точку посадки в системе координат СИДЕНЬЯ: дальше каждый
	# кадр она берётся из живого трансформа сиденья (см. _follow_seat).
	_seat_local = seat.global_transform.affine_inverse() * _seat_anchor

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
	# Скорость движущегося сиденья передаём игроку: иначе, встав с поезда на
	# ходу, персонаж мгновенно останавливается относительно земли и его
	# «сдувает» назад. Так он хотя бы сходит по инерции.
	if _seat_node.has_meta("physics_body"):
		var seat_body = _seat_node.get_meta("physics_body")
		if seat_body is RigidBody3D and is_instance_valid(seat_body):
			velocity = (seat_body as RigidBody3D).linear_velocity
	# Запоминаем, с какого сиденья встали: пока игрок над ним, не садимся.
	_cleared_seat = _seat_node
	# ВЫХОДИМ ИЗ ГАБАРИТА СИДЕНЬЯ.
	#
	# В позе сидения центр тела стоит на уровне таза (seat_top + 0.32).
	# Если просто снять позу, капсула/ноги остаются ВНУТРИ объёма площадки —
	# персонаж «застревает в сиденье». Поднимать вверх нельзя: в вагоне
	# низкий потолок. Поэтому шагаем вперёд — туда, куда были направлены
	# ноги при сидении (локальная +Z сиденья).
	var seat_xf: Transform3D = _seat_node.global_transform
	var fwd: Vector3 = seat_xf.basis * Vector3(0, 0, 1)
	fwd.y = 0.0
	if fwd.length_squared() < 0.000001:
		fwd = Vector3(0, 0, 1)
	fwd = fwd.normalized()
	var seat_aabb: AABB = _seat_node.get_aabb()
	var seat_sc: Vector3 = seat_xf.basis.get_scale()
	var seat_half_depth: float = seat_aabb.size.z * absf(seat_sc.z) * 0.5
	var body_r := maxf(_torso_width() * 0.5, 0.2)
	global_position += fwd * (seat_half_depth + body_r + 0.12)
	_seat_node = null
	_no_sit_timer = NO_SIT_AFTER_STAND
	if rig != null:
		rig.set_sitting(false)
	# Выпрямляем тело: наклон сиденья НЕ должен оставаться на ходьбе.
	rotation = Vector3(0, rotation.y, 0)
	print("🚶 Stood up")


func is_sitting() -> bool:
	return _seat_node != null


func get_seat_id() -> String:
	if _seat_node == null or not is_instance_valid(_seat_node):
		return ""
	return str(_seat_node.get_meta("id", ""))


func get_seat_local() -> Vector3:
	return _seat_local if _seat_node != null else Vector3.ZERO


# Держит игрока на сиденье, которое может ДВИГАТЬСЯ.
#
# Раньше позиция посадки считалась один раз в sit_on() и дальше каждый кадр
# присваивалась как константа. На неподвижном стуле это работало, но на
# поезде/платформе сиденье уезжало, а игрок оставался на месте.
#
# Теперь хранится ЛОКАЛЬНЫЙ якорь (_seat_local), и мировая точка каждый кадр
# берётся из текущего global_transform сиденья. Поворот и наклон тоже
# обновляются — на повороте состава игрок поворачивается вместе с вагоном.
func _follow_seat() -> void:
	if _seat_node == null or not is_instance_valid(_seat_node):
		# Сиденье удалили/развалили — аккуратно встаём, а не висим в воздухе.
		stand_up()
		return
	var xf: Transform3D = _seat_node.global_transform
	global_position = xf * _seat_local
	_seat_anchor = global_position
	var b: Basis = xf.basis
	var e := b.get_euler()
	rotation = Vector3(e.x, atan2(b.z.x, b.z.z), e.z)
	body_yaw = rotation.y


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
	if input_enabled and (Input.is_physical_key_pressed(KEY_SPACE) or touch_jump):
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
	if _seat_is_taken(seat):
		return
	sit_on(seat)


func _seat_is_taken(seat: MeshInstance3D) -> bool:
	var seat_id := str(seat.get_meta("id", ""))
	if seat_id.is_empty():
		return false
	for other in get_tree().get_nodes_in_group("mb_players"):
		if other == self or not is_instance_valid(other):
			continue
		if other.has_method("get_seat_id") and str(other.get_seat_id()) == seat_id:
			return true
	return false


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
	# При респавне рига ещё нет, но старый мог остаться пустым узлом после
	# того, как части тела разлетелись. Убираем его, чтобы не копить узлы.
	if rig != null and is_instance_valid(rig):
		rig.queue_free()
		rig = null
	_model_blocks = _load_model_blocks()
	if _model_blocks.is_empty():
		_model_blocks = _fallback_model()
		print("🧍 Player: using the built-in model (file not found)")
	else:
		print("🧍 Player: model built from ", _model_blocks.size(), " parts")

	rig = AvatarRigScript.new()
	rig.name = "Rig"
	add_child(rig)
	if not rig.build_from_blocks(_model_blocks):
		push_warning("Player: failed to build the rig from the model")
	# Диагностика: видно, где оказались ступни и голова ОТНОСИТЕЛЬНО аватара.
	# Ступни должны быть примерно на -foot_offset, голова на +head_offset.
	print("🧍 Player rig: foot=", rig.bottom_from_center,
		" head=", rig.top_from_center,
		" torso_w=", rig.part_size("torso").x,
		" eye=", rig.eye_height())

# Облик из аккаунта сайта (игровой клиент): цвета кожи/рубашки и лицо.
# Ключи "skin", "shirt", "face"; пустые значения не трогают модель.
func apply_appearance(appearance: Dictionary) -> void:
	if rig == null or not is_instance_valid(rig):
		return
	if appearance.is_empty():
		return
	_appearance_cache = appearance.duplicate(true)
	rig.apply_appearance(
		str(appearance.get("skin", "")),
		str(appearance.get("shirt", "")),
		str(appearance.get("face", "")),
		appearance.get("accessories", {}),
		str(appearance.get("wornShirt", "")))


# Ищет модель игрока: сначала в загруженном мире, потом файл.
func _load_model_blocks() -> Array:
	# 1) Модель "Player" в мире (её мог поставить пользователь в редакторе)
	var from_world := _find_player_model_in_world()
	if not from_world.is_empty():
		print("🧍 Player: model found in the world")
		return from_world
	# 2) Файл res://Player.mbproj
	var from_file := _read_mbproj(PLAYER_MODEL_PATH)
	if not from_file.is_empty():
		print("🧍 Player: model loaded from ", PLAYER_MODEL_PATH)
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
#
# ВЕРХ ХИТБОКСА ЗАНИЖЕН: голова в коллизию НЕ входит. Капсула доходит
# только до плеч (65% от роста над центром), поэтому персонаж может
# проходить под низкими выступами, а попадания «в голову» физически
# не регистрируются капсулой. Вид от первого лица не затрагивается —
# камера берёт высоту глаз из рига, а не из капсулы.
func _build_collision() -> void:
	var top := 0.6
	var bot := -0.6
	var r := 0.25
	if rig != null:
		# Верх капсулы — уровень плеч, а не макушки.
		# Коэффициент 0.65: при top_from_center ≈ 1.35 получаем ≈ 0.88 м
		# над центром. Меняйте под нужную высоту: 0.5 — по грудь,
		# 0.75 — почти по шею.
		top = maxf(rig.top_from_center * 0.65, 0.2)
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
	# Мёртвому управление не включаем даже если закрывается меню паузы:
	# вернуть его может только respawn().
	input_enabled = enabled and not is_dead


# ---------------------------------------------------------------- смерть

# Получить урон. source_dir — направление удара/взрыва (для разлёта частей).
func take_damage(amount: float, source_dir: Vector3 = Vector3.ZERO) -> void:
	if is_dead or amount <= 0.0:
		return
	health = maxf(0.0, health - amount)
	health_changed.emit(health, max_health)
	if health <= 0.0:
		die(source_dir)


# Мгновенная смерть (опасный блок, скрипт, пустота).
func kill(source_dir: Vector3 = Vector3.ZERO) -> void:
	if is_dead:
		return
	health = 0.0
	health_changed.emit(health, max_health)
	die(source_dir)


# Лечение (из скрипта: лава ранит, аптечка лечит).
func heal(amount: float) -> void:
	if is_dead or amount <= 0.0:
		return
	health = minf(max_health, health + amount)
	health_changed.emit(health, max_health)


# Установить здоровье напрямую (0..max). 0 — смерть.
func set_health(value: float) -> void:
	if is_dead:
		return
	health = clampf(value, 0.0, max_health)
	health_changed.emit(health, max_health)
	if health <= 0.0:
		die()


# СМЕРТЬ:
#   * лицо становится грустным;
#   * части тела отрываются и разлетаются в стороны от ударной волны;
#   * управление выключается, персонаж не двигается;
#   * HUD показывает меню с кнопкой Respawn.
func die(shock_dir: Vector3 = Vector3.ZERO) -> void:
	if is_dead:
		return
	is_dead = true
	health = 0.0
	input_enabled = false
	velocity = Vector3.ZERO
	# Курсор освобождаем: игрок должен нажать Respawn, а не крутить камеру.
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

	var host := get_parent()
	if host == null:
		host = self
	var dir := Vector3(shock_dir.x, 0.0, shock_dir.z)
	if dir.length() < 0.05:
		dir = -global_transform.basis.z
	dir = dir.normalized()

	if rig != null and is_instance_valid(rig):
		# Грустное лицо ДО отрыва головы, чтобы оно уехало вместе с ней.
		rig.set_face("sad")
		var keys: Array = rig.parts.keys()
		for i in range(keys.size()):
			var mesh: MeshInstance3D = rig.parts[keys[i]]
			if mesh == null or not is_instance_valid(mesh):
				continue
			_spawn_death_part(host, mesh, dir, i)
		_cleanup_death_parts()

	# Коллизия больше не мешает живым игрокам.
	collision_layer = 0
	collision_mask = 0
	died.emit()
	print("💀 Player died at ", global_position, " vel=", velocity, " floor=", is_on_floor())
	# АВТО-РЕСПАВН: через AUTO_RESPAWN_DELAY секунд персонаж возвращается
	# сам, без меню. Поколение нужно, чтобы ручной Respawn (или повторная
	# смерть) отменял уже запущенный таймер и не было двойного возрождения.
	_death_gen += 1
	_auto_respawn(_death_gen)


func _auto_respawn(gen: int) -> void:
	if not is_inside_tree():
		return
	await get_tree().create_timer(AUTO_RESPAWN_DELAY).timeout
	if not is_instance_valid(self):
		return
	if gen != _death_gen:
		return
	if is_dead:
		respawn()


# Отрывает часть тела и превращает её в ФИЗИЧЕСКИЙ обломок:
# летит от ударной волны, падает, стукается о мир и кувыркается.
func _spawn_death_part(host: Node, mesh: MeshInstance3D, dir: Vector3, index: int) -> void:
	var xform := mesh.global_transform
	var world_scale := xform.basis.get_scale().abs()
	var aabb := mesh.get_aabb()
	var rb := RigidBody3D.new()
	rb.name = "DeathPart" + str(index)
	# Слой 4: обломки сталкиваются с миром (слой 1), но НЕ с игроком
	# (у персонажа маска 1, поэтому слой 4 его не задевает).
	rb.collision_layer = 4
	rb.collision_mask = 1
	rb.mass = 0.6
	host.add_child(rb)
	rb.global_transform = Transform3D(Basis.IDENTITY, xform.origin)

	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(
		maxf(aabb.size.x * world_scale.x, 0.05),
		maxf(aabb.size.y * world_scale.y, 0.05),
		maxf(aabb.size.z * world_scale.z, 0.05))
	shape.shape = box
	rb.add_child(shape)

	# Меш переносим внутрь физического тела с сохранением мировой позы.
	mesh.reparent(rb, true)

	# Импульс: в сторону удара + вверх + случайный боковой разброс.
	var side := Vector3(
		randf_range(-1.0, 1.0),
		randf_range(0.2, 0.8),
		randf_range(-0.8, 0.8))
	var push := (dir * 1.6 + side).normalized()
	rb.linear_velocity = push * randf_range(3.5, 6.5) + Vector3.UP * randf_range(1.0, 3.0)
	rb.angular_velocity = Vector3(
		randf_range(-7.0, 7.0),
		randf_range(-7.0, 7.0),
		randf_range(-7.0, 7.0))
	_death_parts.append(rb)


# Убрать физические обломки через несколько секунд, чтобы не копились.
func _cleanup_death_parts(delay: float = 3.0) -> void:
	var pending: Array = _death_parts.duplicate()
	_death_parts.clear()
	if pending.is_empty():
		return
	await get_tree().create_timer(delay).timeout
	for part in pending:
		if is_instance_valid(part):
			part.queue_free()


# Респавн на исходной точке появления.
func respawn(at_position: Variant = null) -> void:
	if not is_dead:
		return
	# Отменяем отложенный авто-респавн этой смерти.
	_death_gen += 1
	is_dead = false
	health = max_health
	input_enabled = true
	collision_layer = 2
	collision_mask = 1
	velocity = Vector3.ZERO
	if at_position is Vector3:
		global_position = at_position
	else:
		global_position = _spawn_position
	# Риг пересобираем: его части улетели при смерти.
	_build_rig()
	if not _appearance_cache.is_empty():
		rig.apply_appearance(
			str(_appearance_cache.get("skin", "")),
			str(_appearance_cache.get("shirt", "")),
			str(_appearance_cache.get("face", "")),
			_appearance_cache.get("accessories", {}),
			str(_appearance_cache.get("wornShirt", "")))
	respawned.emit()
	health_changed.emit(health, max_health)
	# Возвращаем режим мыши: в LOCK-режиме захватываем обратно, иначе
	# оставляем свободной (обычный режим вращает обзор по ПКМ).
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED if lock_mode else Input.MOUSE_MODE_VISIBLE)
	print("💚 Player respawned at ", global_position)


# Полный сброс по кнопке Respawn: персонаж умирает (лицо/разлёт частей)
# и через короткую паузу возрождается на точке появления. Работает и когда
# он уже мёртв (тогда сразу respawn).
func die_and_respawn(delay: float = 0.9) -> void:
	if is_dead:
		respawn()
		return
	kill()
	await get_tree().create_timer(delay).timeout
	if is_instance_valid(self) and is_dead:
		respawn()


# ---------------------------------------------------------------- ввод

func _apply_look_relative(relative: Vector2) -> void:
	# Пользовательские чувствительность и инверсия. Знак оси:
	# обычный обзор — минус к relative, инверсия переключает на плюс.
	var sens := SettingsScript.get_camera_sensitivity()
	var yaw_sign := 1.0 if SettingsScript.get_camera_invert_x() else -1.0
	var pitch_sign := 1.0 if SettingsScript.get_camera_invert_y() else -1.0
	# В шутерском режиме и в виде от первого лица (камера в голове)
	# мышь/палец вращает ТЕЛО. Дистанция камеры близка к нулю — определяем
	# первое лицо по зуму, а не по отдельному флагу.
	if lock_mode or cam_zoom <= ZOOM_FIRST_PERSON + 0.001:
		body_yaw += yaw_sign * relative.x * MOUSE_SENS * sens
		orbit_yaw = 0.0
		look_pitch = clampf(look_pitch + pitch_sign * relative.y * MOUSE_SENS * sens, -1.4, 1.4)
	else:
		# ОРБИТА — ПОЛНЫЙ ОБОРОТ 360°.
		orbit_yaw += yaw_sign * relative.x * ORBIT_SENS * sens
		orbit_yaw = wrapf(orbit_yaw, -PI, PI)
		look_pitch = clampf(look_pitch + pitch_sign * relative.y * ORBIT_SENS * sens, -1.2, 1.2)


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
		# V — быстрый переход между третьим и первым лицом. Колесо мыши
		# тоже работает (плавный зум), но V удобен, когда нужно мгновенно.
		if key.keycode == KEY_V:
			# Мгновенный выбор цели; сама камера поедет плавно (см. _update_camera).
			zoom_target = ZOOM_DEFAULT if zoom_target <= ZOOM_FIRST_PERSON + 0.001 \
					else ZOOM_FIRST_PERSON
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
			zoom_target = clampf(zoom_target - ZOOM_STEP, ZOOM_FIRST_PERSON, ZOOM_MAX)
			get_viewport().set_input_as_handled()
			return
		if wheel.pressed and wheel.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_target = clampf(zoom_target + ZOOM_STEP, ZOOM_FIRST_PERSON, ZOOM_MAX)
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
		_apply_look_relative(mm.relative)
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
var _wants_move := false
var _unstick_timer := 0.0
var _unstick_anchor := Vector3.ZERO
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



func max_speed_for_mode() -> float:
	var base := SPEED
	if input_enabled and (Input.is_physical_key_pressed(KEY_SHIFT) or touch_sprint):
		base = SPEED * RUN_MULT
	if flying or noclip:
		base *= 1.6
	return base

func _physics_process(delta):
	# МЁРТВ: физика движения отключена, камера остаётся на месте.
	if is_dead:
		_update_camera(delta)
		return
	# Падение в пустоту.
	if global_position.y < VOID_KILL_Y:
		kill()
		return

	# Мобильный обзор: накопленный свайп применяется один раз за кадр.
	if touch_look.length_squared() > 0.0001:
		_apply_look_relative(touch_look)
		touch_look = Vector2.ZERO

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
			if Input.is_physical_key_pressed(KEY_SPACE) or touch_jump:
				want_up = true
		if want_up:
			stand_up()
			# Дальше идём обычным путём — автопосадка заблокирована, пока
			# персонаж не сойдёт с площадки.
		else:
			# Держим позицию жёстко и едем вместе с сиденьем: точка посадки
			# пересчитывается из живого трансформа сиденья каждый кадр.
			_follow_seat()
			# Наследуем линейную скорость сиденья, чтобы физическое тело
			# персонажа не отставало от движущегося объекта (поезд, платформа,
			# лифт) и не «выпрыгивал» назад при смене кадров.
			if _seat_node.has_meta("physics_body"):
				var seat_body = _seat_node.get_meta("physics_body")
				if seat_body is RigidBody3D and is_instance_valid(seat_body):
					velocity = (seat_body as RigidBody3D).linear_velocity
				else:
					velocity = Vector3.ZERO
			else:
				velocity = Vector3.ZERO
			# Анимация сидения всё равно обновляется (для плавного перехода)
			if rig != null:
				rig.animate(delta, 0.0, true, 0.0, 0.0)
			_update_camera(delta)
			# Обновляем видимость и на сиденье: иначе, войдя в первое лицо
			# и отдалив камеру, персонаж оставался невидимым на стуле.
			_update_rig_visibility()
			return

	var max_speed := max_speed_for_mode()

	if flying or noclip:
		velocity.y = 0.0
		if input_enabled:
			if Input.is_physical_key_pressed(KEY_SPACE) or touch_jump:
				velocity.y = max_speed
			elif Input.is_physical_key_pressed(KEY_CTRL) or touch_down:
				velocity.y = -max_speed
	elif not is_on_floor():
		velocity.y = maxf(velocity.y - GRAVITY * delta, -MAX_FALL_SPEED)

	# АВТОМАТИЧЕСКАЯ ПОСАДКА: стоит на сиденье — сразу садится.
	_try_auto_sit()
	if is_sitting():
		if rig != null:
			rig.animate(delta, 0.0, true, 0.0, 0.0)
		_update_camera(delta)
		_update_rig_visibility()
		return

	rotation.y = lerp_angle(rotation.y, body_yaw,
			clampf(delta * BODY_TURN_SPEED, 0.0, 1.0))

	if input_enabled:
		if not flying and not noclip and (Input.is_physical_key_pressed(KEY_SPACE) or touch_jump) and is_on_floor():
			velocity.y = JUMP_VELOCITY

		var input_dir := Vector2.ZERO
		_wants_move = false
		if touch_move.length() > 0.01:
			input_dir = touch_move
		else:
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
		_wants_move = input_enabled and input_dir.length() > 0.01

		var view_yaw := body_yaw + orbit_yaw
		var cam_basis := Basis(Vector3.UP, view_yaw)
		var direction = (cam_basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()
		if direction:
			velocity.x = direction.x * max_speed
			velocity.z = direction.z * max_speed
			if not lock_mode:
				var forward_amount: float = -input_dir.y
				if forward_amount > 0.01:
					var delta_yaw := wrapf(view_yaw - body_yaw, -PI, PI)
					var step := delta_yaw * clampf(delta * BODY_TURN_SPEED, 0.0, 1.0)
					body_yaw += step
					orbit_yaw -= step
					orbit_yaw = wrapf(orbit_yaw, -PI, PI)
		else:
			velocity.x = move_toward(velocity.x, 0.0, max_speed)
			velocity.z = move_toward(velocity.z, 0.0, max_speed)
	else:
		velocity.x = move_toward(velocity.x, 0.0, SPEED * 4.0)
		velocity.z = move_toward(velocity.z, 0.0, SPEED * 4.0)
		if flying or noclip:
			velocity.y = move_toward(velocity.y, 0.0, SPEED * 4.0)

	var prev_collide := collision_mask
	if noclip:
		collision_mask = 0
	move_and_slide()
	if noclip:
		collision_mask = prev_collide
	_push_rigid_bodies()
	_try_step_up()
	_update_unstick(delta)
	_update_animation(delta, max_speed)
	_update_camera(delta)
	_update_rig_visibility()


# ТОЛКАНИЕ СВОБОДНЫХ БЛОКОВ.
#
# Коллизии move_and_slide() сообщают, во что упёрся персонаж. Если это
# RigidBody3D (блок с Anchored = false или сварка), прикладываем к нему
# горизонтальную силу в направлении движения. Сила постоянная, а масса
# объекта равна его размеру — поэтому лёгкие блоки поддаются, тяжёлые
# сборки едут медленно, а не «прилипают» намертво.
func _push_rigid_bodies() -> void:
	# Сидя в транспорте персонаж движется вместе с ним. Если в этот момент
	# толкать тело сиденья, каждый кадр в точку контакта идёт сила — состав
	# начинает раскачиваться, переворачиваться и «залипать». Сидя ничего
	# не толкаем.
	if _seat_node != null:
		return
	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	if horizontal.length_squared() < 0.01:
		return
	var dir := horizontal.normalized()
	for i in get_slide_collision_count():
		var collision := get_slide_collision(i)
		var collider := collision.get_collider()
		if not (collider is RigidBody3D) or not is_instance_valid(collider):
			continue
		var body := collider as RigidBody3D
		# Транспорт с PhysicsMove (поезд, машина) игрок не толкает: иначе
		# персонаж может сдвинуть/опрокинуть состав или ограничить его
		# скорость до своей и «остановить» поезд.
		if body.has_meta("physics_move") and bool(body.get_meta("physics_move")):
			continue
		# Не толкаем то, что выше пояса: иначе персонаж «запускает» блоки
		# вверх, просто стоя под ними.
		var contact := collision.get_position()
		if contact.y > global_position.y + 1.2:
			continue
		body.sleeping = false
		body.apply_central_force(dir * PUSH_FORCE)
		# Не разгоняем блок быстрее самого игрока: иначе лёгкий куб
		# улетал от лёгкого касания.
		var along := body.linear_velocity.dot(dir)
		var limit := maxf(horizontal.length(), 1.0)
		if along > limit:
			body.linear_velocity -= dir * (along - limit)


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
func _update_unstick(delta: float) -> void:
	# CharacterBody can wedge itself between two convex/trimesh shapes. If the
	# player is pressing movement but the body has not moved for a second,
	# give a small upward nudge so they pop out instead of staying stuck.
	if is_sitting() or flying or noclip or not _wants_move or not is_on_floor():
		_unstick_timer = 0.0
		_unstick_anchor = global_position
		return
	var moved := Vector2(global_position.x - _unstick_anchor.x,
			global_position.z - _unstick_anchor.z).length()
	if moved > 0.04:
		_unstick_timer = 0.0
		_unstick_anchor = global_position
		return
	_unstick_timer += delta
	if _unstick_timer >= 1.0:
		_unstick_timer = 0.0
		_unstick_anchor = global_position
		global_position.y += 0.22
		velocity.y = 5.0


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


# Текущая амплитуда анимации (0..1) — отправляется по сети, чтобы чужие
# игроки анимировались по фактической скорости, а не по догадкам.
func get_anim_speed01() -> float:
	return _speed01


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
		# ПРИЗЕМЛЕНИЕ. Урона от высоты нет: падения не отнимают здоровье
		# и не убивают. Смерть возможна только через take_damage()/kill()
		# (скрипт, опасный блок) или падение в пустоту.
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
	var in_air := air and (velocity.y > 0.05
			or fall_height > FALL_MIN_HEIGHT
			or _air_time > AIR_GRACE)
	var grounded := not in_air
	rig.animate(delta, _speed01, grounded, velocity.y, look_pitch)
	_stepped_up = false


# Камера считается в МИРОВЫХ координатах: body_yaw — куда повёрнуто тело,
# orbit_yaw — насколько камера облетела его. Дистанция управляется колесом
# мыши (зум): на минимуме камера входит в голову и получается вид от первого
# лица, на максимуме — обзор со стороны.
func _update_camera(delta: float) -> void:
	if camera == null:
		return
	# АНИМИРОВАННЫЙ ЗУМ: колесо/V задают цель, а текущая дистанция плавно
	# догоняет её. Раньше cam_zoom менялся скачком на шаг колеса — отсюда
	# ощущение «телепорта» камеры вместо зума.
	cam_zoom = lerpf(cam_zoom, zoom_target,
			1.0 - exp(-ZOOM_ANIM_RATE * maxf(delta, 0.0)))
	if absf(cam_zoom - zoom_target) < 0.005:
		cam_zoom = zoom_target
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
