extends PanelContainer

# ==================== PlayerListPanel.gd ====================
# Список игроков на сервере (правый верхний угол, «приклеен» к краю).
#
# Данные приходят от хоста сообщением roster: [{id, nick, host, rtt}].
# Пинг измеряет только хост (ENet отдаёт RTT лишь для своих пиров), поэтому
# клиенты показывают готовое число.
#
# Панель не перехватывает мышь: клик по ней должен попадать в мир.
# Скрывается/показывается по Tab — плавно выезжает вправо, как меню сверху.

const StylesheetScript = preload("res://Stylesheet.gd")
const SettingsScript = preload("res://Settings.gd")
const UiKit = preload("res://client/ClientUiKit.gd")

const PANEL_WIDTH := 240
const SLIDE_TIME := 0.22

var _title: Label
var _rows: VBoxContainer
var _open := true
var _tween: Tween = null
var _panel_width := PANEL_WIDTH

func setup() -> void:
	# Ширина в дизайнерских координатах — scaling делает движок.
	_panel_width = PANEL_WIDTH
	# reset_size() в set_players() ставит размер по минимальному размеру
	# содержимого. Без custom_minimum_size панель после этого становилась
	# уже 240 px и отходила от правого края — обратно к краю она вставала
	# только после открытия (open() задаёт offsets заново).
	custom_minimum_size = Vector2(_panel_width, 0)
	anchor_left = 1.0
	anchor_right = 1.0
	anchor_top = 0.0
	anchor_bottom = 0.0
	offset_left = -_panel_width
	offset_right = 0
	offset_top = 0
	offset_bottom = 0
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_stylebox_override("panel", UiKit.menu_panel_style(10))

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)

	_title = Label.new()
	_title.text = "Players"
	_title.add_theme_font_size_override("font_size", 14)
	_title.add_theme_color_override("font_color", Color(0.78, 0.92, 0.78))
	_title.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	_title.add_theme_constant_override("outline_size", 3)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_title)

	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", 3)
	_rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_rows)

	reset_size()

# ---------------------------------------------------------------- данные

func set_players(players: Array, maximum: int) -> void:
	# remove_child + queue_free, а не просто queue_free: удалённые строки
	# остаются в дереве до конца кадра и раздувают панель — она «прыгает»
	# то короткая, то длинная.
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	var total := players.size()
	_title.text = "Players  " + str(total) + ("" if maximum <= 0 else " / " + str(maximum))
	for entry in players:
		if not (entry is Dictionary):
			continue
		_rows.add_child(_make_row(entry))
	if not _open and total > 1:
		# Кто-то зашёл — показать список, чтобы это не пропустили.
		open()
	reset_size()

func _make_row(entry: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var nick := Label.new()
	nick.text = str(entry.get("nick", "Player"))
	nick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nick.add_theme_font_size_override("font_size", 13)
	nick.add_theme_color_override("font_color", Color(0.9, 0.94, 0.9))
	nick.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(nick)

	var tag := Label.new()
	tag.add_theme_font_size_override("font_size", 11)
	tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if bool(entry.get("host", false)):
		tag.text = "host"
		tag.add_theme_color_override("font_color", Color(1.0, 0.85, 0.45))
	else:
		var rtt := int(entry.get("rtt", -1))
		tag.text = "—" if rtt < 0 else str(rtt) + " ms"
		tag.add_theme_color_override("font_color", _rtt_color(rtt))
	row.add_child(tag)
	return row

func _rtt_color(rtt: int) -> Color:
	if rtt < 0:
		return Color(0.6, 0.6, 0.6)
	if rtt <= 80:
		return Color(0.55, 0.9, 0.6)
	if rtt <= 180:
		return Color(0.95, 0.85, 0.45)
	return Color(1.0, 0.5, 0.45)

# ---------------------------------------------------------------- показ/скрытие

func is_open() -> bool:
	return _open

func toggle() -> void:
	if _open:
		close()
	else:
		open()

# Выезд вправо за край экрана + растворение (тот же приём, что у меню).
func open() -> void:
	if _open and visible and modulate.a >= 1.0:
		return
	_open = true
	visible = true
	modulate.a = 0.0
	# Панель приклеена к правому краю: анимируем offsets (anchors right), а не
	# position — иначе при изменении размера окна она уезжает.
	offset_left = 0.0
	offset_right = float(_panel_width)
	_kill_tween()
	_tween = create_tween().set_parallel(true)
	_tween.tween_property(self, "offset_left", float(-_panel_width), SLIDE_TIME) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "offset_right", 0.0, SLIDE_TIME) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "modulate:a", 1.0, SLIDE_TIME)

func close() -> void:
	if not _open:
		return
	_open = false
	_kill_tween()
	_tween = create_tween().set_parallel(true)
	_tween.tween_property(self, "offset_left", 0.0, SLIDE_TIME) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_tween.tween_property(self, "offset_right", float(_panel_width), SLIDE_TIME) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_tween.tween_property(self, "modulate:a", 0.0, SLIDE_TIME)
	_tween.chain().tween_callback(func() -> void:
		if not _open:
			visible = false)

func _kill_tween() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null
