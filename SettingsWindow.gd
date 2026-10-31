extends Window
class_name SettingsWindow

# ==================== SettingsWindow.gd ====================
# Окно настроек редактора: раздел General с выбором единиц измерения.
# Открывается из меню Edit -> Settings...
#
# Выбор единиц хранится в Units.current и сразу применяется к меткам
# инструментов (Move/Resize) — перезапуск не нужен.

const Units = preload("res://Units.gd")
const Stylesheet = preload("res://Stylesheet.gd")
# Глобальные настройки редактора (сохраняются между запусками)
const Settings = preload("res://Settings.gd")
# Режимы привязки к объектам (края/склоны/длина) и их главный флаг
const SnapModes = preload("res://SnapModes.gd")

const WINDOW_SIZE := Vector2i(460, 420)

# Левая колонка — список разделов, правая — содержимое выбранного
var _sections: ItemList
var _content: VBoxContainer
# Текущий выбранный раздел (пока только General)
var _current_section := "General"
# Ссылка на EditorUI: нужна, чтобы сообщить о смене единиц (поле Snap)
var editor: Control = null


func _ready():
	title = "Settings"
	size = WINDOW_SIZE
	min_size = Vector2i(360, 220)
	visible = false
	# Нативный крестик: без обработчика окно не закроется
	close_requested.connect(_on_close)
	_build_ui()


func _build_ui():
	var root := PanelContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	add_child(root)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 8)
	margin.add_theme_constant_override("margin_right", 8)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	root.add_child(margin)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	margin.add_child(row)

	# ---- Список разделов (стиль как у Tree в Explorer) ----
	_sections = ItemList.new()
	_sections.custom_minimum_size = Vector2(130, 0)
	_sections.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_sections.add_item("General")
	_sections.add_theme_stylebox_override("panel", Stylesheet.tree_style())
	_sections.add_theme_stylebox_override("selected", Stylesheet.tree_item_selected())
	_sections.add_theme_stylebox_override("hovered", Stylesheet.tree_item_hover())
	_sections.add_theme_stylebox_override("focus", Stylesheet.tree_style())
	_sections.add_theme_color_override("font_color", Stylesheet.TREE_TEXT)
	_sections.add_theme_color_override("font_selected_color", Stylesheet.BUTTON_TEXT_HOVER)
	_sections.add_theme_color_override("font_hovered_color", Stylesheet.BUTTON_TEXT_HOVER)
	_sections.add_theme_font_size_override("font_size", 11)
	_sections.item_selected.connect(_on_section_selected)
	row.add_child(_sections)

	var sep := VSeparator.new()
	row.add_child(sep)

	# ---- Содержимое раздела ----
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_child(scroll)

	_content = VBoxContainer.new()
	_content.add_theme_constant_override("separation", 6)
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_content)

	_build_general()


# ==================== Раздел General ====================

func _build_general():
	_content.add_child(_make_title("General"))

	# ---- Единицы измерения ----
	var unit_row := HBoxContainer.new()
	unit_row.add_theme_constant_override("separation", 6)

	var unit_label := Label.new()
	unit_label.text = "Units"
	unit_label.custom_minimum_size = Vector2(90, 0)
	unit_label.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	unit_row.add_child(unit_label)

	var unit_dd := OptionButton.new()
	unit_dd.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	unit_dd.focus_mode = Control.FOCUS_NONE
	unit_dd.custom_minimum_size = Vector2(0, 26)
	# Стиль как у кнопок редактора
	unit_dd.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	unit_dd.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	unit_dd.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	unit_dd.add_theme_stylebox_override("focus", Stylesheet.button_normal())
	unit_dd.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	unit_dd.add_theme_color_override("font_hover_color", Stylesheet.BUTTON_TEXT_HOVER)
	unit_dd.add_theme_font_size_override("font_size", 11)
	for u in Units.all_units():
		unit_dd.add_item(Units.display_name(u))
	# Выпадающий список — в стиле меню редактора
	var popup := unit_dd.get_popup()
	popup.add_theme_stylebox_override("panel", Stylesheet.popup_menu_style())
	popup.add_theme_stylebox_override("hover", Stylesheet.popup_item_hover())
	popup.add_theme_stylebox_override("separator", Stylesheet.popup_separator())
	popup.add_theme_color_override("font_color", Stylesheet.POPUP_TEXT)
	popup.add_theme_color_override("font_hover_color", Stylesheet.POPUP_TEXT_HOVER)
	popup.add_theme_font_size_override("font_size", 11)
	# Текущее значение
	var idx := Units.all_units().find(Units.current)
	unit_dd.select(idx if idx >= 0 else 0)
	unit_dd.item_selected.connect(_on_unit_selected)
	unit_row.add_child(unit_dd)

	_content.add_child(unit_row)

	# Пояснение
	var hint := Label.new()
	hint.text = "Applies to Move, Resize and Properties."
	hint.add_theme_font_size_override("font_size", 10)
	hint.add_theme_color_override("font_color", Color(0.65, 0.65, 0.65))
	_content.add_child(hint)

	# ---- FPS counter ----
	#
	# Счётчик кадров в углу вьюпорта: помогает оценить производительность
	# сцены и заметить просадки при большом числе блоков.
	var fps_row := HBoxContainer.new()
	fps_row.add_theme_constant_override("separation", 6)

	var fps_label := Label.new()
	fps_label.text = "FPS counter"
	fps_label.custom_minimum_size = Vector2(90, 0)
	fps_label.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	fps_row.add_child(fps_label)

	var fps_check := CheckButton.new()
	fps_check.button_pressed = Settings.fps_counter
	fps_check.focus_mode = Control.FOCUS_NONE
	fps_check.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	fps_check.toggled.connect(_on_fps_toggled)
	fps_row.add_child(fps_check)

	_content.add_child(fps_row)

	var fps_hint := Label.new()
	fps_hint.text = "Shows frames per second in the corner of the viewport."
	fps_hint.add_theme_font_size_override("font_size", 10)
	fps_hint.add_theme_color_override("font_color", Color(0.65, 0.65, 0.65))
	_content.add_child(fps_hint)

	# ---- Snap to objects (прилипание к объектам) ----
	#
	# ОТДЕЛЬНАЯ ОПЦИЯ. Когда включено, Move/Resize «прилипают» к соседним
	# блокам: края стыкуются, размер копируется, блок ложится на склон.
	# Это ПРИЯТНО для сборки из блоков, но при попытке засунуть объект
	# внутрь другого привязка срабатывает постоянно: каждый кадр обходятся
	# все блоки мира, и появляются заметные лаги.
	#
	# По умолчанию ВЫКЛЮЧЕНО: работает только сетка.
	var snap_row := HBoxContainer.new()
	snap_row.add_theme_constant_override("separation", 6)

	var snap_label := Label.new()
	snap_label.text = "Snap to objects"
	snap_label.custom_minimum_size = Vector2(90, 0)
	snap_label.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	snap_row.add_child(snap_label)

	var snap_check := CheckButton.new()
	snap_check.button_pressed = SnapModes.snap_to_objects_enabled
	snap_check.focus_mode = Control.FOCUS_NONE
	snap_check.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	snap_check.toggled.connect(_on_snap_to_objects_toggled)
	snap_row.add_child(snap_check)

	_content.add_child(snap_row)

	var snap_hint := Label.new()
	snap_hint.text = "Blocks stick to edges, slopes and sizes of neighbours.\n" \
		+ "Off by default: may cause lag on large scenes."
	snap_hint.add_theme_font_size_override("font_size", 10)
	snap_hint.add_theme_color_override("font_color", Color(0.65, 0.65, 0.65))
	_content.add_child(snap_hint)

	# ---- Day cycle (плавный цикл дня и ночи) ----
	#
	# Включённый цикл сам двигает время суток: солнце встаёт и садится,
	# небо, туман и ambient плавно переходят от дня к ночи. По умолчанию
	# выключен, чтобы выставленный вручную час не «убегал».
	var day_row := HBoxContainer.new()
	day_row.add_theme_constant_override("separation", 6)

	var day_label := Label.new()
	day_label.text = "Day cycle"
	day_label.custom_minimum_size = Vector2(90, 0)
	day_label.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	day_row.add_child(day_label)

	var day_check := CheckButton.new()
	day_check.button_pressed = Settings.day_cycle
	day_check.focus_mode = Control.FOCUS_NONE
	day_check.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	day_check.toggled.connect(_on_day_cycle_toggled)
	day_row.add_child(day_check)

	# Длительность суток в секундах
	var day_spin := SpinBox.new()
	day_spin.min_value = 10.0
	day_spin.max_value = 3600.0
	day_spin.step = 10.0
	day_spin.value = Settings.day_cycle_length
	day_spin.suffix = "s"
	day_spin.custom_minimum_size = Vector2(90, 0)
	day_spin.focus_mode = Control.FOCUS_NONE
	day_spin.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	day_spin.value_changed.connect(_on_day_length_changed)
	day_row.add_child(day_spin)

	_content.add_child(day_row)

	var day_hint := Label.new()
	day_hint.text = "Sun and sky move smoothly through the day.\n" \
		+ "Length — seconds per full 24h cycle."
	day_hint.add_theme_font_size_override("font_size", 10)
	day_hint.add_theme_color_override("font_color", Color(0.65, 0.65, 0.65))
	_content.add_child(day_hint)


func _make_title(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 14)
	l.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	return l


# ==================== Обработчики ====================

func _on_section_selected(index: int):
	var names := ["General"]
	if index < 0 or index >= names.size():
		return
	_current_section = names[index]
	for child in _content.get_children():
		child.queue_free()
	if _current_section == "General":
		_build_general()


func _on_unit_selected(index: int):
	var list := Units.all_units()
	if index < 0 or index >= list.size():
		return
	Units.current = list[index]
	print("📐 Units: ", Units.display_name(Units.current))
	# Сообщаем редактору: он перерисует поле Snap под новые единицы.
	if editor != null and is_instance_valid(editor):
		if editor.has_method("_refresh_snap_field_for_units"):
			editor._refresh_snap_field_for_units()
		if editor.has_method("_apply_grid_snap_to_connector"):
			editor._apply_grid_snap_to_connector()


# FPS-счётчик: сохраняем выбор и сразу показываем/скрываем его в редакторе.
func _on_fps_toggled(enabled: bool):
	Settings.set_fps_counter(enabled)
	print("📊 FPS counter: ", enabled)
	if editor != null and is_instance_valid(editor) \
			and editor.has_method("_set_fps_counter_visible"):
		editor._set_fps_counter_visible(enabled)


# Прилипание к объектам: включаем/выключаем все режимы сразу и запоминаем.
func _on_snap_to_objects_toggled(enabled: bool):
	SnapModes.set_snap_to_objects(enabled)
	print("🧲 Snap to objects: ", enabled)


# Плавный цикл дня и ночи: сохраняем и передаём редактору.
func _on_day_cycle_toggled(enabled: bool):
	Settings.set_day_cycle(enabled)
	print("🌅 Day cycle: ", enabled)
	if editor != null and is_instance_valid(editor) \
			and editor.has_method("_set_day_cycle_enabled"):
		editor._set_day_cycle_enabled(enabled)


# Длительность суток в секундах.
func _on_day_length_changed(seconds: float):
	Settings.set_day_cycle_length(seconds)
	if editor != null and is_instance_valid(editor) \
			and editor.has_method("_set_day_length"):
		editor._set_day_length(seconds)


func _on_close():
	visible = false

# Открыть окно (из EditorUIBuilder)
func open_window():
	# Пересобираем содержимое: единицы могли измениться
	for child in _content.get_children():
		child.queue_free()
	_build_general()
	popup_centered(WINDOW_SIZE)
