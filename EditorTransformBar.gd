# EditorTransformBar.gd
# Инструменты трансформации (Select, Move, Resize, Rotate), Grid Snap, Rotation Snap, Light Gizmo.
class_name EditorTransformBar
extends RefCounted

const Units = preload("res://Units.gd")

var builder: Node = null

# Light gizmo nodes
var _light_gizmo_root: Node3D = null
var _light_gizmo_line: MeshInstance3D = null
var _light_gizmo_mat: StandardMaterial3D = null
var _light_gizmo_label: Label3D = null
var _light_gizmo_id: String = ""

func _init(p_builder: Node = null) -> void:
	builder = p_builder

func _ensure_connector():
	if builder != null and builder.has_method("_ensure_connector"):
		return builder._ensure_connector()
	return null

func _get_game_main():
	if builder != null and builder.has_method("_get_game_main"):
		return builder._get_game_main()
	return null

# ==================== РЕЖИМЫ ТРАНСФОРМАЦИИ ====================

func on_move_toggle() -> void:
	if builder == null:
		return
	var move_btn = builder.get_meta("move_btn")
	var is_pressed = move_btn.button_pressed
	print("🔄 Move tool toggled: ", is_pressed)
	
	if is_pressed:
		var select_btn = builder.get_meta("select_btn")
		select_btn.button_pressed = false
		var resize_btn = builder.get_meta("resize_btn")
		resize_btn.button_pressed = false
		var rotate_btn = builder.get_meta("rotate_btn")
		rotate_btn.button_pressed = false
		
		if builder.connector_ref and builder.connector_ref.has_method("activate_only_tool"):
			builder.connector_ref.activate_only_tool("move")
	else:
		if builder.connector_ref and builder.connector_ref.has_method("set_move_active"):
			builder.connector_ref.set_move_active(false)

func on_resize_toggle() -> void:
	if builder == null:
		return
	var resize_btn = builder.get_meta("resize_btn")
	var is_pressed = resize_btn.button_pressed
	print("📐 Resize tool toggled: ", is_pressed)
	
	if is_pressed:
		var select_btn = builder.get_meta("select_btn")
		select_btn.button_pressed = false
		var move_btn = builder.get_meta("move_btn")
		move_btn.button_pressed = false
		var rotate_btn = builder.get_meta("rotate_btn")
		rotate_btn.button_pressed = false
		
		if builder.connector_ref and builder.connector_ref.has_method("activate_only_tool"):
			builder.connector_ref.activate_only_tool("resize")
	else:
		if builder.connector_ref and builder.connector_ref.has_method("set_resize_active"):
			builder.connector_ref.set_resize_active(false)

func on_rotate_toggle() -> void:
	if builder == null:
		return
	var rotate_btn = builder.get_meta("rotate_btn")
	var is_pressed = rotate_btn.button_pressed
	print("🔄 Rotate tool toggled: ", is_pressed)
	
	if is_pressed:
		var select_btn = builder.get_meta("select_btn")
		select_btn.button_pressed = false
		var move_btn = builder.get_meta("move_btn")
		move_btn.button_pressed = false
		var resize_btn = builder.get_meta("resize_btn")
		resize_btn.button_pressed = false
		
		if builder.connector_ref and builder.connector_ref.has_method("activate_only_tool"):
			builder.connector_ref.activate_only_tool("rotate")
	else:
		if builder.connector_ref and builder.connector_ref.has_method("set_rotate_active"):
			builder.connector_ref.set_rotate_active(false)

func on_select_toggle() -> void:
	if builder == null:
		return
	var select_btn = builder.get_meta("select_btn")
	var is_pressed = select_btn.button_pressed
	print("🖱️ Select mode toggled: ", is_pressed)
	if is_pressed:
		var move_btn = builder.get_meta("move_btn")
		move_btn.button_pressed = false
		var resize_btn = builder.get_meta("resize_btn")
		resize_btn.button_pressed = false
		var rotate_btn = builder.get_meta("rotate_btn")
		rotate_btn.button_pressed = false
		if builder.connector_ref and builder.connector_ref.has_method("activate_only_tool"):
			builder.connector_ref.activate_only_tool("select")

func is_tool_active() -> bool:
	if builder == null or builder.connector_ref == null:
		return false
	var conn = builder.connector_ref
	if conn.has_method("get_move_tool"):
		var move_tool = conn.get_move_tool()
		if move_tool and move_tool.move_active:
			return true
	if conn.has_method("get_resize_tool"):
		var resize_tool = conn.get_resize_tool()
		if resize_tool and resize_tool.resize_active:
			return true
	if conn.has_method("get_rotate_tool"):
		var rotate_tool = conn.get_rotate_tool()
		if rotate_tool and rotate_tool.rotate_active:
			return true
	return false

# ==================== GRID & ROTATION SNAP ====================

func on_grid_snap_toggled(value: bool) -> void:
	if builder != null:
		builder.grid_snap_enabled = value
	apply_grid_snap_to_connector()

func on_snap_value_gui_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	var kc = event.keycode
	var is_digit = (kc >= KEY_0 and kc <= KEY_9) or (kc >= KEY_KP_0 and kc <= KEY_KP_9)
	var is_decimal = kc == KEY_PERIOD or kc == KEY_KP_PERIOD or kc == KEY_COMMA
	var is_nav = kc in [KEY_BACKSPACE, KEY_DELETE, KEY_LEFT, KEY_RIGHT, KEY_HOME, KEY_END, KEY_TAB, KEY_ESCAPE]
	var is_confirm = kc == KEY_ENTER or kc == KEY_KP_ENTER
	var is_shortcut = event.ctrl_pressed and (kc in [KEY_C, KEY_V, KEY_X, KEY_A])
	if is_digit or is_decimal or is_nav or is_confirm or is_shortcut:
		return
	if builder != null:
		builder.accept_event()

func on_grid_snap_value_changed(new_text: String) -> void:
	if builder == null or not builder.grid_snap_enabled:
		return
	var value = parse_snap_value(new_text)
	var conn = _ensure_connector()
	if conn and conn.has_method("set_grid_snap_meters"):
		conn.set_grid_snap_meters(true, Units.to_meters(value))

func on_snap_field_submitted(_text: String, field) -> void:
	if field is Control:
		(field as Control).release_focus()

func get_snap_text() -> String:
	if builder == null:
		return "50"
	var value = builder.get_meta("snap_value", null)
	if value != null and value is LineEdit:
		return value.text
	return "50"

func parse_snap_value(text: String) -> float:
	var f = text.replace(",", ".").to_float()
	if f <= 0.0 or is_nan(f) or is_inf(f):
		return 50.0
	return f

func refresh_snap_field_for_units() -> void:
	if builder == null:
		return
	var le = builder.get_meta("snap_value", null)
	if le != null and le is LineEdit:
		var meters: float = Units.to_meters(le.text.replace(",", ".").to_float())
		le.text = "%.2f" % Units.from_meters(meters)
	var unit_lbl = builder.get_meta("snap_unit_label", null)
	if unit_lbl != null and unit_lbl is Label:
		unit_lbl.text = Units.suffix()

func apply_grid_snap_to_connector() -> void:
	var conn = _ensure_connector()
	if conn == null or builder == null:
		return
	var value := parse_snap_value(get_snap_text())
	if conn.has_method("set_grid_snap_meters"):
		conn.set_grid_snap_meters(builder.grid_snap_enabled, Units.to_meters(value))
	elif conn.has_method("set_grid_snap"):
		conn.set_grid_snap(builder.grid_snap_enabled, Units.to_meters(value) * 100.0)
	if conn.has_method("set_rotate_snap"):
		conn.set_rotate_snap(get_rot_snap_deg(), builder.rot_snap_enabled)

func on_rot_snap_toggled(enabled: bool) -> void:
	if builder != null:
		builder.rot_snap_enabled = enabled
	apply_grid_snap_to_connector()
	print("📐 Rotate snap toggle: ", enabled)

func get_rot_snap_deg() -> float:
	if builder == null or builder.rot_snap_value == null or not is_instance_valid(builder.rot_snap_value):
		return 15.0
	var f: float = str(builder.rot_snap_value.text).replace(",", ".").to_float()
	if f <= 0.0 or is_nan(f) or is_inf(f):
		return 15.0
	return f

func on_rot_snap_gui_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed:
		return
	var k: int = key.keycode
	var digits := [KEY_0, KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9]
	var allowed := [KEY_BACKSPACE, KEY_DELETE, KEY_LEFT, KEY_RIGHT, KEY_HOME, KEY_END, KEY_TAB, KEY_ENTER, KEY_KP_ENTER]
	if not (k in digits or k in allowed):
		if builder != null:
			builder.get_viewport().set_input_as_handled()

func on_rot_snap_changed(text: String) -> void:
	var v := text.to_float()
	if v <= 0.0:
		return
	var conn = _ensure_connector()
	if conn and conn.has_method("set_rotate_snap"):
		conn.set_rotate_snap(v)

func on_model_select_toggle(value: bool) -> void:
	if builder != null:
		builder.select_whole_model = value
	apply_select_mode_to_connector()
	print("🎯 Selection mode: ", "whole model" if (builder != null and builder.select_whole_model) else "single part")

func apply_select_mode_to_connector() -> void:
	var conn = _ensure_connector()
	if conn and conn.has_method("set_select_mode") and builder != null:
		conn.set_select_mode(builder.select_whole_model)

# ==================== LIGHT GIZMO ====================

func show_light_gizmo(entity_id: String, data: Dictionary) -> void:
	hide_light_gizmo()
	if builder == null or builder.viewport_ref == null:
		return
	_light_gizmo_root = Node3D.new()
	_light_gizmo_root.name = "LightGizmo_" + entity_id
	builder.viewport_ref.add_child(_light_gizmo_root)
	_light_gizmo_mat = StandardMaterial3D.new()
	_light_gizmo_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_light_gizmo_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_light_gizmo_mat.no_depth_test = true
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.04
	cyl.bottom_radius = 0.04
	cyl.height = 1.0
	cyl.material = _light_gizmo_mat
	_light_gizmo_line = MeshInstance3D.new()
	_light_gizmo_line.mesh = cyl
	_light_gizmo_root.add_child(_light_gizmo_line)
	_light_gizmo_label = Label3D.new()
	_light_gizmo_label.font_size = 64
	_light_gizmo_label.pixel_size = 0.01
	_light_gizmo_label.no_depth_test = true
	_light_gizmo_label.outline_size = 8
	_light_gizmo_root.add_child(_light_gizmo_label)
	_light_gizmo_id = entity_id
	update_light_gizmo(entity_id, data)

func update_light_gizmo(entity_id: String, data: Dictionary) -> void:
	if _light_gizmo_root == null or not is_instance_valid(_light_gizmo_root):
		return
	var gm = _get_game_main()
	var anchor := Vector3(0, 3, 0)
	if gm and gm.has_method("get_light_anchor"):
		anchor = gm.get_light_anchor(entity_id)
	_light_gizmo_root.position = anchor
	var range := maxf(float(data.get("Range", 10.0)), 0.01)
	var col := Color(str(data.get("Color", "#FFFFFF")))
	var dir := Vector3.DOWN
	if str(data.get("LightType", "Point")) == "Spot" and gm and gm.has_method("get_light_facing_dir"):
		dir = gm.get_light_facing_dir(entity_id)
	dir = dir.normalized()
	var y := dir
	var ref := Vector3.UP if absf(y.dot(Vector3.UP)) < 0.99 else Vector3.FORWARD
	var x := y.cross(ref).normalized()
	var z := x.cross(y).normalized()
	var line_basis := Basis(x, y, z)
	if _light_gizmo_line != null and is_instance_valid(_light_gizmo_line):
		_light_gizmo_line.scale = Vector3(1, range, 1)
		_light_gizmo_line.position = dir * range * 0.5
		_light_gizmo_line.basis = line_basis
		if _light_gizmo_mat:
			_light_gizmo_mat.albedo_color = Color(col.r, col.g, col.b, 0.6)
	if _light_gizmo_label != null and is_instance_valid(_light_gizmo_label):
		_light_gizmo_label.text = "%.1f" % float(data.get("Brightness", 1.0))
		_light_gizmo_label.position = dir * range
		_light_gizmo_label.modulate = col

func refresh_light_gizmo(entity_id: String) -> void:
	if _light_gizmo_id == "" or _light_gizmo_id != entity_id:
		return
	var gm = _get_game_main()
	if gm == null or not gm.has_method("get_entity"):
		return
	var e = gm.get_entity(entity_id)
	if e.is_empty():
		hide_light_gizmo()
		return
	update_light_gizmo(entity_id, e)

func hide_light_gizmo() -> void:
	if _light_gizmo_root != null and is_instance_valid(_light_gizmo_root):
		_light_gizmo_root.queue_free()
	_light_gizmo_root = null
	_light_gizmo_line = null
	_light_gizmo_mat = null
	_light_gizmo_label = null
	_light_gizmo_id = ""
