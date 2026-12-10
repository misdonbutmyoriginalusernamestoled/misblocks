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

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var column := UiKit.make_box(14)
	column.alignment = BoxContainer.ALIGNMENT_CENTER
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
	_detail.custom_minimum_size = Vector2(420, 0)
	column.add_child(_detail)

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
	column.add_child(_buttons)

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

# ---------------------------------------------------------------- старт

func _boot() -> void:
	if session == null or _busy:
		return
	_busy = true
	_set_status("Starting…", "")
	_buttons.visible = false
	if _bar_track != null:
		_bar_track.visible = true
	_start_bar_animation()
	# Ссылка Play! несёт одноразовый код: меняем его на сессию. Своего экрана
	# логина у клиента нет — вход происходит на сайте.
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

# Клиент не играет гостем: вход только через сайт. Здесь — экран ожидания
# входа, а не автозапуск мира.
func _require_sign_in() -> void:
	_busy = false
	_close_bar()
	_set_status("Sign in to play", "Open misblocks.ru, sign in, then press Play! on a game.")
	if _detail != null:
		_detail.add_theme_color_override("font_color", Color(0.62, 0.72, 0.64))
	print("🎮 Client: no account session — waiting for sign-in on the site")
	_retry_button.visible = true
	_site_button.visible = true
	_buttons.visible = true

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
	if session != null:
		session.apply_login(data)
	_busy = false
	_after_account()

func _on_login_fail(message: String) -> void:
	_fail("Could not sign in.", message)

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
	_set_status("Ready to play", "Signed in as " + nick + ". Choose a game on misblocks.ru and press Play!.")
	if _detail != null:
		_detail.add_theme_color_override("font_color", Color(0.62, 0.72, 0.64))
	_retry_button.visible = false
	_site_button.visible = true
	_buttons.visible = true
