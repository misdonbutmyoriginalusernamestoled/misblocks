extends Control

# ==================== TeamCreate.gd ====================
# Team Create: совместное редактирование мира.
#
# Работает по той же схеме, что и мультиплеер: владелец проекта поднимает
# ENet-сервер и регистрирует приватную сессию на сайте, участники вводят
# код и подключаются. Сессия не попадает в публичный список живых игр.
#
# Права задаёт владелец: Edit — можно менять мир, View — только смотреть.
# Гости не могут публиковать игру или менять её настройки: это делает
# только владелец через Studio, а сервер дополнительно проверяет список
# приглашённых при выдаче адреса хоста.
#
# Синхронизация: при подключении гость получает снимок мира частями.
# Дальше обе стороны раз в ~0.75 с сравнивают хеши блоков и отправляют
# только изменённые/удалённые блоки. Сущности, скрипты, небо и время суток
# уходят целиком, но только когда действительно изменились.

const Stylesheet = preload("res://Stylesheet.gd")
const RelayProxyScript = preload("res://client/RelayProxy.gd")
const NetProtocol = preload("res://NetProtocol.gd")

const WINDOW_SIZE := Vector2i(600, 660)
const SNAPSHOT_CHUNK := 48000
const SYNC_INTERVAL := 0.75
const PRESENCE_INTERVAL := 0.12
const HEARTBEAT_INTERVAL := 5.0
const PORT_MIN := 47100
const PORT_MAX := 47160

var builder: Control = null
var api: Node = null

var window: Window = null
var _status: Label = null

# --- host controls ---
var _host_box: VBoxContainer = null
var _rights_box: VBoxContainer = null
var _rights: Dictionary = {}
var _nick_edit: LineEdit = null
var _role_option: OptionButton = null
var _host_button: Button = null
var _stop_button: Button = null
var _code_row: HBoxContainer = null
var _code_label: Label = null
var _contacts: Dictionary = {"friends": [], "clanMembers": []}
var _friends_button: Button = null
var _clan_button: Button = null
var _contacts_menu: PopupMenu = null
var _contact_menu_kind := "friends"

# --- join controls ---
var _join_box: VBoxContainer = null
var _code_edit: LineEdit = null
var _join_button: Button = null
var _leave_button: Button = null

var _players_label: Label = null

# --- session state ---
var _role := ""                 # "" | "host" | "guest"
var _my_role := ""              # owner | edit | view
var _session_code := ""
var _game_id := ""
var _local_port := 0
var _relay: Node = null
var _relay_host := ""
var _relay_port := 0
var _relay_token := ""
var _join_candidates: Array = []
var _join_candidate_index := 0
var _peer_roles: Dictionary = {}   # peer_id -> {nick, role}
var _players: Dictionary = {}      # peer_id -> {nick, role, pos, dir}
var _avatars: Dictionary = {}      # nick -> Node3D

# --- sync state ---
var _last_blocks: Dictionary = {}
var _last_blocks_rev := -1
var _last_entities_rev := -1
var _last_scripts_rev := -1
var _last_entities_hash := 0
var _last_scripts_hash := 0
var _last_sky_hash := 0
var _last_light_hash := 0
var _has_baseline := false
var _sync_timer := 0.0
var _presence_timer := 0.0
var _heartbeat: Timer = null
var _snap_parts: Array = []
var _snap_total := 0
var _ready_done := false

func init(editor: Control) -> void:
	builder = editor
	_ensure_api()

func _ready() -> void:
	_ensure_api()
	set_process(false)

func _ensure_api() -> void:
	if api != null and is_instance_valid(api):
		return
	api = _find_api()
	if api == null:
		return
	if not api.team_contacts_loaded.is_connected(_on_contacts):
		api.team_contacts_loaded.connect(_on_contacts)
		api.team_contacts_failed.connect(_on_contacts_failed)
		api.team_session_created.connect(_on_session_created)
		api.team_session_resolved.connect(_on_session_resolved)
		api.team_session_failed.connect(_on_session_failed)
	if not api.team_heartbeat_ok.is_connected(_on_heartbeat_ok):
		api.team_heartbeat_ok.connect(_on_heartbeat_ok)

func _find_api() -> Node:
	if builder == null:
		return null
	if builder.get("studio_ui") != null and is_instance_valid(builder.studio_ui):
		return builder.studio_ui.api
	return null

func open() -> void:
	_ensure_api()
	_ensure_window()
	if api != null and api.is_logged_in() and _contacts_empty():
		api.fetch_team_contacts()
	window.popup_centered(WINDOW_SIZE)
	_refresh_ui()

# Вход из вкладки Studio ▸ Team Create Games: подставляем код и сразу
# подключаемся, чтобы гость не вводил его второй раз.
func join_by_code(code: String) -> void:
	_ensure_api()
	_ensure_window()
	var clean := code.strip_edges().to_upper()
	if _code_edit != null:
		_code_edit.text = clean
	window.popup_centered(WINDOW_SIZE)
	_refresh_ui()
	if _role != "":
		_set_status("Leave the current session before joining another one.", true)
		return
	_join_session()

# Ярлык «Host Current Project» в Studio: открывает то же окно с подсказкой,
# но не создаёт сессию без списка доступа.
func open_host_for_current_project() -> void:
	_ensure_api()
	_ensure_window()
	window.popup_centered(WINDOW_SIZE)
	_refresh_ui()
	if _role != "":
		_set_status("A Team Create session is already running.", true)
		return
	_set_status("Add players to the access list, then press Start Hosting.")

# ------------------------------------------------------------- интерфейс ---

func _ensure_window() -> void:
	if window != null:
		return
	window = Window.new()
	window.title = "Team Create"
	window.size = WINDOW_SIZE
	window.min_size = Vector2i(520, 560)
	window.visible = false
	window.close_requested.connect(_on_window_close)
	add_child(window)

	var root := PanelContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	window.add_child(root)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 14)
	root.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	margin.add_child(column)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	var title := _make_label("Team Create", 18, Color(0.96, 0.96, 0.96))
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var close_btn := _make_button("Close", false)
	close_btn.pressed.connect(_on_window_close)
	head.add_child(close_btn)
	column.add_child(head)

	var hint := _make_label("Invite friends and clan members to edit this world together. "
			+ "Only the owner can publish the game or change its site settings.",
			10, Color(0.68, 0.68, 0.68))
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(hint)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 10)
	scroll.add_child(body)

	# ---- host ----
	body.add_child(_section_label("Host a session"))
	_host_box = VBoxContainer.new()
	_host_box.add_theme_constant_override("separation", 6)
	body.add_child(_host_box)

	_host_box.add_child(_make_label("People with access", 11, Color(0.8, 0.8, 0.8)))
	_rights_box = VBoxContainer.new()
	_rights_box.add_theme_constant_override("separation", 4)
	_host_box.add_child(_rights_box)

	var add_row := HBoxContainer.new()
	add_row.add_theme_constant_override("separation", 6)
	_nick_edit = LineEdit.new()
	_nick_edit.placeholder_text = "Player nickname"
	_nick_edit.custom_minimum_size = Vector2(0, 28)
	_nick_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_nick_edit.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	_nick_edit.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	_nick_edit.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	_nick_edit.text_submitted.connect(func(_text): _add_typed_nick())
	add_row.add_child(_nick_edit)
	_role_option = OptionButton.new()
	_role_option.add_item("Edit")
	_role_option.add_item("View")
	_role_option.custom_minimum_size = Vector2(92, 28)
	add_row.add_child(_role_option)
	var add_btn := _make_button("Add", false)
	add_btn.pressed.connect(_add_typed_nick)
	add_row.add_child(add_btn)
	_host_box.add_child(add_row)

	var contact_row := HBoxContainer.new()
	contact_row.add_theme_constant_override("separation", 6)
	_friends_button = _make_button("Add friend…", false)
	_friends_button.pressed.connect(func(): _show_contacts("friends"))
	contact_row.add_child(_friends_button)
	_clan_button = _make_button("Add clan member…", false)
	_clan_button.pressed.connect(func(): _show_contacts("clanMembers"))
	contact_row.add_child(_clan_button)
	_host_box.add_child(contact_row)

	_contacts_menu = PopupMenu.new()
	_contacts_menu.id_pressed.connect(_on_contact_picked)
	add_child(_contacts_menu)

	_host_button = _make_button("Start Hosting", true)
	_host_button.pressed.connect(_start_hosting)
	_host_box.add_child(_host_button)

	_code_row = HBoxContainer.new()
	_code_row.add_theme_constant_override("separation", 8)
	var code_caption := _make_label("Session code:", 11, Color(0.8, 0.8, 0.8))
	_code_row.add_child(code_caption)
	_code_label = _make_label("", 16, Color(0.55, 0.85, 0.60))
	_code_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code_row.add_child(_code_label)
	var copy_btn := _make_button("Copy", false)
	copy_btn.pressed.connect(_copy_code)
	_code_row.add_child(copy_btn)
	_stop_button = _make_button("Stop Hosting", false)
	_stop_button.pressed.connect(_stop_session)
	_code_row.add_child(_stop_button)
	_host_box.add_child(_code_row)

	# ---- join ----
	body.add_child(_section_label("Join a session"))
	_join_box = VBoxContainer.new()
	_join_box.add_theme_constant_override("separation", 6)
	body.add_child(_join_box)
	var join_row := HBoxContainer.new()
	join_row.add_theme_constant_override("separation", 6)
	_code_edit = LineEdit.new()
	_code_edit.placeholder_text = "6-character code"
	_code_edit.max_length = 6
	_code_edit.custom_minimum_size = Vector2(0, 28)
	_code_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code_edit.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	_code_edit.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	_code_edit.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	_code_edit.text_submitted.connect(func(_text): _join_session())
	join_row.add_child(_code_edit)
	_join_button = _make_button("Join", true)
	_join_button.pressed.connect(_join_session)
	join_row.add_child(_join_button)
	_leave_button = _make_button("Leave", false)
	_leave_button.pressed.connect(_stop_session)
	join_row.add_child(_leave_button)
	_join_box.add_child(join_row)

	_players_label = _make_label("", 10, Color(0.72, 0.72, 0.72))
	_players_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_players_label)

	_status = _make_label("", 10, Color(0.9, 0.55, 0.35))
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_status)

	_heartbeat = Timer.new()
	_heartbeat.wait_time = HEARTBEAT_INTERVAL
	_heartbeat.timeout.connect(_on_heartbeat)
	add_child(_heartbeat)

	_refresh_ui()

func _section_label(text: String) -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _section_style())
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 9)
	margin.add_theme_constant_override("margin_right", 9)
	margin.add_theme_constant_override("margin_top", 4)
	margin.add_theme_constant_override("margin_bottom", 4)
	panel.add_child(margin)
	var label := _make_label(text, 12, Color(0.92, 0.92, 0.92))
	margin.add_child(label)
	return panel

func _section_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.11, 0.11, 0.12)
	sb.border_color = Color(0.22, 0.22, 0.24)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(0)
	return sb

func _row_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.09, 0.09, 0.10)
	sb.border_color = Color(0.18, 0.18, 0.20)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(0)
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	return sb

func _make_label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label

func _make_button(text: String, primary: bool) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(0, 28)
	btn.add_theme_stylebox_override("normal", _button_style(primary, false))
	btn.add_theme_stylebox_override("hover", _button_style(primary, true))
	btn.add_theme_stylebox_override("pressed", _button_style(primary, true))
	btn.add_theme_stylebox_override("focus", _button_style(primary, false))
	btn.add_theme_font_size_override("font_size", 11)
	return btn

func _button_style(primary: bool, hover: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	if primary:
		sb.bg_color = Color(0.20, 0.48, 0.26) if not hover else Color(0.25, 0.58, 0.32)
		sb.border_color = Color(0.35, 0.72, 0.42)
	else:
		sb.bg_color = Color(0.13, 0.13, 0.14) if not hover else Color(0.18, 0.18, 0.20)
		sb.border_color = Color(0.28, 0.28, 0.30)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(0)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	return sb

func _set_status(text: String, error := false) -> void:
	if _status == null:
		return
	_status.text = text
	_status.add_theme_color_override("font_color",
			Color(0.9, 0.45, 0.4) if error else Color(0.55, 0.85, 0.60))

func _refresh_ui() -> void:
	var hosting := _role == "host"
	var guest := _role == "guest"
	_host_button.disabled = hosting or guest
	_join_button.disabled = hosting or guest
	_leave_button.visible = guest
	_stop_button.visible = hosting
	_code_row.visible = hosting
	_nick_edit.editable = not guest
	_add_contact_enabled(_friends_button, not guest)
	_add_contact_enabled(_clan_button, not guest)
	_code_label.text = _session_code
	if guest and _my_role != "":
		_players_label.text = "Connected as " + str(api.username if api else "") \
				+ " (" + ("view only" if _my_role == "view" else "can edit") + ")."
	_rebuild_rights()

func _add_contact_enabled(btn: Button, enabled: bool) -> void:
	if btn != null:
		btn.disabled = not enabled

func _rebuild_rights() -> void:
	if _rights_box == null:
		return
	for child in _rights_box.get_children():
		_rights_box.remove_child(child)
		child.queue_free()
	if _rights.is_empty():
		_rights_box.add_child(_make_label("No one invited yet. Add a nickname or pick from friends/clan.",
				10, Color(0.62, 0.62, 0.62)))
		return
	for nick in _rights.keys():
		var row := PanelContainer.new()
		row.add_theme_stylebox_override("panel", _row_style())
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 6)
		row.add_child(line)
		var name_label := _make_label(str(nick), 11, Color(0.9, 0.9, 0.9))
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(name_label)
		var opt := OptionButton.new()
		opt.add_item("Edit")
		opt.add_item("View")
		opt.selected = 1 if str(_rights[nick]) == "view" else 0
		opt.custom_minimum_size = Vector2(88, 26)
		opt.item_selected.connect(_on_row_role_changed.bind(str(nick)))
		line.add_child(opt)
		var remove := _make_button("×", false)
		remove.custom_minimum_size = Vector2(26, 26)
		remove.tooltip_text = "Remove access"
		remove.pressed.connect(_remove_nick.bind(str(nick)))
		line.add_child(remove)
		_rights_box.add_child(row)

func _on_row_role_changed(index: int, nick: String) -> void:
	_rights[nick] = "view" if index == 1 else "edit"
	if _role == "host":
		_push_members_update()
		_notify_role_change(nick)

func _remove_nick(nick: String) -> void:
	_rights.erase(nick)
	_rebuild_rights()
	if _role == "host":
		# Отключаем участника, если он уже подключён.
		for peer_id in _peer_roles.keys():
			var info: Dictionary = _peer_roles[peer_id]
			if str(info.get("nick", "")).to_lower() == nick.to_lower():
				NetworkManager.send_to(int(peer_id), "tc_kick", {"reason": "Your access was removed."})
				_peer_roles.erase(peer_id)
				_players.erase(peer_id)
		_push_members_update()
		_broadcast_players()

func _add_typed_nick() -> void:
	var nick := _nick_edit.text.strip_edges()
	if nick.is_empty():
		_set_status("Enter a nickname first.", true)
		return
	if nick == str(api.username if api else ""):
		_set_status("You already host this session.", true)
		return
	_rights[nick] = "view" if _role_option.selected == 1 else "edit"
	_nick_edit.text = ""
	_rebuild_rights()
	if _role == "host":
		_push_members_update()

func _contacts_empty() -> bool:
	return (_contacts.get("friends", []) as Array).is_empty() \
			and (_contacts.get("clanMembers", []) as Array).is_empty()

func _show_contacts(kind: String) -> void:
	_contact_menu_kind = kind
	_contacts_menu.clear()
	var names: Array = _contacts.get(kind, [])
	if names.is_empty():
		_contacts_menu.add_item("Nothing here yet", 0)
		_contacts_menu.set_item_disabled(0, true)
	else:
		for i in names.size():
			_contacts_menu.add_item(str(names[i]), i)
	_contacts_menu.popup(Rect2i(_mouse_global_pos(), Vector2i(1, 1)))

func _mouse_global_pos() -> Vector2i:
	var pos := get_viewport().get_mouse_position()
	if window != null:
		pos += Vector2(window.position)
	return Vector2i(pos)

func _on_contact_picked(id: int) -> void:
	var names: Array = _contacts.get(_contact_menu_kind, [])
	if id < 0 or id >= names.size():
		return
	_rights[str(names[id])] = "view" if _role_option.selected == 1 else "edit"
	_rebuild_rights()
	if _role == "host":
		_push_members_update()

func _on_contacts(data: Dictionary) -> void:
	_contacts = data
	if _friends_button != null:
		_friends_button.text = "Add friend… (" + str((data.get("friends", []) as Array).size()) + ")"
	if _clan_button != null:
		_clan_button.text = "Add clan member… (" + str((data.get("clanMembers", []) as Array).size()) + ")"

func _on_contacts_failed(message: String) -> void:
	_set_status(message, true)

# ------------------------------------------------------------ хостинг ------

func _start_hosting() -> void:
	if api == null or not api.is_logged_in():
		_set_status("Sign in to MisBlocks Studio first, then try again.", true)
		return
	if _rights.is_empty():
		_set_status("Add at least one player to the access list.", true)
		return
	var members: Array = []
	var viewers: Array = []
	for nick in _rights.keys():
		if str(_rights[nick]) == "view":
			viewers.append(str(nick))
		else:
			members.append(str(nick))
	var port := _host_on_free_port()
	if port <= 0:
		_set_status("Could not open a hosting port. Try again.", true)
		return
	_local_port = port
	_role = "host"
	_my_role = "owner"
	_set_status("Starting the session…")
	api.create_team_session(port, members, viewers, _game_id, _project_name())

# Имя открытого проекта для списка Team Create Games. Читаем только метаданные,
# не собирая весь мир: хостинг не должен ждать обхода блоков.
func _project_name() -> String:
	if builder == null or builder.get("project_manager") == null:
		return ""
	var pm: Object = builder.project_manager
	if pm == null:
		return ""
	var data = pm.get("current_project_data")
	if data is Dictionary:
		var meta = data.get("meta", {})
		if meta is Dictionary:
			var name := str(meta.get("name", "")).strip_edges()
			if not name.is_empty() and name != "My Game":
				return name
	if pm.has_method("get_project_path"):
		var path := str(pm.get_project_path())
		if not path.is_empty():
			return path.get_file().get_basename()
	return ""

func _host_on_free_port() -> int:
	for i in range(PORT_MIN, PORT_MAX + 1):
		if NetworkManager.host(i, 16) == OK:
			return i
	# Последняя попытка — системный порт по умолчанию.
	if NetworkManager.host(NetProtocol.DEFAULT_PORT, 16) == OK:
		return NetProtocol.DEFAULT_PORT
	return 0

func _on_session_created(data: Dictionary) -> void:
	if _role != "host":
		return
	_session_code = str(data.get("code", ""))
	_relay_host = str(data.get("relayHost", ""))
	_relay_port = int(data.get("relayPort", 0))
	_relay_token = str(data.get("relayToken", ""))
	_start_relay()
	# Подписываемся на сеть только после успешного создания сессии.
	_connect_network_signals()
	_has_baseline = false
	_sync_timer = 0.0
	_presence_timer = 0.0
	_heartbeat.start()
	set_process(true)
	_set_status("Hosting. Share the code " + _session_code + " with your team.")
	_refresh_ui()

func _start_relay() -> void:
	_stop_relay()
	if _relay_port <= 0 or _relay_host.is_empty() or _relay_token.is_empty():
		return
	_relay = RelayProxyScript.new()
	_relay.name = "TeamRelayProxy"
	add_child(_relay)
	if not _relay.start(_relay_host, _relay_port, _relay_token, _local_port):
		push_warning("Team Create: relay proxy could not start on port " + str(_relay_port))
		_relay.queue_free()
		_relay = null
	else:
		print("🧩 Team Create relay: ", _relay_host, ":", _relay_port, " -> local ", _local_port)

func _stop_relay() -> void:
	if _relay != null and is_instance_valid(_relay):
		_relay.stop()
		_relay.queue_free()
	_relay = null

func _copy_code() -> void:
	if _session_code.is_empty():
		return
	DisplayServer.clipboard_set(_session_code)
	_set_status("Session code copied.")

# ------------------------------------------------------------- гость --------

func _join_session() -> void:
	if api == null or not api.is_logged_in():
		_set_status("Sign in to MisBlocks Studio first, then try again.", true)
		return
	var code := _code_edit.text.strip_edges().to_upper()
	if code.length() != 6:
		_set_status("A session code is 6 letters or digits.", true)
		return
	_join_button.disabled = true
	_set_status("Looking up the session…")
	api.resolve_team_session(code)

func _on_session_resolved(data: Dictionary) -> void:
	if _role != "":
		return
	var port := int(data.get("port", 0))
	var relay_port := int(data.get("relayPort", 0))
	var relay_host := str(data.get("relayHost", "")).strip_edges()
	var host := str(data.get("hostIp", "")).strip_edges()
	var local_ip := str(data.get("localIp", "")).strip_edges()
	var your_ip := str(data.get("yourIp", "")).strip_edges()
	# Порядок попыток: релей (работает через NAT), затем прямой адрес хоста,
	# затем локальный — если оба за одним роутером. Если релей умер после
	# рестарта сайта, гость не сдаётся после первого таймаута.
	_join_candidates.clear()
	if relay_port > 0 and not relay_host.is_empty():
		_join_candidates.append({"host": relay_host, "port": relay_port, "relay": true})
	if port > 0 and not host.is_empty():
		_join_candidates.append({"host": host, "port": port, "relay": false})
	if port > 0 and not local_ip.is_empty() and not your_ip.is_empty() and your_ip == host:
		_join_candidates.append({"host": local_ip, "port": port, "relay": false})
	if _join_candidates.is_empty():
		_join_button.disabled = false
		_set_status("The host address is missing.", true)
		return
	print("🧩 Team Create resolve: role=", str(data.get("teamRole", "")),
			" relay=", relay_host, ":", relay_port, " direct=", host, ":", port)
	_role = "guest"
	_my_role = str(data.get("teamRole", ""))
	_session_code = str(data.get("code", "")).to_upper()
	_connect_network_signals()
	_join_candidate_index = 0
	_try_join_candidate()


func _try_join_candidate() -> void:
	if _join_candidate_index >= _join_candidates.size():
		_role = ""
		_join_button.disabled = false
		_refresh_ui()
		_set_status("The host could not be reached. Ask the owner to restart Team Create.", true)
		return
	var candidate: Dictionary = _join_candidates[_join_candidate_index]
	_join_candidate_index += 1
	if NetworkManager.join(str(candidate.get("host", "")), int(candidate.get("port", 0))) != OK:
		_try_join_candidate()
		return
	_set_status("Connecting to the host…")
	_refresh_ui()

func _on_session_failed(message: String) -> void:
	if _role == "guest":
		_role = ""
		_join_button.disabled = false
	elif _role == "host":
		# Сессия истекла/удалена на сайте (или релей не пересоздался) —
		# честно останавливаем хостинг, чтобы владелец запустил его заново,
		# а не ждал «мёртвого» кода.
		_stop_session(false)
		_refresh_ui()
	_set_status(message, true)

# ------------------------------------------------------------ сеть ----------

func _connect_network_signals() -> void:
	if not NetworkManager.message_received.is_connected(_on_net_message):
		NetworkManager.message_received.connect(_on_net_message)
	if not NetworkManager.peer_connected.is_connected(_on_peer_connected):
		NetworkManager.peer_connected.connect(_on_peer_connected)
	if not NetworkManager.peer_disconnected.is_connected(_on_peer_disconnected):
		NetworkManager.peer_disconnected.connect(_on_peer_disconnected)
	if not NetworkManager.connected_to_server.is_connected(_on_connected):
		NetworkManager.connected_to_server.connect(_on_connected)
	if not NetworkManager.connection_failed.is_connected(_on_connection_failed):
		NetworkManager.connection_failed.connect(_on_connection_failed)
	if not NetworkManager.server_disconnected.is_connected(_on_server_gone):
		NetworkManager.server_disconnected.connect(_on_server_gone)

func _disconnect_network_signals() -> void:
	if NetworkManager.message_received.is_connected(_on_net_message):
		NetworkManager.message_received.disconnect(_on_net_message)
	if NetworkManager.peer_connected.is_connected(_on_peer_connected):
		NetworkManager.peer_connected.disconnect(_on_peer_connected)
	if NetworkManager.peer_disconnected.is_connected(_on_peer_disconnected):
		NetworkManager.peer_disconnected.disconnect(_on_peer_disconnected)
	if NetworkManager.connected_to_server.is_connected(_on_connected):
		NetworkManager.connected_to_server.disconnect(_on_connected)
	if NetworkManager.connection_failed.is_connected(_on_connection_failed):
		NetworkManager.connection_failed.disconnect(_on_connection_failed)
	if NetworkManager.server_disconnected.is_connected(_on_server_gone):
		NetworkManager.server_disconnected.disconnect(_on_server_gone)

func _on_connected() -> void:
	if _role != "guest":
		return
	NetworkManager.send_to(1, "tc_hello", {"nick": str(api.username if api else "")})
	_set_status("Connected. Waiting for the world…")

func _on_connection_failed() -> void:
	if _role == "guest":
		# Релей мог умереть (рестарт сайта) — пробуем следующий адрес,
		# затем прямой адрес хоста. Раньше первая неудача сразу рвала сессию.
		print("🧩 Team Create: connection failed, candidates left: ",
				_join_candidates.size() - _join_candidate_index)
		if _join_candidate_index < _join_candidates.size():
			_try_join_candidate()
			return
		_role = ""
		_refresh_ui()
		_set_status("The host could not be reached.", true)

func _on_server_gone() -> void:
	if _role == "guest":
		_role = ""
		_refresh_ui()
		_set_status("The owner ended the Team Create session.", true)

func _on_peer_connected(_id: int) -> void:
	pass

func _sender_can_edit(peer_id: int) -> bool:
	var info: Dictionary = _peer_roles.get(peer_id, {})
	return str(info.get("role", "")) == "edit"

# Ники в списке доступа сравниваем без учёта регистра: гость мог ввести
# ник с другой раскладкой Caps Lock.
func _role_for_nick(nick: String) -> String:
	var lower := nick.to_lower()
	for key in _rights.keys():
		if str(key).to_lower() == lower:
			return str(_rights[key])
	return ""

func _on_peer_disconnected(id: int) -> void:
	_peer_roles.erase(id)
	_players.erase(id)
	_broadcast_players()
	_update_players_label()

# --------------------------------------------------------- сообщения --------

func _on_net_message(sender_id: int, msg: String, data: Dictionary) -> void:
	match msg:
		"tc_hello":
			if _role == "host":
				_host_accept_guest(sender_id, data)
		"tc_presence":
			if _role == "host":
				_store_presence(sender_id, data, true)
		"tc_welcome":
			if _role == "guest":
				_my_role = str(data.get("role", "view"))
				_set_status("You are in. Role: " + ("edit" if _my_role == "edit" else "view only") + ".")
				_apply_view_rights()
				_refresh_ui()
		"tc_reject", "tc_kick":
			var reason := str(data.get("reason", "The owner denied access."))
			_stop_session(false)
			# _stop_session ставит «Session ended.» — возвращаем настоящую
			# причину, иначе гость видел «подключился и закрылось» без
			# объяснения (не в списке доступа / нет ника и т.п.).
			_set_status(reason, true)
		"tc_snap_begin":
			if _role == "guest":
				_snap_parts.clear()
				_snap_total = int(data.get("total", 0))
				_set_status("Receiving the world…")
		"tc_snap_chunk":
			if _role == "guest":
				var i := int(data.get("i", -1))
				if i == _snap_parts.size():
					_snap_parts.append(str(data.get("text", "")))
		"tc_snap_end":
			if _role == "guest":
				_finish_snapshot()
		"tc_blocks":
			if _role == "host" and not _sender_can_edit(sender_id):
				return
			_apply_remote_blocks(data)
			if _role == "host":
				NetworkManager.broadcast("tc_blocks", data)
		"tc_remove":
			if _role == "host" and not _sender_can_edit(sender_id):
				return
			_apply_remote_remove(data)
			if _role == "host":
				NetworkManager.broadcast("tc_remove", data)
		"tc_world_meta":
			if _role == "host" and not _sender_can_edit(sender_id):
				return
			_apply_remote_world_meta(data)
			if _role == "host":
				NetworkManager.broadcast("tc_world_meta", data)
		"tc_players":
			if _role == "guest":
				_update_avatars(data.get("players", []))
				_players_label.text = _players_text(data.get("players", []))
		"tc_role":
			if _role == "guest":
				_my_role = str(data.get("role", _my_role))
				_apply_view_rights()
				_set_status("Your role is now " + ("edit" if _my_role == "edit" else "view only") + ".")
				_refresh_ui()

func _host_accept_guest(peer_id: int, data: Dictionary) -> void:
	var nick := str(data.get("nick", "")).strip_edges()
	if nick.is_empty():
		NetworkManager.send_to(peer_id, "tc_reject", {"reason": "The guest did not send a nickname."})
		return
	if nick == str(api.username if api else ""):
		NetworkManager.send_to(peer_id, "tc_reject", {"reason": "That is the owner's nickname."})
		return
	var role := str(_rights.get(nick, ""))
	if role.is_empty():
		role = _role_for_nick(nick)
	if role.is_empty():
		NetworkManager.send_to(peer_id, "tc_reject", {"reason": "You are not on the access list."})
		return
	_peer_roles[peer_id] = {"nick": nick, "role": role}
	NetworkManager.send_to(peer_id, "tc_welcome", {"role": role, "owner": str(api.username if api else "")})
	_send_snapshot(peer_id)
	# Сразу показываем нового участника всем.
	_store_presence(peer_id, {"nick": nick, "role": role,
			"pos": [0, 0, 0], "dir": [0, 0, -1]}, false)
	_broadcast_players()

func _send_snapshot(peer_id: int) -> void:
	var state := _capture_state()
	var text := JSON.stringify(state)
	var total := maxi(1, int(ceil(float(text.length()) / float(SNAPSHOT_CHUNK))))
	NetworkManager.send_to(peer_id, "tc_snap_begin", {"total": total})
	for i in total:
		var from := i * SNAPSHOT_CHUNK
		var to := mini(text.length(), from + SNAPSHOT_CHUNK)
		NetworkManager.send_to(peer_id, "tc_snap_chunk", {"i": i, "text": text.substr(from, to - from)})
	NetworkManager.send_to(peer_id, "tc_snap_end", {})

func _finish_snapshot() -> void:
	var text := "".join(_snap_parts)
	_snap_parts.clear()
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		_set_status("The world snapshot could not be read.", true)
		return
	_apply_remote_state(parsed, true)
	_refresh_hashes()
	_has_baseline = true
	_set_status("World received. Role: " + ("edit" if _my_role == "edit" else "view only") + ".")

# ----------------------------------------------------- снимок и синхрон ----

func _gm() -> Object:
	if builder == null or builder.get("connector_ref") == null:
		return null
	var conn = builder.connector_ref
	if conn == null or not is_instance_valid(conn):
		return null
	if conn.has_method("get_game_main"):
		return conn.get_game_main()
	return null

func _conn() -> Node:
	if builder == null:
		return null
	var conn = builder.get("connector_ref")
	return conn if conn != null and is_instance_valid(conn) else null

func _capture_state() -> Dictionary:
	var state := {"blocks": [], "entities": [], "scripts": [], "sky": {}, "lighting": {"time": 12.0}}
	var gm = _gm()
	if gm != null:
		state = gm.get_world_snapshot()
		state["sky"] = {}
		state["lighting"] = {"time": 12.0}
	var conn = _conn()
	if conn != null:
		if conn.has_method("collect_sky_data"):
			var sky = conn.collect_sky_data()
			if sky is Dictionary:
				state["sky"] = sky
		if conn.has_method("get_time_of_day"):
			state["lighting"] = {"time": clampf(float(conn.get_time_of_day()), 0.0, 24.0)}
	return state

func _apply_remote_state(state: Dictionary, full: bool) -> void:
	var gm = _gm()
	if gm != null:
		var blocks = state.get("blocks", [])
		if full:
			gm.call("_apply_blocks_data", blocks if blocks is Array else [])
			gm.apply_entities_and_scripts(
					state.get("entities", []) if state.get("entities") is Array else [],
					state.get("scripts", []) if state.get("scripts") is Array else [])
			if gm.has_method("_rebuild_component_nodes"):
				gm.call("_rebuild_component_nodes")
			gm.call("_sync_blocks_to_project")
			gm.call("_sync_scripts_to_project")
			_refresh_editor_views()
	_apply_sky_and_light(state)

func _refresh_editor_views() -> void:
	if builder == null:
		return
	var gm = _gm()
	if gm == null:
		return
	if builder.has_method("update_explorer"):
		builder.call("update_explorer", gm.blocks)

func _apply_sky_and_light(state: Dictionary) -> void:
	var conn = _conn()
	if conn == null:
		return
	var sky = state.get("sky", {})
	if sky is Dictionary and not (sky as Dictionary).is_empty() and conn.has_method("_apply_sky"):
		conn.call("_apply_sky", sky)
	var lighting = state.get("lighting", {})
	if lighting is Dictionary and conn.has_method("set_time_of_day"):
		var hour := clampf(float((lighting as Dictionary).get("time", 12.0)), 0.0, 24.0)
		conn.set_time_of_day(hour)

func _apply_remote_blocks(data: Dictionary) -> void:
	var gm = _gm()
	if gm == null:
		return
	var upserts = data.get("blocks", [])
	if upserts is Array:
		for entry in upserts:
			if entry is Dictionary:
				gm.apply_block_data(entry)
	var ids = data.get("ids", [])
	if ids is Array:
		for id in ids:
			gm.remove_block_by_id(str(id))
	_refresh_editor_views()
	_suppress_until_synced()

func _apply_remote_remove(data: Dictionary) -> void:
	var gm = _gm()
	if gm == null:
		return
	for id in data.get("ids", []):
		gm.remove_block_by_id(str(id))
	_refresh_editor_views()
	_suppress_until_synced()

func _apply_remote_world_meta(data: Dictionary) -> void:
	var gm = _gm()
	if gm == null:
		return
	gm.apply_entities_and_scripts(
			data.get("entities", []) if data.get("entities") is Array else [],
			data.get("scripts", []) if data.get("scripts") is Array else [])
	_apply_sky_and_light(data)
	_suppress_until_synced()

func _suppress_until_synced() -> void:
	# Пересчитываем хеши сразу после применения чужой правки, иначе
	# следующий тик принял бы её за локальную и отправил обратно.
	_refresh_hashes()

func _hash_blocks() -> Dictionary:
	var out := {}
	var gm = _gm()
	if gm == null:
		return out
	for b in gm.blocks:
		if not is_instance_valid(b):
			continue
		var id := str(b.get_meta("id", ""))
		if id.is_empty():
			continue
		var meta_hash := hash(gm.block_metadata.get(b, {}))
		out[id] = meta_hash ^ hash(b.position) ^ hash(b.scale) ^ hash(b.rotation) ^ hash(b.visible)
	return out

func _refresh_hashes() -> void:
	_last_blocks = _hash_blocks()
	var gm = _gm()
	if gm != null:
		_last_blocks_rev = int(gm.get("blocks_revision"))
		_last_entities_rev = int(gm.get("entities_revision"))
		_last_scripts_rev = int(gm.get("scripts_revision"))
		_last_entities_hash = hash(var_to_str(gm.entities))
		_last_scripts_hash = hash(var_to_str(gm.scripts))
	var state := _capture_light_state()
	_last_sky_hash = hash(var_to_str(state.get("sky", {})))
	_last_light_hash = hash(var_to_str(state.get("lighting", {})))

func _capture_light_state() -> Dictionary:
	var out := {"sky": {}, "lighting": {}}
	var conn = _conn()
	if conn == null:
		return out
	if conn.has_method("collect_sky_data"):
		var sky = conn.collect_sky_data()
		if sky is Dictionary:
			out["sky"] = sky
	if conn.has_method("get_time_of_day"):
		out["lighting"] = {"time": clampf(float(conn.get_time_of_day()), 0.0, 24.0)}
	return out

func _process(delta: float) -> void:
	if _role == "":
		return
	_presence_timer += delta
	if _presence_timer >= PRESENCE_INTERVAL:
		_presence_timer = 0.0
		_send_presence()
	if _role == "host" or _my_role == "edit":
		_sync_timer += delta
		if _sync_timer >= SYNC_INTERVAL:
			_sync_timer = 0.0
			_check_local_changes()

func _can_edit() -> bool:
	return _role == "host" or (_role == "guest" and _my_role == "edit")

func _check_local_changes() -> void:
	if not _can_edit():
		return
	var gm = _gm()
	var blocks_rev: int = int(gm.get("blocks_revision")) if gm != null else -1
	var entities_rev: int = int(gm.get("entities_revision")) if gm != null else -1
	var scripts_rev: int = int(gm.get("scripts_revision")) if gm != null else -1
	if not _has_baseline:
		_last_blocks = _hash_blocks()
		_refresh_hashes()
		_has_baseline = true
		return
	if gm != null and blocks_rev != _last_blocks_rev:
		var current := _hash_blocks()
		var changed: Array = []
		var removed: Array = []
		for id in current.keys():
			if _last_blocks.get(id, -1) != current[id]:
				changed.append(id)
		for id in _last_blocks.keys():
			if not current.has(id):
				removed.append(id)
		if not changed.is_empty() or not removed.is_empty():
			var upserts: Array = []
			for id in changed:
				var entry: Dictionary = gm.get_block_data(str(id))
				if not entry.is_empty():
					upserts.append(entry)
			_last_blocks = current
			_send_block_diff(upserts, removed)
		_last_blocks_rev = blocks_rev
	# Сущности/скрипты/небо/свет — только когда реально изменились.
	if gm != null:
		var light := _capture_light_state()
		var skyh := hash(var_to_str(light.get("sky", {})))
		var lighth := hash(var_to_str(light.get("lighting", {})))
		var meta_changed := entities_rev != _last_entities_rev \
				or scripts_rev != _last_scripts_rev \
				or skyh != _last_sky_hash or lighth != _last_light_hash
		if meta_changed:
			_last_entities_rev = entities_rev
			_last_scripts_rev = scripts_rev
			_last_entities_hash = hash(var_to_str(gm.entities))
			_last_scripts_hash = hash(var_to_str(gm.scripts))
			_last_sky_hash = skyh
			_last_light_hash = lighth
			_send_world_meta(gm, light)

func _send_block_diff(upserts: Array, removed: Array) -> void:
	if upserts.is_empty() and removed.is_empty():
		return
	var payload := {"blocks": upserts, "ids": removed}
	if _role == "host":
		NetworkManager.broadcast("tc_blocks", payload)
	else:
		NetworkManager.send_to(1, "tc_blocks", payload)

func _send_world_meta(gm: Object, light: Dictionary) -> void:
	var payload := {
		"entities": gm.entities,
		"scripts": gm.scripts,
		"sky": light.get("sky", {}),
		"lighting": light.get("lighting", {}),
	}
	if _role == "host":
		NetworkManager.broadcast("tc_world_meta", payload)
	else:
		NetworkManager.send_to(1, "tc_world_meta", payload)

# --------------------------------------------------------- присутствие ------

func _send_presence() -> void:
	if _role == "":
		return
	var pos := Vector3.ZERO
	var dir := Vector3(0, 0, -1)
	if builder != null and builder.get("camera_ref") != null:
		var cam = builder.camera_ref
		if cam != null and is_instance_valid(cam):
			pos = cam.global_position
			dir = -cam.global_transform.basis.z
	var payload := {
		"nick": str(api.username if api else ""),
		"pos": [pos.x, pos.y, pos.z],
		"dir": [dir.x, dir.y, dir.z],
	}
	if _role == "host":
		payload["role"] = "owner"
		_store_presence(NetworkManager.my_id, payload, true)
	else:
		NetworkManager.send_to(1, "tc_presence", payload, true)

func _store_presence(peer_id: int, data: Dictionary, broadcast: bool) -> void:
	var nick := str(data.get("nick", "")).strip_edges()
	var role := str(data.get("role", ""))
	# На хосте имя и роль берём из проверенного handshake, а не из пакета:
	# иначе участник мог бы прислать чужой ник.
	if _role == "host" and _peer_roles.has(peer_id):
		var info: Dictionary = _peer_roles[peer_id]
		nick = str(info.get("nick", nick))
		role = str(info.get("role", role))
	if nick.is_empty():
		return
	_players[peer_id] = {
		"nick": nick,
		"role": role,
		"pos": data.get("pos", [0, 0, 0]),
		"dir": data.get("dir", [0, 0, -1]),
	}
	_update_avatars(_players.values())
	_update_players_label()
	if broadcast and _role == "host":
		_broadcast_players()

func _broadcast_players() -> void:
	if _role != "host":
		return
	var list: Array = _players.values()
	NetworkManager.broadcast("tc_players", {"players": list})
	_update_avatars(list)
	_update_players_label()

func _players_text(list: Array) -> String:
	if list.is_empty():
		return ""
	var names: Array = []
	for p in list:
		if p is Dictionary:
			var role := "edit" if str(p.get("role", "edit")) == "edit" else "view"
			names.append(str(p.get("nick", "?")) + " (" + role + ")")
	return "In this session: " + ", ".join(names)

func _update_players_label() -> void:
	if _players_label == null or _role != "host":
		return
	_players_label.text = _players_text(_players.values())

func _update_avatars(list: Array) -> void:
	var gm = _gm()
	if gm == null:
		return
	var host_node: Node = gm.parent if gm.parent != null else builder.viewport_ref
	if host_node == null:
		return
	var me := str(api.username if api else "")
	var seen := {}
	for p in list:
		if not (p is Dictionary):
			continue
		var nick := str(p.get("nick", ""))
		if nick.is_empty() or nick == me:
			continue
		seen[nick] = true
		var avatar: Node3D = _avatars.get(nick, null)
		if avatar == null or not is_instance_valid(avatar):
			avatar = _make_avatar(nick)
			host_node.add_child(avatar)
			_avatars[nick] = avatar
		var pos_arr = p.get("pos", [0, 0, 0])
		var dir_arr = p.get("dir", [0, 0, -1])
		var pos := Vector3(float(pos_arr[0]), float(pos_arr[1]), float(pos_arr[2]))
		var dir := Vector3(float(dir_arr[0]), float(dir_arr[1]), float(dir_arr[2]))
		avatar.global_position = pos
		if dir.length() > 0.001:
			avatar.look_at(pos + dir.normalized(), Vector3.UP)
	for nick in _avatars.keys():
		if not seen.has(nick):
			var node = _avatars[nick]
			if node != null and is_instance_valid(node):
				node.queue_free()
			_avatars.erase(nick)

func _make_avatar(nick: String) -> Node3D:
	var root := Node3D.new()
	root.name = "TeamAvatar_" + nick.validate_node_name()
	var hue := float(abs(hash(nick)) % 1000) / 1000.0
	var color := Color.from_hsv(hue, 0.68, 0.92)
	var sphere := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = 0.45
	mesh.height = 0.9
	mesh.radial_segments = 16
	mesh.rings = 8
	sphere.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 0.25
	sphere.material_override = mat
	root.add_child(sphere)
	var arrow := MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 0.16
	cone.height = 0.5
	cone.radial_segments = 10
	arrow.mesh = cone
	arrow.rotation = Vector3(-PI / 2.0, 0, 0)
	arrow.position = Vector3(0, 0.62, -0.82)
	arrow.material_override = mat
	root.add_child(arrow)
	var label := Label3D.new()
	label.text = nick
	label.font_size = 42
	label.pixel_size = 0.004
	label.position = Vector3(0, 1.25, 0)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	root.add_child(label)
	return root

func _clear_avatars() -> void:
	for nick in _avatars.keys():
		var node = _avatars[nick]
		if node != null and is_instance_valid(node):
			node.queue_free()
	_avatars.clear()
	_players.clear()
	if _players_label != null:
		_players_label.text = ""

# ------------------------------------------------------------ heartbeat -----

func _member_lists() -> Dictionary:
	var members: Array = []
	var viewers: Array = []
	for nick in _rights.keys():
		if str(_rights[nick]) == "view":
			viewers.append(str(nick))
		else:
			members.append(str(nick))
	return {"members": members, "viewers": viewers}

func _push_members_update() -> void:
	if _role != "host" or _session_code.is_empty() or api == null:
		return
	var lists := _member_lists()
	api.heartbeat_team_session(_session_code, maxi(1, _players.size()),
			lists["members"], lists["viewers"])

func _on_heartbeat() -> void:
	if _role == "host" and not _session_code.is_empty():
		_push_members_update()

func _on_heartbeat_ok(data: Dictionary) -> void:
	if _role != "host" or _session_code.is_empty():
		return
	var rh := str(data.get("relayHost", "")).strip_edges()
	var rp := int(data.get("relayPort", 0))
	var rt := str(data.get("relayToken", "")).strip_edges()
	if rp <= 0 or rh.is_empty() or rt.is_empty():
		return
	if rh == _relay_host and rp == _relay_port and rt == _relay_token:
		return
	# Сайт перезапустился: релей в памяти пропал, heartbeat уже создал
	# новый. Перезапускаем локальный прокси на новые порт/токен — гости
	# смогут подключиться по тому же коду без пересоздания сессии.
	_relay_host = rh
	_relay_port = rp
	_relay_token = rt
	_start_relay()

func _notify_role_change(nick: String) -> void:
	if _role != "host":
		return
	var role := _role_for_nick(nick)
	if role.is_empty():
		return
	for peer_id in _peer_roles.keys():
		var info: Dictionary = _peer_roles[peer_id]
		if str(info.get("nick", "")).to_lower() == nick.to_lower():
			info["role"] = role
			NetworkManager.send_to(int(peer_id), "tc_role", {"role": role})
			break

# ------------------------------------------------------------ завершение ---

func _apply_view_rights() -> void:
	if builder != null and builder.has_method("set_team_view_only"):
		builder.set_team_view_only(_role == "guest" and _my_role == "view")

func is_guest() -> bool:
	return _role == "guest"

func on_project_changed() -> void:
	if _role == "":
		return
	_stop_session(true)
	_set_status("Team Create session ended because the project changed.", true)

func _stop_session(call_server := true) -> void:
	if _role == "host" and call_server and not _session_code.is_empty() and api != null:
		api.delete_team_session(_session_code)
	if _role != "":
		_disconnect_network_signals()
		NetworkManager.stop()
	_stop_relay()
	_clear_avatars()
	_heartbeat.stop()
	set_process(false)
	_role = ""
	_my_role = ""
	_session_code = ""
	_peer_roles.clear()
	_has_baseline = false
	_snap_parts.clear()
	if builder != null and builder.has_method("set_team_view_only"):
		builder.set_team_view_only(false)
	_set_status("Session ended.")
	_refresh_ui()

func _on_window_close() -> void:
	# Окно можно закрыть и во время сессии — она продолжает работать,
	# поэтому просто прячем его.
	window.hide()

func _exit_tree() -> void:
	if _role != "":
		_disconnect_network_signals()
		NetworkManager.stop()
	_stop_relay()
	_clear_avatars()
