extends Control
class_name CurveMaker

# ==================== CurveMaker.gd ====================
# Curve Maker — инструмент построения кривой из выделенного блока/модели.
#
# Один Build создаёт ОДНУ копию, повёрнутую на заданный угол вокруг
# боковой грани выделения. Новая копия сразу становится выделенной, поэтому
# следующее нажатие Build продолжает цепочку — так строится плавная дуга.
#
# Точка вращения выбирается на боковой грани габаритов выделения (не в
# центре), чтобы соседние копии стыковались, а не наслаивались друг на
# друга. Сторона (Left/Right) выбирает грань, угол — шаг поворота.
# Перед постройкой показывается полупрозрачное превью результата.

const Stylesheet = preload("res://Stylesheet.gd")
const BlockShapes = preload("res://BlockShapes.gd")
const UP := Vector3.UP
# GapFill скрыт: инструмент оставлен в коде, но не показывается в UI и не
# вмешивается в превью Curve.
const GAPFILL_ENABLED := false

var builder: Control = null

var _angle_edit: LineEdit
var _angle_label: Label
var _dial: Control
var _offset_edit: LineEdit
var _rise_edit: LineEdit
var _pivot_x: LineEdit
var _pivot_y: LineEdit
var _pivot_z: LineEdit
var _pivot_fields: VBoxContainer
var _auto_check: CheckBox
var _flip_check: CheckBox
var _swap_check: CheckBox
var _preview_check: CheckBox
var _align_option: OptionButton
var _axis_option: OptionButton
var _whole_model_check: CheckBox
var _amount_spin: SpinBox
var _direction_buttons: Dictionary = {}
# По умолчанию — мировая сторона Front. Object зависит от локальной оси
# самого крупного блока и на сложных моделях часто смотрит вбок.
var _direction_mode := 1
var _selection_label: Label
var _status_label: Label
var _build_btn: Button
var _build_all_btn: Button
var _gap_btn: Button

var _preview_root: Node3D = null
var _ghost_material: StandardMaterial3D = null
var _pivot_material: StandardMaterial3D = null
var _last_sig := ""
var _refresh_accum := 0.0
var _updating_field := false
# Цепочка Curve должна вращаться вокруг ОДНОГО пивота. Иначе каждый шаг
# пересчитывает центр от уже повёрнутой копии — на сложных моделях это
# даёт спираль, щели и «уезжающие» сегменты.
var _chain_active := false
var _chain_pivot := Vector3.ZERO
var _chain_angle := 0.0
var _chain_focus_id := ""

func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	offset_left = -330.0
	offset_top = 12.0
	offset_right = -12.0
	offset_bottom = -12.0
	_build_ui()
	set_process(true)

func open_panel() -> void:
	visible = true
	_last_sig = ""
	_reset_chain()
	_update_preview(true)

func close_panel() -> void:
	visible = false
	_reset_chain()
	clear_preview()

func clear_preview() -> void:
	if _preview_root != null and is_instance_valid(_preview_root):
		_preview_root.queue_free()
	_preview_root = null
	_last_sig = ""

func _process(delta: float) -> void:
	if not visible:
		return
	_refresh_accum += delta
	if _refresh_accum < 0.15:
		return
	_refresh_accum = 0.0
	_update_preview(false)

# ---------------------------------------------------------------- UI

func _build_ui() -> void:
	var root := PanelContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	add_child(root)

	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	scroll.add_child(margin)

	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 6)
	margin.add_child(col)

	var title_row := HBoxContainer.new()
	var title := Label.new()
	title.text = "Curve"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 14)
	title.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	title_row.add_child(title)
	var close := Button.new()
	close.text = "×"
	close.tooltip_text = "Close Curve"
	close.focus_mode = Control.FOCUS_NONE
	close.custom_minimum_size = Vector2(26, 0)
	_style_button(close)
	close.pressed.connect(func():
		if builder != null and builder.has_method("_close_curve_maker"):
			builder._close_curve_maker())
	title_row.add_child(close)
	col.add_child(title_row)

	_selection_label = Label.new()
	_selection_label.text = "Select a block or model"
	_selection_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_selection_label.add_theme_font_size_override("font_size", 11)
	_selection_label.add_theme_color_override("font_color", Color(0.75, 0.75, 0.75))
	col.add_child(_selection_label)

	# ---- Direction ----
	var direction_body := _add_section(col, "Direction")
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 5)
	grid.add_theme_constant_override("v_separation", 5)
	direction_body.add_child(grid)
	var group := ButtonGroup.new()
	group.allow_unpress = false
	var dirs := [
		[0, "Object", "Use the model's own front (local -Z)."],
		[1, "Front", "Put the pivot on the world -Z side."],
		[2, "Back", "Put the pivot on the world +Z side."],
		[3, "Left", "Put the pivot on the world -X side."],
		[4, "Right", "Put the pivot on the world +X side."],
		[5, "Custom", "Set the pivot X/Y/Z manually."],
	]
	for item in dirs:
		var mode := int(item[0])
		var btn := Button.new()
		btn.text = str(item[1])
		btn.tooltip_text = str(item[2])
		btn.toggle_mode = true
		btn.button_group = group
		btn.focus_mode = Control.FOCUS_NONE
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(0, 28)
		_style_button(btn)
		if mode == _direction_mode:
			btn.button_pressed = true
		btn.pressed.connect(_set_direction.bind(mode))
		grid.add_child(btn)
		_direction_buttons[mode] = btn

	var axis_row := HBoxContainer.new()
	axis_row.add_theme_constant_override("separation", 8)
	var axis_lbl := Label.new()
	axis_lbl.text = "Axis"
	axis_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	axis_lbl.tooltip_text = "Y turns horizontally; X pitches up/down; Z rolls sideways."
	axis_lbl.add_theme_font_size_override("font_size", 11)
	axis_lbl.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	axis_row.add_child(axis_lbl)
	_axis_option = OptionButton.new()
	_axis_option.focus_mode = Control.FOCUS_NONE
	_axis_option.add_item("Turn (Y)", 0)
	_axis_option.add_item("Pitch (X)", 1)
	_axis_option.add_item("Roll (Z)", 2)
	_style_option(_axis_option)
	_axis_option.item_selected.connect(func(_i: int):
		_reset_chain()
		_update_preview(true))
	axis_row.add_child(_axis_option)
	direction_body.add_child(axis_row)

	# ---- Angle ----
	var angle_body := _add_section(col, "Angle")
	var angle_row := HBoxContainer.new()
	angle_row.add_theme_constant_override("separation", 10)
	var dial_wrap := Control.new()
	dial_wrap.custom_minimum_size = Vector2(104, 104)
	angle_row.add_child(dial_wrap)
	_dial = preload("res://client/CurveAngleDial.gd").new()
	_dial.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dial_wrap.add_child(_dial)
	_angle_label = Label.new()
	_angle_label.text = "15°"
	_angle_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_angle_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_angle_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_angle_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_angle_label.add_theme_font_size_override("font_size", 20)
	_angle_label.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	dial_wrap.add_child(_angle_label)
	var angle_right := VBoxContainer.new()
	angle_right.add_theme_constant_override("separation", 4)
	angle_right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var angle_lbl := Label.new()
	angle_lbl.text = "Step, degrees"
	angle_lbl.add_theme_font_size_override("font_size", 11)
	angle_lbl.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	angle_right.add_child(angle_lbl)
	_angle_edit = LineEdit.new()
	_angle_edit.text = "15"
	_angle_edit.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_angle_edit.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	_angle_edit.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	_angle_edit.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	_angle_edit.text_changed.connect(func(_t: String): _on_angle_text_changed())
	_angle_edit.text_submitted.connect(func(_t: String):
		_angle_edit.release_focus()
		_on_angle_text_changed())
	angle_right.add_child(_angle_edit)
	var tip := Label.new()
	tip.text = "Drag the ring or type a value."
	tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tip.add_theme_font_size_override("font_size", 10)
	tip.add_theme_color_override("font_color", Color(0.62, 0.62, 0.62))
	angle_right.add_child(tip)
	angle_row.add_child(angle_right)
	angle_body.add_child(angle_row)
	_dial.angle_changed.connect(_on_dial_angle)

	# ---- Control ----
	var control_body := _add_section(col, "Control")
	_flip_check = _check_row(control_body, "Flip axis", "Reverse the bend direction.", false)
	_flip_check.toggled.connect(func(_on: bool):
		_reset_chain()
		_update_preview(true))
	_swap_check = _check_row(control_body, "Swap sides", "Move the pivot to the opposite side.", false)
	_swap_check.toggled.connect(func(_on: bool):
		_reset_chain()
		_update_preview(true))
	_preview_check = _check_row(control_body, "Preview", "Show the translucent copy before building.", true)
	_preview_check.toggled.connect(func(_on: bool): _update_preview(true))
	_whole_model_check = _check_row(control_body, "Whole model",
			"Curve the whole model when a child block is selected (same as the toolbar toggle).", true)
	_whole_model_check.toggled.connect(func(on: bool):
		var conn = _connector()
		if conn != null:
			conn.set("select_whole_model", on)
		_reset_chain()
		_update_preview(true))
	var align_row := HBoxContainer.new()
	align_row.add_theme_constant_override("separation", 8)
	var align_lbl := Label.new()
	align_lbl.text = "Alignment"
	align_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	align_lbl.add_theme_font_size_override("font_size", 11)
	align_lbl.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	align_row.add_child(align_lbl)
	_align_option = OptionButton.new()
	_align_option.focus_mode = Control.FOCUS_NONE
	_align_option.add_item("Outside", 0)
	_align_option.add_item("Inside", 1)
	_align_option.add_item("Center", 2)
	_style_option(_align_option)
	_align_option.item_selected.connect(func(_i: int):
		_reset_chain()
		_update_preview(true))
	align_row.add_child(_align_option)
	control_body.add_child(align_row)
	var amount_row := HBoxContainer.new()
	amount_row.add_theme_constant_override("separation", 8)
	var amount_lbl := Label.new()
	amount_lbl.text = "Amount"
	amount_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	amount_lbl.add_theme_font_size_override("font_size", 11)
	amount_lbl.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	amount_row.add_child(amount_lbl)
	_amount_spin = SpinBox.new()
	_amount_spin.min_value = 1
	_amount_spin.max_value = 64
	_amount_spin.step = 1
	_amount_spin.value = 1
	_amount_spin.custom_minimum_size = Vector2(76, 0)
	_style_spin(_amount_spin)
	amount_row.add_child(_amount_spin)
	control_body.add_child(amount_row)
	_auto_check = _check_row(control_body, "Auto distance", "Pick the pivot distance so segments meet without gaps.", true)
	_auto_check.toggled.connect(_on_auto_toggled)

	# ---- Shape ----
	var shape_body := _add_section(col, "Shape")
	_offset_edit = _field_edit(shape_body, "Distance", "m", "2.0",
			"Pivot distance from the selected side. Larger values make a wider arc.")
	_offset_edit.text_changed.connect(func(_t: String):
		if not _updating_field:
			_reset_chain()
			_update_preview(true))
	_rise_edit = _field_edit(shape_body, "Up/Down", "m", "0.0",
			"Vertical offset per copy. Positive goes up, negative down.")
	_rise_edit.text_changed.connect(func(_t: String): _update_preview(true))

	_pivot_fields = VBoxContainer.new()
	_pivot_fields.add_theme_constant_override("separation", 4)
	var pivot_title := Label.new()
	pivot_title.text = "Custom pivot (world X / Y / Z)"
	pivot_title.add_theme_font_size_override("font_size", 11)
	pivot_title.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	_pivot_fields.add_child(pivot_title)
	var pivot_row := HBoxContainer.new()
	pivot_row.add_theme_constant_override("separation", 4)
	_pivot_x = _make_num_edit("0.0")
	_pivot_y = _make_num_edit("0.0")
	_pivot_z = _make_num_edit("0.0")
	pivot_row.add_child(_pivot_x)
	pivot_row.add_child(_pivot_y)
	pivot_row.add_child(_pivot_z)
	_pivot_fields.add_child(pivot_row)
	_pivot_fields.visible = _direction_mode == 5
	shape_body.add_child(_pivot_fields)

	# ---- Actions ----
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	_build_all_btn = Button.new()
	_build_all_btn.custom_minimum_size = Vector2(0, 32)
	_build_all_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_build_all_btn.focus_mode = Control.FOCUS_NONE
	_style_primary(_build_all_btn)
	_build_all_btn.pressed.connect(_on_build_all)
	actions.add_child(_build_all_btn)
	_build_btn = Button.new()
	_build_btn.text = "Build"
	_build_btn.custom_minimum_size = Vector2(0, 32)
	_build_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_build_btn.focus_mode = Control.FOCUS_NONE
	_style_button(_build_btn)
	_build_btn.pressed.connect(_on_build)
	actions.add_child(_build_btn)
	col.add_child(actions)

	_status_label = Label.new()
	_status_label.text = "Build adds rotated copies; Build all fills a full circle."
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.add_theme_font_size_override("font_size", 10)
	_status_label.add_theme_color_override("font_color", Color(0.62, 0.62, 0.62))
	col.add_child(_status_label)
	if _offset_edit != null:
		_offset_edit.editable = not _auto_enabled()
	var conn0 = _connector()
	if conn0 != null and _whole_model_check != null:
		_whole_model_check.set_pressed_no_signal(bool(conn0.get("select_whole_model")))
	_update_build_all_label()

func _add_section(parent: VBoxContainer, title: String) -> VBoxContainer:
	var head := Button.new()
	head.text = "▾ " + title
	head.alignment = HORIZONTAL_ALIGNMENT_LEFT
	head.focus_mode = Control.FOCUS_NONE
	head.custom_minimum_size = Vector2(0, 26)
	_style_button(head)
	head.add_theme_font_size_override("font_size", 12)
	parent.add_child(head)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 5)
	body.set_meta("open", true)
	parent.add_child(body)
	head.pressed.connect(func():
		var open := not bool(body.get_meta("open"))
		body.set_meta("open", open)
		body.visible = open
		head.text = ("▾ " if open else "▸ ") + title)
	return body

func _check_row(parent: VBoxContainer, text: String, tip: String, value: bool) -> CheckBox:
	var check := CheckBox.new()
	check.text = text
	check.tooltip_text = tip
	check.button_pressed = value
	check.focus_mode = Control.FOCUS_NONE
	check.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	check.add_theme_font_size_override("font_size", 11)
	parent.add_child(check)
	return check

func _field_edit(parent: VBoxContainer, label_text: String, unit: String,
		value: String, tip: String) -> LineEdit:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var label := Label.new()
	label.text = label_text
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.tooltip_text = tip
	label.add_theme_font_size_override("font_size", 11)
	label.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	row.add_child(label)
	var edit := LineEdit.new()
	edit.text = value
	edit.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	edit.custom_minimum_size = Vector2(76, 0)
	edit.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	edit.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	edit.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	row.add_child(edit)
	if not unit.is_empty():
		var unit_label := Label.new()
		unit_label.text = unit
		unit_label.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
		row.add_child(unit_label)
	parent.add_child(row)
	return edit

func _style_primary(btn: Button) -> void:
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.16, 0.55, 0.90)
	normal.set_corner_radius_all(0)
	var hover := normal.duplicate()
	hover.bg_color = Color(0.20, 0.62, 0.98)
	var pressed := normal.duplicate()
	pressed.bg_color = Color(0.12, 0.45, 0.75)
	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_stylebox_override("focus", normal)
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.add_theme_font_size_override("font_size", 11)

func _reset_chain() -> void:
	_chain_active = false
	_chain_angle = 0.0
	_chain_focus_id = ""

func _selection_key(info: Dictionary) -> String:
	if str(info.get("kind", "")) == "entity":
		return "e:" + str(info.get("id", ""))
	var ids: Array = info.get("ids", []).duplicate()
	ids.sort()
	var parts := PackedStringArray()
	for raw in ids:
		parts.append(str(raw))
	return "b:" + ",".join(parts)

func _new_selection_key(entity_id: String, ids: Array) -> String:
	if entity_id != "":
		return "e:" + entity_id
	var sorted := ids.duplicate()
	sorted.sort()
	var parts := PackedStringArray()
	for raw in sorted:
		parts.append(str(raw))
	return "b:" + ",".join(parts)

func _set_direction(mode: int) -> void:
	_direction_mode = mode
	if _pivot_fields != null:
		_pivot_fields.visible = mode == 5
	_reset_chain()
	_update_preview(true)

func _on_angle_text_changed() -> void:
	if _updating_field:
		return
	var value := _angle_deg()
	_updating_field = true
	if _dial != null:
		_dial.angle = value
	if _angle_label != null:
		_angle_label.text = str(int(round(value))) + "°"
	_updating_field = false
	_reset_chain()
	_update_build_all_label()
	_update_preview(true)

func _on_dial_angle(value: float) -> void:
	if _updating_field:
		return
	_updating_field = true
	if _angle_edit != null:
		_angle_edit.text = str(int(round(value)))
	if _angle_label != null:
		_angle_label.text = str(int(round(value))) + "°"
	_updating_field = false
	_reset_chain()
	_update_build_all_label()
	_update_preview(true)

func _update_build_all_label() -> void:
	if _build_all_btn == null:
		return
	_build_all_btn.text = "Build all [" + str(_build_all_steps()) + "]"

func _build_all_steps() -> int:
	var angle := _angle_deg()
	if angle <= 0.0001:
		return 1
	# Ограничение защищает от 360 копий при очень маленьком угле.
	return clampi(int(ceil(360.0 / angle)), 1, 64)

func _amount() -> int:
	return int(_amount_spin.value) if _amount_spin != null else 1

func _align_mode() -> int:
	return _align_option.selected if _align_option != null else 0

func _flip_axis() -> bool:
	return _flip_check != null and _flip_check.button_pressed

func _swap_sides() -> bool:
	return _swap_check != null and _swap_check.button_pressed

func _preview_enabled() -> bool:
	return _preview_check == null or _preview_check.button_pressed

# ---------------------------------------------------------------- выбор

func _game_main():
	if builder != null and builder.has_method("_get_game_main"):
		return builder._get_game_main()
	return null

func _connector():
	if builder != null and builder.has_method("_ensure_connector"):
		return builder._ensure_connector()
	return null

func _component_types() -> Array:
	return ["Light", "Sound", "TextLabel", "ClickDetector", "Decal",
			"PhysicsMove", "Weld", "Value"]

# Что строим: {"kind": "entity"/"blocks", "id"/"ids", "name"}.
# Explorer имеет приоритет (он знает тип строки), но только если он
# согласуется с текущим выделением в 3D — иначе старый выбор модели
# перекрывал бы клик по блоку во вьюпорте.
func _selection_info() -> Dictionary:
	var gm = _game_main()
	var conn = _connector()
	if gm == null or conn == null:
		return {}
	var sel := str(conn.get_selected_id()) if conn.has_method("get_selected_id") else ""
	var multi: Array = conn.get_multi_selection() if conn.has_method("get_multi_selection") else []

	var ex = builder.get("my_explorer") if builder != null else null
	if ex != null and ex.has_method("selected_delete_targets"):
		var targets: Array = ex.selected_delete_targets()
		if targets.size() == 1:
			var t: Dictionary = targets[0]
			var kind := str(t.get("type", ""))
			var oid := str(t.get("id", ""))
			if kind == "entity" and oid != "":
				var e: Dictionary = gm.get_entity(oid)
				if not e.is_empty() and not _component_types().has(str(e.get("Type", ""))):
					# Выбор в 3D должен указывать на эту же модель (её блок),
					# иначе пользователь уже кликнул другой объект.
					var members: Array = gm.get_entity_member_ids(oid)
					if sel == "" or members.has(sel) or _root_of(gm, sel) == oid:
						return {"kind": "entity", "id": oid,
								"name": str(e.get("Name", "Model"))}
			elif kind == "block" and oid != "":
				if sel == "" or sel == oid:
					# Whole Model включён — крутим всю модель, а не один блок.
					if _whole_model_enabled(conn):
						var near := _nearest_entity(gm, oid)
						if near != "":
							var ne: Dictionary = gm.get_entity(near)
							if not ne.is_empty() and not _component_types().has(str(ne.get("Type", ""))):
								return {"kind": "entity", "id": near,
										"name": str(ne.get("Name", "Model"))}
					return {"kind": "blocks", "ids": [oid], "name": _block_name(gm, oid)}

	# Мультивыбор блоков.
	if multi.size() > 1:
		var ids: Array = []
		for raw in multi:
			var bid := str(raw)
			if gm.get_block_by_id(bid) != null:
				ids.append(bid)
		if not ids.is_empty():
			# Если все выбранные блоки из одной модели, Whole Model включён —
			# берём модель целиком. Иначе это осознанный выбор отдельных блоков.
			if _whole_model_enabled(conn):
				var one_root := ""
				var same_root := true
				for bid in ids:
					var r := _nearest_entity(gm, str(bid))
					if r == "" or (one_root != "" and r != one_root):
						same_root = false
						break
					one_root = r
				if same_root and one_root != "":
					var me: Dictionary = gm.get_entity(one_root)
					if not me.is_empty() and not _component_types().has(str(me.get("Type", ""))):
						return {"kind": "entity", "id": one_root,
								"name": str(me.get("Name", "Model"))}
			return {"kind": "blocks", "ids": ids, "name": str(ids.size()) + " blocks"}

	if sel == "":
		return {}
	# Модель, выбранная в 3D в режиме Whole Model.
	if _whole_model_enabled(conn):
		var root := _nearest_entity(gm, sel)
		if root != "":
			var re: Dictionary = gm.get_entity(root)
			if not re.is_empty() and not _component_types().has(str(re.get("Type", ""))):
				return {"kind": "entity", "id": root, "name": str(re.get("Name", "Model"))}
	var e2: Dictionary = gm.get_entity(sel)
	if not e2.is_empty() and not _component_types().has(str(e2.get("Type", ""))):
		return {"kind": "entity", "id": sel, "name": str(e2.get("Name", "Model"))}
	if gm.get_block_by_id(sel) != null:
		return {"kind": "blocks", "ids": [sel], "name": _block_name(gm, sel)}
	return {}

func _root_of(gm, id: String) -> String:
	if gm != null and gm.has_method("get_root_entity_id"):
		return str(gm.get_root_entity_id(id))
	return ""

func _nearest_entity(gm, id: String) -> String:
	if gm != null and gm.has_method("get_nearest_entity_id"):
		return str(gm.get_nearest_entity_id(id))
	return _root_of(gm, id)

func _whole_model_enabled(conn) -> bool:
	return conn != null and bool(conn.get("select_whole_model"))

func _axis_vector() -> Vector3:
	if _axis_option == null:
		return Vector3.UP
	match _axis_option.selected:
		1:
			return Vector3.RIGHT
		2:
			return Vector3.BACK
	return Vector3.UP

func _block_name(gm, id: String) -> String:
	var b = gm.get_block_by_id(id)
	if b != null and b.has_meta("name"):
		return str(b.get_meta("name"))
	return "Block"

func _source_blocks(info: Dictionary) -> Array:
	var gm = _game_main()
	if gm == null:
		return []
	var out: Array = []
	var ids: Array = []
	if str(info.get("kind", "")) == "entity":
		ids = gm.get_entity_member_ids(str(info.get("id", "")))
	else:
		ids = info.get("ids", [])
	for raw in ids:
		var b = gm.get_block_by_id(str(raw))
		if b != null and is_instance_valid(b):
			out.append(b)
	return out

# Ровно два выделенных БЛОКА — из 3D и/или Explorer. Нужно для GapFill:
# пользователь выбирает первую и вторую грань (блоки), а инструмент
# закрывает проём треугольной призмой.
func _selected_block_ids() -> Array:
	var gm = _game_main()
	if gm == null:
		return []
	var out: Array = []
	var conn = _connector()
	if conn != null:
		if conn.has_method("get_multi_selection"):
			for raw in conn.get_multi_selection():
				_add_block_id(gm, out, str(raw))
		if conn.has_method("get_selected_id"):
			_add_block_id(gm, out, str(conn.get_selected_id()))
	var ex = builder.get("my_explorer") if builder != null else null
	if ex != null and ex.has_method("selected_delete_targets"):
		for t in ex.selected_delete_targets():
			if str(t.get("type", "")) == "block":
				_add_block_id(gm, out, str(t.get("id", "")))
	return out

func _add_block_id(gm, out: Array, id: String) -> void:
	if id == "" or out.has(id):
		return
	if gm.get_block_by_id(id) != null:
		out.append(id)

# ---------------------------------------------------------------- геометрия

func _angle_deg() -> float:
	var v := 15.0
	if _angle_edit != null:
		v = float(_angle_edit.text.strip_edges())
	if is_nan(v) or is_inf(v):
		v = 15.0
	return clampf(v, 0.0, 180.0)

func _pivot_face_mode() -> int:
	return _direction_mode if _direction_mode >= 1 and _direction_mode <= 4 else 0

# Блок, задающий ориентацию выделения.
#
# 1) PrimaryPart модели (если инструмент открыт на модели);
# 2) иначе — самый крупный блок по объёму мирового AABB. Выбор по объёму
#    детерминирован: сколько раз ни нажимай Build, «вперёд» не скачет от
#    случайного порядка блоков в массиве.
func _representative_block(blocks: Array) -> MeshInstance3D:
	if blocks.is_empty():
		return null
	var gm = _game_main()
	if gm != null:
		var ex = builder.get("my_explorer") if builder != null else null
		var entity_id := ""
		if ex != null and ex.has_method("selected_delete_targets"):
			var targets: Array = ex.selected_delete_targets()
			if targets.size() == 1 and str((targets[0] as Dictionary).get("type", "")) == "entity":
				entity_id = str((targets[0] as Dictionary).get("id", ""))
		if entity_id != "" and gm.has_method("get_primary_part"):
			var pid := str(gm.get_primary_part(entity_id))
			if pid != "":
				var pb = gm.get_block_by_id(pid)
				if pb != null and is_instance_valid(pb):
					return pb as MeshInstance3D
	var best: MeshInstance3D = null
	var best_vol := -1.0
	for b in blocks:
		if b == null or not is_instance_valid(b):
			continue
		var mi := b as MeshInstance3D
		if mi == null:
			continue
		var s: Vector3 = mi.get_aabb().size * mi.global_transform.basis.get_scale()
		var vol: float = absf(s.x) * absf(s.y) * absf(s.z)
		if vol > best_vol:
			best_vol = vol
			best = mi
	return best

# Расстояние от ПЕРЕДНЕЙ грани объекта до пивота. Пивот ставится впереди,
# а не внутри: чем больше расстояние, тем шире и плавнее дуга (маленькое
# значение даёт почти круг).
func _front_distance() -> float:
	var v := 2.0
	if _offset_edit != null:
		v = float(_offset_edit.text.strip_edges())
	if is_nan(v) or is_inf(v):
		v = 2.0
	return maxf(0.0, v)

func _auto_enabled() -> bool:
	return _auto_check != null and _auto_check.button_pressed

# Компактное числовое поле для строки Pivot X/Y/Z.
func _make_num_edit(default_text: String) -> LineEdit:
	var edit := LineEdit.new()
	edit.text = default_text
	edit.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.custom_minimum_size = Vector2(42, 0)
	edit.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	edit.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	edit.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	edit.text_changed.connect(func(_t: String):
		_reset_chain()
		_update_preview(true))
	edit.text_submitted.connect(func(_t: String):
		edit.release_focus()
		_update_preview(true))
	return edit

func _pivot_custom() -> bool:
	return _direction_mode == 5

func _pivot_override() -> Vector3:
	var fx := 0.0
	var fy := 0.0
	var fz := 0.0
	if _pivot_x != null:
		fx = float(_pivot_x.text.strip_edges())
	if _pivot_y != null:
		fy = float(_pivot_y.text.strip_edges())
	if _pivot_z != null:
		fz = float(_pivot_z.text.strip_edges())
	if is_nan(fx) or is_inf(fx):
		fx = 0.0
	if is_nan(fy) or is_inf(fy):
		fy = 0.0
	if is_nan(fz) or is_inf(fz):
		fz = 0.0
	return Vector3(fx, fy, fz)

# Вертикальный шаг на одну постройку: плюс — вверх, минус — вниз.
func _rise() -> float:
	var v := 0.0
	if _rise_edit != null:
		v = float(_rise_edit.text.strip_edges())
	if is_nan(v) or is_inf(v):
		v = 0.0
	return clampf(v, -1000.0, 1000.0)

func _on_auto_toggled(_pressed: bool) -> void:
	if _offset_edit != null:
		_offset_edit.editable = not _auto_enabled()
	_reset_chain()
	_update_preview(true)

func _set_distance_field(value: float) -> void:
	if _offset_edit == null:
		return
	var txt := "%.2f" % value
	if _offset_edit.text == txt:
		return
	_updating_field = true
	_offset_edit.text = txt
	_updating_field = false

# Габариты выделения в мировых координатах.
func _world_bounds(blocks: Array) -> Dictionary:
	var mn := Vector3.ZERO
	var mx := Vector3.ZERO
	var has := false
	for b in blocks:
		var xf: Transform3D = b.global_transform
		var aabb: AABB = b.get_aabb()
		for i in range(8):
			var p: Vector3 = xf * aabb.get_endpoint(i)
			if not has:
				mn = p
				mx = p
				has = true
			else:
				mn = mn.min(p)
				mx = mx.max(p)
	return {"min": mn, "max": mx, "ok": has}

# Пивот — ВПЕРЕДИ объекта, а не внутри. Направление «вперёд» берём из
# ориентации самого объекта (у модели — по первому блоку/PrimaryPart),
# иначе по направлению камеры. Пивот = передняя грань + Distance.
# Сторона Left/Right выбирает, в какую сторону загибается дуга.
func _compute_curve(blocks: Array) -> Dictionary:
	var bnd := _world_bounds(blocks)
	if not bnd["ok"]:
		return {}
	var mn: Vector3 = bnd["min"]
	var mx: Vector3 = bnd["max"]
	var center := (mn + mx) * 0.5

	# «Вперёд» объекта: его локальная -Z, спроецированная на плоскость XZ.
	#
	# Блок-представитель выбирается ДЕТЕРМИНИРОВАННО (PrimaryPart модели
	# либо самый крупный блок), а не blocks[0]. Раньше первым мог оказаться
	# случайный мелкий блок с другой ориентацией — из-за этого у Curve
	# «не было сторон», а модель при копировании поворачивалась боком.
	var forward := Vector3.ZERO
	var first: MeshInstance3D = _representative_block(blocks)
	if first != null and is_instance_valid(first):
		var basis := first.global_transform.basis
		forward = -basis.z
		forward.y = 0.0
		# Блок «смотрит» вверх/вниз — горизонтальной проекции -Z нет.
		# Раньше здесь сразу бралась камера, и модель поворачивалась боком
		# при каждом движении мыши. Берём другую ось самого блока.
		if forward.length() < 0.001:
			forward = -basis.y
			forward.y = 0.0
		if forward.length() < 0.001:
			forward = basis.x
			forward.y = 0.0
	if forward.length() < 0.001:
		var cam = builder.get("camera_ref") if builder != null else null
		if cam != null and is_instance_valid(cam):
			forward = -cam.global_transform.basis.z
			forward.y = 0.0
	if forward.length() < 0.001:
		forward = Vector3(0, 0, -1)
	else:
		forward = forward.normalized()

	# Явный выбор стороны пивота: не доверяем локальным осям модели, если
	# она сгенерирована/повёрнута боком. Object (0) сохраняет прежнее
	# поведение, остальные варианты задают мировую ось.
	match _pivot_face_mode():
		1:
			forward = Vector3(0, 0, -1)   # world front
		2:
			forward = Vector3(0, 0, 1)    # world back
		3:
			forward = Vector3(-1, 0, 0)   # world left
		4:
			forward = Vector3(1, 0, 0)    # world right

	# Swap sides зеркалит выбранную сторону пивота.
	if _swap_sides():
		forward = -forward
	# Правая сторона относительно «вперёд».
	var right := forward.cross(UP)
	if right.length() < 0.001:
		right = Vector3.RIGHT
	else:
		right = right.normalized()
	var side_dir := -right if _flip_axis() else right

	# Выступ габаритов вперёд + настраиваемое расстояние.
	# Для Auto нужны реальные размеры выделения: длина вдоль кривой
	# (tangent) и глубина по направлению к пивоту (front/back).
	var corners := PackedVector3Array()
	for b in blocks:
		corners.append_array(_world_corners(b))
	var fmin := INF
	var fmax := -INF
	var rmin := INF
	var rmax := -INF
	var ymin := INF
	var ymax := -INF
	for c in corners:
		var df: float = c.dot(forward)
		fmin = minf(fmin, df)
		fmax = maxf(fmax, df)
		var dr: float = c.dot(right)
		rmin = minf(rmin, dr)
		rmax = maxf(rmax, dr)
		ymin = minf(ymin, c.y)
		ymax = maxf(ymax, c.y)
	var center_f: float = center.dot(forward)
	var front_extent: float = fmax - center_f
	var back_extent: float = center_f - fmin
	var tangent_len: float = rmax - rmin
	var axis := _axis_vector()
	# Для наклонов важна длина вдоль плоскости вращения, а не ширина.
	if axis == Vector3.RIGHT:
		tangent_len = front_extent + back_extent
	elif axis == Vector3.BACK:
		tangent_len = ymax - ymin

	var ang := deg_to_rad(_angle_deg())
	var dist := _front_distance()
	var auto_used := false
	if _auto_enabled() and tangent_len > 0.0001:
		var half := sin(ang * 0.5)
		if half > 0.0001:
			# Внешний радиус подбирается так, чтобы внешние кромки соседних
			# сегментов совпали. Небольшой запас (3% длины) убирает щель.
			var overlap := clampf(tangent_len * 0.03, 0.01, 0.08)
			var outer_r := (tangent_len - overlap) / (2.0 * half)
			dist = maxf(0.0, outer_r - front_extent - back_extent)
			auto_used = true
	var align := _align_mode()
	var pivot := center + forward * (front_extent + dist)
	pivot.y = center.y
	if align == 1:
		# Inside: точка вращения с противоположной стороны.
		pivot = center - forward * (back_extent + dist)
		pivot.y = center.y
	elif align == 2:
		pivot = center
	# ROLL (Axis Z): поворот идёт в плоскости XY. Если ставить пивот
	# впереди (как для Pitch), смещение лежит в плоскости YZ и при ±угле
	# даёт ОДИНАКОВУЮ высоту — дуга не поднимается, а уезжает боком.
	# Для Roll пивот ставим сбоку (по X), тогда поворот вокруг Z поднимает
	# сегмент вертикально.
	if axis == Vector3.BACK and align != 2:
		var d := side_dir if align == 0 else -side_dir
		var c_r: float = center.dot(right)
		var ext: float = (rmax - c_r) if d.dot(right) >= 0.0 else (c_r - rmin)
		pivot = center + d * (ext + dist)
		pivot.y = center.y
	# ДЛЯ НАКЛОНОВ (Axis X pitch / Axis Z roll) пивот ставим на НИЗ
	# выделения, а не на середину высоты. Иначе модель вращается вокруг
	# собственной середины и выглядит так, будто её «крутит по центру»,
	# вместо того чтобы подниматься дугой от пола. Для поворота вокруг Y
	# (Turn) высота пивота остаётся средней.
	if axis != Vector3.UP and align != 2:
		pivot.y = mn.y
	# Ручная точка вращения: полезна, когда объект стоит сбоку и дуга
	# должна загибаться вокруг конкретного места, а не «перед» моделью.
	if _pivot_custom():
		pivot = _pivot_override()

	var offset := center - pivot
	var cand_pos := pivot + Basis(axis, ang) * offset
	var cand_neg := pivot + Basis(axis, -ang) * offset
	# Копия должна уходить в выбранную сторону (Left/Right).
	#
	# Для ГОРИЗОНТАЛЬНОГО поворота (Axis Y) сторону задаёт боковое
	# смещение. Для НАКЛОНОВ (Pitch X / Roll Z) смещение почти вертикальное,
	# и скалярное произведение с горизонтальным side_dir почти нулевое —
	# знак выбирался случайно, поэтому дуга «то вверх, то вниз». Там
	# выбираем вариант, который ВЫШЕ: кривая стабильно поднимается, а
	# Flip меняет направление на противоположное.
	var signed := ang
	if axis == Vector3.UP:
		signed = ang if cand_pos.dot(side_dir) >= cand_neg.dot(side_dir) else -ang
	else:
		var pos_higher := cand_pos.y >= cand_neg.y
		var prefer_higher := not _flip_axis()
		signed = ang if pos_higher == prefer_higher else -ang
	return {"pivot": pivot, "angle": signed, "distance": dist, "auto": auto_used}

func _apply_curve_transform(src: MeshInstance3D, dst: MeshInstance3D,
		pivot: Vector3, basis: Basis) -> void:
	var gt: Transform3D = src.global_transform
	dst.global_transform = Transform3D(
		basis * gt.basis,
		pivot + basis * (gt.origin - pivot))

# ---------------------------------------------------------------- snap к предыдущему
#
# ПРИЧИНА ПРОЁМОВ: две жёсткие копии, повёрнутые друг относительно друга,
# расходятся клином — на внешней стороне остаётся щель. Archimedes решает
# это притягиванием (snap) сегментов друг к другу.
#
# После поворота сдвигаем новую копию к исходной, пока их горизонтальные
# «следы» (footprint'ы) не пересекутся. Небольшой запас гарантирует, что
# щель закрыта, а не просто касается углами.

func _corners_xz(blocks: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for b in blocks:
		if b == null or not is_instance_valid(b):
			continue
		for c in _world_corners(b):
			out.append(Vector2(c.x, c.z))
	return out

func _center_xz(blocks: Array) -> Vector2:
	var sum := Vector2.ZERO
	var n := 0
	for b in blocks:
		if b == null or not is_instance_valid(b):
			continue
		var o: Vector3 = b.global_transform.origin
		sum += Vector2(o.x, o.z)
		n += 1
	return sum / float(n) if n > 0 else Vector2.ZERO

# Пересекаются ли два выпуклых многоугольника (SAT, 2D). eps > 0 требует
# не просто касания, а перекрытия на eps метров.
func _polys_overlap(a: PackedVector2Array, b: PackedVector2Array, eps: float) -> bool:
	if a.size() < 3 or b.size() < 3:
		return false
	for poly: PackedVector2Array in [a, b]:
		var count := poly.size()
		for i in range(count):
			var p1: Vector2 = poly[i]
			var p2: Vector2 = poly[(i + 1) % count]
			var edge := p2 - p1
			if edge.length_squared() < 0.0000001:
				continue
			var axis := Vector2(-edge.y, edge.x).normalized()
			var amin := INF
			var amax := -INF
			for p in a:
				var d: float = p.dot(axis)
				amin = minf(amin, d)
				amax = maxf(amax, d)
			var bmin := INF
			var bmax := -INF
			for p in b:
				var d2: float = p.dot(axis)
				bmin = minf(bmin, d2)
				bmax = maxf(bmax, d2)
			if minf(amax, bmax) - maxf(amin, bmin) <= eps:
				return false
	return true

# Сдвигает новые блоки к исходным, пока следы не пересекутся.
func _snap_copy_to_source(src_blocks: Array, new_blocks: Array) -> void:
	if src_blocks.is_empty() or new_blocks.is_empty():
		return
	var a := _corners_xz(src_blocks)
	var b := _corners_xz(new_blocks)
	if a.size() < 3 or b.size() < 3:
		return
	# Уже перекрываются — ничего не делаем.
	if _polys_overlap(a, b, 0.004):
		return
	var ca := _center_xz(src_blocks)
	var cb := _center_xz(new_blocks)
	var to_src := ca - cb
	var dist := to_src.length()
	if dist < 0.0001:
		return
	var dir := to_src / dist

	# Минимальный сдвиг, при котором следы начинают пересекаться.
	var lo := 0.0
	var hi := dist
	for _i in range(26):
		var mid := (lo + hi) * 0.5
		var shifted := PackedVector2Array()
		for p in b:
			shifted.append(p + dir * mid)
		if _polys_overlap(a, shifted, 0.004):
			hi = mid
		else:
			lo = mid

	# Небольшой запас внутрь: закрываем щель с перекрытием.
	var margin := 0.02
	var delta := dir * (hi + margin)
	for nb in new_blocks:
		if nb == null or not is_instance_valid(nb):
			continue
		nb.global_position += Vector3(delta.x, 0.0, delta.y)

func _on_build() -> void:
	_build_many(maxi(1, _amount()))

func _on_build_all() -> void:
	_build_many(_build_all_steps())

func _build_many(count: int) -> void:
	if count <= 1:
		_build_one()
		return
	if _angle_edit != null:
		_angle_edit.release_focus()
	if _offset_edit != null:
		_offset_edit.release_focus()
	if _rise_edit != null:
		_rise_edit.release_focus()
	var info := _selection_info()
	if info.is_empty():
		_status_label.text = "Nothing selected."
		return
	var blocks := _source_blocks(info)
	if blocks.is_empty():
		_status_label.text = "Selection has no blocks."
		return
	var key := _selection_key(info)
	var pivot := _chain_pivot
	var angle := _chain_angle
	if not _chain_active or _chain_focus_id != key:
		var curve := _compute_curve(blocks)
		if curve.is_empty():
			_status_label.text = "Cannot compute curve."
			return
		pivot = curve["pivot"]
		angle = float(curve["angle"])
		_chain_pivot = pivot
		_chain_angle = angle
		_chain_focus_id = key
		_chain_active = true
	var gm = _game_main()
	var conn = _connector()
	if gm == null or conn == null:
		return
	var rise := _rise()
	var last_entity := ""
	var last_ids: Array = []
	if builder.has_method("_push_undo"):
		builder._push_undo("curve build")
	if gm.has_method("begin_bulk_sync"):
		gm.begin_bulk_sync()
	for step in range(count):
		var new_ids: Array = []
		var new_entity := ""
		if str(info.get("kind", "")) == "entity":
			new_entity = str(gm.duplicate_entity(str(info.get("id", "")), true))
			if new_entity != "":
				new_ids = gm.get_entity_member_ids(new_entity)
		else:
			for raw in info.get("ids", []):
				var nb = conn.duplicate_block(str(raw), true)
				if nb != null and nb.has_meta("id"):
					new_ids.append(str(nb.get_meta("id")))
		if new_ids.is_empty():
			continue
		var step_angle := angle * float(step + 1)
		if gm.has_method("rotate_block_around_pivot"):
			for bid in new_ids:
				gm.rotate_block_around_pivot(str(bid), pivot, step_angle, _axis_vector())
		if absf(rise) > 0.0001:
			for bid in new_ids:
				var node = gm.get_block_by_id(str(bid))
				if node != null and is_instance_valid(node):
					node.global_position.y += rise * float(step + 1)
		for bid in new_ids:
			var node2 = gm.get_block_by_id(str(bid))
			if node2 != null and gm.has_method("save_block_to_json"):
				gm.save_block_to_json(node2)
		last_entity = new_entity
		last_ids = new_ids
	if gm.has_method("end_bulk_sync"):
		gm.end_bulk_sync()
	if builder.has_method("_finish_undo"):
		builder._finish_undo()
	if last_ids.is_empty():
		_status_label.text = "Nothing to duplicate."
		return
	_chain_focus_id = _new_selection_key(last_entity, last_ids)
	if builder.has_method("_refresh_entities_in_explorer"):
		builder._refresh_entities_in_explorer()
	if builder.has_method("_update_explorer_blocks"):
		builder._update_explorer_blocks()
	if last_entity != "" and builder.has_method("_on_entity_selected"):
		builder._on_entity_selected(last_entity)
	elif last_entity == "" and conn.has_method("select_block_ids"):
		conn.select_block_ids(last_ids, false)
	var focus_id := last_entity if last_entity != "" else str(last_ids[0])
	var ex = builder.get("my_explorer") if builder != null else null
	if ex != null and ex.has_method("focus_object"):
		ex.focus_object(focus_id)
	_status_label.text = "Built " + str(count) + " copies (" + str(last_ids.size()) + " blocks each)."
	_last_sig = ""
	_update_preview(true)

# ---------------------------------------------------------------- GapFill

# 8 мировых углов габаритов блока (mesh AABB с учётом трансформа).
func _world_corners(block: MeshInstance3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	if block == null or not is_instance_valid(block):
		return out
	var xf: Transform3D = block.global_transform
	var aabb: AABB = block.get_aabb()
	for i in range(8):
		out.append(xf * aabb.get_endpoint(i))
	return out

func _farthest_xz(corners: PackedVector3Array, from: Vector3) -> Vector3:
	var best := -1.0
	var out := corners[0]
	for c in corners:
		var d := Vector2(c.x - from.x, c.z - from.z).length_squared()
		if d > best:
			best = d
			out = c
	return out

# Проём между двумя блоками закрывается ТРЕУГОЛЬНИКОМ:
#   joint — середина ближайшей пары углов (место стыка),
#   far0/far1 — самые удалённые от стыка углы каждого блока.
# Треугольник растягивается по высоте на общую высоту блоков.
# Возвращает {"points": 6 мировых точек (низ 3 + верх 3), "area": ...}.
func _compute_gap(blocks: Array) -> Dictionary:
	if blocks.size() != 2:
		return {}
	var c0 := _world_corners(blocks[0])
	var c1 := _world_corners(blocks[1])
	if c0.size() != 8 or c1.size() != 8:
		return {}
	var best_d := INF
	var j0 := c0[0]
	var j1 := c1[0]
	for a in c0:
		for b in c1:
			var d := Vector2(a.x - b.x, a.z - b.z).length_squared()
			if d < best_d:
				best_d = d
				j0 = a
				j1 = b
	var joint := (j0 + j1) * 0.5

	var far0 := _farthest_xz(c0, joint)
	var far1 := _farthest_xz(c1, joint)

	var y0lo := INF
	var y0hi := -INF
	for c in c0:
		y0lo = minf(y0lo, c.y)
		y0hi = maxf(y0hi, c.y)
	var y1lo := INF
	var y1hi := -INF
	for c in c1:
		y1lo = minf(y1lo, c.y)
		y1hi = maxf(y1hi, c.y)
	# Сначала общая (перекрывающаяся) высота, иначе — объединение.
	var ylo := maxf(y0lo, y1lo)
	var yhi := minf(y0hi, y1hi)
	if yhi - ylo < 0.05:
		ylo = minf(y0lo, y1lo)
		yhi = maxf(y0hi, y1hi)

	var jlo := Vector3(joint.x, ylo, joint.z)
	var alo := Vector3(far0.x, ylo, far0.z)
	var blo := Vector3(far1.x, ylo, far1.z)
	var jhi := Vector3(joint.x, yhi, joint.z)
	var ahi := Vector3(far0.x, yhi, far0.z)
	var bhi := Vector3(far1.x, yhi, far1.z)

	var area := absf((alo.x - jlo.x) * (blo.z - jlo.z)
			- (blo.x - jlo.x) * (alo.z - jlo.z)) * 0.5
	if area < 0.0005:
		return {}
	return {"points": PackedVector3Array([jlo, alo, blo, jhi, ahi, bhi]),
			"area": area}

func _gap_preview_points() -> PackedVector3Array:
	var ids := _selected_block_ids()
	if ids.size() != 2:
		return PackedVector3Array()
	var gm = _game_main()
	if gm == null:
		return PackedVector3Array()
	var blocks := [gm.get_block_by_id(ids[0]), gm.get_block_by_id(ids[1])]
	var gap := _compute_gap(blocks)
	if gap.is_empty():
		return PackedVector3Array()
	return gap["points"]

# ---------------------------------------------------------------- превью

func _update_preview(force: bool) -> void:
	if not visible:
		return
	if not _preview_enabled():
		_selection_label.text = "Preview off"
		clear_preview()
		return
	# ДВА БЛОКА = режим GapFill: показываем треугольный проём, а не копию.
	var gap_pts := _gap_preview_points() if GAPFILL_ENABLED else PackedVector3Array()
	if gap_pts.size() == 6:
		_selection_label.text = "GapFill: 2 blocks selected"
		_status_label.text = "Press Gap Fill to close the gap."
		var gsig := "gap|" + str(gap_pts)
		if force or gsig != _last_sig:
			_last_sig = gsig
			_rebuild_gap_preview(gap_pts)
		return

	var info := _selection_info()
	if info.is_empty():
		_selection_label.text = "Select a block or model"
		_status_label.text = "Each Build adds one rotated copy."
		clear_preview()
		return
	var sel_name := str(info.get("name", "?"))
	if str(info.get("kind", "")) == "entity":
		sel_name += " (whole model)"
	_selection_label.text = "Selection: " + sel_name
	var blocks := _source_blocks(info)
	if blocks.is_empty():
		clear_preview()
		return
	var conn_now = _connector()
	if conn_now != null and _whole_model_check != null:
		_whole_model_check.set_pressed_no_signal(bool(conn_now.get("select_whole_model")))
	var curve: Dictionary
	if _chain_active and _chain_focus_id == _selection_key(info):
		curve = {"pivot": _chain_pivot, "angle": _chain_angle,
				"distance": _front_distance(), "auto": false}
	else:
		curve = _compute_curve(blocks)
	if curve.is_empty():
		clear_preview()
		return
	if _auto_enabled() and curve.has("distance"):
		_set_distance_field(float(curve["distance"]))
	var sig := _signature(info, blocks, curve)
	if not force and sig == _last_sig:
		return
	_last_sig = sig
	_rebuild_preview(blocks, curve)

func _rebuild_gap_preview(points: PackedVector3Array) -> void:
	clear_preview()
	var conn = _connector()
	if conn == null:
		return
	_preview_root = Node3D.new()
	_preview_root.name = "CurveMakerPreview"
	conn.add_child(_preview_root)
	var centroid := Vector3.ZERO
	for p in points:
		centroid += p
	centroid /= float(points.size())
	var local := PackedVector3Array()
	for p in points:
		local.append(p - centroid)
	var ghost := MeshInstance3D.new()
	ghost.mesh = BlockShapes.make_prism_mesh(local)
	ghost.material_override = _get_ghost_material()
	ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_preview_root.add_child(ghost)
	ghost.global_position = centroid

func _signature(info: Dictionary, blocks: Array, curve: Dictionary) -> String:
	var parts: Array = [str(info.get("kind", "")), str(info.get("id", "")),
			str(info.get("ids", [])), str(curve.get("angle", 0.0)),
			str(curve.get("pivot", Vector3.ZERO)), str(_front_distance()),
			str(_auto_enabled()), str(curve.get("distance", 0.0)), str(_rise()),
			str(_pivot_custom()), str(_pivot_override()), str(_pivot_face_mode()),
			str(_flip_axis()), str(_swap_sides()), str(_align_mode()), str(_amount()),
			str(_axis_option.selected if _axis_option != null else 0)]
	for b in blocks:
		parts.append(str(b.get_meta("id", "")) + ":" + str(b.global_transform))
	var cam = builder.get("camera_ref") if builder != null else null
	if cam != null and is_instance_valid(cam):
		parts.append(str(cam.global_transform))
	return "|".join(parts)

func _rebuild_preview(blocks: Array, curve: Dictionary) -> void:
	clear_preview()
	var conn = _connector()
	if conn == null:
		return
	_preview_root = Node3D.new()
	_preview_root.name = "CurveMakerPreview"
	conn.add_child(_preview_root)
	var basis := Basis(_axis_vector(), float(curve["angle"]))
	var pivot: Vector3 = curve["pivot"]
	var mat := _get_ghost_material()
	var ghosts: Array = []
	for b in blocks:
		var ghost := MeshInstance3D.new()
		ghost.mesh = b.mesh
		ghost.material_override = mat
		ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_preview_root.add_child(ghost)
		_apply_curve_transform(b, ghost, pivot, basis)
		ghosts.append(ghost)
	# Маркер пивота: видно, вокруг какой точки реально вращается дуга.
	var marker := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.09
	sphere.height = 0.18
	marker.mesh = sphere
	marker.material_override = _get_pivot_material()
	marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_preview_root.add_child(marker)
	marker.global_position = pivot
	var rise := _rise()
	if absf(rise) > 0.0001:
		for g in ghosts:
			g.global_position.y += rise

func _get_ghost_material() -> StandardMaterial3D:
	if _ghost_material != null:
		return _ghost_material
	_ghost_material = StandardMaterial3D.new()
	_ghost_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ghost_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost_material.albedo_color = Color(0.35, 0.9, 1.0, 0.38)
	_ghost_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_ghost_material.no_depth_test = false
	return _ghost_material

func _get_pivot_material() -> StandardMaterial3D:
	if _pivot_material != null:
		return _pivot_material
	_pivot_material = StandardMaterial3D.new()
	_pivot_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_pivot_material.albedo_color = Color(1.0, 0.65, 0.1)
	_pivot_material.no_depth_test = true
	return _pivot_material

# ---------------------------------------------------------------- постройка

func _build_one() -> void:
	if _angle_edit != null:
		_angle_edit.release_focus()
	if _offset_edit != null:
		_offset_edit.release_focus()
	if _rise_edit != null:
		_rise_edit.release_focus()
	var info := _selection_info()
	if info.is_empty():
		_status_label.text = "Nothing selected."
		return
	var blocks := _source_blocks(info)
	if blocks.is_empty():
		_status_label.text = "Selection has no blocks."
		return
	var key := _selection_key(info)
	var pivot := _chain_pivot
	var angle := _chain_angle
	if not _chain_active or _chain_focus_id != key:
		var curve := _compute_curve(blocks)
		if curve.is_empty():
			_status_label.text = "Cannot compute curve."
			return
		pivot = curve["pivot"]
		angle = float(curve["angle"])
		_chain_pivot = pivot
		_chain_angle = angle
		_chain_focus_id = key
		_chain_active = true
	var gm = _game_main()
	var conn = _connector()
	if gm == null or conn == null:
		return

	if builder.has_method("_push_undo"):
		builder._push_undo("curve build")

	var new_ids: Array = []
	var new_entity_id := ""
	if str(info.get("kind", "")) == "entity":
		if not gm.has_method("duplicate_entity"):
			return
		new_entity_id = str(gm.duplicate_entity(str(info.get("id", "")), true))
		if new_entity_id != "":
			new_ids = gm.get_entity_member_ids(new_entity_id)
	else:
		for raw in info.get("ids", []):
			var nb = conn.duplicate_block(str(raw), true)
			if nb != null and nb.has_meta("id"):
				new_ids.append(str(nb.get_meta("id")))

	if new_ids.is_empty():
		if builder.has_method("_finish_undo"):
			builder._finish_undo()
		_status_label.text = "Nothing to duplicate."
		return

	if gm.has_method("rotate_block_around_pivot"):
		for bid in new_ids:
			gm.rotate_block_around_pivot(str(bid), pivot, angle, _axis_vector())

	var new_nodes: Array = []
	for bid in new_ids:
		var node = gm.get_block_by_id(str(bid))
		if node != null and is_instance_valid(node):
			new_nodes.append(node)
	# Вертикальный шаг (Up/Down): спираль/лестница.
	var rise := _rise()
	if absf(rise) > 0.0001:
		for node in new_nodes:
			node.global_position.y += rise
	# Позиции после snap должны попасть в metadata/Undo.
	for node in new_nodes:
		if gm.has_method("save_block_to_json"):
			gm.save_block_to_json(node)

	if builder.has_method("_finish_undo"):
		builder._finish_undo()

	# Новая копия — текущее выделение: следующее нажатие продолжит цепочку.
	var focus_id := new_entity_id if new_entity_id != "" else str(new_ids[0])
	if builder.has_method("_refresh_entities_in_explorer"):
		builder._refresh_entities_in_explorer()
	if builder.has_method("_update_explorer_blocks"):
		builder._update_explorer_blocks()
	# Для модели выделяем в 3D именно НОВУЮ модель: иначе на следующем
	# Build в Connector остался бы старый блок, и цепочка копировала бы
	# не ту сущность.
	if new_entity_id != "" and builder.has_method("_on_entity_selected"):
		builder._on_entity_selected(new_entity_id)
	elif new_entity_id == "" and conn.has_method("select_block_ids"):
		# Без этого следующий Build в цепочке копировал бы старый блок.
		conn.select_block_ids(new_ids, false)
	var ex = builder.get("my_explorer") if builder != null else null
	if ex != null and ex.has_method("focus_object"):
		ex.focus_object(focus_id)

	_chain_focus_id = _new_selection_key(new_entity_id, new_ids)
	_status_label.text = "Built copy " + str(new_ids.size()) + " block(s)."
	_last_sig = ""
	_update_preview(true)

# ---------------------------------------------------------------- GapFill

func _on_gap_fill() -> void:
	if not GAPFILL_ENABLED:
		return
	var gm = _game_main()
	var conn = _connector()
	if gm == null or conn == null:
		return
	var ids := _selected_block_ids()
	if ids.size() != 2:
		_status_label.text = "Select exactly two blocks."
		return
	var blocks := [gm.get_block_by_id(ids[0]), gm.get_block_by_id(ids[1])]
	var gap := _compute_gap(blocks)
	if gap.is_empty():
		_status_label.text = "No gap between the selected blocks."
		return

	# Цвет/материал — как у первого блока, чтобы заплатка не выделялась.
	var color_html := "#FF8C00"
	var mat_name := "Plastic"
	var meta: Dictionary = gm.get_block_metadata(blocks[0]) if gm.has_method("get_block_metadata") else {}
	if not meta.is_empty():
		color_html = str(meta.get("color", color_html))
		mat_name = str(meta.get("material", mat_name))

	if builder.has_method("_push_undo"):
		builder._push_undo("gap fill")
	var new_block = gm.add_gap_fill_block(gap["points"], color_html, mat_name)
	if new_block == null:
		if builder.has_method("_finish_undo"):
			builder._finish_undo()
		_status_label.text = "Could not create GapFill."
		return
	if builder.has_method("_finish_undo"):
		builder._finish_undo()

	var new_id := str(new_block.get_meta("id", ""))
	if builder.has_method("_update_explorer_blocks"):
		builder._update_explorer_blocks()
	var ex = builder.get("my_explorer") if builder != null else null
	if ex != null and ex.has_method("focus_object"):
		ex.focus_object(new_id)
	if conn.has_method("select_block"):
		conn.select_block(new_id)
	_status_label.text = "Gap filled."
	_last_sig = ""
	_update_preview(true)

# ---------------------------------------------------------------- стили

func _style_button(btn: Button) -> void:
	btn.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	btn.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	btn.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	btn.add_theme_stylebox_override("focus", Stylesheet.button_normal())
	btn.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	btn.add_theme_color_override("font_hover_color", Stylesheet.BUTTON_TEXT_HOVER)
	btn.add_theme_font_size_override("font_size", 11)

func _style_option(opt: OptionButton) -> void:
	opt.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	opt.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	opt.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	opt.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	opt.add_theme_font_size_override("font_size", 11)

func _style_spin(spin: SpinBox) -> void:
	var edit := spin.get_line_edit()
	edit.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	edit.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	edit.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	edit.add_theme_font_size_override("font_size", 11)
