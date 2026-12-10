extends CanvasLayer

# ==================== MobileControls.gd ====================
# Touch HUD for the Android/iOS client: virtual joystick, look area and
# jump/down/menu buttons. It only appears on mobile (or with --touch-controls)
# and talks to the local Player through set_touch_* / add_touch_look.
#
# The desktop keyboard/mouse path is untouched: Player keeps reading raw keys
# and only falls back to touch values when they are non-zero.

const JOYSTICK_SIZE := 200.0
const JOYSTICK_MARGIN := 18.0
const KNOB_SIZE := 86.0
const LOOK_DEAD_ZONE := 0.40   # look area starts at 40% of the screen width
const LOOK_BOTTOM_GAP := 240.0 # keep the bottom-right buttons free

var enabled := false
var root: Control
var joystick: Panel
var knob: Panel
var look_area: Control

var jump_button: Button
var down_button: Button
var menu_button: Button

var player: Node = null
var hud: Node = null

var _joy_touch := -1
var _joy_value := Vector2.ZERO
var _knob_target := Vector2.ZERO
var _look_touch := -1
var _look_touch2 := -1
var _look_pos := Vector2.ZERO
var _look_pos2 := Vector2.ZERO
var _pinch_dist := 0.0
var _pinching := false
var _locked_player: Node = null

func _ready() -> void:
	var web_touch := false
	if OS.has_feature("web"):
		web_touch = bool(JavaScriptBridge.eval(
				"('ontouchstart' in window) || navigator.maxTouchPoints > 0", true))
	enabled = OS.has_feature("mobile") or OS.has_feature("android") \
			or OS.has_feature("ios") or web_touch or "--touch-controls" in OS.get_cmdline_args()
	layer = 100
	if not enabled:
		set_process(false)
		return
	_build_ui()
	get_viewport().size_changed.connect(_layout)
	_layout()
	set_process_input(true)
	set_process(true)

func _build_ui() -> void:
	root = Control.new()
	root.name = "MobileHud"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	# Large invisible area on the right side: swiping here rotates the camera.
	look_area = Control.new()
	look_area.name = "LookArea"
	look_area.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(look_area)

	joystick = Panel.new()
	joystick.name = "Joystick"
	joystick.mouse_filter = Control.MOUSE_FILTER_IGNORE
	joystick.add_theme_stylebox_override("panel", _circle_style(Color(1, 1, 1, 0.10), Color(1, 1, 1, 0.30), 2))
	joystick.visible = false
	root.add_child(joystick)

	knob = Panel.new()
	knob.name = "Knob"
	knob.mouse_filter = Control.MOUSE_FILTER_IGNORE
	knob.add_theme_stylebox_override("panel", _circle_style(Color(1, 1, 1, 0.38), Color(1, 1, 1, 0.65), 2))
	joystick.add_child(knob)

	jump_button = _make_button("Jump", 84)
	jump_button.button_down.connect(func(): _set_jump(true))
	jump_button.button_up.connect(func(): _set_jump(false))
	root.add_child(jump_button)

	down_button = _make_button("Down", 64)
	down_button.button_down.connect(func(): _set_down(true))
	down_button.button_up.connect(func(): _set_down(false))
	root.add_child(down_button)

	menu_button = _make_button("Menu", 64)
	menu_button.custom_minimum_size = Vector2(64, 38)
	menu_button.pressed.connect(_open_menu)
	root.add_child(menu_button)

func _make_button(text: String, size: float) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(size, size)
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size", 15)
	button.add_theme_color_override("font_color", Color(1, 1, 1, 0.92))
	button.add_theme_color_override("font_hover_color", Color(1, 1, 1, 1))
	var normal := _circle_style(Color(0.08, 0.10, 0.14, 0.62), Color(1, 1, 1, 0.35), 2)
	normal.set_corner_radius_all(int(size * 0.5))
	button.add_theme_stylebox_override("normal", normal)
	var pressed := _circle_style(Color(0.10, 0.30, 0.55, 0.80), Color(1, 1, 1, 0.6), 2)
	pressed.set_corner_radius_all(int(size * 0.5))
	button.add_theme_stylebox_override("pressed", pressed)
	button.add_theme_stylebox_override("hover", normal)
	return button

func _circle_style(bg: Color, border: Color, width: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(width)
	style.set_corner_radius_all(999)
	return style

func _layout() -> void:
	if not enabled or root == null:
		return
	var size := get_viewport().get_visible_rect().size
	root.size = size

	joystick.size = Vector2(JOYSTICK_SIZE, JOYSTICK_SIZE)
	joystick.position = Vector2(JOYSTICK_MARGIN, size.y - JOYSTICK_SIZE - JOYSTICK_MARGIN)
	knob.size = Vector2(KNOB_SIZE, KNOB_SIZE)
	_set_joystick(Vector2.ZERO)

	look_area.position = Vector2(size.x * LOOK_DEAD_ZONE, 0)
	look_area.size = Vector2(size.x * (1.0 - LOOK_DEAD_ZONE), maxf(1.0, size.y - LOOK_BOTTOM_GAP))

	var margin := JOYSTICK_MARGIN
	jump_button.size = Vector2(84, 84)
	jump_button.position = Vector2(size.x - 84 - margin, size.y - 84 - margin)
	down_button.size = Vector2(64, 64)
	down_button.position = Vector2(size.x - 64 - margin, size.y - 84 - margin - 64 - 12)
	menu_button.size = Vector2(64, 38)
	menu_button.position = Vector2(margin, size.y - JOYSTICK_SIZE - margin - 50)

func _input(event: InputEvent) -> void:
	if not enabled or root == null or not root.visible or player == null:
		return

	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		var pos: Vector2 = touch.position
		if touch.pressed:
			var on_menu := menu_button != null and menu_button.get_global_rect().has_point(pos)
			var left_zone := pos.x < look_area.position.x and pos.y > 70.0
			if _joy_touch == -1 and not on_menu and left_zone:
				_joy_touch = touch.index
				_place_joystick(pos)
				_update_joystick_from_screen(pos)
				get_viewport().set_input_as_handled()
			elif look_area.get_global_rect().has_point(pos):
				if _look_touch == -1:
					_look_touch = touch.index
					_look_pos = pos
					get_viewport().set_input_as_handled()
				elif _look_touch2 == -1:
					_look_touch2 = touch.index
					_look_pos2 = pos
					_pinch_dist = _look_pos.distance_to(_look_pos2)
					_pinching = true
					get_viewport().set_input_as_handled()
		else:
			if touch.index == _joy_touch:
				_joy_touch = -1
				_set_joystick(Vector2.ZERO)
				joystick.visible = false
				get_viewport().set_input_as_handled()
			elif touch.index == _look_touch:
				if _look_touch2 != -1:
					_look_touch = _look_touch2
					_look_pos = _look_pos2
					_look_touch2 = -1
				else:
					_look_touch = -1
				_pinching = false
				get_viewport().set_input_as_handled()
			elif touch.index == _look_touch2:
				_look_touch2 = -1
				_pinching = false
				get_viewport().set_input_as_handled()
		return

	if event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _joy_touch:
			_update_joystick_from_screen(drag.position)
			get_viewport().set_input_as_handled()
		elif drag.index == _look_touch:
			_look_pos = drag.position
			if _look_touch2 != -1:
				var dist := _look_pos.distance_to(_look_pos2)
				if _pinch_dist > 0.0 and player != null and player.has_method("zoom_by"):
					player.zoom_by((_pinch_dist - dist) * 0.012)
				_pinch_dist = dist
				_pinching = true
			elif not _pinching and player != null and player.has_method("add_touch_look"):
				player.add_touch_look(drag.relative * 1.15)
			get_viewport().set_input_as_handled()
		elif drag.index == _look_touch2:
			_look_pos2 = drag.position
			var dist := _look_pos.distance_to(_look_pos2)
			if _pinch_dist > 0.0 and player != null and player.has_method("zoom_by"):
				player.zoom_by((_pinch_dist - dist) * 0.012)
			_pinch_dist = dist
			_pinching = true
			get_viewport().set_input_as_handled()

func _place_joystick(screen_pos: Vector2) -> void:
	var size := get_viewport().get_visible_rect().size
	var half := joystick.size * 0.5
	joystick.position = Vector2(
		clampf(screen_pos.x - half.x, 8.0, maxf(8.0, size.x - joystick.size.x - 8.0)),
		clampf(screen_pos.y - half.y, 8.0, maxf(8.0, size.y - joystick.size.y - 8.0))
	)
	joystick.visible = true
	_knob_target = joystick.size * 0.5 - knob.size * 0.5
	knob.position = _knob_target

func _update_joystick_from_screen(screen_pos: Vector2) -> void:
	var center := joystick.get_global_rect().get_center()
	var radius := JOYSTICK_SIZE * 0.5
	var offset := (screen_pos - center).limit_length(radius)
	var value := offset / radius
	# Player expects forward as negative Y.
	_set_joystick(value)

func _set_joystick(value: Vector2) -> void:
	_joy_value = value.limit_length(1.0)
	if knob != null:
		var center := joystick.size * 0.5
		_knob_target = center - knob.size * 0.5 + _joy_value * (JOYSTICK_SIZE * 0.5 - KNOB_SIZE * 0.5)
		if not joystick.visible:
			knob.position = _knob_target
	if player != null and player.has_method("set_touch_move"):
		player.set_touch_move(_joy_value)
		player.set_touch_sprint(_joy_value.length() > 0.92)

func _set_jump(pressed: bool) -> void:
	if player != null and player.has_method("set_touch_jump"):
		player.set_touch_jump(pressed)

func _set_down(pressed: bool) -> void:
	if player != null and player.has_method("set_touch_down"):
		player.set_touch_down(pressed)

func _open_menu() -> void:
	if hud != null and hud.has_method("toggle_menu"):
		hud.toggle_menu(true)

func _process(_delta: float) -> void:
	if knob != null and joystick != null and joystick.visible:
		knob.position = knob.position.lerp(_knob_target, clampf(_delta * 18.0, 0.0, 1.0))
	var scene := get_tree().current_scene
	var next_player: Node = null
	if scene != null:
		next_player = scene.get("player")
		if next_player == null:
			next_player = scene.find_child("Player", true, false)
		hud = scene.get_node_or_null("HUD")

	if next_player != player:
		player = next_player
		_locked_player = null
		_reset_touch()
		root.visible = player != null
	if player == null:
		return
	if player != _locked_player and player.has_method("set_lock_mode"):
		# Mobile: camera stays behind the character like in a third-person game.
		player.set_lock_mode(true)
		_locked_player = player

	if hud != null and hud.has_method("is_menu_open"):
		var menu_open := bool(hud.is_menu_open())
		root.visible = not menu_open
		if menu_open:
			_reset_touch()

func _reset_touch() -> void:
	_joy_touch = -1
	_look_touch = -1
	_look_touch2 = -1
	_pinch_dist = 0.0
	_pinching = false
	_set_joystick(Vector2.ZERO)
	if joystick != null:
		joystick.visible = false
	if player != null:
		if player.has_method("set_touch_jump"):
			player.set_touch_jump(false)
		if player.has_method("set_touch_down"):
			player.set_touch_down(false)
		if player.has_method("set_touch_sprint"):
			player.set_touch_sprint(false)
