extends Object
class_name Actions

var ui: Control          
var move_tool_ref: Node  
var project_manager: ProjectManager
var main_node: Node
var file_dialog: FileDialog

func init(ui_node: Control, move_tool: Node, pm: ProjectManager = null, main: Node = null):
	ui = ui_node
	move_tool_ref = move_tool
	project_manager = pm
	main_node = main

func on_move_pressed():
	print("--- Move pressed ---")
	if ui and ui.has_method("toggle_move_tool"):
		ui.toggle_move_tool()

func on_file_menu_pressed(id: int):
	# id должны совпадать с пунктами меню в EditorUIBuilder._create_menus():
	# 0=New, 1=Open, 3=Save, 4=Save As, 6=Exit, 7=Register .mbproj
	match id:
		0:
			_on_new_project()
		1:
			_on_open_project()
		3:
			_on_save_project()
		4:
			_on_save_project_as()
		6:
			_on_exit()
		7:
			# Регистрация .mbproj в Windows (появление в «Открыть с помощью…»)
			if main_node and main_node.has_method("_register_mbproj_assoc"):
				main_node._register_mbproj_assoc()

func on_edit_menu_pressed(id: int):
	match id:
		0:
			# Undo — отмена последнего изменения мира
			if main_node and main_node.has_method("undo_last"):
				main_node.undo_last()
		1:
			# Redo — повтор отменённого
			if main_node and main_node.has_method("redo_last"):
				main_node.redo_last()
		10:
			# Settings... — окно настроек (раздел General: единицы измерения)
			if main_node and main_node.has_method("_open_settings"):
				main_node._open_settings()

func on_test_menu_pressed(id: int):
	match id:
		0:
			print("--- Play Game ---")
			# Переходим в игровой режим (Game.tscn)
			if main_node and main_node.has_method("play_game"):
				main_node.play_game()
		1:
			print("--- Output ---")
			# Native Output window (output.print and MisLua script errors)
			if main_node and main_node.has_method("_open_console"):
				main_node._open_console()

func _on_new_project():
	if project_manager == null:
		print("ProjectManager not initialized")
		return
	
	var project_name = "Project_" + Time.get_datetime_string_from_system().replace(":", "-").replace(" ", "_")
	project_manager.create_new_project(project_name)
	print("New project created: ", project_name)

func _on_open_project():
	if project_manager == null:
		print("ProjectManager not initialized")
		return
	
	_create_file_dialog()

func _create_file_dialog():
	if file_dialog != null:
		file_dialog.queue_free()
		file_dialog = null
	
	file_dialog = FileDialog.new()
	file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	file_dialog.add_filter("*.mbproj,*.json", "Mis Blocks Projects (*.mbproj, *.json)")
	file_dialog.add_filter("*.*", "All Files")
	file_dialog.title = "Open Project"
	file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	file_dialog.current_dir = "user://projects/"
	# Нативное окно Windows (Godot на десктопе использует системный диалог)
	file_dialog.use_native_dialog = true
	
	file_dialog.add_theme_stylebox_override("panel", _dialog_style())
	file_dialog.add_theme_stylebox_override("normal", _dialog_item_style())
	file_dialog.add_theme_stylebox_override("hover", _dialog_hover_style())
	file_dialog.add_theme_stylebox_override("pressed", _dialog_item_style())
	file_dialog.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
	file_dialog.add_theme_color_override("font_hover_color", Color(1.0, 1.0, 1.0))
	file_dialog.add_theme_font_size_override("font_size", 13)
	
	file_dialog.add_theme_stylebox_override("button_normal", _dialog_button_style())
	file_dialog.add_theme_stylebox_override("button_hover", _dialog_button_hover_style())
	file_dialog.add_theme_stylebox_override("button_pressed", _dialog_button_pressed_style())
	
	if main_node:
		main_node.add_child(file_dialog)
	
	file_dialog.file_selected.connect(_on_file_selected)
	file_dialog.canceled.connect(_on_file_dialog_canceled)
	
	file_dialog.popup_centered(Vector2(600, 400))

func _dialog_style() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.08, 0.08)
	style.border_color = Color(0.15, 0.15, 0.15)
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style

func _dialog_item_style() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.08, 0.08)
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style

func _dialog_hover_style() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.2, 0.2, 0.2)
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style

func _dialog_button_style() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.12, 0.12, 0.12)
	style.border_color = Color(0.2, 0.2, 0.2)
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style

func _dialog_button_hover_style() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.25, 0.25, 0.25)
	style.border_color = Color(0.35, 0.35, 0.35)
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style

func _dialog_button_pressed_style() -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.18, 0.18, 0.18)
	style.border_color = Color(0.25, 0.25, 0.25)
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style

func _on_file_selected(path: String):
	print("Selected file: ", path)
	
	if project_manager == null:
		print("ProjectManager not initialized")
		return
	
	var success = project_manager.load_project(path)
	if success:
		print("Project loaded successfully!")
	else:
		print("Failed to load project")

func _on_file_dialog_canceled():
	print("File selection canceled")

func _on_save_project():
	if project_manager == null:
		print("ProjectManager not initialized")
		return
	
	# Сначала обновляем блоки из живой сцены и сохраняем через GameMain,
	# иначе при работе без открытого файла можно перезаписать проект пустым.
	if main_node and main_node.has_method("save_project_from_menu"):
		main_node.save_project_from_menu()
		return
	
	if project_manager.get_project_path() != "":
		project_manager.save_project()
	else:
		_on_save_project_as()

func _on_save_project_as():
	if project_manager == null:
		print("ProjectManager not initialized")
		return
	
	var save_dialog = FileDialog.new()
	save_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	save_dialog.add_filter("*.mbproj", "Mis Blocks Project (*.mbproj)")
	save_dialog.add_filter("*.json", "Legacy JSON Project (*.json)")
	save_dialog.add_filter("*.*", "All Files")
	save_dialog.title = "Save Project As"
	save_dialog.access = FileDialog.ACCESS_FILESYSTEM
	save_dialog.current_dir = "user://projects/"
	# Нативное окно Windows (Godot на десктопе использует системный диалог)
	save_dialog.use_native_dialog = true
	
	save_dialog.add_theme_stylebox_override("panel", _dialog_style())
	save_dialog.add_theme_stylebox_override("normal", _dialog_item_style())
	save_dialog.add_theme_stylebox_override("hover", _dialog_hover_style())
	save_dialog.add_theme_stylebox_override("pressed", _dialog_item_style())
	save_dialog.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
	save_dialog.add_theme_color_override("font_hover_color", Color(1.0, 1.0, 1.0))
	save_dialog.add_theme_font_size_override("font_size", 13)
	
	save_dialog.add_theme_stylebox_override("button_normal", _dialog_button_style())
	save_dialog.add_theme_stylebox_override("button_hover", _dialog_button_hover_style())
	save_dialog.add_theme_stylebox_override("button_pressed", _dialog_button_pressed_style())
	
	if main_node:
		main_node.add_child(save_dialog)
	
	save_dialog.file_selected.connect(_on_save_file_selected.bind(save_dialog))
	save_dialog.popup_centered(Vector2(600, 400))

func _on_save_file_selected(path: String, dialog: FileDialog):
	print("Save to: ", path)
	
	if project_manager == null:
		print("ProjectManager not initialized")
		dialog.queue_free()
		return
	
	# Сохраняем ТЕКУЩИЕ данные (блоки + небо) в указанный файл, а НЕ
	# создаём новый пустой проект - иначе блоки исчезают из сцены.
	var success = project_manager.save_project_as(path)
	
	if success:
		print("Project saved as: ", path)
	else:
		print("Failed to save project")
	
	dialog.queue_free()

func on_resize_pressed():
	print("--- Resize pressed ---")
	if ui and ui.has_method("toggle_resize_tool"):
		ui.toggle_resize_tool()


func _on_exit():
	print("--- Exiting... ---")
	if main_node:
		main_node.get_tree().quit()
