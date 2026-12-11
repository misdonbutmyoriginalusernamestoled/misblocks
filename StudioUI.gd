extends Control
class_name StudioUI

# ==================== StudioUI.gd ====================
# Окно MisBlocks Studio: связь редактора с сайтом.
#
# Здесь живёт всё, что относится к аккаунту и публикации:
#   - вход через браузер (device flow), без пароля в нативном приложении;
#   - список своих игр с обложками и статусом модерации;
#   - создание нового локального проекта из пресета;
#   - публикация текущего мира и изменение настроек уже опубликованной игры.
#
# Модуль не лезет во внутренности редактора напрямую: он просит у
# EditorUIBuilder собрать данные мира и снимок вьюпорта (collect_project_data,
# capture_studio_cover), а сам занимается сетью и интерфейсом.

const Stylesheet = preload("res://Stylesheet.gd")
const StudioApiScript = preload("res://StudioApi.gd")

const WINDOW_SIZE := Vector2i(1020, 700)
const CARD_COVER_H := 118

# Результат облачного сохранения (File -> Save Project). Редактор слушает
# этот сигнал и показывает всплывающее уведомление.
signal server_save_finished(message: String, ok: bool)
signal account_changed(logged: bool, username: String)

var editor: Control = null
var api: Node = null
var window: Window = null

# --- tabs / my games ---
var _tab := "games"
var _tab_buttons: Dictionary = {}
var _games_toolbar: Control
var _team_toolbar: Control
var _games_scroll: ScrollContainer
var _team_scroll: ScrollContainer
var _games_grid: GridContainer
var _games_empty: Label
var _games_status: Label
var _team_grid: GridContainer
var _team_empty: Label
var _team_status: Label
var _account_label: Label
var _login_button: Button
var _logout_button: Button
var _auth_panel: VBoxContainer
var _auth_code_label: Label
var _auth_hint: Label
var _auth_cancel: Button
var _device_code := ""
var _user_code := ""
var _auth_timer: Timer
var _poll_inflight := false

# --- thumbnails ---
# cache: url -> ImageTexture, pending: url -> Array[TextureRect].
# Список таргетов нужен, чтобы при Refresh не качать одну и ту же обложку
# несколько раз: карточки и окно настроек могут запросить её одновременно.
var _thumb_cache: Dictionary = {}
var _thumb_pending: Dictionary = {}

# --- new game window ---
var _new_window: Window = null
var _new_name: LineEdit = null

# --- publish window ---
var _publish_window: Window = null
var _publish_name: LineEdit = null
var _publish_description: TextEdit = null
var _publish_cover: TextureRect = null
var _publish_cover_path := ""
var _publish_status: Label = null
var _publish_submit: Button = null
var _publish_screenshots: Array = []
var _publish_shots_box: HBoxContainer = null
var _cover_dialog: FileDialog = null
var _shot_dialog: FileDialog = null
var _shot_target_edit := false

# --- edit window ---
var _edit_window: Window = null
var _edit_id := ""
var _edit_name: LineEdit = null
var _edit_description: TextEdit = null
var _edit_cover: TextureRect = null
var _edit_cover_path := ""
var _edit_status: Label = null
var _edit_save: Button = null
var _edit_publish: Button = null
var _edit_screenshots: Array = []
var _edit_shots_box: HBoxContainer = null
var _edit_game: Dictionary = {}

# Подтверждение замены мира у уже опубликованной игры.
var _changes_confirm: ConfirmationDialog = null
var _changes_game: Dictionary = {}
# Путь проекта, который сейчас сохраняется на сервер (для запоминания id
# черновика после ответа).
var _pending_draft_path := ""

func init(editor_node: Control) -> void:
	editor = editor_node
	api = StudioApiScript.new()
	api.name = "StudioApi"
	add_child(api)
	_connect_api()

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

# --------------------------------------------------------------- сигналы ---

func _connect_api() -> void:
	api.auth_started.connect(_on_auth_started)
	api.auth_pending.connect(_on_auth_pending)
	api.auth_succeeded.connect(_on_auth_succeeded)
	api.auth_failed.connect(_on_auth_failed)
	api.auth_expired.connect(_on_auth_expired)
	api.profile_loaded.connect(_on_profile_loaded)
	api.profile_failed.connect(_on_profile_failed)
	api.games_loaded.connect(_on_games_loaded)
	api.games_failed.connect(_on_games_failed)
	api.game_submitted.connect(_on_game_submitted)
	api.game_saved.connect(_on_game_saved)
	api.game_action_failed.connect(_on_game_action_failed)
	api.project_saved.connect(_on_project_saved)
	api.project_save_failed.connect(_on_project_save_failed)
	api.game_downloaded.connect(_on_game_downloaded)
	api.game_download_failed.connect(_on_game_download_failed)
	api.team_sessions_loaded.connect(_on_team_sessions_loaded)
	api.team_sessions_failed.connect(_on_team_sessions_failed)

# -------------------------------------------------------------- основное ---

func open() -> void:
	_ensure_window()
	if window == null:
		return
	window.popup_centered(WINDOW_SIZE)
	window.show()
	window.visible = true
	DisplayServer.window_move_to_foreground(window.get_window_id())
	window.grab_focus()
	print("🗔 Studio window open: visible=", window.visible, " id=", window.get_window_id(), " pos=", window.position)
	refresh()

func refresh() -> void:
	_ensure_window()
	_update_account_ui()
	if api == null:
		return
	if not api.is_logged_in():
		_auth_panel.visible = true
		_clear_games()
		_clear_team_sessions()
		_games_empty.visible = true
		_games_empty.text = "Sign in to see the games on your account."
		_team_empty.visible = true
		_team_empty.text = "Sign in to see Team Create sessions."
		_set_games_status("")
		_set_team_status("")
		_apply_tab()
		return
	_auth_panel.visible = false
	_set_games_status("Loading your games…")
	api.fetch_profile()
	api.fetch_my_games()
	_apply_tab()
	if _tab == "team":
		_load_team_sessions()

func _update_account_ui() -> void:
	if api == null:
		return
	var logged: bool = api.is_logged_in()
	if _account_label != null:
		_account_label.text = ("Signed in as " + str(api.username)) if logged else "Not signed in"
	if _login_button != null:
		_login_button.visible = not logged
	if _logout_button != null:
		_logout_button.visible = logged
	account_changed.emit(logged, str(api.username))

func _set_games_status(text: String, error: bool = false) -> void:
	_ensure_window()
	_games_status.text = text
	_games_status.add_theme_color_override("font_color",
			Color(0.9, 0.45, 0.4) if error else Color(0.62, 0.68, 0.62))

# --------------------------------------------------------------- разметка ---

func _ensure_window() -> void:
	if window != null:
		return
	print("🗔 Studio ensure_window creating")
	window = Window.new()
	window.title = "MisBlocks Studio"
	window.size = WINDOW_SIZE
	window.min_size = Vector2i(760, 520)
	window.visible = false
	window.close_requested.connect(func():
		_cancel_auth()
		window.hide())
	add_child(window)

	var root := PanelContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	window.add_child(root)
	print("🗔 Studio window built size=", window.size, " visible=", window.visible)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	root.add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	margin.add_child(column)

	column.add_child(_build_header())

	var divider := HSeparator.new()
	divider.add_theme_color_override("separator", Color(0.2, 0.2, 0.2))
	column.add_child(divider)

	column.add_child(_build_tabs())

	_games_toolbar = _build_toolbar()
	column.add_child(_games_toolbar)

	_team_toolbar = _build_team_toolbar()
	column.add_child(_team_toolbar)

	_auth_panel = _build_auth_panel()
	column.add_child(_auth_panel)

	_games_scroll = ScrollContainer.new()
	_games_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_games_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_games_scroll)

	var games_box := VBoxContainer.new()
	games_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	games_box.add_theme_constant_override("separation", 8)
	_games_scroll.add_child(games_box)

	_games_empty = _make_label("", 12, Color(0.7, 0.7, 0.7))
	_games_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	games_box.add_child(_games_empty)

	_games_grid = GridContainer.new()
	_games_grid.columns = 3
	_games_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_games_grid.add_theme_constant_override("h_separation", 10)
	_games_grid.add_theme_constant_override("v_separation", 10)
	games_box.add_child(_games_grid)

	_team_scroll = ScrollContainer.new()
	_team_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_team_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_team_scroll)

	var team_box := VBoxContainer.new()
	team_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	team_box.add_theme_constant_override("separation", 8)
	_team_scroll.add_child(team_box)

	_team_empty = _make_label("", 12, Color(0.7, 0.7, 0.7))
	_team_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	team_box.add_child(_team_empty)

	_team_grid = GridContainer.new()
	_team_grid.columns = 3
	_team_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_team_grid.add_theme_constant_override("h_separation", 10)
	_team_grid.add_theme_constant_override("v_separation", 10)
	team_box.add_child(_team_grid)

	_games_status = _make_label("", 11, Color(0.62, 0.68, 0.62))
	column.add_child(_games_status)

	_team_status = _make_label("", 11, Color(0.62, 0.68, 0.62))
	column.add_child(_team_status)

	_auth_timer = Timer.new()
	_auth_timer.wait_time = 2.0
	_auth_timer.one_shot = false
	_auth_timer.timeout.connect(_poll_auth)
	add_child(_auth_timer)
	_apply_tab()

func _build_header() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)

	var logo := TextureRect.new()
	var texture = load("res://misc/MisBlocksPic.png")
	if texture is Texture2D:
		logo.texture = texture
	logo.custom_minimum_size = Vector2(34, 34)
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(logo)

	var titles := VBoxContainer.new()
	titles.add_theme_constant_override("separation", 0)
	var title := _make_label("MisBlocks Studio", 17, Color(0.95, 0.95, 0.95))
	titles.add_child(title)
	var subtitle := _make_label("Publish, update and manage your games", 10, Color(0.62, 0.62, 0.62))
	titles.add_child(subtitle)
	row.add_child(titles)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)

	_account_label = _make_label("Not signed in", 11, Color(0.8, 0.8, 0.8))
	row.add_child(_account_label)

	_login_button = _make_button("Log in", true)
	_login_button.tooltip_text = "Sign in through the MisBlocks website"
	_login_button.pressed.connect(_start_auth)
	row.add_child(_login_button)

	_logout_button = _make_button("Log out", false)
	_logout_button.pressed.connect(_logout)
	row.add_child(_logout_button)

	var site_button := _make_button("Open site", false)
	site_button.pressed.connect(func(): OS.shell_open(api.site_url))
	row.add_child(site_button)

	var close_button := _make_button("Close", false)
	close_button.pressed.connect(func():
		# Закрытие крестиком — это отмена: незавершённый device-flow не должен
		# продолжать опрос сервера в фоне.
		_cancel_auth()
		window.hide())
	row.add_child(close_button)
	return row

func _build_toolbar() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)

	var new_button := _make_button("New Game…", true)
	new_button.tooltip_text = "Create a new blank local project"
	new_button.pressed.connect(_open_new_game)
	row.add_child(new_button)

	var publish_button := _make_button("Publish Current Project…", false)
	publish_button.tooltip_text = "Upload the world that is open in the editor"
	publish_button.pressed.connect(_open_publish)
	row.add_child(publish_button)

	var refresh_button := _make_button("Refresh", false)
	refresh_button.pressed.connect(refresh)
	row.add_child(refresh_button)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)

	var hint := _make_label("Games are shown after moderation approves them.", 10, Color(0.55, 0.55, 0.55))
	row.add_child(hint)
	return row

func _build_tabs() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	_tab_buttons["games"] = _make_tab_button("My Games", "games")
	_tab_buttons["team"] = _make_tab_button("Team Create Games", "team")
	for key in ["games", "team"]:
		row.add_child(_tab_buttons[key])
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	return row

func _make_tab_button(text: String, tab: String) -> Button:
	var btn := _make_button(text, false)
	btn.custom_minimum_size = Vector2(140, 28)
	btn.pressed.connect(func(): _set_tab(tab))
	return btn

func _set_tab(tab: String) -> void:
	_tab = tab
	_apply_tab()
	if tab == "team" and api != null and api.is_logged_in():
		_load_team_sessions()

# Видимость страниц и подсветка активной вкладки.
func _apply_tab() -> void:
	var on_games := _tab == "games"
	if _games_toolbar != null:
		_games_toolbar.visible = on_games
		_games_scroll.visible = on_games
		_games_status.visible = on_games
		_team_toolbar.visible = not on_games
		_team_scroll.visible = not on_games
		_team_status.visible = not on_games
	if _auth_panel != null:
		_auth_panel.visible = api == null or not api.is_logged_in()
	for key in _tab_buttons:
		var btn: Button = _tab_buttons[key]
		var active := str(key) == _tab
		btn.add_theme_stylebox_override("normal",
				_primary_style(false) if active else Stylesheet.button_normal())
		btn.add_theme_stylebox_override("hover",
				_primary_style(true) if active else Stylesheet.button_hover())
		btn.add_theme_stylebox_override("pressed",
				_primary_style(false) if active else Stylesheet.button_pressed())
		btn.add_theme_stylebox_override("focus",
				_primary_style(false) if active else Stylesheet.button_normal())
		btn.add_theme_color_override("font_color",
				Color(1, 1, 1) if active else Stylesheet.BUTTON_TEXT)

func _build_team_toolbar() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)

	var host := _make_button("Host Current Project…", true)
	host.tooltip_text = "Open Team Create for the world in the editor"
	host.pressed.connect(_host_current_project)
	row.add_child(host)

	var refresh_button := _make_button("Refresh", false)
	refresh_button.pressed.connect(_load_team_sessions)
	row.add_child(refresh_button)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	return row

func _set_team_status(text: String, error: bool = false) -> void:
	if _team_status == null:
		return
	_team_status.text = text
	_team_status.add_theme_color_override("font_color",
			Color(0.9, 0.45, 0.4) if error else Color(0.62, 0.68, 0.62))

func _load_team_sessions() -> void:
	if api == null or not api.is_logged_in():
		return
	_team_empty.visible = false
	_set_team_status("Loading Team Create games…")
	api.fetch_team_sessions()

func _on_team_sessions_loaded(sessions: Array) -> void:
	if _team_grid == null:
		return
	_clear_team_sessions()
	_team_empty.visible = sessions.is_empty()
	_team_empty.text = "No Team Create sessions are open for you yet. " \
			+ "Start one from the current project."
	for session in sessions:
		if session is Dictionary:
			_team_grid.add_child(_make_team_card(session))
	_set_team_status("%d Team Create session(s)." % sessions.size())

func _on_team_sessions_failed(message: String) -> void:
	_set_team_status(message, true)

func _clear_team_sessions() -> void:
	if _team_grid == null:
		return
	for child in _team_grid.get_children():
		_team_grid.remove_child(child)
		child.queue_free()

func _make_team_card(session: Dictionary) -> Control:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", _card_style())

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 10)
	panel.add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	margin.add_child(column)

	var title := str(session.get("projectName", "")).strip_edges()
	if title.is_empty():
		title = "Untitled project"
	var name_label := _make_label(title, 13, Color(0.95, 0.95, 0.95))
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_label.max_lines_visible = 2
	column.add_child(name_label)

	var host := _make_label("Hosted by " + str(session.get("host", "?")), 10,
			Color(0.68, 0.68, 0.68))
	column.add_child(host)

	var players := int(session.get("players", 1))
	var max_players := int(session.get("maxPlayers", 16))
	var role := str(session.get("role", "view"))
	var info := _make_label("%d/%d players  ·  You: %s" % [players, max_players, _team_role_text(role)],
			10, _team_role_color(role))
	column.add_child(info)

	var code := _make_label("Code: " + str(session.get("code", "")), 12,
			Color(0.55, 0.85, 0.60))
	column.add_child(code)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 4)
	if role == "owner":
		var manage := _make_button("Open Team Create", false)
		manage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		manage.pressed.connect(_host_current_project)
		actions.add_child(manage)
	else:
		var join := _make_button("Join", true)
		join.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		join.pressed.connect(_join_team_session.bind(str(session.get("code", ""))))
		actions.add_child(join)
	column.add_child(actions)
	return panel

func _team_role_text(role: String) -> String:
	match role:
		"owner":
			return "Owner"
		"edit":
			return "Editor"
		_:
			return "Viewer"

func _team_role_color(role: String) -> Color:
	match role:
		"owner":
			return Color(0.92, 0.78, 0.35)
		"edit":
			return Color(0.45, 0.82, 0.5)
		_:
			return Color(0.68, 0.68, 0.68)

func _join_team_session(code: String) -> void:
	var team := _team_create()
	if team == null or not team.has_method("join_by_code"):
		_set_team_status("Team Create is unavailable.", true)
		return
	if window != null:
		window.hide()
	team.join_by_code(code)

func _host_current_project() -> void:
	var team := _team_create()
	if team == null or not team.has_method("open_host_for_current_project"):
		_set_team_status("Team Create is unavailable.", true)
		return
	if window != null:
		window.hide()
	team.open_host_for_current_project()

func _team_create() -> Node:
	if editor != null and editor.get("team_create") != null and is_instance_valid(editor.team_create):
		return editor.team_create
	return null

func _build_auth_panel() -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.visible = false

	var title := _make_label("Sign in to MisBlocks", 14, Color(0.9, 0.9, 0.9))
	box.add_child(title)

	var text := _make_label(
			"Studio opens the website. Log in there, compare the code and approve the connection. " +
			"Your password never enters the editor.", 11, Color(0.68, 0.68, 0.68))
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(text)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	_auth_code_label = _make_label("Code: —", 22, Color(1, 1, 1))
	_auth_code_label.add_theme_color_override("font_color", Color(0.55, 0.85, 0.55))
	row.add_child(_auth_code_label)
	_auth_hint = _make_label("", 11, Color(0.7, 0.7, 0.7))
	_auth_hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_auth_hint)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	_auth_cancel = _make_button("Cancel", false)
	_auth_cancel.visible = false
	_auth_cancel.pressed.connect(_cancel_auth)
	row.add_child(_auth_cancel)
	box.add_child(row)

	return box

# --------------------------------------------------------------- вход -----

func _start_auth() -> void:
	if api == null:
		return
	_auth_panel.visible = true
	_auth_code_label.text = "Code: …"
	_auth_hint.text = "Contacting the site…"
	_auth_cancel.visible = false
	_login_button.disabled = true
	api.start_auth()

func _on_auth_started(data: Dictionary) -> void:
	_device_code = str(data.get("deviceCode", ""))
	_user_code = str(data.get("userCode", ""))
	var url := str(data.get("verificationUrl", ""))
	var interval := float(data.get("interval", 2.0))
	_auth_code_label.text = "Code: " + _user_code
	_auth_hint.text = "Waiting for approval on the website…"
	_auth_cancel.visible = true
	_login_button.disabled = false
	if not url.is_empty():
		var err := OS.shell_open(url)
		if err != OK:
			_auth_hint.text = "Open this link in a browser: " + url
	_auth_timer.wait_time = maxf(1.0, interval)
	_auth_timer.start()

func _poll_auth() -> void:
	if _poll_inflight or _device_code.is_empty():
		return
	_poll_inflight = true
	api.poll_auth(_device_code)

func _on_auth_pending(user_code: String) -> void:
	_poll_inflight = false
	if not user_code.is_empty():
		_user_code = user_code
		_auth_code_label.text = "Code: " + _user_code
	_auth_hint.text = "Waiting for approval on the website…"

func _on_auth_succeeded(_data: Dictionary) -> void:
	_poll_inflight = false
	_stop_auth_timer()
	_auth_cancel.visible = false
	_auth_panel.visible = false
	_login_button.disabled = false
	_device_code = ""
	_set_games_status("Signed in as " + str(api.username) + ".", false)
	refresh()

func _on_auth_failed(message: String) -> void:
	_poll_inflight = false
	_stop_auth_timer()
	_auth_cancel.visible = true
	_login_button.disabled = false
	_auth_hint.text = message

func _on_auth_expired(message: String) -> void:
	_poll_inflight = false
	_stop_auth_timer()
	_auth_cancel.visible = true
	_login_button.disabled = false
	_auth_hint.text = message

func _cancel_auth() -> void:
	_stop_auth_timer()
	_device_code = ""
	_auth_panel.visible = false
	_auth_cancel.visible = false
	_login_button.disabled = false
	_poll_inflight = false

func _stop_auth_timer() -> void:
	if _auth_timer != null:
		_auth_timer.stop()

func _logout() -> void:
	api.logout()
	if _auth_panel != null:
		_auth_panel.visible = false
	_stop_auth_timer()
	_clear_games()
	if _games_empty != null:
		_games_empty.visible = true
		_games_empty.text = "Sign in to see the games on your account."
	_update_account_ui()
	if _games_status != null:
		_set_games_status("")

# --------------------------------------------------------------- профиль ---

func _on_profile_loaded(data: Dictionary) -> void:
	_update_account_ui()
	if not bool(data.get("emailVerified", true)) and not api.email_verified:
		_set_games_status("Tip: confirm your email on the site — publishing may require it.", false)

func _on_profile_failed(message: String) -> void:
	_update_account_ui()
	if api != null and not api.is_logged_in():
		_auth_panel.visible = true
		_clear_games()
		_clear_team_sessions()
		_games_empty.visible = true
		_games_empty.text = "Session expired. Sign in again."
		_team_empty.visible = true
		_team_empty.text = "Session expired. Sign in again."
	_set_games_status(message, true)

func _on_games_loaded(games: Array) -> void:
	_games_empty.visible = games.is_empty()
	_games_empty.text = "No games yet. Create a world and publish it from here."
	_clear_games()
	for game in games:
		if game is Dictionary:
			_games_grid.add_child(_make_game_card(game))
	_set_games_status("%d game(s) on your account." % games.size())

func _on_games_failed(message: String) -> void:
	_set_games_status(message, true)

func _clear_games() -> void:
	if _games_grid == null:
		return
	for child in _games_grid.get_children():
		# remove_child сразу, queue_free — в конце кадра: иначе при Refresh
		# старые и новые карточки на один кадр стоят в сетке вместе.
		_games_grid.remove_child(child)
		child.queue_free()

# --------------------------------------------------------------- карточки ---

func _make_game_card(game: Dictionary) -> Control:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", _card_style())

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 8)
	margin.add_theme_constant_override("margin_right", 8)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	panel.add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	margin.add_child(column)

	var cover := TextureRect.new()
	cover.custom_minimum_size = Vector2(0, CARD_COVER_H)
	cover.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cover.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	cover.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	cover.clip_contents = true
	cover.texture = _placeholder_texture(str(game.get("name", "?")))
	column.add_child(cover)
	var image_url := _absolute_url(str(game.get("imageUrl", "")))
	if not image_url.is_empty():
		_load_thumbnail(image_url, cover)

	var name_label := _make_label(str(game.get("name", "Untitled")), 12, Color(0.95, 0.95, 0.95))
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_label.max_lines_visible = 2
	column.add_child(name_label)

	var status := str(game.get("status", "pending"))
	var draft_of := str(game.get("draftOf", ""))
	var status_text := _status_text(status)
	if status == "draft" and not draft_of.is_empty():
		status_text = "Unpublished copy"
	var status_label := _make_label(status_text, 10, _status_color(status))
	column.add_child(status_label)

	var id := str(game.get("_id", ""))
	# Два ряда кнопок: пять штук в один ряд не помещаются в узкую карточку.
	var actions := VBoxContainer.new()
	actions.add_theme_constant_override("separation", 4)

	var row1 := HBoxContainer.new()
	row1.add_theme_constant_override("separation", 4)
	actions.add_child(row1)

	# Открыть опубликованный мир в редакторе: скачивает .mbproj с сайта и
	# загружает его как обычный проект. Раньше такой кнопки не было, и
	# опубликованную игру можно было только смотреть на сайте.
	var open := _make_button("Open", false)
	open.tooltip_text = "Download this world and open it in the editor"
	open.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	open.pressed.connect(_open_game_world.bind(game))
	row1.add_child(open)

	# Залить текущий мир редактора в ЭТУ опубликованную игру (замена мира,
	# без создания новой карточки).
	var publish_changes := _make_button("Publish Changes", true)
	publish_changes.tooltip_text = "Replace the published world with the one open in the editor"
	publish_changes.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	publish_changes.pressed.connect(_open_publish_changes.bind(game))
	row1.add_child(publish_changes)

	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 4)
	actions.add_child(row2)

	var edit := _make_button("Settings", false)
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.pressed.connect(_open_edit.bind(game))
	row2.add_child(edit)

	var site := _make_button("Site", false)
	site.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	site.pressed.connect(func():
		var target: String = str(api.site_url) + "/miscreate.html"
		if status == "approved" and not id.is_empty():
			target = str(api.site_url) + "/game.html?id=" + id.uri_encode()
		OS.shell_open(target))
	row2.add_child(site)

	var del := _make_button("Delete", false)
	del.tooltip_text = "Delete this game from the site"
	del.pressed.connect(_confirm_delete.bind(id, str(game.get("name", "this game"))))
	row2.add_child(del)
	column.add_child(actions)

	return panel

func _status_text(status: String) -> String:
	match status:
		"approved":
			return "Published"
		"rejected":
			return "Rejected by moderation"
		"draft":
			return "Saved on server"
		_:
			return "In review"

func _status_color(status: String) -> Color:
	match status:
		"approved":
			return Color(0.45, 0.82, 0.5)
		"rejected":
			return Color(0.9, 0.45, 0.4)
		"draft":
			return Color(0.55, 0.72, 0.95)
		_:
			return Color(0.92, 0.78, 0.35)

func _confirm_delete(game_id: String, game_name: String) -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = "Delete game"
	dialog.dialog_text = "Delete «" + game_name + "» from the site? This cannot be undone."
	dialog.ok_button_text = "Delete"
	add_child(dialog)
	dialog.confirmed.connect(func():
		api.delete_game(game_id)
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()

func _on_game_submitted(message: String) -> void:
	if _publish_window != null:
		_publish_window.hide()
	_set_games_status(message, false)
	refresh()

func _on_game_saved(message: String, game: Dictionary) -> void:
	if _edit_window != null:
		_edit_window.hide()
	# Если черновик опубликован через Publish Changes, локальная связка
	# «путь -> draft id» больше не нужна: иначе следующий Save Project
	# попытается перезаписать опубликованный мир и получит 409.
	var gid := str(game.get("_id", ""))
	if gid != "" and str(game.get("status", "draft")) != "draft" \
			and api != null and api.has_method("forget_draft_by_id"):
		api.forget_draft_by_id(gid)
	var merged_draft := str(game.get("mergedDraftId", ""))
	if not merged_draft.is_empty() and api != null and api.has_method("forget_draft_by_id"):
		api.forget_draft_by_id(merged_draft)
	_set_games_status(message, false)
	refresh()

func _on_project_saved(game: Dictionary) -> void:
	var saved_id := str(game.get("_id", ""))
	if not _pending_draft_path.is_empty() and not saved_id.is_empty():
		api.remember_draft(_pending_draft_path, saved_id)
	_pending_draft_path = ""
	var message := "Project saved to the server."
	_set_games_status(message, false)
	server_save_finished.emit(message, true)
	refresh()

func _on_project_save_failed(message: String, stale: bool) -> void:
	# 404/409 означают, что запись на сервере больше не черновик (удалена
	# или опубликована). Забываем связку, чтобы следующее сохранение
	# создало новый черновик, а не падало вечно.
	if stale and not _pending_draft_path.is_empty() and api != null:
		api.forget_draft(_pending_draft_path)
	_pending_draft_path = ""
	_set_games_status(message, true)
	server_save_finished.emit(message, false)

func _on_game_action_failed(message: String) -> void:
	if _publish_status != null:
		_publish_status.text = message
		_publish_status.add_theme_color_override("font_color", Color(0.9, 0.45, 0.4))
	if _edit_status != null:
		_edit_status.text = message
		_edit_status.add_theme_color_override("font_color", Color(0.9, 0.45, 0.4))
	if _publish_submit != null:
		_publish_submit.disabled = false
		_publish_submit.text = "Submit for moderation"
	if _edit_save != null:
		_edit_save.disabled = false
		_edit_save.text = "Save Changes"
	if _edit_publish != null:
		_edit_publish.disabled = false
		_edit_publish.text = "Publish Changes"
	_set_games_status(message, true)

# ------------------------------------------------- открытие мира с сайта ---

func _open_game_world(game: Dictionary) -> void:
	if editor != null and editor.has_method("is_team_guest") and bool(editor.is_team_guest()):
		_set_games_status("Leave the Team Create session before opening another world.", true)
		return
	if not api.is_logged_in():
		_set_games_status("Sign in to open a world from the site.", true)
		_start_auth()
		return
	if str(game.get("fileUrl", "")).is_empty():
		_set_games_status("This game has no world file on the site.", true)
		return
	_set_games_status("Downloading \"" + str(game.get("name", "world")) + "\"…")
	api.download_game(game)

func _on_game_downloaded(game: Dictionary, path: String) -> void:
	if editor == null:
		_set_games_status("Could not open the downloaded world.", true)
		return
	var pm = editor.get("project_manager")
	if pm == null or not pm.has_method("load_project"):
		_set_games_status("Could not open the downloaded world.", true)
		return
	# Окно студии прячем на время загрузки мира: большой проект строится
	# несколько секунд, и модальное окно поверх него только мешает.
	window.hide()
	var opened := bool(pm.load_project(path))
	window.show()
	if opened:
		var gid := str(game.get("_id", ""))
		var gstatus := str(game.get("status", ""))
		if not gid.is_empty() and api != null:
			if gstatus == "draft":
				api.remember_draft(path, gid)
				api.forget_source_game(path)
			else:
				api.remember_source_game(path, gid)
		_set_games_status("Opened \"" + str(game.get("name", "world")) + "\" from the site.")
	else:
		_set_games_status("Could not open the downloaded world.", true)

func _on_game_download_failed(message: String) -> void:
	_set_games_status(message, true)


# ------------------------------------------------- Publish Changes ---------

# Заменить мир уже опубликованной игры текущим миром редактора.
# Создаётся не новая карточка, а обновляется существующая (fileUrl).
func _open_publish_changes(game: Dictionary) -> void:
	if editor != null and editor.has_method("is_team_guest") and bool(editor.is_team_guest()):
		_set_games_status("Only the owner can publish this Team Create world.", true)
		return
	if not api.is_logged_in():
		_set_games_status("Sign in before publishing.", true)
		_start_auth()
		return
	if not api.can_publish():
		_set_games_status("This account is not allowed to publish games.", true)
		return
	_ensure_changes_confirm()
	_changes_game = game
	_changes_confirm.dialog_text = "Replace the published world of \"" + \
			str(game.get("name", "this game")) + "\" with the world open in the editor?"
	_changes_confirm.popup_centered(Vector2i(460, 170))
	_changes_confirm.get_ok_button().text = "Publish Changes"

func _ensure_changes_confirm() -> void:
	if _changes_confirm != null:
		return
	_changes_confirm = ConfirmationDialog.new()
	_changes_confirm.title = "Publish Changes"
	_changes_confirm.ok_button_text = "Publish Changes"
	_changes_confirm.cancel_button_text = "Cancel"
	_changes_confirm.confirmed.connect(_do_publish_changes)
	add_child(_changes_confirm)

func _do_publish_changes() -> void:
	var game := _changes_game
	if game.is_empty():
		return
	var game_name := str(game.get("name", "")).strip_edges()
	if game_name.length() < 3:
		_set_games_status("The game name is too short.", true)
		return
	var world_path := _write_current_world()
	if world_path.is_empty():
		_set_games_status("Could not pack the current world.", true)
		return
	_set_games_status("Uploading changes to \"" + game_name + "\"…")
	api.edit_game(str(game.get("_id", "")), game_name,
			str(game.get("description", "")), "", [], world_path)


# -------------------------------------------------------- создание проекта ---

func _open_new_game() -> void:
	_ensure_new_window()
	_new_name.text = "My Game"
	_new_window.popup_centered(Vector2i(480, 300))

func _ensure_new_window() -> void:
	if _new_window != null:
		return
	_new_window = Window.new()
	_new_window.title = "New Game"
	_new_window.size = Vector2i(480, 300)
	_new_window.min_size = Vector2i(400, 260)
	_new_window.visible = false
	add_child(_new_window)

	var root := PanelContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	_new_window.add_child(root)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	root.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	margin.add_child(column)

	column.add_child(_make_label("Create a new local project", 15, Color(0.95, 0.95, 0.95)))
	var hint := _make_label("A blank project is saved to your projects folder and opened in the editor.",
			10, Color(0.65, 0.65, 0.65))
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(hint)

	var name_label := _make_label("Project name", 11, Color(0.8, 0.8, 0.8))
	column.add_child(name_label)
	_new_name = LineEdit.new()
	_new_name.custom_minimum_size = Vector2(0, 28)
	_new_name.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	_new_name.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	_new_name.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	column.add_child(_new_name)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(spacer)

	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_theme_constant_override("separation", 8)
	var cancel := _make_button("Cancel", false)
	cancel.pressed.connect(func(): _new_window.hide())
	actions.add_child(cancel)
	var create := _make_button("Create Game", true)
	create.pressed.connect(_create_blank_project)
	actions.add_child(create)
	column.add_child(actions)

func _create_blank_project() -> void:
	var project_name := _safe_project_name(_new_name.text.strip_edges())
	if editor == null or editor.project_manager == null:
		_set_games_status("Project manager is not ready.", true)
		return
	var dir := "user://projects/"
	DirAccess.make_dir_recursive_absolute(dir)
	var candidate := project_name
	var n := 2
	while FileAccess.file_exists(dir + candidate + ".mbproj"):
		candidate = project_name + " " + str(n)
		n += 1
	if not editor.project_manager.create_new_project(candidate, dir):
		_set_games_status("Could not create the project file.", true)
		return
	_new_window.hide()
	window.hide()

func _safe_project_name(value: String) -> String:
	var out := ""
	for ch in value:
		if ch.is_valid_identifier() or ch == " " or ch == "-" or ch == "_":
			out += ch
	out = out.strip_edges()
	return out if not out.is_empty() else "My Game"

# ------------------------------------------------------------ публикация ---

func _open_publish() -> void:
	if editor != null and editor.has_method("is_team_guest") and bool(editor.is_team_guest()):
		_set_games_status("Only the owner can publish this Team Create world.", true)
		return
	if not api.is_logged_in():
		_set_games_status("Sign in before publishing.", true)
		_start_auth()
		return
	if not api.can_publish():
		_set_games_status("This account is not allowed to publish games.", true)
		return
	_ensure_publish_window()
	var project_name := "My Game"
	if editor != null and editor.project_manager != null:
		var data = editor.project_manager.current_project_data
		if data is Dictionary:
			project_name = str(data.get("meta", {}).get("name", project_name))
	_publish_name.text = project_name
	_publish_description.text = ""
	_publish_status.text = ""
	_publish_submit.disabled = false
	_publish_submit.text = "Submit for moderation"
	_publish_cover_path = ""
	_publish_cover.texture = null
	_publish_screenshots.clear()
	_refresh_screenshots(false)
	window.hide()
	# Снимок делаем при скрытой студии: иначе её окно попадёт в обложку.
	await get_tree().create_timer(0.12).timeout
	await _capture_cover()
	window.show()
	window.grab_focus()
	_publish_window.popup_centered(Vector2i(640, 700))

func _ensure_publish_window() -> void:
	if _publish_window != null:
		return
	_publish_window = Window.new()
	_publish_window.title = "Publish Game"
	_publish_window.size = Vector2i(640, 700)
	_publish_window.min_size = Vector2i(520, 560)
	_publish_window.visible = false
	add_child(_publish_window)

	var root := PanelContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	_publish_window.add_child(root)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	root.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	margin.add_child(column)

	column.add_child(_make_label("Publish the current world", 15, Color(0.95, 0.95, 0.95)))
	var hint := _make_label("The editor packs the open world as .mbproj and sends it for moderation. " +
			"Blocks, models, scripts and lighting are included.", 10, Color(0.65, 0.65, 0.65))
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(hint)

	column.add_child(_make_label("Name", 11, Color(0.8, 0.8, 0.8)))
	_publish_name = _make_line_edit("Game name")
	column.add_child(_publish_name)

	column.add_child(_make_label("Description", 11, Color(0.8, 0.8, 0.8)))
	_publish_description = TextEdit.new()
	_publish_description.custom_minimum_size = Vector2(0, 100)
	_publish_description.placeholder_text = "What is the game about? How do players play it?"
	_publish_description.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	_publish_description.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	_publish_description.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	column.add_child(_publish_description)

	var cover_row := HBoxContainer.new()
	cover_row.add_theme_constant_override("separation", 8)
	_publish_cover = TextureRect.new()
	_publish_cover.custom_minimum_size = Vector2(220, 124)
	_publish_cover.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_publish_cover.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_publish_cover.clip_contents = true
	cover_row.add_child(_publish_cover)
	var cover_buttons := VBoxContainer.new()
	cover_buttons.add_theme_constant_override("separation", 4)
	var capture := _make_button("Capture viewport", false)
	capture.pressed.connect(_capture_cover)
	cover_buttons.add_child(capture)
	var choose := _make_button("Choose image…", false)
	choose.pressed.connect(_choose_cover)
	cover_buttons.add_child(choose)
	cover_buttons.add_child(_make_label("Cover / icon on the site", 9, Color(0.6, 0.6, 0.6)))
	cover_row.add_child(cover_buttons)
	column.add_child(cover_row)

	column.add_child(_make_label("Screenshots (up to 6)", 11, Color(0.8, 0.8, 0.8)))
	var shots_scroll := ScrollContainer.new()
	shots_scroll.custom_minimum_size = Vector2(0, 74)
	shots_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	shots_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(shots_scroll)
	_publish_shots_box = HBoxContainer.new()
	_publish_shots_box.add_theme_constant_override("separation", 6)
	shots_scroll.add_child(_publish_shots_box)
	var add_shots := _make_button("Add screenshots…", false)
	add_shots.pressed.connect(func(): _choose_screenshots(false))
	column.add_child(add_shots)

	_publish_status = _make_label("", 10, Color(0.9, 0.45, 0.4))
	_publish_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_publish_status)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(spacer)

	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_theme_constant_override("separation", 8)
	var cancel := _make_button("Cancel", false)
	cancel.pressed.connect(func(): _publish_window.hide())
	actions.add_child(cancel)
	_publish_submit = _make_button("Submit for moderation", true)
	_publish_submit.pressed.connect(_submit_publish)
	actions.add_child(_publish_submit)
	column.add_child(actions)

func _submit_publish() -> void:
	var game_name := _publish_name.text.strip_edges()
	var description := _publish_description.text.strip_edges()
	if description.length() > 2000:
		description = description.substr(0, 2000)
	if game_name.length() < 3:
		_publish_status.text = "Enter a game name (at least 3 characters)."
		return
	if not api.can_publish():
		_publish_status.text = "This account is not allowed to publish games."
		return
	var world_path := _write_current_world()
	if world_path.is_empty():
		_publish_status.text = "Could not pack the current world."
		return
	_publish_submit.disabled = true
	_publish_submit.text = "Uploading…"
	_publish_status.text = "Uploading the world and cover…"
	_publish_status.add_theme_color_override("font_color", Color(0.75, 0.75, 0.75))
	api.submit_game(game_name, description, world_path, _publish_cover_path, _publish_screenshots)

# File -> Save Project: облачное сохранение без публикации. Локальный файл
# уже записан редактором; сюда приходит его путь и имя проекта. Первый раз
# создаётся черновик, дальше обновляется тот же самый.
func save_project_to_server(project_name: String, project_path: String) -> void:
	if api == null or editor == null:
		return
	if not api.is_logged_in():
		server_save_finished.emit("Project saved locally. Sign in to Studio to save it on the server.", false)
		return
	var game_name := project_name.strip_edges()
	if game_name.length() < 3:
		game_name = (game_name + " Project").strip_edges()
	if game_name.length() < 3:
		game_name = "Untitled Project"
	var world_path := _write_current_world()
	if world_path.is_empty():
		server_save_finished.emit("Could not pack the current world.", false)
		return
	var draft_id := ""
	if api.has_method("draft_id_for"):
		draft_id = str(api.draft_id_for(project_path))
	var copy_of := ""
	if draft_id.is_empty() and api.has_method("source_game_id_for"):
		copy_of = str(api.source_game_id_for(project_path))
	_pending_draft_path = project_path
	api.save_project_draft(draft_id, game_name, "", world_path, copy_of)

func _write_current_world() -> String:
	if editor == null or not editor.has_method("collect_project_data"):
		return ""
	var data: Dictionary = editor.collect_project_data()
	if data.is_empty():
		return ""
	var dir := "user://studio_upload"
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir + "/world.mbproj"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return ""
	file.store_string(JSON.stringify(data, "\t"))
	file.close()
	return path

func _capture_cover() -> void:
	if editor == null or not editor.has_method("capture_studio_cover"):
		return
	var dir := "user://studio_upload"
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir + "/cover.png"
	await editor.capture_studio_cover(path)
	if not FileAccess.file_exists(path):
		return
	_publish_cover_path = path
	_set_cover_texture(path, _publish_cover)
	if _edit_window != null and _edit_window.visible:
		_edit_cover_path = path
		_set_cover_texture(path, _edit_cover)

func _choose_cover() -> void:
	_ensure_cover_dialog()
	_cover_dialog.popup_centered_ratio(0.6)

func _ensure_cover_dialog() -> void:
	if _cover_dialog != null:
		return
	_cover_dialog = FileDialog.new()
	_cover_dialog.title = "Choose a cover image"
	_cover_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_cover_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_cover_dialog.add_filter("*.png,*.jpg,*.jpeg,*.webp", "Images")
	_cover_dialog.file_selected.connect(_on_cover_selected)
	add_child(_cover_dialog)

func _on_cover_selected(path: String) -> void:
	_publish_cover_path = path
	if _publish_cover != null:
		_set_cover_texture(path, _publish_cover)
	if _edit_window != null and _edit_window.visible:
		_edit_cover_path = path
		_set_cover_texture(path, _edit_cover)

func _set_cover_texture(path: String, target: TextureRect) -> void:
	if target == null:
		return
	var image := Image.load_from_file(path)
	if image != null and not image.is_empty():
		target.texture = ImageTexture.create_from_image(image)

# --------------------------------------------------- скриншоты игры ----------

func _shot_list(for_edit: bool) -> Array:
	return _edit_screenshots if for_edit else _publish_screenshots

func _shot_box(for_edit: bool) -> HBoxContainer:
	return _edit_shots_box if for_edit else _publish_shots_box

func _choose_screenshots(for_edit: bool) -> void:
	_shot_target_edit = for_edit
	_ensure_shot_dialog()
	_shot_dialog.popup_centered_ratio(0.6)

func _ensure_shot_dialog() -> void:
	if _shot_dialog != null:
		return
	_shot_dialog = FileDialog.new()
	_shot_dialog.title = "Add screenshots"
	_shot_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILES
	_shot_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_shot_dialog.add_filter("*.png,*.jpg,*.jpeg,*.webp", "Images")
	_shot_dialog.files_selected.connect(_on_screenshots_selected)
	add_child(_shot_dialog)

func _on_screenshots_selected(paths: PackedStringArray) -> void:
	var list := _shot_list(_shot_target_edit)
	var added := 0
	for path in paths:
		if list.size() >= 6:
			break
		if list.has(path):
			continue
		# Сервер принимает изображения до 3 МБ; проверяем заранее, чтобы не
		# гонять десятки мегабайт по сети ради ошибки.
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			continue
		var size := file.get_length()
		file.close()
		if size > 3 * 1024 * 1024:
			_set_shot_status(_shot_target_edit, path.get_file() + " is larger than 3 MB.")
			continue
		list.append(path)
		added += 1
	if list.size() >= 6 and added == 0:
		_set_shot_status(_shot_target_edit, "At most 6 screenshots are allowed.")
	_refresh_screenshots(_shot_target_edit)

func _set_shot_status(for_edit: bool, text: String) -> void:
	var label := _edit_status if for_edit else _publish_status
	if label != null:
		label.text = text
		label.add_theme_color_override("font_color", Color(0.9, 0.45, 0.4))

func _remove_screenshot(path: String, for_edit: bool) -> void:
	var list := _shot_list(for_edit)
	list.erase(path)
	_refresh_screenshots(for_edit)

func _refresh_screenshots(for_edit: bool) -> void:
	var box := _shot_box(for_edit)
	if box == null:
		return
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()
	var list := _shot_list(for_edit)
	for path in list:
		box.add_child(_make_shot_cell(str(path), for_edit))

func _make_shot_cell(path: String, for_edit: bool) -> Control:
	var cell := Control.new()
	cell.custom_minimum_size = Vector2(110, 62)
	var thumb := TextureRect.new()
	thumb.set_anchors_preset(Control.PRESET_FULL_RECT)
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	thumb.clip_contents = true
	var image := Image.load_from_file(path)
	if image != null and not image.is_empty():
		if image.get_width() > 480:
			var width := 480
			var height := maxi(1, int(float(image.get_height()) * float(width) / float(image.get_width())))
			image.resize(width, height, Image.INTERPOLATE_BILINEAR)
		thumb.texture = ImageTexture.create_from_image(image)
	cell.add_child(thumb)

	var remove := _make_button("×", false)
	remove.custom_minimum_size = Vector2(22, 22)
	remove.size = Vector2(22, 22)
	remove.position = Vector2(86, 2)
	remove.tooltip_text = "Remove screenshot"
	remove.pressed.connect(func(): _remove_screenshot(path, for_edit))
	cell.add_child(remove)
	return cell

# -------------------------------------------------------- настройки игры ---

func _open_edit(game: Dictionary) -> void:
	_ensure_edit_window()
	_edit_game = game
	_edit_id = str(game.get("_id", ""))
	_edit_name.text = str(game.get("name", ""))
	_edit_description.text = str(game.get("description", ""))
	_edit_status.text = ""
	_edit_save.disabled = false
	_edit_save.text = "Save Changes"
	_edit_publish.disabled = false
	_edit_publish.text = "Publish Changes"
	_edit_cover_path = ""
	_edit_cover.texture = _placeholder_texture(str(game.get("name", "?")))
	_edit_screenshots.clear()
	_refresh_screenshots(true)
	var image_url := _absolute_url(str(game.get("imageUrl", "")))
	if not image_url.is_empty():
		_load_thumbnail(image_url, _edit_cover)
	_edit_window.popup_centered(Vector2i(600, 680))

func _ensure_edit_window() -> void:
	if _edit_window != null:
		return
	_edit_window = Window.new()
	_edit_window.title = "Game Settings"
	_edit_window.size = Vector2i(600, 680)
	_edit_window.min_size = Vector2i(480, 520)
	_edit_window.visible = false
	add_child(_edit_window)

	var root := PanelContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	_edit_window.add_child(root)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	root.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	margin.add_child(column)

	column.add_child(_make_label("Game settings", 15, Color(0.95, 0.95, 0.95)))
	var hint := _make_label("Changes apply to the site card. The uploaded world stays the same; " +
			"use Open on the game card to load it back into the editor.", 10, Color(0.65, 0.65, 0.65))
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(hint)

	column.add_child(_make_label("Name", 11, Color(0.8, 0.8, 0.8)))
	_edit_name = _make_line_edit("Game name")
	column.add_child(_edit_name)

	column.add_child(_make_label("Description", 11, Color(0.8, 0.8, 0.8)))
	_edit_description = TextEdit.new()
	_edit_description.custom_minimum_size = Vector2(0, 120)
	_edit_description.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	_edit_description.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	_edit_description.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	column.add_child(_edit_description)

	var cover_row := HBoxContainer.new()
	cover_row.add_theme_constant_override("separation", 8)
	_edit_cover = TextureRect.new()
	_edit_cover.custom_minimum_size = Vector2(220, 124)
	_edit_cover.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_edit_cover.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_edit_cover.clip_contents = true
	cover_row.add_child(_edit_cover)
	var cover_buttons := VBoxContainer.new()
	cover_buttons.add_theme_constant_override("separation", 4)
	var capture := _make_button("Capture viewport", false)
	capture.pressed.connect(_capture_cover)
	cover_buttons.add_child(capture)
	var choose := _make_button("Choose image…", false)
	choose.pressed.connect(_choose_cover)
	cover_buttons.add_child(choose)
	cover_buttons.add_child(_make_label("New cover / icon (optional)", 9, Color(0.6, 0.6, 0.6)))
	cover_row.add_child(cover_buttons)
	column.add_child(cover_row)

	column.add_child(_make_label("Screenshots (up to 6)", 11, Color(0.8, 0.8, 0.8)))
	var shots_hint := _make_label("Adding new screenshots replaces the current set on the site.",
			9, Color(0.6, 0.6, 0.6))
	shots_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(shots_hint)
	var shots_scroll := ScrollContainer.new()
	shots_scroll.custom_minimum_size = Vector2(0, 74)
	shots_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	shots_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(shots_scroll)
	_edit_shots_box = HBoxContainer.new()
	_edit_shots_box.add_theme_constant_override("separation", 6)
	shots_scroll.add_child(_edit_shots_box)
	var edit_add_shots := _make_button("Add screenshots…", false)
	edit_add_shots.pressed.connect(func(): _choose_screenshots(true))
	column.add_child(edit_add_shots)

	_edit_status = _make_label("", 10, Color(0.9, 0.45, 0.4))
	_edit_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_edit_status)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(spacer)

	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_theme_constant_override("separation", 8)
	var cancel := _make_button("Cancel", false)
	cancel.pressed.connect(func(): _edit_window.hide())
	actions.add_child(cancel)
	_edit_publish = _make_button("Publish Changes", false)
	_edit_publish.tooltip_text = "Save settings and upload the current editor world"
	_edit_publish.pressed.connect(_publish_edit_changes)
	actions.add_child(_edit_publish)
	_edit_save = _make_button("Save Changes", true)
	_edit_save.pressed.connect(_save_edit)
	actions.add_child(_edit_save)
	column.add_child(actions)

func _save_edit() -> void:
	var game_name := _edit_name.text.strip_edges()
	if game_name.length() < 3:
		_edit_status.text = "Enter a game name (at least 3 characters)."
		return
	_edit_save.disabled = true
	_edit_save.text = "Saving…"
	_edit_status.text = "Saving…"
	_edit_status.add_theme_color_override("font_color", Color(0.75, 0.75, 0.75))
	api.edit_game(_edit_id, game_name, _edit_description.text.strip_edges(), _edit_cover_path, _edit_screenshots)

# «Publish Changes»: сохранить настройки И заменить мир опубликованной игры
# текущим миром редактора.
func _publish_edit_changes() -> void:
	if editor != null and editor.has_method("is_team_guest") and bool(editor.is_team_guest()):
		_edit_status.text = "Only the owner can publish this Team Create world."
		_edit_status.add_theme_color_override("font_color", Color(0.9, 0.45, 0.4))
		return
	var game_name := _edit_name.text.strip_edges()
	if game_name.length() < 3:
		_edit_status.text = "Enter a game name (at least 3 characters)."
		_edit_status.add_theme_color_override("font_color", Color(0.9, 0.45, 0.4))
		return
	var world_path := _write_current_world()
	if world_path.is_empty():
		_edit_status.text = "Could not pack the current world."
		_edit_status.add_theme_color_override("font_color", Color(0.9, 0.45, 0.4))
		return
	_edit_save.disabled = true
	_edit_publish.disabled = true
	_edit_publish.text = "Uploading…"
	_edit_status.text = "Uploading the world and settings…"
	_edit_status.add_theme_color_override("font_color", Color(0.75, 0.75, 0.75))
	api.edit_game(_edit_id, game_name, _edit_description.text.strip_edges(),
			_edit_cover_path, _edit_screenshots, world_path)

# --------------------------------------------------------- обложки/миниатюры ---

func _load_thumbnail(url: String, target: TextureRect) -> void:
	if _thumb_cache.has(url):
		target.texture = _thumb_cache[url]
		return
	if _thumb_pending.has(url):
		var waiting: Array = _thumb_pending[url]
		if not waiting.has(target):
			waiting.append(target)
		return
	_thumb_pending[url] = [target]
	var http := HTTPRequest.new()
	http.timeout = 20.0
	add_child(http)
	http.request_completed.connect(_on_thumb_completed.bind(url, http))
	if http.request(url) != OK:
		http.queue_free()
		_thumb_pending.erase(url)

func _on_thumb_completed(result: int, response_code: int, _headers: PackedStringArray,
		body: PackedByteArray, url: String, http: HTTPRequest) -> void:
	if is_instance_valid(http):
		http.queue_free()
	var targets: Array = _thumb_pending.get(url, [])
	_thumb_pending.erase(url)
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		return
	var image := _image_from_bytes(body)
	if image == null or image.is_empty():
		return
	# Кэш миниатюр живёт всё время работы студии и может разрастись, если
	# листать сотни игр. 120 обложек хватает на любой разумный экран.
	if _thumb_cache.size() > 120:
		_thumb_cache.clear()
	var texture := ImageTexture.create_from_image(image)
	_thumb_cache[url] = texture
	for target in targets:
		if is_instance_valid(target):
			target.texture = texture

func _image_from_bytes(bytes: PackedByteArray) -> Image:
	var image := Image.new()
	if image.load_png_from_buffer(bytes) == OK:
		return image
	if image.load_jpg_from_buffer(bytes) == OK:
		return image
	if image.load_webp_from_buffer(bytes) == OK:
		return image
	return null

func _placeholder_texture(seed_text: String) -> Texture2D:
	var hue := float(abs(seed_text.hash()) % 360) / 360.0
	var color := Color.from_hsv(hue, 0.42, 0.5, 1.0)
	var image := Image.create(32, 18, false, Image.FORMAT_RGB8)
	image.fill(color)
	for y in 18:
		for x in 32:
			var shade := 0.88 + 0.12 * float(y) / 18.0
			image.set_pixel(x, y, Color(color.r * shade, color.g * shade, color.b * shade))
	return ImageTexture.create_from_image(image)

func _absolute_url(path: String) -> String:
	if path.is_empty():
		return ""
	if path.begins_with("http://") or path.begins_with("https://"):
		return path
	if path.begins_with("/"):
		return api.site_url + path
	return api.site_url + "/" + path

# ------------------------------------------------------------- утилиты -----

func _make_label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label

func _make_button(text: String, primary: bool) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(0, 26)
	btn.add_theme_stylebox_override("normal",
			Stylesheet.button_normal() if not primary else _primary_style(false))
	btn.add_theme_stylebox_override("hover",
			Stylesheet.button_hover() if not primary else _primary_style(true))
	btn.add_theme_stylebox_override("pressed",
			Stylesheet.button_pressed() if not primary else _primary_style(false))
	btn.add_theme_stylebox_override("focus",
			Stylesheet.button_normal() if not primary else _primary_style(false))
	btn.add_theme_color_override("font_color", Color(1, 1, 1) if primary else Stylesheet.BUTTON_TEXT)
	btn.add_theme_color_override("font_hover_color", Color(1, 1, 1))
	btn.add_theme_color_override("font_pressed_color", Color(1, 1, 1))
	btn.add_theme_font_size_override("font_size", 11)
	return btn

func _primary_style(hover: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.20, 0.48, 0.26) if not hover else Color(0.25, 0.58, 0.32)
	sb.border_color = Color(0.35, 0.72, 0.42)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(0)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	return sb

func _card_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.09, 0.09, 0.10)
	sb.border_color = Color(0.18, 0.18, 0.19)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(0)
	return sb

func _make_line_edit(placeholder: String) -> LineEdit:
	var line := LineEdit.new()
	line.placeholder_text = placeholder
	line.custom_minimum_size = Vector2(0, 28)
	line.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	line.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	line.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	return line
