extends RefCounted

# ==================== ClientUiKit.gd ====================
# Мелкие фабрики виджетов для меню клиента, чтобы Client.gd занимался
# логикой, а не настройкой отступов. Стили берутся из общего Stylesheet:
# клиент должен выглядеть как редактор, а не как второе приложение.

const StylesheetScript = preload("res://Stylesheet.gd")

# Панель в стиле всплывающих окон редактора, чуть плотнее.
static func make_panel(min_width: int = 420) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(min_width, 0)
	panel.add_theme_stylebox_override("panel", menu_panel_style())
	return panel

# Единый облик панелей клиента (меню, список игроков, верхняя полоса).
# Отличается от popup_window_style только аккуратными внутренними полями:
# в редакторе окна бывают плотными, а в игре воздух вокруг содержимого
# делает меню заметно читаемее.
static func menu_panel_style(padding: int = 14) -> StyleBoxFlat:
	var style: StyleBoxFlat = StylesheetScript.popup_window_style().duplicate()
	# Рамка не нужна: панель и так отделяется тенью и фоном. Тонкая
	# светлая линия по периметру только спорит с содержимым.
	style.set_border_width_all(0)
	style.content_margin_left = padding
	style.content_margin_right = padding
	style.content_margin_top = padding
	style.content_margin_bottom = padding
	return style

# Полупрозрачная плашка HUD: лежит поверх 3D-мира, поэтому фон не глухой.
static func hud_panel_style(alpha: float = 0.5, padding: int = 8) -> StyleBoxFlat:
	var style: StyleBoxFlat = StylesheetScript.popup_menu_style().duplicate()
	style.set_border_width_all(0)
	var bg := style.bg_color
	bg.a = alpha
	style.bg_color = bg
	style.content_margin_left = padding
	style.content_margin_right = padding
	style.content_margin_top = padding
	style.content_margin_bottom = padding
	return style

# Подпись поверх 3D-мира: тонкая тёмная обводка держит текст читаемым
# на любом фоне, не добавляя лишней плашки.
static func style_overlay_label(label: Label, size: int = 12,
		color: Color = Color(0.88, 0.9, 0.88)) -> void:
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	label.add_theme_constant_override("outline_size", 4)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE

static func make_box(separation: int = 8) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", separation)
	return box

static func make_title(text: String, size: int = 18) -> Label:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", Color(1, 1, 1))
	return label

static func make_label(text: String, size: int = 12,
		color: Color = Color(0.75, 0.78, 0.75)) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label

static func make_button(text: String, min_height: int = 34) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, min_height)
	button.add_theme_stylebox_override("normal", StylesheetScript.button_normal())
	button.add_theme_stylebox_override("hover", StylesheetScript.button_hover())
	button.add_theme_stylebox_override("pressed", StylesheetScript.button_pressed())
	button.add_theme_stylebox_override("focus", StylesheetScript.button_normal())
	button.add_theme_color_override("font_color", StylesheetScript.BUTTON_TEXT)
	button.add_theme_color_override("font_hover_color", StylesheetScript.BUTTON_TEXT_HOVER)
	return button

static func make_edit(placeholder: String, secret: bool = false) -> LineEdit:
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder
	edit.secret = secret
	edit.custom_minimum_size = Vector2(0, 30)
	edit.add_theme_stylebox_override("normal", StylesheetScript.line_edit_normal())
	edit.add_theme_stylebox_override("focus", StylesheetScript.line_edit_focus())
	edit.add_theme_color_override("font_color", StylesheetScript.BUTTON_TEXT)
	edit.add_theme_color_override("caret_color", StylesheetScript.BUTTON_TEXT)
	edit.add_theme_color_override("font_placeholder_color", Color(0.5, 0.5, 0.5))
	edit.add_theme_font_size_override("font_size", 12)
	return edit

# Подпись + поле в одну строку (порт, адрес сайта и т.п.).
static func make_field_row(caption: String, edit: Control, caption_width: int = 108) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var label := make_label(caption, 12)
	label.custom_minimum_size = Vector2(caption_width, 0)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(edit)
	return row

static func make_spacer(height: int) -> Control:
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, height)
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return spacer

static func make_separator() -> HSeparator:
	return HSeparator.new()

# Дорожка и заполненная часть слайдера в цветах клиента: без них HSlider
# берёт ярко-синюю тему Godot и выбивается из тёмного меню.
static func slider_track(height: int = 5) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.16, 0.17, 0.16)
	style.border_color = Color(0.3, 0.32, 0.3)
	style.set_border_width_all(1)
	style.set_corner_radius_all(int(height * 0.5))
	style.content_margin_top = float(height) * 0.5
	style.content_margin_bottom = float(height) * 0.5
	return style

static func slider_fill() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.36, 0.66, 0.42)
	style.set_corner_radius_all(3)
	return style
