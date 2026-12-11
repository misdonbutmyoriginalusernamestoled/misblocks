extends Node
# ВНИМАНИЕ: без class_name - имя NetworkManager уже занято autoload-синглтоном.

# ==================== NetworkManager.gd ====================
# Обёртка над ENetMultiplayerPeer (host/join по LAN).
# События подключения приходят из SceneTree MultiplayerAPI; сами данные
# передаются как JSON-строки через два RPC-метода (reliable/state),
# которые диспетчеризуются в единый сигнал message_received.
#
# Использование:
#   NetworkManager.host(4242)              # стать хостом
#   NetworkManager.join("192.168.1.5", 4242)
#   NetworkManager.broadcast("msg", {...})
#   NetworkManager.send_to(peer_id, "msg", {...})

const NetProtocol = preload("res://NetProtocol.gd")

signal connected_to_server
signal connection_failed
signal server_disconnected
signal peer_connected(peer_id: int)
signal peer_disconnected(peer_id: int)
# sender_id - от кого пришло (на клиенте это хост=1), msg - имя сообщения
signal message_received(sender_id: int, msg: String, data: Dictionary)

var is_host := false
var my_id := 0
# True if the peer that is stopping had other players connected. ClientSession
# uses it to keep the site session/relay alive for host migration.
var had_peers := false
# true, пока сеть останавливается по нашей инициативе (Leave Server,
# Disconnect, Quit). В этом случае «сервер отключился» — не новость:
# игрок сам вышел, и показывать «Host left» не нужно.
var intentional_stop := false
var nick := "Player"

# ---------------------------------------------------------------- host/join

func host(port: int = NetProtocol.DEFAULT_PORT, max_players: int = NetProtocol.MAX_PLAYERS) -> Error:
	intentional_stop = false
	had_peers = false
	_teardown()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, max_players)
	if err != OK:
		peer = null
		return err
	multiplayer.multiplayer_peer = peer
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	is_host = true
	my_id = 1
	print("🖥️ Host started on port ", port, " (max ", max_players, " players)")
	return OK

func join(ip: String, port: int = NetProtocol.DEFAULT_PORT) -> Error:
	intentional_stop = false
	had_peers = false
	_teardown()
	var host := ip.strip_edges()
	# ENet не понимает адрес в квадратных скобках IPv6 и IPv6-mapped вид.
	if host.begins_with("[") and host.ends_with("]"):
		host = host.substr(1, host.length() - 2)
	if host.to_lower().begins_with("::ffff:"):
		host = host.substr(7)
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(host, port)
	if err != OK:
		peer = null
		return err
	multiplayer.multiplayer_peer = peer
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	is_host = false
	my_id = 0
	print("🔌 Connecting to ", host, ":", port)
	return OK

func stop():
	intentional_stop = true
	if is_networked():
		had_peers = multiplayer.get_peers().size() > 0
	_teardown()

func _teardown():
	_disconnect_all()
	if multiplayer.multiplayer_peer:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	is_host = false
	my_id = 0

func _disconnect_all():
	if multiplayer.peer_connected.is_connected(_on_peer_connected):
		multiplayer.peer_connected.disconnect(_on_peer_connected)
	if multiplayer.peer_disconnected.is_connected(_on_peer_disconnected):
		multiplayer.peer_disconnected.disconnect(_on_peer_disconnected)
	if multiplayer.connected_to_server.is_connected(_on_connected_to_server):
		multiplayer.connected_to_server.disconnect(_on_connected_to_server)
	if multiplayer.connection_failed.is_connected(_on_connection_failed):
		multiplayer.connection_failed.disconnect(_on_connection_failed)
	if multiplayer.server_disconnected.is_connected(_on_server_disconnected):
		multiplayer.server_disconnected.disconnect(_on_server_disconnected)

# ---------------------------------------------------------------- отправка

# Отправить конкретному пиру (на хосте target=1 - сам хост).
func send_to(target_id: int, msg: String, payload: Dictionary = {}, state: bool = false):
	if not is_networked():
		return
	var json := NetProtocol.pack(msg, payload)
	if state:
		rpc_id(target_id, "_net_handle_state", json)
	else:
		rpc_id(target_id, "_net_handle_reliable", json)

# Есть ли вообще сетевое соединение (хост или клиент). В офлайн-мире его нет,
# и тогда чат работает «сам с собой»: иначе сообщения уходили бы в rpc без
# адресата и молча пропадали.
#
# Важно: Godot всегда подставляет OfflineMultiplayerPeer, поэтому
# has_multiplayer_peer() истинно даже без сети — проверяем тип пира.
func is_networked() -> bool:
	if multiplayer == null:
		return false
	var peer := multiplayer.multiplayer_peer
	return peer != null and not (peer is OfflineMultiplayerPeer)

# Разослать всем пирам, КРОМЕ себя (хост не получает собственные broadcast'ы).
func broadcast(msg: String, payload: Dictionary = {}, state: bool = false):
	if not is_networked():
		return                       # офлайн: получателей нет, ошибок не печатаем
	var json := NetProtocol.pack(msg, payload)
	if state:
		rpc("_net_handle_state", json)
	else:
		rpc("_net_handle_reliable", json)

# Разослать всем И обработать локально теми же подписчиками message_received.
#
# Нужно чату и списку игроков: хост обязан видеть ровно то же, что рассылает
# клиентам, но rpc() себя не вызывает. Локальная доставка идёт через тот же
# сигнал (sender = свой id), поэтому обработчик не ветвится на «а как же хост».
func broadcast_all(msg: String, payload: Dictionary = {}, state: bool = false):
	broadcast(msg, payload, state)
	message_received.emit(my_id, msg, payload.duplicate(true))

# ---------------------------------------------------------------- приём

@rpc("any_peer", "call_remote", "reliable", 0)
func _net_handle_reliable(json_str: String):
	_dispatch(json_str)

@rpc("any_peer", "call_remote", "unreliable", 1)
func _net_handle_state(json_str: String):
	_dispatch(json_str)

func _dispatch(json_str: String):
	var sender := multiplayer.get_remote_sender_id()
	var data := NetProtocol.unpack(json_str)
	message_received.emit(sender, str(data.get("t", "")), data)

# ---------------------------------------------------------------- события

func _on_peer_connected(id: int):
	print("🔗 Peer connected: ", id)
	peer_connected.emit(id)

func _on_peer_disconnected(id: int):
	print("🔌 Peer disconnected: ", id)
	peer_disconnected.emit(id)

func _on_connected_to_server():
	my_id = multiplayer.get_unique_id()
	print("✅ Connected to server (my id: ", my_id, ")")
	connected_to_server.emit()

func _on_connection_failed():
	print("❌ Connection failed")
	_teardown()
	connection_failed.emit()

func _on_server_disconnected():
	print("🛑 Server disconnected")
	_teardown()
	server_disconnected.emit()
