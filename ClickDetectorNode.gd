extends Node3D
class_name ClickDetectorNode

# ==================== ClickDetectorNode.gd ====================
# ДЕТЕКТОР КЛИКОВ по объекту (ClickDetector в Roblox).
#
# Даёт скриптам три события:
#   click       — левый клик по объекту
#   rightclick  — правый клик
#   wheelclick  — клик средней кнопкой (колесом)
#
# КАК РАБОТАЕТ. Узел ставит на родительский блок Area3D с формой блока и
# слушает нажатия мыши. При попадании луча в область зовёт сигнал.
#
# ПОЧЕМУ Area3D, А НЕ ПЕРЕХВАТ _input. Блок уже имеет StaticBody3D на
# слое 1 (его использует редактор и камера). Перехват кликов сломал бы
# выделение в редакторе. Area3D на отдельном слое ловит только клики по
# самому объекту и не мешает ничему остальному.

const LAYER_CLICK := 256   # отдельный слой для детекторов кликов

# Сигналы для MisLua и GDScript
signal clicked()
signal right_clicked()
signal wheel_clicked()

# Настройки из сущности
var left_enabled := true
var right_enabled := true
var wheel_enabled := false
var max_distance := 50.0

# id ролительского блока — для передачи в скрипт как «кто кликнул»
var parent_block_id := ""

var _area: Area3D = null
# Кэш потока, чтобы не грузить файл каждый раз
var _ready_done := false


func _ready() -> void:
	if _area == null:
		_area = Area3D.new()
		_area.name = "ClickArea"
		_area.collision_layer = LAYER_CLICK
		_area.collision_mask = 0
		_area.input_ray_pickable = true
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3.ONE
		shape.shape = box
		_area.add_child(shape)
		add_child(_area)
	_ready_done = true


# Применяет настройки из словаря сущности.
func apply(entity: Dictionary) -> void:
	if not _ready_done:
		_ready()
	left_enabled = bool(entity.get("LeftClick", true))
	right_enabled = bool(entity.get("RightClick", true))
	wheel_enabled = bool(entity.get("WheelClick", false))
	max_distance = float(entity.get("MaxDistance", 50.0))
	# Форма области подгоняется под родительский блок — иначе клик
	# засчитывался бы строго в центре объекта.
	if _area != null:
		for ch in _area.get_children():
			if ch is CollisionShape3D:
				var b := BoxShape3D.new()
				b.size = Vector3.ONE
				(ch as CollisionShape3D).shape = b


# Размер области клика. По умолчанию единичная коробка (apply() сбрасывает
# на Vector3.ONE). Для детектора, прикреплённого к МОДЕЛИ, размер должен
# покрывать все её блоки — иначе клики по дальним блокам терялись бы.
func set_click_shape_size(size: Vector3) -> void:
	if _area == null:
		return
	for ch in _area.get_children():
		if ch is CollisionShape3D:
			var b := BoxShape3D.new()
			b.size = size.abs()
			(ch as CollisionShape3D).shape = b
			(ch as CollisionShape3D).position = Vector3.ZERO


# Режим редактора: область «спит», чтобы не перехватывать клики выделения
# и не влиять на физическую сцену. В игровом режиме (по умолчанию) активна.
func set_editor_mode(v: bool) -> void:
	if _area != null:
		_area.input_ray_pickable = not v
		_area.monitoring = not v
		_area.monitorable = not v


# Вызывается из ClickDispatcher при попадании клика в область.
# kind: "left" | "right" | "wheel"
func handle_click(kind: String) -> void:
	match kind:
		"left":
			if left_enabled:
				clicked.emit()
		"right":
			if right_enabled:
				right_clicked.emit()
		"wheel":
			if wheel_enabled:
				wheel_clicked.emit()
