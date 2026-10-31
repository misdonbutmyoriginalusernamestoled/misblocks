extends CanvasLayer

# ==================== Hud.gd ====================
# Интерфейс игрового режима:
# - подсказки управления и строка уведомлений (внизу слева);
# - меню паузы по Esc: Resume / Load World / Multiplayer (ник, IP, порт,
#   Host / Join) / Back to Editor.
# Пока меню открыто: курсор освобождён, управление персонажем заблокировано
# (через GameRoot.set_menu_open -> Player.set_input_enabled).

var root = null
var notice_label: Label
var menu_panel: PanelContainer

var nick_edit: LineEdit
var ip_edit: LineEdit
var port_edit: LineEdit
var net_status: Label

func setup(game_root):
	root = game_root
	_build_ui()

func _build_ui():
	# Подсказка управления (слева внизу)
	var hint = Label.new()
	hint.anchor_left = 0.0
	hint.anchor_top = 1.0
	hint.anchor_right = 0.0
	hint.anchor_bottom = 1.0
	hint.offset_left = 10
	hint.offset_top = -62
	hint.offset_right = 600
	hint.offset_bottom = -36
	hint.text = "WASD — move   SPACE — jump   Mouse — look   Esc — menu"
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
	add_child(hint)

	# Уведомления (ниже подсказки)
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
	notice_label.add_theme_font_size_override("font_size", 13)
	notice_label.add_theme_color_override("font_color", Color(1, 1, 0.85))
	add_child(notice_label)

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
	title.text = "Mis Blocks — Play"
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

	# ===== Back =====
	var back_btn = Button.new()
	back_btn.text = "Back to Editor"
	back_btn.pressed.connect(_on_back_pressed)
	_style_button(back_btn)
	vbox.add_child(back_btn)

func _unhandled_input(event):
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		toggle_menu(not menu_panel.visible)
		get_viewport().set_input_as_handled()

func toggle_menu(open: bool):
	menu_panel.visible = open
	if root and root.has_method("set_menu_open"):
		root.set_menu_open(open)
	if open:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	# Закрывая меню, мышь НЕ захватываем автоматически: захват произойдёт
	# по клику ЛКМ в мире (обработка в Player.gd).

func set_player(player):
	# Пока не нужен, но может пригодиться для HUD-информации об игроке
	pass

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
	if root and root.has_method("back_to_editor"):
		root.back_to_editor()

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

func _style_button(btn: Button):
	btn.custom_minimum_size = Vector2(0, 32)
	btn.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	btn.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	btn.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	btn.add_theme_stylebox_override("focus", Stylesheet.button_normal())
	btn.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)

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
