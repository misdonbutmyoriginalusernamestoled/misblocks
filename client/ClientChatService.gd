extends Node

# ==================== ClientChatService.gd ====================
# Чат и состав сервера для игрового клиента.
#
# Схема звезда: клиенты никогда не говорят друг с другом напрямую, всё идёт
# через хост (в будущем — выделенный сервер). Хост здесь единственный, кто
# решает, что попадёт в эфир:
#   - ник автора берётся из его карты пиров (GameRoot.net_players), а не из
#     присланного текста;
#   - длина ограничивается NetProtocol.CHAT_TEXT_MAX, переводы строк и
#     управляющие символы вырезаются;
#   - личное сообщение доставляется по нику получателя из того же списка.
#
# Раз в ROSTER_INTERVAL хост рассылает состав сервера с пингом (ENet отдаёт
# RTT только на хосте, поэтому клиенты получают его готовым числом).
#
# Отдельный узел, а не часть GameRoot: сетевой чат не должен раздувать
# и без того большой файл игрового режима.

signal line_added(from: String, text: String, kind: String)
signal roster_changed(players: Array, maximum: int)
signal clear_requested()

const NetProtocolScript = preload("res://NetProtocol.gd")
const ChatCensor = preload("res://client/ChatCensor.gd")

# Как часто хост публикует состав сервера.
const ROSTER_INTERVAL := 2.0

# ---- антиспам ----
# Клиент: не больше SPAM_MAX сообщений за SPAM_WINDOW секунд и не чаще
# SPAM_MIN_GAP секунд между соседними. Хост проверяет то же самое для каждого
# пира отдельно (клиенту доверять нельзя) и дополнительно режет повторы.
const SPAM_WINDOW := 10.0
const SPAM_MAX := 6
const SPAM_MIN_GAP := 0.6
const SPAM_REPEAT_SEC := 4.0

var _send_times: Array = []
var _peer_times: Dictionary = {}      # peer_id -> Array[float]
var _peer_last_text: Dictionary = {}  # peer_id -> {text, at}

var root: Node = null
var players: Array = []
var max_players := NetProtocolScript.MAX_PLAYERS

var _roster_timer := 0.0
var _last_roster_size := -1
var _active := false

# ---------------------------------------------------------------- жизненный цикл

func setup(game_root: Node) -> void:
	root = game_root
	NetworkManager.message_received.connect(_on_message)
	NetworkManager.connected_to_server.connect(_on_connected_to_server)
	NetworkManager.server_disconnected.connect(_on_server_disconnected)
	NetworkManager.connection_failed.connect(_on_connection_failed)
	_active = true
	publish_local_roster()

func _exit_tree() -> void:
	if not _active:
		return
	_active = false
	if NetworkManager.message_received.is_connected(_on_message):
		NetworkManager.message_received.disconnect(_on_message)
	if NetworkManager.connected_to_server.is_connected(_on_connected_to_server):
		NetworkManager.connected_to_server.disconnect(_on_connected_to_server)
	if NetworkManager.server_disconnected.is_connected(_on_server_disconnected):
		NetworkManager.server_disconnected.disconnect(_on_server_disconnected)
	if NetworkManager.connection_failed.is_connected(_on_connection_failed):
		NetworkManager.connection_failed.disconnect(_on_connection_failed)

func _process(delta: float) -> void:
	if not _active or not NetworkManager.is_host:
		return
	_roster_timer += delta
	if _roster_timer >= ROSTER_INTERVAL:
		_roster_timer = 0.0
		push_roster()

# ---------------------------------------------------------------- события запуска

func on_host_started(port: int) -> void:
	say("Server", "Your server is up on port " + str(port) +
			". Others join with your IP and that port.", "system")
	push_roster()

func on_join_started(ip: String, port: int) -> void:
	say("Server", "Connecting to " + ip + ":" + str(port) + "…", "system")

func on_offline_started() -> void:
	say("Server", "Offline world. Esc — game menu (host, join, sound, quit).", "system")
	if not NetworkManager.nick.is_empty() and NetworkManager.nick != "Player":
		say("Server", "Signed in as " + NetworkManager.nick + ".", "system")
	else:
		say("Server", "Not signed in. Press Play! on the site while signed in to use your account.", "system")
	publish_local_roster()

# Офлайн (или до ответа хоста) список игроков не должен быть пустым: в нём
# как минимум мы сами. Иначе панель Players выглядит сломанной.
func publish_local_roster() -> void:
	players = [{
		"id": 0,
		"nick": NetworkManager.nick,
		"host": true,
		"rtt": 0,
	}]
	max_players = NetProtocolScript.MAX_PLAYERS
	roster_changed.emit(players, max_players)

# Системная строка только в локальный лог.
func say(from: String, text: String, kind: String = "system") -> void:
	print("[chat] ", kind, " ", from, ": ", text)
	line_added.emit(from, text, kind)

# Системная строка всем на сервере (и хосту локально).
func say_all(text: String) -> void:
	if NetworkManager.is_host:
		_publish({"from": "Server", "text": text, "kind": "system"})
	else:
		say("Server", text, "system")

# Готовое сообщение — клиентам и себе.
#
# Именно broadcast() + _accept, а НЕ broadcast_all(): последний эмитит
# message_received локально, хост принял бы своё же сообщение за клиентское
# (MSG_CHAT) и отправил его в релей снова — бесконечная рекурсия.
func _publish(payload: Dictionary) -> void:
	NetworkManager.broadcast(NetProtocolScript.MSG_CHAT, payload)
	_accept(payload)

# Хост: новый игрок поздоровался (вызывает GameRoot после hello).
func notify_join(peer_id: int, nick: String) -> void:
	if not NetworkManager.is_host:
		return
	say_all(nick + " joined the game.")
	push_roster()

# Хост: игрок вышел (вызывается ДО того, как GameRoot забудет его ник).
func notify_leave(peer_id: int) -> void:
	if not NetworkManager.is_host:
		return
	var nick := nick_for(peer_id)
	say_all(nick + " left the game.")
	push_roster()

# ---------------------------------------------------------------- отправка

# Текст из поля ввода: обычное сообщение или команда /w, /help, /clear.
func send(raw: String) -> void:
	var text := clean_text(raw)
	if text.is_empty():
		return
	if text.begins_with("/"):
		_run_command(text)
		return
	# Мьют с сайта: сервер всё равно отклонит запись, но игрок должен
	# увидеть причину сразу, а не думать, что чат сломан.
	var session = get_node_or_null("/root/ClientSession")
	if session != null and session.muted:
		say("Chat", "You are muted and cannot send messages.", "system")
		return
	if not _allow_send(_send_times):
		_warn_slow_down()
		return
	_dispatch(text, "")

# Предупреждение о спаме — не чаще раза в 2 секунды, иначе сам спам им же
# и становится.
var _warn_time := -100.0

func _warn_slow_down() -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if now - _warn_time < 2.0:
		return
	_warn_time = now
	say("Chat", "Slow down — too many messages. Wait a second.", "system")

# Скользящее окно: сколько сообщений и с каким минимальным интервалом.
func _allow_send(times: Array) -> bool:
	var now := Time.get_ticks_msec() / 1000.0
	# выбрасываем всё, что старше окна
	while not times.is_empty() and now - float(times[0]) > SPAM_WINDOW:
		times.pop_front()
	if times.size() >= SPAM_MAX:
		return false
	if not times.is_empty() and now - float(times[times.size() - 1]) < SPAM_MIN_GAP:
		return false
	times.append(now)
	return true

func _run_command(text: String) -> void:
	var cmd := text.get_slice(" ", 0).to_lower()
	match cmd:
		"/help":
			say("Chat", "Commands: /w <nick> <message> — private message; " +
					"/clear — clear the log. Enter — open chat, Esc — close.", "system")
		"/clear":
			clear_requested.emit()
		"/w", "/msg", "/tell":
			var rest := text.substr(cmd.length()).strip_edges()
			var space := rest.find(" ")
			if space <= 0:
				say("Chat", "Usage: /w <nick> <message>", "system")
				return
			var target := rest.substr(0, space).strip_edges()
			var body := rest.substr(space + 1).strip_edges()
			if target.is_empty() or body.is_empty():
				say("Chat", "Usage: /w <nick> <message>", "system")
				return
			_dispatch(body, target)
		_:
			say("Chat", "Unknown command " + cmd + ". Type /help.", "system")

func _dispatch(text: String, to: String) -> void:
	# Собственный исходящий текст пишем в журнал модерации. Хост не логирует
	# чужие сообщения: каждый клиент отвечает за свои.
	var session = get_node_or_null("/root/ClientSession")
	if session != null and session.has_method("log_chat"):
		session.log_chat(text, "private" if not to.is_empty() else "public", to)
	var payload := {"text": text, "to": to}
	# В офлайн-мире сети нет: сообщение обрабатываем локально, как хост.
	# Иначе оно уходило бы в rpc без адресата и молча пропадало.
	if NetworkManager.is_host or not NetworkManager.is_networked():
		_host_relay(NetworkManager.my_id, payload)
	else:
		NetworkManager.send_to(1, NetProtocolScript.MSG_CHAT, payload)

# ---------------------------------------------------------------- приём

func _on_message(sender: int, msg: String, data: Dictionary) -> void:
	match msg:
		NetProtocolScript.MSG_CHAT:
			if NetworkManager.is_host or not NetworkManager.is_networked():
				_host_relay(sender, data)
			else:
				_accept(data)
		NetProtocolScript.MSG_ROSTER:
			if not NetworkManager.is_host:
				_apply_roster(data)

# Хост: проверить и разослать сообщение клиента (или своё).
func _host_relay(sender: int, data: Dictionary) -> void:
	var text := clean_text(str(data.get("text", "")))
	if text.is_empty():
		return
	text = ChatCensor.sanitize(text)
	var from_nick := nick_for(sender)

	# Антиспам на хосте: свой лимит на каждого пира, чтобы один клиент не
	# залил чат. Себя (хост) проверяет клиентский лимит в send().
	if sender != NetworkManager.my_id:
		if not _peer_times.has(sender):
			_peer_times[sender] = []
		if not _allow_send(_peer_times[sender]):
			_deliver_error(sender, "You are sending messages too fast.")
			return
		var last = _peer_last_text.get(sender)
		var now := Time.get_ticks_msec() / 1000.0
		if last is Dictionary and str(last.get("text", "")) == text \
				and now - float(last.get("at", 0.0)) < SPAM_REPEAT_SEC:
			return                       # тот же текст подряд — молча игнорим
		_peer_last_text[sender] = {"text": text, "at": now}

	var to := str(data.get("to", "")).strip_edges()

	if to.is_empty():
		_publish({"from": from_nick, "text": text, "kind": "public"})
		return

	var target := peer_by_nick(to)
	if target <= 0:
		_deliver_error(sender, "No player named \"" + to + "\" on this server.")
		return

	var payload := {"from": from_nick, "text": text, "kind": "private"}
	if target == NetworkManager.my_id:
		# Получатель — сам хост: rpc_id(свой id) себе не доставляется.
		_accept(payload)
		if sender != NetworkManager.my_id:
			# Клиент ждёт копию своего личного сообщения — иначе он не увидит
			# отправленное и решит, что оно потерялось.
			NetworkManager.send_to(sender, NetProtocolScript.MSG_CHAT, payload)
	elif sender == NetworkManager.my_id:
		# Хост пишет клиенту: отправить адресату и показать себе.
		NetworkManager.send_to(target, NetProtocolScript.MSG_CHAT, payload)
		_accept(payload)
	else:
		# Клиент → клиент через хост: адресату и копию отправителю.
		NetworkManager.send_to(target, NetProtocolScript.MSG_CHAT, payload)
		NetworkManager.send_to(sender, NetProtocolScript.MSG_CHAT, payload)

func _accept(data: Dictionary) -> void:
	var kind := str(data.get("kind", "public"))
	if kind != "public" and kind != "private" and kind != "system":
		kind = "public"
	var from_nick := clean_text(str(data.get("from", "?")))
	var text := clean_text(str(data.get("text", "")))
	if text.is_empty():
		return
	text = ChatCensor.sanitize(text)
	# Дублируем лог в консоль: по нему разбираются жалобы на чат и видно,
	# дошло ли сообщение в конкретном клиенте.
	print("[chat] ", kind, " ", from_nick, ": ", text)
	line_added.emit(from_nick, text, kind)

func _deliver_error(peer_id: int, text: String) -> void:
	if peer_id == NetworkManager.my_id:
		say("Server", text, "system")
	else:
		NetworkManager.send_to(peer_id, NetProtocolScript.MSG_CHAT, {
			"from": "Server", "text": text, "kind": "system",
		})

# ---------------------------------------------------------------- события связи

func _on_connected_to_server() -> void:
	say("Server", "Connected. Loading the host's world…", "system")

func _on_server_disconnected() -> void:
	# Намеренный выход из сети: игрок сам покинул сервер, писать ему
	# «связь с хостом потеряна» не нужно.
	if NetworkManager.intentional_stop:
		return
	say("Server", "Connection to the host was lost.", "system")
	publish_local_roster()

func _on_connection_failed() -> void:
	say("Server", "Could not connect. Check the IP, the port and that the host is running.", "system")

# ---------------------------------------------------------------- состав сервера

func push_roster() -> void:
	if not NetworkManager.is_host:
		return
	var list: Array = [{
		"id": NetworkManager.my_id,
		"nick": NetworkManager.nick,
		"host": true,
		"rtt": 0,
	}]
	for pid in multiplayer.get_peers():
		list.append({
			"id": int(pid),
			"nick": nick_for(int(pid)),
			"host": false,
			"rtt": peer_rtt(int(pid)),
		})
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["id"]) < int(b["id"]))
	var payload := {"players": list, "max": NetProtocolScript.MAX_PLAYERS}
	# Как и чат: broadcast + локальное применение, без broadcast_all — иначе
	# хост получит свой же roster через message_received.
	NetworkManager.broadcast(NetProtocolScript.MSG_ROSTER, payload)
	_apply_roster(payload)

func _apply_roster(data: Dictionary) -> void:
	var items = data.get("players", [])
	if not (items is Array):
		return
	players = items
	max_players = int(data.get("max", NetProtocolScript.MAX_PLAYERS))
	# Состав меняется редко, а рассылается регулярно: печатаем только
	# изменение размера, чтобы не засорять лог.
	if players.size() != _last_roster_size:
		_last_roster_size = players.size()
		print("[roster] players online: ", _last_roster_size)
	roster_changed.emit(players, max_players)

# RTT в миллисекундах по данным ENet; -1 — измерить пока нельзя.
func peer_rtt(peer_id: int) -> int:
	var peer = multiplayer.multiplayer_peer
	if peer is ENetMultiplayerPeer:
		var packet_peer := (peer as ENetMultiplayerPeer).get_peer(peer_id)
		if packet_peer != null:
			var ms := packet_peer.get_statistic(ENetPacketPeer.PEER_LAST_ROUND_TRIP_TIME)
			return int(round(ms))
	return -1

# ---------------------------------------------------------------- ник и поиск

func nick_for(peer_id: int) -> String:
	if root != null:
		var map = root.get("net_players")
		if map is Dictionary and map.has(peer_id):
			var info = map[peer_id]
			if info is Dictionary:
				var nick := str(info.get("nick", "")).strip_edges()
				if not nick.is_empty():
					return nick
	if peer_id == NetworkManager.my_id:
		return NetworkManager.nick
	return "Player " + str(peer_id)

func peer_by_nick(nick: String) -> int:
	var wanted := nick.strip_edges().to_lower()
	if wanted.is_empty():
		return 0
	if NetworkManager.nick.to_lower() == wanted:
		return NetworkManager.my_id
	for pid in multiplayer.get_peers():
		if nick_for(int(pid)).to_lower() == wanted:
			return int(pid)
	return 0

# ---------------------------------------------------------------- очистка текста

# Убирает переводы строк, табуляцию и управляющие символы и обрезает длину.
# Вызывается и на отправителе, и на хосте: доверять клиенту нельзя.
static func clean_text(raw: String) -> String:
	var out := ""
	var count := 0
	for i in raw.length():
		var code := raw.unicode_at(i)
		# Табуляция и переводы строк становятся пробелом, прочие управляющие
		# символы выбрасываются: в HUD они ломают вёрстку, а в протоколе
		# дают повод для инъекций в лог.
		if code == 9 or code == 10 or code == 13:
			out += " "
			continue
		if code < 32 or code == 127:
			continue
		out += raw[i]
		count += 1
		if count >= NetProtocolScript.CHAT_TEXT_MAX:
			break
	return out.strip_edges()
