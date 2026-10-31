extends Control

func set_rect(rect: Rect2):
    _rect = rect
    queue_redraw()
class_name MarqueeRect

# ==================== MarqueeRect.gd ====================
# Прямоугольная рамка выделения в 3D-вьюпорте (drag-select).
# Рисует полупрозрачный прямоугольник в ЛОКАЛЬНЫХ координатах контрола
# (контрол растянут на всю панель вьюпорта/окна). Скрыта по умолчанию.

var active := false
var _rect := Rect2()

func _init():
	mouse_filter = Control.MOUSE_FILTER_IGNORE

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