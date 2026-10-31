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

const ClickDetectorNodeScript = preload("res://ClickDetectorNode.gd")

# Слой, на котором живут области детекторов (см. ClickDetectorNode.LAYER_CLICK)
const LAYER_CLICK := 256

# Сигналы для игрового мира и Lua
signal touched(block_id: String)
signal player_touched(block_id: String, who: String)

# Камера игрока — через неё строим луч
var camera: Camera3D = null

# Все детекторы сцены: block_id -> ClickDetectorNode
var _detectors: Dictionary = {}

# pair key -> был ли игрок внутри в прошлом кадре (для «вошёл», а не «стоит»)
var _touching: Dictionary = {}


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
func update_hover() -> void:
	var det = null
	if camera != null and not _detectors.is_empty():
		var vp: Viewport = camera.get_viewport()
		if vp != null:
			det = _detector_at(vp.get_mouse_position())
	var show_hand := false
	if det != null and (det.left_enabled or det.right_enabled or det.wheel_enabled):
		show_hand = true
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
func update_touches_all(players: Array) -> void:
	if players.is_empty() or _detectors.is_empty():
		return
	for p in players:
		var pos: Vector3 = p.get("pos", Vector3.ZERO)
		var who := str(p.get("who", "client"))
		if who == "":
			who = "client"
		for block_id in _detectors.keys():
			var det = _detectors[block_id]
			if det == null or not is_instance_valid(det):
				continue
			var node: Node3D = _block_node(block_id)
			if node == null:
				continue
			# Разделитель — NUL (char 0): коллизий между никами и id нет.
			# Явный тип String: char(0) ломает вывод типа у компилятора.
			var key: String = who + String.chr(0) + block_id
			var inside := _is_inside(pos, node)
			var was := bool(_touching.get(key, false))
			if inside and not was:
				_touching[key] = true
				touched.emit(block_id)
				player_touched.emit(block_id, who)
				player_touched.emit(block_id, "any")
			elif not inside and was:
				_touching[key] = false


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


# Игрок внутри габаритов блока (с небольшим запасом).
func _is_inside(p: Vector3, node: Node3D) -> bool:
	var mi := node as MeshInstance3D
	if mi == null:
		return false
	var half: Vector3 = mi.get_aabb().size * mi.scale * 0.5
	var local := mi.to_local(p)
	# Запас 0.15 м: игрок должен «касаться» объекта, а не точно войти внутрь.
	return absf(local.x) <= half.x + 0.15 \
		and absf(local.y) <= half.y + 0.15 \
		and absf(local.z) <= half.z + 0.15
