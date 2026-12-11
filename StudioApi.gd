extends Node

# ==================== StudioApi.gd ====================
# HTTP-мост между редактором (MisBlocks Studio) и сайтом MisBlocks.
#
# В отличие от игрового клиента, студия не вводит пароль сама: вход идёт
# через браузер по device-flow (см. /api/studio/auth/*). Студия показывает
# короткий код, открывает страницу сайта и опрашивает сервер, пока игрок не
# подтвердит вход. В итоге здесь оказывается обычный Bearer-JWT, который
# сайт принимает во всех защищённых маршрутах.
#
# Токен лежит в user://studio.cfg. Пароль не сохраняется никогда.

signal auth_started(data: Dictionary)
signal auth_pending(user_code: String)
signal auth_succeeded(data: Dictionary)
signal auth_failed(message: String)
signal auth_expired(message: String)
signal profile_loaded(data: Dictionary)
signal profile_failed(message: String)
signal games_loaded(games: Array)
signal games_failed(message: String)
signal game_submitted(message: String)
signal game_saved(message: String, game: Dictionary)
signal game_action_failed(message: String)
# File -> Save Project: облачное сохранение черновика без публикации.
signal project_saved(game: Dictionary)
signal project_save_failed(message: String, stale: bool)
# Player-made accessory submitted from the editor for moderation.
signal cosmetic_submitted(message: String)
signal cosmetic_submit_failed(message: String)
# Скачивание мира с сайта: нужно, чтобы открыть опубликованный проект
# в редакторе. Путь — уже сохранённый локальный .mbproj.
signal game_downloaded(game: Dictionary, path: String)
signal game_download_failed(message: String)
signal team_contacts_loaded(data: Dictionary)
signal team_contacts_failed(message: String)
signal team_sessions_loaded(sessions: Array)
signal team_sessions_failed(message: String)
signal team_session_created(data: Dictionary)
signal team_session_resolved(data: Dictionary)
signal team_session_failed(message: String)
signal team_heartbeat_ok(data: Dictionary)

const CONFIG_PATH := "user://studio.cfg"
const SECTION := "studio"
const DEFAULT_SITE := "https://misblocks.ru"
const REQUEST_TIMEOUT := 20.0
const UPLOAD_TIMEOUT := 180.0

var site_url := DEFAULT_SITE
var token := ""
var username := ""
var role := ""
var blacklisted := false
var publish_whitelist := false
var email_verified := false

var _requests: Array = []

func _ready() -> void:
	load_config()

# ------------------------------------------------------------- настройки ---

func load_config() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) != OK:
		# На первой попытке берём адрес сайта из настроек игрового клиента:
		# так локальный сайт (127.0.0.1:3000) не приходится вписывать дважды.
		var client_cfg := ConfigFile.new()
		if client_cfg.load("user://client.cfg") == OK:
			site_url = str(client_cfg.get_value("client", "site_url", DEFAULT_SITE))
		return
	site_url = str(cfg.get_value(SECTION, "site_url", DEFAULT_SITE))
	token = str(cfg.get_value(SECTION, "token", ""))
	username = str(cfg.get_value(SECTION, "username", ""))
	role = str(cfg.get_value(SECTION, "role", ""))

func save_config() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value(SECTION, "site_url", site_url)
	cfg.set_value(SECTION, "token", token)
	cfg.set_value(SECTION, "username", username)
	cfg.set_value(SECTION, "role", role)
	cfg.save(CONFIG_PATH)

func is_logged_in() -> bool:
	return not token.is_empty()

func apply_login(data: Dictionary) -> void:
	token = str(data.get("token", ""))
	var user: Dictionary = data.get("user", {}) if data.get("user") is Dictionary else {}
	username = str(user.get("username", ""))
	role = str(user.get("role", ""))
	blacklisted = bool(user.get("blacklisted", false))
	publish_whitelist = bool(user.get("publishWhitelist", false))
	save_config()

func logout() -> void:
	token = ""
	username = ""
	role = ""
	blacklisted = false
	publish_whitelist = false
	email_verified = false
	save_config()

func can_publish() -> bool:
	if not is_logged_in():
		return false
	return not blacklisted or publish_whitelist

# --------------------------------------------------------------- запросы ---

func start_auth() -> void:
	_json_request("auth_start", "/api/studio/auth/start", {})

func poll_auth(device_code: String) -> void:
	_json_request("auth_poll", "/api/studio/auth/poll", {"deviceCode": device_code})

func fetch_profile() -> void:
	if not is_logged_in():
		profile_failed.emit("Sign in first.")
		return
	_get_request("profile", "/api/auth/me")

func fetch_my_games() -> void:
	if not is_logged_in():
		games_loaded.emit([])
		return
	_get_request("games", "/api/games/mine")

# Публикация текущего мира. world_path — уже собранный .mbproj, cover_path —
# обложка (она же иконка игры на сайте).
func submit_game(game_name: String, description: String, world_path: String,
		cover_path: String, screenshots: Array = [], clan_id: String = "") -> void:
	var fields := {
		"name": game_name,
		"description": description,
	}
	if not clan_id.is_empty():
		fields["clanId"] = clan_id
	var files: Array = [{"field": "gameFile", "path": world_path}]
	if not cover_path.is_empty():
		files.append({"field": "image", "path": cover_path})
	for shot in screenshots:
		files.append({"field": "screenshots", "path": str(shot)})
	_multipart_request("submit", "/api/games/submit", fields, files, UPLOAD_TIMEOUT)

# Submits a custom 3D accessory (.mbmodel) for moderation. The server turns it
# into a public catalogue item once a moderator approves it.
func submit_cosmetic(kind: String, name: String, category: String, model_path: String) -> void:
	if not is_logged_in():
		cosmetic_submit_failed.emit("Sign in to Studio to publish an accessory.")
		return
	var fields := {"kind": kind, "name": name}
	if not category.is_empty():
		fields["category"] = category
	var files: Array = [{"field": "file", "path": model_path}]
	_multipart_request("cosmetic", "/api/cosmetics", fields, files, UPLOAD_TIMEOUT)

# Изменение настроек опубликованной игры: имя, описание и обложка/иконка.
# Сам мир не заменяется — для этого игру публикуют заново.
func edit_game(game_id: String, game_name: String, description: String,
		cover_path: String = "", screenshots: Array = [], world_path: String = "") -> void:
	var fields := {"name": game_name, "description": description}
	var files: Array = []
	if not world_path.is_empty():
		files.append({"field": "gameFile", "path": world_path})
	if not cover_path.is_empty():
		files.append({"field": "image", "path": cover_path})
	for shot in screenshots:
		files.append({"field": "screenshots", "path": str(shot)})
	_multipart_request("edit", "/api/games/" + game_id.uri_encode() + "/edit", fields, files, UPLOAD_TIMEOUT)

# Сохранение проекта на сервер БЕЗ публикации. Создаёт или обновляет
# черновик (status=draft) автора. game_id пустой — новый черновик.
func save_project_draft(game_id: String, game_name: String,
		description: String, world_path: String, copy_of: String = "") -> void:
	var fields := {
		"name": game_name,
		"description": description,
		"gameId": game_id,
		"copyOf": copy_of,
	}
	var files: Array = []
	if not world_path.is_empty():
		files.append({"field": "gameFile", "path": world_path})
	_multipart_request("draft", "/api/games/draft", fields, files, UPLOAD_TIMEOUT)

# Локальная связка «путь проекта -> id черновика на сайте». Нужна, чтобы
# повторный Save Project обновлял ту же запись, а не плодил копии.
func draft_key(project_path: String) -> String:
	return (site_url + "|" + project_path).md5_text()

func draft_id_for(project_path: String) -> String:
	var cfg := ConfigFile.new()
	if cfg.load("user://studio_drafts.cfg") != OK:
		return ""
	return str(cfg.get_value("drafts", draft_key(project_path), ""))

func remember_draft(project_path: String, game_id: String) -> void:
	if project_path.is_empty() or game_id.is_empty():
		return
	var cfg := ConfigFile.new()
	cfg.load("user://studio_drafts.cfg")
	cfg.set_value("drafts", draft_key(project_path), game_id)
	cfg.save("user://studio_drafts.cfg")

# Published game id for this local path: File -> Save creates an unpublished
# copy of that game instead of an unrelated new project.
func source_game_id_for(project_path: String) -> String:
	var cfg := ConfigFile.new()
	if cfg.load("user://studio_drafts.cfg") != OK:
		return ""
	return str(cfg.get_value("sources", draft_key(project_path), ""))

func remember_source_game(project_path: String, game_id: String) -> void:
	if project_path.is_empty() or game_id.is_empty():
		return
	var cfg := ConfigFile.new()
	cfg.load("user://studio_drafts.cfg")
	cfg.set_value("sources", draft_key(project_path), game_id)
	cfg.save("user://studio_drafts.cfg")

func forget_source_game(project_path: String) -> void:
	var cfg := ConfigFile.new()
	if cfg.load("user://studio_drafts.cfg") != OK:
		return
	cfg.erase_section_key("sources", draft_key(project_path))
	cfg.save("user://studio_drafts.cfg")

func forget_draft(project_path: String) -> void:
	var cfg := ConfigFile.new()
	if cfg.load("user://studio_drafts.cfg") != OK:
		return
	cfg.erase_section_key("drafts", draft_key(project_path))
	cfg.save("user://studio_drafts.cfg")

# Удаляет локальную связку по id черновика. Нужно, когда черновик стал
# опубликованной игрой: дальнейший Save Project не должен пытаться
# перезаписать опубликованный мир (сервер ответит 409).
func forget_draft_by_id(game_id: String) -> void:
	if game_id.is_empty():
		return
	var cfg := ConfigFile.new()
	if cfg.load("user://studio_drafts.cfg") != OK:
		return
	var changed := false
	for key in cfg.get_section_keys("drafts"):
		if str(cfg.get_value("drafts", key, "")) == game_id:
			cfg.erase_section_key("drafts", key)
			changed = true
	if changed:
		cfg.save("user://studio_drafts.cfg")

func delete_game(game_id: String) -> void:
	_request("delete", "/api/games/" + game_id.uri_encode(), HTTPClient.METHOD_DELETE,
			PackedStringArray(), PackedByteArray())

# Скачивает мир опубликованной игры и кладёт его в user://projects.
# Кнопка «Open» в Studio вызывает этот метод, а затем редактор загружает
# полученный .mbproj как обычный проект.
func download_game(game: Dictionary) -> void:
	var file_url := str(game.get("fileUrl", ""))
	if file_url.is_empty():
		game_download_failed.emit("This game has no world file on the site.")
		return
	var url := _join_url(site_url, file_url)
	if not (url.begins_with("http://") or url.begins_with("https://")):
		game_download_failed.emit("Site address must start with http:// or https://.")
		return
	var game_name := str(game.get("name", "World"))
	var dest := _download_path(game)
	DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
	var http := HTTPRequest.new()
	http.timeout = UPLOAD_TIMEOUT
	http.download_file = dest
	add_child(http)
	_requests.append(http)
	http.request_completed.connect(_on_download_completed.bind(game, dest, http))
	var headers := PackedStringArray(["Accept: */*"])
	if not token.is_empty():
		headers.append("Authorization: Bearer " + token)
	var err := http.request(url, headers, HTTPClient.METHOD_GET)
	if err != OK:
		_requests.erase(http)
		http.queue_free()
		game_download_failed.emit("Cannot reach the site (error " + str(err) + ").")
		return
	print("StudioApi: downloading \"", game_name, "\" from ", url)

# Локальный путь для скачанного мира. Имя игры очищается от символов,
# запрещённых в путях; короткий id не даёт перезаписать другой проект с
# таким же названием.
func _download_path(game: Dictionary) -> String:
	var name := _safe_file_name(str(game.get("name", "World")))
	if name.is_empty():
		name = "World"
	var id := str(game.get("_id", ""))
	var suffix := id.right(8)
	var file_name := name
	if not suffix.is_empty():
		file_name += " (site " + suffix + ")"
	return "user://projects/" + file_name + ".mbproj"

func _safe_file_name(value: String) -> String:
	var out := ""
	for ch in value:
		if ch in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|", "\n", "\r", "\t"]:
			out += "_"
		else:
			out += ch
	return out.strip_edges()

func _on_download_completed(result: int, response_code: int,
		_headers: PackedStringArray, _body: PackedByteArray,
		game: Dictionary, dest: String, http: HTTPRequest) -> void:
	_requests.erase(http)
	if is_instance_valid(http):
		http.queue_free()
	if result != HTTPRequest.RESULT_SUCCESS:
		_remove_download(dest)
		game_download_failed.emit(_result_text(result))
		return
	if response_code != 200:
		_remove_download(dest)
		if response_code == 404:
			game_download_failed.emit("This world is no longer available on the site.")
		else:
			game_download_failed.emit("The site returned HTTP " + str(response_code) + ".")
		return
	# Проверяем, что скачался действительно мир, а не HTML-страница ошибки.
	var text := FileAccess.get_file_as_string(dest)
	var data = JSON.parse_string(text)
	if not (data is Dictionary) or not (data.get("blocks") is Array):
		_remove_download(dest)
		game_download_failed.emit("The downloaded file is not a valid MisBlocks world.")
		return
	print("StudioApi: world saved to ", dest)
	game_downloaded.emit(game, dest)

func _remove_download(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


# ------------------------------------------------------------ Team Create ---

func fetch_team_contacts() -> void:
	if not is_logged_in():
		team_contacts_failed.emit("Sign in to Studio first.")
		return
	_get_request("team_contacts", "/api/team/contacts")

func fetch_team_sessions() -> void:
	if not is_logged_in():
		team_sessions_failed.emit("Sign in to Studio first.")
		return
	_get_request("team_sessions", "/api/team/sessions")

func create_team_session(port: int, members: Array, viewers: Array,
		game_id: String = "", project_name: String = "") -> void:
	_json_request("team_create", "/api/sessions", {
		"port": port,
		"team": true,
		"teamMembers": members,
		"teamViewers": viewers,
		"gameId": game_id,
		"projectName": project_name,
	})

func resolve_team_session(code: String) -> void:
	_get_request("team_resolve", "/api/sessions/" + code.uri_encode())

func heartbeat_team_session(code: String, players: int, members: Array, viewers: Array) -> void:
	_json_request("team_heartbeat", "/api/sessions/" + code.uri_encode() + "/heartbeat", {
		"players": players,
		"teamMembers": members,
		"teamViewers": viewers,
	})

func delete_team_session(code: String) -> void:
	_request("team_delete", "/api/sessions/" + code.uri_encode(), HTTPClient.METHOD_DELETE,
			PackedStringArray(), PackedByteArray())

func _json_request(kind: String, path: String, payload: Dictionary) -> void:
	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Accept: application/json",
	])
	if not token.is_empty():
		headers.append("Authorization: Bearer " + token)
	_request(kind, path, HTTPClient.METHOD_POST, headers,
			JSON.stringify(payload).to_utf8_buffer())

func _get_request(kind: String, path: String) -> void:
	var headers := PackedStringArray(["Accept: application/json"])
	if not token.is_empty():
		headers.append("Authorization: Bearer " + token)
	_request(kind, path, HTTPClient.METHOD_GET, headers, PackedByteArray())

func _multipart_request(kind: String, path: String, fields: Dictionary,
		files: Array, timeout: float) -> void:
	var built := _build_multipart(fields, files)
	var headers := PackedStringArray([
		"Accept: application/json",
		"Content-Type: multipart/form-data; boundary=" + str(built["boundary"]),
	])
	if not token.is_empty():
		headers.append("Authorization: Bearer " + token)
	_request(kind, path, HTTPClient.METHOD_POST, headers, built["body"], timeout)

func _request(kind: String, path: String, method: int, headers: PackedStringArray,
		body: PackedByteArray, timeout: float = REQUEST_TIMEOUT) -> void:
	var url := _join_url(site_url, path)
	if not (url.begins_with("http://") or url.begins_with("https://")):
		_fail(kind, "Site address must start with http:// or https://.")
		return
	var http := HTTPRequest.new()
	http.timeout = timeout
	add_child(http)
	_requests.append(http)
	http.request_completed.connect(_on_request_completed.bind(kind, http))
	var err := http.request_raw(url, headers, method, body)
	if err != OK:
		_requests.erase(http)
		http.queue_free()
		_fail(kind, "Cannot reach " + url + " (error " + str(err) + ").")

func _on_request_completed(result: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray,
		kind: String, http: HTTPRequest) -> void:
	_requests.erase(http)
	if is_instance_valid(http):
		http.queue_free()

	if result != HTTPRequest.RESULT_SUCCESS:
		if kind == "auth_poll":
			auth_failed.emit(_result_text(result))
		else:
			_fail(kind, _result_text(result))
		return

	var text := body.get_string_from_utf8()
	var parsed = JSON.parse_string(text)
	var data: Dictionary = parsed if parsed is Dictionary else {}

	match kind:
		"auth_start":
			if response_code == 200:
				auth_started.emit(data)
			else:
				_fail(kind, str(data.get("message", "Could not start sign-in.")))
		"auth_poll":
			_handle_poll(response_code, data)
		"profile":
			if response_code == 200:
				username = str(data.get("username", username))
				role = str(data.get("role", role))
				blacklisted = bool(data.get("blacklisted", false))
				publish_whitelist = bool(data.get("publishWhitelist", false))
				email_verified = bool(data.get("emailVerified", false))
				save_config()
				profile_loaded.emit(data)
			elif response_code == 401:
				logout()
				profile_failed.emit("Session expired. Sign in again.")
			else:
				profile_failed.emit(str(data.get("message", "Could not load the account.")))
		"games":
			if response_code == 200 and parsed is Array:
				games_loaded.emit(parsed)
			elif response_code == 401:
				logout()
				games_failed.emit("Session expired. Sign in again.")
			else:
				games_failed.emit(str(data.get("message", "Could not load your games.")))
		"submit":
			if response_code == 200:
				game_submitted.emit(str(data.get("message", "Game submitted for review!")))
			else:
				game_action_failed.emit(str(data.get("message", "Could not publish the game.")))
		"cosmetic":
			if response_code == 200 or response_code == 201:
				cosmetic_submitted.emit(str(data.get("message", "Accessory sent for moderation.")))
			elif response_code == 401:
				logout()
				cosmetic_submit_failed.emit("Session expired. Sign in to Studio again.")
			else:
				cosmetic_submit_failed.emit(str(data.get("message", "Could not submit the accessory.")))
		"edit":
			if response_code == 200:
				var game: Dictionary = data.get("game", {}) if data.get("game") is Dictionary else {}
				game_saved.emit(str(data.get("message", "Game updated.")), game)
			else:
				game_action_failed.emit(str(data.get("message", "Could not update the game.")))
		"draft":
			if response_code == 200:
				var dgame: Dictionary = data.get("game", {}) if data.get("game") is Dictionary else {}
				project_saved.emit(dgame)
			else:
				var stale: bool = response_code == 404 or response_code == 409
				project_save_failed.emit(str(data.get("message", "Could not save the project to the server.")), stale)
		"delete":
			if response_code == 200:
				game_saved.emit("Game deleted.", {})
			else:
				game_action_failed.emit(str(data.get("message", "Could not delete the game.")))
		"team_contacts":
			if response_code == 200:
				team_contacts_loaded.emit(data)
			elif response_code == 401:
				logout()
				team_contacts_failed.emit("Session expired. Sign in again.")
			else:
				team_contacts_failed.emit(str(data.get("message", "Could not load contacts.")))
		"team_sessions":
			if response_code == 200:
				var sessions: Array = data.get("sessions", []) if data.get("sessions") is Array else []
				team_sessions_loaded.emit(sessions)
			elif response_code == 401:
				logout()
				team_sessions_failed.emit("Session expired. Sign in again.")
			else:
				team_sessions_failed.emit(str(data.get("message", "Could not load Team Create sessions.")))
		"team_create":
			if response_code == 200:
				team_session_created.emit(data)
			else:
				team_session_failed.emit(str(data.get("message", "Could not start the Team Create session.")))
		"team_resolve":
			if response_code == 200:
				team_session_resolved.emit(data)
			elif response_code == 401:
				team_session_failed.emit(str(data.get("message", "Sign in to join this session.")))
			else:
				team_session_failed.emit(str(data.get("message", "Could not join the session.")))
		"team_heartbeat":
			if response_code == 200:
				team_heartbeat_ok.emit(data)
			elif response_code == 410:
				# Сессия удалена/истекла — только это повод остановить
				# хостинг. Сетевой сбой не должен рвать сессию у всех.
				team_session_failed.emit(str(data.get("message", "The Team Create session expired.")))
			else:
				push_warning("Team Create: heartbeat failed with HTTP " + str(response_code))
		"team_delete":
			if response_code != 200:
				push_warning("Team Create: could not delete the session.")

func _handle_poll(response_code: int, data: Dictionary) -> void:
	# 429 — это не конец входа, а временный лимит запросов. Продолжаем
	# опрос: таймер в UI останавливать нельзя, иначе вход «сломается».
	if response_code == 429:
		auth_pending.emit(str(data.get("userCode", "")))
		return
	# 200 + pending — нормальный ответ, пока пользователь ещё не нажал
	# «Approve» на сайте. Это не ошибка.
	if response_code == 200 and str(data.get("status", "")) == "pending":
		auth_pending.emit(str(data.get("userCode", "")))
		return
	if response_code == 200 and str(data.get("status", "")) == "ok":
		apply_login(data)
		auth_succeeded.emit(data)
		return
	if response_code == 410:
		auth_expired.emit(str(data.get("message", "The sign-in code has expired. Start again.")))
		return
	auth_failed.emit(str(data.get("message", "Sign-in failed.")))

func _fail(kind: String, message: String) -> void:
	match kind:
		"auth_start", "auth_poll":
			auth_failed.emit(message)
		"profile":
			profile_failed.emit(message)
		"games":
			games_failed.emit(message)
		"submit", "edit", "delete":
			game_action_failed.emit(message)
		"draft":
			project_save_failed.emit(message, false)
		"team_contacts":
			team_contacts_failed.emit(message)
		"team_sessions":
			team_sessions_failed.emit(message)
		"team_create", "team_resolve", "team_heartbeat":
			team_session_failed.emit(message)
		_:
			push_warning("StudioApi: " + message)

# ------------------------------------------------------------- multipart ---

func _build_multipart(fields: Dictionary, files: Array) -> Dictionary:
	var boundary := "----MisBlocksStudio" + str(Time.get_ticks_usec()) + str(randi())
	var body := PackedByteArray()
	for key in fields:
		body.append_array(("--" + boundary + "\r\n").to_utf8_buffer())
		body.append_array(("Content-Disposition: form-data; name=\"" + str(key) + "\"\r\n\r\n").to_utf8_buffer())
		body.append_array(str(fields[key]).to_utf8_buffer())
		body.append_array("\r\n".to_utf8_buffer())
	for entry in files:
		var path := str(entry.get("path", ""))
		if path.is_empty() or not FileAccess.file_exists(path):
			continue
		var field := str(entry.get("field", "file"))
		var filename := str(entry.get("filename", path.get_file()))
		# Кавычки в имени ломают заголовок multipart.
		filename = filename.replace("\"", "'")
		var mime := str(entry.get("mime", _mime_for(path)))
		body.append_array(("--" + boundary + "\r\n").to_utf8_buffer())
		body.append_array(("Content-Disposition: form-data; name=\"" + field + "\"; filename=\"" + filename + "\"\r\n").to_utf8_buffer())
		body.append_array(("Content-Type: " + mime + "\r\n\r\n").to_utf8_buffer())
		body.append_array(FileAccess.get_file_as_bytes(path))
		body.append_array("\r\n".to_utf8_buffer())
	body.append_array(("--" + boundary + "--\r\n").to_utf8_buffer())
	return {"body": body, "boundary": boundary}

func _mime_for(path: String) -> String:
	match path.get_extension().to_lower():
		"png":
			return "image/png"
		"jpg", "jpeg":
			return "image/jpeg"
		"webp":
			return "image/webp"
		"gif":
			return "image/gif"
		"mbproj", "json":
			return "application/json"
		"zip":
			return "application/zip"
		_:
			return "application/octet-stream"

# ------------------------------------------------------------- служебное ---

func _join_url(base_url: String, path: String) -> String:
	var base := base_url.strip_edges()
	while base.ends_with("/"):
		base = base.substr(0, base.length() - 1)
	return base + path

func _result_text(result: int) -> String:
	match result:
		HTTPRequest.RESULT_CANT_CONNECT:
			return "Cannot connect: is the site running?"
		HTTPRequest.RESULT_CANT_RESOLVE:
			return "Unknown host name."
		HTTPRequest.RESULT_CONNECTION_ERROR:
			return "Connection error."
		HTTPRequest.RESULT_TIMEOUT:
			return "The server did not answer in time."
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
			return "TLS handshake failed."
		_:
			return "Request failed (result " + str(result) + ")."

func _exit_tree() -> void:
	for http in _requests:
		if is_instance_valid(http):
			http.queue_free()
	_requests.clear()
