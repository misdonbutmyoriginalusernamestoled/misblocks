# EditorMenu.gd
# Верхнее меню (File, Edit, View, Add, Help, Test), стили кнопок/попапов, тултипы и список недавних проектов.
class_name EditorMenu
extends RefCounted

const PopupFade = preload("res://PopupFade.gd")

# Анимация подсветки кнопок при наведении; меню и попапы показываются сразу.
const RECENT_CFG := "user://recent_projects.cfg"

var builder: Node = null
var _recent_projects: Array = []
var _recent_menu: PopupMenu = null
var _account_btn: MenuButton = null
var _account_popup: PopupMenu = null
var _account_studio_menu: PopupMenu = null

func _init(p_builder: Node = null) -> void:
	builder = p_builder

# ==================== ТУЛТИПЫ ====================

func apply_tooltip_theme() -> void:
	if builder == null:
		return
	var tree := builder.get_tree()
	if tree == null:
		return
	var theme: Theme = tree.root.theme
	if theme == null:
		theme = Theme.new()
		tree.root.theme = theme
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.10, 0.10, 0.11, 1.0)
	sb.border_color = Color(0.34, 0.34, 0.37, 1.0)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(0)
	sb.content_margin_left = 6
	sb.content_margin_right = 6
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	theme.set_stylebox("panel", "TooltipPanel", sb)
	theme.set_color("font_color", "TooltipLabel", Color(1, 1, 1, 1))
	theme.set_font_size("font_size", "TooltipLabel", 11)
	print("💬 Tooltip theme applied (square, opaque)")

func load_icon(file_name: String) -> Texture2D:
	var path = "res://icons/" + file_name + ".svg"
	if ResourceLoader.exists(path):
		return load(path)
	return null

func add_menu_item(popup: PopupMenu, icon_name: String, label: String, id: int, accel: int = 0) -> void:
	var icon = load_icon(icon_name)
	popup.add_icon_item(icon, label, id, accel)

func create_tool_button(text: String, icon_name: String, toggle: bool = false) -> Button:
	var btn = Button.new()
	btn.toggle_mode = toggle
	btn.custom_minimum_size = Vector2(52, 56)
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	btn.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	btn.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	btn.add_theme_stylebox_override("focus", Stylesheet.button_normal())
	
	var vbox = VBoxContainer.new()
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.set_anchors_preset(Control.PRESET_FULL_RECT)
	vbox.offset_left = 2
	vbox.offset_right = -2
	vbox.offset_top = 2
	vbox.offset_bottom = -2
	
	var icon = TextureRect.new()
	icon.texture = load_icon(icon_name)
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.custom_minimum_size = Vector2(26, 26)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	
	var label = Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 10)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	
	vbox.add_child(icon)
	vbox.add_child(label)
	btn.add_child(vbox)
	PopupFade.install_button_hover_anim(btn)
	return btn

func make_menu_button(label: String) -> MenuButton:
	var btn := MenuButton.new()
	btn.text = label
	btn.switch_on_hover = true
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(0, 22)
	btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	btn.add_theme_stylebox_override("normal", Stylesheet.menu_button_style())
	btn.add_theme_stylebox_override("hover", Stylesheet.menu_button_style(true, false))
	btn.add_theme_stylebox_override("pressed", Stylesheet.menu_button_style(false, true))
	btn.add_theme_stylebox_override("focus", Stylesheet.menu_button_style())
	btn.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	btn.add_theme_color_override("font_hover_color", Stylesheet.BUTTON_TEXT_HOVER)
	btn.add_theme_color_override("font_pressed_color", Stylesheet.BUTTON_TEXT_HOVER)
	btn.add_theme_font_size_override("font_size", 12)
	return btn

func style_popup_menu(popup: PopupMenu) -> void:
	popup.add_theme_stylebox_override("panel", Stylesheet.popup_menu_style())
	popup.add_theme_stylebox_override("normal", Stylesheet.popup_item_normal())
	popup.add_theme_stylebox_override("hover", Stylesheet.popup_item_hover())
	popup.add_theme_stylebox_override("pressed", Stylesheet.popup_item_pressed())
	popup.add_theme_stylebox_override("separator", Stylesheet.popup_separator())
	popup.add_theme_color_override("font_color", Stylesheet.POPUP_TEXT_COLOR)
	popup.add_theme_constant_override("icon_max_width", 20)
	popup.add_theme_constant_override("icon_max_height", 20)

# ==================== СОЗДАНИЕ МЕНЮ ====================

func create_menus() -> void:
	if builder == null:
		return
	var layout = builder.layout
	if layout == null:
		return
	for child in layout.top_bar_container.get_children():
		child.queue_free()
	
	# ФАБРИКА ПУНКТОВ МЕНЮ.
	#
	# Раньше каждый пункт (File/Edit/Test) создавался вручную и у каждого
	# свой набор стилей. Из-за этого они стояли с разной высотой и
	# отступами. Теперь один помощник — одинаковый вид у всех.
	var file_btn = make_menu_button("File")
	
	var file_popup = file_btn.get_popup()
	style_popup_menu(file_popup)
	# Плавное появление уже подключено в make_menu_button().
	add_menu_item(file_popup, "add", "New Project", 0, KEY_N | KEY_MASK_CTRL)
	add_menu_item(file_popup, "open", "Open Project...", 1, KEY_O | KEY_MASK_CTRL)
	file_popup.add_separator()
	# Сохранение — Alt+Ctrl+S (по запросу пользователя)
	add_menu_item(file_popup, "save", "Save Project", 3, KEY_S | KEY_MASK_CTRL | KEY_MASK_ALT)
	add_menu_item(file_popup, "save", "Save Project As...", 4, KEY_S | KEY_MASK_CTRL | KEY_MASK_SHIFT)
	file_popup.add_separator()
	# Recent Projects — подменю с последними открытыми файлами
	_recent_menu = PopupMenu.new()
	_recent_menu.name = "Recent"
	_recent_menu.id_pressed.connect(builder._on_recent_project_pressed)
	file_popup.add_child(_recent_menu)
	file_popup.add_submenu_item("Recent Projects", "Recent")
	file_popup.about_to_popup.connect(rebuild_recent_menu)
	file_popup.add_separator()
	file_popup.add_item("Exit", 6)

	# ---- Account menu: аккаунт, Team Create и меню Studio ----
	_account_btn = make_menu_button("Not signed in ▾")
	_account_btn.name = "AccountButton"
	_account_btn.tooltip_text = "Account, Team Create and Studio menu"
	_account_popup = _account_btn.get_popup()
	style_popup_menu(_account_popup)
	add_menu_item(_account_popup, "remove", "Log Out", 0)
	add_menu_item(_account_popup, "save", "Team Create...", 1)
	_account_studio_menu = PopupMenu.new()
	_account_studio_menu.name = "StudioMenu"
	style_popup_menu(_account_studio_menu)
	add_menu_item(_account_studio_menu, "folder", "Studio Window...", 0)
	_account_studio_menu.add_separator()
	add_menu_item(_account_studio_menu, "save", "Publish Current Project...", 1)
	add_menu_item(_account_studio_menu, "open", "New Game...", 2)
	_account_studio_menu.add_separator()
	_account_studio_menu.add_item("Open misblocks.ru", 3)
	_account_studio_menu.id_pressed.connect(builder._on_studio_menu_pressed)
	_account_popup.add_child(_account_studio_menu)
	_account_popup.add_submenu_item("Menu", "StudioMenu")
	_account_popup.id_pressed.connect(_on_account_popup_id)
	
	var edit_btn = make_menu_button("Edit")
	var edit_popup = edit_btn.get_popup()
	style_popup_menu(edit_popup)
	add_menu_item(edit_popup, "undo", "Undo", 0, KEY_Z | KEY_MASK_CTRL)
	add_menu_item(edit_popup, "redo", "Redo", 1, KEY_Y | KEY_MASK_CTRL)
	edit_popup.add_separator()
	edit_popup.add_item("Settings...", 10)
	
	var test_btn = make_menu_button("Test/Debug")
	
	var test_popup = test_btn.get_popup()
	style_popup_menu(test_popup)
	add_menu_item(test_popup, "play", "Play Game", 0, KEY_F5)
	test_popup.add_item("Output", 1)

	# Cosmetics: accessory mannequin and publishing to the site catalogue.
	var cosmetics_btn = make_menu_button("Cosmetics")
	cosmetics_btn.name = "CosmeticsButton"
	cosmetics_btn.tooltip_text = "Mannequin and custom accessory publishing"
	var cosmetics_popup = cosmetics_btn.get_popup()
	style_popup_menu(cosmetics_popup)
	cosmetics_popup.add_check_item("Mannequin", 0)
	cosmetics_popup.add_item("Publish Accessory...", 1)
	cosmetics_popup.about_to_popup.connect(builder._on_cosmetics_menu_about_to_popup.bind(cosmetics_popup))
	cosmetics_popup.id_pressed.connect(builder._on_cosmetics_menu_pressed)
	
	# Режим Select: простое выделение + драг блока мышью. Активен по умолчанию.
	var select_btn = create_tool_button("Select", "select", true)
	select_btn.button_pressed = true
	select_btn.pressed.connect(builder._on_select_toggle)

	# Рспользуем move_icon.svg - move.svg не импортировался (valid=false),
	# а файл под новым именем Godot импортирует с чистого листа.
	var move_btn = create_tool_button("Move", "move_icon", true)
	move_btn.pressed.connect(builder._on_move_toggle)
	
	var resize_btn = create_tool_button("Resize", "resize", true)
	resize_btn.pressed.connect(builder._on_resize_toggle)
	
	var rotate_btn = create_tool_button("Rotate", "rotate", true)
	rotate_btn.pressed.connect(builder._on_rotate_toggle)

	# Split-кнопка "Add ▾" в группе INSERT: основная часть добавляет куб,
	# стрелочка открывает меню выбора формы.
	var add_box = HBoxContainer.new()
	add_box.add_theme_constant_override("separation", 0)
	
	var add_cube_btn = create_tool_button("Add", "add", false)
	add_cube_btn.pressed.connect(builder._on_add_cube_pressed)
	add_box.add_child(add_cube_btn)
	
	var add_menu_btn = MenuButton.new()
	add_menu_btn.text = "▾"
	add_menu_btn.custom_minimum_size = Vector2(20, 56)
	add_menu_btn.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	add_menu_btn.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	add_menu_btn.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	var add_popup = add_menu_btn.get_popup()
	style_popup_menu(add_popup)
	for shape in builder.ADD_SHAPES:
		add_popup.add_icon_item(load_icon(shape.to_lower()), shape)
	add_popup.id_pressed.connect(builder._on_add_shape_selected)
	add_box.add_child(add_menu_btn)
	
	# ===== МЕНЮ (первая строка - меню-бар) =====
	layout.top_bar_container.add_child(file_btn)
	layout.top_bar_container.add_child(edit_btn)
	layout.top_bar_container.add_child(test_btn)
	layout.top_bar_container.add_child(cosmetics_btn)
	var account_spacer := Control.new()
	account_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	layout.top_bar_container.add_child(account_spacer)
	layout.top_bar_container.add_child(_account_btn)
	
	# ===== ТУЛБАР ИНСТРУМЕНТОВ (вторая строка) =====
	var group_font_size = 10
	var group_color = Color(0.85, 0.85, 0.85)
	
	# Группа Edit: заголовок СВЕРХУ, кнопки ниже
	var edit_group = VBoxContainer.new()
	edit_group.alignment = BoxContainer.ALIGNMENT_CENTER
	var edit_label = Label.new()
	edit_label.text = "Edit"
	edit_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	edit_label.add_theme_font_size_override("font_size", group_font_size)
	edit_label.add_theme_color_override("font_color", group_color)
	edit_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	edit_group.add_child(edit_label)
	var edit_buttons = HBoxContainer.new()
	edit_buttons.add_theme_constant_override("separation", 2)
	edit_buttons.add_child(select_btn)
	edit_buttons.add_child(move_btn)
	edit_buttons.add_child(resize_btn)
	edit_buttons.add_child(rotate_btn)
	edit_group.add_child(edit_buttons)
	
	# Группа Insert: Add + стрелка
	var insert_group = VBoxContainer.new()
	insert_group.alignment = BoxContainer.ALIGNMENT_CENTER
	var insert_label = Label.new()
	insert_label.text = "Insert"
	insert_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	insert_label.add_theme_font_size_override("font_size", group_font_size)
	insert_label.add_theme_color_override("font_color", group_color)
	insert_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	insert_group.add_child(insert_label)
	insert_group.add_child(add_box)
	
	# Разделитель: почти во всю высоту панели, с небольшим зазором сверху/снизу
	var sep_tools = VSeparator.new()
	sep_tools.custom_minimum_size = Vector2(2, 76)
	sep_tools.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	
	# ===== ГРУППА SNAP (после Edit, между двумя разделителями) =====
	var snap_group = VBoxContainer.new()
	snap_group.alignment = BoxContainer.ALIGNMENT_CENTER
	var snap_label = Label.new()
	snap_label.text = "Snap"
	snap_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	snap_label.add_theme_font_size_override("font_size", group_font_size)
	snap_label.add_theme_color_override("font_color", group_color)
	snap_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	snap_group.add_child(snap_label)
	
	# СЕТКА 3×2: колонки выравниваются АВТОМАТИЧЕСКИ, поэтому поле градусов
	# стоит ровно под полем сантиметров, а подписи единиц — друг под другом.
	#
	# ШИРИНЫ КОЛОНОК ЗАДАЮТСЯ ЯВНО (галочка 20, поле 56, единица 22): без
	# этого GridContainer растягивал колонки по самому широкому ребёнку, и
	# вторая строка («15 °») оказывалась уже первой — сетка выглядела
	# сбитой.
	var snap_grid = GridContainer.new()
	snap_grid.columns = 3
	snap_grid.add_theme_constant_override("h_separation", 4)
	snap_grid.add_theme_constant_override("v_separation", 3)
	snap_grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER

	# ---- Строка 1: галочка Snap | шаг перемещения | единица ----
	var snap_check = SnapCheck.new()
	snap_check.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	snap_check.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	snap_check.custom_minimum_size = Vector2(20, 20)
	snap_check.toggled.connect(builder._on_grid_snap_toggled)
	snap_grid.add_child(snap_check)

	var snap_value = LineEdit.new()
	snap_value.text = "50"
	snap_value.custom_minimum_size = Vector2(builder.SNAP_FIELD_W, builder.SNAP_FIELD_H)
	snap_value.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	snap_value.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	snap_value.max_length = 6
	snap_value.alignment = HORIZONTAL_ALIGNMENT_CENTER
	snap_value.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	snap_value.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	snap_value.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	snap_value.add_theme_color_override("caret_color", Stylesheet.BUTTON_TEXT)
	snap_value.add_theme_font_size_override("font_size", 10)
	# Только цифры: недопустимые клавиши перехватываются в gui_input
	snap_value.gui_input.connect(builder._on_snap_value_gui_input)
	snap_value.text_changed.connect(builder._on_grid_snap_value_changed)
	# ENTER СНИМАЕТ ФОКУС (иначе поле блокирует все хоткеи).
	snap_value.text_submitted.connect(builder._on_snap_field_submitted.bind(snap_value))
	snap_grid.add_child(snap_value)

	var snap_unit = Label.new()
	snap_unit.text = "cm"
	snap_unit.custom_minimum_size = Vector2(builder.SNAP_UNIT_W, 0)
	snap_unit.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	snap_unit.add_theme_font_size_override("font_size", 10)
	snap_unit.add_theme_color_override("font_color", group_color)
	snap_unit.mouse_filter = Control.MOUSE_FILTER_IGNORE
	snap_unit.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	snap_grid.add_child(snap_unit)

	# ---- Строка 2: галочка Snap для ПОВОРОТА | шаг угла | градусы ----
	#
	# Раньше здесь стояла пустая заглушка: у поворота не было своего
	# переключателя, и снап угла применялся всегда — независимо от галочки
	# перемещения. Теперь у Rotate СВОЯ галочка, как у Snap для Move.
	var rot_snap_check = SnapCheck.new()
	rot_snap_check.set_checked(builder.rot_snap_enabled)
	rot_snap_check.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rot_snap_check.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	rot_snap_check.custom_minimum_size = Vector2(20, 20)
	rot_snap_check.toggled.connect(builder._on_rot_snap_toggled)
	snap_grid.add_child(rot_snap_check)

	builder.rot_snap_value = LineEdit.new()
	builder.rot_snap_value.text = "15"
	builder.rot_snap_value.custom_minimum_size = Vector2(builder.SNAP_FIELD_W, builder.SNAP_FIELD_H)
	builder.rot_snap_value.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	builder.rot_snap_value.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	builder.rot_snap_value.max_length = 4
	builder.rot_snap_value.alignment = HORIZONTAL_ALIGNMENT_CENTER
	builder.rot_snap_value.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	builder.rot_snap_value.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	builder.rot_snap_value.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	builder.rot_snap_value.add_theme_color_override("caret_color", Stylesheet.BUTTON_TEXT)
	builder.rot_snap_value.add_theme_font_size_override("font_size", 10)
	builder.rot_snap_value.gui_input.connect(builder._on_rot_snap_gui_input)
	builder.rot_snap_value.text_changed.connect(builder._on_rot_snap_changed)
	# ENTER СНИМАЕТ ФОКУС.
	#
	# Без этого поле «залипало» после ввода: текста там уже нет, писать
	# нельзя, но фокус остаётся на LineEdit — и _is_text_input_focused()
	# блокирует ВСЕ горячие клавиши (Ctrl+D, Delete, Ctrl+R...).
	builder.rot_snap_value.text_submitted.connect(builder._on_snap_field_submitted.bind(builder.rot_snap_value))
	snap_grid.add_child(builder.rot_snap_value)

	var rot_unit = Label.new()
	rot_unit.text = "°"
	rot_unit.add_theme_font_size_override("font_size", 10)
	rot_unit.add_theme_color_override("font_color", group_color)
	rot_unit.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rot_unit.custom_minimum_size = Vector2(builder.SNAP_UNIT_W, 0)
	rot_unit.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	rot_unit.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	snap_grid.add_child(rot_unit)

	snap_group.add_child(snap_grid)

	# ===== ГРУППА WHOLE MODEL (сразу под Snap) =====
	var wm_group = VBoxContainer.new()
	wm_group.alignment = BoxContainer.ALIGNMENT_CENTER
	var wm_label = Label.new()
	wm_label.text = "Whole Model"
	wm_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	wm_label.add_theme_font_size_override("font_size", group_font_size)
	wm_label.add_theme_color_override("font_color", group_color)
	wm_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wm_group.add_child(wm_label)
	var wm_row = HBoxContainer.new()
	wm_row.alignment = BoxContainer.ALIGNMENT_CENTER
	wm_row.custom_minimum_size = Vector2(0, 56)
	wm_row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var wm_check = SnapCheck.new()
	wm_check.set_checked(builder.select_whole_model)
	wm_check.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	wm_check.toggled.connect(builder._on_model_select_toggle)
	wm_row.add_child(wm_check)
	wm_group.add_child(wm_row)

	# Разделитель между Snap и Insert
	var sep_snap = VSeparator.new()
	sep_snap.custom_minimum_size = Vector2(2, 76)
	sep_snap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	
	# ===== ГРУППА OTHER TOOLS (Group/Ungroup/Add Element) =====
	var other_group = VBoxContainer.new()
	other_group.alignment = BoxContainer.ALIGNMENT_CENTER
	var other_label = Label.new()
	other_label.text = "Other Tools"
	other_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	other_label.add_theme_font_size_override("font_size", group_font_size)
	other_label.add_theme_color_override("font_color", group_color)
	other_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	other_group.add_child(other_label)
	var other_row = HBoxContainer.new()
	other_row.add_theme_constant_override("separation", 2)
	other_row.alignment = BoxContainer.ALIGNMENT_CENTER

	# Group (split): основная кнопка + стрелка ▾ с «Group to Folder»
	var grp_box = HBoxContainer.new()
	grp_box.add_theme_constant_override("separation", 0)
	var grp_btn = create_tool_button("Group", "group", false)
	grp_btn.pressed.connect(builder._on_group_pressed)
	grp_box.add_child(grp_btn)
	var grp_menu_btn = MenuButton.new()
	grp_menu_btn.text = "▾"
	grp_menu_btn.custom_minimum_size = Vector2(20, 56)
	grp_menu_btn.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	grp_menu_btn.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	grp_menu_btn.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	var grp_popup = grp_menu_btn.get_popup()
	style_popup_menu(grp_popup)
	grp_popup.add_icon_item(load_icon("folder"), "Group to Folder", 1, KEY_G | KEY_MASK_CTRL | KEY_MASK_SHIFT)
	grp_popup.id_pressed.connect(builder._on_group_menu_pressed)
	grp_box.add_child(grp_menu_btn)
	other_row.add_child(grp_box)

	var ungroup_btn = create_tool_button("Ungroup", "ungroup", false)
	ungroup_btn.pressed.connect(builder._on_ungroup_pressed)
	other_row.add_child(ungroup_btn)

	# Curve Maker: копия выделенного блока/модели, повёрнутая на заданный
	# угол вокруг боковой грани. Один Build = одна копия; новая копия
	# становится выделенной, поэтому следующее нажатие продолжает дугу.
	var curve_btn = create_tool_button("Curve", "rotate", false)
	curve_btn.tooltip_text = "Curve Maker: build a rotated copy of the selected block/model"
	curve_btn.pressed.connect(builder._open_curve_maker)
	other_row.add_child(curve_btn)

	# GapFill: закрывает проём между двумя выделенными блоками треугольником.
	# Функция скрыта (код оставлен на будущее), чтобы не мешать Curve.
	var gap_btn = create_tool_button("GapFill", "add", false)
	gap_btn.tooltip_text = "GapFill: select exactly two blocks to close the gap between them"
	gap_btn.pressed.connect(builder._gap_fill_selected)
	gap_btn.visible = false
	other_row.add_child(gap_btn)

	# Add Element: меню форм + Script / Model / Group
	var add_elem_btn = MenuButton.new()
	add_elem_btn.text = "Add Element"
	add_elem_btn.icon = load_icon("add")
	add_elem_btn.custom_minimum_size = Vector2(96, 56)
	add_elem_btn.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	add_elem_btn.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	add_elem_btn.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	add_elem_btn.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	# Рконка внутри кнопки — не больше 20px (текстура 64px иначе раздует её)
	add_elem_btn.add_theme_constant_override("icon_max_width", 20)
	add_elem_btn.add_theme_constant_override("icon_max_height", 20)
	var ae_popup = add_elem_btn.get_popup()
	style_popup_menu(ae_popup)
	for i in builder.ADD_SHAPES.size():
		ae_popup.add_icon_item(load_icon(builder.ADD_SHAPES[i].to_lower()), builder.ADD_SHAPES[i], builder.AE_BASE + i)
	ae_popup.add_separator()
	ae_popup.add_icon_item(load_icon("script"), "Script", builder.AE_SCRIPT)
	# Тип сущности только Model: Group убран, его роль выполняет Model.
	ae_popup.add_icon_item(load_icon("model"), "Model", builder.AE_MODEL)
	ae_popup.add_icon_item(load_icon("light"), "Light", builder.AE_LIGHT)
	# Компоненты, прикрепляемые к блоку/модели
	ae_popup.add_icon_item(load_icon("sound"), "Sound", builder.AE_SOUND)
	ae_popup.add_icon_item(load_icon("textlabel"), "TextLabel", builder.AE_TEXT)
	ae_popup.add_icon_item(load_icon("clickdetector"), "ClickDetector", builder.AE_CLICK)
	ae_popup.add_icon_item(load_icon("clickdetector"), "TouchDetector", builder.AE_TOUCH)
	ae_popup.add_icon_item(load_icon("decal"), "Decal", builder.AE_DECAL)
	ae_popup.add_icon_item(load_icon("physicsmove"), "PhysicsMove", builder.AE_PHYSICSMOVE)
	ae_popup.add_icon_item(load_icon("weld"), "Weld", builder.AE_WELD)
	ae_popup.add_icon_item(load_icon("value"), "Value", builder.AE_VALUE)
	ae_popup.id_pressed.connect(builder._on_add_element_selected)
	other_row.add_child(add_elem_btn)

	other_group.add_child(other_row)

	var sculpt_group = VBoxContainer.new()
	sculpt_group.alignment = BoxContainer.ALIGNMENT_CENTER
	var sculpt_label = Label.new()
	sculpt_label.text = "Sculpting"
	sculpt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sculpt_label.add_theme_font_size_override("font_size", group_font_size)
	sculpt_label.add_theme_color_override("font_color", group_color)
	sculpt_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sculpt_group.add_child(sculpt_label)
	var sculpt_row = HBoxContainer.new()
	sculpt_row.add_theme_constant_override("separation", 2)
	sculpt_row.alignment = BoxContainer.ALIGNMENT_CENTER
	var union_btn = create_tool_button("Union", "union", false)
	union_btn.pressed.connect(builder._sculpt_union)
	sculpt_row.add_child(union_btn)
	var negate_btn = create_tool_button("Negate", "negate", false)
	negate_btn.pressed.connect(builder._sculpt_negate)
	sculpt_row.add_child(negate_btn)
	var separate_btn = create_tool_button("Separate", "separate", false)
	separate_btn.pressed.connect(builder._sculpt_separate)
	sculpt_row.add_child(separate_btn)
	sculpt_group.add_child(sculpt_row)

	# Разделитель перед Other Tools
	var sep_other = VSeparator.new()
	sep_other.custom_minimum_size = Vector2(2, 76)
	sep_other.size_flags_vertical = Control.SIZE_SHRINK_CENTER

	var sep_sculpt = VSeparator.new()
	sep_sculpt.custom_minimum_size = Vector2(2, 76)
	sep_sculpt.size_flags_vertical = Control.SIZE_SHRINK_CENTER

	layout.tool_bar_container.add_child(edit_group)
	layout.tool_bar_container.add_child(sep_tools)
	layout.tool_bar_container.add_child(snap_group)
	layout.tool_bar_container.add_child(wm_group)
	layout.tool_bar_container.add_child(sep_snap)
	layout.tool_bar_container.add_child(insert_group)
	layout.tool_bar_container.add_child(sep_other)
	layout.tool_bar_container.add_child(other_group)
	layout.tool_bar_container.add_child(sep_sculpt)
	layout.tool_bar_container.add_child(sculpt_group)

	# ===== ГРУППА VIEW (AssetBox и другие окна просмотра) =====
	var sep_view = VSeparator.new()
	sep_view.custom_minimum_size = Vector2(2, 76)
	sep_view.size_flags_vertical = Control.SIZE_SHRINK_CENTER

	var view_group = VBoxContainer.new()
	view_group.alignment = BoxContainer.ALIGNMENT_CENTER
	var view_label = Label.new()
	view_label.text = "View"
	view_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	view_label.add_theme_font_size_override("font_size", group_font_size)
	view_label.add_theme_color_override("font_color", group_color)
	view_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	view_group.add_child(view_label)
	var view_row = HBoxContainer.new()
	view_row.alignment = BoxContainer.ALIGNMENT_CENTER
	view_row.add_theme_constant_override("separation", 2)
	var asset_box_btn = create_tool_button("AssetBox", "assetbox", false)
	asset_box_btn.pressed.connect(builder._open_asset_box)
	view_row.add_child(asset_box_btn)
	view_group.add_child(view_row)

	layout.tool_bar_container.add_child(sep_view)
	layout.tool_bar_container.add_child(view_group)
	
	builder.set_meta("file_btn", file_btn)
	builder.set_meta("edit_btn", edit_btn)
	builder.set_meta("test_btn", test_btn)
	builder.set_meta("select_btn", select_btn)
	builder.set_meta("move_btn", move_btn)
	builder.set_meta("resize_btn", resize_btn)
	builder.set_meta("rotate_btn", rotate_btn)
	builder.set_meta("add_cube_btn", add_cube_btn)
	builder.set_meta("add_menu_btn", add_menu_btn)
	builder.set_meta("snap_value", snap_value)
	builder.set_meta("snap_check", snap_check)
	builder.set_meta("snap_unit_label", snap_unit)
	builder.set_meta("rot_snap_value", builder.rot_snap_value)
	builder.set_meta("wm_check", wm_check)



func _on_account_popup_id(id: int) -> void:
	if builder == null:
		return
	match id:
		0:
			if builder.studio_ui != null and builder.studio_ui.has_method("_logout"):
				builder.studio_ui._logout()
		1:
			builder._on_team_menu_pressed(0)

func update_account_button(logged: bool, username: String) -> void:
	if _account_btn == null or _account_popup == null:
		return
	var label := username.strip_edges() if logged else ""
	if label.is_empty():
		label = "Account" if logged else "Sign in"
	_account_btn.text = label + " ▾"
	_account_popup.set_item_disabled(0, not logged)


# ==================== НЕДАВНИЕ ПРОЕКТЫ ====================

func load_recent_projects() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(RECENT_CFG) != OK:
		return
	var rec = cfg.get_value("recent", "projects", [])
	_recent_projects = rec if typeof(rec) == TYPE_ARRAY else []

func save_recent_projects() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("recent", "projects", _recent_projects)
	cfg.save(RECENT_CFG)

func add_recent_project(path: String) -> void:
	if path == "":
		return
	_recent_projects.erase(path)
	_recent_projects.push_front(path)
	if _recent_projects.size() > 8:
		_recent_projects.resize(8)
	save_recent_projects()

func rebuild_recent_menu() -> void:
	if _recent_menu == null:
		return
	_recent_menu.clear()
	if _recent_projects.is_empty():
		_recent_menu.add_item("(no recent projects)", -1)
		_recent_menu.set_item_disabled(0, true)
		return
	for i in _recent_projects.size():
		var p := str(_recent_projects[i])
		_recent_menu.add_icon_item(load_icon("open"), p.get_file(), i)
func on_recent_project_pressed(id: int) -> void:
	if id < 0 or id >= _recent_projects.size():
		return
	var path := str(_recent_projects[id])
	print("🕒 Opening recent project: ", path)
	if builder != null and builder.project_manager:
		builder.project_manager.load_project(path)
		add_recent_project(path)
