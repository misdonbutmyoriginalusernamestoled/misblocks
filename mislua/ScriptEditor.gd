extends PanelContainer
class_name MisLuaScriptEditor

# ==================== ScriptEditor.gd ====================
# Вкладка редактора скрипта MisLua: CodeEdit на всю площадь + меню
# действий (Save/Run/Delete) в шапке вкладки. Привязка к блоку задаётся
# автоматически при вставке скрипта в блок (Explorer), ParentId не
# редактируется здесь. Вывод (output.print / ошибки) уходит в нативное окно
# Output (MisLuaConsole) — Test/Debug -> Output.

var _editor = null            # EditorUIBuilder (для доступа к GameMain/Connector)
var _current_script_id := ""

# Публичный доступ к открытому скрипту (используется EditorUIBuilder)
var current_script_id: String:
	get:
		return _current_script_id
# Запущенный из Run рантайм: тикает каждый кадр, пока не нажат Stop
var _debug_rt: MisLuaRuntime

# UI
var code_edit: CodeEdit
var script_name_label: Label
var menu_btn: MenuButton
var server_check: CheckBox
var hint_label: Label
# Панель ошибок внизу редактора (красным) — live-валидация и ошибки Run
var error_panel: PanelContainer
var error_label: Label
# Своё меню автодополнения: PopupPanel + ItemList (у ItemList есть select())
var completion_panel: PopupPanel
var completion_list: ItemList
var completion_preview: Label
var _cc_options: Array = []   # [[display, insert, desc], ...]
var _cc_start := 0            # позиция в строке, с которой заменяем текст

const MENU_SAVE = 0
const MENU_RUN = 1
const MENU_STOP = 3
const MENU_DELETE = 2

const MONO_FONT = "res://addons/fonts/JetBrainsMono-Regular.ttf"

func init(editor_ui) -> void:
	_editor = editor_ui
	_build_ui()
	_update_ui()

# Живой тик запущенного из Run скрипта (циклы с wait() продолжают работать)
func _process(delta):
	if _debug_rt and _debug_rt.active_count() > 0:
		_debug_rt.process_frame(delta)
		# Runtime-ошибки (например, во время wait-цикла) — сразу в панель
		for e in _debug_rt.entries:
			if e["state"] == "error":
				_show_error(str(e["vm"].error))

func _build_ui():
	add_theme_stylebox_override("panel", Stylesheet.panel_style())

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 4)
	add_child(vbox)

	# ---- шапка вкладки: меню (☰) + имя скрипта + крестик закрытия ----
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 6)

	menu_btn = MenuButton.new()
	menu_btn.text = "☰"
	menu_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	menu_btn.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	menu_btn.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	menu_btn.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	menu_btn.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	var popup := menu_btn.get_popup()
	popup.add_theme_stylebox_override("panel", Stylesheet.popup_menu_style())
	popup.add_theme_stylebox_override("normal", Stylesheet.popup_item_normal())
	popup.add_theme_stylebox_override("hover", Stylesheet.popup_item_hover())
	popup.add_theme_stylebox_override("pressed", Stylesheet.popup_item_pressed())
	popup.add_theme_color_override("font_color", Stylesheet.POPUP_TEXT_COLOR)
	popup.add_item("Save", MENU_SAVE, KEY_S | KEY_MASK_CTRL)
	popup.add_item("Run", MENU_RUN, KEY_R | KEY_MASK_CTRL)
	popup.add_item("Stop", MENU_STOP)
	popup.add_separator()
	popup.add_item("Delete", MENU_DELETE, KEY_DELETE)
	popup.id_pressed.connect(_on_menu_action)
	header.add_child(menu_btn)

	script_name_label = Label.new()
	script_name_label.text = "-"
	script_name_label.add_theme_color_override("font_color", Color(0.95, 0.95, 1.0))
	script_name_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(script_name_label)

	server_check = CheckBox.new()
	server_check.text = "Server script"
	server_check.tooltip_text = "Run this script only on the host/server. Unchecked = run locally on every client."
	server_check.focus_mode = Control.FOCUS_NONE
	server_check.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	server_check.add_theme_font_size_override("font_size", 12)
	server_check.toggled.connect(_on_server_toggled)
	header.add_child(server_check)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)

	# Крестик: закрыть вкладку редактора (вернуться к миру)
	var close_btn := Button.new()
	close_btn.text = "✕"
	close_btn.custom_minimum_size = Vector2(28, 22)
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	close_btn.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	close_btn.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	close_btn.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	close_btn.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	close_btn.pressed.connect(_on_close)
	header.add_child(close_btn)

	vbox.add_child(header)

	# Hint when no script is selected
	hint_label = Label.new()
	hint_label.text = "Select a script in Explorer (or press \"+ Script\")"
	hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hint_label.custom_minimum_size = Vector2(0, 120)
	hint_label.add_theme_color_override("font_color", Color(0.5, 0.55, 0.6))
	hint_label.add_theme_font_size_override("font_size", 14)
	hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(hint_label)

	# ---- редактор кода (на всю площадь вкладки) ----
	code_edit = CodeEdit.new()
	code_edit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	code_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	code_edit.syntax_highlighter = _make_highlighter()
	code_edit.add_theme_font_override("font", _mono_font())
	code_edit.add_theme_font_size_override("font_size", 14)
	code_edit.add_theme_constant_override("line_spacing", 4)
	code_edit.editable = false
	code_edit.mouse_filter = Control.MOUSE_FILTER_STOP
	code_edit.focus_mode = Control.FOCUS_ALL
	# Каждое изменение кода: синхронизация в GameMain (Ctrl+S пишет актуальный
	# Source) + live-валидация синтаксиса с подсветкой ошибки внизу.
	code_edit.text_changed.connect(_on_text_changed)
	_apply_code_theme()
	# Видимые номера строк. В Godot 4.7 их включает set_draw_line_numbers()
	# (константы line_number_column в теме нет — ранее номера не рисовались).
	code_edit.set_draw_line_numbers(true)
	code_edit.set_line_numbers_zero_padded(true)
	code_edit.set_line_numbers_min_digits(2)
	# Автодополнение — своё меню; клавиши перехватываем в _input()
	code_edit.focus_exited.connect(_close_completion)
	vbox.add_child(code_edit)

	# Всплывающее меню подсказок в тёмной теме: список + строка превью описания
	completion_panel = PopupPanel.new()
	completion_panel.add_theme_stylebox_override("panel", Stylesheet.popup_menu_style())
	var cc_vbox := VBoxContainer.new()
	cc_vbox.add_theme_constant_override("separation", 2)
	completion_list = ItemList.new()
	completion_list.custom_minimum_size = Vector2(250, 0)
	completion_list.add_theme_stylebox_override("panel", Stylesheet.popup_menu_style())
	completion_list.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	completion_list.add_theme_color_override("font_color", Stylesheet.POPUP_TEXT_COLOR)
	completion_list.add_theme_color_override("font_selected_color", Color.WHITE)
	completion_list.add_theme_color_override("selection_color", Color(0.22, 0.35, 0.6))
	completion_list.add_theme_font_size_override("font_size", 13)
	completion_list.item_activated.connect(_confirm_completion)
	completion_list.item_selected.connect(_update_completion_preview)
	cc_vbox.add_child(completion_list)
	completion_preview = Label.new()
	completion_preview.text = ""
	completion_preview.custom_minimum_size = Vector2(250, 0)
	completion_preview.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	completion_preview.add_theme_color_override("font_color", Color(0.6, 0.75, 0.95))
	completion_preview.add_theme_font_size_override("font_size", 12)
	cc_vbox.add_child(completion_preview)
	completion_panel.add_child(cc_vbox)
	add_child(completion_panel)

	# ---- панель ошибок внизу (красным) ----
	error_panel = PanelContainer.new()
	error_panel.visible = false
	error_panel.add_theme_stylebox_override("panel", _error_bg())
	var err_margin := MarginContainer.new()
	err_margin.add_theme_constant_override("margin_left", 8)
	err_margin.add_theme_constant_override("margin_right", 8)
	err_margin.add_theme_constant_override("margin_top", 4)
	err_margin.add_theme_constant_override("margin_bottom", 4)
	error_panel.add_child(err_margin)
	error_label = Label.new()
	error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	error_label.add_theme_font_override("font", _mono_font())
	error_label.add_theme_font_size_override("font_size", 13)
	error_label.add_theme_color_override("font_color", Color(1.0, 0.4, 0.4))
	err_margin.add_child(error_label)
	vbox.add_child(error_panel)

func _apply_code_theme() -> void:
	var dark := true
	var bg := Color(0.07, 0.07, 0.09) if dark else Color(0.98, 0.98, 0.99)
	var fg := Color(0.85, 0.87, 0.9) if dark else Color(0.12, 0.14, 0.18)
	var caret := Color(1, 1, 1) if dark else Color(0.05, 0.05, 0.08)
	var sel := Color(0.2, 0.35, 0.6, 0.6) if dark else Color(0.45, 0.62, 0.85, 0.35)
	var line_col := Color(0.45, 0.48, 0.55) if dark else Color(0.45, 0.5, 0.58)
	code_edit.add_theme_color_override("background_color", bg)
	code_edit.add_theme_color_override("font_color", fg)
	code_edit.add_theme_color_override("caret_color", caret)
	code_edit.add_theme_color_override("selection_color", sel)
	code_edit.add_theme_color_override("line_number_color", line_col)
	code_edit.syntax_highlighter = _make_highlighter()

func _make_highlighter():
	var dark := true
	# Подсветка MisLua. В Godot 4.7 CodeHighlighter использует set_* цвета для
	# целых категорий токенов (иначе функции/числа/символы рисуются чёрным).
	var hl := CodeHighlighter.new()
	hl.add_color_region("--", "", Color(0.42, 0.5, 0.42) if dark else Color(0.35, 0.55, 0.35))
	hl.add_color_region("\"", "\"", Color(0.9, 0.72, 0.45) if dark else Color(0.65, 0.38, 0.12))
	hl.add_color_region("'", "'", Color(0.9, 0.72, 0.45) if dark else Color(0.65, 0.38, 0.12))
	for kw in ["local", "function", "end", "if", "then", "elseif", "else",
			"while", "do", "for", "in", "return", "break",
			"nil", "true", "false", "and", "or", "not"]:
		hl.add_keyword_color(kw, Color(0.62, 0.78, 1.0) if dark else Color(0.12, 0.32, 0.72))
	for kw in ["wait"]:
		hl.add_keyword_color(kw, Color(1.0, 0.62, 0.5) if dark else Color(0.72, 0.32, 0.08))
	hl.add_member_keyword_color("output", Color(0.75, 0.85, 1.0) if dark else Color(0.08, 0.35, 0.55))
	hl.add_member_keyword_color("apperance", Color(0.75, 0.85, 1.0) if dark else Color(0.08, 0.35, 0.55))
	hl.set_function_color(Color(0.85, 0.62, 1.0) if dark else Color(0.45, 0.20, 0.68))
	hl.set_number_color(Color(0.62, 1.0, 0.72) if dark else Color(0.05, 0.45, 0.25))
	hl.set_symbol_color(Color(0.7, 0.75, 0.85) if dark else Color(0.25, 0.28, 0.35))
	hl.set_member_variable_color(Color(0.75, 0.85, 1.0) if dark else Color(0.08, 0.35, 0.55))
	return hl

func _mono_font() -> Font:
	if ResourceLoader.exists(MONO_FONT):
		return load(MONO_FONT)
	# Надёжный моноширинный шрифт (Windows Consolas; JetBrains Mono как запас)
	var sf := SystemFont.new()
	sf.font_names = PackedStringArray(["Consolas", "JetBrains Mono", "Courier New", "DejaVu Sans Mono"])
	return sf

func _error_bg() -> StyleBox:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.24, 0.07, 0.07)
	sb.border_color = Color(0.5, 0.15, 0.15)
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.border_width_top = 1
	sb.border_width_bottom = 1
	sb.corner_radius_top_left = 4
	sb.corner_radius_top_right = 4
	sb.corner_radius_bottom_left = 4
	sb.corner_radius_bottom_right = 4
	return sb

# ---------------------------------------------------------------- API

func open_script(script_id: String):
	var s = _find_script(script_id)
	if s.is_empty():
		return
	_current_script_id = script_id
	script_name_label.text = str(s.get("Name", "Script"))
	code_edit.text = str(s.get("Source", ""))
	if server_check != null:
		server_check.set_pressed_no_signal(bool(s.get("Server", false)))
	_update_ui()
	_validate_current()

func clear():
	_current_script_id = ""
	script_name_label.text = "-"
	code_edit.text = ""
	_update_ui()
	_clear_error()

func refresh_theme() -> void:
	if code_edit != null:
		_apply_code_theme()

func _update_ui():
	var has := _current_script_id != ""
	code_edit.editable = has
	menu_btn.disabled = not has
	if server_check != null:
		server_check.disabled = not has
	hint_label.visible = not has

func _find_script(script_id: String) -> Dictionary:
	var gm = _game_main()
	if gm == null or not gm.has_method("get_scripts"):
		return {}
	for s in gm.get_scripts():
		if typeof(s) == TYPE_DICTIONARY and str(s.get("Id", "")) == script_id:
			return s
	return {}

func _game_main():
	if _editor == null:
		return null
	if _editor.has_method("_get_game_main"):
		return _editor._get_game_main()
	return null

# Вывод в окно Output (отдельное нативное окно). level — для окраски строки:
# MisLuaConsole.Level.INFO / WARN / ERROR. Если окна нет — печать в stdout.
func _log_out(text: String, level: int = MisLuaConsole.Level.INFO):
	if _editor and _editor.has_method("_console_log_level"):
		_editor._console_log_level(text, level)
	elif _editor and _editor.has_method("_console_log"):
		_editor._console_log(text)
	else:
		print("[MisLua] ", text)

# ---------------------------------------------------------------- ошибки

func _show_error(text: String):
	if error_label:
		error_label.text = text
	if error_panel:
		error_panel.visible = true

func _clear_error():
	if error_panel:
		error_panel.visible = false

# Live-валидация: при изменении кода показываем синтаксическую ошибку внизу
# (меню автодополнения временно отключено — включить: _try_open_completion())
func _on_text_changed():
	_sync_from_editor()
	if _current_script_id == "":
		return
	_validate_current()
	# _try_open_completion()  # автодополнение скрыто по запросу

func _validate_current():
	if code_edit == null:
		return
	var v := _validate_code(code_edit.text)
	if v.has("error"):
		_show_error("line " + str(v.get("line", 0)) + ": " + str(v["error"]))
	else:
		_clear_error()

# Прогон лексер -> парсер -> компилятор без исполнения (быстрая проверка)
func _validate_code(source: String) -> Dictionary:
	var lexer := MisLuaLexer.new()
	var lres := lexer.tokenize(source)
	if lres.has("error"):
		return {"error": lres["error"], "line": lres.get("line", 0)}
	var parser := MisLuaParser.new()
	var pres := parser.parse(lres["tokens"])
	if pres.has("error"):
		return {"error": pres["error"], "line": pres.get("line", 0)}
	var compiler := MisLuaCompiler.new()
	var cres := compiler.compile(pres["program"])
	if cres.has("error"):
		return {"error": cres["error"], "line": 0}
	return {}

# ---------------------------------------------------------------- completion

# При изменении текста: переоткрыть/отфильтровать меню подсказок.
func _on_text_changed_with_completion():
	_try_open_completion()

# Попытка открыть подсказки: после "script." / "output." и т.д.
func _try_open_completion():
	if _current_script_id == "" or code_edit == null or completion_panel == null:
		return
	# В Godot 4.7 позиция каретки читается только методами (свойств
	# caret_line/caret_column нет — прямой доступ падал при вводе букв).
	var line_idx: int = code_edit.get_caret_line()
	var caret_col: int = code_edit.get_caret_column()
	var line := code_edit.get_line(line_idx)
	var text_before := line.substr(0, caret_col)
	var dot: int = max(text_before.rfind("."), text_before.rfind(":"))
	if dot < 0:
		return
	var base := text_before.substr(0, dot).strip_edges()
	var parts := base.split(".")
	var last := parts[parts.size() - 1].strip_edges()
	var opts := _member_options(last)
	var typed := text_before.substr(dot + 1)
	opts = _filter_completion_opts(opts, typed)
	if opts.is_empty():
		_close_completion()
		return
	_cc_start = dot + 1
	_cc_options = opts
	_show_completion_popup(opts)

# Глобальные подсказки по Ctrl+Space
func _open_globals_completion():
	if _current_script_id == "" or code_edit == null or completion_panel == null:
		return
	var opts := _globals_options()
	_cc_start = code_edit.get_caret_column()
	_cc_options = opts
	_show_completion_popup(opts)

# Опции: [display, insert, описание-превью]
func _member_options(obj: String) -> Array:
	match obj:
		"script":
			return [["parent", "parent", "Script's parent block"],
					["Name", "Name", "Script name"],
					["Id", "Id", "Script id"],
					["ParentId", "ParentId", "Id of the owner block"]]
		"parent":
			return [["col(\"#hex\")", "col(\"#4fc08d\")", "Paint the block: col(\"#4fc08d\")"],
					["transperency", "transperency", "Block transparency 0..1"],
					["Name", "Name", "Block name"]]
		"output":
			return [["print(text)", "print(", "Print text to the console"],
					["clear()", "clear()", "Clear the output"],
					["pull()", "pull()", "Return the whole output as a string"]]
		"apperance":
			return [["col(\"#hex\")", "col(\"#4fc08d\")", "Paint the block: col(\"#4fc08d\")"],
					["transperency", "transperency", "Block transparency 0..1"]]
		"player":
			return [["hurt(n)", "hurt(", "Damage the local player"],
					["heal(n)", "heal(", "Heal the local player"],
					["kill()", "kill()", "Kill the local player"],
					["set_health(n)", "set_health(", "Set health 0..100"],
					["respawn()", "respawn()", "Respawn the local player"],
					["health", "health", "Current health"],
					["alive", "alive", "Is the player alive"],
					["who", "who", "\"client\" (compare in PlayerTouch)"]]
		"players":
			return [["hurt(who, n)", "hurt(", "Damage the player who touched"],
					["heal(who, n)", "heal(", "Heal the player who touched"],
					["kill(who)", "kill(", "Kill the player who touched"],
					["local", "local", "Local player object"]]
	return []

func _globals_options() -> Array:
	return [
		["wait(sec)", "wait(", "Pause the script (sec)"],
		["tostring(v)", "tostring(", "Convert to string"],
		["tonumber(v)", "tonumber(", "Convert to number"],
		["type(v)", "type(", "Value type"],
		["pairs(t)", "pairs(", "Iterate over a table"],
		["ipairs(t)", "ipairs(", "Iterate over an array"],
		["output", "output", "Console: print / clear / pull"],
		["apperance", "apperance", "Block look: col / transperency"],
		["player", "player", "Local player: hurt / heal / kill"],
		["players", "players", "Players by touch: players.hurt(who, n)"],
		["script", "script", "Current script: parent / Name"],
		["if", "if ", "Condition"],
		["while", "while ", "Conditional loop"],
		["for", "for ", "Counter loop"],
		["local", "local ", "Local variable"],
		["function", "function ", "Function declaration"],
		["return", "return ", "Return a value"],
		["end", "end", "End of block"],
		["break", "break", "Exit the loop"],
		["then", "then ", "Start of if body"],
		["do", "do ", "Start of while/for body"],
		["nil", "nil", "Empty value"],
		["true", "true", "True"],
		["false", "false", "False"]
	]

func _filter_completion_opts(opts: Array, typed: String) -> Array:
	var t := typed.strip_edges().to_lower()
	if t == "":
		return opts
	var out: Array = []
	for o in opts:
		if str(o[0]).to_lower().begins_with(t):
			out.append(o)
	return out

func _show_completion_popup(opts: Array):
	completion_list.clear()
	for o in opts:
		completion_list.add_item(str(o[0]))
	completion_list.select(0)
	completion_list.ensure_current_is_visible()
	_update_completion_preview(0)
	var h: int = min(opts.size() * 24 + 10, 300)
	if opts.size() > 10:
		h += 40
	# popup(Rect2i) ставит окно точно у каретки (надёжнее ручной позиции)
	var pos := code_edit.global_position + code_edit.get_caret_draw_pos()
	completion_panel.popup(Rect2i(Vector2i(pos) + Vector2i(16, 22), Vector2i(280, h)))
	code_edit.grab_focus()

func _update_completion_preview(idx: int):
	if completion_preview == null:
		return
	if idx < 0 or idx >= _cc_options.size():
		completion_preview.text = ""
	else:
		completion_preview.text = str(_cc_options[idx][2])

# Перехват клавиш автодополнения (Enter/Tab/стрелки/Esc/Ctrl+Space).
# Временно отключено вместе с меню подсказок.
func _input(event: InputEvent):
	pass

func _move_completion(delta: int):
	var n := _cc_options.size()
	if n == 0:
		return
	var items: PackedInt32Array = completion_list.get_selected_items()
	var sel: int = items[0] if items.size() > 0 else 0
	sel = (sel + delta) % n
	if sel < 0:
		sel += n
	completion_list.select(sel)
	completion_list.ensure_current_is_visible()
	_update_completion_preview(sel)

func _confirm_completion():
	var items: PackedInt32Array = completion_list.get_selected_items()
	var sel: int = items[0] if items.size() > 0 else 0
	if _cc_options.is_empty() or sel < 0 or sel >= _cc_options.size():
		_close_completion()
		return
	var insert: String = str(_cc_options[sel][1])
	var line_idx: int = code_edit.get_caret_line()
	var line := code_edit.get_line(line_idx)
	var caret: int = code_edit.get_caret_column()
	var start := clampi(_cc_start, 0, caret)
	var new_line := line.substr(0, start) + insert + line.substr(caret)
	code_edit.set_line(line_idx, new_line)
	code_edit.set_caret_line(line_idx, false)
	code_edit.set_caret_column(start + insert.length())
	_close_completion()
	code_edit.grab_focus()

func _close_completion():
	if completion_panel:
		completion_panel.hide()
	_cc_options = []

# ---------------------------------------------------------------- handlers

func _on_menu_action(id: int):
	match id:
		MENU_SAVE:
			_on_save()
		MENU_RUN:
			_on_run()
		MENU_STOP:
			_on_stop()
		MENU_DELETE:
			_on_delete()

# Переносит текущий код из редактора в GameMain (память; файл — по Ctrl+S).
# ParentId не трогаем — он задаётся при вставке скрипта в блок.
func _sync_from_editor():
	if _current_script_id == "":
		return
	var gm = _game_main()
	if gm == null or not gm.has_method("update_script"):
		return
	gm.update_script(_current_script_id, {"Source": code_edit.text})

func _on_server_toggled(pressed: bool):
	if _current_script_id == "":
		return
	var gm = _game_main()
	if gm != null and gm.has_method("update_script"):
		gm.update_script(_current_script_id, {"Server": pressed})


func _on_save():
	if _current_script_id == "":
		return
	_sync_from_editor()
	var s = _find_script(_current_script_id)
	_log_out("Saved '" + str(s.get("Name", "Script")) + "'")
	if _editor and _editor.has_method("_refresh_scripts_in_explorer"):
		_editor._refresh_scripts_in_explorer()

func _on_run():
	if _current_script_id == "":
		return
	# Run исполняет код прямо из редактора (не ждёт Save) и продолжает
	# тикать в _process — циклы с wait() работают «живьём».
	_sync_from_editor()
	var s = _find_script(_current_script_id)
	if s.is_empty():
		return
	if _debug_rt:
		_debug_rt.stop_all()
	var target = _target_block(str(s.get("ParentId", "")))
	# Мировой скрипт: применяем к выбранному в редакторе блоку
	if target == null and _editor and _editor.has_method("_get_selected_block_target"):
		target = _editor._get_selected_block_target()
	# Скрипт на модели/группе: script.parent — обычный объект дерева,
	# а не блок (иначе script.parent был бы nil и скрипт падал).
	if target == null:
		var gm_host = _game_main()
		if gm_host != null and gm_host.has_method("mislua_get_instance"):
			target = MisLuaAPI.create_instance_for_host(gm_host, str(s.get("ParentId", "")))
	var app := MisLuaAPI.create_appearance(target)
	_debug_rt = MisLuaRuntime.new()
	_debug_rt.on_log = Callable(self, "_log_out")
	_debug_rt.on_error = func(err): _log_out(str(err), MisLuaConsole.Level.ERROR)
	var res := _debug_rt.run_script(_current_script_id, code_edit.text, {
		"apperance": app,
		# Корень мира для world/workspace/game (редактор: GameMain).
		"host": _game_main(),
		# Печать из скрипта: output.print("...") — в консоль редактора
		"output": MisLuaAPI.create_output(Callable(self, "_log_out")),
		# Roblox-стиль: script.Name / script.parent (для мирового скрипта —
		# parent это выбранный блок)
		"script": {
			"id": _current_script_id,
			"name": str(s.get("Name", "script")),
			"parent_id": str(s.get("ParentId", "")),
			"parent_block": target
		}
	})
	if res.has("error"):
		# Ошибка парсинга/компиляции — красным внизу редактора + в консоль
		_show_error("line " + str(res.get("line", 0)) + ": " + str(res["error"]))
		_log_out("Error: " + str(res["error"]) + " (line " + str(res.get("line", 0)) + ")", MisLuaConsole.Level.ERROR)
		_debug_rt = null
		return
	_clear_error()
	_log_out("--- run: " + str(s.get("Name", "Script")) + " (running) ---")

func _on_stop():
	if _debug_rt:
		_debug_rt.stop_all()
		_debug_rt = null
		_clear_error()
		_log_out("--- stopped ---")

func _target_block(parent_id: String):
	if parent_id == "":
		return null
	if _editor == null or not _editor.has_method("_get_block_for_script"):
		return null
	return _editor._get_block_for_script(parent_id)

func _on_delete():
	if _current_script_id == "":
		return
	var gm = _game_main()
	if gm != null and gm.has_method("remove_script"):
		gm.remove_script(_current_script_id)
	clear()
	if _editor and _editor.has_method("_refresh_scripts_in_explorer"):
		_editor._refresh_scripts_in_explorer()
	# Удалённый скрипт больше не открыт — закрываем вкладку редактора
	if _editor and _editor.has_method("_close_script_tab"):
		_editor._close_script_tab()

# Закрыть вкладку редактора — вернуться к миру (View)
# и убрать таб Script из табара (EditorUIBuilder._close_script_tab)
func _on_close():
	if _editor and _editor.has_method("_close_script_tab"):
		_editor._close_script_tab()
	elif _editor and _editor.has_method("_show_tab"):
		_editor._show_tab("view")
