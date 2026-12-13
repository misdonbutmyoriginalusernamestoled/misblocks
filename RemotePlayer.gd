extends Node3D
class_name RemotePlayer

# ==================== RemotePlayer.gd ====================
# Представление ЧУЖОГО игрока: тот же аватар, что у локального игрока
# (AvatarRig из Player.mbproj), плюс табличка с ником.
#
# Без физики: позиция интерполируется к целевой, которая приходит по сети
# 20-25 раз в секунду. Анимация процедурная — по пройденному расстоянию,
# поэтому не требует передачи состояния шага по сети.
#
# ВАЖНО: setup() вызывается ДО add_child(), поэтому _ready ещё не выполнен.
# setup() только сохраняет данные, а применяются они в _ready.

const AvatarRigScript = preload("res://AvatarRig.gd")
const ChatBubbleScript = preload("res://ChatBubble.gd")

var rig: AvatarRig = null
var nick_label: Label3D
var chat_bubble = null
var body_color := Color(0.3, 0.6, 1.0)

var _peer_id := -1
var _nick := ""
var _spawn_pos := Vector3.ZERO

var _target_pos := Vector3.ZERO
var _target_rot_y := 0.0

# Параметры процедурной анимации: считаем их из фактического перемещения,
# а не получаем по сети — так трафик не растёт.
const WALK_FULL_SPEED := 6.0     # м/с, при которой амплитуда максимальна
const SPEED_SMOOTH := 8.0        # скорость выхода на новую амплитуду

var _prev_pos := Vector3.ZERO
var _speed01 := 0.0
var _vertical := 0.0
var _last_y := 0.0
# Облик из аккаунта (skin/shirt/face). Пусто — игрок будет залит цветом по
# peer_id, как раньше, когда обликов ещё не передавали.
var appearance: Dictionary = {}
var _last_appearance: Dictionary = {}

# Сохраняем параметры; применяются в _ready (нода ещё не в дереве).
func setup(peer_id: int, nickname: String, spawn_pos: Vector3, looks: Dictionary = {}):
	_peer_id = peer_id
	_nick = nickname
	_spawn_pos = spawn_pos
	appearance = looks.duplicate(true) if looks is Dictionary else {}
	name = "RemotePlayer_" + str(peer_id)

func _ready():
	add_to_group("mb_players")
	_build_rig()
	_build_nick_label()
	position = _spawn_pos
	_target_pos = _spawn_pos
	# ВАЖНО: предыдущая СЕТЕВАЯ позиция инициализируется стартовой точкой.
	#
	# Без этого первый же пакет давал «перемещение» от (0,0,0) до реальной
	# позиции — скорость получалась огромной, анимация на старте уходила в
	# максимальную амплитуду и дёргалась.
	_prev_net_pos = _spawn_pos
	_last_y = _spawn_pos.y
	_prev_pos = _spawn_pos
	# Разворот тела: сеть передаёт rotation.y игрока, а модель внутри рига
	# уже развёрнута на 180° (см. AvatarRig). Здесь просто повторяем угол.
	rotation.y = _target_rot_y


# Собирает аватар из ТОЙ ЖЕ модели, что у локального игрока.
#
# Модель берётся из Player.mbproj через Player.collect_player_model_blocks:
# чужой игрок выглядит ровно как свой, включая лицо и пропорции частей.
func _build_rig():
	rig = AvatarRigScript.new()
	add_child(rig)
	# Модель берём ТЕМ ЖЕ способом, что локальный Player: поиск модели
	# "Player" в мире -> файл res://Player.mbproj -> заглушка. Поэтому чужой
	# игрок выглядит ровно как свой.
	var blocks: Array = []
	var player_script = load("res://Player.gd")
	if player_script != null and player_script.has_method("collect_player_model_blocks"):
		blocks = player_script.collect_player_model_blocks(get_tree().root)
	if blocks.is_empty():
		blocks = _fallback_blocks()
	if not rig.build_from_blocks(blocks):
		push_warning("RemotePlayer: rig build failed, using fallback box")
		_build_fallback_box()
		return
	set_body_color(body_color)
	# Облик из аккаунта (если хост его передал) важнее «цвета по пиру»:
	# set_body_color заливает все части одним цветом, а apply_appearance
	# ставит правильные цвета кожи/рубашки и лицо. Override-материалы
	# выигрывают у материала меша, поэтому порядок именно такой.
	apply_appearance(appearance)
	var session = get_node_or_null("/root/ClientSession")
	if session != null and session.has_signal("custom_asset_ready") \
			and not session.custom_asset_ready.is_connected(_on_custom_asset_ready):
		session.custom_asset_ready.connect(_on_custom_asset_ready)


func _on_custom_asset_ready(_id: String) -> void:
	# A custom cosmetic used by this player just finished downloading.
	if not _last_appearance.is_empty():
		apply_appearance(_last_appearance)


# Облик удалённого игрока: те же ключи, что у локального Player.
func apply_appearance(data: Dictionary) -> void:
	if data.is_empty():
		return
	_last_appearance = data.duplicate(true)
	if rig == null or not is_instance_valid(rig):
		return
	rig.apply_appearance(
		str(data.get("skin", "")),
		str(data.get("shirt", "")),
		str(data.get("face", "")),
		data.get("accessories", {}),
		str(data.get("wornShirt", "")))


# Минимальный набор частей, если Player.mbproj недоступен.
func _fallback_blocks() -> Array:
	return [
		{"Name": "Torso", "X": 0.0, "Y": 1.7, "Z": -0.325,
			"SizeX": 0.35, "SizeY": 0.5, "SizeZ": 0.15},
		{"Name": "Head", "X": 0.0, "Y": 2.075, "Z": -0.325,
			"SizeX": 0.35, "SizeY": 0.25, "SizeZ": 0.15},
		{"Name": "LeftArm", "X": -0.2125, "Y": 1.7, "Z": -0.325,
			"SizeX": 0.075, "SizeY": 0.5, "SizeZ": 0.15},
		{"Name": "RightArm", "X": 0.2125, "Y": 1.7, "Z": -0.325,
			"SizeX": 0.075, "SizeY": 0.5, "SizeZ": 0.15},
		{"Name": "LeftLeg", "X": -0.1, "Y": 1.225, "Z": -0.325,
			"SizeX": 0.15, "SizeY": 0.45, "SizeZ": 0.15},
		{"Name": "RightLeg", "X": 0.1, "Y": 1.225, "Z": -0.325,
			"SizeX": 0.15, "SizeY": 0.45, "SizeZ": 0.15},
	]


# Простой бокс — только если риг собрать не удалось вообще.
func _build_fallback_box():
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.6, 1.8, 0.6)
	mesh.mesh = box
	mesh.position = Vector3(0, 0.9, 0)
	add_child(mesh)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = body_color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	box.surface_set_material(0, mat)


func _build_nick_label():
	nick_label = Label3D.new()
	nick_label.text = _nick
	nick_label.font = load("res://fonts/Montserrat-SemiBold.ttf")
	nick_label.font_size = 64
	nick_label.pixel_size = 0.006
	# Ник над головой: высота берётся у рига, а не жёстко, иначе у моделей
	# другого роста подпись висела бы внутри головы или слишком высоко.
	var top := 2.0
	if rig != null:
		top = rig.top_from_center + 0.45
	nick_label.position = Vector3(0, top, 0)
	nick_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	nick_label.outline_size = 12
	nick_label.outline_modulate = Color(0, 0, 0, 0.85)
	nick_label.modulate = Color(1, 1, 1)
	# Ник видно сквозь стены — так проще понимать, кто где находится
	nick_label.no_depth_test = true
	add_child(nick_label)

	chat_bubble = ChatBubbleScript.new()
	chat_bubble.name = "ChatBubble"
	chat_bubble.setup(top + 0.55)
	add_child(chat_bubble)


func get_nickname() -> String:
	return _nick


func show_chat(text: String) -> void:
	if chat_bubble == null:
		return
	chat_bubble.say(text)


func set_body_color(color: Color):
	body_color = color
	if rig == null:
		return
	# Перекрашиваем все части аватара одним плоским материалом: у чужого
	# игрока нет своих цветов частей, а цвет нужен для различия игроков.
	for key in rig.parts:
		var m: MeshInstance3D = rig.parts[key]
		if m == null or not is_instance_valid(m) or m.mesh == null:
			continue
		var mat := StandardMaterial3D.new()
		mat.albedo_color = color
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.mesh.surface_set_material(0, mat)


# Параметры сглаживания позиции.
#
# ПОЧЕМУ БЫСТРОЕ СГЛАЖИВАНИЕ ПО Y ЛОМАЛО ПРЫЖОК.
# Сеть присылает состояние ~20 раз в секунду. При V_SMOOTH = 30 и кадре
# 1/60 с коэффициент получался delta * 30 = 0.5 — то есть на каждом кадре
# позиция проскакивала ПОЛОВИНУ оставшегося расстояния. Это «догоняющее»
# сглаживание всегда ОВЕРШУТИРУЕТ: подходит к цели рывками, а на
# следующем пакете цель снова скачет. В прыжке это читалось как дрожь
# всего тела.
#
# Правильно — экспоненциальное сглаживание с ограничением сверху и
# заметно меньшей скоростью: 1 - exp(-k*dt) вместо k*dt. Оно никогда не
# перелетает цель, а ограничение 0.35 за кадр не даёт «прыгнуть» на
# половину пути за один шаг.
const H_SMOOTH := 10.0
const V_SMOOTH := 14.0
# Верхний предел доли сближения за кадр — защита от рывков на редком FPS
const MAX_SMOOTH_STEP := 0.35
# Сглаживание вертикальной скорости для анимации. Без него руки дёргались
# с частотой сетевых пакетов: позиция приходит 20–25 раз в секунду, между
# пакетами dy = 0, а в момент пакета — скачок.
const ANIM_V_SMOOTH := 12.0

# Состояние, приходящее по сети (без интерполяции — это дискретные флаги):
var _on_ground := true
var _grounded_time := 1.0      # сколько секунд подряд мы «на земле»
# Сидит ли игрок (SeatBlock). Приходит по сети — иначе чужая модель стоит.
var _sitting := false
# Seat the remote player occupies: used to keep a rider glued to a moving
# seat instead of lagging behind the train because of network interpolation.
var _seat_id := ""
var _seat_node: Node3D = null
var _seat_local := Vector3.ZERO
# Наклон взгляда (рад): по нему поворачивается голова чужой модели.
var _look_pitch := 0.0
# Предыдущая СЕТЕВАЯ позиция — для честного расчёта скорости ходьбы.
var _prev_net_pos := Vector3.ZERO
# Амплитуда анимации, присланная владельцем (0..1). -1 = не передавалась,
# тогда работает старый расчёт по перемещению цели.
var _net_speed01 := -1.0

func set_target(new_pos: Vector3, rot_y: float, on_ground: bool = true):
	_target_pos = new_pos
	_target_rot_y = rot_y
	_on_ground = on_ground


# Полное состояние с дополнительными флагами: сидение и наклон взгляда.
# Отдельный метод, чтобы старый вызов set_target(3 аргумента) продолжал
# работать — он используется в нескольких местах.
func set_full_state(new_pos: Vector3, rot_y: float, on_ground: bool,
		sitting: bool, look_pitch: float, speed01: float = -1.0,
		seat_id: String = "", seat_local: Vector3 = Vector3.ZERO) -> void:
	_target_pos = new_pos
	_target_rot_y = rot_y
	_on_ground = on_ground
	_sitting = sitting
	_look_pitch = look_pitch
	_net_speed01 = speed01
	_seat_id = seat_id
	_seat_local = seat_local


func set_seat_node(node: Node3D) -> void:
	_seat_node = node


func get_seat_id() -> String:
	return _seat_id


func _physics_process(delta):
	# ЭКСПОНЕНЦИАЛЬНОЕ СГЛАЖИВАНИЕ ВМЕСТО ЛИНЕЙНОГО.
	#
	# lerp(pos, target, k*delta) при большом k уходит за цель и дёргается,
	# когда цель приходит рывками (сеть 20 Гц). Формула 1 - exp(-k*dt) даёт
	# плавное асимптотическое приближение без перелёта. Ограничение
	# MAX_SMOOTH_STEP страхует на случай провала кадров.
	var h_t := 1.0 - exp(-H_SMOOTH * delta)
	var v_t := 1.0 - exp(-V_SMOOTH * delta)
	h_t = clampf(h_t, 0.0, MAX_SMOOTH_STEP)
	v_t = clampf(v_t, 0.0, MAX_SMOOTH_STEP)
	var to_target := _target_pos - position
	if _sitting and _seat_node != null and is_instance_valid(_seat_node):
		# A rider is pinned to the actual seat transform, so a moving train does
		# not leave the remote avatar behind between network updates.
		position = _seat_node.global_transform * _seat_local
		var seat_b := _seat_node.global_transform.basis
		rotation.y = atan2(seat_b.z.x, seat_b.z.z)
	elif to_target.length() > 0.0005:
		position.x = lerpf(position.x, _target_pos.x, h_t)
		position.z = lerpf(position.z, _target_pos.z, h_t)
		position.y = lerpf(position.y, _target_pos.y, v_t)
	# ПОВОРОТ ТЕЛА — ВСЕГДА, а не только при ходьбе.
	#
	# Раньше rotation.y сглаживался внутри условия «позиция не совпала с
	# целью»: когда игрок останавливался, поворот переставал обновляться, и
	# тело «застывало» под старым углом, пока не начнётся движение.
	rotation.y = lerp_angle(rotation.y, _target_rot_y, h_t) if not (_sitting and _seat_node != null and is_instance_valid(_seat_node)) else rotation.y
	if rig == null:
		return

	# СКОРОСТЬ ДЛЯ АНИМАЦИИ.
	#
	# Владелец присылает готовую амплитуду (0..1) в каждом пакете состояния.
	# Это надёжнее расчёта по разнице позиций: при 20-25 Гц и интерполяции
	# старый расчёт давал почти нулевую скорость, и руки/ноги не двигались.
	var target01 := 0.0
	if _net_speed01 >= 0.0:
		target01 = clampf(_net_speed01, 0.0, 1.0)
	else:
		# Совместимость со старым клиентом без поля speed.
		var net_moved := (_target_pos - _prev_net_pos).length()
		_prev_net_pos = _target_pos
		var inst_speed := net_moved / maxf(delta, 0.0001)
		target01 = clampf(inst_speed / WALK_FULL_SPEED, 0.0, 1.0)
	_speed01 = move_toward(_speed01, target01, delta * SPEED_SMOOTH)

	# ПОЛЁТ ОПРЕДЕЛЯЕМ ПО СЕТЕВОМУ ФЛАГУ, А НЕ ПО СКОРОСТИ.
	#
	# Приземление — МГНОВЕННО. Раньше _grounded_time росло до 1.0 со
	# скоростью 1/с, а порог был 0.5: после касания земли чужая модель
	# ещё полсекунды оставалась в позе падения. Со стороны это выглядело
	# так, будто анимация падения заканчивается слишком поздно.
	#
	# Взлёт по-прежнему с задержкой: если on_ground на один пакет стал
	# false (край ступеньки, дрожание сети), поза не должна дёргаться.
	if _on_ground:
		_grounded_time = 1.0
	else:
		_grounded_time = maxf(_grounded_time - delta * 8.0, 0.0)
	var grounded := _grounded_time > 0.5

	# Вертикальная скорость — только для ВЫБОРА ПОЗЫ (вверх или вниз).
	#
	# Считаем по УЖЕ ИНТЕРПОЛИРОВАННОЙ позиции, а не по _target_pos.
	# Цель меняется рывками раз в пакет (20–25 Гц): между пакетами dy = 0,
	# в момент пакета — большой скачок. Из-за этого угол рук в позе полёта
	# перескакивал с частотой сети — со стороны казалось, что руки трясутся.
	# Позиция после сглаживания меняется каждый кадр плавно, поэтому и
	# вертикальная скорость получается плавной. Дополнительно усредняем её.
	var dy := position.y - _last_y
	_last_y = position.y
	var inst_vertical := dy / maxf(delta, 0.0001)
	_vertical = lerpf(_vertical, inst_vertical,
			1.0 - exp(-ANIM_V_SMOOTH * delta))

	# СИДЕНИЕ ПЕРЕДАЁТСЯ В РИГ.
	#
	# Раньше сюда не доходило: чужая модель сидела стоя, хотя её владелец
	# уже сидел на SeatBlock.
	if rig.has_method("set_sitting"):
		rig.set_sitting(_sitting)

	# look_pitch — наклон головы. Передаём взгляд, иначе голова чужого
	# игрока всегда смотрит прямо, хотя владелец повернул её вверх/вниз.
	# LOD: remote players farther than 150 m skip the animation and body draw.
	# Position still interpolates every frame, so they pop back in correctly.
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		var far := cam.global_position.distance_squared_to(global_position) > 150.0 * 150.0
		rig.visible = not far
		if nick_label != null:
			nick_label.visible = not far
		if far:
			return

	rig.animate(delta, _speed01, grounded, _vertical, _look_pitch)
