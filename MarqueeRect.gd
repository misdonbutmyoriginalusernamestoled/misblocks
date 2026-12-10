extends Control
class_name MarqueeRect

# ==================== MarqueeRect.gd ====================
# Прямоугольная рамка выделения в 3D-вьюпорте (drag-select).
# Рисует полупрозрачный прямоугольник в ЛОКАЛЬНЫХ координатах контрола
# (контрол растянут на всю панель вьюпорта/окна). Скрыта по умолчанию.

var active := false
var _rect := Rect2()

func _init():
	mouse_filter = Control.MOUSE_FILTER_IGNORE

# Рамка по двум углам: так её и вызывает EditorViewportInteraction
# (set_rect(старт, текущая)). Раньше функция принимала один Rect2, и drag-select
# падал с «Invalid call to function 'set_rect' … Expected 1 argument(s)».
func set_rect(a: Vector2, b: Vector2) -> void:
	_rect = Rect2(
		Vector2(minf(a.x, b.x), minf(a.y, b.y)),
		Vector2(absf(b.x - a.x), absf(b.y - a.y))
	)
	active = true
	queue_redraw()

# Вариант с готовым прямоугольником — для кода, который считает его сам.
func set_rect2d(rect: Rect2) -> void:
	_rect = rect
	active = true
	queue_redraw()

# Показать рамку (rect — в локальных координатах контрола)
func show_marquee(r: Rect2):
	_rect = r
	active = true
	queue_redraw()

func hide_marquee():
	active = false
	queue_redraw()

func _draw():
	if not active:
		return
	draw_rect(_rect, Color(0.32, 0.58, 0.95, 0.16), true)
	draw_rect(_rect, Color(0.45, 0.72, 1.0, 0.95), false, 1.0)
