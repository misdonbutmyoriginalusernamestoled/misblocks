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
var nick := "Player"

# ---------------------------------------------------------------- host/join

func host(port: int = NetProtocol.DEFAULT_PORT, max_players: int = NetProtocol.MAX_PLAYERS) -> Error:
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
	_teardown()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(ip, port)
	if err != OK:
		peer = null
		return err
	multiplayer.multiplayer_peer = peer
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	is_host = false
	my_id = 0
	print("🔌 Connecting to ", ip, ":", port)
	return OK

func stop():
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
	var json := NetProtocol.pack(msg, payload)
	if state:
		rpc_id(target_id, "_net_handle_state", json)
	else:
		rpc_id(target_id, "_net_handle_reliable", json)

# Разослать всем пирам, КРОМЕ себя (хост не получает собственные broadcast'ы).
func broadcast(msg: String, payload: Dictionary = {}, state: bool = false):
	var json := NetProtocol.pack(msg, payload)
	if state:
		rpc("_net_handle_state", json)
	else:
		rpc("_net_handle_reliable", json)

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
