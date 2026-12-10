extends Node
class_name FileInteractions

# ==================== FileInteractions.gd ====================
# Единый модуль для всех операций с файлами (JSON, Highlight, тайминги).

# Расширение проекта Mis Blocks (внутри — обычный JSON, открывается любым
# редактором). Старые .json файлы продолжают поддерживаться при загрузке.
const PROJECT_EXT = "mbproj"
# Явный preload: не зависим от кэша глобальных классов
const Atmosphere = preload("res://Atmosphere.gd")

var json_path = ""
var highlight_path = ""
var last_write_time = 0

## Путь к sidecar-файлу выделения для проекта.
##
## Раньше его получали через path.replace(".json", ".highlight.json").
## Для .mbproj замена не срабатывала, путь highlight совпадал с путём
## проекта — и выбор/снятие выделения писали строку CLEAR прямо в файл
## мира. Именно так .mbproj превращался в 5-байтовый «CLEAR».
static func project_highlight_path(project_path: String) -> String:
	if project_path.is_empty():
		return ""
	return project_path.get_basename() + ".highlight.json"

func init(json_p: String, highlight_p: String):
	json_path = json_p
	# ЖЁСТКАЯ ЗАЩИТА: highlight не может быть тем же файлом, что и проект.
	# Даже если вызывающий код передал неверный путь, мир не должен
	# оказаться перезаписан служебной строкой.
	if highlight_p.is_empty() or highlight_p == json_p:
		highlight_path = project_highlight_path(json_p)
	else:
		highlight_path = highlight_p

# ==================== ЗАГРУЗКА JSON (по переданному пути) ====================
func load_json_file(file_path: String) -> Dictionary:
	if not FileAccess.file_exists(file_path):
		print("File not found: ", file_path)
		return {}
	
	var file = FileAccess.open(file_path, FileAccess.READ)
	if file == null:
		print("Failed to open file: ", file_path)
		return {}
	
	var content = file.get_as_text()
	file.close()
	
	if content.is_empty():
		print("File is empty: ", file_path)
		return {}
	
	var data = JSON.parse_string(content)
	if typeof(data) != TYPE_DICTIONARY and typeof(data) != TYPE_ARRAY:
		# ПОВРЕЖДЁННЫЙ ПРОЕКТ.
		#
		# Старый баг highlight-пути мог заменить .mbproj строкой CLEAR.
		# Если рядом лежит .bak (он создаётся перед каждым сохранением),
		# поднимаем мир оттуда, а не показываем пустую сцену. Сам файл не
		# трогаем: при следующем сохранении он будет записан заново.
		var backup_path := file_path + ".bak"
		if FileAccess.file_exists(backup_path):
			var backup_text := FileAccess.get_file_as_string(backup_path)
			var backup_data = JSON.parse_string(backup_text)
			if typeof(backup_data) == TYPE_DICTIONARY or typeof(backup_data) == TYPE_ARRAY:
				print("♻️ Damaged project recovered from backup: ", backup_path)
				if typeof(backup_data) == TYPE_ARRAY:
					return {"blocks": backup_data}
				return backup_data
		print("Invalid JSON format: ", file_path)
		return {}
	
	# Если это массив - оборачиваем в словарь
	if typeof(data) == TYPE_ARRAY:
		return {"blocks": data}
	
	return data

# ==================== ЗАГРУЗКА JSON (по сохраненному пути) ====================
func load_json() -> Dictionary:
	if json_path == "":
		print("json_path is empty!")
		return {}
	
	return load_json_file(json_path)

# ==================== ЗАГРУЗКА НЕБА ====================
func load_sky_from_json() -> Environment:
	if not FileAccess.file_exists(json_path):
		return _default_sky()
	
	var data = load_json_file(json_path)
	if data.is_empty():
		return _default_sky()
	
	var sky_data = data.get("sky", {})
	
	# Дефолтное небо (DEFAULT_SKY) — не пользовательское: возвращаем
	# атмосферу 2018 с облаками, а не буквально эти цвета.
	if _is_default_sky(sky_data):
		return Atmosphere.build_environment()

	# Пользователь задал свои цвета — подставляем их в ШЕЙДЕР неба, сохраняя
	# облака и дымку. Раньше здесь собиралось процедурное небо, из-за чего
	# при любых сохранённых цветах облака пропадали.
	var env := Atmosphere.build_environment()
	var mat := env.sky.sky_material
	if mat is ShaderMaterial:
		var sm := mat as ShaderMaterial
		if sky_data.has("top_color"):
			sm.set_shader_parameter("sky_top", Color(sky_data["top_color"]))
		if sky_data.has("horizon_color"):
			sm.set_shader_parameter("sky_horizon", Color(sky_data["horizon_color"]))
		var gb := ""
		if sky_data.has("ground_bottom_color"):
			gb = str(sky_data["ground_bottom_color"])
		elif sky_data.has("ground_color"):
			gb = str(sky_data["ground_color"])
		if gb != "":
			# Снизу — тот же градиент, что и сверху, поэтому ground_bottom
			# получает ВЕРХНИЙ цвет, а ground_horizon — цвет горизонта.
			sm.set_shader_parameter("ground_bottom",
				Color(str(sky_data.get("top_color", gb))))
		if sky_data.has("ground_horizon_color"):
			sm.set_shader_parameter("ground_horizon",
				Color(sky_data["ground_horizon_color"]))
		elif sky_data.has("horizon_color"):
			sm.set_shader_parameter("ground_horizon",
				Color(sky_data["horizon_color"]))

	return env

# Дефолтное ли небо (заготовка ProjectManager.DEFAULT_SKY).
func _is_default_sky(sky_data: Dictionary) -> bool:
	return str(sky_data.get("top_color", "")) == "#4A90D9" \
		and str(sky_data.get("horizon_color", "")) == "#87CEEB"

# ==================== ДЕФОЛТНОЕ НЕБО ====================
func _default_sky() -> Environment:
	# Единая атмосфера 2018 с облаками (см. Atmosphere.gd)
	return Atmosphere.build_environment()

# ==================== СОХРАНЕНИЕ JSON ====================
func save_json(data: Dictionary) -> bool:
	if json_path == "":
		print("json_path is empty!")
		return false
	
	return save_json_file(json_path, data)

func save_json_file(file_path: String, data: Dictionary) -> bool:
	# Pretty-print с табами: файл читается человеком и даёт полезный git-diff.
	var json_string = JSON.stringify(data, "\t")
	# Атомарная запись: пишем во временный файл и переименовываем.
	# Если процесс упадёт посреди записи, оригинальный проект не пострадает.
	var tmp_path = file_path + ".tmp"
	var file = FileAccess.open(tmp_path, FileAccess.WRITE)
	if file == null:
		print("Failed to open file for writing: ", tmp_path)
		return false

	file.store_string(json_string)
	file.close()

	var err = DirAccess.rename_absolute(tmp_path, file_path)
	if err != OK:
		# Rename может не сработать (например, файл открыт другой программой) —
		# перезаписываем напрямую, лучше сохранить, чем потерять.
		file = FileAccess.open(file_path, FileAccess.WRITE)
		if file == null:
			print("Failed to write project file: ", file_path)
			return false
		file.store_string(json_string)
		file.close()

	last_write_time = FileAccess.get_modified_time(file_path)
	return true

# ==================== ЗАПИСЬ HIGHLIGHT ====================
func write_highlight(content: String) -> bool:
	# Последняя линия обороны перед записью: служебные данные выделения
	# никогда не должны попасть в сам проект (.json/.mbproj).
	if json_path != "" and highlight_path == json_path:
		highlight_path = project_highlight_path(json_path)
	if highlight_path == "":
		return false
	
	var file = FileAccess.open(highlight_path, FileAccess.WRITE)
	if file == null:
		return false
	
	file.store_string(content)
	file.close()
	
	last_write_time = FileAccess.get_modified_time(highlight_path)
	return true

# ==================== ЧТЕНИЕ HIGHLIGHT ====================
func read_highlight() -> String:
	if not FileAccess.file_exists(highlight_path):
		return ""
	
	var file = FileAccess.open(highlight_path, FileAccess.READ)
	if file == null:
		return ""
	
	var content = file.get_as_text()
	file.close()
	
	return content.strip_edges()

# ==================== ПРОВЕРКА ИЗМЕНЕНИЙ ====================
func has_file_changed() -> bool:
	if not FileAccess.file_exists(highlight_path):
		return false
	
	var file = FileAccess.open(highlight_path, FileAccess.READ)
	if file == null:
		return false
	file.close()
	
	var current_time = FileAccess.get_modified_time(highlight_path)
	return current_time != last_write_time

# ==================== ПОЛУЧЕНИЕ ВРЕМЕНИ ====================
func get_last_write_time() -> int:
	return last_write_time

# ==================== ОБНОВЛЕНИЕ ВРЕМЕНИ ====================
func update_write_time():
	last_write_time = Time.get_unix_time_from_system()
