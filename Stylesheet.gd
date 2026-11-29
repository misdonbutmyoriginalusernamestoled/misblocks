extends Object
class_name Stylesheet

# ==================== ОСНОВНЫЕ ЦВЕТА ====================
static var PANEL_BG = Color(0.08, 0.08, 0.08)
static var PANEL_BORDER = Color(0.15, 0.15, 0.15)

# Цвета для кнопок (строгий стиль)
static var BUTTON_BG = Color(0.12, 0.12, 0.12)
static var BUTTON_BG_HOVER = Color(0.25, 0.25, 0.25)
static var BUTTON_BG_PRESSED = Color(0.18, 0.18, 0.18)
static var BUTTON_BORDER = Color(0.2, 0.2, 0.2)
static var BUTTON_BORDER_HOVER = Color(0.35, 0.35, 0.35)
static var BUTTON_TEXT = Color(0.85, 0.85, 0.85)
static var BUTTON_TEXT_HOVER = Color(1.0, 1.0, 1.0)

# Цвета для выпадающих меню
static var POPUP_BG = Color(0.1, 0.1, 0.1)
static var POPUP_BORDER = Color(0.15, 0.15, 0.15)
static var POPUP_ITEM_HOVER = Color(0.2, 0.2, 0.2)
static var POPUP_ITEM_PRESSED = Color(0.15, 0.15, 0.15)
static var POPUP_TEXT = Color(0.85, 0.85, 0.85)
static var POPUP_TEXT_HOVER = Color(1.0, 1.0, 1.0)
static var POPUP_SEPARATOR = Color(0.15, 0.15, 0.15)
# Рамка встроенных всплывающих панелей — чуть светлее обычной, чтобы
# граница читалась на тёмном 3D-виде под ней
static var POPUP_BORDER_STRONG = Color(0.32, 0.32, 0.34)

# Цвета для Tree
static var TREE_BG = Color(0.08, 0.08, 0.08)
static var TREE_HOVER = Color(0.15, 0.15, 0.15)
static var TREE_SELECTED = Color(0.2, 0.2, 0.25)
static var TREE_TEXT = Color(0.85, 0.85, 0.85)

# Тема редактора
static var current_theme := "dark"
static var THEMES := {
	"dark": {
		"name": "Dark",
		"panel_bg": Color(0.08, 0.08, 0.08), "panel_border": Color(0.15, 0.15, 0.15),
		"button_bg": Color(0.12, 0.12, 0.12), "button_hover": Color(0.25, 0.25, 0.25), "button_pressed": Color(0.18, 0.18, 0.18),
		"button_border": Color(0.2, 0.2, 0.2), "button_border_hover": Color(0.35, 0.35, 0.35),
		"text": Color(0.85, 0.85, 0.85), "text_hover": Color(1, 1, 1),
		"popup_bg": Color(0.1, 0.1, 0.1), "popup_border": Color(0.15, 0.15, 0.15), "popup_border_strong": Color(0.32, 0.32, 0.34),
		"popup_hover": Color(0.2, 0.2, 0.2), "popup_pressed": Color(0.15, 0.15, 0.15), "popup_sep": Color(0.15, 0.15, 0.15),
		"tree_bg": Color(0.08, 0.08, 0.08), "tree_hover": Color(0.15, 0.15, 0.15), "tree_selected": Color(0.2, 0.2, 0.25),
	},
	"mint": {
		"name": "Mint",
		"panel_bg": Color(0.06, 0.10, 0.09), "panel_border": Color(0.12, 0.22, 0.18),
		"button_bg": Color(0.10, 0.16, 0.14), "button_hover": Color(0.16, 0.30, 0.24), "button_pressed": Color(0.13, 0.23, 0.19),
		"button_border": Color(0.16, 0.30, 0.24), "button_border_hover": Color(0.30, 0.55, 0.42),
		"text": Color(0.84, 0.93, 0.88), "text_hover": Color(0.95, 1.0, 0.97),
		"popup_bg": Color(0.08, 0.13, 0.11), "popup_border": Color(0.14, 0.24, 0.20), "popup_border_strong": Color(0.28, 0.50, 0.40),
		"popup_hover": Color(0.14, 0.26, 0.21), "popup_pressed": Color(0.11, 0.20, 0.16), "popup_sep": Color(0.14, 0.24, 0.20),
		"tree_bg": Color(0.06, 0.10, 0.09), "tree_hover": Color(0.12, 0.22, 0.18), "tree_selected": Color(0.14, 0.32, 0.25),
	},
	"ice": {
		"name": "Ice",
		"panel_bg": Color(0.06, 0.09, 0.12), "panel_border": Color(0.14, 0.20, 0.28),
		"button_bg": Color(0.10, 0.14, 0.20), "button_hover": Color(0.18, 0.28, 0.40), "button_pressed": Color(0.14, 0.21, 0.30),
		"button_border": Color(0.18, 0.28, 0.38), "button_border_hover": Color(0.35, 0.55, 0.78),
		"text": Color(0.84, 0.90, 0.96), "text_hover": Color(0.96, 0.98, 1.0),
		"popup_bg": Color(0.08, 0.12, 0.17), "popup_border": Color(0.16, 0.23, 0.32), "popup_border_strong": Color(0.32, 0.52, 0.72),
		"popup_hover": Color(0.16, 0.25, 0.36), "popup_pressed": Color(0.12, 0.19, 0.27), "popup_sep": Color(0.16, 0.23, 0.32),
		"tree_bg": Color(0.06, 0.09, 0.12), "tree_hover": Color(0.12, 0.20, 0.30), "tree_selected": Color(0.16, 0.30, 0.46),
	},
	"forest": {
		"name": "Forest",
		"panel_bg": Color(0.07, 0.09, 0.06), "panel_border": Color(0.16, 0.22, 0.13),
		"button_bg": Color(0.11, 0.15, 0.10), "button_hover": Color(0.20, 0.30, 0.16), "button_pressed": Color(0.15, 0.22, 0.12),
		"button_border": Color(0.20, 0.28, 0.16), "button_border_hover": Color(0.40, 0.58, 0.28),
		"text": Color(0.88, 0.92, 0.84), "text_hover": Color(0.98, 1.0, 0.95),
		"popup_bg": Color(0.09, 0.12, 0.08), "popup_border": Color(0.18, 0.24, 0.14), "popup_border_strong": Color(0.38, 0.54, 0.28),
		"popup_hover": Color(0.18, 0.26, 0.14), "popup_pressed": Color(0.13, 0.19, 0.10), "popup_sep": Color(0.18, 0.24, 0.14),
		"tree_bg": Color(0.07, 0.09, 0.06), "tree_hover": Color(0.14, 0.20, 0.11), "tree_selected": Color(0.20, 0.34, 0.16),
	},
	"chocolate": {
		"name": "Chocolate",
		"panel_bg": Color(0.11, 0.08, 0.06), "panel_border": Color(0.24, 0.17, 0.13),
		"button_bg": Color(0.17, 0.12, 0.09), "button_hover": Color(0.32, 0.22, 0.16), "button_pressed": Color(0.24, 0.17, 0.12),
		"button_border": Color(0.30, 0.21, 0.15), "button_border_hover": Color(0.58, 0.40, 0.28),
		"text": Color(0.93, 0.88, 0.83), "text_hover": Color(1.0, 0.97, 0.94),
		"popup_bg": Color(0.14, 0.10, 0.08), "popup_border": Color(0.26, 0.19, 0.14), "popup_border_strong": Color(0.55, 0.38, 0.26),
		"popup_hover": Color(0.28, 0.20, 0.14), "popup_pressed": Color(0.21, 0.15, 0.11), "popup_sep": Color(0.26, 0.19, 0.14),
		"tree_bg": Color(0.11, 0.08, 0.06), "tree_hover": Color(0.22, 0.16, 0.12), "tree_selected": Color(0.36, 0.24, 0.17),
	},
}

static func apply_theme(name: String) -> void:
	var key := name if THEMES.has(name) else "dark"
	if name == "light":
		key = "dark"
	current_theme = key
	var t: Dictionary = THEMES[key]
	PANEL_BG = t.panel_bg; PANEL_BORDER = t.panel_border
	BUTTON_BG = t.button_bg; BUTTON_BG_HOVER = t.button_hover; BUTTON_BG_PRESSED = t.button_pressed
	BUTTON_BORDER = t.button_border; BUTTON_BORDER_HOVER = t.button_border_hover
	BUTTON_TEXT = t.text; BUTTON_TEXT_HOVER = t.text_hover
	POPUP_BG = t.popup_bg; POPUP_BORDER = t.popup_border; POPUP_BORDER_STRONG = t.popup_border_strong
	POPUP_ITEM_HOVER = t.popup_hover; POPUP_ITEM_PRESSED = t.popup_pressed; POPUP_SEPARATOR = t.popup_sep
	POPUP_TEXT = t.text; POPUP_TEXT_HOVER = t.text_hover
	TREE_BG = t.tree_bg; TREE_HOVER = t.tree_hover; TREE_SELECTED = t.tree_selected; TREE_TEXT = t.text
	# sync compat aliases
	LABEL_COLOR = BUTTON_TEXT; PANEL_BG_COLOR = PANEL_BG; PANEL_BORDER_COLOR = PANEL_BORDER
	POPUP_BG_COLOR = POPUP_BG; POPUP_BORDER_COLOR = POPUP_BORDER; POPUP_HOVER_COLOR = POPUP_ITEM_HOVER
	POPUP_TEXT_COLOR = POPUP_TEXT; TREE_BG_COLOR = TREE_BG; TREE_HOVER_COLOR = TREE_HOVER
	TREE_SELECTED_COLOR = TREE_SELECTED; TREE_TEXT_COLOR = TREE_TEXT

static func get_theme_names() -> Array:
	return ["dark", "mint", "ice", "forest", "chocolate"]

# Для совместимости
static var LABEL_COLOR = BUTTON_TEXT
static var PANEL_BG_COLOR = PANEL_BG
static var PANEL_BORDER_COLOR = PANEL_BORDER
const PANEL_BORDER_WIDTH = 1
static var POPUP_BG_COLOR = POPUP_BG
static var POPUP_BORDER_COLOR = POPUP_BORDER
static var POPUP_HOVER_COLOR = POPUP_ITEM_HOVER
static var POPUP_TEXT_COLOR = POPUP_TEXT
static var TREE_BG_COLOR = TREE_BG
static var TREE_HOVER_COLOR = TREE_HOVER
static var TREE_SELECTED_COLOR = TREE_SELECTED
static var TREE_TEXT_COLOR = TREE_TEXT

# ==================== СТИЛИ ПАНЕЛЕЙ ====================
static func panel_style() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = PANEL_BG
	style.border_color = PANEL_BORDER
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style

# ==================== СТИЛИ КНОПОК ====================
#
# ЕДИНЫЕ ВНУТРЕННИЕ ОТСТУПЫ. Без content_margin текст прилипал к рамке, и
# кнопки выглядели «наваленными»: у одной текст у края, у другой с отступом,
# высота гуляла от строки к строке. Один набор отступов на все состояния
# (normal/hover/pressed/focus) выравнивает высоту кнопок по всему редактору.
const BTN_PAD_H := 8
const BTN_PAD_V := 4

static func _apply_button_padding(style: StyleBoxFlat) -> void:
	style.content_margin_left = BTN_PAD_H
	style.content_margin_right = BTN_PAD_H
	style.content_margin_top = BTN_PAD_V
	style.content_margin_bottom = BTN_PAD_V

static func button_normal() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = BUTTON_BG
	style.border_color = BUTTON_BORDER
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	_apply_button_padding(style)
	return style

static func button_hover() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = BUTTON_BG_HOVER
	style.border_color = BUTTON_BORDER_HOVER
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	_apply_button_padding(style)
	return style

static func button_pressed() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = BUTTON_BG_PRESSED
	style.border_color = BUTTON_BORDER
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	_apply_button_padding(style)
	return style


# ==================== ПУНКТЫ ВЕРХНЕГО МЕНЮ ====================
# Компактный стиль для File / Edit / Test в верхней панели.
#
# ПОЧЕМУ ОТДЕЛЬНЫЙ СТИЛЬ, А НЕ button_normal().
# Общие кнопки редактора (инструменты, свойства) рассчитаны на широкую
# плашку: отступ 8 px по горизонтали и 4 px по вертикали. Для подписей
# «File» / «Edit» / «Test/Debug» это давало заметно больше воздуха, чем
# нужно — кнопки выходили шире и выше текста, и в панели они выглядели
# «наваленными» с большими пробелами.
#
# Здесь: 6 px по горизонтали, 2 px по вертикали, а в состоянии покоя фон
# ПРОЗРАЧНЫЙ — пункты читаются как подписи меню (как в Roblox Studio), а
# не как кнопки. Подсветка и рамка появляются только при наведении.
static func menu_button_style(hover: bool = false, pressed: bool = false) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	if pressed:
		style.bg_color = BUTTON_BG_PRESSED
	elif hover:
		style.bg_color = BUTTON_BG_HOVER
	else:
		# Обычное состояние — прозрачное
		style.bg_color = Color(0, 0, 0, 0)
	if hover or pressed:
		style.border_color = BUTTON_BORDER_HOVER if hover else BUTTON_BORDER
		style.set_border_width_all(1)
	else:
		style.set_border_width_all(0)
	style.set_corner_radius_all(0)
	style.content_margin_left = 6
	style.content_margin_right = 6
	style.content_margin_top = 2
	style.content_margin_bottom = 2
	return style


# ==================== СТИЛИ POPUP MENU ====================
# Меню: ПРЯМЫЕ углы (без скруглений) — как в Roblox Studio и в самом Godot.
#
# ПРО ТЕНЬ. StyleBoxFlat.shadow_size рисует тень ЗА пределами панели, а
# PopupMenu при embed_subwindows=true не выходит за границы своего окна —
# тень обрезалась, и её не было видно вовсе.
#
# Поэтому тень ИМИТИРУЕТСЯ светлой рамкой: рамка отделяет меню от фона.
# Визуально читается так же, но не зависит от обрезки.
static func popup_menu_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = POPUP_BG
	# Рамка чуть светлее фона — граница меню видна на любом фоне
	style.border_color = POPUP_BORDER_STRONG
	style.set_border_width_all(1)
	style.set_corner_radius_all(0)
	# ВНУТРЕННИЕ ОТСТУПЫ НЕ ЗАДАЁМ.
	#
	# У PopupMenu есть свои отступы вокруг списка пунктов. Дополнительные
	# content_margin складывались с ними, и меню выглядело раздутым: текст
	# далеко от края, между пунктами лишняя пустота.
	#
	# Тень оставляем: в нативном режиме она работает, во встроенном просто
	# обрежется — вреда нет.
	style.shadow_color = Color(0, 0, 0, 0.5)
	style.shadow_size = 6
	style.shadow_offset = Vector2(2, 3)
	return style


# Стиль ОКНА палитры и диалогов: прямая рамка в 2 px и внутренняя тень.
#
# Двойная рамка (2 px) задумана как имитация тени: тёмная внешняя часть
# плюс светлая — так окно отделяется от 3D-вида даже когда настоящая тень
# обрезается по границам окна.
static func popup_window_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = POPUP_BG
	style.border_color = POPUP_BORDER_STRONG
	style.set_border_width_all(2)
	style.set_corner_radius_all(0)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	style.shadow_color = Color(0, 0, 0, 0.6)
	style.shadow_size = 10
	style.shadow_offset = Vector2(0, 3)
	return style


# Стиль КОРНЕВОЙ ПАНЕЛИ ОКНА редактора (Output и любые Window).
#
# ЗАЧЕМ ОТДЕЛЬНЫЙ СТИЛЬ. panel_style() — это панель ВНУТРИ главного окна:
# тонкая тёмная рамка без акцента. Когда та же панель становится корнем
# отдельного окна, она выглядит «плоско» — нет отделения от содержимого и
# не совпадает с палитрой остальных окон редактора.
#
# Здесь: тонкая акцентная рамка (1 px), фон панели редактора, поле-отступ,
# чтобы содержимое не прилипало к краю окна. Углы ПРЯМЫЕ.
static func window_panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL_BG
	style.border_color = POPUP_BORDER_STRONG
	style.set_border_width_all(1)
	style.set_corner_radius_all(0)
	# Поле 2 px: объём содержимого окна выделяется внутри рамки
	style.content_margin_left = 2
	style.content_margin_right = 2
	style.content_margin_top = 2
	style.content_margin_bottom = 2
	return style


# Стиль ДИАЛОГА-ОКНА (предупреждения): акцентная рамка и тень.
#
# border_color — цвет рамки: для ошибок красноватый, для обычных сообщений
# нейтральный. Тень обязательна: у Window без неё нет визуальной границы с
# тем, что под ним.
static func dialog_window_style(border_color: Color = Color(0.42, 0.18, 0.18)) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.09, 0.09, 0.1)
	style.border_color = border_color
	style.set_border_width_all(2)
	style.set_corner_radius_all(0)
	# Внутренний отступ: содержимое не прилипает к рамке
	style.content_margin_left = 2
	style.content_margin_right = 2
	style.content_margin_top = 2
	style.content_margin_bottom = 2
	style.shadow_color = Color(0, 0, 0, 0.65)
	style.shadow_size = 12
	style.shadow_offset = Vector2(0, 4)
	return style

static func popup_item_normal() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = POPUP_BG
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style

static func popup_item_hover() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = POPUP_ITEM_HOVER
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style

static func popup_item_pressed() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = POPUP_ITEM_PRESSED
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style

static func popup_separator() -> StyleBoxLine:
	var style = StyleBoxLine.new()
	style.color = POPUP_SEPARATOR
	style.thickness = 1
	return style

# ==================== СТИЛИ TREE ====================
static func tree_style() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = TREE_BG
	style.border_color = PANEL_BORDER
	style.border_width_left = 0
	style.border_width_right = 0
	style.border_width_top = 0
	style.border_width_bottom = 0
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style

static func tree_item_normal() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = TREE_BG
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style

static func tree_item_hover() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = TREE_HOVER
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style

static func tree_item_selected() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = TREE_SELECTED
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style

# ==================== СТИЛИ ПОЛЕЙ ВВОДА (LineEdit/SpinBox) ====================
static func line_edit_normal() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.07, 0.07)
	style.border_color = BUTTON_BORDER
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	style.content_margin_left = 4
	style.content_margin_right = 4
	style.content_margin_top = 2
	style.content_margin_bottom = 2
	return style

static func line_edit_focus() -> StyleBoxFlat:
	var style = line_edit_normal()
	style.border_color = Color(0.4, 0.4, 0.45)
	return style

# ==================== СТИЛИ ЧЕКБОКСОВ ====================
static func checkbox_normal() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.14, 0.14, 0.14)
	style.border_color = Color(0.3, 0.3, 0.3)
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style

static func checkbox_hover() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.16, 0.16, 0.16)
	style.border_color = Color(0.4, 0.4, 0.4)
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style

static func checkbox_pressed() -> StyleBoxFlat:
	var style = checkbox_hover()
	style.bg_color = Color(0.12, 0.12, 0.12)
	return style

static func checkbox_checked() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.2, 0.32, 0.45)
	style.border_color = Color(0.45, 0.58, 0.7)
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style

static func checkbox_checked_hover() -> StyleBoxFlat:
	var style = checkbox_checked()
	style.bg_color = Color(0.25, 0.37, 0.5)
	style.border_color = Color(0.5, 0.63, 0.75)
	return style
