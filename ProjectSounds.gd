extends Object
class_name ProjectSounds

# ==================== ProjectSounds.gd ====================
# ЗВУКИ ПРОЕКТА: копирование файлов в проект и загрузка обратно.
#
# КАК ХРАНЯТСЯ. В .mbproj пишется ТОЛЬКО относительный путь
# ("sounds/click.wav"). Сам файл копируется в папку рядом с проектом:
#
#     МоиМиры/MisBlocks Park.mbproj
#     МоиМиры/sounds/click.wav              <- копия звука
#
# Почему так, а не абсолютный путь: при переносе проекта на другую машину
# или в другую папку абсолютные пути ломаются, а относительные — нет.
# Почему не внутрь .mbproj: формат — обычный JSON, а звук в base64
# раздувает файл в разы и делает его нечитаемым.
#
# ДОСТУПНЫЕ ФОРМАТЫ: wav, ogg, mp3 (то, что Godot играет из коробки).

# Расширения, которые принимает AudioStream.
const SUPPORTED_EXTS := ["wav", "ogg", "mp3"]

# Папка звуков внутри папки проекта (относительно неё).
const SOUNDS_DIR := "sounds"


# Поддерживаемый ли это звуковой файл.
static func is_supported(path: String) -> bool:
	var ext := path.get_extension().to_lower()
	return SUPPORTED_EXTS.has(ext)


# Папка проекта (где лежит .mbproj). Пусто, если путь не задан.
static func project_dir(project_path: String) -> String:
	if project_path == "":
		return ""
	return project_path.get_base_dir()


# Копирует выбранный пользователем файл в папку проекта и возвращает
# ОТНОСИТЕЛЬНЫЙ путь вида "sounds/click.wav".
#
# Если имя занято — добавляет номер: click_2.wav, click_3.wav. Иначе
# второй звук с тем же именем затирал бы первый.
#
# Возвращает "" при ошибке (не звук / не удалось скопировать).
static func import_sound(src_path: String, project_path: String) -> String:
	if src_path == "" or not is_supported(src_path):
		print("🔊 import_sound: неподдерживаемый файл: ", src_path)
		return ""
	var dir := project_dir(project_path)
	if dir == "":
		print("🔊 import_sound: проект не сохранён — звук некуда копировать")
		return ""
	var sounds_dir := dir.path_join(SOUNDS_DIR)
	# Создаём папку sounds, если её нет
	if not DirAccess.dir_exists_absolute(sounds_dir):
		var err := DirAccess.make_dir_recursive_absolute(sounds_dir)
		if err != OK:
			print("🔊 import_sound: не удалось создать ", sounds_dir, " (err ", err, ")")
			return ""
	# Уникальное имя
	var base := src_path.get_file().get_basename()
	var ext := src_path.get_extension().to_lower()
	var target_name := base + "." + ext
	var n := 2
	while FileAccess.file_exists(sounds_dir.path_join(target_name)):
		target_name = base + "_" + str(n) + "." + ext
		n += 1
		if n > 999:
			print("🔊 import_sound: слишком много копий ", base)
			return ""
	var target_path := sounds_dir.path_join(target_name)
	var err2 := DirAccess.copy_absolute(src_path, target_path)
	if err2 != OK:
		print("🔊 import_sound: копирование не удалось (err ", err2, ")")
		return ""
	print("🔊 import_sound: ", src_path.get_file(), " -> ", SOUNDS_DIR + "/" + target_name)
	# Относительный путь для проекта — его и храним в .mbproj
	return SOUNDS_DIR + "/" + target_name


# Полный путь к звуку по относительному пути из проекта.
#
# Сначала ищем рядом с проектом. Если файла нет (например, проект открыт
# без папки sounds) — пробуем res:// как запасной вариант: так работают
# встроенные звуки из самого редактора.
static func resolve_path(rel_path: String, project_path: String) -> String:
	if rel_path == "":
		return ""
	# Абсолютный путь (на случай старых проектов) — возвращаем как есть
	if rel_path.is_absolute_path():
		return rel_path if FileAccess.file_exists(rel_path) else ""
	var dir := project_dir(project_path)
	if dir != "":
		var full := dir.path_join(rel_path)
		if FileAccess.file_exists(full):
			return full
	# Запасной вариант: ресурс внутри редактора
	var res := "res://" + rel_path
	if ResourceLoader.exists(res):
		return res
	return ""


# Загружает AudioStream по относительному пути проекта.
#
# Возвращает null, если файла нет или формат не поддержан. AudioStreamWAV,
# AudioStreamOggVorbis и AudioStreamMP3 создаются напрямую из файла —
# поэтому импорт в Godot Editor не требуется, достаточно файла на диске.
static func load_stream(rel_path: String, project_path: String) -> AudioStream:
	var full := resolve_path(rel_path, project_path)
	if full == "":
		print("🔊 load_stream: файл не найден: ", rel_path)
		return null
	var ext := full.get_extension().to_lower()
	# Ресурс внутри редактора — грузим обычным путём
	if full.begins_with("res://"):
		var r = load(full)
		if r is AudioStream:
			return r
		return null
	match ext:
		"wav":
			return AudioStreamWAV.load_from_file(full)
		"ogg":
			return AudioStreamOggVorbis.load_from_file(full)
		"mp3":
			return AudioStreamMP3.load_from_file(full)
	print("🔊 load_stream: формат не поддержан: ", ext)
	return null
