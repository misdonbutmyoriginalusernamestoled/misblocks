extends Object
class_name NetProtocol

# ==================== NetProtocol.gd ====================
# Константы сетевого протокола Mis Blocks (альфа, LAN).
# Сообщения передаются как JSON-строки вида {"t": "msg_name", ...payload}.
# Два канала ENet: 0 — надёжный (служебное), 1 — ненадёжный (состояния игроков).

# Каналы
const CH_RELIABLE := 0
const CH_STATE := 1

# Сеть
const DEFAULT_PORT := 4242
const MAX_PLAYERS := 16

# Сообщения
const MSG_HELLO := "hello"                        # клиент -> хост: {nick}
const MSG_WELCOME := "welcome"                    # хост -> клиент: {id, nickname}
const MSG_WORLD_SNAPSHOT := "world_snapshot"      # хост -> все: {blocks: [...]}
const MSG_PLAYER_JOIN := "player_join"            # хост -> все: {id, nickname, x, y, z}
const MSG_PLAYER_LEAVE := "player_leave"          # хост -> все: {id}
const MSG_PLAYER_STATE := "player_state"          # клиент -> хост: {x, y, z, rot_y, on_ground}
const MSG_PLAYER_STATE_BCAST := "player_state_bcast"  # хост -> все: {id, x, y, z, rot_y}
const MSG_WORLD_RELOAD := "world_reload"          # хост -> все: {blocks: [...], keep_players: bool}
const MSG_KICK := "kick"                          # хост -> клиент: {reason}

# Упаковка: добавляет ключ "t" с именем сообщения и сериализует в JSON.
static func pack(msg: String, payload: Dictionary = {}) -> String:
	var data := payload.duplicate(true)
	data["t"] = msg
	return JSON.stringify(data)

# Распаковка: JSON-строка -> словарь. Пустой словарь при ошибке.
static func unpack(text: String) -> Dictionary:
	if text.is_empty():
		return {}
	var parsed = JSON.parse_string(text)
	if typeof(parsed) == TYPE_DICTIONARY:
		return parsed
	return {}