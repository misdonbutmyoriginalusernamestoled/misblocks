extends CanvasLayer

# ==================== Hud.gd ====================
# Интерфейс игрового режима:
# - подсказки управления и строка уведомлений (внизу слева);
# - меню паузы по Esc: Resume / Load World / Multiplayer (ник, IP, порт,
#   Host / Join) / Back to Editor.
# Пока меню открыто: курсор освобождён, управление персонажем заблокировано
# (через GameRoot.set_menu_open -> Player.set_input_enabled).
#
# Режим клиента (игровое приложение без редактора): ручные Host/Join и
# «Back to Editor» не нужны — сеть поднята до входа в мир, а возврат ведёт
# в главное меню клиента. Вместо них здесь чат и список игроков (attach_chat).

# Чат и список игроков монтируются только в клиенте: в плейтесте из редактора
# они не нужны, а лишние узлы в сцене — лишняя работа.
const ChatPanelScript = preload("res://client/ChatPanel.gd")
const PlayerListScript = preload("res://client/PlayerListPanel.gd")
const GameMenuScript = preload("res://client/GameMenu.gd")
const DevConsoleScript = preload("res://client/DevConsole.gd")
const UiKit = preload("res://client/ClientUiKit.gd")

var root = null
var notice_label: Label
var menu_panel: PanelContainer

var nick_edit: LineEdit
var ip_edit: LineEdit
var port_edit: LineEdit
var net_status: Label

var client_mode := false
var chat_panel = null
var players_panel = null
var _chat_badge: Panel = null
var _chat_badge_label: Label = null
# Игровое меню клиента (стиль сайта, выезжает сверху). В плейтесте из
# редактора остаётся старый простое меню паузы.
var game_menu = null
var dev_console = null

func setup(game_root):
	root = game_root
	client_mode = root != null and root.has_method("is_client_mode") \
			and bool(root.is_client_mode())
	_build_ui()
	if client_mode:
		# Старое меню в клиенте не показываем вовсе: его заменяет GameMenu.
		if menu_panel != null:
			menu_panel.visible = false
			menu_panel.queue_free()
			menu_panel = null
		game_menu = GameMenuScript.new()
		game_menu.name = "GameMenu"
		add_child(game_menu)
		game_menu.setup(self, root)
	# Консоль разработчика.
	dev_console = DevConsoleScript.new()
	dev_console.name = "DevConsole"
	add_child(dev_console)
	dev_console.setup(self, root)
	if root != null and root.has_method("register_dev_console"):
		root.register_dev_console(dev_console)

func _build_ui():
	# Уведомления
	notice_label = Label.new()
	notice_label.anchor_left = 0.0
	notice_label.anchor_top = 1.0
	notice_label.anchor_right = 0.0
	notice_label.anchor_bottom = 1.0
	notice_label.offset_left = 10
	notice_label.offset_top = -34
	notice_label.offset_right = 600
	notice_label.offset_bottom = -10
	notice_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	notice_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	UiKit.style_overlay_label(notice_label, 13, Color(1, 0.96, 0.78))
	add_child(notice_label)

	if client_mode:
		_build_top_bar()

	# Меню паузы по центру экрана
	menu_panel = PanelContainer.new()
	menu_panel.anchor_left = 0.5
	menu_panel.anchor_top = 0.5
	menu_panel.anchor_right = 0.5
	menu_panel.anchor_bottom = 0.5
	menu_panel.offset_left = -175
	menu_panel.offset_top = -230
	menu_panel.offset_right = 175
	menu_panel.offset_bottom = 230
	menu_panel.add_theme_stylebox_override("panel", Stylesheet.popup_menu_style())
	menu_panel.visible = false
	add_child(menu_panel)

	var vbox = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	menu_panel.add_child(vbox)

	var title = Label.new()
	title.text = "MisBlocks" if client_mode else "Mis Blocks — Play"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(1, 1, 1))
	vbox.add_child(title)

	var resume_btn = Button.new()
	resume_btn.text = "Resume"
	resume_btn.pressed.connect(_on_resume_pressed)
	_style_button(resume_btn)
	vbox.add_child(resume_btn)

	var load_btn = Button.new()
	load_btn.text = "Load World (JSON)"
	load_btn.pressed.connect(_on_load_pressed)
	_style_button(load_btn)
	vbox.add_child(load_btn)

	# ===== Multiplayer (LAN) =====
	var sep = HSeparator.new()
	vbox.add_child(sep)

	var net_title = Label.new()
	net_title.text = "Multiplayer (LAN)"
	net_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	net_title.add_theme_font_size_override("font_size", 12)
	net_title.add_theme_color_override("font_color", Color(0.9, 0.9, 0.9))
	vbox.add_child(net_title)

	nick_edit = LineEdit.new()
	nick_edit.text = NetworkManager.nick
	nick_edit.placeholder_text = "Nickname"
	nick_edit.max_length = 20
	nick_edit.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	nick_edit.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	nick_edit.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	nick_edit.add_theme_color_override("caret_color", Stylesheet.BUTTON_TEXT)
	nick_edit.add_theme_font_size_override("font_size", 12)
	vbox.add_child(nick_edit)

	var ip_row = HBoxContainer.new()
	ip_row.add_theme_constant_override("separation", 6)
	ip_edit = LineEdit.new()
	ip_edit.text = "127.0.0.1"
	ip_edit.placeholder_text = "IP address"
	ip_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ip_edit.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	ip_edit.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	ip_edit.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	ip_edit.add_theme_color_override("caret_color", Stylesheet.BUTTON_TEXT)
	ip_edit.add_theme_font_size_override("font_size", 12)
	ip_row.add_child(ip_edit)
	port_edit = LineEdit.new()
	port_edit.text = str(NetProtocol.DEFAULT_PORT)
	port_edit.custom_minimum_size = Vector2(60, 0)
	port_edit.max_length = 5
	port_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	port_edit.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	port_edit.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	port_edit.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	port_edit.add_theme_color_override("caret_color", Stylesheet.BUTTON_TEXT)
	port_edit.add_theme_font_size_override("font_size", 12)
	ip_row.add_child(port_edit)
	vbox.add_child(ip_row)

	var net_row = HBoxContainer.new()
	net_row.add_theme_constant_override("separation", 6)
	var host_btn = Button.new()
	host_btn.text = "Host"
	host_btn.pressed.connect(_on_host_pressed)
	_style_button(host_btn)
	net_row.add_child(host_btn)
	var join_btn = Button.new()
	join_btn.text = "Join"
	join_btn.pressed.connect(_on_join_pressed)
	_style_button(join_btn)
	net_row.add_child(join_btn)
	vbox.add_child(net_row)

	net_status = Label.new()
	net_status.text = "Offline"
	net_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	net_status.add_theme_font_size_override("font_size", 11)
	net_status.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))
	vbox.add_child(net_status)

	# В клиенте сеть уже поднята до входа в мир: ручные Host/Join и ник из
	# поля только запутали бы игрока, а статус соединения виден в чате.
	if client_mode:
		for control in [sep, net_title, nick_edit, ip_row, net_row, net_status]:
			(control as Control).visible = false

	# ===== Back / Quit =====
	var back_btn = Button.new()
	back_btn.text = "Leave Server" if client_mode else "Back to Editor"
	back_btn.pressed.connect(_on_back_pressed)
	_style_button(back_btn)
	vbox.add_child(back_btn)

	if client_mode:
		var quit_btn = Button.new()
		quit_btn.text = "Quit Game"
		quit_btn.pressed.connect(_on_quit_pressed)
		_style_button(quit_btn)
		vbox.add_child(quit_btn)

	_build_health_label()

	# ===== Respawn (в обычном меню паузы) =====
	# Отдельного экрана смерти нет: кнопка видна в меню только когда
	# персонаж мёртв, и перерождает его на точке появления.
	respawn_btn = Button.new()
	respawn_btn.text = "Respawn"
	respawn_btn.pressed.connect(_on_respawn_pressed)
	_style_button(respawn_btn)
	vbox.add_child(respawn_btn)


# ==================== ЗДОРОВЬЕ ====================
# Маленькая строка HP слева внизу. Показывается только когда здоровье
# меньше максимума (после падения), чтобы не засорять экран.
var health_label: Label = null

func _build_health_label() -> void:
	health_label = Label.new()
	health_label.anchor_left = 0.0
	health_label.anchor_top = 1.0
	health_label.anchor_right = 0.0
	health_label.anchor_bottom = 1.0
	health_label.offset_left = 10
	health_label.offset_top = -60
	health_label.offset_right = 320
	health_label.offset_bottom = -38
	health_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	UiKit.style_overlay_label(health_label, 14, Color(0.95, 0.55, 0.5))
	health_label.add_theme_constant_override("outline_size", 5)
	health_label.visible = false
	add_child(health_label)


func _on_health_changed(value: float, max_value: float) -> void:
	if health_label == null:
		return
	var v := int(round(value))
	var m := int(round(max_value))
	if v >= m:
		health_label.visible = false
		return
	health_label.visible = true
	health_label.text = "HP " + str(v) + " / " + str(m)


# ==================== СМЕРТЬ / RESPAWN ====================
# Отдельного экрана смерти нет. Кнопка Respawn живёт в обычном меню
# паузы и доступна ВСЕГДА: по нажатию персонаж умирает и возрождается
# на точке появления (полный сброс позиции/здоровья/модели).
var respawn_btn: Button = null


func _local_player():
	return root.get("player") if root != null else null


func respawn_player() -> void:
	var player = _local_player()
	if player != null and is_instance_valid(player):
		if player.has_method("die_and_respawn"):
			player.die_and_respawn()
		elif player.has_method("respawn"):
			player.respawn()
	# Меню закрываем сразу — игрок возвращается в игру.
	toggle_menu(false)


func _on_respawn_pressed() -> void:
	respawn_player()


# Вызывается GameRoot при смерти. Меню НЕ открываем: персонаж возрождается
# автоматически через Player.AUTO_RESPAWN_DELAY. Игрок может открыть меню
# сам (Esc) и нажать Respawn раньше — это отменит авто-таймер.
func on_player_died() -> void:
	pass


func on_player_respawned() -> void:
	pass


# Esc обрабатываем в _input, а не в _unhandled_input: если фокус оказался на
# кнопке/поле меню, Control мог поглотить событие, меню оставалось открытым,
# а управление персонажем — заблокированным («паралич» после Esc).
func _input(event):
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var key := event as InputEventKey
	if key.keycode != KEY_ESCAPE and key.physical_keycode != KEY_ESCAPE:
		return
	if dev_console != null and dev_console.is_open():
		dev_console.close()
		get_viewport().set_input_as_handled()
		return
	# Esc при открытом поле чата закрывает только чат: иначе игрок, начавший
	# печатать, попадал бы в меню паузы с недописанным сообщением.
	if chat_panel != null and chat_panel.is_input_open():
		chat_panel.close_input()
		get_viewport().set_input_as_handled()
		return
	# Esc, когда ввод закрыт, но история на экране — убрать чат сразу, не
	# дожидаясь автоскрытия через 10 секунд.
	if chat_panel != null and chat_panel.is_history_visible():
		chat_panel.hide_history()
		get_viewport().set_input_as_handled()
		return
	toggle_menu(not is_menu_open())
	get_viewport().set_input_as_handled()


func _unhandled_input(event):
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	# Консоль разработчика (` / ~). Пока открыта — она сама ест Esc/`.
	if event.keycode == KEY_QUOTELEFT or event.physical_keycode == KEY_QUOTELEFT:
		if dev_console != null and dev_console.has_method("toggle") and not is_menu_open():
			if chat_panel != null and chat_panel.is_input_open():
				chat_panel.close_input_silent()
			dev_console.toggle()
			get_viewport().set_input_as_handled()
		return
	# Tab — плавно скрыть/показать список игроков (как меню, только вправо).
	if event.keycode == KEY_TAB:
		if players_panel != null and players_panel.has_method("toggle"):
			players_panel.toggle()
			get_viewport().set_input_as_handled()
			return

func toggle_menu(open: bool):
	if open and chat_panel != null:
		# Меню забирает управление себе: поле чата закрываем, не разблокируя
		# персонажа — это сделает set_menu_open ниже.
		chat_panel.close_input_silent()
	if open and dev_console != null and dev_console.is_open():
		dev_console.close()
	if client_mode:
		if game_menu != null:
			if open:
				game_menu.open()
			else:
				game_menu.close()
	elif menu_panel != null:
		menu_panel.visible = open
	if root and root.has_method("set_menu_open"):
		root.set_menu_open(open)
	if open:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	# Закрывая меню, мышь НЕ захватываем автоматически: захват произойдёт
	# по клику ЛКМ в мире (обработка в Player.gd).

func is_menu_open() -> bool:
	if client_mode:
		return game_menu != null and game_menu.is_open()
	return menu_panel != null and menu_panel.visible

# Блокировка персонажа на время ввода в чат (ходьба на WASD и обзор мышью).
func block_player_input(blocked: bool) -> void:
	if root and root.has_method("set_menu_open"):
		root.set_menu_open(blocked)

# Верхняя панель клиента: кнопки «Chat» и «Menu» — мышь для них не нужна,
# но так игрок видит, что чат и меню вообще есть (клавиши T/Esc неочевидны).
func _build_top_bar() -> void:
	# Плашки под кнопками больше нет: она читалась как лишняя тёмная
	# «рамка» поверх мира. Кнопки сами имеют полупрозрачный фон.
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.anchor_left = 0.0
	row.anchor_top = 0.0
	row.anchor_right = 0.0
	row.anchor_bottom = 0.0
	row.offset_left = 10
	row.offset_top = 10
	row.offset_right = 260
	row.offset_bottom = 40
	add_child(row)

	var chat_btn := Button.new()
	chat_btn.text = "💬 Chat (T)"
	chat_btn.pressed.connect(_on_top_chat)
	_style_button(chat_btn, true)
	row.add_child(chat_btn)

	# Красный кружок с числом непрочитанных: висит на углу кнопки чата.
	_chat_badge = Panel.new()
	_chat_badge.anchor_left = 1.0
	_chat_badge.anchor_right = 1.0
	_chat_badge.anchor_top = 0.0
	_chat_badge.anchor_bottom = 0.0
	_chat_badge.offset_left = -12
	_chat_badge.offset_right = 8
	_chat_badge.offset_top = -8
	_chat_badge.offset_bottom = 10
	_chat_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var badge_style := StyleBoxFlat.new()
	badge_style.bg_color = Color(0.83, 0.18, 0.18)
	badge_style.set_corner_radius_all(10)
	badge_style.border_color = Color(1, 1, 1, 0.85)
	badge_style.set_border_width_all(1)
	_chat_badge.add_theme_stylebox_override("panel", badge_style)
	_chat_badge.visible = false
	chat_btn.add_child(_chat_badge)

	_chat_badge_label = Label.new()
	_chat_badge_label.text = ""
	_chat_badge_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_chat_badge_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_chat_badge_label.set_anchors_preset(Control.PRESET_FULL_RECT)
	_chat_badge_label.add_theme_font_size_override("font_size", 10)
	_chat_badge_label.add_theme_color_override("font_color", Color(1, 1, 1))
	_chat_badge_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_chat_badge.add_child(_chat_badge_label)

	var menu_btn := Button.new()
	menu_btn.text = "☰ Menu (Esc)"
	menu_btn.pressed.connect(_on_top_menu)
	_style_button(menu_btn, true)
	row.add_child(menu_btn)

func _on_top_chat() -> void:
	if chat_panel == null:
		return
	# Кнопка-переключатель: скрытый чат открывает ввод, открытый — прячет.
	if chat_panel.is_input_open() or chat_panel.is_history_visible():
		chat_panel.toggle()
	else:
		chat_panel.open_input()

# Непрочитанные сообщения: красный кружок с числом на кнопке чата.
func _on_chat_unread(count: int) -> void:
	if _chat_badge == null or _chat_badge_label == null:
		return
	_chat_badge.visible = count > 0
	_chat_badge_label.text = str(count) if count < 10 else "9+"

func _on_top_menu() -> void:
	toggle_menu(true)
func attach_chat(chat_service) -> void:
	if chat_panel == null:
		chat_panel = ChatPanelScript.new()
		chat_panel.name = "ChatPanel"
		add_child(chat_panel)
		chat_panel.setup(self, chat_service)
	if players_panel == null:
		players_panel = PlayerListScript.new()
		players_panel.name = "PlayersPanel"
		add_child(players_panel)
		players_panel.setup()
	if not chat_service.line_added.is_connected(chat_panel.add_line):
		chat_service.line_added.connect(chat_panel.add_line)
	if not chat_service.roster_changed.is_connected(players_panel.set_players):
		chat_service.roster_changed.connect(players_panel.set_players)
	if not chat_service.clear_requested.is_connected(chat_panel.clear):
		chat_service.clear_requested.connect(chat_panel.clear)
	if not chat_panel.unread_changed.is_connected(_on_chat_unread):
		chat_panel.unread_changed.connect(_on_chat_unread)
	# Состав сервера мог быть опубликован ДО подключения панели (локальный
	# список в setup), поэтому подкладываем текущее состояние руками.
	if players_panel != null and chat_service.players is Array:
		players_panel.set_players(chat_service.players, int(chat_service.max_players))
	# Меню должно рисоваться поверх чата и списка игроков.
	if game_menu != null:
		game_menu.move_to_front()
	if dev_console != null:
		dev_console.move_to_front()

func set_player(player):
	# HUD-информация о здоровье: обновляем строку HP при уроне/респавне.
	if player != null and is_instance_valid(player) and player.has_signal("health_changed"):
		var cb := Callable(self, "_on_health_changed")
		if not player.health_changed.is_connected(cb):
			player.health_changed.connect(cb)
		_on_health_changed(float(player.health), float(player.max_health))

func set_net_status(text: String):
	if net_status:
		net_status.text = text

# ---------------------------------------------------------------- handlers

func _on_resume_pressed():
	toggle_menu(false)

func _on_load_pressed():
	# Диалог открывается поверх меню; меню остаётся открытым до Resume
	if root and root.has_method("open_world_dialog"):
		root.open_world_dialog()

func _on_host_pressed():
	NetworkManager.nick = _sanitize_nick(nick_edit.text)
	var port := _parse_port(port_edit.text)
	if root and root.has_method("host_game"):
		root.host_game(port)
	toggle_menu(false)

func _on_join_pressed():
	NetworkManager.nick = _sanitize_nick(nick_edit.text)
	var port := _parse_port(port_edit.text)
	var ip := ip_edit.text.strip_edges()
	if ip.is_empty():
		ip = "127.0.0.1"
	if root and root.has_method("join_game"):
		root.join_game(ip, port)
	toggle_menu(false)

func _on_back_pressed():
	if client_mode:
		if chat_panel != null:
			chat_panel.close_input_silent()
		if root and root.has_method("leave_to_menu"):
			root.leave_to_menu()
		return
	if root and root.has_method("back_to_editor"):
		root.back_to_editor()

func _on_quit_pressed():
	NetworkManager.stop()
	get_tree().quit()

func _sanitize_nick(text: String) -> String:
	var nick := text.strip_edges()
	if nick.is_empty():
		nick = "Player"
	return nick

func _parse_port(text: String) -> int:
	var port := int(text.strip_edges())
	if port <= 0 or port > 65535:
		port = NetProtocol.DEFAULT_PORT
	return port

# ---------------------------------------------------------------- style

func _style_button(btn: Button, borderless := false):
	btn.custom_minimum_size = Vector2(0, 32)
	var normal_style := Stylesheet.button_normal()
	var hover_style := Stylesheet.button_hover()
	var pressed_style := Stylesheet.button_pressed()
	# Кнопки HUD (Chat/Menu) рисуются поверх мира: рамка по периметру
	# выглядит как лишняя «коробка», особенно на светлом небе. Убираем
	# только рамку, фон и поведение при наведении остаются.
	if borderless:
		for style in [normal_style, hover_style, pressed_style]:
			(style as StyleBoxFlat).set_border_width_all(0)
	btn.add_theme_stylebox_override("normal", normal_style)
	btn.add_theme_stylebox_override("hover", hover_style)
	btn.add_theme_stylebox_override("pressed", pressed_style)
	btn.add_theme_stylebox_override("focus", normal_style)
	btn.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	btn.add_theme_color_override("font_hover_color", Stylesheet.BUTTON_TEXT_HOVER)
	btn.add_theme_color_override("font_pressed_color", Stylesheet.BUTTON_TEXT_HOVER)
	btn.add_theme_font_size_override("font_size", 12)

func show_notice(text: String):
	if notice_label:
		notice_label.text = text
		# автоскрытие через 4 секунды
		var tw = create_tween()
		tw.tween_interval(4.0)
		tw.tween_callback(_clear_notice)

func _clear_notice():
	if notice_label:
		notice_label.text = ""
