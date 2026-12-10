extends Control

# ==================== GameMenu.gd ====================
# Игровое меню клиента (Esc).
#
# Своего логина у клиента нет: вход происходит на сайте, а кнопка Play!
# присылает одноразовый код, который клиент меняет на сессию при старте
# (см. Client.gd и ClientSession.pending_code). Поэтому здесь только то, что
# нужно в игре: продолжить, поднять/подключить сервер, звук, lock-режим,
# жалоба на игрока и выход.
#
# Вид — обычный для редактора: тёмная панель со светлой рамкой и стандартные
# кнопки/поля из Stylesheet. Никакого затемнения мира под меню нет: оверлей
# прозрачный и только перехватывает клики. Панель выезжает из-за верхней
# границы экрана.

const ClientApiScript = preload("res://client/ClientApi.gd")
const SettingsScript = preload("res://Settings.gd")
const StylesheetScript = preload("res://Stylesheet.gd")
const UIScaleScript = preload("res://UIScale.gd")
const UiKit = preload("res://client/ClientUiKit.gd")

static var TEXT: Color = StylesheetScript.BUTTON_TEXT
static var TEXT_HOVER: Color = StylesheetScript.BUTTON_TEXT_HOVER
const TEXT_MUTED := Color(0.60, 0.60, 0.60)
const TEXT_OK := Color(0.55, 0.85, 0.60)
const TEXT_ERROR := Color(0.95, 0.50, 0.45)
static var BORDER: Color = StylesheetScript.POPUP_BORDER_STRONG

const PANEL_WIDTH := 430
const SLIDE_TIME := 0.28

var hud = null
var root = null
var api = null
var session = null

var _overlay: ColorRect
var _panel: PanelContainer
var _scroll: ScrollContainer
var _body: VBoxContainer
var _status: Label
var _open := false
var _slide_tween: Tween = null
var _form := ""                 # "" | "host" | "join" | "sound" | "report"

var _port_edit: LineEdit
var _ip_edit: LineEdit
var _volume_slider: HSlider
var _volume_label: Label
var _camera_slider: HSlider
var _camera_label: Label
var _report_list: OptionButton
var _report_reason: TextEdit

# ---------------------------------------------------------------- сборка

func setup(hud_node, game_root) -> void:
	hud = hud_node
	root = game_root
	session = get_node_or_null("/root/ClientSession")
	if session != null:
		if not session.join_resolved.is_connected(_on_join_resolved):
			session.join_resolved.connect(_on_join_resolved)
		if not session.join_failed.is_connected(_on_join_failed):
			session.join_failed.connect(_on_join_failed)
	api = ClientApiScript.new()
	api.name = "MenuApi"
	add_child(api)
	api.action_done.connect(_on_action_done)
	api.action_failed.connect(_on_action_failed)

	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	_overlay = ColorRect.new()
	# Затемнения нет: мир под меню виден как есть. Оверлей нужен только
	# чтобы клики не проваливались в игру (mouse_filter STOP).
	_overlay.color = Color(0, 0, 0, 0)
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_overlay.visible = false
	add_child(_overlay)

	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", UiKit.menu_panel_style())
	_panel.custom_minimum_size = Vector2(PANEL_WIDTH, 0)
	_overlay.add_child(_panel)

	# Содержимое может не поместиться на низком экране или при крупном
	# масштабе. Скролл вместо обрезки: меню остаётся одним размером и
	# никогда не уезжает за край.
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_panel.add_child(_scroll)

	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", 10)
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_scroll.add_child(_body)

func is_open() -> bool:
	return _open

func open() -> void:
	if _open:
		return
	if _slide_tween != null:
		_slide_tween.kill()
	_open = true
	_form = ""
	_rebuild()
	_overlay.visible = true
	_panel.modulate.a = 0.0
	_panel.position = Vector2(0, -4000)
	if hud != null and hud.has_method("block_player_input"):
		hud.block_player_input(true)
	await get_tree().process_frame

	_fit_panel()
	var size := _panel.size
	var viewport := get_viewport_rect().size
	var target := Vector2(
		(viewport.x - size.x) * 0.5,
		maxf(12.0, (viewport.y - size.y) * 0.5))
	_panel.position = Vector2(target.x, -size.y - 30.0)
	var tween := create_tween().set_parallel(true)
	_slide_tween = tween
	tween.tween_property(_panel, "position", target, SLIDE_TIME) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_property(_panel, "modulate:a", 1.0, SLIDE_TIME * 0.7)

# Единый размер панели: высота — по содержимому, но не больше экрана.
# Без этой функции меню «прыгало»: после перестройки дочерние узлы ещё
# жили до конца кадра, и минимальный размер считался по старому набору.
func _fit_panel() -> void:
	if _panel == null or not is_instance_valid(_panel):
		return
	var viewport := get_viewport_rect().size
	if viewport.x <= 1.0 or viewport.y <= 1.0:
		return
	# Высоту берём у СОДЕРЖИМОГО, а не у панели: ScrollContainer сообщает
	# минимальную высоту 0, иначе меню схлопнулось бы до рамки.
	var body_min := _body.get_combined_minimum_size()
	var pad_top := 0.0
	var pad_bottom := 0.0
	var style := _panel.get_theme_stylebox("panel")
	if style != null:
		pad_top = style.content_margin_top
		pad_bottom = style.content_margin_bottom
	var content_height := body_min.y + pad_top + pad_bottom
	var max_height := maxf(160.0, viewport.y - 24.0)
	var max_width := maxf(float(PANEL_WIDTH), viewport.x - 24.0)
	_panel.size = Vector2(minf(maxf(float(PANEL_WIDTH), body_min.x), max_width),
			minf(content_height, max_height))

func close() -> void:
	if not _open:
		return
	if _slide_tween != null:
		_slide_tween.kill()
	_open = false
	var tween := create_tween().set_parallel(true)
	_slide_tween = tween
	tween.tween_property(_panel, "position:y", -_panel.size.y - 30.0, SLIDE_TIME * 0.7) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tween.tween_property(_panel, "modulate:a", 0.0, SLIDE_TIME * 0.5)
	tween.chain().tween_callback(func() -> void:
		if not _open:
			_overlay.visible = false)
	if hud != null and hud.has_method("block_player_input"):
		hud.block_player_input(false)

func toggle() -> void:
	if _open:
		close()
	else:
		open()

# ---------------------------------------------------------------- содержимое

func _rebuild() -> void:
	# remove_child сразу, queue_free — потом. Просто queue_free оставлял
	# старые строки в дереве до конца кадра: минимальный размер панели
	# считался по СТАРОМУ + НОВОМУ содержимому, и меню открывалось то
	# длинным, то коротким.
	for child in _body.get_children():
		_body.remove_child(child)
		child.queue_free()
	_body.add_child(_make_header())
	_body.add_child(_divider())
	match _form:
		"host":
			_body.add_child(_make_host_form())
		"join":
			_body.add_child(_make_join_form())
		"sound":
			_body.add_child(_make_sound_form())
		"display":
			_body.add_child(_make_display_form())
		"camera":
			_body.add_child(_make_camera_form())
		"report":
			_body.add_child(_make_report_form())
		_:
			_body.add_child(_make_buttons())
	# Строка статуса есть всегда и держит одинаковую высоту: сообщение
	# «Sending…» не должно растягивать меню.
	_status = _label("", 11, TEXT_MUTED)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.max_lines_visible = 2
	_status.clip_text = true
	_status.custom_minimum_size = Vector2(0, 30)
	_status.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_body.add_child(_status)

func _make_header() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)

	var logo := TextureRect.new()
	var texture = load("res://misc/MisBlocksPic.png")
	if texture is Texture2D:
		logo.texture = texture
	logo.custom_minimum_size = Vector2(30, 30)
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(logo)

	var title := _label("MisBlocks", 17, TEXT)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(title)
	return row

func _make_buttons() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)

	# Respawn доступен всегда: персонаж умирает и возрождается.
	box.add_child(_action_button("Respawn", _on_respawn))

	box.add_child(_action_button("Resume", _on_resume))
	if not OS.has_feature("web"):
		box.add_child(_action_button("Host a world", _on_open_host))
		box.add_child(_action_button("Join a server", _on_open_join))
	box.add_child(_action_button("Sound", _on_open_sound))
	box.add_child(_action_button("Display", _on_open_display))
	box.add_child(_action_button("Camera", _on_open_camera))
	box.add_child(_make_lock_row())
	box.add_child(_action_button("Report a player", _on_open_report))
	if root != null and bool(root.get("is_online")):
		box.add_child(_action_button("Disconnect", _on_disconnect))
	box.add_child(_action_button("Quit game", _on_quit, true))
	return box

func _on_resume() -> void:
	close()

func _on_respawn() -> void:
	if hud != null and hud.has_method("respawn_player"):
		hud.respawn_player()
	else:
		close()

func _on_open_host() -> void:
	_form = "host"
	_rebuild()

func _on_open_join() -> void:
	_form = "join"
	_rebuild()

func _on_open_sound() -> void:
	_form = "sound"
	_rebuild()

func _on_open_display() -> void:
	_form = "display"
	_rebuild()

func _on_open_camera() -> void:
	_form = "camera"
	_rebuild()

func _on_open_report() -> void:
	_form = "report"
	_rebuild()

func _on_back() -> void:
	_form = ""
	_rebuild()

func _on_disconnect() -> void:
	if root != null and root.has_method("disconnect_to_offline"):
		root.disconnect_to_offline()

func _on_quit() -> void:
	NetworkManager.stop()
	get_tree().quit()

# lock-режим: обычный переключатель ON/OFF.
func _make_lock_row() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var toggle := _toggle_button(_lock_mode_active())
	toggle.pressed.connect(func() -> void: _on_lock_toggled(toggle))
	row.add_child(toggle)
	var label := _label("Lock camera (mouse look)", 12, TEXT)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)
	return row

func _on_lock_toggled(toggle: Button) -> void:
	var enabled := toggle.button_pressed
	var player = root.get("player") if root != null else null
	if player != null and player.has_method("set_lock_mode"):
		player.set_lock_mode(enabled)

func _lock_mode_active() -> bool:
	if root == null:
		return false
	var player = root.get("player")
	return player != null and bool(player.get("lock_mode"))

func _make_sound_form() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.add_child(_section_title("Sound"))

	var volume_box := VBoxContainer.new()
	volume_box.add_theme_constant_override("separation", 4)
	var value_label := _label("", 11, TEXT_MUTED)
	_volume_slider = HSlider.new()
	_volume_slider.min_value = 0
	_volume_slider.max_value = 100
	_volume_slider.step = 5
	_volume_slider.value = roundf(SettingsScript.get_master_volume() * 100.0)
	_volume_slider.custom_minimum_size = Vector2(0, 24)
	_volume_slider.add_theme_stylebox_override("slider", UiKit.slider_track())
	_volume_slider.add_theme_stylebox_override("grabber_area", UiKit.slider_fill())
	_volume_slider.add_theme_stylebox_override("grabber_area_highlight",
			UiKit.slider_fill())
	value_label.text = "Master volume: " + str(int(_volume_slider.value)) + "%"
	_volume_slider.value_changed.connect(_on_volume_changed)
	volume_box.add_child(_volume_slider)
	volume_box.add_child(value_label)
	_volume_label = value_label
	box.add_child(volume_box)

	var mute_row := HBoxContainer.new()
	mute_row.add_theme_constant_override("separation", 8)
	var mute := _toggle_button(SettingsScript.get_master_volume() <= 0.001)
	mute.pressed.connect(func() -> void: _on_mute_toggled(mute))
	mute_row.add_child(mute)
	var mute_label := _label("Mute all sound", 12, TEXT)
	mute_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	mute_row.add_child(mute_label)
	box.add_child(mute_row)

	box.add_child(_form_buttons("Back", _on_back, true))
	return box

func _on_volume_changed(value: float) -> void:
	SettingsScript.set_master_volume(value / 100.0)
	if _volume_label != null and is_instance_valid(_volume_label):
		_volume_label.text = "Master volume: " + str(int(value)) + "%"

func _on_mute_toggled(toggle: Button) -> void:
	var muted := toggle.button_pressed
	SettingsScript.set_master_volume(0.0 if muted else 1.0)
	if _volume_slider != null and is_instance_valid(_volume_slider):
		_volume_slider.value = 0.0 if muted else 100.0

# ---- Display / UI scale ----
# По умолчанию 100%. Auto подбирает масштаб по DPI; остальные значения
# можно выбрать вручную без правки файлов на диске.
const UI_SCALE_VALUES := [-1.0, 1.0, 1.25, 1.5, 1.75, 2.0]
const UI_SCALE_NAMES := ["Auto (system)", "100%", "125%", "150%", "175%", "200%"]

func _make_display_form() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.add_child(_section_title("Display"))
	var desc := _label(
			"100% is the default. Auto matches the system scale; pick a larger value "
			+ "if the text is too small.", 11, TEXT_MUTED)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(desc)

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
	dropdown.item_selected.connect(_on_ui_scale_selected)
	box.add_child(dropdown)

	var discord_row := HBoxContainer.new()
	discord_row.add_theme_constant_override("separation", 8)
	var discord_toggle := _toggle_button(SettingsScript.get_discord_presence())
	discord_toggle.pressed.connect(func() -> void: _on_discord_toggled(discord_toggle))
	discord_row.add_child(discord_toggle)
	var discord_label := _label("Show activity in Discord", 12, TEXT)
	discord_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	discord_row.add_child(discord_label)
	box.add_child(discord_row)

	box.add_child(_form_buttons("Back", _on_back, true))
	return box

# ---- Camera ----
# Чувствительность и инверсия осей применяются к игровой камере сразу:
# Player читает Settings при каждом движении мыши, перезапуск не нужен.
func _make_camera_form() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.add_child(_section_title("Camera"))

	var desc := _label(
			"Mouse look speed and axis inversion. Applies to first and third person.",
			11, TEXT_MUTED)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(desc)

	var sens_box := VBoxContainer.new()
	sens_box.add_theme_constant_override("separation", 4)
	var sens_label := _label("", 11, TEXT_MUTED)
	_camera_slider = HSlider.new()
	_camera_slider.min_value = 10
	_camera_slider.max_value = 300
	_camera_slider.step = 5
	_camera_slider.value = roundf(SettingsScript.get_camera_sensitivity() * 100.0)
	_camera_slider.custom_minimum_size = Vector2(0, 24)
	_camera_slider.add_theme_stylebox_override("slider", UiKit.slider_track())
	_camera_slider.add_theme_stylebox_override("grabber_area", UiKit.slider_fill())
	_camera_slider.add_theme_stylebox_override("grabber_area_highlight",
			UiKit.slider_fill())
	sens_label.text = "Camera sensitivity: " + str(int(_camera_slider.value)) + "%"
	_camera_slider.value_changed.connect(_on_camera_sensitivity_changed)
	sens_box.add_child(_camera_slider)
	sens_box.add_child(sens_label)
	_camera_label = sens_label
	box.add_child(sens_box)

	var invert_x_row := HBoxContainer.new()
	invert_x_row.add_theme_constant_override("separation", 8)
	var invert_x := _toggle_button(SettingsScript.get_camera_invert_x())
	invert_x.pressed.connect(func() -> void: _on_camera_invert_x(invert_x))
	invert_x_row.add_child(invert_x)
	var invert_x_label := _label("Invert horizontal axis", 12, TEXT)
	invert_x_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	invert_x_row.add_child(invert_x_label)
	box.add_child(invert_x_row)

	var invert_y_row := HBoxContainer.new()
	invert_y_row.add_theme_constant_override("separation", 8)
	var invert_y := _toggle_button(SettingsScript.get_camera_invert_y())
	invert_y.pressed.connect(func() -> void: _on_camera_invert_y(invert_y))
	invert_y_row.add_child(invert_y)
	var invert_y_label := _label("Invert vertical axis", 12, TEXT)
	invert_y_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	invert_y_row.add_child(invert_y_label)
	box.add_child(invert_y_row)

	box.add_child(_form_buttons("Back", _on_back, true))
	return box

func _on_camera_sensitivity_changed(value: float) -> void:
	SettingsScript.set_camera_sensitivity(value / 100.0)
	if _camera_label != null and is_instance_valid(_camera_label):
		_camera_label.text = "Camera sensitivity: " + str(int(value)) + "%"

func _on_camera_invert_x(toggle: Button) -> void:
	SettingsScript.set_camera_invert_x(toggle.button_pressed)

func _on_camera_invert_y(toggle: Button) -> void:
	SettingsScript.set_camera_invert_y(toggle.button_pressed)

func _on_discord_toggled(toggle: Button) -> void:
	SettingsScript.set_discord_presence(toggle.button_pressed)
	# В редакторе/плейтесте активность не запускается: там аддон не нужен.
	if root == null or not root.has_method("is_client_mode") or not root.is_client_mode():
		return
	var presence = get_node_or_null("/root/DiscordPresence")
	if presence != null and presence.has_method("apply_settings"):
		presence.apply_settings()

func _on_ui_scale_selected(index: int) -> void:
	var at := clampi(index, 0, UI_SCALE_VALUES.size() - 1)
	SettingsScript.set_ui_scale(float(UI_SCALE_VALUES[at]))
	SettingsScript.apply_window_scale(SettingsScript.get_ui_scale())
	UIScaleScript.apply_windows(get_tree().root, SettingsScript.get_ui_scale())
	_form = "display"
	_rebuild()
	# После изменения масштаба окно меняет размер — возвращаем панель в центр.
	await get_tree().process_frame
	if _open and _panel != null and is_instance_valid(_panel):
		_fit_panel()
		var size := _panel.size
		var viewport := get_viewport_rect().size
		_panel.position = Vector2(
				(viewport.x - size.x) * 0.5,
				maxf(12.0, (viewport.y - size.y) * 0.5))

# Переключатель ON/OFF в общем стиле кнопок. В режиме toggle_mode кнопка
# сама берёт stylebox "pressed", когда включена.
func _toggle_button(is_on: bool) -> Button:
	var button := Button.new()
	button.toggle_mode = true
	button.button_pressed = is_on
	button.text = "ON" if is_on else "OFF"
	button.custom_minimum_size = Vector2(52, 26)
	button.add_theme_stylebox_override("normal", StylesheetScript.button_normal())
	button.add_theme_stylebox_override("hover", StylesheetScript.button_hover())
	button.add_theme_stylebox_override("pressed", StylesheetScript.button_pressed())
	button.add_theme_stylebox_override("focus", StylesheetScript.button_normal())
	button.add_theme_color_override("font_color", TEXT)
	button.add_theme_color_override("font_hover_color", TEXT_HOVER)
	button.add_theme_color_override("font_pressed_color", TEXT_HOVER)
	button.add_theme_font_size_override("font_size", 11)
	button.toggled.connect(func(on: bool) -> void:
		button.text = "ON" if on else "OFF")
	return button

func _make_report_form() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.add_child(_section_title("Report a player"))

	_report_list = OptionButton.new()
	_report_list.custom_minimum_size = Vector2(0, 28)
	_style_option(_report_list)
	var players: Array = root.roster() if root != null and root.has_method("roster") else []
	var own := str(session.username) if session != null else ""
	for entry in players:
		if not (entry is Dictionary):
			continue
		var nick := str(entry.get("nick", ""))
		if nick.is_empty() or nick == own:
			continue
		_report_list.add_item(nick)
	if _report_list.item_count == 0:
		box.add_child(_label("No other players here — host or join a server first.", 11, TEXT_MUTED))
	else:
		box.add_child(_report_list)

	_report_reason = TextEdit.new()
	_report_reason.placeholder_text = "What did they do? (at least 5 characters)"
	_report_reason.custom_minimum_size = Vector2(0, 64)
	_report_reason.add_theme_font_size_override("font_size", 12)
	_report_reason.add_theme_stylebox_override("normal", StylesheetScript.line_edit_normal())
	_report_reason.add_theme_stylebox_override("focus", StylesheetScript.line_edit_focus())
	_report_reason.add_theme_color_override("font_color", TEXT)
	_report_reason.add_theme_color_override("caret_color", TEXT)
	_report_reason.add_theme_color_override("font_placeholder_color", TEXT_MUTED)
	box.add_child(_report_reason)

	box.add_child(_form_buttons("Send report", _on_report_send, false))
	return box

func _form_buttons(confirm_text: String, on_confirm: Callable, back_only: bool) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var back_cb := on_confirm
	if not back_only:
		var confirm := _action_button(confirm_text, on_confirm)
		confirm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(confirm)
		back_cb = _on_back
	var back := _action_button("Back", back_cb)
	back.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(back)
	return row

func _make_host_form() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.add_child(_section_title("Host a world on this machine"))
	_port_edit = _edit(str(session.port) if session != null else "4242")
	box.add_child(_field("Port", _port_edit))
	if session != null and not str(session.session_code).is_empty():
		box.add_child(_label("Session code: " + str(session.session_code), 12, TEXT_MUTED))
	else:
		box.add_child(_label("Signed in? The session will be listed on misblocks.ru.", 11, TEXT_MUTED))
	box.add_child(_form_buttons("Start server", _on_host_confirm, false))
	return box

func _make_join_form() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.add_child(_section_title("Join a server or session"))
	_ip_edit = _edit("127.0.0.1")
	_ip_edit.text = str(session.host_ip) if session != null else "127.0.0.1"
	box.add_child(_field("Address or 6-character code", _ip_edit))
	_port_edit = _edit(str(session.port) if session != null else "4242")
	box.add_child(_field("Port", _port_edit))
	box.add_child(_form_buttons("Connect", _on_join_confirm, false))
	return box

# ---------------------------------------------------------------- действия

func _on_host_confirm() -> void:
	if root == null or not root.has_method("host_game"):
		return
	var port := int(_port_edit.text.strip_edges())
	if port <= 0 or port > 65535:
		port = 4242
	root.host_game(port)
	if session != null:
		session.port = port
		session.save_config()
	close()

func _on_join_confirm() -> void:
	if root == null or not root.has_method("join_game"):
		return
	var ip := _ip_edit.text.strip_edges()
	if ip.is_empty():
		ip = "127.0.0.1"
	# Не адрес, а код сессии с сайта: 6 символов без точек и двоеточий.
	if session != null and ip.length() == 6 and not ip.contains(".") and not ip.contains(":"):
		_set_status("Looking up session " + ip.to_upper() + "…", TEXT_MUTED)
		session.resolve_join(ip)
		return
	var port := int(_port_edit.text.strip_edges())
	if port <= 0 or port > 65535:
		port = 4242
	root.join_game(ip, port)
	if session != null:
		session.host_ip = ip
		session.port = port
		session.save_config()
	close()

func _on_join_resolved(host: String, port: int, _game_id: String, game_name: String) -> void:
	if root == null or not root.has_method("join_game"):
		return
	if session != null:
		session.host_ip = host
		session.port = port
		session.save_config()
	_set_status("Joining " + (game_name if not game_name.is_empty() else host) + "…", TEXT_MUTED)
	root.join_game(host, port)
	close()

func _on_join_failed(message: String) -> void:
	_set_status(message, TEXT_ERROR)

func _on_report_send() -> void:
	if session == null:
		return
	if not session.is_signed_in():
		_set_status("Sign in on the site to send reports.", TEXT_ERROR)
		return
	if _report_list == null or _report_list.item_count == 0:
		_set_status("No other players to report.", TEXT_ERROR)
		return
	var nick := _report_list.get_item_text(_report_list.selected)
	var reason := _report_reason.text.strip_edges()
	if nick.is_empty() or reason.length() < 5:
		_set_status("Pick a player and describe the problem (5+ characters).", TEXT_ERROR)
		return
	_set_status("Sending…", TEXT_MUTED)
	api.report_player(str(session.site_url), str(session.token), nick, reason)

func _on_action_done(message: String) -> void:
	_set_status(message, TEXT_OK)
	_form = ""
	await get_tree().create_timer(1.2).timeout
	if _open and _form == "":
		_rebuild()

func _on_action_failed(message: String) -> void:
	_set_status(message, TEXT_ERROR)

# ---------------------------------------------------------------- мелочи UI

func _set_status(text: String, color: Color) -> void:
	if _status == null or not is_instance_valid(_status):
		var children := _body.get_children()
		if children.size() > 0:
			_status = children[children.size() - 1] as Label
	if _status != null:
		_status.text = text
		_status.add_theme_color_override("font_color", color)

func _label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label

# Заголовок раздела формы: чуть крупнее и с мягким зелёным акцентом,
# чтобы пункты меню читались как разделы, а не как сплошной список.
func _section_title(text: String) -> Label:
	var label := _label(text, 14, Color(0.78, 0.92, 0.78))
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
	label.add_theme_constant_override("shadow_offset_x", 1)
	label.add_theme_constant_override("shadow_offset_y", 1)
	return label

func _edit(placeholder: String, secret: bool = false) -> LineEdit:
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder
	edit.secret = secret
	edit.custom_minimum_size = Vector2(0, 28)
	edit.add_theme_stylebox_override("normal", StylesheetScript.line_edit_normal())
	edit.add_theme_stylebox_override("focus", StylesheetScript.line_edit_focus())
	edit.add_theme_color_override("font_color", TEXT)
	edit.add_theme_color_override("caret_color", TEXT)
	edit.add_theme_color_override("font_placeholder_color", TEXT_MUTED)
	edit.add_theme_font_size_override("font_size", 12)
	return edit

func _field(caption: String, control: Control) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var label := _label(caption, 11, TEXT_MUTED)
	label.custom_minimum_size = Vector2(64, 0)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	return row

# Выпадающие списки меню — в том же тёмном стиле, что кнопки и поля.
func _style_option(opt: OptionButton) -> void:
	opt.custom_minimum_size = Vector2(0, 28)
	opt.add_theme_stylebox_override("normal", StylesheetScript.button_normal())
	opt.add_theme_stylebox_override("hover", StylesheetScript.button_hover())
	opt.add_theme_stylebox_override("pressed", StylesheetScript.button_pressed())
	opt.add_theme_stylebox_override("focus", StylesheetScript.button_normal())
	opt.add_theme_color_override("font_color", TEXT)
	opt.add_theme_color_override("font_hover_color", TEXT_HOVER)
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

func _action_button(text: String, on_press: Callable, danger: bool = false) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, 32)
	button.add_theme_stylebox_override("normal", StylesheetScript.button_normal())
	button.add_theme_stylebox_override("hover", StylesheetScript.button_hover())
	button.add_theme_stylebox_override("pressed", StylesheetScript.button_pressed())
	button.add_theme_stylebox_override("focus", StylesheetScript.button_normal())
	button.add_theme_color_override("font_color", TEXT_ERROR if danger else TEXT)
	button.add_theme_color_override("font_hover_color",
			TEXT_ERROR.lightened(0.15) if danger else TEXT_HOVER)
	button.add_theme_color_override("font_pressed_color",
			TEXT_ERROR.darkened(0.1) if danger else TEXT_HOVER)
	button.add_theme_font_size_override("font_size", 12)
	button.pressed.connect(on_press)
	return button

func _divider() -> Control:
	var line := ColorRect.new()
	line.color = BORDER
	line.custom_minimum_size = Vector2(0, 1)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return line
