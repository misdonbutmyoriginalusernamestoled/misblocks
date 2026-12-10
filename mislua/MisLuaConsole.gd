extends Window
class_name MisLuaConsole

# ==================== MisLuaConsole.gd ====================
# Окно Output (как в Roblox Studio): вывод скриптов MisLua (output.print /
# print), сообщения редактора и ошибки выполнения.
#
# Режимы:
#  - ПРИКРЕПЛЁННЫЙ (по умолчанию): панель внизу редактора, вьюпорт и правая
#    панель (Properties) ужимаются снизу (Layout.set_output_dock).
#  - ОТКРЕПЛЁННЫЙ: нативное системное окно (embed_subwindows=false).
# Всё управление — в меню «⋮»: Dock/Undock, Auto-scroll, Copy All, Clear.
# Контент переносится между доком и окном без потери истории (буфер _lines).
#
# Строки имеют уровень (info/warn/error), таймстамп и цвет. Палитра —
# нейтральная, без синего (синий в редакторе не используется).

enum Level { INFO, WARN, ERROR }

const MAX_LINES := 2000
const SettingsScript = preload("res://Settings.gd")
const WINDOW_SIZE := Vector2i(680, 360)

# Пункты меню «⋮»
const ID_DOCK := 0
const ID_AUTOSCROLL := 1
const ID_COPY := 2
const ID_CLEAR := 3
const ID_COPY_SELECTED := 4

var output_view: RichTextLabel
var menu_btn: MenuButton
var status_label: Label

var _popup: PopupMenu
var _view_menu: PopupMenu
var _lines: Array = []   # {"text": String, "level": int, "ts": String}
var _content: Control = null    # корневой контент (переносится док<->окно)
var _docked := false
var _first_open := true
var _auto_scroll := true

func _ready():
	title = "Output"
	size = WINDOW_SIZE
	min_size = Vector2i(320, 160)
	visible = false
	# Нативный крестик в заголовке Window: в Godot 4 без обработчика
	# close_requested окно не закрывается само.
	close_requested.connect(_on_close)
	_style_window_theme()
	_build_content()

func _build_content():
	# Контент строится ОДИН раз и переносится между окном и доком лейаута.
	# PanelContainer с полными якорями заполняет любой родитель.
	_content = PanelContainer.new()
	# Стиль КОРНЯ ОКНА: тонкая акцентная рамка и прямые углы.
	# Раньше здесь стоял panel_style() — панель редактора без акцента: когда
	# она становится корнем отдельного окна, рамка сливается с содержимым.
	_content.add_theme_stylebox_override("panel", Stylesheet.window_panel_style())
	_content.anchor_right = 1.0
	_content.anchor_bottom = 1.0

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 8)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_right", 8)
	margin.add_theme_constant_override("margin_bottom", 6)
	_content.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	margin.add_child(vbox)

	# Шапка: «⋮» слева — все действия в выпадающем меню
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 6)

	menu_btn = MenuButton.new()
	menu_btn.text = "⋮"
	menu_btn.focus_mode = Control.FOCUS_NONE
	_style_menu_button(menu_btn)

	_popup = menu_btn.get_popup()
	_style_popup(_popup)
	_popup.add_item("Dock", ID_DOCK)
	_popup.add_separator()
	_popup.add_check_item("Auto-scroll", ID_AUTOSCROLL)
	_popup.set_item_checked(ID_AUTOSCROLL, _auto_scroll)
	_popup.add_separator()
	_popup.add_item("Copy Selected", ID_COPY_SELECTED)
	_popup.add_item("Copy All", ID_COPY)
	_popup.add_item("Clear", ID_CLEAR)
	_popup.id_pressed.connect(_on_menu_pressed)
	_popup.about_to_popup.connect(_on_menu_about_to_popup)
	header.add_child(menu_btn)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)

	vbox.add_child(header)

	output_view = RichTextLabel.new()
	output_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	output_view.bbcode_enabled = false
	output_view.scroll_following = true
	output_view.fit_content = false
	# Текст можно выделять мышью (для копирования фрагмента)
	output_view.selection_enabled = true
	# Ctrl+C по выделению и фокус с клавиатуры.
	output_view.shortcut_keys_enabled = true
	output_view.focus_mode = Control.FOCUS_ALL
	output_view.gui_input.connect(_on_output_gui_input)
	output_view.add_theme_font_override("normal_font", ThemeDB.fallback_font)
	output_view.add_theme_font_size_override("normal_font_size", 13)
	output_view.add_theme_color_override("selection_color", Color(0.3, 0.3, 0.3, 0.5))
	output_view.add_theme_stylebox_override("normal", _bg_style())
	vbox.add_child(output_view)
	_build_view_menu()

	status_label = Label.new()
	status_label.add_theme_font_size_override("font_size", 11)
	status_label.add_theme_color_override("font_color", Color(0.5, 0.5, 0.5))
	status_label.text = "0 lines"
	vbox.add_child(status_label)

	add_child(_content)
	log_line("Output ready", Level.INFO)

# Стиль по умолчанию для всех контролов окна (скроллбары и т.п.)
func _style_window_theme():
	var th := Theme.new()
	var track := StyleBoxFlat.new()
	track.bg_color = Color(0.05, 0.05, 0.05)
	track.corner_radius_top_left = 0
	track.corner_radius_top_right = 0
	track.corner_radius_bottom_left = 0
	track.corner_radius_bottom_right = 0
	var grab := StyleBoxFlat.new()
	grab.bg_color = Color(0.32, 0.32, 0.32)
	grab.corner_radius_top_left = 0
	grab.corner_radius_top_right = 0
	grab.corner_radius_bottom_left = 0
	grab.corner_radius_bottom_right = 0
	th.set_stylebox("scroll", "VScrollBar", track)
	th.set_stylebox("scrollbar", "VScrollBar", grab)
	theme = th

# «⋮» в стиле квадратных кнопок редактора
func _style_menu_button(btn: MenuButton):
	btn.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	btn.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	btn.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	btn.add_theme_stylebox_override("focus", Stylesheet.button_normal())
	btn.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	btn.add_theme_color_override("font_hover_color", Stylesheet.BUTTON_TEXT_HOVER)
	btn.add_theme_font_size_override("font_size", 15)

func _style_popup(popup: PopupMenu):
	popup.add_theme_stylebox_override("panel", Stylesheet.popup_menu_style())
	popup.add_theme_stylebox_override("normal", Stylesheet.popup_item_normal())
	popup.add_theme_stylebox_override("hover", Stylesheet.popup_item_hover())
	popup.add_theme_stylebox_override("pressed", Stylesheet.popup_item_pressed())
	popup.add_theme_stylebox_override("separator", Stylesheet.popup_separator())
	popup.add_theme_color_override("font_color", Stylesheet.POPUP_TEXT_COLOR)

func _bg_style() -> StyleBox:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.07, 0.09)
	sb.corner_radius_top_left = 0
	sb.corner_radius_top_right = 0
	sb.corner_radius_bottom_left = 0
	sb.corner_radius_bottom_right = 0
	return sb

# ---------------------------------------------------------------- логи

# Добавить строку вывода любого уровня (Level.INFO / WARN / ERROR).
func log_line(text: String, level: int = Level.INFO):
	if output_view == null:
		return
	var e := {
		"text": text,
		"level": level,
		"ts": Time.get_time_string_from_system(),
	}
	_lines.append(e)
	if _lines.size() > MAX_LINES:
		_lines.pop_front()
		_rebuild_view()
	else:
		_append_entry(e)
	status_label.text = str(_lines.size()) + " lines"

# Совместимость со старыми вызовами (Runtime.on_log / _console_log).
func append_line(text: String):
	log_line(text, Level.INFO)

func _append_entry(e: Dictionary):
	var level: int = e["level"]
	var col := _level_color(level)
	# Таймстамп — приглушённый; уровень и текст — цветом уровня
	output_view.push_color(Color(0.5, 0.5, 0.5))
	output_view.add_text("[" + str(e["ts"]) + "] ")
	output_view.pop()
	if level != Level.INFO:
		output_view.push_color(col)
		output_view.add_text(("WARN " if level == Level.WARN else "ERROR ") + "| ")
		output_view.pop()
	output_view.push_color(col)
	output_view.add_text(str(e["text"]))
	output_view.pop()
	output_view.newline()

func _level_color(level: int) -> Color:
	match level:
		Level.WARN:
			return Color(1.0, 0.8, 0.35)
		Level.ERROR:
			return Color(1.0, 0.38, 0.38)
		_:
			return Color(0.85, 0.85, 0.85)

func _rebuild_view():
	output_view.clear()
	for e in _lines:
		_append_entry(e)

func clear_console():
	_lines.clear()
	if output_view:
		output_view.clear()
	if status_label:
		status_label.text = "0 lines"

# ------------------------------------------------------- док / ан-док

func _get_layout():
	var p = get_parent()
	if p == null:
		return null
	return p.get("layout")

# Прикрепить вниз редактора: контент переносится в output_dock лейаута,
# вьюпорт и правая панель ужимаются (Layout.set_output_dock).
func _dock_to_editor():
	var layout = _get_layout()
	if layout == null or layout.output_dock == null:
		return
	hide()
	if _content.get_parent() == self:
		remove_child(_content)
	layout.output_dock.add_child(_content)
	layout.set_output_dock(true)
	_docked = true

# Открепить: контент возвращается в нативное окно и окно показывается.
func _undock_to_window():
	var layout = _get_layout()
	if layout:
		if _content.get_parent() != self:
			var parent = _content.get_parent()
			if parent:
				parent.remove_child(_content)
			add_child(_content)
		layout.set_output_dock(false)
	_docked = false
	popup_centered(WINDOW_SIZE)
	grab_focus()

func _on_dock_toggled():
	if _docked:
		_undock_to_window()
	else:
		_dock_to_editor()

# Открыть Output: первое открытие — прикреплённым снизу; дальше — как было.
func open_console():
	if _first_open:
		_first_open = false
		_dock_to_editor()
		return
	if _docked:
		var layout = _get_layout()
		if layout:
			layout.set_output_dock(true)
		return
	popup_centered(WINDOW_SIZE)
	grab_focus()

# ------------------------------------------------------ меню «⋮»

func _on_menu_about_to_popup():
	if _popup == null:
		return
	_popup.set_item_text(ID_DOCK, "Undock" if _docked else "Dock")
	_popup.set_item_checked(ID_AUTOSCROLL, _auto_scroll)

func _on_menu_pressed(id: int):
	match id:
		ID_DOCK:
			_on_dock_toggled()
		ID_AUTOSCROLL:
			# Переключаем вручную — не полагаемся на автопереключение PopupMenu
			_auto_scroll = not _auto_scroll
			_popup.set_item_checked(ID_AUTOSCROLL, _auto_scroll)
			_on_auto_scroll_toggled(_auto_scroll)
		ID_COPY_SELECTED:
			_copy_selected()
		ID_COPY:
			_on_copy_all()
		ID_CLEAR:
			_on_clear()

# ---------------------------------------------------------- копирование

# Контекстное меню прямо в тексте вывода: ПКМ -> Copy Selected / Copy All.
func _build_view_menu():
	_view_menu = PopupMenu.new()
	_style_popup(_view_menu)
	_view_menu.add_item("Copy Selected", ID_COPY_SELECTED)
	_view_menu.add_item("Copy All", ID_COPY)
	_view_menu.add_separator()
	_view_menu.add_item("Clear", ID_CLEAR)
	_view_menu.id_pressed.connect(_on_menu_pressed)
	_content.add_child(_view_menu)

func _on_output_gui_input(event: InputEvent):
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			_show_view_menu()
			output_view.accept_event()
	elif event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and not key.echo and key.ctrl_pressed \
				and key.keycode == KEY_C:
			if _copy_selected() == "":
				_on_copy_all()
			output_view.accept_event()

func _show_view_menu():
	if _view_menu == null:
		return
	var pos := Vector2i(output_view.get_screen_position()
			+ output_view.get_local_mouse_position())
	_view_menu.popup(Rect2i(pos, Vector2i.ZERO))

# Копирует выделенный фрагмент. Возвращает скопированный текст.
func _copy_selected() -> String:
	if output_view == null:
		return ""
	var sel := output_view.get_selected_text()
	if sel != "":
		DisplayServer.clipboard_set(sel)
	return sel

# ---------------------------------------------------------- обработчики

func _on_auto_scroll_toggled(on: bool):
	_auto_scroll = on
	if output_view:
		output_view.scroll_following = on
		if on:
			output_view.scroll_to_line(output_view.get_line_count() - 1)

func _on_clear():
	clear_console()

func _on_copy_all():
	if output_view == null:
		return
	# .text у RichTextLabel пуст при выводе через add_text(); get_parsed_text()
	# возвращает именно то, что видно в панели (с таймстампами и ошибками).
	var txt := output_view.get_parsed_text()
	if txt == "":
		var parts: Array = []
		for e in _lines:
			parts.append("[" + str(e.get("ts", "")) + "] " + str(e.get("text", "")))
		txt = "\n".join(parts)
	if txt != "":
		DisplayServer.clipboard_set(txt)

func _on_close():
	hide()
