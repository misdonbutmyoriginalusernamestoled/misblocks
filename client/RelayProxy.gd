extends Node

# ==================== RelayProxy.gd ====================
# Локальный UDP-посредник для игры через NAT.
#
# Хост запускает обычный ENet-сервер на local_port. Этот узел держит один
# UDP-сокет до relay-сервера на VPS и по одному локальному сокету на каждого
# гостя. Пакеты гостей выглядят для ENet как подключения с 127.0.0.1, а
# ответы ENet уходят обратно через relay. Проброс порта на роутере не нужен.
#
# Формат пакета guest -> host: [guest_id: 2 байта BE][ENet payload].

const REGISTER_PREFIX := "MBREL "
const REGISTER_INTERVAL := 2.0
const GUEST_TIMEOUT := 60.0

var _relay_host := ""
var _relay_port := 0
var _token := ""
var _local_port := 0
var _relay: PacketPeerUDP = null
var _guests: Dictionary = {}
var _register_timer := 0.0
var _active := false

func start(relay_host: String, relay_port: int, token: String, local_port: int) -> bool:
	stop()
	if relay_host.is_empty() or relay_port <= 0 or relay_port > 65535 \
			or token.is_empty() or local_port <= 0:
		return false
	_relay_host = relay_host
	_relay_port = relay_port
	_token = token
	_local_port = local_port
	_relay = PacketPeerUDP.new()
	if _relay.bind(0, "0.0.0.0") != OK:
		_relay = null
		return false
	_active = true
	_register_timer = 0.0
	_send_register()
	set_process(true)
	print("🌐 Relay proxy: ", _relay_host, ":", _relay_port, " -> local ", _local_port)
	return true

func stop() -> void:
	_active = false
	set_process(false)
	for key in _guests.keys():
		var guest = _guests[key]
		if guest != null and guest.get("socket") != null:
			guest["socket"].close()
	_guests.clear()
	if _relay != null:
		_relay.close()
		_relay = null

func is_active() -> bool:
	return _active

func _send_register() -> void:
	if _relay == null:
		return
	var packet := (REGISTER_PREFIX + _token).to_utf8_buffer()
	_relay.set_dest_address(_relay_host, _relay_port)
	_relay.put_packet(packet)

func _process(delta: float) -> void:
	if not _active or _relay == null:
		return
	_register_timer += delta
	if _register_timer >= REGISTER_INTERVAL:
		_register_timer = 0.0
		_send_register()

	# Пакеты от relay: либо подтверждение регистрации, либо [id][payload].
	while _relay.get_available_packet_count() > 0:
		var data := _relay.get_packet()
		if data.size() < 2:
			continue
		if data.size() >= 8 and data.slice(0, 8).get_string_from_utf8() == "MBREL OK":
			continue
		var guest_id := (int(data[0]) << 8) | int(data[1])
		var payload := data.slice(2)
		var guest = _guest(guest_id)
		if guest == null:
			continue
		guest["last_seen"] = Time.get_ticks_msec() / 1000.0
		guest["socket"].set_dest_address("127.0.0.1", _local_port)
		guest["socket"].put_packet(payload)

	# Ответы ENet-сервера каждому гостю — обратно на relay.
	var now := Time.get_ticks_msec() / 1000.0
	for key in _guests.keys():
		var guest = _guests[key]
		if guest == null:
			continue
		var socket: PacketPeerUDP = guest["socket"]
		while socket.get_available_packet_count() > 0:
			var packet := socket.get_packet()
			_relay.set_dest_address(_relay_host, _relay_port)
			_relay.put_packet(packet)
		if now - float(guest["last_seen"]) > GUEST_TIMEOUT:
			socket.close()
			_guests.erase(key)

func _guest(guest_id: int):
	if _guests.has(guest_id):
		return _guests[guest_id]
	var socket := PacketPeerUDP.new()
	if socket.bind(0, "127.0.0.1") != OK:
		socket.close()
		return null
	var guest := {"socket": socket, "last_seen": Time.get_ticks_msec() / 1000.0}
	_guests[guest_id] = guest
	return guest
