extends Control
class_name Layout

var top_bar_container: HBoxContainer
var tool_bar_container: HBoxContainer
var viewport_panel: Panel
var right_panel: Panel
var props_container: Control
var viewport_panel_ref: Panel
var output_dock: Panel

# Высоты полос
const MENU_BAR_H = 26
# Тулбар: 88 было мало после добавления второй строки в группу Snap
# (шаг перемещения в см + шаг угла в градусах) — поле угла обрезалось.
# 108 вмещает: заголовок (14) + строка см (28) + строка угла (28) = 70,
# а кнопки инструментов с подписями — 56 с заголовком 70. Запас 38px.
const TOOL_BAR_H = 108
# Высота строки вкладок (View / Script)
const TAB_BAR_H = 26
# Высота нижнего дока Output
const OUTPUT_DOCK_H = 180

func _ready():
	build_layout()

func build_layout():
	# ФОН
	var root_bg = ColorRect.new()
	root_bg.color = Color(0.05, 0.05, 0.05)
	root_bg.anchor_left = 0.0
	root_bg.anchor_top = 0.0
	root_bg.anchor_right = 1.0
	root_bg.anchor_bottom = 1.0
	add_child(root_bg)

	# ===== МЕНЮ-БАР (первая строка: File/Edit/Test) =====
	var menu_bar = Panel.new()
	menu_bar.anchor_left = 0.0
	menu_bar.anchor_top = 0.0
	menu_bar.anchor_right = 1.0
	menu_bar.anchor_bottom = 0.0
	menu_bar.offset_bottom = MENU_BAR_H
	menu_bar.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	add_child(menu_bar)

	top_bar_container = HBoxContainer.new()
	top_bar_container.anchor_left = 0.0
	top_bar_container.anchor_top = 0.0
	top_bar_container.anchor_right = 1.0
	top_bar_container.anchor_bottom = 1.0
	top_bar_container.size_flags_horizontal = Control.SIZE_FILL
	top_bar_container.alignment = BoxContainer.ALIGNMENT_BEGIN
	menu_bar.add_child(top_bar_container)

	# ===== ТУЛБАР ИНСТРУМЕНТОВ (вторая строка: Move/Resize/Rotate/Add) =====
	var tool_bar = Panel.new()
	tool_bar.anchor_left = 0.0
	tool_bar.anchor_top = 0.0
	tool_bar.anchor_right = 1.0
	tool_bar.anchor_bottom = 0.0
	tool_bar.offset_top = MENU_BAR_H
	tool_bar.offset_bottom = MENU_BAR_H + TOOL_BAR_H
	tool_bar.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	add_child(tool_bar)

	tool_bar_container = HBoxContainer.new()
	tool_bar_container.anchor_left = 0.0
	tool_bar_container.anchor_top = 0.0
	tool_bar_container.anchor_right = 1.0
	tool_bar_container.anchor_bottom = 1.0
	tool_bar_container.size_flags_horizontal = Control.SIZE_FILL
	tool_bar_container.alignment = BoxContainer.ALIGNMENT_BEGIN
	tool_bar.add_child(tool_bar_container)

	# ===== СТРОКА ВКЛАДОК (View / Script) =====
	var tab_bar = Panel.new()
	tab_bar.anchor_left = 0.0
	tab_bar.anchor_right = 1.0
	tab_bar.anchor_top = 0.0
	tab_bar.anchor_bottom = 0.0
	tab_bar.offset_top = MENU_BAR_H + TOOL_BAR_H
	tab_bar.offset_bottom = MENU_BAR_H + TOOL_BAR_H + TAB_BAR_H
	tab_bar.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	add_child(tab_bar)

	var tab_bar_container = HBoxContainer.new()
	tab_bar_container.anchor_left = 0.0
	tab_bar_container.anchor_top = 0.0
	tab_bar_container.anchor_right = 1.0
	tab_bar_container.anchor_bottom = 1.0
	tab_bar_container.alignment = BoxContainer.ALIGNMENT_BEGIN
	tab_bar.add_child(tab_bar_container)
	set_meta("tab_bar_container", tab_bar_container)

	# ===== ВЬЮПОРТ =====
	viewport_panel = Panel.new()
	viewport_panel.anchor_left = 0.0
	viewport_panel.anchor_top = 0.0
	viewport_panel.anchor_right = 1.0
	viewport_panel.anchor_bottom = 1.0
	viewport_panel.offset_top = MENU_BAR_H + TOOL_BAR_H + TAB_BAR_H
	viewport_panel.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	add_child(viewport_panel)

	viewport_panel_ref = viewport_panel

	# ===== ПРАВАЯ ПАНЕЛЬ (Explorer + Properties с перетаскиваемым разделителем) =====
	right_panel = Panel.new()
	right_panel.anchor_left = 0.8
	right_panel.anchor_top = 0.0
	right_panel.anchor_right = 1.0
	right_panel.anchor_bottom = 1.0
	right_panel.offset_top = MENU_BAR_H + TOOL_BAR_H + TAB_BAR_H
	right_panel.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	add_child(right_panel)

	var right_split = VSplitContainer.new()
	right_split.anchor_right = 1.0
	right_split.anchor_bottom = 1.0
	right_split.split_offset = 220

	var split_style = StyleBoxFlat.new()
	split_style.bg_color = Color(0.2, 0.2, 0.2)
	split_style.corner_radius_top_left = 0
	split_style.corner_radius_top_right = 0
	split_style.corner_radius_bottom_left = 0
	split_style.corner_radius_bottom_right = 0
	right_split.add_theme_stylebox_override("separator", split_style)
	right_panel.add_child(right_split)

	# --- EXPLORER (верх) ---
	var explorer_panel = Panel.new()
	explorer_panel.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	right_split.add_child(explorer_panel)

	var explorer_label = Label.new()
	explorer_label.text = "Explorer"
	explorer_label.position = Vector2(5, 5)
	explorer_label.size = Vector2(100, 20)
	explorer_label.add_theme_color_override("font_color", Stylesheet.LABEL_COLOR)
	explorer_panel.add_child(explorer_label)

	# Сохраняем ссылку на панель, чтобы потом добавить туда SceneExplorer
	set_meta("explorer_panel", explorer_panel)

	# --- PROPERTIES (низ) ---
	var props_panel = Panel.new()
	props_panel.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	right_split.add_child(props_panel)

	var props_label = Label.new()
	props_label.text = "Properties"
	props_label.position = Vector2(5, 5)
	props_label.size = Vector2(100, 20)
	props_label.add_theme_color_override("font_color", Stylesheet.LABEL_COLOR)
	props_panel.add_child(props_label)

	props_container = Control.new()
	props_container.anchor_left = 0.0
	props_container.anchor_top = 0.0
	props_container.anchor_right = 1.0
	props_container.anchor_bottom = 1.0
	props_container.offset_top = 30
	props_container.offset_left = 5
	props_container.offset_right = -5
	props_container.offset_bottom = -5
	props_panel.add_child(props_container)

	# ===== ВКЛАДКА РЕДАКТОРА СКРИПТОВ (перекрывает вьюпорт, активна по выбору) =====
	# MarginContainer растягивает единственного ребёнка (ScriptEditor) на
	# всю площадь вкладки — CodeEdit занимает весь вьюпорт.
	var script_view_panel = MarginContainer.new()
	script_view_panel.anchor_left = 0.0
	script_view_panel.anchor_right = 0.8
	script_view_panel.anchor_top = 0.0
	script_view_panel.anchor_bottom = 1.0
	script_view_panel.offset_top = MENU_BAR_H + TOOL_BAR_H + TAB_BAR_H
	script_view_panel.visible = false
	add_child(script_view_panel)
	set_meta("script_view_panel", script_view_panel)

	# ===== НИЖНИЙ ДОК (Output): прикрепляется снизу, сдвигая вьюпорт =====
	output_dock = Panel.new()
	output_dock.anchor_left = 0.0
	output_dock.anchor_top = 1.0
	output_dock.anchor_right = 1.0
	output_dock.anchor_bottom = 1.0
	output_dock.offset_top = -OUTPUT_DOCK_H
	output_dock.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	output_dock.visible = false
	add_child(output_dock)

# Показать/скрыть нижний док (Output). При показе вьюпорт, правая панель
# (Explorer + Properties) и панель скриптов ужимаются снизу на высоту дока —
# содержимое подстраивается само.
func set_output_dock(visible: bool):
	if output_dock == null:
		return
	output_dock.visible = visible
	var h := OUTPUT_DOCK_H if visible else 0
	if viewport_panel:
		viewport_panel.offset_bottom = -h
	if right_panel:
		right_panel.offset_bottom = -h
	var sv = get_meta("script_view_panel", null)
	if sv:
		sv.offset_bottom = -h
