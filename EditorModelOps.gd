extends Object
class_name EditorModelOps

# ==================== EditorModelOps.gd ====================
# Операции над выделением и моделями: копирование, вставка, вырезание,
# дублирование, удаление. Вынесено из EditorUIBuilder.
#
# Сама работа с данными лежит в GameMain (сущности) и Connector (блоки) —
# здесь только связка: собрать id выделения, вызвать нужный метод,
# обновить Explorer и панель свойств.

var ui: Control

func init(ui_node: Control) -> void:
	ui = ui_node

# --- доступ к внешним узлам ---
#
# Возвращаемые типы указаны явно: без них результат вызова становится
# Variant, и всё, что от него зависит (sel, root, b), тоже Variant —
# тогда := не может вывести тип и компиляция падает.

func _connector() -> Node:
	if ui != null and ui.has_method("_ensure_connector"):
		return ui._ensure_connector() as Node
	return null

func _game_main() -> Node:
	if ui != null and ui.has_method("_get_game_main"):
		return ui._get_game_main() as Node
	return null

func _refresh() -> void:
	if ui == null:
		return
	if ui.has_method("_refresh_entities_in_explorer"):
		ui._refresh_entities_in_explorer()
	if ui.has_method("_update_explorer_blocks"):
		ui._update_explorer_blocks()

func _camera() -> Camera3D:
	if ui == null:
		return null
	return ui.camera_ref as Camera3D

func _properties() -> Node:
	if ui == null:
		return null
	return ui.properties_panel as Node

# --- id выделения ---

# id сущности Model/Group, если выделена она сама или её блок. "" — иначе.
func selected_entity_id() -> String:
	var conn := _connector()
	var gm := _game_main()
	if conn == null or gm == null:
		return ""
	var sel := str(conn.get_selected_id())
	if sel == "":
		return ""
	if gm.has_method("get_entity") and not gm.get_entity(sel).is_empty():
		return sel
	if gm.has_method("get_root_entity_id"):
		var root := str(gm.get_root_entity_id(sel))
		if root != "":
			return root
	return ""

# Все id выделения: одиночный блок или весь мультивыбор.
# Модели сюда попадать не должны — их обрабатывают *_model функции.
func selection_ids(primary_id: String) -> Array:
	var conn = _connector()
	# Мультивыбор имеет приоритет.
	if conn and conn.has_method("get_multi_selection"):
		var multi: Array = conn.get_multi_selection()
		if multi.size() > 1:
			return multi.duplicate()
	# Одиночный блок: если primary_id не передан, берём текущее выделение
	# из Connector. Без этого массив получался [""], и все операции
	# (дублирование, копирование, удаление) молча ничего не делали.
	var id := primary_id
	if id == "" and conn and conn.has_method("get_selected_id"):
		id = str(conn.get_selected_id())
	if id == "":
		return []
	return [id]

# --- модели ---

func copy_model(entity_id: String) -> void:
	var gm = _game_main()
	if gm and gm.has_method("copy_entity_to_clipboard"):
		gm.copy_entity_to_clipboard(entity_id)

func paste_model() -> void:
	var gm = _game_main()
	if gm == null or not gm.has_method("paste_entity_from_clipboard"):
		return
	var new_id: String = gm.paste_entity_from_clipboard()
	if new_id == "":
		return
	_refresh()
	if ui != null and ui.has_method("_on_entity_selected"):
		ui._on_entity_selected(new_id)

func cut_model(entity_id: String) -> void:
	copy_model(entity_id)
	delete_model(entity_id)

func delete_model(entity_id: String) -> void:
	var gm = _game_main()
	if gm and gm.has_method("delete_entity"):
		gm.delete_entity(entity_id)
	var conn = _connector()
	if conn and conn.has_method("clear_selection"):
		conn.clear_selection()
	_refresh()

func has_model_in_clipboard() -> bool:
	var gm = _game_main()
	return gm != null and gm.has_method("has_entity_clipboard") and gm.has_entity_clipboard()

func has_block_in_clipboard() -> bool:
	var conn = _connector()
	return conn != null and conn.has_method("has_block_clipboard") and conn.has_block_clipboard()

# --- блоки ---

func copy_selection(primary_id: String) -> void:
	var conn = _connector()
	if conn == null:
		return
	var ids := selection_ids(primary_id)
	if conn.has_method("copy_blocks_params"):
		conn.copy_blocks_params(ids)

func cut_selection(primary_id: String) -> void:
	var conn = _connector()
	if conn == null:
		return
	var ids := selection_ids(primary_id)
	if conn.has_method("cut_blocks"):
		conn.cut_blocks(ids)
	_refresh()

func duplicate_selection(primary_id: String) -> void:
	var conn = _connector()
	if conn == null:
		return
	var ids := selection_ids(primary_id)
	# Копия появляется НА ТОМ ЖЕ МЕСТЕ (at_original = true), без смещения:
	# дубликат ставится ровно поверх оригинала и сразу выделяется, после
	# чего его можно сдвинуть инструментом Move.
	var new_ids: Array = []
	for bid in ids:
		if not conn.has_method("duplicate_block"):
			continue
		var nb = conn.duplicate_block(str(bid), true)
		if nb != null and nb.has_meta("id"):
			new_ids.append(str(nb.get_meta("id")))
	if new_ids.is_empty():
		_refresh()
		return
	if conn.has_method("set_multi_selection"):
		conn.set_multi_selection(new_ids)
	# Ручки инструментов — на новых блоках, а не на старом месте
	if conn.has_method("refresh_tool_handles"):
		conn.refresh_tool_handles()
	var panel = _properties()
	if panel and panel.has_method("_set_multi_mode"):
		panel._set_multi_mode(new_ids.size())
	_refresh()

func remove_selection(primary_id: String) -> void:
	var conn = _connector()
	if conn == null:
		return
	var ids := selection_ids(primary_id)
	for bid in ids:
		if conn.has_method("remove_block"):
			conn.remove_block(str(bid))
	if conn.has_method("clear_selection"):
		conn.clear_selection()
	_refresh()

# Сдвиг дубликата вдоль горизонтальной проекции взгляда камеры на
# (половина размера группы + 0.5), чтобы копия не легла на оригинал.
func duplicate_offset(ids: Array) -> Vector3:
	var gm = _game_main()
	var all := AABB()
	var first := true
	for bid in ids:
		var b = null
		if gm and gm.has_method("get_block_by_id"):
			b = gm.get_block_by_id(str(bid))
		if b == null or not is_instance_valid(b):
			continue
		var bbox: AABB = b.get_aabb()
		bbox.position = b.global_position + bbox.position * b.scale
		bbox.size = bbox.size * b.scale
		if first:
			all = bbox
			first = false
		else:
			all = all.merge(bbox)
	if first:
		return Vector3(1, 0, 1)
	var dir := Vector3.BACK
	var cam = _camera()
	if cam:
		dir = -cam.global_transform.basis.z
		dir.y = 0.0
		if dir.length() < 0.001:
			dir = Vector3.BACK
		dir = dir.normalized()
	var r: float = maxf(all.size.x, all.size.z) * 0.5
	return dir * (r + 0.5)

# Общий AABB блоков по списку id (для фокусировки камеры и подобного).
func blocks_aabb(ids: Array) -> AABB:
	var gm = _game_main()
	var all := AABB()
	var first := true
	for bid in ids:
		var b = null
		if gm and gm.has_method("get_block_by_id"):
			b = gm.get_block_by_id(str(bid))
		if b == null or not is_instance_valid(b):
			continue
		var bbox: AABB = b.get_aabb()
		bbox.position = b.global_position + bbox.position * b.scale
		bbox.size = bbox.size * b.scale
		if first:
			all = bbox
			first = false
		else:
			all = all.merge(bbox)
	return all

# Блоки по списку id (без невалидных).
func blocks_by_ids(ids: Array) -> Array:
	var gm = _game_main()
	var out: Array = []
	for bid in ids:
		var b = null
		if gm and gm.has_method("get_block_by_id"):
			b = gm.get_block_by_id(str(bid))
		if b != null and is_instance_valid(b):
			out.append(b)
	return out
