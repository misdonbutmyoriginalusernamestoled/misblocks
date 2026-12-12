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
const MSG_WORLD_SNAPSHOT := "world_snapshot"      # хост -> все: {blocks, scripts, entities}
const MSG_WORLD_CHUNK := "world_chunk"            # хост -> клиент: кусок снапшота
# Версия сетевого протокола. Клиент присылает её в hello; хост по ней
# понимает, можно ли отправлять мир кусками (protocol >= 2).
const NET_PROTOCOL_VERSION := 2
const MSG_PLAYER_JOIN := "player_join"            # хост -> все: {id, nickname, x, y, z}
const MSG_PLAYER_LEAVE := "player_leave"          # хост -> все: {id}
const MSG_PLAYER_STATE := "player_state"          # клиент -> хост: {x, y, z, rot_y, on_ground}
const MSG_PLAYER_STATE_BCAST := "player_state_bcast"  # хост -> все: {id, x, y, z, rot_y}
const MSG_BLOCK_STATE := "block_state"            # хост -> все: движущиеся блоки/поезда
const MSG_ENTITY_STATE := "entity_state"          # хост -> все: свет/значения, изменённые скриптом
const MSG_BLOCK_PROPS := "block_props"            # хост -> все: прозрачность/коллизия/цвет блоков
const MSG_SCRIPT_EVENT := "script_event"          # клиент -> хост: клик по ClickDetector
const MSG_SOUND := "sound_event"                  # play/stop звука на всех клиентах
const MSG_WORLD_RELOAD := "world_reload"          # хост -> все: {blocks, scripts, entities, keep_players}
const MSG_KICK := "kick"                          # хост -> клиент: {reason}

# Чат и состав сервера (игровой клиент).
# Игрок -> хост: {text, to}. to пустое — общее сообщение, иначе ник адресата.
# Хост -> получателям: {from, text, kind}, kind = "public" | "private" | "system".
# Текст никогда не пересылается как есть: хост обрезает длину и убирает
# переводы строк, ник берётся из его собственной карты пиров.
const MSG_CHAT := "chat"                          # чат: клиент -> хост / хост -> все
const MSG_ROSTER := "roster"                      # хост -> все: {players: [...], max}

# Ограничения чата. Длина считается в символах, не в байтах.
const CHAT_TEXT_MAX := 240
const CHAT_NICK_MAX := 20
# Сколько последних сообщений держит окно чата клиента.
const CHAT_HISTORY_MAX := 120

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