extends Node

# ==================== DiscordPresence.gd ====================
# Мост между игрой и Discord Rich Presence.
#
# Автозагрузка: соединение с Discord должно жить дольше одной сцены,
# иначе при переходе Client.tscn -> Game.tscn статус пропадал бы и
# появлялся заново. Сам Rich Presence — чистый GDScript-аддон
# (addons/discord_rich_presence), без нативных библиотек и Game SDK.
#
# Запускается из стартового экрана клиента (start) и из MisBlocks Studio
# (start_studio). В самом Godot-редакторе, плейтесте и headless вызовы
# ничего не делают, поэтому обычная разработка не зависит от Discord.
#
# Если Discord закрыт, аддон сам молча ждёт и переподключается: ошибок
# игрок не видит.

const SettingsScript = preload("res://Settings.gd")
const PresenceScript = preload("res://addons/discord_rich_presence/discord_rich_presence.gd")

# Application ID приложения MisBlocks в Discord Developer Portal.
# Это не секрет: ID виден в профиле каждому, кто смотрит активность.
const APP_ID := "1568662011150340156"
# ID для MisBlocks Studio. Пока это то же приложение: карточка студии
# отличается текстом, а имя приложения в Discord задаётся в портале.
# Если захочется отдельное имя «MisBlocks Studio», создайте второе
# приложение и подставьте его ID сюда.
const STUDIO_APP_ID := APP_ID

# Ключ арта из Rich Presence -> Art Assets. Пока картинка не загружена
# в Developer Portal, ключ должен оставаться пустым: Discord отклоняет
# активность со ссылкой на несуществующий ассет.
const LARGE_IMAGE := ""
const LARGE_TEXT := "MisBlocks"

# Предел Discord на поля details и state.
const MAX_TEXT := 128

var _presence = null
# Последнее желаемое состояние. Храним отдельно от отправленного, чтобы
# после включения переключателя в настройках сразу восстановить статус.
var _desired: Dictionary = {}
var _desired_key := ""
var _sent_key := ""
# Время начала текущей игровой сессии (unix). Стабильно, пока игрок в
# мире: Discord показывает по нему «N минут».
var _playing_since := 0
# Какое приложение представляет этот процесс: клиент или студия. Нужно,
# чтобы переключатель настройки после выключения поднимал то же самое.
var _app_id := APP_ID
var _is_studio := false
var _started_at := 0
# true, когда статус студии запрещён (запуск из Godot, а не из сборки).
var _blocked := false


func _ready() -> void:
	# Автозагрузка не должна ничего делать сама по себе — только по start().
	set_process(false)


func is_available() -> bool:
	return _app_id != "" and DisplayServer.get_name() != "headless"


# Запустить соединение для игрового клиента. Вызывается из client/Client.gd.
func start() -> void:
	_start_app(APP_ID, false)


# Запустить соединение для MisBlocks Studio (редактора). Вызывается из
# EditorUIBuilder. В самом Godot-редакторе и в плейтесте ничего не делает:
# разрабатывать проект можно и без запущенного Discord.
func start_studio() -> void:
	_app_id = STUDIO_APP_ID
	_is_studio = true
	_blocked = OS.has_feature("editor") or OS.has_feature("client")
	if _blocked:
		return
	_start_app(STUDIO_APP_ID, true)


func _start_app(app_id: String, studio: bool) -> void:
	_app_id = app_id
	_is_studio = studio
	if not is_available():
		return
	if not SettingsScript.get_discord_presence():
		return
	if _presence != null:
		return
	_started_at = int(Time.get_unix_time_from_system())
	_presence = PresenceScript.new()
	_presence.name = "DiscordRichPresence"
	_presence.app_id = app_id
	if _presence.has_signal("presence_connected"):
		_presence.presence_connected.connect(_on_connected)
	add_child(_presence)
	# После (пере)запуска отправляем актуальное состояние, если оно есть.
	_sent_key = ""
	_push()
	print("🎮 Discord Rich Presence: connecting (app ", app_id, ")")


func _on_connected(user: Dictionary) -> void:
	print("🎮 Discord Rich Presence: connected as ",
			str(user.get("username", "?")))


# Применить настройку «Show activity in Discord» без перезапуска игры.
func apply_settings() -> void:
	if _blocked:
		return
	if not SettingsScript.get_discord_presence():
		if _presence != null:
			_presence.clear_activity()
		_sent_key = ""
		return
	if _presence == null:
		_start_app(_app_id, _is_studio)
	_sent_key = ""
	_push()


func set_menu() -> void:
	_playing_since = 0
	var activity := {
		"details": _clip("In the main menu"),
		"state": _clip("Waiting for a game"),
	}
	_desired = activity
	_desired_key = "menu"
	_push()


# Состояние MisBlocks Studio. project_name пустой, когда ничего не открыто.
func set_studio(project_name: String = "") -> void:
	var since := _started_at
	if since == 0:
		since = int(Time.get_unix_time_from_system())
	var clean := project_name.strip_edges()
	var activity := {
		"details": _clip("In MisBlocks Studio"),
		"state": _clip("No project open" if clean.is_empty() else clean),
		"timestamps": {"start": since},
	}
	_desired = activity
	_desired_key = "studio|" + clean
	_push()


# title — название мира/игры (может быть пустым).
# mode — "offline" | "host" | "join" (или пусто).
# players — число игроков в сессии; -1, если неизвестно.
func set_playing(title: String = "", mode: String = "", players: int = -1) -> void:
	if _playing_since == 0:
		_playing_since = int(Time.get_unix_time_from_system())
	var details := "Playing MisBlocks"
	var clean_title := title.strip_edges()
	if not clean_title.is_empty():
		details = "Playing " + clean_title
	var state_text := "Singleplayer"
	match mode:
		"host":
			state_text = "Hosting"
		"join", "online":
			state_text = "Online"
		_:
			state_text = "Singleplayer"
	if players >= 0 and mode != "offline" and not mode.is_empty():
		state_text += " • " + str(players) + (" player" if players == 1 else " players")
	var activity := {
		"details": _clip(details),
		"state": _clip(state_text),
		"timestamps": {"start": _playing_since},
	}
	_desired = activity
	_desired_key = "playing|%s|%s|%d" % [details, state_text, players]
	_push()


# Убрать карточку из профиля, не закрывая соединение (например, при
# отключении от сети, когда игрок ещё в мире).
func clear() -> void:
	_desired = {}
	_desired_key = ""
	_sent_key = ""
	_playing_since = 0
	if _presence != null:
		_presence.clear_activity()


# Полное завершение: соединение больше не нужно.
func shutdown() -> void:
	_desired = {}
	_desired_key = ""
	_sent_key = ""
	_playing_since = 0
	if _presence != null and is_instance_valid(_presence):
		_presence.clear_activity()
		_presence.queue_free()
	_presence = null


func _push() -> void:
	if _presence == null or _desired.is_empty():
		return
	# Не дёргаем Discord одинаковыми пакетами: обновление раз в кадр при
	# опросе состава игроков иначе выглядело бы как спам.
	if _desired_key == _sent_key:
		return
	_sent_key = _desired_key
	var activity := _desired.duplicate(true)
	if LARGE_IMAGE != "":
		activity["assets"] = {
			"large_image": LARGE_IMAGE,
			"large_text": LARGE_TEXT,
		}
	_presence.set_activity(activity)


func _clip(text: String) -> String:
	if text.length() <= MAX_TEXT:
		return text
	return text.substr(0, MAX_TEXT - 1) + "…"
