extends VBoxContainer
class_name PropertiesPanel

const Units = preload("res://Units.gd")
const PopupFade = preload("res://PopupFade.gd")

var builder = null
var connector = null

var search_edit: LineEdit
var _scroll: ScrollContainer
var _props_box: VBoxContainer

var color_btn: Button
var _color_popup: PopupPanel = null
var _color_picker: ColorPicker = null
var _current_color := Color.WHITE
var transp_spin: SpinBox
var material_dd: OptionButton
var pos_x: SpinBox
var pos_y: SpinBox
var pos_z: SpinBox
var size_x: SpinBox
var size_y: SpinBox
var size_z: SpinBox
var rot_x: SpinBox
var rot_y: SpinBox
var rot_z: SpinBox

var _last_shown_id = ""

var entity_section: VBoxContainer
var name_edit: LineEdit
var parent_label: Label
var pick_btn: Button
var primary_row: HBoxContainer
var primary_label: Label
var primary_pick_btn: Button
var current_entity_id := ""
var entity_mode := false

var light_section: VBoxContainer
var light_type_dd: OptionButton
var light_range: SpinBox
var light_brightness: SpinBox
var light_color_btn: ColorPickerButton
var light_angle: SpinBox
var light_facing_dd: OptionButton
var light_range_row: HBoxContainer
var light_angle_row: HBoxContainer
var light_rot_x: SpinBox
var light_rot_y: SpinBox
var current_light_id := ""

var lighting_section: VBoxContainer
var lighting_time_spin: SpinBox

var sound_section: VBoxContainer
var sound_path_edit: LineEdit
var sound_volume: SpinBox
var sound_range: SpinBox
var sound_enabled_chk
var sound_looped_chk
var current_sound_id := ""

var text_section: VBoxContainer
var text_edit: LineEdit
var text_face_dd: OptionButton
var text_color_btn: Button
var _text_color_popup: PopupPanel = null
var _text_color_picker: ColorPicker = null
var _text_color_value := Color.WHITE
var text_font_dd: OptionButton
var text_fontsize: SpinBox
var text_bold_chk
var text_align_dd: OptionButton
var text_stretch_chk
var text_autoscale_chk
var text_border_enabled_chk
var text_border_color_btn: Button
var _text_border_color_popup: PopupPanel = null
var _text_border_color_picker: ColorPicker = null
var _text_border_color_value := Color.BLACK
var text_offset: SpinBox
var text_visible_chk
var current_text_id := ""

var click_section: VBoxContainer
var click_left_chk
var click_right_chk
var click_wheel_chk
var click_maxdist: SpinBox
var current_click_id := ""

func init(b):
	builder = b
	set_process(true)
	_build_ui()

func _build_ui():
	add_theme_constant_override("separation", 2)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL

	search_edit = LineEdit.new()
	search_edit.placeholder_text = "Search properties..."
	search_edit.clear_button_enabled = true
	search_edit.set_meta("is_rename_field", true)
	search_edit.custom_minimum_size = Vector2(0, 24)
	search_edit.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	search_edit.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	search_edit.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	search_edit.text_changed.connect(_on_search_changed)
	add_child(search_edit)

	_scroll = ScrollContainer.new()
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	add_child(_scroll)

	_props_box = VBoxContainer.new()
	_props_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_props_box.add_theme_constant_override("separation", 6)
	_scroll.add_child(_props_box)

	_build_entity_section()
	_build_light_section()
	_build_sound_section()
	_build_text_section()
	_build_click_section()
	_build_lighting_section()

	# ===== Appearance =====
	_props_box.add_child(_make_section_title("Appearance"))

	var color_row = HBoxContainer.new()
	var color_label = Label.new()
	color_label.text = "Color"
	color_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	color_row.add_child(color_label)
	# ОБЫЧНАЯ КНОПКА ВМЕСТО ColorPickerButton.
	#
	# ColorPickerButton невозможно заставить не открывать свою палитру: он
	# показывает встроенный popup на любое нажатие, и при
	# embed_subwindows=false это НАТИВНОЕ ОКНО Windows (и краш драйвера,
	# и появление палитры в углу экрана).
	#
	# Обычная Button с цветным фоном ведёт себя предсказуемо: по нажатию
	# открывается наша палитра, встроенных окон нет вовсе.
	color_btn = Button.new()
	color_btn.name = "ColorButton"
	color_btn.custom_minimum_size = Vector2(64, 24)
	color_btn.focus_mode = Control.FOCUS_NONE
	color_btn.tooltip_text = "Pick block color"
	color_btn.pressed.connect(_open_color_palette)
	_style_color_picker_button(color_btn)
	color_row.add_child(color_btn)
	_props_box.add_child(color_row)
	_build_color_popup()

	var transp_row = HBoxContainer.new()
	var transp_label = Label.new()
	transp_label.text = "Transparency"
	transp_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	transp_row.add_child(transp_label)
	transp_spin = SpinBox.new()
	transp_spin.min_value = 0.0
	transp_spin.max_value = 1.0
	transp_spin.step = 0.05
	transp_spin.value_changed.connect(_on_transparency_changed)
	_style_spin(transp_spin)
	transp_row.add_child(transp_spin)
	_props_box.add_child(transp_row)

	# Материал поверхности (Plastic/Concrete/Metal/...): параметры бликов и
	# шероховатости, а ЦВЕТ блока остаётся отдельным параметром выше.
	var mat_row = HBoxContainer.new()
	var mat_label = Label.new()
	mat_label.text = "Material"
	mat_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mat_row.add_child(mat_label)
	material_dd = OptionButton.new()
	material_dd.custom_minimum_size = Vector2(130, 24)
	for m in Materials.LIST:
		material_dd.add_item(m)
	material_dd.item_selected.connect(_on_material_selected)
	_style_option_button(material_dd)
	mat_row.add_child(material_dd)
	_props_box.add_child(mat_row)

	var pos_limit := 1000000000.0
	_props_box.add_child(_make_section_title("Position"))
	pos_x = _make_axis_row("X", _on_pos_changed.bind("X"), -pos_limit, pos_limit, 0.0001, 0.5)
	pos_y = _make_axis_row("Y", _on_pos_changed.bind("Y"), -pos_limit, pos_limit, 0.0001, 0.5)
	pos_z = _make_axis_row("Z", _on_pos_changed.bind("Z"), -pos_limit, pos_limit, 0.0001, 0.5)

	_props_box.add_child(_make_section_title("Size"))
	var size_max := 1000000000.0
	size_x = _make_axis_row("X", _on_size_changed.bind("X"), 0.0001, size_max, 0.0001, 0.05)
	size_y = _make_axis_row("Y", _on_size_changed.bind("Y"), 0.0001, size_max, 0.0001, 0.05)
	size_z = _make_axis_row("Z", _on_size_changed.bind("Z"), 0.0001, size_max, 0.0001, 0.05)

	_props_box.add_child(_make_section_title("Rotation"))
	rot_x = _make_axis_row("X", _on_rot_changed.bind("X"), -360.0, 360.0, 0.01, 15.0, false)
	rot_y = _make_axis_row("Y", _on_rot_changed.bind("Y"), -360.0, 360.0, 0.01, 15.0, false)
	rot_z = _make_axis_row("Z", _on_rot_changed.bind("Z"), -360.0, 360.0, 0.01, 15.0, false)

	_set_enabled(false)

func _make_section_title(text: String) -> Label:
	var l = Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 11)
	l.add_theme_color_override("font_color", Color(0.92, 0.92, 0.92))
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l

func _make_axis_row(axis: String, on_changed: Callable,
		min_v: float = -1000.0, max_v: float = 1000.0, step_v: float = 0.5,
		arrow_v: float = 0.0, show_suffix: bool = true) -> SpinBox:
	var row = HBoxContainer.new()
	var label = Label.new()
	label.text = axis
	label.custom_minimum_size = Vector2(14, 0)
	row.add_child(label)
	var spin = SpinBox.new()
	spin.min_value = min_v
	spin.max_value = max_v
	spin.step = step_v
	# Число знаков после запятой SpinBox выводит ИЗ step: при 0.0001 это
	# ровно 4 знака, поэтому отдельная настройка точности не нужна.
	#
	# suffix задаём только для метровых полей (Position/Size). Поворот
	# измеряется в градусах и подписи не требует.
	if show_suffix:
		spin.suffix = Units.suffix()
	# Стрелки могут ходить крупнее, чем сетка ввода (Range округляет value
	# до step, но 0.5/0.05 кратны 0.0001 — точность ввода сохраняется).
	if arrow_v > 0.0:
		spin.custom_arrow_step = arrow_v
	spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spin.value_changed.connect(on_changed)
	_style_spin(spin)
	row.add_child(spin)
	if _props_box != null:
		_props_box.add_child(row)
	else:
		add_child(row)
	return spin

# ===== Стилизация в тёмной квадратной схеме =====
func _style_spin(spin: SpinBox):
	var line = spin.get_line_edit()
	if line:
		line.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
		line.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
		line.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
		line.add_theme_color_override("font_selected_color", Color(0, 0, 0))
		line.add_theme_color_override("selection_color", Color(0.35, 0.45, 0.7))
		line.add_theme_constant_override("caret_width", 1)
		# ENTER СНИМАЕТ ФОКУС С ВНУТРЕННЕГО LineEdit SpinBox.
		#
		# Это и была причина «Ctrl+D не работает»: у SpinBox есть СКРЫТЫЙ
		# LineEdit с автоименем вида @LineEdit@102. После клика по полю
		# (Sim/Position/Size/Rotation) фокус оставался в нём навсегда,
		# хотя визуально поле неактивно и писать в него нельзя.
		# _is_text_input_focused() возвращал true, и ВСЕ горячие клавиши
		# блокировались.
		line.text_submitted.connect(func(_t): line.release_focus())

func _style_option_button(btn: OptionButton):
	btn.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	btn.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	btn.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	btn.add_theme_stylebox_override("focus", Stylesheet.button_normal())
	btn.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	# Выпадающий список OptionButton - тёмный, без скруглений
	var popup := btn.get_popup()
	if popup:
		popup.add_theme_stylebox_override("panel", Stylesheet.popup_menu_style())
		popup.add_theme_color_override("font_color", Stylesheet.POPUP_TEXT_COLOR)

func _style_color_picker_button(btn: Button):
	btn.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	if btn == color_btn:
		_set_color_button_color(_current_color)
		return
	if btn is ColorPickerButton:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.14, 0.14, 0.14)
		sb.border_color = Color(0.28, 0.28, 0.28)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(0)
		btn.add_theme_stylebox_override("normal", sb)
		var hover := sb.duplicate() as StyleBoxFlat
		hover.bg_color = Color(0.22, 0.22, 0.22)
		hover.border_color = Color(0.38, 0.38, 0.38)
		btn.add_theme_stylebox_override("hover", hover)
		var pressed := sb.duplicate() as StyleBoxFlat
		pressed.bg_color = Color(0.16, 0.16, 0.16)
		pressed.border_color = Color(0.32, 0.32, 0.32)
		btn.add_theme_stylebox_override("pressed", pressed)
		btn.add_theme_stylebox_override("focus", sb)
		btn.custom_minimum_size = Vector2(64, 24)
		return
	var sb2 := StyleBoxFlat.new()
	sb2.bg_color = Color(0.14, 0.14, 0.14)
	sb2.border_color = Color(0.28, 0.28, 0.28)
	sb2.set_border_width_all(1)
	sb2.set_corner_radius_all(0)
	btn.add_theme_stylebox_override("normal", sb2)
	var hover2 := sb2.duplicate() as StyleBoxFlat
	hover2.bg_color = Color(0.22, 0.22, 0.22)
	hover2.border_color = Color(0.38, 0.38, 0.38)
	btn.add_theme_stylebox_override("hover", hover2)
	var pressed2 := sb2.duplicate() as StyleBoxFlat
	pressed2.bg_color = Color(0.16, 0.16, 0.16)
	pressed2.border_color = Color(0.32, 0.32, 0.32)
	btn.add_theme_stylebox_override("pressed", pressed2)
	btn.add_theme_stylebox_override("focus", sb2)


func _set_button_color(btn: Button, c: Color):
	if btn == null or not is_instance_valid(btn):
		return
	var sb := StyleBoxFlat.new()
	sb.bg_color = c
	# Тёмная рамка, чтобы светлый цвет не сливался с панелью
	sb.border_color = Color(0.15, 0.15, 0.15)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(0)
	btn.add_theme_stylebox_override("normal", sb)
	var hover := sb.duplicate() as StyleBoxFlat
	hover.bg_color = c.lightened(0.15)
	btn.add_theme_stylebox_override("hover", hover)
	var pressed := sb.duplicate() as StyleBoxFlat
	pressed.bg_color = c.darkened(0.15)
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_stylebox_override("focus", sb)

# Перекрашивает кнопку цвета блока и запоминает текущий цвет.
func _set_color_button_color(c: Color):
	_current_color = c
	_set_button_color(color_btn, c)

# ===== ПАЛИТРА ЦВЕТА (свой PopupPanel) =====

# Создаёт ПОПАП палитры с ColorPicker ОДИН раз.
#
# Это PopupPanel (всплывающая панель), а НЕ Window: палитра цвета — не
# самостоятельное окно, она нужна «здесь и сейчас» рядом с кнопкой.
#
# В дерево попап добавляется только при открытии (_open_color_palette):
# заранее добавленный PopupPanel мог всплыть сам при пересчёте layout —
# именно это выглядело как «палитра открылась при выделении».
func _build_color_popup():
	_color_popup = PopupPanel.new()
	_color_popup.name = "ColorPalette"
	var pstyle := Stylesheet.popup_window_style()
	if pstyle is StyleBoxFlat:
		(pstyle as StyleBoxFlat).set_corner_radius_all(0)
	_color_popup.add_theme_stylebox_override("panel", pstyle)
	_color_picker = ColorPicker.new()
	_color_picker.edit_alpha = false
	_color_picker.custom_minimum_size = Vector2(260, 320)
	_color_picker.color_changed.connect(_on_palette_color_changed)
	_color_popup.add_child(_color_picker)
	# В дерево НЕ добавляем — это делает _open_color_palette


# Показывает ПОПАП палитры под указанной кнопкой.
#
# Система координат зависит от режима подокон (display/window/subwindows/
# embed_subwindows):
#   * true  — окно встроено в главное, position считается ОТ УГЛА ОКНА;
#   * false — окно нативное, position считается В ЭКРАННЫХ координатах.
# Поэтому режим читается из ProjectSettings, а не хардкодится: иначе
# палитра уезжает ровно на смещение окна на мониторе.
func _show_palette_popup(popup: PopupPanel, btn: Button, want_size: Vector2i) -> void:
	if popup == null or not is_instance_valid(popup):
		return
	if btn == null or not is_instance_valid(btn):
		return

	var embedded := bool(ProjectSettings.get_setting(
			"display/window/subwindows/embed_subwindows", true))
	var win := get_window()
	var origin := Vector2i.ZERO
	var limit := Rect2i(Vector2i.ZERO, Vector2i(1920, 1080))
	if win != null:
		if embedded:
			limit = Rect2i(Vector2i.ZERO, Vector2i(win.size))
		else:
			origin = win.position
			limit = DisplayServer.screen_get_usable_rect(win.current_screen)

	var btn_rect := btn.get_global_rect()
	# Левый НИЖНИЙ угол кнопки — палитра раскрывается под ней
	var target := origin + Vector2i(
			int(btn_rect.position.x),
			int(btn_rect.position.y + btn_rect.size.y + 6))
	# Не влезает справа — прижимаем к правому краю
	if target.x + want_size.x > limit.position.x + limit.size.x:
		target.x = limit.position.x + limit.size.x - want_size.x
	# Не влезает снизу — открываем ВЫШЕ кнопки
	if target.y + want_size.y > limit.position.y + limit.size.y:
		target.y = origin.y + int(btn_rect.position.y) - want_size.y - 6
	if target.x < limit.position.x:
		target.x = limit.position.x
	if target.y < limit.position.y:
		target.y = limit.position.y

	popup.size = want_size
	popup.position = target
	# Попап попадает в дерево только ЗДЕСЬ (см. _build_color_popup):
	# добавленный заранее мог всплыть сам при пересчёте layout.
	if popup.get_parent() == null:
		var host: Node = get_tree().root if get_tree() != null else self
		host.add_child(popup)
	popup.popup()
	# Плавное проявление содержимого палитры. Сама PopupPanel — это Window,
	# и её modulate не действует (см. PopupFade), поэтому анимируются дети:
	# ColorPicker — обычный Control, его прозрачность работает.
	PopupFade.fade_contents(popup)


func _open_color_palette():
	if _color_popup == null or not is_instance_valid(_color_popup):
		_build_color_popup()
	if _color_picker == null or not is_instance_valid(_color_picker):
		return
	# Текущий цвет блока — сразу в палитру, чтобы не выбирать заново
	_color_picker.color = _current_color
	_show_palette_popup(_color_popup, color_btn, Vector2i(280, 360))


# Движение по палитре: применяем цвет сразу (живое обновление блока).
func _on_palette_color_changed(c: Color):
	_set_color_button_color(c)
	_on_color_changed(c)


func _build_text_color_popup(is_border: bool) -> void:
	var popup := PopupPanel.new()
	popup.name = "TextBorderColorPalette" if is_border else "TextColorPalette"
	var pstyle := Stylesheet.popup_window_style()
	if pstyle is StyleBoxFlat:
		(pstyle as StyleBoxFlat).set_corner_radius_all(0)
	popup.add_theme_stylebox_override("panel", pstyle)

	var picker := ColorPicker.new()
	picker.edit_alpha = false
	picker.custom_minimum_size = Vector2(260, 320)
	if is_border:
		picker.color_changed.connect(_on_text_border_palette_changed)
		_text_border_color_popup = popup
		_text_border_color_picker = picker
	else:
		picker.color_changed.connect(_on_text_palette_changed)
		_text_color_popup = popup
		_text_color_picker = picker
	popup.add_child(picker)


func _open_text_color_palette(is_border: bool) -> void:
	var popup: PopupPanel = _text_border_color_popup if is_border else _text_color_popup
	var picker: ColorPicker = _text_border_color_picker if is_border else _text_color_picker
	if popup == null or not is_instance_valid(popup) \
			or picker == null or not is_instance_valid(picker):
		_build_text_color_popup(is_border)
		popup = _text_border_color_popup if is_border else _text_color_popup
		picker = _text_border_color_picker if is_border else _text_color_picker
	var btn: Button = text_border_color_btn if is_border else text_color_btn
	if popup == null or not is_instance_valid(popup) \
			or picker == null or not is_instance_valid(picker) \
			or btn == null or not is_instance_valid(btn):
		return
	picker.color = _text_border_color_value if is_border else _text_color_value
	_show_palette_popup(popup, btn, Vector2i(280, 360))


func _on_text_palette_changed(c: Color) -> void:
	_text_color_value = c
	_set_button_color(text_color_btn, c)
	_on_text_color_changed(c)


func _on_text_border_palette_changed(c: Color) -> void:
	_text_border_color_value = c
	_set_button_color(text_border_color_btn, c)
	_on_text_border_color_changed(c)


# ===== Слежение за выделением =====
func _process(delta):
	# В режиме сущности панель заполняется show_entity_props() вручную —
	# слежение за блоком не мешаем.
	if entity_mode:
		return
	var conn = _resolve_connector()
	if conn == null:
		return
	if not conn.has_method("get_selected_block"):
		return
	var block = conn.get_selected_block()
	var id = ""
	if block != null and is_instance_valid(block) and block.has_meta("id"):
		id = str(block.get_meta("id"))
	if id != _last_shown_id:
		_last_shown_id = id
		_populate(block)
	elif block != null and is_instance_valid(block):
		# Живое обновление позиции/размера/поворота при работе ручками
		_update_pos_live(block)
		_update_size_live(block)
		_update_rot_live(block)

func _resolve_connector():
	if connector != null and is_instance_valid(connector):
		return connector
	if builder == null:
		return null
	if builder.connector_ref != null and is_instance_valid(builder.connector_ref):
		connector = builder.connector_ref
		return connector
	if builder.has_method("_find_connector"):
		connector = builder._find_connector()
		return connector
	return null

func _populate(block):
	if block == null or not is_instance_valid(block):
		# Дефокус: сбрасываем значения, чтобы было видно, что блок не выбран
		if entity_section:
			entity_section.visible = false
		_set_transform_sections_visible(true)
		_reset_values()
		_set_enabled(false)
		return
	_set_enabled(false)
	_set_enabled(true)
	# Обычный блок: трансформы видимы; секция Object (имя+родитель) тоже —
	# пикинг родителя доступен для ВСЕХ объектов.
	entity_mode = false
	_set_transform_sections_visible(true)
	if entity_section:
		entity_section.visible = true
	if name_edit:
		name_edit.editable = true
		# СНИМАЕМ ФОКУС ПРИ ПЕРЕКЛЮЧЕНИИ ОБЪЕКТА.
		#
		# Поле «Name» — обычный LineEdit. После клика по нему фокус
		# оставался навсегда: визуально поле неактивно, писать нельзя, но
		# _is_text_input_focused() возвращал true, и ВСЕ горячие клавиши
		# блокировались. В логе это был @LineEdit@NNN.
		#
		# При выделении ДРУГОГО блока старый фокус ввода бессмыслен —
		# отпускаем его.
		var new_id := str(block.get_meta("id", ""))
		if new_id != _last_shown_id and name_edit.has_focus():
			name_edit.release_focus()
		if block.has_meta("name"):
			name_edit.text = str(block.get_meta("name"))
		var pid := str(block.get_meta("parent_id", ""))
		var pname := ""
		if pid != "" and builder and builder.has_method("_get_game_main"):
			var gm = builder._get_game_main()
			if gm and gm.has_method("get_object_name"):
				pname = gm.get_object_name(pid)
		parent_label.text = pname if pname != "" else "World"
	if pick_btn:
		pick_btn.disabled = false

	# Материал может лежать на инстансе (override — его ставят скрипты
	# MisLua и _apply_properties_to_block) или в самом меше.
	var mat = null
	if block is MeshInstance3D:
		mat = block.get_surface_override_material(0)
	if mat == null and block.mesh and block.mesh.get_surface_count() > 0:
		mat = block.mesh.surface_get_material(0)

	# Цвет/прозрачность: приоритет у МЕТЫ блока (её обновляют
	# _apply_properties_to_block и скрипты MisLua). У запечённого Bricks
	# albedo материала белый (цвет в текстуре) — из материала читаем только
	# как запасной вариант для старых сцен без меты.
	var color_val := Color.WHITE
	var transp_val := 0.0
	if block.has_meta("color"):
		color_val = Color(str(block.get_meta("color")))
	if block.has_meta("transparency"):
		transp_val = float(block.get_meta("transparency"))
	if mat is StandardMaterial3D:
		if not block.has_meta("color"):
			color_val = (mat as StandardMaterial3D).albedo_color
		if not block.has_meta("transparency"):
			transp_val = 1.0 - (mat as StandardMaterial3D).albedo_color.a
	_set_color_button_color(color_val)
	transp_spin.set_value_no_signal(transp_val)

	pos_x.set_value_no_signal(block.position.x)
	pos_y.set_value_no_signal(block.position.y)
	pos_z.set_value_no_signal(block.position.z)

	size_x.set_value_no_signal(block.scale.x)
	size_y.set_value_no_signal(block.scale.y)
	size_z.set_value_no_signal(block.scale.z)

	rot_x.set_value_no_signal(rad_to_deg(block.rotation.x))
	rot_y.set_value_no_signal(rad_to_deg(block.rotation.y))
	rot_z.set_value_no_signal(rad_to_deg(block.rotation.z))

	var mat_idx := Materials.LIST.find(str(block.get_meta("material", "Plastic")))
	if mat_idx < 0:
		mat_idx = 0
	material_dd.select(mat_idx)

# Принудительно перечитать свойства текущего выбранного блока
# (вызывается после изменений из скриптов MisLua).
func refresh_current():
	var conn = _resolve_connector()
	if conn == null or not conn.has_method("get_selected_block"):
		return
	var block = conn.get_selected_block()
	if block != null and is_instance_valid(block):
		var id = str(block.get_meta("id")) if block.has_meta("id") else ""
		_last_shown_id = id
		_populate(block)

# Порог живого обновления. Должен быть МЕНЬШЕ шага полей (0.0001), иначе
# мелкие изменения игнорировались бы и значение «залипало» на старом.
const LIVE_EPS := 0.00001

func _update_pos_live(block):
	if _transform_in_focus():
		return
	if abs(pos_x.value - block.position.x) > LIVE_EPS:
		pos_x.set_value_no_signal(block.position.x)
	if abs(pos_y.value - block.position.y) > LIVE_EPS:
		pos_y.set_value_no_signal(block.position.y)
	if abs(pos_z.value - block.position.z) > LIVE_EPS:
		pos_z.set_value_no_signal(block.position.z)

func _update_size_live(block):
	if _transform_in_focus():
		return
	if abs(size_x.value - block.scale.x) > LIVE_EPS:
		size_x.set_value_no_signal(block.scale.x)
	if abs(size_y.value - block.scale.y) > LIVE_EPS:
		size_y.set_value_no_signal(block.scale.y)
	if abs(size_z.value - block.scale.z) > LIVE_EPS:
		size_z.set_value_no_signal(block.scale.z)

func _update_rot_live(block):
	if _transform_in_focus():
		return
	if abs(rot_x.value - rad_to_deg(block.rotation.x)) > 0.001:
		rot_x.set_value_no_signal(rad_to_deg(block.rotation.x))
	if abs(rot_y.value - rad_to_deg(block.rotation.y)) > 0.001:
		rot_y.set_value_no_signal(rad_to_deg(block.rotation.y))
	if abs(rot_z.value - rad_to_deg(block.rotation.z)) > 0.001:
		rot_z.set_value_no_signal(rad_to_deg(block.rotation.z))

func _transform_in_focus() -> bool:
	for spin in [pos_x, pos_y, pos_z, size_x, size_y, size_z, rot_x, rot_y, rot_z]:
		if spin and spin.get_line_edit() and spin.get_line_edit().has_focus():
			return true
	return false

func _reset_values():
	# Явно обнуляем поля при снятии выделения
	if light_section:
		light_section.visible = false
	if lighting_section:
		lighting_section.visible = false
	if color_btn:
		_set_color_button_color(Color(0.5, 0.5, 0.5))
	if transp_spin:
		transp_spin.set_value_no_signal(0.0)
	if pos_x:
		pos_x.set_value_no_signal(0.0)
	if pos_y:
		pos_y.set_value_no_signal(0.0)
	if pos_z:
		pos_z.set_value_no_signal(0.0)
	if size_x:
		size_x.set_value_no_signal(1.0)
	if size_y:
		size_y.set_value_no_signal(1.0)
	if size_z:
		size_z.set_value_no_signal(1.0)
	if rot_x:
		rot_x.set_value_no_signal(0.0)
	if rot_y:
		rot_y.set_value_no_signal(0.0)
	if rot_z:
		rot_z.set_value_no_signal(0.0)
	if material_dd:
		material_dd.select(0)

func _set_enabled(enabled: bool):
	if color_btn:
		color_btn.disabled = not enabled
	if transp_spin:
		transp_spin.editable = enabled
	if pos_x:
		pos_x.editable = enabled
	if pos_y:
		pos_y.editable = enabled
	if pos_z:
		pos_z.editable = enabled
	if size_x:
		size_x.editable = enabled
	if size_y:
		size_y.editable = enabled
	if size_z:
		size_z.editable = enabled
	if rot_x:
		rot_x.editable = enabled
	if rot_y:
		rot_y.editable = enabled
	if rot_z:
		rot_z.editable = enabled
	if material_dd:
		material_dd.disabled = not enabled

# ===== Применение изменений =====
func _on_color_changed(color: Color):
	_apply_property("color", color.to_html(false))

func _on_transparency_changed(value: float):
	_apply_property("transparency", value)

func _on_pos_changed(value: float, axis: String):
	_apply_property(axis.to_lower(), value)

func _on_size_changed(value: float, axis: String):
	_apply_property("size_" + axis.to_lower(), value)

func _on_rot_changed(value: float, axis: String):
	# Панель работает в градусах; в мете/на ноде — радианы (как в Godot)
	_apply_property("rot_" + axis.to_lower(), deg_to_rad(value))

func _on_material_selected(index: int):
	if index >= 0 and index < Materials.LIST.size():
		_apply_property("material", Materials.LIST[index])

func _apply_property(prop: String, value):
	var conn = _resolve_connector()
	if conn == null:
		return
	if conn.has_method("update_block_property"):
		conn.update_block_property(prop, value)

# ===== Секция Model/Group (имя + родитель) =====

func _build_entity_section():
	entity_section = VBoxContainer.new()
	entity_section.add_theme_constant_override("separation", 4)
	entity_section.add_child(_make_section_title("Object"))

	var name_row = HBoxContainer.new()
	var name_label = Label.new()
	name_label.text = "Name"
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_row.add_child(name_label)
	name_edit = LineEdit.new()
	name_edit.name = "NameField"
	name_edit.custom_minimum_size = Vector2(110, 24)
	# МЕТКА «ЗДЕСЬ ВВОДЯТ ТЕКСТ»: по ней _is_text_input_focused()
	# понимает, что хоткеи надо уступить вводу. Без неё поле считалось
	# обычным и блокировало ВСЕ горячие клавиши после клика.
	name_edit.set_meta("is_rename_field", true)
	name_edit.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	name_edit.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	name_edit.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	name_edit.text_submitted.connect(_on_name_submitted)
	name_row.add_child(name_edit)
	entity_section.add_child(name_row)

	var parent_row = HBoxContainer.new()
	var parent_label_cap = Label.new()
	parent_label_cap.text = "Parent"
	parent_label_cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent_row.add_child(parent_label_cap)
	parent_label = Label.new()
	parent_label.text = "World"
	parent_label.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))
	parent_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent_row.add_child(parent_label)
	pick_btn = Button.new()
	pick_btn.text = "Pick"
	pick_btn.focus_mode = Control.FOCUS_NONE
	pick_btn.tooltip_text = "Click an object (block/model/group) to make it the parent. Esc — cancel."
	pick_btn.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	pick_btn.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	pick_btn.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	pick_btn.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	pick_btn.pressed.connect(_on_pick_parent)
	parent_row.add_child(pick_btn)
	entity_section.add_child(parent_row)

	# ---- PrimaryPart ----
	# «Главный» блок модели (как в Roblox Studio): вокруг его осей
	# поворачивается вся Model/Group. Показывается только у Model/Group.
	primary_row = HBoxContainer.new()
	var pp_cap = Label.new()
	pp_cap.text = "PrimaryPart"
	pp_cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	primary_row.add_child(pp_cap)
	primary_label = Label.new()
	primary_label.text = "—"
	primary_label.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))
	primary_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	primary_row.add_child(primary_label)
	primary_pick_btn = Button.new()
	primary_pick_btn.text = "Pick"
	primary_pick_btn.focus_mode = Control.FOCUS_NONE
	primary_pick_btn.tooltip_text = "Click a block of THIS model to make it the PrimaryPart. Esc — cancel."
	primary_pick_btn.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	primary_pick_btn.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	primary_pick_btn.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	primary_pick_btn.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	primary_pick_btn.pressed.connect(_on_pick_primary)
	primary_row.add_child(primary_pick_btn)
	entity_section.add_child(primary_row)

	entity_section.visible = false
	if _props_box != null:
		_props_box.add_child(entity_section)
	else:
		add_child(entity_section)

# Секция параметров компонента Light (скрыта для блоков/моделей)
func _build_light_section():
	light_section = VBoxContainer.new()
	light_section.add_theme_constant_override("separation", 4)
	light_section.add_child(_make_section_title("Light"))

	var type_row = HBoxContainer.new()
	var type_label = Label.new()
	type_label.text = "Type"
	type_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	type_row.add_child(type_label)
	light_type_dd = OptionButton.new()
	light_type_dd.add_item("Point")
	light_type_dd.add_item("Spot")
	light_type_dd.custom_minimum_size = Vector2(100, 24)
	light_type_dd.item_selected.connect(_on_light_type_selected)
	_style_option_button(light_type_dd)
	type_row.add_child(light_type_dd)
	light_section.add_child(type_row)

	var range_row = HBoxContainer.new()
	var range_label = Label.new()
	range_label.text = "Range"
	range_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	range_row.add_child(range_label)
	light_range = SpinBox.new()
	light_range.min_value = 0.5
	light_range.max_value = 200.0
	light_range.step = 0.5
	light_range.value_changed.connect(_on_light_range_changed)
	_style_spin(light_range)
	range_row.add_child(light_range)
	light_section.add_child(range_row)
	light_range_row = range_row

	var bri_row = HBoxContainer.new()
	var bri_label = Label.new()
	bri_label.text = "Brightness"
	bri_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bri_row.add_child(bri_label)
	light_brightness = SpinBox.new()
	light_brightness.min_value = 0.0
	light_brightness.max_value = 10.0
	light_brightness.step = 0.1
	light_brightness.value_changed.connect(_on_light_brightness_changed)
	_style_spin(light_brightness)
	bri_row.add_child(light_brightness)
	light_section.add_child(bri_row)

	var col_row = HBoxContainer.new()
	var col_label = Label.new()
	col_label.text = "Color"
	col_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col_row.add_child(col_label)
	light_color_btn = ColorPickerButton.new()
	light_color_btn.custom_minimum_size = Vector2(64, 24)
	light_color_btn.edit_alpha = false
	light_color_btn.color_changed.connect(_on_light_color_changed)
	_style_color_picker_button(light_color_btn)
	col_row.add_child(light_color_btn)
	light_section.add_child(col_row)

	var angle_row = HBoxContainer.new()
	var angle_label = Label.new()
	angle_label.text = "Angle"
	angle_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	angle_row.add_child(angle_label)
	light_angle = SpinBox.new()
	light_angle.min_value = 1.0
	light_angle.max_value = 89.0
	light_angle.step = 1.0
	light_angle.value_changed.connect(_on_light_angle_changed)
	_style_spin(light_angle)
	angle_row.add_child(light_angle)
	light_section.add_child(angle_row)
	light_angle_row = angle_row

	# Facing — куда направлен луч Spot (грань объекта, как Face в Roblox):
	# свет следует за поворотом родителя, Facing задаёт локальное направление.
	var facing_row = HBoxContainer.new()
	var facing_label = Label.new()
	facing_label.text = "Facing"
	facing_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	facing_row.add_child(facing_label)
	light_facing_dd = OptionButton.new()
	for f in ["Top", "Bottom", "Front", "Back", "Left", "Right"]:
		light_facing_dd.add_item(f)
	light_facing_dd.custom_minimum_size = Vector2(100, 24)
	light_facing_dd.item_selected.connect(_on_light_facing_selected)
	_style_option_button(light_facing_dd)
	facing_row.add_child(light_facing_dd)
	light_section.add_child(facing_row)

	# Свободный угол: поверх Facing можно наклонить луч на любой градус
	var rot_row := HBoxContainer.new()
	var rot_label := Label.new()
	rot_label.text = "Rot X"
	rot_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rot_row.add_child(rot_label)
	light_rot_x = SpinBox.new()
	light_rot_x.min_value = -90.0
	light_rot_x.max_value = 90.0
	light_rot_x.step = 1.0
	light_rot_x.value_changed.connect(_on_light_rot_x_changed)
	_style_spin(light_rot_x)
	rot_row.add_child(light_rot_x)
	light_section.add_child(rot_row)

	var rot2_row := HBoxContainer.new()
	var rot2_label := Label.new()
	rot2_label.text = "Rot Y"
	rot2_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rot2_row.add_child(rot2_label)
	light_rot_y = SpinBox.new()
	light_rot_y.min_value = -180.0
	light_rot_y.max_value = 180.0
	light_rot_y.step = 1.0
	light_rot_y.value_changed.connect(_on_light_rot_y_changed)
	_style_spin(light_rot_y)
	rot2_row.add_child(light_rot_y)
	light_section.add_child(rot2_row)

	light_section.visible = false
	if _props_box != null:
		_props_box.add_child(light_section)
	else:
		add_child(light_section)

# Секция глобального освещения: время суток (положение солнца)
func _build_lighting_section():
	lighting_section = VBoxContainer.new()
	lighting_section.add_theme_constant_override("separation", 4)
	lighting_section.add_child(_make_section_title("Lighting"))

	var time_row = HBoxContainer.new()
	var time_label = Label.new()
	time_label.text = "Time Of Day"
	time_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	time_row.add_child(time_label)
	lighting_time_spin = SpinBox.new()
	lighting_time_spin.min_value = 0.0
	lighting_time_spin.max_value = 24.0
	lighting_time_spin.step = 0.25
	lighting_time_spin.suffix = " h"
	lighting_time_spin.tooltip_text = "Время суток в часах (0-24). 12 — полдень, солнце в зените."
	lighting_time_spin.value_changed.connect(_on_lighting_time_changed)
	_style_spin(lighting_time_spin)
	time_row.add_child(lighting_time_spin)
	lighting_section.add_child(time_row)

	lighting_section.visible = false
	if _props_box != null:
		_props_box.add_child(lighting_section)
	else:
		add_child(lighting_section)

# Секция параметров компонента Sound (скрыта для блоков/моделей)
func _build_sound_section():
	sound_section = VBoxContainer.new()
	sound_section.add_theme_constant_override("separation", 4)
	sound_section.add_child(_make_section_title("Sound"))

	# Path: относительный путь в проекте + кнопка выбора файла
	var path_row = HBoxContainer.new()
	var path_label = Label.new()
	path_label.text = "Path"
	path_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	path_row.add_child(path_label)
	sound_path_edit = LineEdit.new()
	sound_path_edit.custom_minimum_size = Vector2(150, 24)
	sound_path_edit.set_meta("is_rename_field", true)
	sound_path_edit.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	sound_path_edit.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	sound_path_edit.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	sound_path_edit.text_submitted.connect(_on_sound_path_submitted)
	path_row.add_child(sound_path_edit)
	var browse_btn = Button.new()
	browse_btn.text = "Browse"
	browse_btn.focus_mode = Control.FOCUS_NONE
	browse_btn.tooltip_text = "Choose a sound file from disk (wav/ogg/mp3). It is copied into the project folder."
	browse_btn.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	browse_btn.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	browse_btn.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	browse_btn.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	browse_btn.pressed.connect(_on_sound_browse)
	path_row.add_child(browse_btn)
	sound_section.add_child(path_row)

	# Volume: громкость 0..1
	var vol_row = HBoxContainer.new()
	var vol_label = Label.new()
	vol_label.text = "Volume"
	vol_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vol_row.add_child(vol_label)
	sound_volume = SpinBox.new()
	sound_volume.min_value = 0.0
	sound_volume.max_value = 1.0
	sound_volume.step = 0.05
	sound_volume.value_changed.connect(_on_sound_volume_changed)
	_style_spin(sound_volume)
	vol_row.add_child(sound_volume)
	sound_section.add_child(vol_row)

	# Range: дальность слышимости в метрах
	var range_row = HBoxContainer.new()
	var range_label = Label.new()
	range_label.text = "Range"
	range_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	range_row.add_child(range_label)
	sound_range = SpinBox.new()
	sound_range.min_value = 0.0
	sound_range.max_value = 500.0
	sound_range.step = 1.0
	sound_range.tooltip_text = "Distance in meters (0 = heard everywhere)"
	sound_range.value_changed.connect(_on_sound_range_changed)
	_style_spin(sound_range)
	range_row.add_child(sound_range)
	sound_section.add_child(range_row)

	# Enabled / Looped
	var en_row = HBoxContainer.new()
	var en_label = Label.new()
	en_label.text = "Enabled"
	en_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	en_row.add_child(en_label)
	sound_enabled_chk = preload("res://SnapCheck.gd").new()
	sound_enabled_chk.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if sound_enabled_chk.has_signal("toggled"):
		sound_enabled_chk.toggled.connect(_on_sound_enabled_toggled)
	en_row.add_child(sound_enabled_chk)
	sound_section.add_child(en_row)

	var lp_row = HBoxContainer.new()
	var lp_label = Label.new()
	lp_label.text = "Looped"
	lp_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lp_row.add_child(lp_label)
	sound_looped_chk = preload("res://SnapCheck.gd").new()
	sound_looped_chk.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if sound_looped_chk.has_signal("toggled"):
		sound_looped_chk.toggled.connect(_on_sound_looped_toggled)
	lp_row.add_child(sound_looped_chk)
	sound_section.add_child(lp_row)

	# Кнопки Play/Stop для быстрой проверки в редакторе
	var play_row = HBoxContainer.new()
	var play_btn = Button.new()
	play_btn.text = "▶ Play"
	play_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	play_btn.focus_mode = Control.FOCUS_NONE
	play_btn.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	play_btn.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	play_btn.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	play_btn.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	play_btn.pressed.connect(_on_sound_play_pressed)
	play_row.add_child(play_btn)
	var stop_btn = Button.new()
	stop_btn.text = "■ Stop"
	stop_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stop_btn.focus_mode = Control.FOCUS_NONE
	stop_btn.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	stop_btn.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	stop_btn.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	stop_btn.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	stop_btn.pressed.connect(_on_sound_stop_pressed)
	play_row.add_child(stop_btn)
	sound_section.add_child(play_row)

	sound_section.visible = false
	if _props_box != null:
		_props_box.add_child(sound_section)
	else:
		add_child(sound_section)

# Секция параметров компонента TextLabel (скрыта для блоков/моделей)
func _build_text_section():
	text_section = VBoxContainer.new()
	text_section.add_theme_constant_override("separation", 4)
	text_section.add_child(_make_section_title("TextLabel"))

	# Text: строка подписи
	var text_row = HBoxContainer.new()
	var text_label = Label.new()
	text_label.text = "Text"
	text_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_row.add_child(text_label)
	text_edit = LineEdit.new()
	text_edit.custom_minimum_size = Vector2(150, 24)
	text_edit.set_meta("is_rename_field", true)
	text_edit.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	text_edit.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	text_edit.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	text_edit.text_submitted.connect(_on_text_text_submitted)
	text_row.add_child(text_edit)
	text_section.add_child(text_row)

	# Face: к какой грани прикреплена
	var face_row = HBoxContainer.new()
	var face_label = Label.new()
	face_label.text = "Face"
	face_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	face_row.add_child(face_label)
	text_face_dd = OptionButton.new()
	for f in ["Top", "Bottom", "Front", "Back", "Left", "Right"]:
		text_face_dd.add_item(f)
	text_face_dd.custom_minimum_size = Vector2(100, 24)
	text_face_dd.item_selected.connect(_on_text_face_selected)
	_style_option_button(text_face_dd)
	face_row.add_child(text_face_dd)
	text_section.add_child(face_row)

	# Color: цвет текста
	var col_row = HBoxContainer.new()
	var col_label = Label.new()
	col_label.text = "Color"
	col_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col_row.add_child(col_label)
	text_color_btn = Button.new()
	text_color_btn.name = "TextColorButton"
	text_color_btn.custom_minimum_size = Vector2(64, 24)
	text_color_btn.focus_mode = Control.FOCUS_NONE
	text_color_btn.tooltip_text = "Pick text color"
	text_color_btn.pressed.connect(_open_text_color_palette.bind(false))
	_style_color_picker_button(text_color_btn)
	_set_button_color(text_color_btn, _text_color_value)
	col_row.add_child(text_color_btn)
	text_section.add_child(col_row)

	# Font: семейство шрифта
	var font_row = HBoxContainer.new()
	var font_lbl = Label.new()
	font_lbl.text = "Font"
	font_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	font_row.add_child(font_lbl)
	text_font_dd = OptionButton.new()
	for f in ["Default", "Mono", "Serif", "Handwritten", "Arial"]:
		text_font_dd.add_item(f)
	text_font_dd.custom_minimum_size = Vector2(100, 24)
	text_font_dd.item_selected.connect(_on_text_font_selected)
	_style_option_button(text_font_dd)
	font_row.add_child(text_font_dd)
	text_section.add_child(font_row)

	# FontSize: размер шрифта
	var fs_row = HBoxContainer.new()
	var fs_label = Label.new()
	fs_label.text = "Font Size"
	fs_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fs_row.add_child(fs_label)
	text_fontsize = SpinBox.new()
	text_fontsize.min_value = 8
	text_fontsize.max_value = 512
	text_fontsize.step = 1
	text_fontsize.value_changed.connect(_on_text_fontsize_changed)
	_style_spin(text_fontsize)
	fs_row.add_child(text_fontsize)
	text_section.add_child(fs_row)

	# Bold
	var bold_row = HBoxContainer.new()
	var bold_label = Label.new()
	bold_label.text = "Bold"
	bold_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bold_row.add_child(bold_label)
	text_bold_chk = preload("res://SnapCheck.gd").new()
	text_bold_chk.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if text_bold_chk.has_signal("toggled"):
		text_bold_chk.toggled.connect(_on_text_bold_toggled)
	bold_row.add_child(text_bold_chk)
	text_section.add_child(bold_row)

	# Align
	var align_row = HBoxContainer.new()
	var align_label = Label.new()
	align_label.text = "Align"
	align_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	align_row.add_child(align_label)
	text_align_dd = OptionButton.new()
	for a in ["Left", "Center", "Right"]:
		text_align_dd.add_item(a)
	text_align_dd.custom_minimum_size = Vector2(100, 24)
	text_align_dd.item_selected.connect(_on_text_align_selected)
	_style_option_button(text_align_dd)
	align_row.add_child(text_align_dd)
	text_section.add_child(align_row)

	# Stretch
	var str_row = HBoxContainer.new()
	var str_label = Label.new()
	str_label.text = "Stretch"
	str_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	str_row.add_child(str_label)
	text_stretch_chk = preload("res://SnapCheck.gd").new()
	text_stretch_chk.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if text_stretch_chk.has_signal("toggled"):
		text_stretch_chk.toggled.connect(_on_text_stretch_toggled)
	str_row.add_child(text_stretch_chk)
	text_section.add_child(str_row)

	# AutoScale
	var asc_row = HBoxContainer.new()
	var asc_label = Label.new()
	asc_label.text = "AutoScale"
	asc_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	asc_row.add_child(asc_label)
	text_autoscale_chk = preload("res://SnapCheck.gd").new()
	text_autoscale_chk.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if text_autoscale_chk.has_signal("toggled"):
		text_autoscale_chk.toggled.connect(_on_text_autoscale_toggled)
	asc_row.add_child(text_autoscale_chk)
	text_section.add_child(asc_row)

	# Border
	var bor_row = HBoxContainer.new()
	var bor_label = Label.new()
	bor_label.text = "Border"
	bor_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bor_row.add_child(bor_label)
	text_border_enabled_chk = preload("res://SnapCheck.gd").new()
	text_border_enabled_chk.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if text_border_enabled_chk.has_method("set_checked"):
		text_border_enabled_chk.set_checked(true)
	elif text_border_enabled_chk.has_method("set_pressed"):
		text_border_enabled_chk.set_pressed(true)
	if text_border_enabled_chk.has_signal("toggled"):
		text_border_enabled_chk.toggled.connect(_on_text_border_enabled_toggled)
	bor_row.add_child(text_border_enabled_chk)
	text_section.add_child(bor_row)

	# Border Color
	var borc_row = HBoxContainer.new()
	var borc_label = Label.new()
	borc_label.text = "Border Color"
	borc_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	borc_row.add_child(borc_label)
	text_border_color_btn = Button.new()
	text_border_color_btn.name = "TextBorderColorButton"
	text_border_color_btn.custom_minimum_size = Vector2(64, 24)
	text_border_color_btn.focus_mode = Control.FOCUS_NONE
	text_border_color_btn.tooltip_text = "Pick border color"
	text_border_color_btn.pressed.connect(_open_text_color_palette.bind(true))
	_style_color_picker_button(text_border_color_btn)
	_set_button_color(text_border_color_btn, _text_border_color_value)
	borc_row.add_child(text_border_color_btn)
	text_section.add_child(borc_row)

	# Offset: отступ от грани
	var off_row = HBoxContainer.new()
	var off_label = Label.new()
	off_label.text = "Offset"
	off_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	off_row.add_child(off_label)
	text_offset = SpinBox.new()
	text_offset.min_value = 0.0
	text_offset.max_value = 10.0
	text_offset.step = 0.05
	text_offset.value_changed.connect(_on_text_offset_changed)
	_style_spin(text_offset)
	off_row.add_child(text_offset)
	text_section.add_child(off_row)

	# Visible
	var vis_row = HBoxContainer.new()
	var vis_label = Label.new()
	vis_label.text = "Visible"
	vis_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vis_row.add_child(vis_label)
	text_visible_chk = preload("res://SnapCheck.gd").new()
	text_visible_chk.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if text_visible_chk.has_signal("toggled"):
		text_visible_chk.toggled.connect(_on_text_visible_toggled)
	vis_row.add_child(text_visible_chk)
	text_section.add_child(vis_row)

	text_section.visible = false
	if _props_box != null:
		_props_box.add_child(text_section)
	else:
		add_child(text_section)

# Секция параметров компонента ClickDetector (скрыта для блоков/моделей)
func _build_click_section():
	click_section = VBoxContainer.new()
	click_section.add_theme_constant_override("separation", 4)
	click_section.add_child(_make_section_title("ClickDetector"))

	click_left_chk = _make_check_row(click_section, "Left Click")
	if click_left_chk != null and click_left_chk.has_signal("toggled"):
		click_left_chk.toggled.connect(_on_click_left_toggled)
	click_right_chk = _make_check_row(click_section, "Right Click")
	if click_right_chk != null and click_right_chk.has_signal("toggled"):
		click_right_chk.toggled.connect(_on_click_right_toggled)
	click_wheel_chk = _make_check_row(click_section, "Wheel Click")
	if click_wheel_chk != null and click_wheel_chk.has_signal("toggled"):
		click_wheel_chk.toggled.connect(_on_click_wheel_toggled)

	var md_row = HBoxContainer.new()
	var md_label = Label.new()
	md_label.text = "Max Distance"
	md_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	md_row.add_child(md_label)
	click_maxdist = SpinBox.new()
	click_maxdist.min_value = 1.0
	click_maxdist.max_value = 500.0
	click_maxdist.step = 1.0
	click_maxdist.tooltip_text = "From how far a click still counts (meters)"
	click_maxdist.value_changed.connect(_on_click_maxdist_changed)
	_style_spin(click_maxdist)
	md_row.add_child(click_maxdist)
	click_section.add_child(md_row)

	click_section.visible = false
	if _props_box != null:
		_props_box.add_child(click_section)
	else:
		add_child(click_section)

# Вспомогательный ряд «Имя : SnapCheck» для секций
func _make_check_row(parent_box: VBoxContainer, caption: String) -> Control:
	var row = HBoxContainer.new()
	var lbl = Label.new()
	lbl.text = caption
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(lbl)
	var chk = preload("res://SnapCheck.gd").new()
	chk.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(chk)
	parent_box.add_child(row)
	return chk

# Чекбоксы в свойствах заменены на SnapCheck (кастомный стиль)

# Показать свойства раздела Lighting (клик по "Lighting" в Explorer)
func show_lighting_props(time: float):
	current_entity_id = ""
	current_light_id = ""
	current_sound_id = ""
	current_text_id = ""
	current_click_id = ""
	entity_mode = false
	if entity_section:
		entity_section.visible = false
	_set_transform_sections_visible(false)
	_hide_component_sections("")
	if lighting_time_spin:
		lighting_time_spin.set_value_no_signal(clampf(time, 0.0, 24.0))
	if lighting_section:
		lighting_section.visible = true

# Изменение времени суток: двигаем солнце и сохраняем в проект
func _on_lighting_time_changed(v: float):
	var conn = _resolve_connector()
	if conn and conn.has_method("set_time_of_day"):
		conn.set_time_of_day(v)

# Показать свойства компонента Light (сущность типа Light)
func show_light_props(entity_id: String, data: Dictionary):
	current_entity_id = entity_id
	current_light_id = entity_id
	current_sound_id = ""
	current_text_id = ""
	current_click_id = ""
	entity_mode = true
	_hide_component_sections("")
	if lighting_section:
		lighting_section.visible = false
	name_edit.text = str(data.get("Name", "Light"))
	name_edit.editable = true
	pick_btn.disabled = false
	parent_label.text = _parent_name_for(str(data.get("ParentId", "")))
	entity_section.visible = true
	# У источника света PrimaryPart быть не может — прячем строку
	_hide_primary_row()
	_set_transform_sections_visible(false)
	var ltype := str(data.get("LightType", "Point"))
	light_type_dd.select(1 if ltype == "Spot" else 0)
	light_range.set_value_no_signal(float(data.get("Range", 10.0)))
	light_brightness.set_value_no_signal(float(data.get("Brightness", 2.0)))
	light_color_btn.color = Color(str(data.get("Color", "#FFFFFF")))
	light_angle.set_value_no_signal(float(data.get("Angle", 89.0)))
	light_angle.visible = ltype == "Spot"
	if light_range_row:
		# Directional убран: Range нужен обоим оставшимся типам (Point/Spot)
		light_range_row.visible = true
	if light_angle_row:
		light_angle_row.visible = ltype == "Spot"
	if light_rot_x:
		light_rot_x.set_value_no_signal(float(data.get("RotX", 0.0)))
		light_rot_x.visible = ltype != "Point"
	if light_rot_y:
		light_rot_y.set_value_no_signal(float(data.get("RotY", 0.0)))
		light_rot_y.visible = ltype != "Point"
	if light_facing_dd:
		var idx := ["Top", "Bottom", "Front", "Back", "Left", "Right"].find(
			str(data.get("Facing", "Top")))
		if idx < 0:
			idx = 0
		light_facing_dd.select(idx)
		light_facing_dd.visible = ltype != "Point"
	light_section.visible = true

# Показать свойства компонента Sound (сущность типа Sound)
func show_sound_props(entity_id: String, data: Dictionary):
	current_entity_id = entity_id
	current_sound_id = entity_id
	entity_mode = true
	_hide_component_sections("sound")
	name_edit.text = str(data.get("Name", "Sound"))
	name_edit.editable = true
	pick_btn.disabled = false
	parent_label.text = _parent_name_for(str(data.get("ParentId", "")))
	entity_section.visible = true
	_hide_primary_row()
	_set_transform_sections_visible(false)
	sound_path_edit.text = str(data.get("Path", ""))
	sound_volume.set_value_no_signal(float(data.get("Volume", 1.0)))
	sound_range.set_value_no_signal(float(data.get("Range", 30.0)))
	if sound_enabled_chk is Control and sound_enabled_chk.has_method("set_checked"):
		sound_enabled_chk.set_checked(bool(data.get("Enabled", true)))
	elif "button_pressed" in sound_enabled_chk:
		sound_enabled_chk.button_pressed = bool(data.get("Enabled", true))
	if sound_looped_chk is Control and sound_looped_chk.has_method("set_checked"):
		sound_looped_chk.set_checked(bool(data.get("Looped", false)))
	elif "button_pressed" in sound_looped_chk:
		sound_looped_chk.button_pressed = bool(data.get("Looped", false))
	sound_section.visible = true

# Показать свойства компонента TextLabel (сущность типа TextLabel)
func show_text_props(entity_id: String, data: Dictionary):
	current_entity_id = entity_id
	current_text_id = entity_id
	entity_mode = true
	_hide_component_sections("text")
	name_edit.text = str(data.get("Name", "TextLabel"))
	name_edit.editable = true
	pick_btn.disabled = false
	parent_label.text = _parent_name_for(str(data.get("ParentId", "")))
	entity_section.visible = true
	_hide_primary_row()
	_set_transform_sections_visible(false)
	text_edit.text = str(data.get("Text", "Text"))
	var face_idx := ["Top", "Bottom", "Front", "Back", "Left", "Right"].find(
			str(data.get("Face", "Top")))
	text_face_dd.select(face_idx if face_idx >= 0 else 0)
	_text_color_value = MisLuaAPI.parse_color(str(data.get("Color", "#FFFFFF")))
	_set_button_color(text_color_btn, _text_color_value)
	var fnt := str(data.get("Font", "default")).to_lower()
	var font_idx := ["default", "mono", "serif", "hand", "arial"].find(fnt)
	if font_idx < 0 and fnt == "ariel":
		font_idx = 4
	text_font_dd.select(font_idx if font_idx >= 0 and text_font_dd.item_count > 0 else 0)
	text_fontsize.set_value_no_signal(float(data.get("FontSize", 48)))
	if text_bold_chk is Control and text_bold_chk.has_method("set_checked"):
		text_bold_chk.set_checked(bool(data.get("Bold", false)))
	elif "button_pressed" in text_bold_chk:
		text_bold_chk.button_pressed = bool(data.get("Bold", false))
	if text_align_dd:
		var tal := str(data.get("Align", "Center"))
		var tidx := ["Left", "Center", "Right"].find(tal)
		if tidx < 0:
			tidx = 1
		text_align_dd.select(tidx)
	if text_stretch_chk != null:
		var sv := bool(data.get("Stretch", false))
		if text_stretch_chk.has_method("set_checked"):
			text_stretch_chk.set_checked(sv)
		elif text_stretch_chk.has_method("set_pressed"):
			text_stretch_chk.set_pressed(sv)
	if text_autoscale_chk != null:
		var av := bool(data.get("AutoScale", false))
		if text_autoscale_chk.has_method("set_checked"):
			text_autoscale_chk.set_checked(av)
		elif text_autoscale_chk.has_method("set_pressed"):
			text_autoscale_chk.set_pressed(av)
	var ben := bool(data.get("BorderEnabled", true))
	if text_border_enabled_chk != null:
		if text_border_enabled_chk.has_method("set_checked"):
			text_border_enabled_chk.set_checked(ben)
		elif text_border_enabled_chk.has_method("set_pressed"):
			text_border_enabled_chk.set_pressed(ben)
	if text_border_color_btn:
		_text_border_color_value = MisLuaAPI.parse_color(
				str(data.get("BorderColor", "#000000")))
		_set_button_color(text_border_color_btn, _text_border_color_value)
	text_offset.set_value_no_signal(float(data.get("Offset", 0.1)))
	if text_visible_chk is Control and text_visible_chk.has_method("set_checked"):
		text_visible_chk.set_checked(bool(data.get("Visible", true)))
	elif "button_pressed" in text_visible_chk:
		text_visible_chk.button_pressed = bool(data.get("Visible", true))
	text_section.visible = true

# Показать свойства компонента ClickDetector (сущность типа ClickDetector)
func show_click_props(entity_id: String, data: Dictionary):
	current_entity_id = entity_id
	current_click_id = entity_id
	entity_mode = true
	_hide_component_sections("click")
	name_edit.text = str(data.get("Name", "ClickDetector"))
	name_edit.editable = true
	pick_btn.disabled = false
	parent_label.text = _parent_name_for(str(data.get("ParentId", "")))
	entity_section.visible = true
	_hide_primary_row()
	_set_transform_sections_visible(false)
	if click_left_chk is Control and click_left_chk.has_method("set_checked"):
		click_left_chk.set_checked(bool(data.get("LeftClick", true)))
	elif "button_pressed" in click_left_chk:
		click_left_chk.button_pressed = bool(data.get("LeftClick", true))
	if click_right_chk is Control and click_right_chk.has_method("set_checked"):
		click_right_chk.set_checked(bool(data.get("RightClick", true)))
	elif "button_pressed" in click_right_chk:
		click_right_chk.button_pressed = bool(data.get("RightClick", true))
	if click_wheel_chk is Control and click_wheel_chk.has_method("set_checked"):
		click_wheel_chk.set_checked(bool(data.get("WheelClick", false)))
	elif "button_pressed" in click_wheel_chk:
		click_wheel_chk.button_pressed = bool(data.get("WheelClick", false))
	click_maxdist.set_value_no_signal(float(data.get("MaxDistance", 50.0)))
	click_section.visible = true

func _hide_component_sections(keep: String) -> void:
	if lighting_section:
		lighting_section.visible = false
	if light_section:
		light_section.visible = false
	if sound_section:
		sound_section.visible = keep == "sound"
	if text_section:
		text_section.visible = keep == "text"
	if click_section:
		click_section.visible = keep == "click"

# ---------- Sound: обработчики ----------

func _apply_sound_prop(prop: String, value):
	if current_sound_id == "":
		return
	var conn = _resolve_connector()
	if conn and conn.has_method("update_sound_property"):
		conn.update_sound_property(current_sound_id, prop, value)

func _on_sound_path_submitted(new_path: String):
	_apply_sound_prop("Path", new_path.strip_edges())

func _on_sound_volume_changed(v: float):
	_apply_sound_prop("Volume", v)

func _on_sound_range_changed(v: float):
	_apply_sound_prop("Range", v)

func _on_sound_enabled_toggled(on: bool):
	_apply_sound_prop("Enabled", on)

func _on_sound_looped_toggled(on: bool):
	_apply_sound_prop("Looped", on)

func _on_sound_play_pressed():
	var conn = _resolve_connector()
	if conn and conn.has_method("sound_play"):
		conn.sound_play(current_sound_id)

func _on_sound_stop_pressed():
	var conn = _resolve_connector()
	if conn and conn.has_method("sound_stop"):
		conn.sound_stop(current_sound_id)

# Выбор звукового файла: копируется в папку проекта, путь пишется в Path
func _on_sound_browse():
	var conn = _resolve_connector()
	if conn == null:
		return
	var gm: Object = null
	if conn.has_method("get_game_main"):
		gm = conn.get_game_main()
	var dlg := FileDialog.new()
	dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dlg.access = FileDialog.ACCESS_FILESYSTEM
	dlg.add_filter("*.wav,*.ogg,*.mp3", "Sounds (wav/ogg/mp3)")
	dlg.title = "Choose Sound"
	dlg.use_native_dialog = true
	add_child(dlg)
	dlg.file_selected.connect(func(path: String):
		var rel := ""
		if gm != null and gm.has_method("import_sound_file"):
			rel = str(gm.import_sound_file(path))
		if rel == "":
			# Импорт не удался: проект не сохранён (нет папки рядом с .mbproj)
			# или выбран не wav/ogg/mp3. Подскажем в консоль и в поле.
			var pp := ""
			if gm != null and gm.has_method("get_project_path"):
				pp = str(gm.get_project_path())
			print("🔊 Sound import failed: format must be wav/ogg/mp3 and the ",
					"project must be saved (Ctrl+S). Project path now: ", pp)
			sound_path_edit.text = "— (import failed — save project first)"
			return
		_apply_sound_prop("Path", rel)
		sound_path_edit.text = rel)
	dlg.popup_centered(Vector2i(700, 480))

# ---------- TextLabel: обработчики ----------

func _apply_text_prop(prop: String, value):
	if current_text_id == "":
		return
	var conn = _resolve_connector()
	if conn and conn.has_method("update_text_property"):
		conn.update_text_property(current_text_id, prop, value)

func _on_text_text_submitted(new_text: String):
	_apply_text_prop("Text", new_text)

func _on_text_face_selected(idx: int):
	var faces := ["Top", "Bottom", "Front", "Back", "Left", "Right"]
	if idx >= 0 and idx < faces.size():
		_apply_text_prop("Face", faces[idx])

func _on_text_color_changed(c: Color):
	_apply_text_prop("Color", c.to_html(false))

func _on_text_font_selected(idx: int):
	var fonts := ["default", "mono", "serif", "hand", "arial"]
	if idx >= 0 and idx < fonts.size():
		_apply_text_prop("Font", fonts[idx])

func _on_text_fontsize_changed(v: float):
	_apply_text_prop("FontSize", int(v))

func _on_text_bold_toggled(on: bool):
	_apply_text_prop("Bold", on)

func _on_text_align_selected(index: int) -> void:
	if text_align_dd == null:
		return
	_apply_text_prop("Align", str(text_align_dd.get_item_text(index)))

func _on_text_stretch_toggled(on: bool) -> void:
	_apply_text_prop("Stretch", on)

func _on_text_autoscale_toggled(on: bool) -> void:
	_apply_text_prop("AutoScale", on)

func _on_text_border_enabled_toggled(on: bool) -> void:
	_apply_text_prop("BorderEnabled", on)

func _on_text_border_color_changed(c: Color) -> void:
	_apply_text_prop("BorderColor", c.to_html(false))

func _on_text_offset_changed(v: float):
	_apply_text_prop("Offset", v)

func _on_text_visible_toggled(on: bool):
	_apply_text_prop("Visible", on)

# ---------- ClickDetector: обработчики ----------

func _apply_click_prop(prop: String, value):
	if current_click_id == "":
		return
	var conn = _resolve_connector()
	if conn and conn.has_method("update_click_property"):
		conn.update_click_property(current_click_id, prop, value)

func _on_click_left_toggled(on: bool):
	_apply_click_prop("LeftClick", on)

func _on_click_right_toggled(on: bool):
	_apply_click_prop("RightClick", on)

func _on_click_wheel_toggled(on: bool):
	_apply_click_prop("WheelClick", on)

func _on_click_maxdist_changed(v: float):
	_apply_click_prop("MaxDistance", v)

func _parent_name_for(pid: String) -> String:
	if pid == "":
		return "World"
	var conn = _resolve_connector()
	if conn and conn.has_method("get_game_main"):
		var gm = conn.get_game_main()
		if gm and gm.has_method("get_object_name"):
			var n = gm.get_object_name(pid)
			return n if n != "" else "World"
	return "World"

func _apply_light_prop(prop: String, value):
	if current_light_id == "":
		return
	var conn = _resolve_connector()
	if conn and conn.has_method("update_light_property"):
		conn.update_light_property(current_light_id, prop, value)
	# Живое обновление индикатора дальности в 3D-вьюпорте
	if builder and builder.has_method("_refresh_light_gizmo"):
		builder._refresh_light_gizmo(current_light_id)

func _on_light_type_selected(idx: int):
	var t := "Point" if idx == 0 else "Spot"
	_apply_light_prop("LightType", t)
	light_angle.visible = t == "Spot"
	if light_range_row:
		light_range_row.visible = true
	if light_angle_row:
		light_angle_row.visible = t == "Spot"
	if light_rot_x:
		light_rot_x.visible = t != "Point"
	if light_rot_y:
		light_rot_y.visible = t != "Point"
	if light_facing_dd:
		light_facing_dd.visible = t != "Point"

func _on_light_facing_selected(idx: int):
	var facings := ["Top", "Bottom", "Front", "Back", "Left", "Right"]
	if idx >= 0 and idx < facings.size():
		_apply_light_prop("Facing", facings[idx])

func _on_light_range_changed(v: float):
	_apply_light_prop("Range", v)

func _on_light_brightness_changed(v: float):
	_apply_light_prop("Brightness", v)

func _on_light_color_changed(c: Color):
	_apply_light_prop("Color", c.to_html(false))

func _on_light_angle_changed(v: float):
	_apply_light_prop("Angle", v)

func _on_light_rot_x_changed(v: float):
	_apply_light_prop("RotX", v)

func _on_light_rot_y_changed(v: float):
	_apply_light_prop("RotY", v)

# Показать свойства сущности Model/Group (скрываем трансформы блоков)
func show_entity_props(entity_id: String, name: String, parent_name: String):
	current_entity_id = entity_id
	entity_mode = true
	name_edit.text = name
	name_edit.editable = true
	pick_btn.disabled = false
	parent_label.text = parent_name if parent_name != "" else "World"
	entity_section.visible = true
	_hide_component_sections("")
	_set_transform_sections_visible(false)
	# Строка PrimaryPart видна только у Model/Group: берём сущность из GameMain,
	# чтобы узнать её Type и текущий PrimaryPart.
	var conn = _resolve_connector()
	if conn and conn.has_method("get_game_main"):
		var gm = conn.get_game_main()
		if gm and gm.has_method("get_entity"):
			_update_primary_row(gm.get_entity(entity_id))

# Показать свойства блока (прямой вызов из Explorer при выборе).
# Не зависит от слежения в _process, которое может быть заблокировано
# entity_mode после выбора сущности.
func show_block_props(block):
	if block == null or not is_instance_valid(block):
		return
	var bid := str(block.get_meta("id", ""))
	if bid != "":
		_last_shown_id = bid
	entity_mode = false
	current_entity_id = ""
	current_sound_id = ""
	current_text_id = ""
	current_click_id = ""
	_hide_component_sections("")
	if light_section:
		light_section.visible = false
	if lighting_section:
		lighting_section.visible = false
	# У обычного блока PrimaryPart не бывает — строка скрыта
	_hide_primary_row()
	_populate(block)

func _set_multi_mode(count: int):
	if count > 1:
		entity_mode = true
		_hide_component_sections("")
		if light_section:
			light_section.visible = false
		if lighting_section:
			lighting_section.visible = false
		_set_transform_sections_visible(false)
		if entity_section:
			entity_section.visible = true
		_hide_primary_row()
		if name_edit:
			name_edit.text = str(count) + " objects selected"
			name_edit.editable = false
		if parent_label:
			parent_label.text = ""
		if pick_btn:
			pick_btn.disabled = true
	else:
		entity_mode = false
		if entity_section:
			entity_section.visible = false
		if name_edit:
			name_edit.editable = true
		if pick_btn:
			pick_btn.disabled = false
		_set_transform_sections_visible(true)
		refresh_current()


func _set_transform_sections_visible(v: bool):
	for c in get_children():
		if c == search_edit or c == _scroll:
			continue
		if c == entity_section or c == lighting_section or c == light_section \
				or c == sound_section or c == text_section or c == click_section:
			continue
		c.visible = v
	if _props_box != null:
		for c in _props_box.get_children():
			if c == entity_section or c == lighting_section or c == light_section \
					or c == sound_section or c == text_section or c == click_section:
				continue
			if c is Label and c.text in ["Appearance", "Position", "Size", "Rotation"]:
				c.visible = v
			else:
				c.visible = v

func _on_name_submitted(new_name: String):
	var name := new_name.strip_edges()
	if name == "" or builder == null:
		return
	if entity_mode:
		if builder.has_method("_on_entity_rename_inline"):
			builder._on_entity_rename_inline(current_entity_id, name)
	else:
		var conn = _resolve_connector()
		if conn and conn.has_method("get_selected_block"):
			var block = conn.get_selected_block()
			if block and builder.has_method("_get_game_main"):
				var gm = builder._get_game_main()
				if gm and gm.has_method("rename_block"):
					gm.rename_block(block, name)
				if builder.has_method("_update_explorer_blocks"):
					builder._update_explorer_blocks()

func _on_pick_parent():
	if builder == null or not builder.has_method("_start_parent_pick"):
		return
	var target_id := ""
	if entity_mode:
		target_id = current_entity_id
	else:
		var conn = _resolve_connector()
		if conn and conn.has_method("get_selected_id"):
			target_id = conn.get_selected_id()
	if target_id != "":
		builder._start_parent_pick(target_id)

# Выбор PrimaryPart: клик по блоку ВНУТРИ этой модели сделает его главным.
func _on_pick_primary():
	# PrimaryPart есть только у Model/Group
	if not entity_mode or current_entity_id == "":
		return
	if builder == null or not builder.has_method("_start_primary_pick"):
		return
	builder._start_primary_pick(current_entity_id)

# Показать/скрыть строку PrimaryPart и обновить её значение.
# У блока и у Light строки нет — PrimaryPart только у Model/Group.
func _update_primary_row(data: Dictionary) -> void:
	if primary_row == null:
		return
	var t := str(data.get("Type", ""))
	var is_model := t == "Model" or t == "Group"
	primary_row.visible = is_model
	if not is_model:
		return
	var pid := str(data.get("PrimaryPart", ""))
	if primary_label == null:
		return
	if pid == "":
		# PrimaryPart по умолчанию НЕ задан — действия идут через центр
		# модели. Раньше здесь писалось «(авто: первый блок)», но fallback
		# на первый блок убран: центр считается по габаритам всех блоков.
		primary_label.text = "—  (центр модели)"
	else:
		# Показываем ИМЯ блока, а не его id — так понятнее
		var shown := pid
		var conn = _resolve_connector()
		if conn and conn.has_method("get_game_main"):
			var gm = conn.get_game_main()
			if gm and gm.has_method("get_object_name"):
				var n = gm.get_object_name(pid)
				if n != "":
					shown = n
		primary_label.text = shown

# Скрыть строку PrimaryPart (у блоков и источников света её быть не должно).
func _hide_primary_row() -> void:
	if primary_row != null:
		primary_row.visible = false


func _on_search_changed(query: String) -> void:
	var q := query.strip_edges().to_lower()
	_filter_container_children(_props_box, q)

func _filter_container_children(container: Control, q: String) -> bool:
	if container == null:
		return false
	var any_visible := false
	for child in container.get_children():
		if not (child is Control):
			continue
		var c := child as Control
		if c == search_edit or c == _scroll:
			continue
		
		if c is VBoxContainer or c is HBoxContainer:
			var matched: bool = _node_matches_query(c, q)
			var children_matched: bool = _filter_container_children(c, q)
			c.visible = (q == "" or matched or children_matched)
			if c.visible:
				any_visible = true
		elif c is Label:
			var matched: bool = (q == "" or (c as Label).text.to_lower().contains(q))
			c.visible = matched
			if matched:
				any_visible = true
		else:
			c.visible = (q == "" or _node_matches_query(c, q))
			if c.visible:
				any_visible = true
	return any_visible

func _node_matches_query(node: Node, q: String) -> bool:
	if q == "":
		return true
	var stack := [node]
	while not stack.is_empty():
		var n = stack.pop_back()
		if n is Label and n.text.to_lower().contains(q):
			return true
		if n is Button and n.text.to_lower().contains(q):
			return true
		if n is LineEdit and (n.text.to_lower().contains(q) or n.placeholder_text.to_lower().contains(q)):
			return true
		for ch in n.get_children():
			stack.append(ch)
	return false
