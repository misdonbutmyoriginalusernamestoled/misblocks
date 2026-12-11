extends Control

# ==================== Client.gd ====================
# Загрузочный экран клиента (client/Client.tscn).
#
# Главного меню у клиента больше нет: вход, host/join и выход живут в игровом
# меню по Esc (client/GameMenu.gd). Этот экран нужен только на время старта:
#   1) помечает сессию как клиентскую (GameRoot по этому флагу включает чат,
#      список игроков и облик персонажа);
#   2) восстанавливает сессию по сохранённому токену;
#   3) если пришла ссылка misblocks://play?id=… — скачивает игру;
#   4) переключает сцену на Game.tscn.
#
# Любая ошибка не запирает игрока: показываем сообщение и кнопки «Retry» и
# «Open misblocks.ru». Гостевого режима нет: без аккаунта игра не начинается.

const UiKit = preload("res://client/ClientUiKit.gd")
const ClientApiScript = preload("res://client/ClientApi.gd")
const SettingsScript = preload("res://Settings.gd")
const UIScaleUtil = preload("res://UIScale.gd")
const StylesheetScript = preload("res://Stylesheet.gd")

const UI_SCALE_VALUES := [-1.0, 1.0, 1.25, 1.5, 1.75, 2.0]
const UI_SCALE_NAMES := ["Auto (system)", "100%", "125%", "150%", "175%", "200%"]

var api = null
var session = null

var _status: Label
var _detail: Label
var _buttons: HBoxContainer
var _retry_button: Button
var _site_button: Button
var _bar_fill: ColorRect
var _bar_track: Control
var _bar_tween: Tween
var _game_title := ""
var _busy := false

# Домашний экран: поиск мест и настройки. Поиск требует входа — без аккаунта
# клиент не играет и не показывает список.
var _home_panel: VBoxContainer
var _search_edit: LineEdit
var _search_button: Button
var _search_results: VBoxContainer
var _search_status: Label
var _sessions_list: VBoxContainer
var _friends_list: VBoxContainer
var _home_status: Label
var _join_code_edit: LineEdit
var _home_timer: Timer
var _login_panel: VBoxContainer
var _login_name: LineEdit
var _login_pass: LineEdit
var _login_button: Button
var _login_status: Label
var _settings_layer: Control
var _settings_panel: PanelContainer

func _ready() -> void:
	session = get_node_or_null("/root/ClientSession")
	if session == null:
		push_error("Client: autoload ClientSession is missing")
	else:
		# Клиент — это не только сборка с фичей "client": при запуске
		# client/Client.tscn из редактора фичи нет, и раньше из-за этого
		# молчали чат, список игроков и облик персонажа.
		session.client_mode = true
	api = ClientApiScript.new()
	api.name = "ClientApi"
	add_child(api)
	api.login_succeeded.connect(_on_login_ok)
	api.login_failed.connect(_on_login_fail)
	api.profile_loaded.connect(_on_profile_ok)
	api.profile_failed.connect(_on_profile_fail)
	api.game_loaded.connect(_on_game_loaded)
	api.game_failed.connect(_on_game_failed)
	api.games_found.connect(_on_games_found)
	api.games_failed.connect(_on_games_failed)
	api.home_loaded.connect(_on_home_loaded)
	api.home_failed.connect(_on_home_failed)
	api.world_downloaded.connect(_on_world_ready)
	api.world_failed.connect(_on_world_failed)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	print("🎮 Client build: ", session.CLIENT_BUILD if session != null else "?")
	DisplayServer.window_set_title("MisBlocks Client " + str(session.CLIENT_BUILD if session != null else ""))
	_build_ui()
	UIScaleUtil.apply(self, SettingsScript.get_ui_content_scale())
	# Rich Presence стартует именно отсюда: в редакторе и headless клиент
	# этот экран не открывает, поэтому там Discord не трогается.
	var presence = get_node_or_null("/root/DiscordPresence")
	if presence != null and presence.has_method("start"):
		presence.start()
		presence.set_menu()
	_boot.call_deferred()

func _exit_tree() -> void:
	if api != null and is_instance_valid(api):
		api.cancel()

# ---------------------------------------------------------------- экран

func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.02, 0.06, 0.035)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	# Экран должен прокручиваться: на телефоне в альбомной ориентации
	# домашний блок с поиском выше видимой области, и без скролла часть
	# кнопок просто обрезалась.
	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	add_child(scroll)

	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.custom_minimum_size = Vector2(0, maxf(0.0, get_viewport_rect().size.y - 24.0))
	scroll.add_child(center)

	var column := UiKit.make_box(14)
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.custom_minimum_size = Vector2(
			minf(440.0, maxf(280.0, get_viewport_rect().size.x - 36.0)), 0)
	center.add_child(column)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 12)
	var logo := TextureRect.new()
	var texture = load("res://misc/MisBlocksPic.png")
	if texture is Texture2D:
		logo.texture = texture
	logo.custom_minimum_size = Vector2(64, 64)
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(logo)
	var titles := UiKit.make_box(0)
	titles.alignment = BoxContainer.ALIGNMENT_CENTER
	titles.add_child(UiKit.make_title("MisBlocks", 26))
	titles.add_child(UiKit.make_label("Create and be inspired!", 11))
	row.add_child(titles)
	column.add_child(row)

	_status = UiKit.make_label("Starting…", 13, Color(0.85, 0.9, 0.85))
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_status)

	# Полоска прогресса: заполняется по мере загрузки и обязательно доходит
	# до конца перед сменой сцены, чтобы не казалось, что загрузка зависла.
	_bar_track = Control.new()
	_bar_track.custom_minimum_size = Vector2(280, 6)
	_bar_track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var track_bg := ColorRect.new()
	track_bg.color = Color(0.12, 0.2, 0.14)
	track_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	track_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar_track.add_child(track_bg)
	_bar_fill = ColorRect.new()
	_bar_fill.color = Color(0.35, 0.72, 0.4)
	_bar_fill.position = Vector2.ZERO
	_bar_fill.size = Vector2(0, 6)
	_bar_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar_track.add_child(_bar_fill)
	column.add_child(_bar_track)

	_detail = UiKit.make_label("", 11, Color(0.9, 0.6, 0.5))
	_detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail.custom_minimum_size = Vector2(0, 0)
	column.add_child(_detail)

	_home_panel = _make_home_panel()
	_home_panel.visible = false
	column.add_child(_home_panel)

	_login_panel = _make_login_panel()
	_login_panel.visible = false
	column.add_child(_login_panel)

	_buttons = HBoxContainer.new()
	_buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	_buttons.add_theme_constant_override("separation", 10)
	_buttons.visible = false
	_retry_button = UiKit.make_button("Retry", 30)
	_retry_button.pressed.connect(_boot)
	_buttons.add_child(_retry_button)
	_site_button = UiKit.make_button("Open misblocks.ru", 30)
	_site_button.pressed.connect(_open_site)
	_buttons.add_child(_site_button)
	var settings_button := UiKit.make_button("Settings", 30)
	settings_button.pressed.connect(_open_settings)
	_buttons.add_child(settings_button)
	column.add_child(_buttons)

	_home_timer = Timer.new()
	_home_timer.wait_time = 15.0
	_home_timer.one_shot = false
	_home_timer.timeout.connect(_refresh_home_if_visible)
	add_child(_home_timer)

	_start_bar_animation()

func _start_bar_animation() -> void:
	if _bar_fill == null:
		return
	if _bar_tween != null and _bar_tween.is_valid():
		_bar_tween.kill()
	_bar_fill.size.x = 0
	# Заполняется до конца за время загрузки; _finish_bar() гарантирует
	# полный край прямо перед переходом в игру.
	_bar_tween = create_tween()
	_bar_tween.tween_property(_bar_fill, "size:x", 280.0, 3.0) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

func _finish_bar() -> void:
	if _bar_fill == null or _bar_track == null or not _bar_track.visible:
		return
	if _bar_tween != null and _bar_tween.is_valid():
		_bar_tween.kill()
	var tween := create_tween()
	tween.tween_property(_bar_fill, "size:x", 280.0, 0.22) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	await tween.finished
	await get_tree().create_timer(0.25).timeout

# ---------------------------------------------------------------- вход

# Вход прямо в клиенте. Нужен там, где ссылка misblocks://play не открывает
# приложение (Android): иначе клиент навсегда остаётся на «Sign in to play»,
# а поиск игр так и не появляется.
func _make_login_panel() -> VBoxContainer:
	var box := UiKit.make_box(8)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var caption := UiKit.make_label("Sign in to MisBlocks", 14, Color(0.85, 0.92, 0.85))
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(caption)

	var hint := UiKit.make_label("Use the same account as on misblocks.ru.", 11)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(hint)

	box.add_child(UiKit.make_label("Username", 11))
	_login_name = UiKit.make_edit("Username")
	_login_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_login_name)

	box.add_child(UiKit.make_label("Password", 11))
	_login_pass = UiKit.make_edit("Password", true)
	_login_pass.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_login_pass.text_submitted.connect(func(_text: String) -> void: _try_login())
	box.add_child(_login_pass)

	_login_button = UiKit.make_button("Log In", 32)
	_login_button.pressed.connect(_try_login)
	box.add_child(_login_button)

	_login_status = UiKit.make_label("", 11, Color(0.9, 0.6, 0.5))
	_login_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_login_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_login_status)
	return box

func _try_login() -> void:
	if session == null:
		return
	var nick := _login_name.text.strip_edges() if _login_name != null else ""
	var secret := _login_pass.text if _login_pass != null else ""
	if nick.is_empty() or secret.is_empty():
		_set_login_status("Enter your username and password.", true)
		return
	_login_button.disabled = true
	_set_login_status("Signing in…", false)
	_set_status("Signing in…", "")
	api.login(str(session.site_url), nick, secret)

func _set_login_status(text: String, is_error: bool) -> void:
	if _login_status == null:
		return
	_login_status.text = text
	_login_status.add_theme_color_override("font_color",
			Color(0.9, 0.6, 0.5) if is_error else Color(0.75, 0.78, 0.75))

# ---------------------------------------------------------------- дом

# Домашний экран после входа: небольшой поиск мест и настройки. Это не
# полноценное меню — только то, что нужно, чтобы запустить игру без сайта.
func _make_home_panel() -> VBoxContainer:
	var box := UiKit.make_box(8)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var caption := UiKit.make_label("Play a place", 14, Color(0.85, 0.92, 0.85))
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(caption)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_search_edit = UiKit.make_edit("Search places...")
	_search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_edit.text_submitted.connect(func(_text: String) -> void: _run_search())
	row.add_child(_search_edit)
	_search_button = UiKit.make_button("Search", 30)
	_search_button.pressed.connect(_run_search)
	row.add_child(_search_button)
	box.add_child(row)

	_search_status = UiKit.make_label("", 11)
	_search_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_search_status)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(0, 128)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_search_results = UiKit.make_box(4)
	_search_results.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_search_results)
	box.add_child(scroll)

	box.add_child(UiKit.make_label("Friends", 13, Color(0.8, 0.9, 0.8)))
	_friends_list = UiKit.make_box(4)
	_friends_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_friends_list)

	box.add_child(UiKit.make_label("Live sessions", 13, Color(0.8, 0.9, 0.8)))
	_sessions_list = UiKit.make_box(4)
	_sessions_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_sessions_list)

	box.add_child(UiKit.make_label("Join by code", 13, Color(0.8, 0.9, 0.8)))
	var code_row := HBoxContainer.new()
	code_row.add_theme_constant_override("separation", 8)
	_join_code_edit = UiKit.make_edit("6-character session code")
	_join_code_edit.max_length = 6
	_join_code_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_join_code_edit.text_submitted.connect(func(_text: String) -> void: _join_code_pressed())
	code_row.add_child(_join_code_edit)
	var connect_button := UiKit.make_button("Connect", 30)
	connect_button.pressed.connect(_join_code_pressed)
	code_row.add_child(connect_button)
	box.add_child(code_row)

	_home_status = UiKit.make_label("", 11)
	_home_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_home_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_home_status)
	return box

func _run_search() -> void:
	if session == null or not session.is_signed_in():
		return
	var query := _search_edit.text.strip_edges() if _search_edit != null else ""
	_search_status.remove_theme_color_override("font_color")
	_search_status.text = "Searching…"
	_clear_search_results()
	api.search_games(str(session.site_url), query, str(session.token))

func _on_games_found(games: Array) -> void:
	_clear_search_results()
	var shown := 0
	for item in games:
		if shown >= 8:
			break
		if not (item is Dictionary):
			continue
		var id := str(item.get("_id", ""))
		if id.is_empty():
			continue
		var title := str(item.get("name", "Untitled"))
		var author := str(item.get("author", "unknown"))
		var button := UiKit.make_button(title + " — by " + author, 30)
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.clip_text = true
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.pressed.connect(_launch_game.bind(id, title))
		_search_results.add_child(button)
		shown += 1
	if shown == 0:
		_search_status.text = "No places found."
	else:
		_search_status.text = str(shown) + (" place" if shown == 1 else " places")

func _on_games_failed(message: String) -> void:
	_search_status.text = message
	_search_status.add_theme_color_override("font_color", Color(0.9, 0.6, 0.5))

func _clear_search_results() -> void:
	if _search_results == null:
		return
	for child in _search_results.get_children():
		_search_results.remove_child(child)
		child.queue_free()

# Запуск выбранного места: карточка игры, затем файл мира — так же, как
# делает Play! с сайта. Без входа кнопки поиска не показываются.
func _launch_game(game_id: String, title: String) -> void:
	if session == null or not session.is_signed_in() or game_id.is_empty():
		return
	session.pending_game_id = game_id
	session.pending_join_code = ""
	if _home_timer != null:
		_home_timer.stop()
	_home_panel.visible = false
	_buttons.visible = false
	_busy = true
	_set_status("Opening \"" + title + "\"…", "")
	api.fetch_game(str(session.site_url), game_id, str(session.token))

# ---------------------------------------------------------------- сессии/друзья

func _refresh_home_if_visible() -> void:
	if _busy or (_search_status != null and _search_status.text == "Searching…"):
		return
	if _home_panel != null and _home_panel.visible and session != null and session.is_signed_in():
		_load_home()

func _load_home() -> void:
	if session == null or not session.is_signed_in():
		return
	api.fetch_home(str(session.site_url), str(session.token))

func _on_home_loaded(data: Dictionary) -> void:
	var sessions = data.get("sessions", [])
	var friends = data.get("friends", [])
	_render_sessions(sessions if sessions is Array else [])
	_render_friends(friends if friends is Array else [])
	if _home_status != null:
		_home_status.text = ""

func _on_home_failed(message: String) -> void:
	if _home_status != null:
		_home_status.text = message

func _clear_list(list: VBoxContainer) -> void:
	if list == null:
		return
	for child in list.get_children():
		list.remove_child(child)
		child.queue_free()

func _render_sessions(sessions: Array) -> void:
	_clear_list(_sessions_list)
	if _sessions_list == null:
		return
	if sessions.is_empty():
		_sessions_list.add_child(UiKit.make_label("No live sessions right now.", 11))
		return
	for raw in sessions:
		if not (raw is Dictionary):
			continue
		var item: Dictionary = raw
		var code := str(item.get("code", "")).strip_edges().to_upper()
		if code.is_empty():
			continue
		var host := str(item.get("host", "Player"))
		var game := str(item.get("gameName", "")).strip_edges()
		if game.is_empty():
			game = str(item.get("projectName", "")).strip_edges()
		if game.is_empty():
			game = "a world"
		var players := int(item.get("players", 1))
		var maximum := int(item.get("maxPlayers", 16))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var text := UiKit.make_label(host + " · " + game + "  " + str(players) + "/" + str(maximum), 12)
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text.clip_text = true
		row.add_child(text)
		var join := UiKit.make_button("Join", 28)
		join.pressed.connect(_join_session_code.bind(code))
		row.add_child(join)
		_sessions_list.add_child(row)

func _render_friends(friends: Array) -> void:
	_clear_list(_friends_list)
	if _friends_list == null:
		return
	if friends.is_empty():
		_friends_list.add_child(UiKit.make_label("No friends yet. Add them on the website profile.", 11))
		return
	for raw in friends:
		if not (raw is Dictionary):
			continue
		var friend: Dictionary = raw
		var name := str(friend.get("username", "Player"))
		var online := bool(friend.get("online"))
		var playing := bool(friend.get("playing"))
		var code := str(friend.get("sessionCode", "")).strip_edges().to_upper()
		var game := str(friend.get("gameName", "")).strip_edges()
		var status := "Offline"
		if playing:
			status = "Playing " + (game if not game.is_empty() else "a world")
		elif online:
			status = "Online"
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var text := UiKit.make_label(name + " · " + status, 12,
				Color(0.75, 0.9, 0.75) if online else Color(0.6, 0.6, 0.6))
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text.clip_text = true
		row.add_child(text)
		if playing and not code.is_empty():
			var join := UiKit.make_button("Join", 28)
			join.pressed.connect(_join_session_code.bind(code))
			row.add_child(join)
		_friends_list.add_child(row)

func _join_code_pressed() -> void:
	if _join_code_edit == null:
		return
	_join_session_code(_join_code_edit.text)

# Подключение по коду: адрес хоста и relay спрашивает сайт, поэтому вводить
# IP не нужно. Это и есть «автоподключение» по кнопке Join у друга/сессии.
func _join_session_code(code: String) -> void:
	if session == null or not session.is_signed_in():
		return
	if _busy:
		return
	var clean := code.strip_edges().to_upper()
	var valid := clean.length() == 6
	if valid:
		for i in clean.length():
			var c := clean.unicode_at(i)
			if not ((c >= 48 and c <= 57) or (c >= 65 and c <= 90)):
				valid = false
				break
	if not valid:
		if _home_status != null:
			_home_status.text = "A session code is 6 letters or digits."
		return
	session.pending_join_code = clean
	if _home_timer != null:
		_home_timer.stop()
	_home_panel.visible = false
	if _login_panel != null:
		_login_panel.visible = false
	_buttons.visible = false
	_busy = true
	_set_status("Finding the session…", "Code " + clean)
	if not session.join_resolved.is_connected(_on_join_resolved):
		session.join_resolved.connect(_on_join_resolved, CONNECT_ONE_SHOT)
	if not session.join_failed.is_connected(_on_join_failed):
		session.join_failed.connect(_on_join_failed, CONNECT_ONE_SHOT)
	session.resolve_join(clean)

# ---------------------------------------------------------------- настройки

func _open_settings() -> void:
	if _settings_layer != null and is_instance_valid(_settings_layer):
		return
	_settings_layer = ColorRect.new()
	_settings_layer.color = Color(0, 0, 0, 0.55)
	_settings_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_settings_layer.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_settings_layer)

	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_settings_layer.add_child(scroll)

	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.custom_minimum_size = Vector2(0, maxf(0.0, get_viewport_rect().size.y - 24.0))
	scroll.add_child(center)

	_settings_panel = UiKit.make_panel(int(minf(430.0, maxf(280.0, get_viewport_rect().size.x - 32.0))))
	center.add_child(_settings_panel)

	var box := UiKit.make_box(10)
	_settings_panel.add_child(box)
	box.add_child(UiKit.make_title("Settings", 18))

	# --- звук ---
	box.add_child(UiKit.make_label("Sound", 13, Color(0.8, 0.9, 0.8)))
	var volume_value := UiKit.make_label("", 11)
	var volume := HSlider.new()
	volume.min_value = 0
	volume.max_value = 100
	volume.step = 1
	volume.value = roundf(SettingsScript.get_master_volume() * 100.0)
	volume.custom_minimum_size = Vector2(0, 24)
	volume.add_theme_stylebox_override("slider", UiKit.slider_track())
	volume.add_theme_stylebox_override("grabber_area", UiKit.slider_fill())
	volume.add_theme_stylebox_override("grabber_area_highlight", UiKit.slider_fill())
	volume_value.text = "Master volume: " + str(int(volume.value)) + "%"
	volume.value_changed.connect(func(value: float) -> void:
		SettingsScript.set_master_volume(value / 100.0)
		volume_value.text = "Master volume: " + str(int(value)) + "%")
	box.add_child(volume)
	box.add_child(volume_value)

	# --- масштаб интерфейса ---
	box.add_child(UiKit.make_label("Display", 13, Color(0.8, 0.9, 0.8)))
	var dropdown := OptionButton.new()
	for name in UI_SCALE_NAMES:
		dropdown.add_item(name)
	_style_option(dropdown)
	var chosen := 1
	var saved := float(SettingsScript.ui_scale)
	if saved < 0.0:
		chosen = 0
	else:
		var best := 999.0
		for i in range(1, UI_SCALE_VALUES.size()):
			var distance := absf(float(UI_SCALE_VALUES[i]) - saved)
			if distance < best:
				best = distance
				chosen = i
	dropdown.select(chosen)
	dropdown.item_selected.connect(func(index: int) -> void:
		SettingsScript.set_ui_scale(float(UI_SCALE_VALUES[clampi(index, 0, UI_SCALE_VALUES.size() - 1)]))
		SettingsScript.apply_window_scale(SettingsScript.get_ui_scale())
		UIScaleUtil.apply_windows(get_tree().root, SettingsScript.get_ui_scale()))
	box.add_child(dropdown)

	# --- камера ---
	box.add_child(UiKit.make_label("Camera", 13, Color(0.8, 0.9, 0.8)))
	var sens_value := UiKit.make_label("", 11)
	var sens := HSlider.new()
	sens.min_value = 10
	sens.max_value = 300
	sens.step = 5
	sens.value = roundf(SettingsScript.get_camera_sensitivity() * 100.0)
	sens.custom_minimum_size = Vector2(0, 24)
	sens.add_theme_stylebox_override("slider", UiKit.slider_track())
	sens.add_theme_stylebox_override("grabber_area", UiKit.slider_fill())
	sens.add_theme_stylebox_override("grabber_area_highlight", UiKit.slider_fill())
	sens_value.text = "Sensitivity: " + str(int(sens.value)) + "%"
	sens.value_changed.connect(func(value: float) -> void:
		SettingsScript.set_camera_sensitivity(value / 100.0)
		sens_value.text = "Sensitivity: " + str(int(value)) + "%")
	box.add_child(sens)
	box.add_child(sens_value)

	var invert_x := _check("Invert horizontal axis", SettingsScript.get_camera_invert_x())
	invert_x.toggled.connect(func(on: bool) -> void: SettingsScript.set_camera_invert_x(on))
	box.add_child(invert_x)
	var invert_y := _check("Invert vertical axis", SettingsScript.get_camera_invert_y())
	invert_y.toggled.connect(func(on: bool) -> void: SettingsScript.set_camera_invert_y(on))
	box.add_child(invert_y)

	var discord := _check("Show activity in Discord", SettingsScript.get_discord_presence())
	discord.toggled.connect(func(on: bool) -> void:
		SettingsScript.set_discord_presence(on)
		var presence = get_node_or_null("/root/DiscordPresence")
		if presence != null and presence.has_method("apply_settings"):
			presence.apply_settings())
	box.add_child(discord)

	var close := UiKit.make_button("Close", 32)
	close.pressed.connect(_close_settings)
	box.add_child(close)

func _close_settings() -> void:
	if _settings_layer != null and is_instance_valid(_settings_layer):
		_settings_layer.queue_free()
	_settings_layer = null
	_settings_panel = null

func _check(text: String, is_on: bool) -> CheckBox:
	var box := CheckBox.new()
	box.text = text
	box.button_pressed = is_on
	box.add_theme_color_override("font_color", StylesheetScript.BUTTON_TEXT)
	box.add_theme_color_override("font_hover_color", StylesheetScript.BUTTON_TEXT_HOVER)
	box.add_theme_font_size_override("font_size", 12)
	return box

func _style_option(opt: OptionButton) -> void:
	opt.custom_minimum_size = Vector2(0, 28)
	opt.add_theme_stylebox_override("normal", StylesheetScript.button_normal())
	opt.add_theme_stylebox_override("hover", StylesheetScript.button_hover())
	opt.add_theme_stylebox_override("pressed", StylesheetScript.button_pressed())
	opt.add_theme_stylebox_override("focus", StylesheetScript.button_normal())
	opt.add_theme_color_override("font_color", StylesheetScript.BUTTON_TEXT)
	opt.add_theme_color_override("font_hover_color", StylesheetScript.BUTTON_TEXT_HOVER)
	opt.add_theme_font_size_override("font_size", 12)
	var popup := opt.get_popup()
	if popup != null:
		popup.add_theme_stylebox_override("panel", StylesheetScript.popup_menu_style())
		popup.add_theme_stylebox_override("normal", StylesheetScript.popup_item_normal())
		popup.add_theme_stylebox_override("hover", StylesheetScript.popup_item_hover())
		popup.add_theme_stylebox_override("pressed", StylesheetScript.popup_item_pressed())
		popup.add_theme_stylebox_override("separator", StylesheetScript.popup_separator())
		popup.add_theme_color_override("font_color", StylesheetScript.POPUP_TEXT_COLOR)
		popup.add_theme_color_override("font_hover_color", StylesheetScript.POPUP_TEXT_HOVER)

# ---------------------------------------------------------------- старт

func _boot() -> void:
	if session == null or _busy:
		return
	_busy = true
	_set_status("Starting…", "")
	_buttons.visible = false
	_close_settings()
	if _home_timer != null:
		_home_timer.stop()
	if _home_panel != null:
		_home_panel.visible = false
	if _login_panel != null:
		_login_panel.visible = false
	if _bar_track != null:
		_bar_track.visible = true
	_start_bar_animation()
	# Ссылка Play! несёт одноразовый код: меняем его на сессию. Если ссылки
	# нет, ниже показываем форму входа прямо в клиенте.
	if not str(session.pending_code).is_empty():
		_set_status("Signing in with your MisBlocks account…", "")
		var code := str(session.pending_code)
		session.pending_code = ""
		session.write_log("Play: handshake\n")
		api.handshake(str(session.site_url), code)
		return
	if session.is_signed_in():
		_set_status("Checking the saved session…", "")
		api.fetch_profile(str(session.site_url), str(session.token))
	else:
		session.write_log("Play: no saved account — sign-in required\n")
		_require_sign_in()

# Клиент не играет гостем. На Android ссылка misblocks://play не открывает
# приложение, поэтому форма входа должна быть здесь же.
func _require_sign_in() -> void:
	_busy = false
	_close_bar()
	if _home_timer != null:
		_home_timer.stop()
	if _home_panel != null:
		_home_panel.visible = false
	if _login_panel != null:
		_login_panel.visible = true
	if _login_button != null:
		_login_button.disabled = false
	_set_status("Sign in to play", "Use your MisBlocks account to search and launch games.")
	if _detail != null:
		_detail.add_theme_color_override("font_color", Color(0.62, 0.72, 0.64))
	print("🎮 Client: no account session — sign-in required")
	_retry_button.visible = true
	_site_button.visible = true
	_buttons.visible = true
	if _login_name != null:
		_login_name.grab_focus()

func _open_site() -> void:
	var url := str(session.site_url) if session != null else "https://misblocks.ru"
	OS.shell_open(url)

func _set_status(text: String, detail: String) -> void:
	if _status != null:
		_status.text = text
	if _detail != null:
		_detail.text = detail

func _fail(text: String, detail: String = "") -> void:
	_busy = false
	_close_bar()
	if _home_timer != null:
		_home_timer.stop()
	if _home_panel != null:
		_home_panel.visible = false
	if _login_panel != null:
		_login_panel.visible = false
	if _detail != null:
		_detail.add_theme_color_override("font_color", Color(0.9, 0.6, 0.5))
	_set_status(text, detail)
	_retry_button.visible = true
	_site_button.visible = true
	_buttons.visible = true

func _close_bar() -> void:
	if _bar_track != null:
		_bar_track.visible = false

# ---------------------------------------------------------------- аккаунт

func _on_login_ok(data: Dictionary) -> void:
	if _login_panel != null:
		_login_panel.visible = false
	if _login_button != null:
		_login_button.disabled = false
	_set_login_status("", false)
	if _login_pass != null:
		_login_pass.text = ""
	if session != null:
		session.apply_login(data)
	_busy = false
	_after_account()

func _on_login_fail(message: String) -> void:
	_busy = false
	if _login_panel != null:
		_login_panel.visible = true
	if _login_button != null:
		_login_button.disabled = false
	_set_login_status(message, true)
	_set_status("Could not sign in.", message)
	if _detail != null:
		_detail.add_theme_color_override("font_color", Color(0.9, 0.6, 0.5))

func _on_profile_ok(data: Dictionary) -> void:
	if session != null:
		session.apply_profile(data)
	_busy = false
	_after_account()

func _on_profile_fail(message: String) -> void:
	# Протухший токен: чистим и просим войти заново на сайте. Без гостей.
	if session != null:
		session.token = ""
		session.username = ""
		session.save_config()
	print("🎮 Client: saved session is not valid (", message, ") — sign-in required")
	_busy = false
	_require_sign_in()

# ---------------------------------------------------------------- игра

func _after_account() -> void:
	if session == null:
		_fail("Client session is not available.")
		return
	if not session.is_signed_in():
		# Сюда попадаем, когда в ссылке не было кода и сохранённой сессии нет:
		# игрок запустил клиент без Play! (или на сайте не был залогинен).
		_require_sign_in()
		return

	# misblocks://join?code=… — сначала найдём адрес хоста через сайт.
	if not str(session.pending_join_code).is_empty():
		session.write_log("Join: resolving session %s\n" % str(session.pending_join_code))
		_set_status("Finding the session…", "Code " + str(session.pending_join_code))
		if not session.join_resolved.is_connected(_on_join_resolved):
			session.join_resolved.connect(_on_join_resolved, CONNECT_ONE_SHOT)
		if not session.join_failed.is_connected(_on_join_failed):
			session.join_failed.connect(_on_join_failed, CONNECT_ONE_SHOT)
		session.resolve_join(str(session.pending_join_code))
		return

	if str(session.pending_game_id).is_empty():
		_show_home()
		return
	_set_status("Opening the game…", "")
	api.fetch_game(str(session.site_url), str(session.pending_game_id), str(session.token))

func _on_game_loaded(game: Dictionary) -> void:
	_game_title = str(game.get("name", ""))
	if session != null:
		session.log_play(str(session.pending_game_id), _game_title)
	var file_url := str(game.get("fileUrl", ""))
	if session != null:
		session.write_log("Play: game loaded \"%s\" file=%s\n" % [_game_title, file_url])
	if file_url.is_empty():
		_fail("This game has no world file.", _game_title)
		return
	_set_status("Downloading \"" + _game_title + "\"…", "")
	api.download_world(str(session.site_url), file_url, _world_cache_path())

func _on_game_failed(message: String) -> void:
	if session != null:
		session.write_log("Play: game failed: %s\n" % message)
	_fail("Could not open the game.", message)

func _on_world_ready(path: String) -> void:
	if session != null:
		session.write_log("Play: world ready %s\n" % path)
	# Play! не просто открывает мир: клиент сразу поднимает сетевую сессию и
	# публикует её на сайте. Другие игроки увидят её в списке и смогут
	# подключиться тем же Play! без ручного Host/Join.
	# Web-сборка пока работает без ENet/UDP, поэтому запускает мир локально.
	var host_session := not OS.has_feature("web")
	_enter_game(path, false, host_session)

func _on_world_failed(message: String) -> void:
	if session != null:
		session.write_log("Play: world failed: %s\n" % message)
	_fail("Could not download the game.", message)

func _world_cache_path() -> String:
	var id := str(session.pending_game_id) if session != null else ""
	return "user://worlds/" + id + ".mbproj"

func _on_join_resolved(host: String, port: int, _game_id: String, game_name: String) -> void:
	if session == null:
		return
	session.write_log("Join: session resolved to %s:%d (game \"%s\")\n" % [host, port, game_name])
	session.log_play(_game_id, game_name)
	_busy = false
	session.pending_join_code = ""
	session.mode = "join"
	session.host_ip = host
	session.port = port
	session.save_config()
	_set_status("Joining " + (game_name if not game_name.is_empty() else host) + "…", "")
	_enter_join_game()

func _on_join_failed(message: String) -> void:
	if session != null:
		session.write_log("Join: session resolve failed: %s\n" % message)
	_fail("Could not join the session.", message)

func _enter_join_game() -> void:
	if session == null:
		return
	await _finish_bar()
	CrashGuardGDScript.begin_scene_switch()
	get_tree().change_scene_to_file("res://Game.tscn")

func _enter_game(world_path: String, keep_mode: bool = false,
		host_session: bool = false) -> void:
	if session == null:
		return
	_busy = false
	if not keep_mode:
		session.mode = "host" if host_session else "offline"
	session.world_path = world_path
	# id игры нужен announce_session() для публикации сессии. Чистим его
	# только для обычного офлайн-запуска (не Play!).
	if not host_session:
		session.pending_game_id = ""
	session.save_config()
	await _finish_bar()
	print("🎮 Client: entering the game (world: ",
			world_path if not world_path.is_empty() else "default platform", ")")
	CrashGuardGDScript.begin_scene_switch()
	get_tree().change_scene_to_file("res://Game.tscn")

# Домашний экран вошедшего игрока: клиент открыт, но ничего не запускает,
# пока игрок сам не нажмёт Play! на сайте. Именно сюда ведёт выход из мира.
func _show_home() -> void:
	_busy = false
	_close_bar()
	var presence = get_node_or_null("/root/DiscordPresence")
	if presence != null and presence.has_method("set_menu"):
		presence.set_menu()
	var nick := str(session.username) if session != null else ""
	_set_status("Ready to play", "Signed in as " + nick + ". Search for a place below or press Play! on the site.")
	if _detail != null:
		_detail.add_theme_color_override("font_color", Color(0.62, 0.72, 0.64))
	_retry_button.visible = false
	_site_button.visible = true
	_buttons.visible = true
	if _login_panel != null:
		_login_panel.visible = false
	if _home_panel != null:
		_home_panel.visible = true
		_load_home()
	if _home_timer != null:
		_home_timer.start()
