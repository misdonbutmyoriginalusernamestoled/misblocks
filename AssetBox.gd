extends Control
class_name AssetBox

# ==================== AssetBox.gd ====================
# Библиотека ассетов MisCreate: модели, звуки и декали.
#
# Панель слева (зеркально Properties). Каталог берётся из публичного API:
#   GET /api/assets?kind=model|sound|image&q=...
#
# Модель (.mbmodel) скачивается в user://asset_cache и импортируется в мир
# через GameMain.import_model_file.
# Звук и декаль не скачиваются вручную: к выбранному объекту добавляется
# компонент Sound/Decal со ссылкой astid:<id>, а загрузкой файла занимается
# AssetLoader (как и при ручном вводе AssetID в Properties).
#
# Загрузка новых ассетов — через форму на сайте MisCreate.

const BASE_URL := "https://misblocks.ru"
const UPLOAD_URL := BASE_URL + "/miscreate.html#upload"
const Stylesheet = preload("res://Stylesheet.gd")
const CACHE_DIR := "user://asset_cache"

const CATEGORIES := [
	{"kind": "model", "label": "Models", "noun": "model", "action": "Add"},
	{"kind": "sound", "label": "Sounds", "noun": "sound", "action": "Attach"},
	{"kind": "image", "label": "Decals", "noun": "decal", "action": "Apply"},
	{"kind": "script", "label": "Scripts", "noun": "script", "action": "View"},
]

var builder: Control = null

var _search: LineEdit
var _list_box: VBoxContainer
var _status: Label
var _http: HTTPRequest
var _category_buttons: Dictionary = {}

var _assets: Array = []
var _active_kind := "model"
var _request_kind := ""
var _downloading_id := 0
var _importing_model := false

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui()

func _build_ui() -> void:
	var root := PanelContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	add_child(root)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 10)
	root.add_child(margin)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	margin.add_child(col)

	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", 8)
	var title := Label.new()
	title.text = "AssetBox"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 13)
	title.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	title_row.add_child(title)
	var refresh := Button.new()
	refresh.text = "Refresh"
	refresh.focus_mode = Control.FOCUS_NONE
	style_button(refresh)
	refresh.pressed.connect(refresh_assets)
	title_row.add_child(refresh)
	var upload := Button.new()
	upload.text = "Upload on site"
	upload.tooltip_text = "Open the MisCreate upload form in your browser."
	upload.focus_mode = Control.FOCUS_NONE
	style_button(upload)
	upload.pressed.connect(func(): OS.shell_open(UPLOAD_URL))
	title_row.add_child(upload)
	var close := Button.new()
	close.text = "×"
	close.tooltip_text = "Hide AssetBox"
	close.focus_mode = Control.FOCUS_NONE
	close.custom_minimum_size = Vector2(26, 0)
	style_button(close)
	close.pressed.connect(func():
		if builder != null and builder.has_method("_close_asset_box"):
			builder._close_asset_box())
	title_row.add_child(close)
	col.add_child(title_row)

	# Категории: модели / звуки / декали.
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 4)
	for cat in CATEGORIES:
		var kind := str(cat["kind"])
		var btn := Button.new()
		btn.text = str(cat["label"])
		btn.toggle_mode = true
		btn.focus_mode = Control.FOCUS_NONE
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		style_button(btn)
		btn.pressed.connect(_on_category_pressed.bind(kind))
		tabs.add_child(btn)
		_category_buttons[kind] = btn
	col.add_child(tabs)

	var search_row := HBoxContainer.new()
	search_row.add_theme_constant_override("separation", 8)
	_search = LineEdit.new()
	_search.placeholder_text = "Search models..."
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	_search.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	_search.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	_search.text_submitted.connect(func(_t: String): refresh_assets())
	search_row.add_child(_search)
	var find := Button.new()
	find.text = "Search"
	find.focus_mode = Control.FOCUS_NONE
	style_button(find)
	find.pressed.connect(refresh_assets)
	search_row.add_child(find)
	col.add_child(search_row)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(scroll)

	_list_box = VBoxContainer.new()
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_box.add_theme_constant_override("separation", 4)
	scroll.add_child(_list_box)

	_status = Label.new()
	_status.text = "Press Refresh to load assets from misblocks.ru."
	_status.add_theme_font_size_override("font_size", 11)
	_status.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))
	col.add_child(_status)

func style_button(btn: Button) -> void:
	btn.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	btn.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	btn.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	btn.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	btn.add_theme_color_override("font_hover_color", Stylesheet.BUTTON_TEXT_HOVER)
	btn.add_theme_color_override("font_pressed_color", Stylesheet.BUTTON_TEXT_HOVER)

func open_box() -> void:
	_update_category_buttons()
	refresh_assets()

func _category_info(kind: String) -> Dictionary:
	for cat in CATEGORIES:
		if str(cat["kind"]) == kind:
			return cat
	return CATEGORIES[0]

func _on_category_pressed(kind: String) -> void:
	if _active_kind == kind:
		_update_category_buttons()
		return
	_active_kind = kind
	_update_category_buttons()
	_search.placeholder_text = "Search " + str(_category_info(kind)["label"]).to_lower() + "..."
	_search.text = ""
	refresh_assets()

func _update_category_buttons() -> void:
	for kind in _category_buttons:
		var btn: Button = _category_buttons[kind]
		if btn != null and is_instance_valid(btn):
			btn.set_pressed_no_signal(str(kind) == _active_kind)

# ==================== загрузка каталога ====================

func refresh_assets() -> void:
	_ensure_http()
	var info := _category_info(_active_kind)
	_status.text = "Loading " + str(info["label"]).to_lower() + "..."
	var q := _search.text.strip_edges() if _search != null else ""
	var url := BASE_URL + "/api/assets?kind=" + _active_kind + "&limit=100"
	if q != "":
		url += "&q=" + q.uri_encode()
	_request_kind = _active_kind
	# Переключение вкладки во время запроса не должно оставлять старый
	# HTTPRequest занятым.
	if _http != null and is_instance_valid(_http):
		_http.cancel_request()
	var err := _http.request(url)
	if err != OK:
		_status.text = "Network request failed (%d)." % err

func _ensure_http() -> void:
	if _http != null and is_instance_valid(_http):
		return
	_http = HTTPRequest.new()
	_http.name = "AssetBoxHttp"
	_http.timeout = 30.0
	add_child(_http)
	_http.request_completed.connect(_on_list_done)

func _on_list_done(result: int, code: int, _headers: PackedStringArray,
		body: PackedByteArray) -> void:
	# Пользователь мог переключить вкладку, пока шёл запрос.
	if _request_kind != _active_kind:
		return
	if result != HTTPRequest.RESULT_SUCCESS:
		_status.text = "Network error (%d)." % result
		return
	if code != 200:
		_status.text = "Server returned HTTP %d." % code
		return
	var data: Variant = JSON.parse_string(body.get_string_from_utf8())
	if typeof(data) != TYPE_ARRAY:
		_status.text = "Bad response from the asset server."
		return
	var allowed := _allowed_extensions(_active_kind)
	var items: Array = []
	for item in data:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var ext := str((item as Dictionary).get("url", "")).get_extension().to_lower()
		if ext != "" and not allowed.has(ext):
			continue
		items.append(item)
	_assets = items
	_rebuild_list()

func _allowed_extensions(kind: String) -> Array:
	match kind:
		"sound":
			return ["wav", "ogg", "mp3"]
		"image":
			return ["png", "jpg", "jpeg", "webp", "gif"]
		"script":
			return ["lua", "mis", "txt"]
		_:
			return ["mbmodel", "json"]

func _rebuild_list() -> void:
	for child in _list_box.get_children():
		child.queue_free()
	var info := _category_info(_active_kind)
	if _assets.is_empty():
		_status.text = "No " + str(info["label"]).to_lower() + " found. Upload through the site form."
		return
	_status.text = "%d %s(s). Click one to use it." % [_assets.size(), str(info["noun"])]
	for a in _assets:
		if typeof(a) != TYPE_DICTIONARY:
			continue
		_add_asset_row(a)

func _add_asset_row(a: Dictionary) -> void:
	var info := _category_info(_active_kind)
	var btn := Button.new()
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(0, 36)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	style_button(btn)
	var asset_name := str(a.get("name", info["noun"]))
	btn.tooltip_text = str(info["action"]) + " \"" + asset_name + "\""
	var asset_copy: Dictionary = a.duplicate(true)
	var kind := _active_kind
	btn.pressed.connect(func(): _use_asset(asset_copy, kind))

	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 8
	row.offset_right = -8
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var name_label := Label.new()
	name_label.text = asset_name
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	name_label.add_theme_font_size_override("font_size", 12)
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(name_label)

	var ref_label := Label.new()
	ref_label.text = str(a.get("ref", ""))
	ref_label.add_theme_color_override("font_color", Color(0.6, 0.75, 0.68))
	ref_label.add_theme_font_size_override("font_size", 11)
	ref_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(ref_label)

	var add_label := Label.new()
	add_label.text = str(info["action"]) + "  →"
	add_label.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT_HOVER)
	add_label.add_theme_font_size_override("font_size", 11)
	add_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(add_label)

	btn.add_child(row)
	_list_box.add_child(btn)

# ==================== использование ассета ====================

func _use_asset(a: Dictionary, kind: String) -> void:
	if kind == "script":
		_view_script(a)
	elif kind == "model":
		_insert_asset(a)
	else:
		_attach_asset(a, "Sound" if kind == "sound" else "Decal")

# --- скрипты: скачать и показать исходник ---

func _view_script(a: Dictionary) -> void:
	var url := str(a.get("url", ""))
	if url.is_empty():
		_status.text = "This script has no downloadable file."
		return
	_status.text = "Loading " + str(a.get("name", "script")) + "..."
	var req := HTTPRequest.new()
	req.timeout = 20.0
	add_child(req)
	req.request_completed.connect(func(result: int, code: int, _h: PackedStringArray, body: PackedByteArray):
		req.queue_free()
		if result != HTTPRequest.RESULT_SUCCESS:
			_status.text = "Network error (%d)." % result
			return
		if code != 200:
			_status.text = "Server returned HTTP %d." % code
			return
		_show_script_dialog(str(a.get("name", "Script")), body.get_string_from_utf8()))
	var err := req.request(BASE_URL + url)
	if err != OK:
		req.queue_free()
		_status.text = "Network request failed (%d)." % err

func _show_script_dialog(title_text: String, source: String) -> void:
	_status.text = "Script loaded."
	var dialog := AcceptDialog.new()
	dialog.title = title_text
	dialog.ok_button_text = "Close"
	dialog.add_theme_stylebox_override("panel", Stylesheet.panel_style())
	var edit := CodeEdit.new()
	edit.text = source
	edit.editable = false
	edit.custom_minimum_size = Vector2(640, 420)
	edit.add_theme_color_override("background_color", Color(0.07, 0.07, 0.09))
	edit.add_theme_color_override("font_color", Color(0.85, 0.87, 0.9))
	edit.add_theme_color_override("caret_color", Color(1, 1, 1))
	dialog.add_child(edit)
	add_child(dialog)
	dialog.popup_centered(Vector2i(700, 480))

# --- модели: скачать и импортировать ---

func _insert_asset(a: Dictionary) -> void:
	if _downloading_id != 0:
		_status.text = "Another model is still downloading..."
		return
	if _importing_model:
		_status.text = "Another model is still being inserted..."
		return
	var id := int(a.get("assetId", 0))
	var url := str(a.get("url", ""))
	if id <= 0 or url == "":
		_status.text = "This asset has no downloadable file."
		return
	var ext := url.get_extension().to_lower()
	if ext == "" or not (ext in ["mbmodel", "json"]):
		ext = "mbmodel"
	_make_cache_dir()
	var target := CACHE_DIR + "/" + str(id) + "." + ext
	_downloading_id = id
	_status.text = "Downloading " + str(a.get("name", "model")) + "..."

	var dl := HTTPRequest.new()
	dl.name = "AssetBoxDownload"
	dl.timeout = 90.0
	dl.download_file = ProjectSettings.globalize_path(target)
	add_child(dl)
	if url.begins_with("/"):
		url = BASE_URL + url
	elif not url.begins_with("http"):
		url = BASE_URL + "/" + url
	dl.request_completed.connect(func(result: int, code: int,
			_headers: PackedStringArray, _body: PackedByteArray):
		dl.queue_free()
		_downloading_id = 0
		if result != HTTPRequest.RESULT_SUCCESS:
			_status.text = "Download failed (network %d)." % result
			return
		if code != 200 and code != 206:
			_status.text = "Download failed (HTTP %d)." % code
			return
		var path := ProjectSettings.globalize_path(target)
		if not FileAccess.file_exists(path):
			_status.text = "Downloaded file is missing."
			return
		_import_file(path, str(a.get("name", "Model")))
	)
	var err := dl.request(url)
	if err != OK:
		dl.queue_free()
		_downloading_id = 0
		_status.text = "Could not start download (%d)." % err

func _import_file(path: String, asset_name: String) -> void:
	if _importing_model:
		_status.text = "Another model is still being inserted..."
		return
	var t0 := Time.get_ticks_msec()
	var gm = _game_main()
	if gm == null or not gm.has_method("import_model_data"):
		_status.text = "Editor is not ready to import models."
		return
	var data: Dictionary = {}
	if gm.has_method("read_model_data"):
		data = gm.read_model_data(path)
	if data.is_empty():
		_status.text = "Could not read .mbmodel (invalid JSON or empty model)."
		return
	var offset := _insert_point()
	var conn = _connector()
	if conn != null and conn.has_method("get_model_spawn_position") \
			and gm.has_method("get_model_placement_info"):
		var info: Dictionary = gm.get_model_placement_info(path, data)
		if not info.is_empty():
			offset = conn.get_model_spawn_position(float(info.get("bottom_offset", 0.0)))
	var t_undo := Time.get_ticks_msec()
	if builder != null and builder.has_method("_push_undo"):
		builder._push_undo("import " + asset_name)
	print("[PERF] AssetBox: push_undo_ms=", Time.get_ticks_msec() - t_undo)
	_importing_model = true
	var progress := Callable(self, "_set_import_status").bind(asset_name)
	var new_id: String = await gm.import_model_data(data, offset, "", progress)
	_importing_model = false
	var t_finish := Time.get_ticks_msec()
	if builder != null and builder.has_method("_finish_undo"):
		builder._finish_undo()
	print("[PERF] AssetBox: finish_undo_ms=", Time.get_ticks_msec() - t_finish)
	if new_id == "":
		_status.text = "Could not read .mbmodel (invalid JSON or empty model)."
		return
	_status.text = "Inserted \"" + asset_name + "\"."
	var t_after := Time.get_ticks_msec()
	_after_world_change(new_id)
	print("[PERF] AssetBox: after_world_change_ms=", Time.get_ticks_msec() - t_after, " total_ms=", Time.get_ticks_msec() - t0)

func _set_import_status(done: int, total: int, asset_name: String) -> void:
	if done <= 0:
		_status.text = "Inserting \"" + asset_name + "\"..."
	else:
		_status.text = "Inserting \"" + asset_name + "\"... " + str(done) + " / " + str(total) + " blocks"

# --- звуки/декали: компонент со ссылкой astid ---

func _attach_asset(a: Dictionary, component_type: String) -> void:
	var gm = _game_main()
	if gm == null or not gm.has_method("add_entity"):
		_status.text = "Editor is not ready to add components."
		return
	var ref := str(a.get("ref", "")).strip_edges()
	if ref == "":
		_status.text = "This asset has no library reference."
		return
	var parent_id := _selected_parent_id()
	if parent_id == "":
		var noun := "sound" if component_type == "Sound" else "decal"
		_status.text = "Select a block or model first, then click the " + noun + "."
		return
	var asset_name := str(a.get("name", component_type))
	# Если компонент этого типа уже есть — обновляем его ссылку, а не
	# плодим дубликаты.
	var entity_id := _find_component(parent_id, component_type)
	if builder != null and builder.has_method("_push_undo"):
		builder._push_undo("attach " + component_type.to_lower() + " " + asset_name)
	if entity_id == "":
		var e = gm.add_entity(component_type, "", parent_id)
		if typeof(e) != TYPE_DICTIONARY or (e as Dictionary).is_empty():
			if builder != null and builder.has_method("_finish_undo"):
				builder._finish_undo()
			_status.text = "Could not create the " + component_type + " component."
			return
		entity_id = str((e as Dictionary).get("Id", ""))
	var ok := false
	if component_type == "Sound" and gm.has_method("update_sound_property"):
		ok = gm.update_sound_property(entity_id, "AssetId", ref)
	elif component_type == "Decal" and gm.has_method("update_decal_property"):
		ok = gm.update_decal_property(entity_id, "AssetId", ref)
	if builder != null and builder.has_method("_finish_undo"):
		builder._finish_undo()
	if not ok:
		_status.text = "Could not apply the asset."
		return
	_status.text = "Applied \"" + asset_name + "\" to the selected object."
	# Оставляем выбранным родительский объект: так можно сразу добавить
	# ещё компонент (например, звук, затем декаль), не выбирая блок заново.
	_after_world_change(parent_id)

func _selected_parent_id() -> String:
	var gm = _game_main()
	var id := ""
	if builder != null and builder.has_method("_selected_target_for_light"):
		id = str(builder._selected_target_for_light())
	if id == "" and builder != null and builder.has_method("_ensure_connector"):
		var conn = builder._ensure_connector()
		if conn != null and conn.has_method("get_selected_id"):
			id = str(conn.get_selected_id())
	if id == "":
		return ""
	# Нельзя вешать компонент на другой компонент.
	if gm != null and gm.has_method("get_entity"):
		var e: Dictionary = gm.get_entity(id)
		if not e.is_empty():
			var t := str(e.get("Type", ""))
			if ["Light", "Sound", "TextLabel", "ClickDetector", "Decal", "PhysicsMove", "Weld", "Value"].has(t):
				return ""
	return id

func _find_component(parent_id: String, component_type: String) -> String:
	var gm = _game_main()
	if gm == null or not gm.has_method("get_entities"):
		return ""
	for e in gm.get_entities():
		if typeof(e) != TYPE_DICTIONARY:
			continue
		if str((e as Dictionary).get("Type", "")) == component_type \
				and str((e as Dictionary).get("ParentId", "")) == parent_id:
			return str((e as Dictionary).get("Id", ""))
	return ""

func _after_world_change(focus_id: String) -> void:
	if builder == null:
		return
	if builder.has_method("_refresh_after_world_change"):
		builder._refresh_after_world_change(focus_id, true)
		return
	if builder.has_method("_refresh_entities_in_explorer"):
		builder._refresh_entities_in_explorer()
	if builder.has_method("_update_explorer_blocks"):
		builder._update_explorer_blocks()
	if focus_id != "" and builder.has_method("_on_entity_selected"):
		var gm = _game_main()
		if gm != null and gm.has_method("get_entity") \
				and not (gm.get_entity(focus_id) as Dictionary).is_empty():
			builder._on_entity_selected(focus_id)

# Точка вставки: 8 метров перед камерой редактора.
func _insert_point() -> Vector3:
	var cam: Camera3D = null
	if builder != null:
		cam = builder.camera_ref as Camera3D
	if cam == null or not is_instance_valid(cam):
		return Vector3.ZERO
	var forward := -cam.global_transform.basis.z
	return cam.global_position + forward * 8.0

func _game_main() -> Node:
	if builder != null and builder.has_method("_get_game_main"):
		return builder._get_game_main() as Node
	return null

func _connector() -> Node:
	if builder != null and builder.has_method("_ensure_connector"):
		return builder._ensure_connector()
	return null

func _make_cache_dir() -> void:
	if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(CACHE_DIR)):
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CACHE_DIR))
