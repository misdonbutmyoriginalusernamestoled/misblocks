extends Node
class_name ClickDispatcher

# ==================== ClickDispatcher.gd ====================
# ЛОВИТ КЛИКИ В ИГРОВОМ РЕЖИМЕ И РАЗДАЁТ ИХ ДЕТЕКТОРАМ.
#
# Зачем отдельный узел: ClickDetectorNode — это компонент объекта, он не
# должен сам слушать общий ввод (иначе десяток детекторов обрабатывали бы
# одно и то же событие). Диспетчер — ОДИН на сцену: строит луч из камеры
# через курсор и находит ближайший детектор.
#
# Также отслеживает КАСАНИЯ (OnTouch / PlayerTouch):
#   touch        — игрок вошёл в область объекта
#   playertouch  — то же, но с аргументом who: "client" | <ник> | "any"
#
# И КАСАНИЯ ТЕЛАМИ (Touched): движущийся объект с PhysicsMove (поезд,
# машина) въехал в блок-зону. Скрипту-владельцу тела приходит
# Touched(target), где target — блок, которого коснулись.

const ClickDetectorNodeScript = preload("res://ClickDetectorNode.gd")

# Слой, на котором живут области детекторов (см. ClickDetectorNode.LAYER_CLICK)
const LAYER_CLICK := 256

# Сигналы для игрового мира и Lua
signal touched(block_id: String)
signal player_touched(block_id: String, who: String)
# Тело въехало в блок: block_id — зона, mover_id — id PhysicsMove.
# Из этого сигнала GameRoot делает Lua-событие Touched(target).
signal body_touched(block_id: String, mover_id: String)

# Камера игрока — через неё строим луч
var camera: Camera3D = null

# Все детекторы сцены: block_id -> ClickDetectorNode
var _detectors: Dictionary = {}

# pair key -> был ли игрок внутри в прошлом кадре (для «вошёл», а не «стоит»)
var _touching: Dictionary = {}
# pair key -> время (мс), когда снова послать PlayerTouch, пока игрок внутри.
# Один раз при входе — мало: скрипт с постоянным уроном должен получать
# событие, пока игрок стоит на опасном блоке (лавa и т.п.).
var _touch_next: Dictionary = {}
const TOUCH_REPEAT_MS := 500

# Касания телами: pair key -> true, пока тело внутри зоны (нужен вход, а не
# повтор каждый кадр). Шаг точек вдоль корпуса и запас габарита — чтобы
# быстрое тело не «проскочило» тонкий блок за один кадр.
var _body_touching: Dictionary = {}
const BODY_SAMPLE_STEP := 0.8
const BODY_TOUCH_MARGIN := 0.35
# Повторное событие для той же пары (тело, зона) — не раньше, чем через
# 2 секунды. Быстрое тело и дискретные точки могут «мигать» на границе
# тонкой зоны; без этого Touched сыпался бы каждый кадр.
const BODY_REARM_MS := 2000
var _body_next: Dictionary = {}


func _ready() -> void:
	set_process_unhandled_input(true)


# Регистрирует детектор. Вызывается при создании ClickDetector-сущности.
func register(block_id: String, detector: Node) -> void:
	_detectors[block_id] = detector


func unregister(block_id: String) -> void:
	_detectors.erase(block_id)


# --- КЛИКИ ---

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton):
		return
	var mb := event as InputEventMouseButton
	if not mb.pressed:
		return
	var kind := ""
	match mb.button_index:
		MOUSE_BUTTON_LEFT:
			kind = "left"
		MOUSE_BUTTON_RIGHT:
			kind = "right"
		MOUSE_BUTTON_MIDDLE:
			kind = "wheel"
		_:
			return
	_dispatch_click(mb.position, kind)


func _raycast(screen_pos: Vector2) -> Dictionary:
	if camera == null or _detectors.is_empty():
		return {}
	var vp := camera.get_viewport()
	if vp == null:
		return {}
	var origin := camera.project_ray_origin(screen_pos)
	var dir := camera.project_ray_normal(screen_pos)
	var q := PhysicsRayQueryParameters3D.new()
	q.from = origin
	q.to = origin + dir * 10000.0
	q.collision_mask = LAYER_CLICK
	q.collide_with_areas = true
	q.collide_with_bodies = false
	return vp.get_world_3d().direct_space_state.intersect_ray(q)

# Детектор под курсором (Area3D -> ClickDetectorNode), null если наведён.
func _detector_at(screen_pos: Vector2):
	var res := _raycast(screen_pos)
	if res.is_empty() or not res.has("collider"):
		return null
	var area = res["collider"]
	var node: Node = area
	while node != null and not (node is ClickDetectorNode):
		node = node.get_parent()
	if node == null:
		return null
	# Проверка дальности
	var hit_pos: Vector3 = res["position"]
	if camera.global_position.distance_to(hit_pos) > node.max_distance:
		return null
	return node

# Курсор-индикатор: «рука» над объектами с активным детектором. Вызывается
# из GameRoot каждый кадр; в редакторе диспетчер не создаётся. Установка
# каждый кадр недорога, а готового getter'а у Input нет.
# Кэш последнего hover-запроса: при неподвижной мыши и камере луч не нужен.
var _last_mouse := Vector2(-99999, -99999)
var _last_hover_xf := Transform3D()
var _hover_valid := false
var _last_hover_hand := false

func update_hover() -> void:
	if camera == null or _detectors.is_empty():
		return
	var vp: Viewport = camera.get_viewport()
	if vp == null:
		return
	var mouse := vp.get_mouse_position()
	var xf := camera.global_transform
	if _hover_valid and mouse.is_equal_approx(_last_mouse) and xf.is_equal_approx(_last_hover_xf):
		return
	_last_mouse = mouse
	_last_hover_xf = xf
	_hover_valid = true
	var det = _detector_at(mouse)
	var show_hand := false
	if det != null and (det.left_enabled or det.right_enabled or det.wheel_enabled):
		show_hand = true
	if show_hand != _last_hover_hand:
		_last_hover_hand = show_hand
		Input.set_default_cursor_shape(
				Input.CURSOR_POINTING_HAND if show_hand else Input.CURSOR_ARROW)


func _dispatch_click(screen_pos: Vector2, kind: String) -> void:
	var det = _detector_at(screen_pos)
	if det == null:
		return
	det.handle_click(kind)


# --- КАСАНИЯ ---
#
# Простейший вариант: сравниваем позиции ИГРОКОВ с габаритами объектов,
# у которых есть ClickDetector. Отдельные Area3D не нужны — блоков с
# детекторами обычно немного, а проверка дешёвая.

# Проверяет касания для списка игроков (локальный + удалённые в сети):
# players: [{"pos": Vector3, "who": String}, ...]. who — "client" для
# локального игрока или ник удалённого. Ключ _touching учитывает и игрока,
# и блок: каждый игрок входит/выходит отдельно.
#
# movers — тела с PhysicsMove: [{"id": String, "samples": [Vector3],
# "skip": {block_id: true}}, ...]. samples — мировые точки вдоль корпуса,
# skip — блоки самого тела (чтобы оно не «касалось» само себя).
func update_touches_all(players: Array, movers: Array = []) -> void:
	if players.is_empty() and movers.is_empty():
		return
	# Касания нужны не только блокам с ClickDetector: скрипт, привязанный к
	# блоку, тоже должен получать PlayerTouch. Такие блоки регистрируются
	# только в _block_nodes (без детектора), поэтому обходим объединение.
	var ids: Dictionary = {}
	for k in _detectors.keys():
		ids[k] = true
	for k in _block_nodes.keys():
		ids[k] = true
	if ids.is_empty():
		return
	for p in players:
		var pos: Vector3 = p.get("pos", Vector3.ZERO)
		var who := str(p.get("who", "client"))
		if who == "":
			who = "client"
		for block_id in ids.keys():
			var node: Node3D = _block_node(block_id)
			if node == null:
				continue
			# Ключ пары без NUL: строка с NUL у Godot 4.7 ругается
			# «Unicode parsing error … Unexpected NUL character» каждый кадр.
			# Длина first-части делает ключ однозначным без разделителя.
			var key: String = _pair_key(who, str(block_id))
			var inside := _is_inside(pos, node)
			var was := bool(_touching.get(key, false))
			if inside and not was:
				_touching[key] = true
				_touch_next[key] = Time.get_ticks_msec() + TOUCH_REPEAT_MS
				touched.emit(block_id)
				player_touched.emit(block_id, who)
				player_touched.emit(block_id, "any")
			elif inside and was:
				# ПОВТОРНО, пока игрок внутри: постоянный урон, зоны и т.п.
				var now_ms := Time.get_ticks_msec()
				if now_ms >= int(_touch_next.get(key, 0)):
					_touch_next[key] = now_ms + TOUCH_REPEAT_MS
					player_touched.emit(block_id, who)
					player_touched.emit(block_id, "any")
			elif not inside and was:
				_touching[key] = false
				_touch_next.erase(key)
	_update_mover_touches(movers, ids)


# Касания движущимися телами (PhysicsMove). Тело описывается набором
# мировых точек вдоль корпуса: так работает и повёрнутый поезд, и состав
# любой длины. Событие — только на ВХОД в зону; выход сбрасывает состояние.
func _update_mover_touches(movers: Array, ids: Dictionary) -> void:
	if movers.is_empty():
		return
	for m in movers:
		if typeof(m) != TYPE_DICTIONARY:
			continue
		var mover_id := str(m.get("id", ""))
		var samples: Array = m.get("samples", [])
		var skip: Dictionary = m.get("skip", {})
		if mover_id == "" or samples.is_empty():
			continue
		for block_id in ids.keys():
			if skip.has(block_id):
				continue
			var node: Node3D = _block_node(block_id)
			if node == null:
				continue
			var inside := false
			for sp in samples:
				var p: Vector3 = sp
				if _point_in_block(p, node, BODY_TOUCH_MARGIN):
					inside = true
					break
			var key: String = _pair_key(mover_id, str(block_id))
			var was := bool(_body_touching.get(key, false))
			if inside and not was:
				_body_touching[key] = true
				var now_ms := Time.get_ticks_msec()
				# Повторное срабатывание для той же пары — не чаще, чем
				# раз в BODY_REARM_MS. Выход из зоны не сбрасывает паузу:
				# иначе дрожание на границе тонкой станции снова сыпало бы
				# Touched каждый кадр.
				if now_ms >= int(_body_next.get(key, 0)):
					_body_next[key] = now_ms + BODY_REARM_MS
					body_touched.emit(str(block_id), mover_id)
			elif not inside and was:
				_body_touching.erase(key)


# Ключ пары (кто, блок) для словарей состояния. Длина первой части
# исключает склейку: "ab"+"c" и "a"+"bc" дают разные ключи.
func _pair_key(a: String, b: String) -> String:
	return str(a.length()) + ":" + a + b


# Точка внутри габарита блока (с запасом margin по каждой оси).
# to_local() уже учитывает масштаб и поворот ноды.
#
# По вертикали запас намеренно большой: зона станции может быть низкой
# платформой на полу, а точка корпуса поезда — на высоте ~1.8 м. Касание
# для наземного транспорта определяется по XZ, высота лишь отсекает
# зоны, висящие далеко над/под путями.
const BODY_VERTICAL_MARGIN := 2.0

func _point_in_block(p: Vector3, node: Node3D, margin: float) -> bool:
	var mi := node as MeshInstance3D
	if mi == null:
		return false
	var half: Vector3 = mi.get_aabb().size * 0.5
	var local := mi.to_local(p)
	return absf(local.x) <= half.x + margin \
			and absf(local.y) <= half.y + margin + BODY_VERTICAL_MARGIN \
			and absf(local.z) <= half.z + margin


# Карта блоков для проверки касаний: block_id -> {"node": Node3D}.
# Задаётся после сборки мира (GameRoot) или старым вызовом update_touches.
func set_block_nodes(blocks: Dictionary) -> void:
	_block_nodes = blocks


# Старое имя (один игрок): локальный игрок = "client".
func update_touches(player_pos: Vector3, blocks: Dictionary) -> void:
	_block_nodes = blocks
	update_touches_all([{"pos": player_pos, "who": "client"}])


var _block_nodes := {}
func _block_node(block_id: String) -> Node3D:
	if _block_nodes.has(block_id):
		var info: Variant = _block_nodes[block_id]
		if info is Dictionary:
			var node: Variant = info.get("node", null)
			return node as Node3D
	return null


# Игрок внутри габаритов блока. Игрок — не точка: position у Player — это
# центр торса, а не ступни/макушка. Раньше для низкого блока (лава 1×1×1)
# центр торса оказывался ВЫШЕ AABB, и касание никогда не срабатывало.
# Теперь учитываем радиус тела и его высоту.
const PLAYER_RADIUS := 0.35
const PLAYER_HALF_HEIGHT := 0.9

func _is_inside(p: Vector3, node: Node3D) -> bool:
	var mi := node as MeshInstance3D
	if mi == null:
		return false
	# to_local() УЖЕ учитывает масштаб и поворот ноды. Если ещё раз умножать
	# полуразмер на mi.scale, у сжатого блока зона касания становится
	# крошечной, а у растянутого — раздутой, из-за чего касание срабатывало
	# только с одной стороны. Полуразмер берём в ЛОКАЛЬНЫХ координатах меша.
	var half: Vector3 = mi.get_aabb().size * 0.5
	# Игрок — не точка: проверяем несколько точек по высоте тела (ступни,
	# пояс, грудь, голова). Так низкий блок (лава 1×1) ловится, даже если
	# центр торса выше его AABB.
	var samples := [
		Vector3(0.0, -PLAYER_HALF_HEIGHT, 0.0),
		Vector3(0.0, -PLAYER_HALF_HEIGHT * 0.5, 0.0),
		Vector3.ZERO,
		Vector3(0.0, PLAYER_HALF_HEIGHT * 0.5, 0.0),
		Vector3(0.0, PLAYER_HALF_HEIGHT, 0.0),
		# По бокам — чтобы касание не зависело от того, с какой стороны
		# игрок подошёл к повёрнутому/масштабированному блоку.
		Vector3(PLAYER_RADIUS, 0.0, 0.0),
		Vector3(-PLAYER_RADIUS, 0.0, 0.0),
		Vector3(0.0, 0.0, PLAYER_RADIUS),
		Vector3(0.0, 0.0, -PLAYER_RADIUS),
	]
	for offset_v in samples:
		var offset: Vector3 = offset_v
		var local := mi.to_local(p + offset)
		if absf(local.x) <= half.x + PLAYER_RADIUS \
				and absf(local.y) <= half.y + PLAYER_HALF_HEIGHT \
				and absf(local.z) <= half.z + PLAYER_RADIUS:
			return true
	return false
