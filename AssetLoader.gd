extends Node
class_name AssetLoader

# ==================== AssetLoader.gd ====================
# Загружает ассеты MisCreate по ссылке astid:<число>.
#
# Ссылка вида "astid:900001" — это НЕ путь к файлу, а запись в библиотеке
# сайта misblocks.ru. Клиент спрашивает у сайта метаданные, скачивает файл
# в user://asset_cache/<id>.<ext> и только потом отдаёт локальный путь
# компоненту (Sound/Decal). Кэш переживает перезапуск: повторный запрос
# того же ID не ходит в сеть.
#
# Старый формат "assetid://N" тоже принимается — проекты, сохранённые до
# перехода на astid, продолжают открываться.

signal resolved(ref: String, path: String, kind: String)
signal failed(ref: String, message: String)

const BASE_URL := "https://misblocks.ru"
const CACHE_DIR := "user://asset_cache"

const AUDIO_EXTS := ["wav", "ogg", "mp3"]
const IMAGE_EXTS := ["png", "jpg", "jpeg", "webp", "gif"]

var _http: HTTPRequest = null
var _ref := ""
var _id := 0
var _stage := 0          # 1 = метаданные, 2 = файл
var _kind := ""
var _url := ""
var _expected_kind := ""
var _download_path := ""


# Разбирает "astid:123", "astid: 123", "assetid://123" -> 123.
# 0 — строка не является ссылкой на ассет.
static func parse_id(ref: String) -> int:
	var s := ref.strip_edges().to_lower()
	if s.begins_with("astid:"):
		s = s.substr(6)
	elif s.begins_with("assetid://"):
		s = s.substr(10)
	elif s.begins_with("assetid:"):
		s = s.substr(8)
	else:
		return 0
	s = s.strip_edges()
	if not s.is_valid_int():
		return 0
	var id := int(s)
	return id if id > 0 else 0


static func is_asset_ref(ref: String) -> bool:
	return parse_id(ref) > 0


static func cache_dir_path() -> String:
	return ProjectSettings.globalize_path(CACHE_DIR)


# Уже скачанный файл: user://asset_cache/<id>.<ext>. Пусто, если нет.
# expected_kind ("sound"/"image") отсекает файл чужого типа: один и тот же
# числовой id не должен отдавать картинку звуковому компоненту.
static func find_cached(id: int, expected_kind: String = "") -> String:
	var dir := DirAccess.open(CACHE_DIR)
	if dir == null:
		return ""
	var prefix := str(id) + "."
	for file in dir.get_files():
		if not file.begins_with(prefix):
			continue
		var kind := kind_for_ext(file.get_extension())
		if kind == "":
			continue
		if expected_kind != "" and kind != expected_kind:
			continue
		# Недокачанный файл (0 байт) не считается кэшем: иначе компонент
		# навсегда получал бы «битый» ассет вместо повторной загрузки.
		var abs_path := ProjectSettings.globalize_path(CACHE_DIR + "/" + file)
		var f := FileAccess.open(abs_path, FileAccess.READ)
		if f == null or f.get_length() <= 0:
			continue
		# Картинка должна совпадать с расширением: старый сервер сжимал
		# все изображения в JPEG, но оставлял имя .png. Godot выбирает
		# декодер по расширению, поэтому такой кэш навсегда оставался
		# «битым». Проверяем сигнатуру и удаляем несоответствие — при
		# следующем запросе файл скачается заново уже с верным URL.
		if kind == "image" and not _image_bytes_match(abs_path, file.get_extension()):
			f.close()
			DirAccess.remove_absolute(abs_path)
			continue
		return CACHE_DIR + "/" + file
	return ""


# Совпадает ли реальный формат картинки с её расширением.
static func _image_bytes_match(abs_path: String, ext: String) -> bool:
	var f := FileAccess.open(abs_path, FileAccess.READ)
	if f == null:
		return false
	var head := f.get_buffer(12)
	f.close()
	var actual := ""
	if head.size() >= 8 and head[0] == 0x89 and head[1] == 0x50 \
			and head[2] == 0x4e and head[3] == 0x47:
		actual = "png"
	elif head.size() >= 3 and head[0] == 0xff and head[1] == 0xd8 \
			and head[2] == 0xff:
		actual = "jpg"
	elif head.size() >= 12 and head.slice(0, 4).get_string_from_ascii() == "RIFF" \
			and head.slice(8, 12).get_string_from_ascii() == "WEBP":
		actual = "webp"
	elif head.size() >= 6 and (head.slice(0, 6).get_string_from_ascii() == "GIF87a" \
			or head.slice(0, 6).get_string_from_ascii() == "GIF89a"):
		actual = "gif"
	if actual == "":
		return true
	var e := ext.to_lower()
	if e == "jpeg":
		e = "jpg"
	return e == actual


# Звук/картинка по расширению — чтобы вызывающий знал, чего ждать.
static func kind_for_ext(ext: String) -> String:
	var e := ext.to_lower()
	if e in AUDIO_EXTS:
		return "sound"
	if e in IMAGE_EXTS:
		return "image"
	return ""


# Запускает загрузку (или сразу отдаёт кэш). Один AssetLoader — один запрос;
# компоненты создают его дочерним узлом и слушают resolved/failed.
func request(ref: String, expected_kind: String = "") -> void:
	_ref = ref
	_id = parse_id(ref)
	_expected_kind = expected_kind
	if _id <= 0:
		failed.emit(ref, "Invalid AssetID (expected astid:<number>)")
		return
	var cached := find_cached(_id, _expected_kind)
	if cached != "":
		resolved.emit(ref, cached, kind_for_ext(cached.get_extension()))
		return
	_stage = 1
	_ensure_http()
	_http.download_file = ""
	var err := _http.request(BASE_URL + "/api/assets/" + str(_id))
	if err != OK:
		failed.emit(ref, "HTTP request failed (%d)" % err)


func _ensure_http() -> void:
	if _http != null and is_instance_valid(_http):
		return
	_http = HTTPRequest.new()
	_http.name = "AssetHttp"
	_http.timeout = 90.0
	# Метаданные — маленький JSON, файл может быть до 20 МБ.
	_http.download_chunk_size = 65536
	add_child(_http)
	_http.request_completed.connect(_on_http_done)


func _on_http_done(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS:
		_drop_download()
		_emit_failed("Network error (%d)" % result)
		return
	if _stage == 1:
		if code != 200:
			_emit_failed("Asset %d not found (HTTP %d)" % [_id, code])
			return
		var data: Variant = JSON.parse_string(body.get_string_from_utf8())
		if typeof(data) != TYPE_DICTIONARY:
			_emit_failed("Bad response from the asset server")
			return
		_url = str((data as Dictionary).get("url", ""))
		_kind = str((data as Dictionary).get("kind", ""))
		if _url == "":
			_emit_failed("The asset has no file URL")
			return
		var ext := _url.get_extension().to_lower()
		if ext == "" or not (ext in AUDIO_EXTS + IMAGE_EXTS):
			ext = "ogg" if _kind == "sound" else "png"
		_dir_make()
		var target := CACHE_DIR + "/" + str(_id) + "." + ext
		_stage = 2
		_download_path = target
		_http.download_file = ProjectSettings.globalize_path(target)
		var err := _http.request(BASE_URL + _url)
		if err != OK:
			_emit_failed("Could not start the download (%d)" % err)
		return
	if _stage == 2:
		if code != 200 and code != 206:
			_drop_download()
			_emit_failed("Download failed (HTTP %d)" % code)
			return
		_http.download_file = ""
		_download_path = ""
		var path := find_cached(_id, _expected_kind)
		if path == "":
			_emit_failed("Downloaded file is missing")
			return
		_stage = 0
		resolved.emit(_ref, path, kind_for_ext(path.get_extension()))


# Удаляет недокачанный файл и снимает download_file с HTTPRequest.
func _drop_download() -> void:
	if _http != null and is_instance_valid(_http):
		_http.download_file = ""
	if _download_path != "":
		var abs_path := ProjectSettings.globalize_path(_download_path)
		if FileAccess.file_exists(abs_path):
			DirAccess.remove_absolute(abs_path)
		_download_path = ""


func _emit_failed(message: String) -> void:
	_stage = 0
	print("⚠️ AssetLoader: ", _ref, " — ", message)
	failed.emit(_ref, message)


func _dir_make() -> void:
	if DirAccess.dir_exists_absolute(cache_dir_path()):
		return
	DirAccess.make_dir_recursive_absolute(cache_dir_path())


# Загружает скачанный звук как AudioStream (по расширению файла).
static func load_audio(path: String) -> AudioStream:
	match path.get_extension().to_lower():
		"wav":
			return AudioStreamWAV.load_from_file(path)
		"ogg":
			return AudioStreamOggVorbis.load_from_file(path)
		"mp3":
			return AudioStreamMP3.load_from_file(path)
	return null


# Загружает скачанную картинку как текстуру.
static func load_texture(path: String) -> ImageTexture:
	var image := Image.load_from_file(path)
	if image == null or image.is_empty():
		return null
	return ImageTexture.create_from_image(image)
