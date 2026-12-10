# EditorTabsAndWindows.gd
# Управление вкладками (View/Script), консолью MisLua, диалогами переименования, окном настроек и счетчиком FPS.
class_name EditorTabsAndWindows
extends RefCounted

const MisLuaConsoleUI = preload("res://mislua/MisLuaConsole.gd")
const SettingsWindowUI = preload("res://SettingsWindow.gd")

var builder: Node = null

var _active_tab: String = "view"
var _script_tab_open: bool = false
var tab_view_btn: Button = null
var tab_script_btn: Button = null

var console: Window = null
var settings_window: Window = null
var fps_label: Label = null
var _gpu_name := ""
# Первые полтора секунды после старта счётчик врёт (шейдеры/загрузка сцены),
# поэтому цифры не показываем — иначе видно пугающее «1 FPS».
var _fps_start_ms := 0

var rename_dialog: AcceptDialog = null
var rename_line: LineEdit = null
var _rename_target_id: String = ""

var script_rename_dialog: AcceptDialog = null
var script_rename_line: LineEdit = null
var _script_rename_target_id: String = ""

func _init(p_builder: Node = null) -> void:
	builder = p_builder

# ==================== ВКЛАДКИ ====================

func create_tabs() -> void:
	if builder == null or builder.layout == null:
		return
	var tab_bar = builder.layout.get_meta("tab_bar_container", null)
	if tab_bar == null:
		print("❌ tab_bar_container not found in Layout!")
		return
	for child in tab_bar.get_children():
		child.queue_free()
	
	tab_view_btn = make_tab_button("View")
	tab_view_btn.pressed.connect(func(): show_tab("view"))
	tab_bar.add_child(tab_view_btn)
	
	tab_script_btn = make_tab_button("Script")
	tab_script_btn.visible = false
	tab_script_btn.pressed.connect(func(): show_tab("script"))
	tab_bar.add_child(tab_script_btn)
	
	show_tab("view")

func make_tab_button(text: String) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.toggle_mode = true
	btn.custom_minimum_size = Vector2(110, 22)
	btn.focus_mode = Control.FOCUS_NONE
	btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	btn.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	btn.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	btn.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	btn.add_theme_stylebox_override("focus", Stylesheet.button_normal())
	btn.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	return btn

func show_tab(tab_name: String) -> void:
	_active_tab = tab_name
	var panel = builder.layout.get_meta("script_view_panel", null) if (builder != null and builder.layout != null) else null
	if panel:
		panel.visible = (tab_name == "script")
	if tab_view_btn:
		tab_view_btn.button_pressed = (tab_name == "view")
	if tab_script_btn:
		tab_script_btn.button_pressed = (tab_name == "script")
		tab_script_btn.visible = _script_tab_open
	print("🗂️ Tab: ", tab_name)

func open_script_tab() -> void:
	_script_tab_open = true
	show_tab("script")

func close_script_tab() -> void:
	_script_tab_open = false
	if builder != null and builder.my_explorer and builder.my_explorer.has_method("deselect_all"):
		builder.my_explorer.deselect_all()
	show_tab("view")

# ==================== КОНСОЛЬ ====================

func create_console() -> void:
	console = MisLuaConsoleUI.new()
	if builder != null:
		builder.add_child(console)

func open_console() -> void:
	if console == null:
		create_console()
	if console and console.has_method("open_console"):
		console.open_console()

func console_log(text: String) -> void:
	console_log_level(text, MisLuaConsole.Level.INFO)

func console_log_level(text: String, level: int = MisLuaConsole.Level.INFO) -> void:
	print("[MisLua] ", text)
	if console and console.has_method("log_line"):
		console.log_line(text, level)

# ==================== ДИАЛОГИ ПЕРЕИМЕНОВАНИЯ ====================

func show_script_rename_dialog(script_id: String) -> void:
	if script_rename_dialog == null:
		script_rename_dialog = AcceptDialog.new()
		script_rename_dialog.title = "Rename Script"
		script_rename_dialog.ok_button_text = "OK"
		script_rename_dialog.add_theme_stylebox_override("panel", Stylesheet.popup_menu_style())
		script_rename_line = LineEdit.new()
		script_rename_line.custom_minimum_size = Vector2(260, 0)
		script_rename_line.placeholder_text = "New script name"
		script_rename_line.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
		script_rename_line.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
		script_rename_line.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
		script_rename_dialog.add_child(script_rename_line)
		script_rename_dialog.register_text_enter(script_rename_line)
		if builder != null:
			builder.add_child(script_rename_dialog)
		script_rename_dialog.confirmed.connect(_on_script_rename_confirmed)
	_script_rename_target_id = script_id
	script_rename_line.text = ""
	script_rename_dialog.popup_centered(Vector2i(320, 110))
	script_rename_line.grab_focus()

func _on_script_rename_confirmed() -> void:
	var name = script_rename_line.text.strip_edges()
	if name != "" and _script_rename_target_id != "":
		var gm = builder._get_game_main() if builder != null and builder.has_method("_get_game_main") else null
		if gm and gm.has_method("rename_script"):
			gm.rename_script(_script_rename_target_id, name)
		if builder != null and builder.has_method("_refresh_scripts_in_explorer"):
			builder._refresh_scripts_in_explorer()
		if builder != null and builder.script_editor and builder.script_editor.current_script_id == _script_rename_target_id:
			builder.script_editor.open_script(_script_rename_target_id)

func show_rename_dialog(block_id: String) -> void:
	if rename_dialog == null:
		rename_dialog = AcceptDialog.new()
		rename_dialog.title = "Rename Block"
		rename_dialog.ok_button_text = "OK"
		rename_dialog.add_theme_stylebox_override("panel", Stylesheet.popup_menu_style())
		rename_line = LineEdit.new()
		rename_line.custom_minimum_size = Vector2(260, 0)
		rename_line.placeholder_text = "New name"
		rename_line.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
		rename_line.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
		rename_line.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
		rename_dialog.add_child(rename_line)
		rename_dialog.register_text_enter(rename_line)
		if builder != null:
			builder.add_child(rename_dialog)
		rename_dialog.confirmed.connect(_on_rename_confirmed)
	_rename_target_id = block_id
	rename_line.text = ""
	rename_dialog.popup_centered(Vector2i(320, 110))
	rename_line.grab_focus()

func _on_rename_confirmed() -> void:
	var name = rename_line.text.strip_edges()
	if name != "" and _rename_target_id != "":
		var conn = builder._ensure_connector() if builder != null and builder.has_method("_ensure_connector") else null
		if conn and conn.has_method("rename_block"):
			conn.rename_block(_rename_target_id, name)

# ==================== НАСТРОЙКИ И FPS ====================

func open_settings() -> void:
	if settings_window == null or not is_instance_valid(settings_window):
		settings_window = SettingsWindowUI.new()
		settings_window.editor = builder
		if builder != null:
			builder.add_child(settings_window)
	settings_window.open_window()

func ensure_fps_label() -> void:
	if fps_label != null and is_instance_valid(fps_label):
		return
	fps_label = Label.new()
	fps_label.name = "FpsCounter"
	fps_label.add_theme_font_size_override("font_size", 12)
	fps_label.add_theme_color_override("font_color", Color(1, 1, 1))
	fps_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	fps_label.add_theme_constant_override("outline_size", 4)
	fps_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fps_label.set_anchors_preset(Control.PRESET_TOP_LEFT)
	fps_label.position = Vector2(8, 6)
	_fps_start_ms = Time.get_ticks_msec()
	_gpu_name = RenderingServer.get_video_adapter_name()
	var host: Control = (builder.layout.viewport_panel_ref if (builder != null and builder.layout != null) else builder)
	if host != null:
		host.add_child(fps_label)

func set_fps_counter_visible(enabled: bool) -> void:
	if enabled:
		ensure_fps_label()
	if fps_label != null and is_instance_valid(fps_label):
		fps_label.visible = enabled

func update_fps_counter() -> void:
	if fps_label == null or not is_instance_valid(fps_label) or not fps_label.visible:
		return
	if Time.get_ticks_msec() - _fps_start_ms < 1500:
		fps_label.text = ""
		return
	var fps := Engine.get_frames_per_second()
	fps_label.text = "%d FPS\n%s" % [fps, _gpu_name]
