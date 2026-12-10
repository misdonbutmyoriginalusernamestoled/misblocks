extends Control

# ==================== DevConsole.gd ====================
# Консоль разработчика игрового клиента. Открывается/закрывается клавишей `.
# Пока открыта — блокирует управление персонажем, как чат.

signal opened
signal closed

const StylesheetScript = preload("res://Stylesheet.gd")
const UiKit = preload("res://client/ClientUiKit.gd")

const MAX_LINES := 300

var hud = null
var root = null

var _panel: PanelContainer
var _history: RichTextLabel
var _input: LineEdit
var _open := false
var _lines: Array[String] = []
var _cmd_history: Array[String] = []
var _cmd_index := -1
var _saved_input := ""
var _log_sink_installed := false

func setup(hud_node, game_root) -> void:
	hud = hud_node
	root = game_root
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	visible = false
	_log_system("MisBlocks dev console. Type /help for commands.")

func is_open() -> bool:
	return _open

func open() -> void:
	if _open:
		return
	if hud != null and hud.has_method("is_menu_open") and hud.is_menu_open():
		return
	if hud != null and hud.get("chat_panel") != null and hud.chat_panel.is_input_open():
		hud.chat_panel.close_input_silent()
	_open = true
	visible = true
	move_to_front()
	_input.text = ""
	_cmd_index = -1
	_saved_input = ""
	_input.grab_focus()
	if hud != null and hud.has_method("block_player_input"):
		hud.block_player_input(true)
	_install_log_sink()
	opened.emit()

func close() -> void:
	if not _open:
		return
	_open = false
	visible = false
	_input.release_focus()
	if hud != null and hud.has_method("block_player_input"):
		hud.block_player_input(false)
	closed.emit()

func toggle() -> void:
	if _open:
		close()
	else:
		open()

func _build() -> void:
	_panel = PanelContainer.new()
	_panel.anchor_left = 0.0
	_panel.anchor_top = 0.0
	_panel.anchor_right = 1.0
	_panel.anchor_bottom = 0.85
	_panel.offset_left = 8
	_panel.offset_top = 8
	_panel.offset_right = -8
	_panel.offset_bottom = -8
	var style: StyleBoxFlat = StylesheetScript.popup_menu_style().duplicate()
	style.bg_color = Color(0.06, 0.07, 0.06, 0.94)
	style.set_border_width_all(1)
	style.border_color = Color(0.35, 0.55, 0.38, 0.9)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 6
	style.content_margin_bottom = 6
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	_panel.add_child(vbox)

	var title := Label.new()
	title.text = "Developer Console"
	title.add_theme_font_size_override("font_size", 12)
	title.add_theme_color_override("font_color", Color(0.75, 0.9, 0.78))
	vbox.add_child(title)

	_history = RichTextLabel.new()
	_history.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_history.bbcode_enabled = false
	_history.scroll_active = true
	_history.scroll_following = true
	_history.selection_enabled = true
	if "context_menu_enabled" in _history:
		_history.context_menu_enabled = true
	_history.focus_mode = Control.FOCUS_CLICK
	_history.add_theme_font_size_override("normal_font_size", 16)
	_history.custom_minimum_size = Vector2(0, 200)
	_history.add_theme_color_override("default_color", Color(0.88, 0.92, 0.88))
	var hist_style := StyleBoxFlat.new()
	hist_style.bg_color = Color(0.03, 0.04, 0.03, 0.9)
	hist_style.set_border_width_all(0)
	hist_style.content_margin_left = 6
	hist_style.content_margin_right = 6
	hist_style.content_margin_top = 4
	hist_style.content_margin_bottom = 4
	_history.add_theme_stylebox_override("normal", hist_style)
	vbox.add_child(_history)

	_input = LineEdit.new()
	_input.placeholder_text = "Command"
	_input.custom_minimum_size = Vector2(0, 34)
	_input.add_theme_stylebox_override("normal", StylesheetScript.line_edit_normal())
	_input.add_theme_stylebox_override("focus", StylesheetScript.line_edit_focus())
	_input.add_theme_color_override("font_color", StylesheetScript.BUTTON_TEXT)
	_input.add_theme_color_override("caret_color", StylesheetScript.BUTTON_TEXT)
	_input.add_theme_color_override("font_placeholder_color", Color(0.55, 0.58, 0.55))
	_input.add_theme_font_size_override("font_size", 12)
	_input.text_submitted.connect(_on_submitted)
	_input.gui_input.connect(_on_input_gui)
	vbox.add_child(_input)

func _on_input_gui(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key := (event as InputEventKey)
	if key.keycode == KEY_QUOTELEFT:
		accept_event()
		if key.pressed and not key.echo:
			close()
		return
	if not key.pressed:
		return
	if key.keycode == KEY_ESCAPE:
		close()
		accept_event()
	elif key.keycode == KEY_UP:
		_history_prev()
		accept_event()
	elif key.keycode == KEY_DOWN:
		_history_next()
		accept_event()

func _history_prev() -> void:
	if _cmd_history.is_empty():
		return
	if _cmd_index < 0:
		_saved_input = _input.text
		_cmd_index = _cmd_history.size() - 1
	elif _cmd_index > 0:
		_cmd_index -= 1
	_input.text = _cmd_history[_cmd_index]
	_input.caret_column = _input.text.length()

func _history_next() -> void:
	if _cmd_index < 0:
		return
	if _cmd_index < _cmd_history.size() - 1:
		_cmd_index += 1
		_input.text = _cmd_history[_cmd_index]
	else:
		_cmd_index = -1
		_input.text = _saved_input
	_input.caret_column = _input.text.length()

func _on_submitted(text: String) -> void:
	var cmd := text.strip_edges()
	_input.text = ""
	_cmd_index = -1
	_saved_input = ""
	if cmd.is_empty():
		return
	_cmd_history.append(cmd)
	if _cmd_history.size() > 50:
		_cmd_history = _cmd_history.slice(_cmd_history.size() - 50)
	_log_line("> " + cmd, Color(0.65, 0.85, 0.68))
	_execute(cmd)
	_input.grab_focus()

func _log_system(text: String) -> void:
	_log_line(text, Color(0.72, 0.78, 0.74))

func _log_error(text: String) -> void:
	_log_line(text, Color(1.0, 0.55, 0.5))

func _log_line(text: String, color: Color) -> void:
	_lines.append(text)
	if _lines.size() > MAX_LINES:
		_lines = _lines.slice(_lines.size() - MAX_LINES)
		_rebuild()
		return
	_history.push_color(color)
	_history.add_text(text + "\n")
	_history.pop()
	_history.scroll_to_line(maxi(0, _history.get_line_count() - 1))

func _rebuild() -> void:
	_history.clear()
	for line in _lines:
		_history.add_text(line + "\n")
	_history.scroll_to_line(maxi(0, _history.get_line_count() - 1))

func log_info(text: String) -> void:
	_log_line(text, Color(0.88, 0.92, 0.88))

func _install_log_sink() -> void:
	if _log_sink_installed or root == null:
		return
	if root.has_method("register_dev_console"):
		root.register_dev_console(self)
		_log_sink_installed = true
		# Drain recent script log if runtime exposes it later; at least hook prints/errors.

func _has_admin_privileges() -> bool:
	if root == null:
		return false
	if root.has_method("is_client_mode") and not bool(root.is_client_mode()):
		return true
	var session = get_node_or_null("/root/ClientSession")
	if session == null:
		return false
	var role := str(session.get("role")).strip_edges().to_lower()
	return role in ["admin", "elder admin", "senior admin", "owner", "game owner"]

func _require_admin() -> bool:
	if _has_admin_privileges():
		return true
	_log_error("Permission denied: this command is available only to owner/senior admin/admin.")
	return false

func _find_peer_by_nick(nick: String) -> int:
	var want := nick.strip_edges().to_lower()
	if want.is_empty() or root == null:
		return -1
	var roster = root.roster() if root.has_method("roster") else []
	if not (roster is Array):
		return -1
	for p in roster:
		if not (p is Dictionary):
			continue
		if str(p.get("nick", "")).strip_edges().to_lower() == want:
			return int(p.get("id", -1))
	return -1

func _execute(raw: String) -> void:
	var parts := raw.split(" ", false)
	if parts.is_empty():
		return
	var cmd := parts[0].to_lower()
	var args: PackedStringArray = []
	for i in range(1, parts.size()):
		args.append(parts[i])
	match cmd:
		"/help", "help":
			_log_system("Commands: /help, /clear, /fps, /pos, /tp <x> <y> <z>, /speed <n>, /noclip, /fly, /time <0-24>, /respawn, /net, /version, /quit")
			if _has_admin_privileges():
				_log_system("Admin: /kick <nick> [reason], /ban <nick> [reason]")
		"/clear", "clear":
			_lines.clear()
			_history.clear()
		"/fps", "fps":
			_log_system("FPS: %d | GPU: %s" % [Engine.get_frames_per_second(), RenderingServer.get_video_adapter_name()])
		"/pos", "pos":
			var p = _player()
			if p != null:
				_log_system("pos: %.2f %.2f %.2f rot_y: %.2f" % [p.global_position.x, p.global_position.y, p.global_position.z, p.rotation.y])
			else:
				_log_error("No player.")
		"/tp", "tp":
			_cmd_tp(args)
		"/speed", "speed":
			_cmd_speed(args)
		"/noclip", "noclip":
			_cmd_noclip()
		"/fly", "fly":
			if _require_admin():
				_cmd_fly()
		"/time", "time":
			_cmd_time(args)
		"/respawn", "respawn":
			if hud != null and hud.has_method("respawn_player"):
				hud.respawn_player()
				_log_system("Respawned.")
			else:
				_log_error("Respawn unavailable.")
		"/net", "net":
			_cmd_net()
		"/version", "version":
			var s = get_node_or_null("/root/ClientSession")
			_log_system("Client: %s" % (str(s.CLIENT_BUILD) if s != null else "unknown"))
		"/kick", "kick":
			_cmd_kick(args)
		"/ban", "ban":
			_cmd_ban(args)
		"/quit", "quit":
			NetworkManager.stop()
			get_tree().quit()
		_:
			_log_error("Unknown command: %s (try /help)" % cmd)

func _player():
	if root == null:
		return null
	var p = root.get("player")
	if p != null and is_instance_valid(p):
		return p
	return null

func _cmd_tp(args: PackedStringArray) -> void:
	var p = _player()
	if p == null:
		_log_error("No player.")
		return
	if args.size() < 3:
		_log_error("Usage: /tp <x> <y> <z>")
		return
	if not args[0].is_valid_float() or not args[1].is_valid_float() or not args[2].is_valid_float():
		_log_error("Coordinates must be numbers.")
		return
	p.global_position = Vector3(float(args[0]), float(args[1]), float(args[2]))
	p.velocity = Vector3.ZERO
	_log_system("Teleported to %.2f %.2f %.2f" % [p.global_position.x, p.global_position.y, p.global_position.z])

func _cmd_speed(args: PackedStringArray) -> void:
	var p = _player()
	if p == null:
		_log_error("No player.")
		return
	if args.is_empty():
		var cur = p.get("move_speed") if "move_speed" in p else null
		_log_system("speed: %s (usage: /speed <n>)" % str(cur))
		return
	if not args[0].is_valid_float():
		_log_error("Speed must be a number.")
		return
	var v := float(args[0])
	if "move_speed" in p:
		p.move_speed = clampf(v, 0.1, 200.0)
		_log_system("move_speed = %.2f" % float(p.move_speed))
	else:
		_log_error("Player has no move_speed.")

func _cmd_noclip() -> void:
	var p = _player()
	if p == null:
		_log_error("No player.")
		return
	if "noclip" in p:
		p.noclip = not bool(p.noclip)
		if bool(p.noclip) and ("flying" in p):
			p.flying = true
		_log_system("noclip = %s" % str(bool(p.noclip)))
		return
	p.set_collision_layer_value(1, not p.get_collision_layer_value(1))
	p.set_collision_mask_value(1, not p.get_collision_mask_value(1))
	_log_system("Collision toggled.")

func _cmd_fly() -> void:
	var p = _player()
	if p == null:
		_log_error("No player.")
		return
	if not ("flying" in p):
		_log_error("Player has no flying mode.")
		return
	p.flying = not bool(p.flying)
	if bool(p.flying) and ("noclip" in p):
		p.noclip = true
	_log_system("fly = %s" % str(bool(p.flying)))

func _cmd_time(args: PackedStringArray) -> void:
	if root == null:
		_log_error("No world.")
		return
	var dc = root.get_node_or_null("DayCycle")
	if dc == null:
		_log_error("No DayCycle.")
		return
	if args.is_empty():
		if "time" in dc:
			_log_system("time: %.2f (0-24)" % float(dc.time))
		return
	if not args[0].is_valid_float():
		_log_error("Usage: /time <0-24>")
		return
	var t := clampf(float(args[0]), 0.0, 24.0)
	if dc.has_method("set_time"):
		dc.set_time(t)
	elif "time" in dc:
		dc.time = t
	_log_system("time = %.2f" % t)

func _cmd_net() -> void:
	var nm = get_node_or_null("/root/NetworkManager")
	if nm == null:
		_log_error("No NetworkManager.")
		return
	var online = bool(nm.is_networked()) if nm.has_method("is_networked") else false
	var host = bool(nm.is_host)
	var id = int(nm.my_id)
	var peers := []
	if multiplayer != null and multiplayer.has_multiplayer_peer():
		peers = multiplayer.get_peers()
	_log_system("online=%s host=%s id=%s peers=%s" % [str(online), str(host), str(id), str(peers)])

func _cmd_kick(args: PackedStringArray) -> void:
	if not _require_admin():
		return
	if args.is_empty():
		_log_error("Usage: /kick <nick> [reason]")
		return
	var nick := str(args[0]).strip_edges()
	var reason := "Kicked by admin"
	if args.size() > 1:
		reason = " ".join(args.slice(1)).strip_edges()
	var pid := _find_peer_by_nick(nick)
	if pid <= 0:
		_log_error("Player not found: %s" % nick)
		return
	if root != null and root.has_method("kick_player"):
		var ok = bool(root.kick_player(pid, reason))
		if ok:
			_log_system("Kicked %s (%d)." % [nick, pid])
		else:
			_log_error("Kick failed.")
	else:
		_log_error("Kick unavailable.")

func _cmd_ban(args: PackedStringArray) -> void:
	if not _require_admin():
		return
	if args.is_empty():
		_log_error("Usage: /ban <nick> [reason]")
		return
	var nick := str(args[0]).strip_edges()
	var reason := "Banned by admin"
	if args.size() > 1:
		reason = " ".join(args.slice(1)).strip_edges()
	var pid := _find_peer_by_nick(nick)
	if pid <= 0:
		_log_error("Player not found: %s" % nick)
		return
	if root != null and root.has_method("ban_player"):
		var ok = bool(root.ban_player(pid, reason))
		if ok:
			_log_system("Banned %s (%d)." % [nick, pid])
		else:
			_log_error("Ban failed.")
	else:
		_log_error("Ban unavailable.")
