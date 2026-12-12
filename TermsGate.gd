extends CanvasLayer

# ==================== TermsGate.gd ====================
# Обязательное окно Terms of Service при ПЕРВОМ запуске игры. Пока игрок
# не отметил галочку и не нажал Accept, управление персонажем заблокировано.
# После согласия выбор сохраняется в settings.cfg (Settings.accept_terms),
# и окно больше не показывается.
#
# Почему в клиенте, а не только на сайте: игра запускается и как отдельный
# клиент, и кнопкой Play из редактора — в обоих случаях правила должны быть
# приняты до начала игры.

signal accepted

const StylesheetScript = preload("res://Stylesheet.gd")
const SettingsScript = preload("res://Settings.gd")
const SnapCheckScript = preload("res://SnapCheck.gd")

const TERMS_URL := "https://misblocks.ru/terms.html"
const TERMS_TEXT := "I have read and agree to the Terms of Service, and I understand that I am responsible for my actions and content on MisBlocks, whether or not I have read them."

var _check: SnapCheck
var _accept_btn: Button


func _ready() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS

	# Затемнение мира под окном и перехват мыши: клики не должны уходить
	# в игру, пока правила не приняты.
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.62)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var panel := PanelContainer.new()
	var view_w: float = get_viewport().get_visible_rect().size.x
	var panel_w: float = minf(560.0, maxf(280.0, view_w - 24.0))
	panel.custom_minimum_size = Vector2(panel_w, 0)
	panel.add_theme_stylebox_override("panel", StylesheetScript.popup_window_style())
	center.add_child(panel)

	var col := VBoxContainer.new()
	col.custom_minimum_size = Vector2(minf(540.0, panel_w - 20.0), 0)
	col.add_theme_constant_override("separation", 14)
	panel.add_child(col)

	var title := Label.new()
	title.text = "Terms of Service"
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_color_override("font_color", StylesheetScript.BUTTON_TEXT_HOVER)
	col.add_child(title)

	var intro := Label.new()
	intro.text = "Before you start playing, please read and accept the Terms of Service. " \
			+ "You must accept them to continue."
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.add_theme_font_size_override("font_size", 13)
	intro.add_theme_color_override("font_color", StylesheetScript.BUTTON_TEXT)
	col.add_child(intro)

	var link := LinkButton.new()
	link.text = "Read the Terms of Service"
	link.focus_mode = Control.FOCUS_NONE
	link.add_theme_color_override("font_color", Color(0.40, 0.78, 0.57))
	link.add_theme_color_override("font_hover_color", Color(0.55, 0.90, 0.70))
	link.add_theme_font_size_override("font_size", 13)
	link.pressed.connect(func(): OS.shell_open(TERMS_URL))
	col.add_child(link)

	var sep := HSeparator.new()
	col.add_child(sep)

	# Галочка + переносимый текст: CheckBox не умеет переносить длинную
	# подпись, поэтому рядом стоит Label, клик по нему тоже переключает.
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.custom_minimum_size = Vector2(0, 44)
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	row.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			_check.toggle()
		elif ev is InputEventScreenTouch and ev.pressed:
			_check.toggle())
	col.add_child(row)

	_check = SnapCheckScript.new()
	_check.set_checked(false)
	_check.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_check.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_check.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_check.toggled.connect(_on_toggled)
	row.add_child(_check)

	var text := Label.new()
	text.text = TERMS_TEXT
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_font_size_override("font_size", 13)
	text.add_theme_color_override("font_color", StylesheetScript.BUTTON_TEXT)
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(text)

	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	col.add_child(buttons)

	_accept_btn = Button.new()
	_accept_btn.text = "Accept and Play"
	_accept_btn.focus_mode = Control.FOCUS_NONE
	_accept_btn.disabled = true
	_accept_btn.custom_minimum_size = Vector2(0, 34)
	_accept_btn.add_theme_stylebox_override("normal", StylesheetScript.button_normal())
	_accept_btn.add_theme_stylebox_override("hover", StylesheetScript.button_hover())
	_accept_btn.add_theme_stylebox_override("pressed", StylesheetScript.button_pressed())
	_accept_btn.add_theme_stylebox_override("disabled", StylesheetScript.button_normal())
	_accept_btn.add_theme_color_override("font_color", StylesheetScript.BUTTON_TEXT)
	_accept_btn.add_theme_color_override("font_hover_color", StylesheetScript.BUTTON_TEXT_HOVER)
	_accept_btn.add_theme_color_override("font_disabled_color", Color(0.45, 0.45, 0.48))
	_accept_btn.pressed.connect(_on_accept)
	buttons.add_child(_accept_btn)


func _on_toggled(on: bool) -> void:
	if _accept_btn != null:
		_accept_btn.disabled = not on


func _on_accept() -> void:
	if _check == null or not _check.checked:
		return
	SettingsScript.accept_terms()
	accepted.emit()
	queue_free()
