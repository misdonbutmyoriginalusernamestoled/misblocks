extends Control
class_name Layout

var top_bar_container: HBoxContainer
var tool_bar_container: HBoxContainer
var viewport_panel: Panel
var left_panel: Panel
var asset_box_container: Control
var right_panel: Panel
var props_container: Control
var viewport_panel_ref: Panel
var output_dock: Panel

# Ссылки на полосы и разделители — нужны, чтобы пересчитывать раскладку
# при смене масштаба UI (шрифты растут, высоты панелей тоже должны).
var _menu_bar: Panel
var _tool_bar: Panel
var _tab_bar: Panel
var _script_view_panel: MarginContainer
var _right_split: VSplitContainer
var _explorer_label: Label
var _props_label: Label
var _asset_box_label: Label
var _ui_scale := 1.0
var _output_visible := false

# ШИРИНА БОКОВЫХ ПАНЕЛЕЙ (пиксели).
#
# Раньше ширина задавалась якорями (20% / 80%) и не менялась: вьюпорт
# всегда был во всю ширину, а панели лежали ПОВЕРХ него. Теперь вьюпорт
# реально ужимается, а ширину панелей можно тянуть мышью за разделители —
# и слева (AssetBox), и справа (Explorer + Properties).
const SPLIT_W := 6.0
const MIN_PANEL_W := 170.0
const MIN_VIEWPORT_W := 320.0
var left_width := 340.0
var right_width := 290.0
var _left_splitter: Control = null
var _right_splitter: Control = null
var _dragging_split := ""
var _drag_split_start_x := 0.0
var _drag_split_start_w := 0.0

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
	# При изменении размера окна панели должны остаться прежней ширины,
	# а вьюпорт — занять всё оставшееся место.
	resized.connect(_apply_panel_widths)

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
	_menu_bar = Panel.new()
	_menu_bar.anchor_left = 0.0
	_menu_bar.anchor_top = 0.0
	_menu_bar.anchor_right = 1.0
	_menu_bar.anchor_bottom = 0.0
	_menu_bar.offset_bottom = MENU_BAR_H
	_menu_bar.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	add_child(_menu_bar)

	top_bar_container = HBoxContainer.new()
	top_bar_container.anchor_left = 0.0
	top_bar_container.anchor_top = 0.0
	top_bar_container.anchor_right = 1.0
	top_bar_container.anchor_bottom = 1.0
	top_bar_container.size_flags_horizontal = Control.SIZE_FILL
	top_bar_container.alignment = BoxContainer.ALIGNMENT_BEGIN
	_menu_bar.add_child(top_bar_container)

	# ===== ТУЛБАР ИНСТРУМЕНТОВ (вторая строка: Move/Resize/Rotate/Add) =====
	_tool_bar = Panel.new()
	_tool_bar.anchor_left = 0.0
	_tool_bar.anchor_top = 0.0
	_tool_bar.anchor_right = 1.0
	_tool_bar.anchor_bottom = 0.0
	_tool_bar.offset_top = MENU_BAR_H
	_tool_bar.offset_bottom = MENU_BAR_H + TOOL_BAR_H
	_tool_bar.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	add_child(_tool_bar)

	tool_bar_container = HBoxContainer.new()
	tool_bar_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tool_bar_container.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tool_bar_container.alignment = BoxContainer.ALIGNMENT_BEGIN
	# Панель инструментов может не влезть по ширине при крупном UI scale:
	# кладём её в горизонтальный ScrollContainer, чтобы кнопки не обрезались.
	var tool_scroll := ScrollContainer.new()
	tool_scroll.anchor_left = 0.0
	tool_scroll.anchor_top = 0.0
	tool_scroll.anchor_right = 1.0
	tool_scroll.anchor_bottom = 1.0
	tool_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	tool_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_tool_bar.add_child(tool_scroll)
	tool_scroll.add_child(tool_bar_container)

	# ===== СТРОКА ВКЛАДОК (View / Script) =====
	_tab_bar = Panel.new()
	_tab_bar.anchor_left = 0.0
	_tab_bar.anchor_right = 1.0
	_tab_bar.anchor_top = 0.0
	_tab_bar.anchor_bottom = 0.0
	_tab_bar.offset_top = MENU_BAR_H + TOOL_BAR_H
	_tab_bar.offset_bottom = MENU_BAR_H + TOOL_BAR_H + TAB_BAR_H
	_tab_bar.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	add_child(_tab_bar)

	var tab_bar_container = HBoxContainer.new()
	tab_bar_container.anchor_left = 0.0
	tab_bar_container.anchor_top = 0.0
	tab_bar_container.anchor_right = 1.0
	tab_bar_container.anchor_bottom = 1.0
	tab_bar_container.alignment = BoxContainer.ALIGNMENT_BEGIN
	_tab_bar.add_child(tab_bar_container)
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
	# Правый край прибит к окну, ширина — в пикселях (draggable splitter).
	right_panel.anchor_left = 1.0
	right_panel.anchor_top = 0.0
	right_panel.anchor_right = 1.0
	right_panel.anchor_bottom = 1.0
	right_panel.offset_left = -right_width
	right_panel.offset_right = 0.0
	right_panel.offset_top = MENU_BAR_H + TOOL_BAR_H + TAB_BAR_H
	right_panel.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	add_child(right_panel)

	_right_split = VSplitContainer.new()
	_right_split.anchor_right = 1.0
	_right_split.anchor_bottom = 1.0
	_right_split.split_offset = 220

	var split_style = StyleBoxFlat.new()
	split_style.bg_color = Color(0.2, 0.2, 0.2)
	split_style.corner_radius_top_left = 0
	split_style.corner_radius_top_right = 0
	split_style.corner_radius_bottom_left = 0
	split_style.corner_radius_bottom_right = 0
	_right_split.add_theme_stylebox_override("separator", split_style)
	right_panel.add_child(_right_split)

	# --- EXPLORER (верх) ---
	var explorer_panel = Panel.new()
	explorer_panel.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	_right_split.add_child(explorer_panel)

	_explorer_label = Label.new()
	_explorer_label.text = "Explorer"
	_explorer_label.position = Vector2(5, 5)
	_explorer_label.size = Vector2(100, 20)
	_explorer_label.add_theme_color_override("font_color", Stylesheet.LABEL_COLOR)
	explorer_panel.add_child(_explorer_label)

	# Сохраняем ссылку на панель, чтобы потом добавить туда SceneExplorer
	set_meta("explorer_panel", explorer_panel)

	# --- PROPERTIES (низ) ---
	var props_panel = Panel.new()
	props_panel.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	_right_split.add_child(props_panel)

	_props_label = Label.new()
	_props_label.text = "Properties"
	_props_label.position = Vector2(5, 5)
	_props_label.size = Vector2(100, 20)
	_props_label.add_theme_color_override("font_color", Stylesheet.LABEL_COLOR)
	props_panel.add_child(_props_label)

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
	_script_view_panel = MarginContainer.new()
	_script_view_panel.anchor_left = 0.0
	_script_view_panel.anchor_right = 1.0
	_script_view_panel.anchor_top = 0.0
	_script_view_panel.anchor_bottom = 1.0
	_script_view_panel.offset_top = MENU_BAR_H + TOOL_BAR_H + TAB_BAR_H
	_script_view_panel.visible = false
	_script_view_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_script_view_panel)
	set_meta("script_view_panel", _script_view_panel)

	# ===== ЛЕВАЯ ПАНЕЛЬ: ASSETBOX =====
	# Зеркало правой панели (Explorer + Properties), только слева.
	# Панель скрыта, пока пользователь не откроет AssetBox кнопкой на
	# тулбаре; при показе накрывает левую часть вьюпорта.
	left_panel = Panel.new()
	left_panel.anchor_left = 0.0
	left_panel.anchor_top = 0.0
	left_panel.anchor_right = 0.0
	left_panel.anchor_bottom = 1.0
	left_panel.offset_left = 0.0
	left_panel.offset_right = left_width
	left_panel.offset_top = MENU_BAR_H + TOOL_BAR_H + TAB_BAR_H
	left_panel.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	left_panel.visible = false
	add_child(left_panel)

	_asset_box_label = Label.new()
	_asset_box_label.text = "AssetBox"
	_asset_box_label.position = Vector2(5, 5)
	_asset_box_label.size = Vector2(100, 20)
	_asset_box_label.add_theme_color_override("font_color", Stylesheet.LABEL_COLOR)
	left_panel.add_child(_asset_box_label)

	asset_box_container = Control.new()
	asset_box_container.anchor_left = 0.0
	asset_box_container.anchor_top = 0.0
	asset_box_container.anchor_right = 1.0
	asset_box_container.anchor_bottom = 1.0
	asset_box_container.offset_top = 30
	asset_box_container.offset_left = 5
	asset_box_container.offset_right = -5
	asset_box_container.offset_bottom = -5
	left_panel.add_child(asset_box_container)
	set_meta("asset_box_container", asset_box_container)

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

	# ===== РАЗДЕЛИТЕЛИ ШИРИНЫ ПАНЕЛЕЙ =====
	# Тонкие полосы между вьюпортом и панелями: тянем мышью — меняется
	# ширина AssetBox (слева) и Explorer/Properties (справа), а вьюпорт
	# реально ужимается/расширяется.
	_left_splitter = _make_splitter("left")
	_right_splitter = _make_splitter("right")
	add_child(_left_splitter)
	add_child(_right_splitter)

	# Высоты полос и ширина панелей зависят от масштаба UI: иначе
	# увеличенные шрифты и кнопки не помещаются в старые фиксированные px.
	apply_ui_scale(1.0)


func _make_splitter(side: String) -> Control:
	var split := Control.new()
	split.name = "Split_" + side
	split.mouse_default_cursor_shape = Control.CURSOR_HSIZE
	split.mouse_filter = Control.MOUSE_FILTER_STOP
	split.set_meta("split_side", side)
	split.gui_input.connect(_on_splitter_gui_input.bind(side))
	# Тонкая подсветка, видимая только при наведении/перетаскивании.
	var line := ColorRect.new()
	line.name = "Line"
	line.color = Color(0.28, 0.28, 0.30)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.set_anchors_preset(Control.PRESET_FULL_RECT)
	split.add_child(line)
	split.visible = side == "right"
	return split


func _on_splitter_gui_input(event: InputEvent, side: String) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_dragging_split = side
				_drag_split_start_x = get_viewport().get_mouse_position().x
				_drag_split_start_w = left_width if side == "left" else right_width
			else:
				_dragging_split = ""
			accept_event()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if mm.button_mask & MOUSE_BUTTON_MASK_LEFT:
			if _dragging_split == "":
				_dragging_split = side
				_drag_split_start_x = get_viewport().get_mouse_position().x - mm.relative.x
				_drag_split_start_w = left_width if side == "left" else right_width
			_drag_by_mouse()
			accept_event()


func _input(event: InputEvent) -> void:
	# Перетаскивание продолжается и когда курсор ушёл с разделителя.
	if _dragging_split == "":
		return
	if event is InputEventMouseMotion:
		_drag_by_mouse()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
			_dragging_split = ""
			get_viewport().set_input_as_handled()


func _drag_by_mouse() -> void:
	var dx := get_viewport().get_mouse_position().x - _drag_split_start_x
	if _dragging_split == "left":
		left_width = _drag_split_start_w + dx
	else:
		# Правую панель тянем от правого края: движение влево расширяет.
		right_width = _drag_split_start_w - dx
	_apply_panel_widths()


# Пересчитать ширины панелей и границы вьюпорта. Вызывается при перетаскивании,
# смене масштаба UI и показе/скрытии AssetBox.
func _apply_panel_widths() -> void:
	var vw := size.x
	if vw <= 1.0:
		# Раскладка ещё не получила размер: берём дизайнерскую ширину (или
		# ширину окна, если она больше). Раньше здесь подставлялся размер
		# вьюпорта 64px при старте — панели навсегда ужимались до минимума.
		vw = maxf(get_viewport_rect().size.x, 1152.0)
	var max_right := maxf(vw - MIN_VIEWPORT_W - MIN_PANEL_W - SPLIT_W, MIN_PANEL_W)
	var max_left := maxf(vw - MIN_VIEWPORT_W - MIN_PANEL_W - SPLIT_W, MIN_PANEL_W)
	# Верхняя граница не может быть меньше нижней, иначе clampf схлопывает
	# обе панели к минимуму даже там, где места достаточно.
	var cap_right := maxf(MIN_PANEL_W, minf(max_right, vw * 0.5))
	var cap_left := maxf(MIN_PANEL_W, minf(max_left, vw * 0.45))
	right_width = clampf(right_width, MIN_PANEL_W, cap_right)
	left_width = clampf(left_width, MIN_PANEL_W, cap_left)
	var left_vis := left_panel != null and left_panel.visible
	var top := MENU_BAR_H + TOOL_BAR_H + TAB_BAR_H
	if left_panel != null:
		left_panel.offset_top = top
		left_panel.offset_left = 0.0
		left_panel.offset_right = left_width
	if right_panel != null:
		right_panel.offset_top = top
		right_panel.offset_left = -right_width
		right_panel.offset_right = 0.0
	var vp_left := left_width + SPLIT_W if left_vis else 0.0
	var vp_right := -(right_width + SPLIT_W)
	if viewport_panel != null:
		viewport_panel.offset_left = vp_left
		viewport_panel.offset_right = vp_right
	if _script_view_panel != null:
		_script_view_panel.offset_left = vp_left
		_script_view_panel.offset_right = vp_right
	if _left_splitter != null:
		_left_splitter.visible = left_vis
		_left_splitter.offset_top = top
		_left_splitter.anchor_left = 0.0
		_left_splitter.anchor_right = 0.0
		_left_splitter.offset_left = left_width
		_left_splitter.offset_right = left_width + SPLIT_W
		_left_splitter.anchor_top = 0.0
		_left_splitter.anchor_bottom = 1.0
		_left_splitter.offset_bottom = -(_ui_scale * OUTPUT_DOCK_H if _output_visible else 0.0)
	if _right_splitter != null:
		_right_splitter.visible = true
		_right_splitter.offset_top = top
		_right_splitter.anchor_left = 1.0
		_right_splitter.anchor_right = 1.0
		_right_splitter.offset_left = -(right_width + SPLIT_W)
		_right_splitter.offset_right = -right_width
		_right_splitter.anchor_top = 0.0
		_right_splitter.anchor_bottom = 1.0
		_right_splitter.offset_bottom = -(_ui_scale * OUTPUT_DOCK_H if _output_visible else 0.0)


func apply_ui_scale(_scale: float) -> void:
	# Вся раскладка живёт в дизайнерских координатах (1152x640). Масштаб
	# интерфейса накладывает движок через content_scale_factor, поэтому
	# умножать здесь высоты полос ещё раз нельзя — получится двойной масштаб
	# (именно из-за него меню и панели были разного размера).
	_ui_scale = 1.0
	var s := 1.0
	if _menu_bar != null:
		_menu_bar.offset_bottom = MENU_BAR_H * s
	if _tool_bar != null:
		_tool_bar.offset_top = MENU_BAR_H * s
		_tool_bar.offset_bottom = (MENU_BAR_H + TOOL_BAR_H) * s
	if _tab_bar != null:
		_tab_bar.offset_top = (MENU_BAR_H + TOOL_BAR_H) * s
		_tab_bar.offset_bottom = (MENU_BAR_H + TOOL_BAR_H + TAB_BAR_H) * s
	var top := (MENU_BAR_H + TOOL_BAR_H + TAB_BAR_H) * s
	if viewport_panel != null:
		viewport_panel.offset_top = top
	if right_panel != null:
		right_panel.offset_top = top
	if _right_split != null:
		var avail_h := maxf(get_viewport_rect().size.y - top - 20.0, 240.0)
		# Explorer не должен съедать Properties: не больше половины высоты.
		_right_split.split_offset = int(round(minf(220.0 * s, avail_h * 0.5)))
	if _explorer_label != null:
		_explorer_label.position = Vector2(5, 5) * s
		_explorer_label.size = Vector2(100, 20) * s
	if _props_label != null:
		_props_label.position = Vector2(5, 5) * s
		_props_label.size = Vector2(100, 20) * s
	if props_container != null:
		props_container.offset_top = 30.0 * s
		props_container.offset_left = 5.0 * s
		props_container.offset_right = -5.0 * s
		props_container.offset_bottom = -5.0 * s
	if _asset_box_label != null:
		_asset_box_label.position = Vector2(5, 5) * s
		_asset_box_label.size = Vector2(100, 20) * s
	if asset_box_container != null:
		asset_box_container.offset_top = 30.0 * s
		asset_box_container.offset_left = 5.0 * s
		asset_box_container.offset_right = -5.0 * s
		asset_box_container.offset_bottom = -5.0 * s
	if _script_view_panel != null:
		_script_view_panel.offset_top = top
	if output_dock != null:
		output_dock.offset_top = -OUTPUT_DOCK_H * s
	set_output_dock(_output_visible)
	_apply_panel_widths()

# Показать/скрыть нижний док (Output). При показе вьюпорт, правая панель
# (Explorer + Properties) и панель скриптов ужимаются снизу на высоту дока —
# содержимое подстраивается само.
func set_output_dock(visible: bool):
	if output_dock == null:
		return
	_output_visible = visible
	output_dock.visible = visible
	var h := OUTPUT_DOCK_H * _ui_scale if visible else 0.0
	if viewport_panel:
		viewport_panel.offset_bottom = -h
	if right_panel:
		right_panel.offset_bottom = -h
	if left_panel:
		left_panel.offset_bottom = -h
	var sv = get_meta("script_view_panel", null)
	if sv:
		sv.offset_bottom = -h
	_apply_panel_widths()

# Показать/скрыть левую панель AssetBox.
func set_asset_box_visible(visible: bool) -> void:
	if left_panel == null:
		return
	left_panel.visible = visible
	# AssetBox теперь ЗАНИМАЕТ место, а не накрывает вьюпорт: при показе
	# 3D-вид сдвигается вправо, при скрытии — возвращается.
	_apply_panel_widths()
