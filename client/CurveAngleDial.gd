extends Control

# Круговой регулятор угла для Curve Maker. Рисует дугу и позволяет тянуть
# её мышью; значение остаётся в диапазоне 1..180 градусов.

signal angle_changed(value: float)

const ACCENT := Color(0.16, 0.55, 0.90)
const TRACK := Color(0.22, 0.22, 0.25)

var angle := 15.0:
	set(value):
		angle = clampf(float(value), 0.0, 180.0)
		queue_redraw()

var _dragging := false

func _ready() -> void:
	custom_minimum_size = Vector2(104, 104)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
		if _dragging:
			_set_from_position(event.position)
		accept_event()
		return
	if event is InputEventMouseMotion and _dragging:
		_set_from_position(event.position)
		accept_event()

func _set_from_position(pos: Vector2) -> void:
	var center := size * 0.5
	var dir := pos - center
	if dir.length_squared() < 1.0:
		return
	var deg := rad_to_deg(atan2(dir.x, -dir.y))
	angle = clampf(deg, 0.0, 180.0)
	angle_changed.emit(angle)

func _draw() -> void:
	var center := size * 0.5
	var radius := minf(size.x, size.y) * 0.40
	var start := deg_to_rad(-90.0)
	var end := start + deg_to_rad(angle)
	draw_arc(center, radius, start, start + deg_to_rad(180.0), 48, TRACK, 6.0, true)
	draw_arc(center, radius, start, end, 48, ACCENT, 6.0, true)
	# Маленькая точка на конце дуги — видно, где сейчас угол.
	var tip := center + Vector2(cos(end), sin(end)) * radius
	draw_circle(tip, 3.5, ACCENT)
