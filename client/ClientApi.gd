extends Node

# ==================== ClientApi.gd ====================
# HTTP-клиент сайта MisBlocks для игрового клиента.
#
# Вход: POST /api/client/login — сайт отдаёт JWT в теле ответа (у нативного
# приложения нет cookie-jar, а Bearer он понимает во всех защищённых
# маршрутах). Проверка сессии: GET /api/auth/me с Authorization: Bearer.
#
# Запуск игры с сайта: ссылка misblocks://play?id=… приносит только id.
# Дальше клиент берёт карточку игры (GET /api/games/:id) и скачивает файл
# мира с /uploads/…, после чего открывает его как обычный проект.
#
# Один запрос за раз: новый вызов отменяет предыдущий. Это UI-логин и
# загрузка, а не шина сообщений — параллельные запросы здесь не нужны.

signal login_succeeded(data: Dictionary)
signal login_failed(message: String)
signal profile_loaded(data: Dictionary)
signal profile_failed(message: String)
signal game_loaded(game: Dictionary)
signal game_failed(message: String)
signal games_found(games: Array)
signal games_failed(message: String)
signal home_loaded(data: Dictionary)
signal home_failed(message: String)
signal world_downloaded(path: String)
signal world_failed(message: String)
signal action_done(message: String)
signal action_failed(message: String)

const TIMEOUT_SEC := 10.0
# Файл мира может быть крупным — на скачивание даём больше времени.
const DOWNLOAD_TIMEOUT_SEC := 120.0

var _http: HTTPRequest = null
var _kind := ""
var _world_dest := ""

# ---------------------------------------------------------------- запросы

func login(base_url: String, username: String, password: String) -> void:
	_post(base_url, "/api/client/login", {
		"username": username,
		"password": password,
	}, "login")

func fetch_profile(base_url: String, token: String) -> void:
	_request_get(base_url, "/api/auth/me", token, "profile")

# Обмен одноразового кода из ссылки Play! на сессию. Ответ — как у login,
# поэтому дальше срабатывает тот же сигнал login_succeeded.
func handshake(base_url: String, code: String) -> void:
	_post(base_url, "/api/client/handshake", {"code": code}, "login")

# Жалоба на игрока от имени вошедшего аккаунта (Bearer, без cookie).
func report_player(base_url: String, token: String, username: String, reason: String) -> void:
	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Accept: application/json",
		"Authorization: Bearer " + token,
	])
	_send(base_url, "/api/players/" + username.uri_encode() + "/report",
			HTTPClient.METHOD_POST, headers, JSON.stringify({"reason": reason}), "action")

# Карточка игры. Публично видны только одобренные игры, поэтому токен
# передаём: модератор должен проверить игру из очереди до одобрения.
func fetch_game(base_url: String, game_id: String, token: String = "") -> void:
	_request_get(base_url, "/api/games/" + game_id.uri_encode(), token, "game")

# Поиск мест из клиента. Пустой запрос возвращает недавние одобренные игры:
# так домашний экран сразу показывает, что можно запустить.
func search_games(base_url: String, query: String, token: String = "") -> void:
	var q := query.strip_edges()
	var path := "/api/search/places"
	if not q.is_empty():
		path += "?q=" + q.uri_encode()
	_request_get(base_url, path, token, "search")

# Домашний экран: живые сессии и друзья одним запросом.
func fetch_home(base_url: String, token: String) -> void:
	_request_get(base_url, "/api/client/home", token, "home")

# Скачать файл мира в dest_path (user://…). Принимается только свой
# /uploads/… — чужой или внешний URL от сервера не выполняем.
func download_world(base_url: String, file_url: String, dest_path: String) -> void:
	var path := file_url.strip_edges()
	if not path.begins_with("/uploads/"):
		_fail_kind("world", "The game has no downloadable world file.")
		return
	var dir := dest_path.get_base_dir()
	if not dir.is_empty():
		DirAccess.make_dir_recursive_absolute(dir)
	_world_dest = dest_path
	_send(base_url, path, HTTPClient.METHOD_GET, PackedStringArray(), "", "world",
			DOWNLOAD_TIMEOUT_SEC)

# Отменяет текущий запрос (например, при закрытии меню).
func cancel() -> void:
	_kind = ""
	_cleanup()

# ---------------------------------------------------------------- внутреннее

func _post(base_url: String, path: String, payload: Dictionary, kind: String) -> void:
	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Accept: application/json",
	])
	_send(base_url, path, HTTPClient.METHOD_POST, headers, JSON.stringify(payload), kind)

func _request_get(base_url: String, path: String, token: String, kind: String) -> void:
	var headers := PackedStringArray(["Accept: application/json"])
	if not token.is_empty():
		headers.append("Authorization: Bearer " + token)
	_send(base_url, path, HTTPClient.METHOD_GET, headers, "", kind)

# Имя не _get: так называется виртуальный метод Object, сигнатура не совпадёт.
func _send(base_url: String, path: String, method: int, headers: PackedStringArray,
		body: String, kind: String, timeout: float = TIMEOUT_SEC) -> void:
	_kind = kind
	_cleanup()
	var url := _join_url(base_url, path)
	if not (url.begins_with("http://") or url.begins_with("https://")):
		_fail("Site address must start with http:// or https://")
		return
	_http = HTTPRequest.new()
	_http.timeout = timeout
	add_child(_http)
	_http.request_completed.connect(_on_request_completed)
	var err := _http.request(url, headers, method, body)
	if err != OK:
		_fail("Cannot reach " + url + " (error " + str(err) + ")")

func _on_request_completed(result: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray) -> void:
	var kind := _kind
	if result != HTTPRequest.RESULT_SUCCESS:
		_fail_kind(kind, _result_text(result))
		return

	# Файл мира — это не JSON, его кладём на диск как есть.
	if kind == "world":
		if response_code != 200:
			_fail_kind(kind, "The site answered HTTP " + str(response_code) + ".")
			return
		# Проверяем, что скачался настоящий мир, а не обрезанный или битый
		# файл. Раньше такой файл сохранялся, GameRoot не находил "blocks"
		# и молча строил пустую стартовую платформу — со стороны это
		# выглядело как «игра не загрузилась и зависла».
		var text := body.get_string_from_utf8().trim_prefix("\ufeff")
		var parsed = JSON.parse_string(text)
		if not (parsed is Dictionary and parsed.get("blocks") is Array):
			_fail_kind(kind, "The game's world file is broken (it has no block list). " +
					"Ask the author to export and upload the world again.")
			return
		var dest := _world_dest
		var file := FileAccess.open(dest, FileAccess.WRITE)
		if file == null:
			_fail_kind(kind, "Cannot write " + dest + " (error " +
					str(FileAccess.get_open_error()) + ").")
			return
		file.store_buffer(body)
		file.close()
		_kind = ""
		_cleanup()
		world_downloaded.emit(dest)
		return

	var text := body.get_string_from_utf8()
	var parsed = JSON.parse_string(text)
	var data: Dictionary = parsed if parsed is Dictionary else {}
	if response_code != 200:
		_fail_kind(kind, str(data.get("message", "HTTP " + str(response_code))))
		return

	if kind == "login":
		if str(data.get("token", "")).is_empty():
			_fail_kind(kind, "Server did not return a session token.")
			return
		_kind = ""
		_cleanup()
		login_succeeded.emit(data)
		return
	if kind == "game":
		_kind = ""
		_cleanup()
		game_loaded.emit(data)
		return
	if kind == "search":
		_kind = ""
		_cleanup()
		var games = data.get("games", [])
		games_found.emit(games if games is Array else [])
		return
	if kind == "home":
		_kind = ""
		_cleanup()
		home_loaded.emit(data)
		return
	if kind == "action":
		_kind = ""
		_cleanup()
		action_done.emit(str(data.get("message", "Done.")))
		return
	_kind = ""
	_cleanup()
	profile_loaded.emit(data)

# Ошибку отдаём только тому, кто её ждёт: отменённый запрос молчит.
func _fail_kind(kind: String, message: String) -> void:
	_kind = ""
	_cleanup()
	match kind:
		"login":
			login_failed.emit(message)
		"profile":
			profile_failed.emit(message)
		"game":
			game_failed.emit(message)
		"search":
			games_failed.emit(message)
		"home":
			home_failed.emit(message)
		"world":
			world_failed.emit(message)
		"action":
			action_failed.emit(message)

func _fail(message: String) -> void:
	_fail_kind(_kind, message)

func _cleanup() -> void:
	if _http != null and is_instance_valid(_http):
		if _http.request_completed.is_connected(_on_request_completed):
			_http.request_completed.disconnect(_on_request_completed)
		_http.queue_free()
	_http = null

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

# "http://host:3000/" + "api/x" -> "http://host:3000/api/x"
func _join_url(base_url: String, path: String) -> String:
	var base := base_url.strip_edges()
	while base.ends_with("/"):
		base = base.substr(0, base.length() - 1)
	return base + path
