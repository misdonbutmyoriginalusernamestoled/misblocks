extends Node
class_name ProjectManager

signal project_loaded(project_data: Dictionary)
signal project_saved(project_data: Dictionary)
signal project_created(project_name: String)

var current_project_path: String = ""
var current_project_data: Dictionary = {}
var file_io: FileInteractions

const DEFAULT_SKY = {
	"top_color": "#4A90D9",
	"horizon_color": "#87CEEB",
	"ground_color": "#2C3E50"
}

# Глобальное освещение (раздел Lighting): время суток в часах 0-24.
# 12 = полдень, 0/24 = полночь.
#
# Время 10:00 (а не 15:00): в полдень и позже солнце стоит ВЫСОКО и светит
# почти отвесно, тени уходят ПОД блоки — их не видно, и кажется, что
# directional-света нет вообще. Утром солнце сбоку: тени длинные и читаются.
const DEFAULT_LIGHTING = {
	"time": 10.0
}

const DEFAULT_BLOCKS = []

const DEFAULT_SCRIPTS = []

# Версия схемы файла проекта (мигрируется при загрузке)
const FORMAT_VERSION = 2

func _init():
	file_io = FileInteractions.new()
	add_child(file_io)

func create_new_project(project_name: String, save_path: String = ""):
	if save_path.is_empty():
		save_path = "user://projects/"
	
	var error = DirAccess.make_dir_recursive_absolute(save_path)
	if error != OK:
		print("Failed to create directory: ", save_path, " error: ", error)
		return false
	
	var project_file = save_path + project_name + "." + file_io.PROJECT_EXT
	
	if FileAccess.file_exists(project_file):
		print("Project already exists: ", project_file)
		return false
	
	var project_data = {
		"meta": {
			"name": project_name,
			"format": FORMAT_VERSION,
			"created": Time.get_datetime_string_from_system(),
			"modified": Time.get_datetime_string_from_system()
		},
		"sky": DEFAULT_SKY,
		"lighting": DEFAULT_LIGHTING,
		"blocks": DEFAULT_BLOCKS,
		"entities": [],
		"scripts": DEFAULT_SCRIPTS
	}
	
	file_io.init(project_file, project_file.get_basename() + ".highlight.json")
	var success = file_io.save_json(project_data)
	
	if success:
		current_project_path = project_file
		current_project_data = project_data
		project_created.emit(project_name)
		ProjectSignals.project_loaded.emit(project_data)
		print("Project created: ", project_file)
		return true
	
	return false

func load_project(file_path: String):
	print("Loading project from: ", file_path)
	
	if not FileAccess.file_exists(file_path):
		print("Project file not found: ", file_path)
		return false
	
	file_io.init(file_path, file_path.get_basename() + ".highlight.json")
	var data = file_io.load_json_file(file_path)
	
	if data.is_empty():
		print("Failed to load project: ", file_path)
		return false
	
	current_project_data = _normalize_project_data(data, file_path)
	current_project_path = file_path
	
	print("Emitting project_loaded signal...")
	ProjectSignals.project_loaded.emit(current_project_data)
	
	print("Project loaded successfully: ", file_path)
	return true

# Приводит данные любого (старого или нового) файла проекта к единой схеме:
# ключи в нижнем регистре (entities вместо Entities), актуальный format.
func _normalize_project_data(data: Dictionary, file_path: String = "") -> Dictionary:
	var entities_data = data.get("entities", data.get("Entities", []))
	if typeof(entities_data) != TYPE_ARRAY:
		entities_data = []
	var out := {
		"meta": {
			"name": file_path.get_file().get_basename() if file_path != "" else "Project",
			"format": FORMAT_VERSION,
			"created": Time.get_datetime_string_from_system(),
			"modified": Time.get_datetime_string_from_system()
		},
		"sky": data.get("sky", DEFAULT_SKY),
		"lighting": data.get("lighting", DEFAULT_LIGHTING),
		"blocks": data.get("blocks", []),
		"entities": entities_data,
		"scripts": data.get("scripts", [])
	}
	return out

func save_project():
	if current_project_path.is_empty():
		print("No project loaded")
		return false
	
	if current_project_data.is_empty():
		print("No project data")
		return false
	
	var meta: Dictionary = current_project_data.get("meta", {})
	meta["modified"] = Time.get_datetime_string_from_system()
	meta["format"] = FORMAT_VERSION
	current_project_data["meta"] = meta
	var success = file_io.save_json(current_project_data)
	
	if success:
		ProjectSignals.project_saved.emit(current_project_data)
		print("Project saved: ", current_project_path)
		return true
	
	return false

func save_project_as(file_path: String) -> bool:
	# Сохраняет ТЕКУЩИЕ данные (блоки + небо) в указанный файл и делает его
	# текущим проектом. В отличие от create_new_project НЕ очищает блоки и
	# не применяет дефолтное небо - иначе при «Save As» всё исчезало.
	# Автоматически добавляем расширение проекта, если пользователь его не указал
	if file_path.get_extension().to_lower() not in ["mbproj", "json"]:
		file_path += "." + file_io.PROJECT_EXT

	if current_project_data.is_empty():
		current_project_data = {
			"meta": {
				"name": file_path.get_file().get_basename(),
				"format": FORMAT_VERSION
			},
			"sky": DEFAULT_SKY,
			"lighting": DEFAULT_LIGHTING,
			"blocks": [],
			"entities": [],
			"scripts": []
		}
	
	var data = current_project_data.duplicate(true)
	var meta: Dictionary = data.get("meta", {})
	if meta.is_empty():
		meta = {"name": file_path.get_file().get_basename(), "format": FORMAT_VERSION}
	meta["modified"] = Time.get_datetime_string_from_system()
	meta["format"] = FORMAT_VERSION
	data["meta"] = meta
	# Единый ключ для сущностей (в старых файлах был «Entities»)
	if not data.has("entities") and data.has("Entities"):
		data["entities"] = data["Entities"]
	
	file_io.init(file_path, file_path.get_basename() + ".highlight.json")
	if file_io.save_json(data):
		current_project_path = file_path
		current_project_data = data
		ProjectSignals.project_saved.emit(current_project_data)
		print("Project saved as: ", file_path)
		return true
	return false

func update_blocks(blocks_data: Array):
	# Если проекта ещё нет (работаем со сценой без открытого файла) -
	# создаём структуру данных, чтобы блоки не терялись при сохранении.
	if current_project_data.is_empty():
		current_project_data = {
			"meta": {"name": "Project", "version": "1.0"},
			"sky": DEFAULT_SKY,
			"lighting": DEFAULT_LIGHTING,
			"blocks": [],
			"scripts": []
		}
	
	current_project_data["blocks"] = blocks_data
	return true

func update_scripts(scripts_data: Array):
	if current_project_data.is_empty():
		current_project_data = {
			"meta": {"name": "Project", "version": "1.0"},
			"sky": DEFAULT_SKY,
			"lighting": DEFAULT_LIGHTING,
			"blocks": [],
			"scripts": []
		}
	
	current_project_data["scripts"] = scripts_data
	return true

# Сущности Model/Group: связки блоков (Id/Type/Name/ParentId).
func update_entities(entities_data: Array):
	if current_project_data.is_empty():
		current_project_data = {
			"meta": {"name": "Project", "version": "1.0"},
			"sky": DEFAULT_SKY,
			"lighting": DEFAULT_LIGHTING,
			"blocks": [],
			"scripts": []
		}
	
	current_project_data["entities"] = entities_data
	return true

func get_entities() -> Array:
	if current_project_data.is_empty():
		return []
	var e = current_project_data.get("entities", current_project_data.get("Entities", []))
	return e if typeof(e) == TYPE_ARRAY else []

func update_sky(sky_data: Dictionary):
	if current_project_data.is_empty():
		return false
	
	current_project_data["sky"] = sky_data
	return true

func get_blocks() -> Array:
	if current_project_data.is_empty():
		return []
	return current_project_data.get("blocks", [])

func get_scripts() -> Array:
	if current_project_data.is_empty():
		return []
	return current_project_data.get("scripts", [])

func get_sky() -> Dictionary:
	if current_project_data.is_empty():
		return DEFAULT_SKY
	return current_project_data.get("sky", DEFAULT_SKY)

# Время суток и другие настройки раздела Lighting ({"time": 0..24})
func update_lighting(lighting_data: Dictionary):
	if current_project_data.is_empty():
		return false
	current_project_data["lighting"] = lighting_data
	return true

func get_lighting() -> Dictionary:
	if current_project_data.is_empty():
		return DEFAULT_LIGHTING
	var l = current_project_data.get("lighting", {})
	return l if typeof(l) == TYPE_DICTIONARY else DEFAULT_LIGHTING

func get_project_name() -> String:
	if current_project_data.is_empty():
		return ""
	return current_project_data.get("meta", {}).get("name", "")

func get_project_path() -> String:
	return current_project_path

func list_projects(folder_path: String = "user://projects/") -> Array:
	var projects = []
	var dir = DirAccess.open(folder_path)
	
	if dir == null:
		print("Projects folder not found: ", folder_path)
		return projects
	
	dir.list_dir_begin()
	var file_name = dir.get_next()
	
	while file_name != "":
		if (file_name.ends_with(".json") or file_name.ends_with(".mbproj")) and not file_name.ends_with(".highlight.json"):
			var full_path = folder_path + file_name
			projects.append({
				"name": file_name.get_basename(),
				"path": full_path,
				"modified": FileAccess.get_modified_time(full_path)
			})
		file_name = dir.get_next()
	
	dir.list_dir_end()
	return projects

func export_project(export_path: String):
	if current_project_data.is_empty():
		print("No project data to export")
		return false
	
	var json_string = JSON.stringify(current_project_data, "  ")
	var file = FileAccess.open(export_path, FileAccess.WRITE)
	
	if file == null:
		print("Failed to create export file: ", export_path)
		return false
	
	file.store_string(json_string)
	file.close()
	print("Project exported to: ", export_path)
	return true

func import_project(import_path: String):
	if not FileAccess.file_exists(import_path):
		print("Import file not found: ", import_path)
		return false
	
	var data = file_io.load_json_file(import_path)
	if data.is_empty():
		print("Failed to import project: ", import_path)
		return false
	
	current_project_data = _normalize_project_data(data, import_path)
	current_project_path = import_path
	ProjectSignals.project_loaded.emit(current_project_data)
	print("Project imported: ", import_path)
	return true

# Windows: регистрирует расширение проекта в реестре HKCU (без прав
# администратора) — так делают десктопные редакторы «первым запуском».
# 1) HKCU\Software\Classes\.mbproj -> ProgID  (ассоциация по умолчанию)
# 2) OpenWithProgids                              (пункт в «Открыть с помощью»)
# 3) ProgID\DefaultIcon                           (иконка файлов)
# 4) ProgID\shell\open\command                    (команда открытия)
# 5) удаление UserChoice — если Windows запомнила другое приложение,
#    она ИГНОРИРУЕТ любую регистрацию выше.
func register_file_association() -> bool:
	if OS.get_name() != "Windows":
		print("🗔 File association: non-Windows, skipped")
		return false
	var ext := "." + file_io.PROJECT_EXT
	var prog_id := "MisBlocks.Project"
	var exe_path := OS.get_executable_path()
	# Запущены из Godot-редактора? Тогда exe — godot(.exe)/Godot.
	var editor_bin := exe_path.get_file().to_lower()
	var cmd := '"' + exe_path + '" "%1"'
	if editor_bin.begins_with("godot"):
		var proj_dir := ProjectSettings.globalize_path("res://").trim_suffix("/")
		cmd = '"' + exe_path + '" --path "' + proj_dir + '" "%1"'
	# Иконка: в dev-режиме указываем на сам .ico (работает сразу),
	# в собранном exe — на первую иконку exe (после переэкспорта).
	var ico_path := ProjectSettings.globalize_path("res://misc/MisBlocksPic.ico")
	var icon := '"' + exe_path + '",0'
	if FileAccess.file_exists(ico_path):
		icon = '"' + ico_path + '",0'

	# reg.exe с полным путём к System32 — не зависит от PATH
	var reg_exe := _reg_exe_path()
	if reg_exe == "":
		print("🗔 reg.exe not found — association skipped")
		return false

	var ok := true
	# 1) ProgID: описание + иконка + команда открытия
	ok = _reg_run(reg_exe, ["add", "HKCU\\Software\\Classes\\" + prog_id,
			"/ve", "/d", "Mis Blocks Project", "/f"]) and ok
	ok = _reg_run(reg_exe, ["add", "HKCU\\Software\\Classes\\" + prog_id + "\\DefaultIcon",
			"/ve", "/d", icon, "/f"]) and ok
	ok = _reg_run(reg_exe, ["add", "HKCU\\Software\\Classes\\" + prog_id + "\\shell\\open\\command",
			"/ve", "/d", cmd, "/f"]) and ok
	# 2) OpenWithProgids — MisBlocks появляется в списке «Открыть с помощью…»
	#    (и это всё: по умолчанию себя НЕ назначаем, чужие ассоциации не трогаем)
	ok = _reg_run(reg_exe, ["add", "HKCU\\Software\\Classes\\" + ext + "\\OpenWithProgids",
			"/v", prog_id, "/t", "REG_NONE", "/f"]) and ok
	# 3) Расширение -> ProgID (дефолт для нового расширения, если ещё не занято)
	ok = _reg_run(reg_exe, ["add", "HKCU\\Software\\Classes\\" + ext,
			"/ve", "/d", prog_id, "/f"]) and ok
	# Просим Проводник перечитать иконки (не критично, если нет ie4uinit).
	OS.execute("ie4uinit.exe", ["-show"], [], true)
	print("🗔 .mbproj registered: MisBlocks available in 'Open with' (ok=", ok, ")")
	return ok

# Полный путь к reg.exe (System32 не всегда присутствует в PATH)
func _reg_exe_path() -> String:
	for p in ["C:/Windows/System32/reg.exe", "C:/Windows/SysWOW64/reg.exe"]:
		if FileAccess.file_exists(p):
			return p
	return "reg"

# Выполняет команду reg.exe, печатает ошибки в Output.
# ignore_missing: код 1 при delete = «ключ не найден» — это норма.
func _reg_run(reg_exe: String, args: Array, ignore_missing := false) -> bool:
	var out := []
	var code := OS.execute(reg_exe, args, out, true)
	if code != 0:
		if ignore_missing and code == 1:
			return true
		print("🗔 reg failed (", code, "): ", args, " -> ", out)
		return false
	return true
