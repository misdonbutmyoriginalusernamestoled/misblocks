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
# Метка процента чувствительности камеры (обновляется при движении слайдера).
var _camera_value_label: Label = null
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
	_sections.add_item("Camera")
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

	# ---- Discord Rich Presence ----
	#
	# Показывать в Discord, что открыта MisBlocks Studio и какой проект
	# редактируется. Работает только в собранной студии и только когда
	# Discord запущен; в Godot-редакторе статус не выставляется.
	var discord_row := HBoxContainer.new()
	discord_row.add_theme_constant_override("separation", 6)

	var discord_label := Label.new()
	discord_label.text = "Discord activity"
	discord_label.custom_minimum_size = Vector2(90, 0)
	discord_label.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	discord_row.add_child(discord_label)

	var discord_check := CheckButton.new()
	discord_check.button_pressed = Settings.get_discord_presence()
	discord_check.focus_mode = Control.FOCUS_NONE
	discord_check.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	discord_check.toggled.connect(_on_discord_toggled)
	discord_row.add_child(discord_check)

	_content.add_child(discord_row)

	var discord_hint := Label.new()
	discord_hint.text = "Shows the open project in Discord (standalone Studio only)."
	discord_hint.add_theme_font_size_override("font_size", 10)
	discord_hint.add_theme_color_override("font_color", Color(0.65, 0.65, 0.65))
	_content.add_child(discord_hint)

	# ---- UI Scale ----
	#
	# Переключатель масштаба интерфейса. По умолчанию 100%; авто по DPI
	# остаётся отдельным вариантом. Значение сохраняется и применяется
	# сразу, без перезапуска.
	var ui_row := HBoxContainer.new()
	ui_row.add_theme_constant_override("separation", 6)

	var ui_label := Label.new()
	ui_label.text = "UI Scale"
	ui_label.custom_minimum_size = Vector2(90, 0)
	ui_label.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	ui_row.add_child(ui_label)

	var ui_dd := OptionButton.new()
	ui_dd.name = "UIScaleDropdown"
	ui_dd.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ui_dd.focus_mode = Control.FOCUS_NONE
	ui_dd.custom_minimum_size = Vector2(0, 26)
	ui_dd.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	ui_dd.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	ui_dd.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	ui_dd.add_theme_stylebox_override("focus", Stylesheet.button_normal())
	ui_dd.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	ui_dd.add_theme_color_override("font_hover_color", Stylesheet.BUTTON_TEXT_HOVER)
	ui_dd.add_theme_font_size_override("font_size", 11)
	var ui_values := [Settings.UI_SCALE_AUTO, 1.0, 1.25, 1.5, 1.75, 2.0]
	var ui_names := ["Auto (system)", "100%", "125%", "150%", "175%", "200%"]
	for n in ui_names:
		ui_dd.add_item(n)
	var cfg_scale := Settings.ui_scale
	var ui_idx := 1
	if cfg_scale < 0.0:
		ui_idx = 0
	else:
		for i in range(1, ui_values.size()):
			if absf(ui_values[i] - cfg_scale) < 0.01:
				ui_idx = i
				break
	ui_dd.select(ui_idx)
	# Передаём индекс через метаданные, чтобы обработчик не зависел от
	# замыканий (GDScript их не поддерживает).
	ui_dd.set_meta("ui_values", ui_values)
	ui_dd.item_selected.connect(_on_ui_scale_selected)
	ui_row.add_child(ui_dd)
	_content.add_child(ui_row)

	var ui_hint := Label.new()
	ui_hint.text = "Default 100%. Scales panels, fonts and toolbars; 3D stays full resolution."
	ui_hint.add_theme_font_size_override("font_size", 10)
	ui_hint.add_theme_color_override("font_color", Color(0.65, 0.65, 0.65))
	_content.add_child(ui_hint)

	# ---- Theme ----
	var theme_row := HBoxContainer.new()
	theme_row.add_theme_constant_override("separation", 6)
	var theme_label := Label.new()
	theme_label.text = "Theme"
	theme_label.custom_minimum_size = Vector2(90, 0)
	theme_label.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	theme_row.add_child(theme_label)
	var theme_dd := OptionButton.new()
	theme_dd.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	theme_dd.focus_mode = Control.FOCUS_NONE
	theme_dd.custom_minimum_size = Vector2(0, 26)
	theme_dd.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	theme_dd.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	theme_dd.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	theme_dd.add_theme_stylebox_override("focus", Stylesheet.button_normal())
	theme_dd.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	theme_dd.add_theme_color_override("font_hover_color", Stylesheet.BUTTON_TEXT_HOVER)
	theme_dd.add_theme_font_size_override("font_size", 11)
	var theme_keys := ["dark", "mint", "ice", "forest", "chocolate"]
	var theme_names := ["Dark", "Mint", "Ice", "Forest", "Chocolate"]
	for n in theme_names:
		theme_dd.add_item(n)
	var tcur := Settings.get_editor_theme()
	var tidx := theme_keys.find(tcur)
	theme_dd.select(tidx if tidx >= 0 else 0)
	var tpopup := theme_dd.get_popup()
	tpopup.add_theme_stylebox_override("panel", Stylesheet.popup_menu_style())
	tpopup.add_theme_stylebox_override("hover", Stylesheet.popup_item_hover())
	tpopup.add_theme_color_override("font_color", Stylesheet.POPUP_TEXT)
	tpopup.add_theme_color_override("font_hover_color", Stylesheet.POPUP_TEXT_HOVER)
	theme_dd.set_meta("theme_keys", theme_keys)
	theme_dd.item_selected.connect(_on_theme_selected)
	theme_row.add_child(theme_dd)
	_content.add_child(theme_row)

	var theme_hint := Label.new()
	theme_hint.text = "Editor color theme. Applies after reopen/rebuild of some panels."
	theme_hint.add_theme_font_size_override("font_size", 10)
	theme_hint.add_theme_color_override("font_color", Color(0.65, 0.65, 0.65))
	_content.add_child(theme_hint)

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

	# ---- Shadows (тени от солнца) ----
	#
	# Мягкие тени дают объём сцене. Выключение делает освещение ровным и
	# «плоским» — полезно на слабых машинах и когда нужен классический
	# Roblox-вид без резких затемнений.
	var shadows_row := HBoxContainer.new()
	shadows_row.add_theme_constant_override("separation", 6)

	var shadows_label := Label.new()
	shadows_label.text = "Shadows"
	shadows_label.custom_minimum_size = Vector2(90, 0)
	shadows_label.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	shadows_row.add_child(shadows_label)

	var shadows_check := CheckButton.new()
	shadows_check.button_pressed = Settings.get_shadows()
	shadows_check.focus_mode = Control.FOCUS_NONE
	shadows_check.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	shadows_check.toggled.connect(_on_shadows_toggled)
	shadows_row.add_child(shadows_check)

	_content.add_child(shadows_row)

	var shadows_hint := Label.new()
	shadows_hint.text = "Sun shadows. Turn off for flat lighting and better performance."
	shadows_hint.add_theme_font_size_override("font_size", 10)
	shadows_hint.add_theme_color_override("font_color", Color(0.65, 0.65, 0.65))
	_content.add_child(shadows_hint)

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


# ==================== Раздел Camera ====================

# Чувствительность и инверсия игровой камеры. Значения читаются игроком
# при каждом движении мыши, поэтому применяются без перезапуска.
func _build_camera():
	_content.add_child(_make_title("Camera"))

	var sens_row := HBoxContainer.new()
	sens_row.add_theme_constant_override("separation", 6)

	var sens_label := Label.new()
	sens_label.text = "Sensitivity"
	sens_label.custom_minimum_size = Vector2(90, 0)
	sens_label.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	sens_row.add_child(sens_label)

	var sens_slider := HSlider.new()
	sens_slider.min_value = 10
	sens_slider.max_value = 300
	sens_slider.step = 5
	sens_slider.value = roundf(Settings.get_camera_sensitivity() * 100.0)
	sens_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sens_slider.custom_minimum_size = Vector2(0, 24)
	sens_slider.value_changed.connect(_on_camera_sensitivity_changed)
	sens_row.add_child(sens_slider)

	var sens_value := Label.new()
	sens_value.text = str(int(sens_slider.value)) + "%"
	sens_value.custom_minimum_size = Vector2(44, 0)
	sens_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	sens_value.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	_camera_value_label = sens_value
	sens_row.add_child(sens_value)
	_content.add_child(sens_row)

	var sens_hint := Label.new()
	sens_hint.text = "Mouse look speed in Play and the game client."
	sens_hint.add_theme_font_size_override("font_size", 10)
	sens_hint.add_theme_color_override("font_color", Color(0.65, 0.65, 0.65))
	_content.add_child(sens_hint)

	# ---- Инверсия осей ----
	var inv_x_row := HBoxContainer.new()
	inv_x_row.add_theme_constant_override("separation", 6)

	var inv_x_label := Label.new()
	inv_x_label.text = "Invert X"
	inv_x_label.custom_minimum_size = Vector2(90, 0)
	inv_x_label.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	inv_x_row.add_child(inv_x_label)

	var inv_x_check := CheckButton.new()
	inv_x_check.button_pressed = Settings.get_camera_invert_x()
	inv_x_check.focus_mode = Control.FOCUS_NONE
	inv_x_check.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	inv_x_check.toggled.connect(_on_camera_invert_x_toggled)
	inv_x_row.add_child(inv_x_check)
	_content.add_child(inv_x_row)

	var inv_x_hint := Label.new()
	inv_x_hint.text = "Swaps left and right mouse look."
	inv_x_hint.add_theme_font_size_override("font_size", 10)
	inv_x_hint.add_theme_color_override("font_color", Color(0.65, 0.65, 0.65))
	_content.add_child(inv_x_hint)

	var inv_y_row := HBoxContainer.new()
	inv_y_row.add_theme_constant_override("separation", 6)

	var inv_y_label := Label.new()
	inv_y_label.text = "Invert Y"
	inv_y_label.custom_minimum_size = Vector2(90, 0)
	inv_y_label.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	inv_y_row.add_child(inv_y_label)

	var inv_y_check := CheckButton.new()
	inv_y_check.button_pressed = Settings.get_camera_invert_y()
	inv_y_check.focus_mode = Control.FOCUS_NONE
	inv_y_check.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	inv_y_check.toggled.connect(_on_camera_invert_y_toggled)
	inv_y_row.add_child(inv_y_check)
	_content.add_child(inv_y_row)

	var inv_y_hint := Label.new()
	inv_y_hint.text = "Swaps up and down mouse look."
	inv_y_hint.add_theme_font_size_override("font_size", 10)
	inv_y_hint.add_theme_color_override("font_color", Color(0.65, 0.65, 0.65))
	_content.add_child(inv_y_hint)


func _make_title(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 14)
	l.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	return l


# ==================== Обработчики ====================

func _on_section_selected(index: int):
	var names := ["General", "Camera"]
	if index < 0 or index >= names.size():
		return
	_current_section = names[index]
	for child in _content.get_children():
		child.queue_free()
	if _current_section == "General":
		_build_general()
	elif _current_section == "Camera":
		_build_camera()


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


# Discord Rich Presence: сохраняем выбор и сразу включаем/выключаем статус,
# не перезапуская студию.
func _on_discord_toggled(enabled: bool):
	Settings.set_discord_presence(enabled)
	print("🎮 Discord activity: ", enabled)
	var presence = get_node_or_null("/root/DiscordPresence")
	if presence != null and presence.has_method("apply_settings"):
		presence.apply_settings()


# Прилипание к объектам: включаем/выключаем все режимы сразу и запоминаем.
func _on_theme_selected(index: int):
	for c in _content.get_children():
		if c is HBoxContainer:
			for gc in c.get_children():
				if gc is OptionButton and gc.has_meta("theme_keys"):
					var keys: Array = gc.get_meta("theme_keys")
					if index >= 0 and index < keys.size():
						Settings.set_editor_theme(str(keys[index]))
						if editor != null and is_instance_valid(editor) and editor.has_method("apply_ui_theme"):
							editor.apply_ui_theme()
					return

# Масштаб интерфейса: сохраняем и сразу перестраиваем окно и панели.
func _on_ui_scale_selected(index: int):
	var dd := _content.find_child("UIScaleDropdown", true, false)
	if dd == null:
		return
	var values: Array = dd.get_meta("ui_values", [])
	if index < 0 or index >= values.size():
		return
	Settings.set_ui_scale(float(values[index]))
	Settings.apply_window_scale(Settings.get_ui_scale())
	if editor != null and is_instance_valid(editor) \
			and editor.has_method("_apply_ui_scale_to_ui"):
		editor._apply_ui_scale_to_ui()
	print("🖥️ UI scale: ", Settings.get_ui_scale())


func _on_snap_to_objects_toggled(enabled: bool):
	SnapModes.set_snap_to_objects(enabled)
	print("🧲 Snap to objects: ", enabled)


# Чувствительность и инверсия камеры: сохраняем сразу, игрок читает
# значения из Settings при каждом движении мыши.
func _on_camera_sensitivity_changed(value: float):
	Settings.set_camera_sensitivity(value / 100.0)
	if _camera_value_label != null and is_instance_valid(_camera_value_label):
		_camera_value_label.text = str(int(value)) + "%"


func _on_camera_invert_x_toggled(enabled: bool):
	Settings.set_camera_invert_x(enabled)
	print("🎥 Camera invert X: ", enabled)


func _on_camera_invert_y_toggled(enabled: bool):
	Settings.set_camera_invert_y(enabled)
	print("🎥 Camera invert Y: ", enabled)


# Плавный цикл дня и ночи: сохраняем и передаём редактору.
func _on_shadows_toggled(enabled: bool):
	Settings.set_shadows(enabled)
	print("☀️ Shadows: ", enabled)
	# Применяем ко всем солнцам в дереве — в редакторе их может быть
	# несколько (сцена, превью, меню).
	var root := get_tree().root if is_inside_tree() else null
	if root != null:
		for n in root.find_children("*", "DirectionalLight3D", true, false):
			if n is DirectionalLight3D:
				(n as DirectionalLight3D).shadow_enabled = enabled
	if editor != null and is_instance_valid(editor) \
			and editor.has_method("_apply_shadows_enabled"):
		editor._apply_shadows_enabled(enabled)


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
	if _current_section == "Camera":
		_build_camera()
	else:
		_build_general()
	# Окно встроено в главное (embed_subwindows) и наследует его масштаб,
	# поэтому размер задаётся в дизайнерских координатах — движок увеличит
	# его сам ровно один раз.
	popup_centered(WINDOW_SIZE)
