extends Control

# ==================== ChatPanel.gd ====================
# Окно чата игрового клиента: история сообщений, поле ввода и команды.
#
# Управление:
#   Enter или T — открыть ввод (игрок при этом перестаёт двигаться),
#   Enter — отправить и закрыть, Esc — закрыть без отправки,
#   /w <ник> <текст> — личное сообщение, /help — подсказка, /clear — очистить.
#
# История — RichTextLabel: строки кладутся через push_color/add_text, а не
# через bbcode, поэтому чужой текст не может вставить разметку. Максимум
# CHAT_HISTORY_MAX строк: при переполнении удаляется самый старый абзац,
# без полной перерисовки всего лога.

signal unread_changed(count: int)

const StylesheetScript = preload("res://Stylesheet.gd")
const NetProtocolScript = preload("res://NetProtocol.gd")
const UiKit = preload("res://client/ClientUiKit.gd")

const MAX_LINES := NetProtocolScript.CHAT_HISTORY_MAX

const PANEL_LEFT := 10.0
const PANEL_RIGHT := 646.0
const CHAT_TOP := 48.0
const ROW_GAP := 4.0
const EMOJI_HEIGHT := 36.0
const ROW_HEIGHT := 32.0
const HINT_HEIGHT := 18.0
const SEND_WIDTH := 84.0
const INPUT_GAP := 6.0
const HISTORY_CLOSED_HEIGHT := 190.0
const HISTORY_OPEN_HEIGHT := 310.0
const EMOJI_MIN_WIDTH := 28.0

const NICK_COLORS := {
	"public": Color(0.86, 0.93, 0.88),
	"private": Color(1.0, 0.80, 0.95),
	"system": Color(0.70, 0.74, 0.76),
	"error": Color(1.0, 0.45, 0.40),
}

var service = null
var hud = null

var _history: RichTextLabel
var _input: LineEdit
var _hint: Label
var _tools: HBoxContainer
var _emoji_panel: HBoxContainer
var _send_btn: Button
var _lines: Array = []
var _open := false
# Непрочитанные сообщения (пока история скрыта).
var _unread := 0

# ---------------------------------------------------------------- сборка

func setup(hud_node, chat_service) -> void:
	hud = hud_node
	service = chat_service
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()

func _build() -> void:
	_history = RichTextLabel.new()
	_history.anchor_left = 0.0
	_history.anchor_top = 0.0
	_history.anchor_right = 0.0
	_history.anchor_bottom = 0.0
	_history.offset_left = PANEL_LEFT
	_history.offset_top = CHAT_TOP
	_history.offset_right = PANEL_RIGHT
	_history.offset_bottom = CHAT_TOP + HISTORY_CLOSED_HEIGHT
	_history.bbcode_enabled = false
	_history.scroll_active = true
	_history.scroll_following = true
	_history.selection_enabled = false
	_history.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_history.add_theme_stylebox_override("normal", _box_style(0.35))
	_history.add_theme_font_size_override("normal_font_size", 12)
	_history.add_theme_color_override("default_color", Color(0.92, 0.94, 0.92))
	# Пустой чат не показываем: иначе поверх мира всегда висит большой тёмный
	# прямоугольник, хотя игрок ещё ничего не писал.
	_history.visible = false
	add_child(_history)

	_emoji_panel = HBoxContainer.new()
	_emoji_panel.anchor_left = 0.0
	_emoji_panel.anchor_top = 0.0
	_emoji_panel.anchor_right = 0.0
	_emoji_panel.anchor_bottom = 0.0
	_emoji_panel.offset_left = PANEL_LEFT
	_emoji_panel.offset_top = CHAT_TOP
	_emoji_panel.offset_right = PANEL_RIGHT
	_emoji_panel.offset_bottom = CHAT_TOP + EMOJI_HEIGHT
	_emoji_panel.add_theme_constant_override("separation", 2)
	_emoji_panel.visible = false
	add_child(_emoji_panel)
	var emojis := ["😀", "😂", "😊", "😍", "😎", "😢", "😡", "👍", "👎", "👏",
			"🙏", "🔥", "✨", "🎉", "💯", "❤️", "⭐", "🎮", "🚀", "🏆"]
	for emoji in emojis:
		var btn := _tool_button(emoji, 16, EMOJI_MIN_WIDTH)
		btn.pressed.connect(_insert_emoji.bind(emoji))
		_emoji_panel.add_child(btn)

	_tools = HBoxContainer.new()
	_tools.anchor_left = 0.0
	_tools.anchor_top = 0.0
	_tools.anchor_right = 0.0
	_tools.anchor_bottom = 0.0
	_tools.offset_left = PANEL_LEFT
	_tools.offset_top = CHAT_TOP
	_tools.offset_right = PANEL_RIGHT
	_tools.offset_bottom = CHAT_TOP + ROW_HEIGHT
	_tools.add_theme_constant_override("separation", 3)
	_tools.mouse_filter = Control.MOUSE_FILTER_STOP
	_tools.visible = false
	add_child(_tools)
	var bold := _tool_button("B", 12)
	bold.pressed.connect(_wrap_selection.bind("**", "**"))
	_tools.add_child(bold)
	var italic := _tool_button("I", 12)
	italic.pressed.connect(_wrap_selection.bind("*", "*"))
	_tools.add_child(italic)
	var underline := _tool_button("U", 12)
	underline.pressed.connect(_wrap_selection.bind("__", "__"))
	_tools.add_child(underline)
	var strike := _tool_button("S", 12)
	strike.pressed.connect(_wrap_selection.bind("~~", "~~"))
	_tools.add_child(strike)
	var code := _tool_button("</>", 11)
	code.pressed.connect(_wrap_selection.bind("`", "`"))
	_tools.add_child(code)
	var emoji := _tool_button("☺", 14)
	emoji.pressed.connect(_toggle_emoji)
	_tools.add_child(emoji)

	_input = LineEdit.new()
	_input.anchor_left = 0.0
	_input.anchor_top = 0.0
	_input.anchor_right = 0.0
	_input.anchor_bottom = 0.0
	_input.offset_left = PANEL_LEFT
	_input.offset_top = CHAT_TOP
	_input.offset_right = PANEL_RIGHT - SEND_WIDTH - INPUT_GAP
	_input.offset_bottom = CHAT_TOP + ROW_HEIGHT
	_input.placeholder_text = "Message (**bold**, *italic*, `code`)"
	_input.max_length = NetProtocolScript.CHAT_TEXT_MAX
	_input.visible = false
	_input.add_theme_stylebox_override("normal", StylesheetScript.line_edit_normal())
	_input.add_theme_stylebox_override("focus", StylesheetScript.line_edit_focus())
	_input.add_theme_color_override("font_color", StylesheetScript.BUTTON_TEXT)
	_input.add_theme_color_override("caret_color", StylesheetScript.BUTTON_TEXT)
	_input.add_theme_color_override("font_placeholder_color", Color(0.55, 0.55, 0.55))
	_input.add_theme_font_size_override("font_size", 12)
	_input.text_submitted.connect(_on_submitted)
	add_child(_input)

	_send_btn = _tool_button("Send", 12)
	_send_btn.anchor_left = 0.0
	_send_btn.anchor_top = 0.0
	_send_btn.anchor_right = 0.0
	_send_btn.anchor_bottom = 0.0
	_send_btn.offset_left = PANEL_RIGHT - SEND_WIDTH
	_send_btn.offset_top = CHAT_TOP
	_send_btn.offset_right = PANEL_RIGHT
	_send_btn.offset_bottom = CHAT_TOP + ROW_HEIGHT
	_send_btn.visible = false
	_send_btn.pressed.connect(_on_send_pressed)
	add_child(_send_btn)

	_hint = Label.new()
	_hint.anchor_left = 0.0
	_hint.anchor_top = 0.0
	_hint.anchor_right = 0.0
	_hint.anchor_bottom = 0.0
	_hint.offset_left = PANEL_LEFT
	_hint.offset_top = CHAT_TOP
	_hint.offset_right = PANEL_RIGHT
	_hint.offset_bottom = CHAT_TOP + HINT_HEIGHT
	_hint.text = "Enter — send   Esc — cancel"
	UiKit.style_overlay_label(_hint, 11, Color(0.72, 0.76, 0.72))
	_hint.visible = false
	add_child(_hint)
	_apply_chat_layout()

func _tool_button(text: String, font_size: int, min_width: float = 34.0) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(min_width, 28)
	button.add_theme_stylebox_override("normal", StylesheetScript.button_normal())
	button.add_theme_stylebox_override("hover", StylesheetScript.button_hover())
	button.add_theme_stylebox_override("pressed", StylesheetScript.button_pressed())
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	button.add_theme_color_override("font_color", StylesheetScript.BUTTON_TEXT)
	button.add_theme_font_size_override("font_size", font_size)
	return button

func _box_style(alpha: float = 0.55) -> StyleBoxFlat:
	var style: StyleBoxFlat = StylesheetScript.popup_menu_style().duplicate()
	# Рамка вокруг чата не нужна: полупрозрачный фон сам отделяет историю
	# от мира, а линия по краю выглядит как лишняя коробка.
	style.set_border_width_all(0)
	# Полупрозрачный фон: чат лежит поверх 3D-мира, глухая плашка мешает.
	var bg := style.bg_color
	bg.a = alpha
	style.bg_color = bg
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 6
	style.content_margin_bottom = 6
	return style

# ---------------------------------------------------------------- ввод

func is_input_open() -> bool:
	return _open

func open_input() -> void:
	if _open or hud == null:
		return
	if hud.has_method("is_menu_open") and hud.is_menu_open():
		return
	_open = true
	_input.text = ""
	_input.visible = true
	_tools.visible = true
	_send_btn.visible = true
	_emoji_panel.visible = false
	_hint.visible = true
	_hint.text = "Enter — send   Esc — cancel"
	_input.grab_focus()
	_set_unread(0)
	if not _lines.is_empty():
		_history.visible = true
		_history.modulate.a = 1.0
	_apply_chat_layout()
	if hud.has_method("block_player_input"):
		hud.block_player_input(true)

func _apply_chat_layout() -> void:
	if _history == null:
		return
	if _open:
		var y := CHAT_TOP
		if _emoji_panel != null and _emoji_panel.visible:
			_emoji_panel.offset_top = y
			_emoji_panel.offset_bottom = y + EMOJI_HEIGHT
			y += EMOJI_HEIGHT + ROW_GAP
		_tools.offset_top = y
		_tools.offset_bottom = y + ROW_HEIGHT
		y += ROW_HEIGHT + ROW_GAP
		_input.offset_top = y
		_input.offset_bottom = y + ROW_HEIGHT
		_send_btn.offset_top = y
		_send_btn.offset_bottom = y + ROW_HEIGHT
		y += ROW_HEIGHT + ROW_GAP
		_hint.offset_top = y
		_hint.offset_bottom = y + HINT_HEIGHT
		y += HINT_HEIGHT + 6.0
		_history.offset_top = y
		_history.offset_bottom = y + HISTORY_OPEN_HEIGHT
	else:
		_history.offset_top = CHAT_TOP
		_history.offset_bottom = CHAT_TOP + HISTORY_CLOSED_HEIGHT
	_history.add_theme_stylebox_override("normal", _box_style(0.55 if _open else 0.35))
	if _history.visible:
		_history.modulate.a = 1.0

func unread() -> int:
	return _unread

# История сейчас на экране (ввод при этом может быть закрыт).
func is_history_visible() -> bool:
	return _history != null and _history.visible

func hide_history() -> void:
	if _history == null:
		return
	_history.visible = false
	_history.modulate.a = 1.0

func toggle() -> void:
	if _open:
		close_input()
		hide_history()
	elif is_history_visible():
		hide_history()
	else:
		open_input()

func _set_unread(count: int) -> void:
	if count == _unread:
		return
	_unread = count
	unread_changed.emit(_unread)

func close_input() -> void:
	var was_open := _open
	_open = false
	_input.visible = false
	_tools.visible = false
	_send_btn.visible = false
	_emoji_panel.visible = false
	_hint.visible = false
	_input.release_focus()
	_apply_chat_layout()
	if was_open and hud != null and hud.has_method("block_player_input"):
		hud.block_player_input(false)

func close_input_silent() -> void:
	_open = false
	_input.visible = false
	_tools.visible = false
	_send_btn.visible = false
	_emoji_panel.visible = false
	_hint.visible = false
	_input.release_focus()
	_apply_chat_layout()

func _on_submitted(text: String) -> void:
	if service != null and service.has_method("send"):
		service.send(text)
	_input.text = ""
	close_input()

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var key := (event as InputEventKey).keycode
	if _open:
		if key == KEY_ESCAPE:
			close_input()
			get_viewport().set_input_as_handled()
		return
	var menu_open: bool = hud != null and hud.has_method("is_menu_open") \
			and hud.is_menu_open()
	var console_open: bool = hud != null and hud.get("dev_console") != null \
			and hud.dev_console.is_open()
	if menu_open or console_open:
		return
	if key == KEY_ENTER or key == KEY_KP_ENTER or key == KEY_T:
		open_input()
		get_viewport().set_input_as_handled()

# ---------------------------------------------------------------- история

func add_line(from: String, text: String, kind: String) -> void:
	var entry := {"from": from, "text": text, "kind": kind}
	_lines.append(entry)
	var live := kind != "system"
	_history.visible = true
	if not _open and live:
		_unread += 1
		unread_changed.emit(_unread)
	elif _open:
		_set_unread(0)
	if _lines.size() > MAX_LINES:
		_lines.pop_front()
		if _history.has_method("remove_paragraph") and _history.get_paragraph_count() > 0:
			_history.remove_paragraph(0)
		else:
			_rebuild()
			return
	_draw_line(entry)
	_scroll_to_end()

func clear() -> void:
	_lines.clear()
	_history.clear()
	_history.visible = false
	_set_unread(0)

# Имя не _draw: так называется виртуальный метод Control (перерисовка).
func _draw_line(entry: Dictionary) -> void:
	var kind := str(entry.get("kind", "public"))
	var nick := str(entry.get("from", ""))
	var text := str(entry.get("text", ""))
	var color: Color = NICK_COLORS.get(kind, NICK_COLORS["public"])
	if kind == "system":
		_history.push_color(color)
		_history.add_text("— " + text)
		_history.pop()
		_history.newline()
		return
	_history.push_color(_nick_color(nick))
	_history.add_text(nick + ": ")
	_history.pop()
	_history.push_color(color)
	_add_formatted(text)
	_history.pop()
	_history.newline()

func _add_formatted(text: String) -> void:
	var markers := ["**", "__", "~~", "*", "`"]
	var i := 0
	while i < text.length():
		var marker := ""
		var pos := text.length() + 1
		for candidate in markers:
			var found := text.find(candidate, i)
			if found != -1 and found < pos:
				marker = candidate
				pos = found
		if marker.is_empty():
			_history.add_text(text.substr(i))
			return
		if pos > i:
			_history.add_text(text.substr(i, pos - i))
		var close := text.find(marker, pos + marker.length())
		if close == -1:
			_history.add_text(text.substr(pos))
			return
		var inner := text.substr(pos + marker.length(), close - pos - marker.length())
		if marker == "**":
			_history.push_bold()
		elif marker == "*":
			_history.push_italic()
		elif marker == "__":
			_history.push_underline()
		else:
			_history.push_color(Color(0.72, 0.80, 0.86))
		_history.add_text(inner)
		_history.pop()
		i = close + marker.length()

func _wrap_selection(before: String, after: String) -> void:
	if _input == null:
		return
	var start := _input.get_selection_from_column()
	var end := _input.get_selection_to_column()
	if start == end:
		start = _input.get_cursor_column()
		end = start
	var selected := _input.text.substr(start, end - start)
	if selected.is_empty():
		selected = "text"
	_input.text = _input.text.substr(0, start) + before + selected + after + _input.text.substr(end)
	_input.select(start + before.length(), start + before.length() + selected.length())
	_input.grab_focus()

func _insert_emoji(emoji: String) -> void:
	if _input == null:
		return
	var start := _input.get_selection_from_column()
	var end := _input.get_selection_to_column()
	if start == end:
		start = _input.get_cursor_column()
		end = start
	_input.text = _input.text.substr(0, start) + emoji + _input.text.substr(end)
	_input.select(start + emoji.length(), start + emoji.length())
	_input.grab_focus()

func _toggle_emoji() -> void:
	if _emoji_panel != null:
		_emoji_panel.visible = not _emoji_panel.visible
		_apply_chat_layout()

func _on_send_pressed() -> void:
	if _input == null:
		return
	var text := _input.text
	_input.text = ""
	close_input()
	if service != null and service.has_method("send"):
		service.send(text)

func _rebuild() -> void:
	_history.clear()
	for entry in _lines:
		_draw_line(entry)
	_scroll_to_end()

func _scroll_to_end() -> void:
	# RichTextLabel с scroll_following сам прыгает вниз; прокрутка на случай,
	# если пользователь успел увести её вверх и хочет остаться там.
	_history.scroll_to_line(maxi(0, _history.get_line_count() - 1))

func _nick_color(nick: String) -> Color:
	var hash := 0
	for i in nick.length():
		hash = (hash * 31 + nick.unicode_at(i)) % 360
	return Color.from_hsv(float(hash) / 360.0, 0.42, 1.0)
