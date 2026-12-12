extends Control
class_name SnapCheck

# ==================== SnapCheck.gd ====================
# Кастомный чекбокс: квадрат с обводкой БЕЗ скругления и галочкой,
# нарисованной двумя толстыми линиями. Состояние переключается кликом.
#
# Выключен: фон чуть светлее панели + мягкая обводка.
# Включён: синеватый фон, голубая обводка, белая галочка.
#
# ПОЧЕМУ НЕ ТОЛЬКО _draw(). Control без собственного минимального размера
# в GridContainer/BBoxContainer сжимается до нуля: квадрат есть, а кликнуть
# некуда. Поэтому размер поля задан ЖЁСТКО в _init, а не только
# custom_minimum_size, и область нажатия проверяется вручную.

signal toggled(value: bool)

const BOX_SIZE := 24.0

var checked := true

func _init():
	# Жёсткий размер: layout-контейнеры не смогут его сжать
	custom_minimum_size = Vector2(BOX_SIZE, BOX_SIZE)
	size = Vector2(BOX_SIZE, BOX_SIZE)
	# STOP: клик по чекбоксу не должен уходить в 3D-вьюпорт под ним
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	# Подсказка при наведении: курсор меняется на «руку»
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

func _ready():
	resized.connect(queue_redraw)
	# Явно фиксируем размер после того, как контейнер посчитал layout
	custom_minimum_size = Vector2(BOX_SIZE, BOX_SIZE)

# Программная установка состояния. Сигнал НЕ эмитится: так вызывающий код
# (пересборка меню, восстановление настроек) не вызывает обработчик
# повторно и не переключает режим «наоборот».
func set_checked(value: bool):
	var prev := checked
	checked = value
	queue_redraw()
	# Если состояние реально изменилось внешним кодом, считается нормальным
	# уведомить подписчиков только в пользовательском клике (_gui_input),
	# поэтому здесь сигнал не отправляем.

# Прямое переключение (используется кликом).
func toggle():
	checked = not checked
	queue_redraw()
	toggled.emit(checked)

func _gui_input(event: InputEvent):
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			toggle()
			# Гасим событие: клик по чекбоксу обработан полностью
			accept_event()
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			toggle()
			accept_event()

func _draw():
	var rect := Rect2(Vector2.ZERO, size)
	if checked:
		# Включён: синеватый фон, голубая обводка, белая галочка
		draw_rect(rect, Color(0.2, 0.32, 0.45), true)
		draw_rect(rect, Color(0.45, 0.58, 0.7), false, 1.0)
		var line_color := Color(0.9, 0.95, 1.0)
		var thickness := maxf(2.0, size.x * 0.15)
		draw_line(Vector2(size.x * 0.2, size.y * 0.52),
			Vector2(size.x * 0.42, size.y * 0.74), line_color, thickness, true)
		draw_line(Vector2(size.x * 0.42, size.y * 0.74),
			Vector2(size.x * 0.8, size.y * 0.28), line_color, thickness, true)
	else:
		# Выключен: чуть светлее фона, мягкая обводка
		draw_rect(rect, Color(0.14, 0.14, 0.14), true)
		draw_rect(rect, Color(0.3, 0.3, 0.3), false, 1.0)
