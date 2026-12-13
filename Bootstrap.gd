extends Node

const SettingsScript = preload("res://Settings.gd")

# ==================== Bootstrap.gd ====================
# Первая сцена приложения: решает, что запускать.
#
# Один проект собирается в два приложения:
#   - редактор (обычный запуск, F5 из Godot) — ui.tscn;
#   - игровой клиент (экспорт с feature "client") — client/Client.tscn.
#
# Особенность Godot: главная сцена в project.godot одна на весь проект, а
# экспорт-пресеты её не переключают. Поэтому главная сцена — крошечный
# загрузчик, а «какое приложение» определяется фичей пресета
# (custom_features="client") или аргументом --client.

func _ready() -> void:
	_apply_montserrat()
	_flatten_default_buttons()
	# Второй экземпляр клиента только передаёт ссылку Play! уже запущенному
	# и выходит. Ему незачем строить окно и менять сцену. Но если передать
	# ссылку не удалось (порт занят чужим процессом), запускаемся как обычно.
	var ipc_session = get_node_or_null("/root/ClientSession")
	if ipc_session != null and ipc_session.has_method("is_forwarding") \
			and bool(ipc_session.is_forwarding()):
		set_process(false)
		if ipc_session.has_signal("forward_failed"):
			ipc_session.forward_failed.connect(_on_forward_failed, CONNECT_ONE_SHOT)
		return
	_start_normal()


func _on_forward_failed() -> void:
	set_process(true)
	_start_normal()

# Дизайн проекта плоский: ни у одной кнопки нет скруглений. В собственных
# панелях стили задаются через Stylesheet, но диалоги (FileDialog,
# ConfirmationDialog) и редко используемые кнопки берут стиль из темы Godot
# по умолчанию — у него углы скруглены. Правим только радиус, не трогая
# отступы и цвета, чтобы вёрстка нигде не поехала.
func _apply_montserrat() -> void:
	# One font for the whole game and editor. The file is also set in
	# project.godot, but applying it to the runtime default theme covers
	# controls created before the project theme is resolved.
	var font = load("res://fonts/Montserrat-SemiBold.ttf")
	if font == null:
		return
	ThemeDB.fallback_font = font
	var theme := ThemeDB.get_default_theme()
	if theme != null:
		theme.default_font = font


func _flatten_default_buttons() -> void:
	var theme := ThemeDB.get_default_theme()
	if theme == null:
		return
	var types := ["Button", "MenuButton", "OptionButton", "CheckButton", "CheckBox"]
	var states := ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]
	for type_name in types:
		for state in states:
			var box := theme.get_stylebox(state, type_name)
			if box is StyleBoxFlat:
				var flat: StyleBoxFlat = box.duplicate()
				flat.set_corner_radius_all(0)
				theme.set_stylebox(state, type_name, flat)


func _start_normal() -> void:
	var ipc_session = get_node_or_null("/root/ClientSession")
	SettingsScript.apply_window_scale(SettingsScript.get_ui_scale())
	_apply_linux_vsync()
	_apply_hidpi_render()
	# Диагностика окружения: видно, какой драйвер, DPI и GPU реально используются.
	var _scr := DisplayServer.window_get_current_screen()
	print("🖥️ Display: ", DisplayServer.get_name(),
			" window=", DisplayServer.window_get_size(),
			" viewport=", get_viewport().get_visible_rect().size,
			" screen=", DisplayServer.screen_get_size(_scr),
			" scale=", DisplayServer.screen_get_scale(_scr),
			" dpi=", DisplayServer.screen_get_dpi(_scr),
			" content=", get_window().content_scale_factor,
			" cs_size=", get_window().content_scale_size,
			" cs_mode=", get_window().content_scale_mode,
			" ui=", SettingsScript.get_ui_scale(),
			" cfg=", SettingsScript._path(),
			" home=", OS.get_environment("HOME"),
			" real_home=", OS.get_environment("SNAP_REAL_HOME"),
			" 3d_scale=", get_viewport().scaling_3d_scale,
			" final=", get_viewport().get_final_transform().get_scale(),
			" screen_xf=", get_viewport().get_screen_transform().get_scale())
	print("🎮 GPU: ", RenderingServer.get_video_adapter_name())
	if ipc_session != null and ipc_session.has_method("write_log"):
		ipc_session.write_log("Display: %s window=%s screen=%s scale=%.2f dpi=%d content=%.2f ui=%.2f gpu=%s log=%s\n" % [
			DisplayServer.get_name(), str(DisplayServer.window_get_size()),
			str(DisplayServer.screen_get_size(_scr)),
			float(DisplayServer.screen_get_scale(_scr)),
			int(DisplayServer.screen_get_dpi(_scr)),
			float(get_window().content_scale_factor),
			SettingsScript.get_ui_scale(),
			RenderingServer.get_video_adapter_name(),
			ipc_session.log_path()])
	var client := OS.has_feature("client")
	var session = get_node_or_null("/root/ClientSession")
	if session != null:
		client = bool(session.client_mode)
	# 180 FPS для редактора и клиента: потолок поднят по просьбе игроков,
	# чтобы на 144–180 Гц мониторах не было искусственного ограничения.
	Engine.max_fps = 180
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	# Смена сцены здесь штатная: не даём CrashGuard принять её за падение.
	CrashGuardGDScript.begin_scene_switch()
	# Deferred, потому что менять сцену прямо из _ready первой сцены —
	# значит удалять узел, который ещё выполняется.
	call_deferred("_go", _target_scene(client))

# Базовое окно проекта — 1600x900. На маленьком экране (или при большом
# системном масштабе) оно не должно вылезать за пределы рабочей области,
# а на 4K — не должно открываться крошечным. Поэтому размер подгоняется
# один раз при старте; пользователь потом может растянуть окно как угодно.
const DESIGN_WINDOW := Vector2i(1152, 640)
const MIN_WINDOW := Vector2i(960, 600)

func _fit_window() -> void:
	var win := get_window()
	if win == null or win.mode != Window.MODE_WINDOWED:
		return
	# Явные --resolution/--fullscreen/--maximized не перебиваем.
	for arg in OS.get_cmdline_args():
		if arg == "--resolution" or arg == "-f" or arg == "--fullscreen" \
				or arg == "-m" or arg == "--maximized":
			return
	var screen := DisplayServer.window_get_current_screen()
	var usable := DisplayServer.screen_get_usable_rect(screen)
	if usable.size.x <= 0 or usable.size.y <= 0:
		return
	var target := SettingsScript.target_window_size(SettingsScript.get_ui_scale())
	# Не больше 90% рабочей области: остаются заголовок окна и панели.
	var max_size := Vector2i(int(usable.size.x * 0.9), int(usable.size.y * 0.9))
	target.x = clampi(target.x, MIN_WINDOW.x, maxi(MIN_WINDOW.x, max_size.x))
	target.y = clampi(target.y, MIN_WINDOW.y, maxi(MIN_WINDOW.y, max_size.y))
	if win.size == target:
		return
	DisplayServer.window_set_size(target)
	# Центрируем. На Wayland позиционирование окон запрещено протоколом —
	# вызов там просто игнорируется, окно ставит композитор.
	DisplayServer.window_set_position(
			usable.position + (usable.size - target) / 2)

# Linux: X11-композитор (mutter) при включённом vsync ограничивает окно
# частотой ~60–75 Гц и добавляет дрожание кадров — в развёрнутом 4K это и
# выглядит как «лагает», хотя GPU загружен на 20%. Windows того же лишён.
# Отключаем vsync и держим кадры через max_fps. Если vsync нужен, запустите
# с аргументом --vsync или MISBLOCKS_VSYNC=1.
func _apply_linux_vsync() -> void:
	if OS.get_name() != "Linux":
		return
	# Под нативным Wayland выключить vsync нельзя (движок сам включает его
	# обратно и пишет предупреждение), поэтому трогаем только X11/XWayland.
	if DisplayServer.get_name() != "X11":
		return
	if "--vsync" in OS.get_cmdline_args() \
			or "--vsync" in OS.get_cmdline_user_args():
		return
	if OS.get_environment("MISBLOCKS_VSYNC") == "1":
		return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)


# Рендерим кадр в физическом разрешении. Godot Wayland сообщает
# scale=2.0, но viewport остаётся 1152x640 и композитор растягивает
# картинку — отсюда мыло. content_scale_factor=1/scale делает viewport
# 2304x1280 (физическим), а UI компенсируется UIScale.
func _apply_hidpi_render() -> void:
	# content viewport равен окну — 3D рендерим 1:1, без апскейла.
	get_viewport().scaling_3d_scale = 1.0

# Куда идти: меню клиента, сразу мир (--host/--join/--offline) или редактор.
func _target_scene(client: bool) -> String:
	if not client:
		return "res://ui.tscn"
	var session = get_node_or_null("/root/ClientSession")
	if session != null:
		var mode := str(session.mode)
		# Play! несёт одноразовый код: обменять его на сессию и скачать игру
		# умеет только загрузочный экран client/Client.tscn. Без этой ветки
		# сохранённый world_path от прошлого запуска уводил сразу в старый
		# мир, handshake не выполнялся — облик и аксессуары оставались
		# такими, какими были записаны в client.cfg в прошлый раз.
		if not str(session.pending_code).is_empty() \
				or not str(session.pending_game_id).is_empty():
			return "res://client/Client.tscn"
		# join по коду сессии сначала должен сходить на сайт за адресом
		# хоста — это умеет только загрузочный экран client/Client.tscn.
		if not str(session.pending_join_code).is_empty():
			return "res://client/Client.tscn"
		# Явный --world= — плейтест конкретного мира из редактора. Просто
		# сохранённый world_path больше не уводит с домашнего экрана: иначе
		# после первого Play! клиент при каждом запуске (особенно на телефоне)
		# открывал старый мир и новый поиск игр был недоступен.
		var explicit_world := false
		for arg in OS.get_cmdline_args():
			if arg.begins_with("--world="):
				explicit_world = true
		for arg in OS.get_cmdline_user_args():
			if arg.begins_with("--world="):
				explicit_world = true
		if explicit_world and not str(session.world_path).is_empty():
			return "res://Game.tscn"
		if mode == "host" or mode == "join":
			return "res://Game.tscn"
	return "res://client/Client.tscn"

func _go(scene_path: String) -> void:
	var ipc_session = get_node_or_null("/root/ClientSession")
	if ipc_session != null and ipc_session.has_method("write_log"):
		ipc_session.write_log("Bootstrap: opening %s\n" % scene_path)
	get_tree().change_scene_to_file(scene_path)
