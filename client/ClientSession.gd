extends Node

signal session_ready(code: String)
signal session_failed(message: String)
signal join_resolved(host: String, port: int, game_id: String, game_name: String)
signal join_failed(message: String)
signal takeover_ready(code: String)
signal takeover_failed(message: String)
# Не удалось передать ссылку уже запущенному клиенту (порт занят чужим
# процессом или тот не ответил). Bootstrap по этому сигналу запускается
# обычным образом, а не остаётся с пустым окном.
signal forward_failed()
# Профиль (цвета, лицо, аксессуары) обновился после входа или ответа сайта.
# Игровая сцена слушает сигнал: она успевает заспавнить персонажа раньше,
# чем придёт ответ handshake, поэтому одного чтения в _ready недостаточно.
signal appearance_changed()
# A downloaded player-made face/shirt/accessory is now on disk.
signal custom_asset_ready(id: String)

# ==================== ClientSession.gd ====================
# Сессия игрового клиента (autoload "ClientSession").
#
# Клиент — это то же приложение, но без редактора: главное меню (Client.tscn),
# вход по аккаунту MisBlocks Site и LAN-подключение к чужому миру либо свой
# мир в режиме хоста. Между меню и миром сцена переключается, поэтому всё,
# что должно пережить переключение, живёт здесь:
#   - адрес сайта и токен сессии (Bearer, без cookie: у нативного клиента
#     нет cookie-jar, и httpOnly-cookie браузера ему не поможет);
#   - параметры следующего запуска мира: mode / host_ip / port / world_path.
#
# Файл настроек: user://client.cfg. Токен хранится в открытом виде — это
# цена за «войти один раз»; пароль не сохраняется никогда.

const CONFIG_PATH := "user://client.cfg"
const SECTION := "client"
const ClientProtocolScript = preload("res://client/ClientProtocol.gd")
const RelayProxyScript = preload("res://client/RelayProxy.gd")

const DEFAULT_SITE := "https://misblocks.ru"
const DEFAULT_IP := "127.0.0.1"
const DEFAULT_PORT := 4242

# Метка сборки клиента. Печатается в консоль и видна в меню: по ней сразу
# понятно, свежая ли версия запущена, — иначе легко тестировать старый exe.
const CLIENT_BUILD := "0.7 client-b175"
const LOG_MAX_BYTES := 262144

# Режим приложения: true — запущен игровой клиент, false — редактор.
# Определяется здесь один раз, до первой сцены (Bootstrap читает значение).
var client_mode := false

# ---- аккаунт сайта ----
var site_url := DEFAULT_SITE
var token := ""
var username := ""
var role := ""
var skin_color := "#d0b76b"
var shirt_color := "#8fd06b"
var face := "happy_smiley"
var worn_shirt := ""
var accessories: Dictionary = {}
var muted := false

# Approved player-made cosmetics: id (u_...) -> {kind, category, url, name}.
# The public catalogue is small; files are downloaded on demand and cached in
# user://custom_cosmetics so the game itself never depends on the network.
var custom_catalog: Dictionary = {}
var _custom_downloads: Dictionary = {}

# ---- следующий запуск мира ----
# "offline" — свой мир без сети, "host" — свой мир + сервер для других,
# "join" — подключение к чужому серверу.
var mode := "offline"
var host_ip := DEFAULT_IP
var port := DEFAULT_PORT
var world_path := ""
# id игры из ссылки misblocks://play?id=… — «Play!» на сайте. Клиент забирает
# карточку игры и файл мира сам; в ссылке нет ни токена, ни пароля.
var pending_game_id := ""
# Игра, в которую игрок реально зашёл: нужна для журнала чата и истории
# запусков на сайте (модератор видит, что и где писал игрок).
var current_game_id := ""
var current_game_name := ""
# Одноразовый код из ссылки Play!: клиент меняет его на JWT через
# POST /api/client/handshake. Так вход происходит на сайте, а клиенту не
# нужен собственный экран логина.
var pending_code := ""
# Код живой сессии из ссылки misblocks://join?code=XXXXXX: клиент находит
# адрес хоста через сайт и подключается к чужому миру.
var pending_join_code := ""
# Прямой адрес хоста и relay-запасной путь. Клиент сначала пробует прямой
# адрес (пинг ниже), а при неудаче автоматически переходит на relay.
var join_fallback_host := ""
var join_fallback_port := 0
# Код сессии, которую поднимает этот клиент (показывается игрокам и сайту).
var session_code := ""
# Код чужой сессии, к которой мы подключились: сайт показывает друзьям
# «Playing …» и кнопку Join, пока сессия жива.
var joined_session_code := ""
# Результат UPnP: GameRoot показывает предупреждение, если порт не открылся.
var upnp_open := false
var upnp_message := ""
var _heartbeat_timer: Timer = null
var _presence_timer: Timer = null
var _session_http: HTTPRequest = null
var _session_request := ""
var _session_port := 0
# UDP relay, если сайт его выдал: хост поднимает локальный прокси.
var relay_host := ""
var relay_port := 0
var relay_token := ""
var relay_active := false
var _relay_proxy: Node = null

# ---- единственный экземпляр клиента (IPC) ----
#
# Play! на сайте открывает ссылку misblocks://…, Windows запускает новый
# процесс клиента. Если клиент УЖЕ запущен (и мир уже открыт), второй
# экземпляр не нужен: он передаёт ссылку первому по localhost и выходит.
# Первый сам переходит в меню загрузки и открывает/подключает игру — без
# ручных действий игрока.
const IPC_PORT := 47321
const IPC_HOST := "127.0.0.1"
# Приветствие слушателя. По нему второй экземпляр понимает, что порт занят
# именно клиентом MisBlocks, а не посторонним процессом. Без подтверждения
# ссылку не отправляем и не выходим.
const IPC_BANNER := "MISBLOCKS_IPC 1\n"
var _ipc_server: TCPServer = null
var _ipc_peer: StreamPeerTCP = null
var _ipc_buffer := ""
var _forward_peer: StreamPeerTCP = null
var _forward_payload := ""
var _forward_deadline := 0
var _forwarding := false
var _forward_ack := false
var _forward_buffer := ""
# Отключает «единственный экземпляр»: нужен, чтобы запустить второй клиент
# на этой же машине для проверки Host/Join. Включается --no-ipc или
# переменной окружения MISBLOCKS_NO_IPC=1.
var _ipc_disabled := false

func _ready() -> void:
	# Ссылки от Windows приходят после "--" (см. ClientProtocol._open_command),
	# поэтому смотрим оба списка аргументов.
	var args := PackedStringArray()
	args.append_array(OS.get_cmdline_args())
	args.append_array(OS.get_cmdline_user_args())
	client_mode = OS.has_feature("client") or "--client" in args
	_ipc_disabled = OS.get_environment("MISBLOCKS_NO_IPC") == "1" or "--no-ipc" in args
	load_config()
	_apply_cmdline(args)
	if not token.is_empty():
		call_deferred("load_custom_cosmetics")

	# Web build: the Play! link from the site arrives as a normal query string.
	# Reuse the same parser as the desktop protocol so only play/join links with
	# a valid 24-hex game id and one-time code are accepted.
	if OS.has_feature("web"):
		var search := str(JavaScriptBridge.eval("window.location.search", true))
		if search.length() > 1:
			_parse_play_link("misblocks://play" + search)

	# Ранний журнал запуска. GUI-сборка на Windows не показывает консоль,
	# поэтому без него «не запускается» невозможно разобрать. Пишем только
	# в client_mode, чтобы редактор не мусорил в файл клиента.
	if client_mode:
		var text := "=== MisBlocks Client %s ===\nOS: %s\nargs: %s\n" % [
			CLIENT_BUILD, OS.get_name(), " ".join(args)]
		write_log(text)

	# Регистрация ссылки misblocks:// (Windows — реестр, Linux — .desktop).
	#
	# Регистрируем и клиент, и редактор: редактор умеет открывать --play-link
	# и запускать игровую сцену, поэтому Play! работает даже если человек
	# распаковал только архив редактора. Раньше ClientProtocol.gd вообще не
	# вызывался, а затем регистрировался только в client_mode — отсюда
	# «протокол неизвестен» после первого запуска не того exe.
	if OS.get_name() in ["Windows", "Linux", "macOS"]:
		var force_register := "--register-play" in args
		if force_register or not ClientProtocolScript.is_current():
			ClientProtocolScript.register()

	_heartbeat_timer = Timer.new()
	_heartbeat_timer.wait_time = 20.0
	_heartbeat_timer.one_shot = false
	_heartbeat_timer.timeout.connect(_send_heartbeat)
	add_child(_heartbeat_timer)

	# Присутствие для друзей: даже в меню клиент раз в 30 секунд сообщает
	# сайту, что игрок онлайн. Во время игры сюда же уходит код сессии.
	_presence_timer = Timer.new()
	_presence_timer.wait_time = 30.0
	_presence_timer.one_shot = false
	_presence_timer.timeout.connect(_send_presence)
	add_child(_presence_timer)
	_presence_timer.start()
	_setup_single_instance(args)
	# В клиенте сразу отмечаемся онлайн: иначе друзья видят «оффлайн»
	# первые 30 секунд после запуска меню.
	if client_mode:
		_send_presence()


# Путь к журналу запуска (виден в меню и в сообщении об ошибке).
func log_path() -> String:
	return ProjectSettings.globalize_path("user://client.log")


# Дописывает строку в user://client.log. Файл не растёт бесконечно:
# после 256 КБ начинается заново.
func write_log(text: String) -> void:
	var path := "user://client.log"
	var f := FileAccess.open(path, FileAccess.READ_WRITE)
	if f == null:
		f = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	# Раньше здесь каждый вызов читал ВЕСЬ лог через get_file_as_string(),
	# из-за чего при длинной сессии диск и память continuously churn'ились.
	if f.get_length() > LOG_MAX_BYTES:
		f = FileAccess.open(path, FileAccess.WRITE)
		if f == null:
			return
	f.seek_end()
	f.store_string(text)


# ------------------------------------------------- единственный экземпляр ---

func is_forwarding() -> bool:
	return _forwarding


func _setup_single_instance(args: PackedStringArray) -> void:
	if not client_mode:
		return
	if _ipc_disabled:
		write_log("IPC: disabled by --no-ipc\n")
		print("🎮 IPC: disabled (--no-ipc)")
		return
	var link := ""
	for arg in args:
		if arg.begins_with("misblocks://"):
			link = arg
		elif arg.begins_with("--play-link="):
			link = arg.substr("--play-link=".length())

	# Пытаемся стать слушателем. Успех — мы первый экземпляр.
	var server := TCPServer.new()
	if server.listen(IPC_PORT, IPC_HOST) == OK:
		_ipc_server = server
		set_process(true)
		print("🎮 IPC: listening on ", IPC_HOST, ":", IPC_PORT)
		return

	# Порт занят — клиент уже работает. Если пришла ссылка, отдаём её ему.
	if link.is_empty():
		# Обычный повторный запуск без ссылки: не мешаем (может, нужен
		# второй клиент для теста), просто продолжаем как обычно.
		write_log("IPC: port busy, no link — starting normally\n")
		return
	_forwarding = true
	_forward_ack = false
	_forward_buffer = ""
	_forward_peer = StreamPeerTCP.new()
	_forward_payload = link
	_forward_deadline = Time.get_ticks_msec() + 4000
	if _forward_peer.connect_to_host(IPC_HOST, IPC_PORT) != OK:
		_abort_forwarding("connect failed")
		return
	set_process(true)
	print("🎮 IPC: another client is running, forwarding link")
	write_log("IPC: forwarding %s\n" % link)


func _process(_delta: float) -> void:
	if _forward_peer != null:
		_poll_forwarding()
		return
	if _ipc_server == null:
		return
	while _ipc_server.is_connection_available():
		var peer := _ipc_server.take_connection()
		if peer == null:
			continue
		if _ipc_peer != null and is_instance_valid(_ipc_peer):
			_ipc_peer.disconnect_from_host()
		_ipc_peer = peer
		_ipc_buffer = ""
		# Здороваемся первыми: второй экземпляр должен убедиться, что на
		# этом порту действительно клиент MisBlocks, прежде чем выйти.
		peer.put_data(IPC_BANNER.to_utf8_buffer())
	if _ipc_peer == null:
		return
	var status := _ipc_peer.poll()
	if status != OK:
		_ipc_peer = null
		_ipc_buffer = ""
		return
	if _ipc_peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		if _ipc_peer.get_status() != StreamPeerTCP.STATUS_CONNECTING:
			_ipc_peer = null
			_ipc_buffer = ""
		return
	var available := _ipc_peer.get_available_bytes()
	if available <= 0:
		return
	var chunk := _ipc_peer.get_data(available)
	if chunk[0] == OK and chunk[1] is PackedByteArray:
		_ipc_buffer += (chunk[1] as PackedByteArray).get_string_from_utf8()
	while _ipc_buffer.find("\n") >= 0:
		var at := _ipc_buffer.find("\n")
		var line := _ipc_buffer.substr(0, at).strip_edges()
		_ipc_buffer = _ipc_buffer.substr(at + 1)
		if not line.is_empty():
			_on_ipc_command(line)


# Второй экземпляр не смог передать ссылку. Это НЕ повод выходить: пусть
# приложение запустится как обычный клиент. Иначе занятый посторонним
# процессом порт 47321 выглядел бы как «клиент не запускается».
func _abort_forwarding(reason: String) -> void:
	print("🎮 IPC: forwarding failed (", reason, ") — starting normally")
	write_log("IPC: forwarding failed (%s), starting normally\n" % reason)
	_forwarding = false
	_forward_ack = false
	_forward_buffer = ""
	_forward_payload = ""
	if _forward_peer != null:
		_forward_peer.disconnect_from_host()
		_forward_peer = null
	forward_failed.emit()


func _poll_forwarding() -> void:
	var status := _forward_peer.poll()
	if status != OK or Time.get_ticks_msec() > _forward_deadline:
		_abort_forwarding("timeout")
		return
	if _forward_peer.get_status() == StreamPeerTCP.STATUS_CONNECTING:
		return
	if _forward_peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		_abort_forwarding("disconnected")
		return

	var available := _forward_peer.get_available_bytes()
	if available > 0:
		var chunk := _forward_peer.get_data(available)
		if chunk[0] == OK and chunk[1] is PackedByteArray:
			_forward_buffer += (chunk[1] as PackedByteArray).get_string_from_utf8()
	if not _forward_ack:
		if _forward_buffer.find(IPC_BANNER.strip_edges()) < 0:
			# Баннер ещё не пришёл — ждём до дедлайна.
			return
		_forward_ack = true
		_forward_buffer = ""
		var payload := (_forward_payload + "\n").to_utf8_buffer()
		_forward_peer.put_data(payload)
		_forward_peer.disconnect_from_host()
		_forward_peer = null
		print("🎮 IPC: link forwarded, closing this instance")
		write_log("IPC: link forwarded, closing this instance\n")
		get_tree().quit()


func _on_ipc_command(line: String) -> void:
	print("🎮 IPC: command received: ", line)
	write_log("IPC command: %s\n" % line)
	# Ссылку мог прислать второй экземпляр, пока это окно было свёрнуто.
	# Поднимаем его, иначе кажется, что «клиент закрылся и ничего не открыл».
	# window_set_minimized() в DisplayServer нет (это метод Window), поэтому
	# разворачиваем через режим и только если окно действительно свёрнуто.
	if DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_MINIMIZED:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_move_to_foreground()
	var window := get_window()
	if window != null:
		window.grab_focus()
	# Сбрасываем прошлые ожидания, чтобы ссылка не смешалась со старой.
	pending_join_code = ""
	pending_game_id = ""
	pending_code = ""
	_parse_play_link(line)
	if pending_join_code.is_empty() and pending_game_id.is_empty():
		return
	# Ссылка на сессию, которую мы же и держим: выходить из своего мира и
	# подключаться к самому себе бессмысленно — сервер при этом погаснет.
	if not pending_join_code.is_empty() and not session_code.is_empty() \
			and pending_join_code == session_code \
			and NetworkManager != null and NetworkManager.is_host:
		write_log("IPC: join to own session ignored\n")
		print("🎮 IPC: already hosting session ", session_code, " — join ignored")
		return
	_relaunch_client()


# Перезапуск экрана загрузки: он уже умеет скачать игру / подключиться по
# коду, а текущий мир корректно закрывается (сессия и сеть — в leave_to_menu).
func _relaunch_client() -> void:
	write_log("IPC: opening the linked game\n")
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("leave_to_menu"):
		scene.leave_to_menu(false)
		return
	CrashGuardGDScript.begin_scene_switch()
	get_tree().change_scene_to_file("res://client/Client.tscn")

# Аргументы запуска перекрывают сохранённые настройки. Нужны и для проверки
# клиента без меню, и на будущее — когда мир будет поднимать выделенный
# сервер: `--host --port=4242` или `--join=192.168.1.5 --port=4242`.
func _apply_cmdline(args: PackedStringArray) -> void:
	for arg in args:
		if arg.begins_with("misblocks://"):
			print("🎮 Link argument: ", arg)
			_parse_play_link(arg)
		elif arg.begins_with("--play-link="):
			# Так ссылку присылает зарегистрированный обработчик Windows
			# (см. ClientProtocol._open_command).
			print("🎮 Link argument: ", arg)
			_parse_play_link(arg.substr("--play-link=".length()))
		elif arg == "--host":
			client_mode = true
			mode = "host"
		elif arg == "--offline":
			client_mode = true
			mode = "offline"
		elif arg == "--register-play":
			# Перезаписать обработчик ссылки misblocks:// (делает Client.gd).
			client_mode = true
		elif arg.begins_with("--join-session="):
			# Подключение по коду живой сессии: адрес хоста клиент спросит
			# у сайта (resolve_join), поэтому IP и порт знать не нужно.
			client_mode = true
			mode = "join"
			pending_join_code = arg.substr("--join-session=".length()) \
					.strip_edges().trim_prefix('"').trim_suffix('"').to_upper()
			print("🎮 Join by session: ", pending_join_code)
		elif arg.begins_with("--join="):
			client_mode = true
			mode = "join"
			var target := arg.substr("--join=".length()).strip_edges() \
					.trim_prefix('"').trim_suffix('"')
			# 6 букв/цифр — это код сессии, а не IP. Позволяем короткую
			# форму `--join=ABC123`, чтобы не требовать отдельного флага.
			if _looks_like_session_code(target.to_upper()) \
					and not target.contains(".") and not target.contains(":"):
				pending_join_code = target.to_upper()
				print("🎮 Join by session: ", pending_join_code)
			else:
				host_ip = target
		elif arg.begins_with("--port="):
			port = int(arg.substr("--port=".length()))

		elif arg.begins_with("--world="):
			world_path = arg.substr("--world=".length())
		elif arg.begins_with("--play="):
			client_mode = true
			pending_game_id = arg.substr("--play=".length()).strip_edges()
		elif arg.begins_with("--site="):
			site_url = arg.substr("--site=".length()).strip_edges()

# Разбор misblocks://play?id=<24 hex>. Всё остальное игнорируется: ссылка
# приходит из браузера, то есть из недоверенного источника, и превращаться
# в произвольный URL или путь она не должна.
#
# ПОЧЕМУ ПУТЬ СРАВНИВАЕТСЯ БЕЗ СЛЭШЕЙ.
# Windows нормализует ссылку перед передачей обработчику: «play» после «://»
# считается хостом, и к нему добавляется путь — до клиента приходит
#   misblocks://play/?id=6ae6…
# со слэшем, которого в ссылке на странице не было. Строгое сравнение с
# "play" из-за этого не совпадало, и Play! «ничего не делал» (проверено по
# журналу клиента).
func _parse_play_link(uri: String) -> void:
	client_mode = true
	# Кавычки вокруг значения снимаем: Windows обычно их убирает, но при
	# ручном запуске они могут дойти до нас.
	var raw := uri.strip_edges().trim_prefix('"').trim_suffix('"')
	var rest := raw
	if rest.begins_with("misblocks://"):
		rest = rest.substr("misblocks://".length())
	elif rest.begins_with("misblocks:"):
		rest = rest.substr("misblocks:".length())

	var query := ""
	var q := rest.find("?")
	var path := rest
	if q >= 0:
		path = rest.substr(0, q)
		query = rest.substr(q + 1)
	# Всё после «#» — фрагмент, для нас мусор.
	var hash_at := query.find("#")
	if hash_at >= 0:
		query = query.substr(0, hash_at)

	# «play», «play/», «/play», «play//» — одно и то же действие.
	var action := path.strip_edges()
	while action.begins_with("/"):
		action = action.substr(1)
	while action.ends_with("/"):
		action = action.substr(0, action.length() - 1)
	var action_lower := action.to_lower()

	# misblocks://join?code=ABC123 — подключиться к живой сессии.
	if action_lower == "join":
		for pair in query.split("&", false):
			var split_at := pair.find("=")
			if split_at <= 0:
				continue
			var key := pair.substr(0, split_at).strip_edges().to_lower()
			if key != "code":
				continue
			var value := pair.substr(split_at + 1).uri_decode().strip_edges().to_upper()
			if _looks_like_session_code(value):
				pending_join_code = value
				print("🎮 Join link: session ", value)
		return

	if action_lower != "play":
		return

	for pair in query.split("&", false):
		var eq := pair.find("=")
		if eq <= 0:
			continue
		var key := pair.substr(0, eq).strip_edges().to_lower()
		if key == "id" or key == "game":
			var value := pair.substr(eq + 1).uri_decode().strip_edges()
			if _looks_like_game_id(value):
				pending_game_id = value
		elif key == "code":
			var code := pair.substr(eq + 1).uri_decode().strip_edges()
			if _looks_like_code(code):
				pending_code = code
	print("🎮 Link parsed: action=", action, " game=", pending_game_id)

# ObjectId Mongo: ровно 24 шестнадцатеричных символа.
func _looks_like_game_id(value: String) -> bool:
	if value.length() != 24:
		return false
	for i in value.length():
		var code := value.unicode_at(i)
		var is_digit := code >= 48 and code <= 57
		var is_lower := code >= 97 and code <= 102
		var is_upper := code >= 65 and code <= 70
		if not (is_digit or is_lower or is_upper):
			return false
	return true

# Код сессии: 6 символов из алфавита без похожих друг на друга букв.
func _looks_like_session_code(value: String) -> bool:
	if value.length() != 6:
		return false
	for i in value.length():
		var c := value.unicode_at(i)
		var is_digit := c >= 48 and c <= 57
		var is_letter := c >= 65 and c <= 90
		if not (is_digit or is_letter):
			return false
	return true

# Одноразовый код Play!: 32..128 шестнадцатеричных символов.
func _looks_like_code(value: String) -> bool:
	if value.length() < 32 or value.length() > 128:
		return false
	for i in value.length():
		var code := value.unicode_at(i)
		var is_digit := code >= 48 and code <= 57
		var is_lower := code >= 97 and code <= 102
		var is_upper := code >= 65 and code <= 70
		if not (is_digit or is_lower or is_upper):
			return false
	return true

# Облик персонажа из аккаунта: цвета и лицо. Пустые поля не переопределяют
# значения модели по умолчанию.
func appearance() -> Dictionary:
	return {
		"skin": skin_color,
		"shirt": shirt_color,
		"face": face,
		"wornShirt": worn_shirt,
		"accessories": accessories.duplicate(true),
	}

# ------------------------------------------------- custom cosmetics ---

func load_custom_cosmetics() -> void:
	var base := site_url.strip_edges().trim_suffix("/")
	if base.is_empty() or not (base.begins_with("http://") or base.begins_with("https://")):
		return
	var http := HTTPRequest.new()
	http.timeout = 15.0
	add_child(http)
	http.request_completed.connect(_on_custom_catalog.bind(http))
	var err := http.request(base + "/api/cosmetics", PackedStringArray(["Accept: application/json"]))
	if err != OK:
		http.queue_free()

func _on_custom_catalog(result: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray, http: HTTPRequest) -> void:
	if is_instance_valid(http):
		http.queue_free()
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		return
	var parsed = JSON.parse_string(body.get_string_from_utf8())
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var items = parsed.get("cosmetics", [])
	if typeof(items) != TYPE_ARRAY:
		return
	var map := {}
	for item in items:
		if typeof(item) == TYPE_DICTIONARY and str(item.get("id", "")) != "":
			map[str(item.get("id", ""))] = item
	custom_catalog = map
	if map.is_empty():
		return
	# Make the first frame correct: request the assets the local player wears
	# before rebuilding the avatar.
	for id in _appearance_custom_ids():
		request_custom_asset(str(id))
	appearance_changed.emit()

func _appearance_custom_ids() -> Array:
	var ids: Array = []
	var face_value := str(face)
	if face_value.begins_with("u_") and not ids.has(face_value):
		ids.append(face_value)
	var shirt_value := str(worn_shirt)
	if shirt_value.begins_with("u_") and not ids.has(shirt_value):
		ids.append(shirt_value)
	for category in accessories:
		var value := str(accessories[category])
		if value.begins_with("u_") and not ids.has(value):
			ids.append(value)
	return ids

func custom_cosmetic(id: String) -> Dictionary:
	var value = custom_catalog.get(id, null)
	return (value as Dictionary) if typeof(value) == TYPE_DICTIONARY else {}

func _custom_asset_path(id: String, url: String) -> String:
	var ext := url.get_extension().to_lower()
	if ext.is_empty() or ext.length() > 8:
		ext = "png"
	return "user://custom_cosmetics/" + id + "." + ext

# Returns a cached file path, starting a background download when missing.
func ensure_custom_asset(id: String) -> String:
	if id.is_empty():
		return ""
	var info := custom_cosmetic(id)
	if info.is_empty():
		return ""
	var path := _custom_asset_path(id, str(info.get("url", "")))
	if FileAccess.file_exists(path):
		return path
	request_custom_asset(id)
	return ""

func request_custom_asset(id: String) -> void:
	if id.is_empty() or _custom_downloads.has(id):
		return
	var info := custom_cosmetic(id)
	if info.is_empty():
		return
	var url := str(info.get("url", ""))
	if url.is_empty():
		return
	var base := site_url.strip_edges().trim_suffix("/")
	if base.is_empty():
		return
	var path := _custom_asset_path(id, url)
	_custom_downloads[id] = true
	var http := HTTPRequest.new()
	http.timeout = 45.0
	add_child(http)
	http.request_completed.connect(_on_custom_asset_download.bind(id, path, http))
	var err := http.request(base + url, PackedStringArray())
	if err != OK:
		_custom_downloads.erase(id)
		http.queue_free()

func _on_custom_asset_download(result: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray,
		id: String, path: String, http: HTTPRequest) -> void:
	if is_instance_valid(http):
		http.queue_free()
	_custom_downloads.erase(id)
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200 or body.is_empty():
		return
	var dir := path.get_base_dir()
	if not dir.is_empty():
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_buffer(body)
	f.close()
	custom_asset_ready.emit(id)
	# Refresh the local avatar and any remote player wearing this item.
	appearance_changed.emit()

# ---------------------------------------------------------------- аккаунт

func is_signed_in() -> bool:
	return not token.is_empty() and not username.is_empty()

# Ник, который уходит в сеть и показывается в HUD.
func display_nick() -> String:
	if not username.is_empty():
		return username
	return "Player"

# Применяет ответ POST /api/client/login: {token, user:{...}}.
func apply_login(data: Dictionary) -> void:
	token = str(data.get("token", token))
	var user = data.get("user", {})
	if user is Dictionary:
		apply_profile(user)
	save_config()
	# Друзья видят игрока онлайн сразу после входа, не ожидая первого тика.
	_send_presence()

# Применяет профиль (ответ /api/auth/me или /api/client/login).
func apply_profile(user: Dictionary) -> void:
	username = str(user.get("username", username))
	role = str(user.get("role", role))
	skin_color = str(user.get("skinColor", skin_color))
	shirt_color = str(user.get("shirtColor", shirt_color))
	face = str(user.get("face", face))
	worn_shirt = str(user.get("wornShirt", worn_shirt))
	if user.get("accessories") is Dictionary:
		accessories = (user.get("accessories") as Dictionary).duplicate(true)
	muted = bool(user.get("chatMuted", muted))
	save_config()
	if custom_catalog.is_empty():
		load_custom_cosmetics()
	appearance_changed.emit()

func sign_out() -> void:
	token = ""
	username = ""
	role = ""
	face = ""
	worn_shirt = ""
	accessories = {}
	muted = false
	save_config()
	appearance_changed.emit()

# Ник для сетевой игры: только имя аккаунта, гостей нет.
func net_nick() -> String:
	var nick := display_nick().strip_edges()
	if nick.length() > NetProtocol.CHAT_NICK_MAX:
		nick = nick.substr(0, NetProtocol.CHAT_NICK_MAX)
	if nick.is_empty():
		nick = "Player"
	return nick


# ------------------------------------------------------- moderation log ---
# Клиент пишет свои сообщения и запуски игр на сайт. Это fire-and-forget:
# отдельный HTTPRequest на запрос, ответ не влияет на игру. Сервер сам
# проверяет токен и мьют, поэтому локальная проверка — только для быстрого
# ответа игроку, а не для безопасности.

func log_chat(text: String, kind: String, to: String) -> void:
	if text.strip_edges().is_empty():
		return
	_post_telemetry("/api/chat/log", {
		"text": text,
		"kind": kind,
		"to": to,
		"gameId": current_game_id,
		"gameName": current_game_name,
	})

func log_play(game_id: String, game_name: String) -> void:
	current_game_id = game_id
	current_game_name = game_name
	if game_id.is_empty() and game_name.is_empty():
		return
	_post_telemetry("/api/play/log", {
		"gameId": game_id,
		"gameName": game_name,
	})

func _post_telemetry(path: String, payload: Dictionary) -> void:
	if not is_signed_in():
		return
	var http := HTTPRequest.new()
	http.timeout = 8.0
	add_child(http)
	http.request_completed.connect(func(result: int, code: int, _h: PackedStringArray, _b: PackedByteArray) -> void:
		# Мьют могли выдать уже после входа: сервер отвечает 403, клиент
		# сразу перестаёт отправлять сообщения до следующего входа.
		if result == HTTPRequest.RESULT_SUCCESS and code == 403:
			muted = true
		http.queue_free()
	)
	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Accept: application/json",
		"Authorization: Bearer " + token,
	])
	var err := http.request(site_url.strip_edges().trim_suffix("/") + path,
			headers, HTTPClient.METHOD_POST, JSON.stringify(payload))
	if err != OK:
		http.queue_free()

# ---------------------------------------------------------- live sessions ---

# Поднять сессию на сайте: хост клиента вызывает это сразу после успешного
# host_game(). Без входа на сайте сессия не публикуется (некому её назвать).
func announce_session(port_value: int) -> void:
	if not is_signed_in():
		print("🎮 Session: not signed in, the session stays LAN-only")
		return
	if port_value <= 0 or port_value > 65535:
		return
	_session_port = port_value
	_map_upnp(port_value)
	_register_session(port_value)

func _map_upnp(port_value: int) -> void:
	# Маршрутизатор с UPnP открывает UDP-порт автоматически; если его нет,
	# игрокам вне локальной сети нужен проброс порта вручную. 600 мс — цена
	# одной попытки при старте мира, дальше сеть уже не трогаем.
	upnp_open = false
	upnp_message = ""
	var upnp := UPNP.new()
	if upnp.discover(600, 2, "InternetGatewayDevice") != OK:
		upnp_message = "UPnP is unavailable. If friends outside your network cannot join, forward UDP port " + str(port_value) + " on your router."
		return
	if upnp.get_gateway_count() <= 0:
		upnp_message = "No UPnP router found. If friends outside your network cannot join, forward UDP port " + str(port_value) + " on your router."
		return
	if upnp.get_valid_gateway() == null:
		upnp_message = "UPnP gateway is not usable. If friends outside your network cannot join, forward UDP port " + str(port_value) + " on your router."
		return
	var result := upnp.add_port_mapping(port_value, port_value, "MisBlocks", "UDP", 0)
	if result == 0:
		upnp_open = true
		upnp_message = "UPnP: UDP " + str(port_value) + " is open (external " + upnp.get_external_ip() + ")."
		print("🌐 ", upnp_message)
	else:
		upnp_message = "UPnP could not open UDP port " + str(port_value) + ". Forward it on your router for players outside your network."
		print("🌐 UPnP: port mapping failed (", result, "), players outside the LAN need port forwarding")

func _register_session(port_value: int) -> void:
	var payload := {"port": port_value, "version": CLIENT_BUILD}
	# Локальные адреса хоста: по ним подключаются игроки в той же сети (и
	# второй клиент на этой же машине). Публичный адрес с сайта в таких
	# случаях часто не работает: роутер не всегда умеет «hairpin NAT»,
	# и подключение к собственному внешнему IP просто висит.
	var local_ips := _local_ipv4_candidates()
	if not local_ips.is_empty():
		payload["localIp"] = ",".join(local_ips)
	if not pending_game_id.is_empty():
		payload["gameId"] = pending_game_id
	_api_call(HTTPClient.METHOD_POST, "/api/sessions", payload, "create")

func _send_heartbeat() -> void:
	if session_code.is_empty() or token.is_empty():
		return
	var players := 1
	if multiplayer.multiplayer_peer != null:
		players = multiplayer.get_peers().size() + 1
	_api_call(HTTPClient.METHOD_POST,
			"/api/sessions/" + session_code + "/heartbeat",
			{"players": players}, "heartbeat")
	_send_presence()

# Отдельный HTTPRequest, чтобы presence не отменял heartbeat/resolve: у
# _api_call один общий запрос и новый вызов освобождает предыдущий.
func _send_presence() -> void:
	if not is_signed_in() or not is_inside_tree():
		return
	var code := session_code
	if code.is_empty():
		code = joined_session_code
	_post_telemetry("/api/presence", {"sessionCode": code})

# Клиент потерял соединение или вышел из чужого мира: больше не «играет».
func clear_joined_session() -> void:
	if joined_session_code.is_empty():
		return
	joined_session_code = ""
	_send_presence()

func stop_session(remove: bool = true) -> void:
	if _heartbeat_timer != null:
		_heartbeat_timer.stop()
	_stop_relay_proxy()
	var code := session_code
	session_code = ""
	joined_session_code = ""
	# Host with guests: keep the site session and relay alive for a short
	# takeover by another player. They expire by TTL/idle if nobody takes over.
	var keep_for_migration := false
	if remove and NetworkManager != null:
		# had_peers is captured by NetworkManager.stop() before the peer is
		# torn down; is_host is already false by the time this runs.
		keep_for_migration = bool(NetworkManager.had_peers)
		if NetworkManager.is_host and NetworkManager.multiplayer != null \
				and NetworkManager.multiplayer.multiplayer_peer != null:
			keep_for_migration = keep_for_migration \
					or NetworkManager.multiplayer.get_peers().size() > 0
	if remove and not keep_for_migration and not code.is_empty() and is_signed_in():
		_api_call(HTTPClient.METHOD_DELETE, "/api/sessions/" + code, {}, "delete")
	_send_presence()

# ---------------------------------------------------------- выбор адреса ---
#
# Хост сообщает свои локальные IPv4 вместе с сессией. Это нужно для двух
# частых случаев, где публичный адрес не работает:
#   - второй клиент на той же машине: соединение с собственным внешним IP
#     упирается в отсутствие hairpin NAT и висит до таймаута;
#   - два игрока в одной локальной сети: наружу они выходят через один
#     роутер, и внешний адрес изнутри сети тоже часто недоступен.
#
# Решение принимается по адресам, а не вслепую: точное совпадение локального
# адреса хоста со своим — это та же машина (идём на 127.0.0.1); совпадение
# подсети — только если сайт подтвердил, что внешний IP у нас общий.

func _local_ipv4_candidates() -> Array:
	var out: Array = []
	for address in IP.get_local_addresses():
		var ip := str(address).strip_edges()
		if _is_private_ipv4(ip) and not out.has(ip):
			out.append(ip)
	out.sort_custom(func(a, b): return _ip_rank(str(a)) < _ip_rank(str(b)))
	return out.slice(0, 4)

func _ip_rank(ip: String) -> int:
	if ip.begins_with("192.168."):
		return 0
	if ip.begins_with("10."):
		return 1
	return 2

func _is_private_ipv4(ip: String) -> bool:
	var parts := ip.split(".")
	if parts.size() != 4:
		return false
	for part in parts:
		if not str(part).is_valid_int():
			return false
		var value := int(part)
		if value < 0 or value > 255:
			return false
	var a := int(parts[0])
	var b := int(parts[1])
	return a == 10 or (a == 172 and b >= 16 and b <= 31) or (a == 192 and b == 168)

func _same_subnet24(a: String, b: String) -> bool:
	var pa := a.split(".")
	var pb := b.split(".")
	if pa.size() < 3 or pb.size() < 3:
		return false
	return pa[0] == pb[0] and pa[1] == pb[1] and pa[2] == pb[2]

# Чистый адрес для ENet create_client().
#
# Сайт за прокси может отдать IPv6-mapped ("::ffff:1.2.3.4") или адрес с
# zone-id ("fe80::1%eth0"). ENet такие строки не разбирает — получалась
# «ошибка подключения» при вроде бы верном адресе. Убираем префикс, зону
# и квадратные скобки.
func _normalize_host(host: String) -> String:
	var h := host.strip_edges()
	if h.begins_with("[") and h.ends_with("]"):
		h = h.substr(1, h.length() - 2)
	var lower := h.to_lower()
	if lower.begins_with("::ffff:"):
		h = h.substr(7)
	var zone := h.find("%")
	if zone >= 0:
		h = h.substr(0, zone)
	return h.strip_edges()

func _prefer_local_host(public_host: String, local_csv: String,
		my_public_ip: String) -> String:
	if local_csv.is_empty():
		return public_host
	var mine := _local_ipv4_candidates()
	if mine.is_empty():
		return public_host
	var hosts: Array = []
	for item in local_csv.split(",", false):
		var ip := str(item).strip_edges()
		if _is_private_ipv4(ip):
			hosts.append(ip)
	if hosts.is_empty():
		return public_host
	# Сайт сообщил наш внешний адрес и он другой — значит, хост в чужой
	# сети. Локальные адреса там бесполезны, а совпадение 192.168.1.x у
	# двух разных сетей — обычное дело.
	if not my_public_ip.is_empty() and my_public_ip != public_host:
		return public_host
	# Тот же локальный адрес — значит, это эта же машина. Loopback не
	# зависит от маршрутизации и работает всегда.
	for ip in hosts:
		if ip in mine:
			return "127.0.0.1"
	# Своя подсеть — только если внешний адрес общий (сайт его сообщил):
	# иначе у двух разных сетей легко совпадают 192.168.1.x, и мы бы
	# подключились к чужому устройству поблизости.
	var same_network := not my_public_ip.is_empty() and my_public_ip == public_host
	if not same_network:
		return public_host
	for ip in hosts:
		for local_ip in mine:
			if _same_subnet24(ip, local_ip):
				return ip
	return public_host

# Код с сайта -> адрес хоста. Сайт не отдаёт адреса в списке, только здесь.
func resolve_join(code: String) -> void:
	var clean := code.strip_edges().to_upper()
	if not _looks_like_session_code(clean):
		join_failed.emit("A session code is 6 letters or digits.")
		return
	_api_call(HTTPClient.METHOD_GET, "/api/sessions/" + clean, {}, "resolve")

# Забрать сессию после выхода старого хоста. Сайт меняет host и отдаёт
# relay-данные; клиент поднимает ENet-сервер на local_port и локальный relay.
func takeover_session(code: String, local_port: int) -> void:
	var clean := code.strip_edges().to_upper()
	if not _looks_like_session_code(clean) or local_port <= 0:
		takeover_failed.emit("Could not take over the session.")
		return
	_session_port = local_port
	_api_call(HTTPClient.METHOD_POST, "/api/sessions/" + clean + "/takeover", {
		"port": local_port,
	}, "takeover")

func _api_call(method: int, path: String, body: Dictionary, kind: String) -> void:
	if _session_http != null and is_instance_valid(_session_http):
		_session_http.queue_free()
	_session_http = HTTPRequest.new()
	_session_http.timeout = 10.0
	_session_request = kind
	add_child(_session_http)
	_session_http.request_completed.connect(_on_session_response)

	var headers := PackedStringArray(["Accept: application/json"])
	if not token.is_empty():
		headers.append("Authorization: Bearer " + token)
	var payload := ""
	if method == HTTPClient.METHOD_POST:
		headers.append("Content-Type: application/json")
		payload = JSON.stringify(body)

	var url := site_url.strip_edges().trim_suffix("/") + path
	var err := _session_http.request(url, headers, method, payload)
	if err != OK:
		_on_session_error(kind, "Cannot reach the site (error " + str(err) + ").")

func _on_session_response(result: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray) -> void:
	var kind := _session_request
	_session_request = ""
	if result != HTTPRequest.RESULT_SUCCESS:
		_on_session_error(kind, "The site did not answer.")
		return

	var data = JSON.parse_string(body.get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY:
		data = {}
	var code := int(response_code)

	if (code < 200 or code >= 300):
		# Сессия истекла (например, клиент был свёрнут): регистрируем заново.
		if kind == "heartbeat" and code == 410 and _session_port > 0:
			_register_session(_session_port)
			return
		_on_session_error(kind, str(data.get("message", "HTTP " + str(code))))
		return

	match kind:
		"heartbeat":
			# Сайт мог пересоздать relay (например, после рестарта сервиса).
			# Без перезапуска локального прокси хост остаётся на старом порту,
			# а гостям уже выдают новый — они стучатся в пустоту.
			var beat_host := str(data.get("relayHost", "")).strip_edges()
			var beat_port := int(data.get("relayPort", 0))
			var beat_token := str(data.get("relayToken", ""))
			if beat_port > 0 and not beat_host.is_empty() and not beat_token.is_empty() \
					and (beat_host != relay_host or beat_port != relay_port \
					or beat_token != relay_token or not relay_active):
				relay_host = beat_host
				relay_port = beat_port
				relay_token = beat_token
				_start_relay_proxy()
		"takeover":
			session_code = str(data.get("code", "")).strip_edges().to_upper()
			relay_host = str(data.get("relayHost", "")).strip_edges()
			relay_port = int(data.get("relayPort", 0))
			relay_token = str(data.get("relayToken", ""))
			if not session_code.is_empty():
				if _heartbeat_timer != null:
					_heartbeat_timer.start()
				_start_relay_proxy()
				_send_presence()
				takeover_ready.emit(session_code)
			else:
				takeover_failed.emit("The site did not return the session.")
		"create":
			var new_code := str(data.get("code", ""))
			if new_code.is_empty():
				_on_session_error(kind, "The site did not return a session code.")
				return
			session_code = new_code
			relay_host = str(data.get("relayHost", ""))
			relay_port = int(data.get("relayPort", 0))
			relay_token = str(data.get("relayToken", ""))
			_start_relay_proxy()
			if _heartbeat_timer != null:
				_heartbeat_timer.start()
			print("🎮 Session listed: ", session_code)
			_send_presence()
			session_ready.emit(session_code)
		"resolve":
			var host := _normalize_host(str(data.get("hostIp", "")))
			var port_value := int(data.get("port", 0))
			if host.is_empty() or port_value <= 0:
				_on_session_error(kind, "The host address is missing.")
				return
			var relay_port_value := int(data.get("relayPort", 0))
			var relay_host_value := str(data.get("relayHost", "")).strip_edges()
			# Прямой адрес — первый кандидат: на LAN/хорошем NAT он даёт
			# меньший пинг. Relay остаётся запасным и обязательным для CGNAT.
			join_fallback_host = ""
			join_fallback_port = 0
			if relay_port_value > 0 and not relay_host_value.is_empty():
				relay_host = relay_host_value
				relay_port = relay_port_value
				join_fallback_host = relay_host_value
				join_fallback_port = relay_port_value
				host = _prefer_local_host(host, str(data.get("localIp", "")),
						str(data.get("yourIp", "")))
			else:
				host = _prefer_local_host(host, str(data.get("localIp", "")),
						str(data.get("yourIp", "")))
			if host.is_empty():
				host = relay_host_value
				port_value = relay_port_value
			joined_session_code = str(data.get("code", "")).strip_edges().to_upper()
			_send_presence()
			join_resolved.emit(host, port_value, str(data.get("gameId", "")),
					str(data.get("gameName", "")))

func _start_relay_proxy() -> void:
	_stop_relay_proxy()
	if relay_port <= 0 or relay_host.is_empty() or relay_token.is_empty():
		return
	if _session_port <= 0:
		return
	_relay_proxy = RelayProxyScript.new()
	_relay_proxy.name = "RelayProxy"
	add_child(_relay_proxy)
	relay_active = _relay_proxy.start(relay_host, relay_port, relay_token, _session_port)
	if not relay_active:
		_relay_proxy.queue_free()
		_relay_proxy = null

func _stop_relay_proxy() -> void:
	relay_active = false
	if _relay_proxy != null and is_instance_valid(_relay_proxy):
		if _relay_proxy.has_method("stop"):
			_relay_proxy.stop()
		_relay_proxy.queue_free()
	_relay_proxy = null

func _on_session_error(kind: String, message: String) -> void:
	match kind:
		"create":
			print("🎮 Session: could not publish (", message, ")")
			session_failed.emit(message)
		"resolve":
			join_failed.emit(message)
		"takeover":
			takeover_failed.emit(message)
		_:
			print("🎮 Session (", kind, "): ", message)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		stop_session(true)

# ---------------------------------------------------------------- конфиг

func load_config() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) != OK:
		return                          # файла нет — остаются значения по умолчанию
	site_url = str(cfg.get_value(SECTION, "site_url", DEFAULT_SITE))
	token = str(cfg.get_value(SECTION, "token", ""))
	username = str(cfg.get_value(SECTION, "username", ""))
	role = str(cfg.get_value(SECTION, "role", ""))
	skin_color = str(cfg.get_value(SECTION, "skin_color", skin_color))
	shirt_color = str(cfg.get_value(SECTION, "shirt_color", shirt_color))
	face = str(cfg.get_value(SECTION, "face", face))
	worn_shirt = str(cfg.get_value(SECTION, "worn_shirt", worn_shirt))
	var acc_value = cfg.get_value(SECTION, "accessories", accessories)
	if acc_value is Dictionary:
		accessories = (acc_value as Dictionary).duplicate(true)
	host_ip = str(cfg.get_value(SECTION, "host_ip", DEFAULT_IP))
	port = int(cfg.get_value(SECTION, "port", DEFAULT_PORT))
	world_path = str(cfg.get_value(SECTION, "world_path", ""))

func save_config() -> void:
	var cfg := ConfigFile.new()
	cfg.load(CONFIG_PATH)               # не теряем ключи, которых нет в этом файле
	cfg.set_value(SECTION, "site_url", site_url)
	cfg.set_value(SECTION, "token", token)
	cfg.set_value(SECTION, "username", username)
	cfg.set_value(SECTION, "role", role)
	cfg.set_value(SECTION, "skin_color", skin_color)
	cfg.set_value(SECTION, "shirt_color", shirt_color)
	cfg.set_value(SECTION, "face", face)
	cfg.set_value(SECTION, "worn_shirt", worn_shirt)
	cfg.set_value(SECTION, "accessories", accessories)
	cfg.set_value(SECTION, "host_ip", host_ip)
	cfg.set_value(SECTION, "port", port)
	cfg.set_value(SECTION, "world_path", world_path)
	cfg.save(CONFIG_PATH)
