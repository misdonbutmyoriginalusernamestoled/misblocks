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

# id сущности, если в Explorer выделена САМА сущность (модель, папка или
# компонент вроде Light/Weld/Script-parent). "" — если выделен блок/скрипт.
#
# Explorer — главный источник правды для горячих клавиш: он знает ТИП
# каждой выбранной строки. Без этой проверки Ctrl+D по компоненту или по
# модели смотрел на последний блок в 3D и дублировал/удалял не тот объект.
func _explorer_selected_entity() -> String:
	if ui == null:
		return ""
	var ex = ui.get("my_explorer")
	if ex == null or not is_instance_valid(ex) or not ex.has_method("selected_delete_targets"):
		return ""
	var targets: Array = ex.selected_delete_targets()
	if targets.size() != 1:
		return ""
	var t: Dictionary = targets[0]
	if str(t.get("type", "")) != "entity":
		return ""
	return str(t.get("id", ""))

# Блоки, ЯВНО выделенные в Explorer (строки блоков). Нужно для Ctrl+C/X/D:
# если пользователь ткнул в блок внутри модели, операция должна работать
# с этим блоком, а не подниматься до модели (Whole Model влияет на клики
# во вьюпорте, но не на выбор конкретной строки в дереве).
# Если среди выбранных есть сущность или скрипт — возвращаем []: ими
# занимаются *_model / операция со скриптом.
func selected_block_ids() -> Array:
	if ui == null:
		return []
	var ex = ui.get("my_explorer")
	if ex == null or not is_instance_valid(ex) or not ex.has_method("selected_delete_targets"):
		return []
	var targets: Array = ex.selected_delete_targets()
	if targets.is_empty():
		return []
	var ids: Array = []
	for t in targets:
		var d: Dictionary = t
		if str(d.get("type", "")) != "block":
			return []
		var bid := str(d.get("id", ""))
		if bid == "":
			return []
		ids.append(bid)
	return ids

# id сущности Model/Group, если выделена она сама или её блок. "" — иначе.
func selected_entity_id() -> String:
	var conn := _connector()
	var gm := _game_main()
	if conn == null or gm == null:
		return ""
	# 1) Явно выделенная в Explorer сущность (включая компоненты).
	var ex_eid := _explorer_selected_entity()
	if ex_eid != "":
		return ex_eid
	# 1b) Явно выделенный в Explorer БЛОК.
	#    Whole Model выключен — работаем с блоком (""), даже если в 3D
	#      последним был выбран какой-то блок модели;
	#    Whole Model включён — поднимаемся к ближайшей модели.
	var ex_blocks: Array = selected_block_ids()
	if not ex_blocks.is_empty():
		if not bool(conn.get("select_whole_model")):
			return ""
		var bid0 := str(ex_blocks[0])
		if gm.has_method("get_nearest_entity_id"):
			var near := str(gm.get_nearest_entity_id(bid0))
			if near != "":
				return near
		return ""
	var sel := str(conn.get_selected_id())
	if sel == "":
		return ""
	if gm.has_method("get_entity") and not gm.get_entity(sel).is_empty():
		return sel
	# 2) В 3D выбран блок. Сущностью он считается ТОЛЬКО при выборе всей
	#    модели (Whole Model / выделены все члены). Иначе Ctrl+C/X/D по
	#    блоку при выключенном Whole Model дублировал всю модель.
	if gm.has_method("get_root_entity_id"):
		var whole := false
		if conn.has_method("is_whole_model_selection"):
			whole = bool(conn.is_whole_model_selection(sel))
		if whole:
			var root := str(gm.get_root_entity_id(sel))
			if root != "":
				return root
	return ""

func selected_entity_ids() -> Array:
	if ui == null:
		return []
	var targets: Array = []
	var only_blocks := true
	var ex = ui.get("my_explorer")
	if ex != null and is_instance_valid(ex) and ex.has_method("selected_delete_targets"):
		targets = ex.selected_delete_targets()
		var out: Array = []
		for t in targets:
			var d: Dictionary = t
			var ttype := str(d.get("type", ""))
			if ttype != "entity":
				only_blocks = only_blocks and ttype == "block"
				continue
			var eid := str(d.get("id", ""))
			if eid == "":
				return []
			if not out.has(eid):
				out.append(eid)
		if not out.is_empty():
			return out
	if only_blocks:
		var conn := _connector()
		var gm := _game_main()
		if conn != null and gm != null \
				and conn.has_method("is_whole_model_selection") \
				and conn.has_method("get_selected_id"):
			var sel := str(conn.get_selected_id())
			if sel != "" and bool(conn.is_whole_model_selection(sel)):
				var root := ""
				if gm.has_method("get_root_entity_id"):
					root = str(gm.get_root_entity_id(sel))
				elif gm.has_method("_is_entity_id") and bool(gm._is_entity_id(sel)):
					root = sel
				if root != "":
					return [root]
	var single := selected_entity_id()
	if single != "":
		return [single]
	return []

func duplicate_models(entity_ids: Array) -> void:
	var gm = _game_main()
	if gm == null or not gm.has_method("duplicate_entity"):
		return
	var new_ids: Array = []
	for raw in entity_ids:
		var eid := str(raw)
		if eid == "":
			continue
		var new_id := str(gm.duplicate_entity(eid, true))
		if new_id != "":
			new_ids.append(new_id)
	if new_ids.is_empty():
		return
	_refresh()
	var member_ids: Array = []
	if gm.has_method("get_entity_member_ids"):
		for nid in new_ids:
			for mid in gm.get_entity_member_ids(nid):
				var bid := str(mid)
				if not member_ids.has(bid):
					member_ids.append(bid)
	var conn = _connector()
	if conn != null and conn.has_method("set_multi_selection") and not member_ids.is_empty():
		conn.set_multi_selection(member_ids)
		if conn.has_method("refresh_tool_handles"):
			conn.refresh_tool_handles()
	elif ui != null and ui.has_method("_on_entity_selected"):
		ui._on_entity_selected.call_deferred(new_ids[0])

# Смешанный выбор «модели + обычные блоки». Возвращает оба списка, только
# если выбраны ОБА типа: иначе пустые массивы, и вызывающий код работает
# по-старому (модели/блоки отдельно). Раньше Ctrl+D видел модели первыми и
# возвращался, поэтому блоки в общем выделении не дублировались.
func selected_mixed_targets() -> Dictionary:
	var empty := {"entities": [], "blocks": []}
	if ui == null:
		return empty
	var entities: Array = []
	var blocks: Array = []
	var ex = ui.get("my_explorer")
	if ex != null and is_instance_valid(ex) and ex.has_method("selected_delete_targets"):
		var targets: Array = ex.selected_delete_targets()
		if not targets.is_empty():
			for t in targets:
				var d: Dictionary = t
				var ttype := str(d.get("type", ""))
				var tid := str(d.get("id", ""))
				if tid == "":
					continue
				if ttype == "entity":
					if not entities.has(tid):
						entities.append(tid)
				elif ttype == "block":
					if not blocks.has(tid):
						blocks.append(tid)
			if entities.is_empty() or blocks.is_empty():
				return empty
			blocks = _drop_selected_entity_members(entities, blocks)
			if blocks.is_empty():
				return empty
			return {"entities": entities, "blocks": blocks}

	# Выбор во вьюпорте: Connector хранит только блоки. Модель считаем
	# выбранной, только если выбраны ВСЕ её блоки; остальные — обычные.
	var conn := _connector()
	var gm := _game_main()
	if conn == null or gm == null or not conn.has_method("get_multi_selection"):
		return empty
	var ids: Array = conn.get_multi_selection()
	if ids.size() < 2:
		return empty
	var selected_set: Dictionary = {}
	for raw in ids:
		selected_set[str(raw)] = true
	var consumed: Dictionary = {}
	for raw in ids:
		var bid := str(raw)
		if consumed.has(bid):
			continue
		var root := ""
		if gm.has_method("get_root_entity_id"):
			root = str(gm.get_root_entity_id(bid))
		if root != "" and not entities.has(root) and gm.has_method("get_entity_member_ids"):
			var members: Array = gm.get_entity_member_ids(root)
			var whole := not members.is_empty()
			for m in members:
				if not selected_set.has(str(m)):
					whole = false
					break
			if whole:
				entities.append(root)
				for m in members:
					consumed[str(m)] = true
				continue
		blocks.append(bid)
	if entities.is_empty() or blocks.is_empty():
		return empty
	return {"entities": entities, "blocks": blocks}

# Блоки, которые уже входят в выбранные модели, отдельно не дублируем:
# иначе копия размножилась бы дважды.
func _drop_selected_entity_members(entities: Array, blocks: Array) -> Array:
	var gm := _game_main()
	if gm == null or not gm.has_method("get_root_entity_id"):
		return blocks
	var out: Array = []
	for raw in blocks:
		var bid := str(raw)
		var root := str(gm.get_root_entity_id(bid))
		if root != "" and entities.has(root):
			continue
		out.append(bid)
	return out

# Копирует и модели, и блоки за один заход, затем выделяет всё созданное.
func duplicate_mixed(entities: Array, blocks: Array) -> void:
	var gm := _game_main()
	var conn := _connector()
	if gm == null or conn == null:
		return
	if gm.has_method("begin_bulk_sync"):
		gm.begin_bulk_sync()
	var new_entity_ids: Array = []
	for raw in entities:
		if not gm.has_method("duplicate_entity"):
			continue
		var nid := str(gm.duplicate_entity(str(raw), true))
		if nid != "":
			new_entity_ids.append(nid)
	var new_block_ids: Array = []
	for raw in blocks:
		if not conn.has_method("duplicate_block"):
			continue
		var nb = conn.duplicate_block(str(raw), true, Vector3(1, 0, 1), false, false)
		if nb != null and nb.has_meta("id"):
			new_block_ids.append(str(nb.get_meta("id")))
	if gm.has_method("end_bulk_sync"):
		gm.end_bulk_sync()
	_refresh()
	var selection: Array = []
	for nid in new_entity_ids:
		if gm.has_method("get_entity_member_ids"):
			for mid in gm.get_entity_member_ids(nid):
				var bid := str(mid)
				if not selection.has(bid):
					selection.append(bid)
	for bid in new_block_ids:
		if not selection.has(bid):
			selection.append(bid)
	if selection.is_empty():
		return
	if conn.has_method("set_multi_selection"):
		conn.set_multi_selection(selection)
	if conn.has_method("refresh_tool_handles"):
		conn.refresh_tool_handles()
	var panel = _properties()
	if panel and panel.has_method("_set_multi_mode"):
		panel._set_multi_mode(selection)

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
	# Компоненту (TextLabel/Decal/...) нужен конкретный блок. Берём текущее
	# выделение: так вторая подпись ставится на выбранный блок, а не поверх
	# прежней грани.
	var target := ""
	if gm.has_method("is_component_clipboard") and bool(gm.is_component_clipboard()):
		target = _paste_target_block()
	var new_id: String = gm.paste_entity_from_clipboard(target)
	if new_id == "":
		return
	_refresh()
	if ui != null and ui.has_method("_on_entity_selected"):
		ui._on_entity_selected(new_id)

# Блок, на который следует повесить вставляемый компонент. Источники:
# выделенный блок в Explorer, выделенный блок в 3D, либо родитель/член
# выделенной сущности. "" — если подходящего блока нет.
func _paste_target_block() -> String:
	var gm = _game_main()
	if gm == null:
		return ""
	if ui != null:
		var ex = ui.get("my_explorer")
		if ex != null and is_instance_valid(ex) and ex.has_method("selected_delete_targets"):
			var targets: Array = ex.selected_delete_targets()
			if targets.size() == 1:
				var t: Dictionary = targets[0]
				if str(t.get("type", "")) == "block":
					return str(t.get("id", ""))
				if str(t.get("type", "")) == "entity":
					var block := _entity_component_block(gm, str(t.get("id", "")))
					if block != "":
						return block
	var conn = _connector()
	if conn and conn.has_method("get_selected_id"):
		var sel := str(conn.get_selected_id())
		if sel != "" and gm.has_method("get_block_by_id") and gm.get_block_by_id(sel) != null:
			return sel
	return ""

# Блок, к которому можно прикрепить компонент: сам блок, ParentId компонента
# или PrimaryPart/первый блок модели.
func _entity_component_block(gm, eid: String) -> String:
	if eid == "" or not gm.has_method("get_entity"):
		return ""
	var ent = gm.get_entity(eid)
	if not (ent is Dictionary) or (ent as Dictionary).is_empty():
		return ""
	var etype := str(ent.get("Type", ""))
	if gm.has_method("_component_needs_block") and bool(gm._component_needs_block(etype)):
		return str(ent.get("ParentId", ""))
	var pp := str(ent.get("PrimaryPart", ""))
	if pp != "" and gm.has_method("get_block_by_id") and gm.get_block_by_id(pp) != null:
		return pp
	if gm.has_method("get_direct_entity_member_ids"):
		var members: Array = gm.get_direct_entity_member_ids(eid)
		if not members.is_empty():
			return str(members[0])
	return ""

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

func copy_selection(primary_id: String, ids_override: Array = []) -> void:
	var conn = _connector()
	if conn == null:
		return
	var ids: Array = ids_override.duplicate() if not ids_override.is_empty() else selection_ids(primary_id)
	if conn.has_method("copy_blocks_params"):
		conn.copy_blocks_params(ids)

func cut_selection(primary_id: String, ids_override: Array = []) -> void:
	var conn = _connector()
	if conn == null:
		return
	var ids: Array = ids_override.duplicate() if not ids_override.is_empty() else selection_ids(primary_id)
	if conn.has_method("cut_blocks"):
		conn.cut_blocks(ids)
	_refresh()

func duplicate_selection(primary_id: String, ids_override: Array = []) -> void:
	var conn = _connector()
	if conn == null:
		return
	var ids: Array = ids_override.duplicate() if not ids_override.is_empty() else selection_ids(primary_id)
	var gm = conn.get("game_main")
	if gm != null and gm.has_method("begin_bulk_sync"):
		gm.begin_bulk_sync()
	var new_ids: Array = []
	for bid in ids:
		if not conn.has_method("duplicate_block"):
			continue
		var nb = conn.duplicate_block(str(bid), true, Vector3(1, 0, 1), false, false)
		if nb != null and nb.has_meta("id"):
			new_ids.append(str(nb.get_meta("id")))
	if gm != null and gm.has_method("end_bulk_sync"):
		gm.end_bulk_sync()
	if new_ids.is_empty():
		_refresh()
		return
	_refresh()
	if conn.has_method("set_multi_selection"):
		conn.set_multi_selection(new_ids)
	if conn.has_method("refresh_tool_handles"):
		conn.refresh_tool_handles()
	var panel = _properties()
	if panel and panel.has_method("_set_multi_mode"):
		panel._set_multi_mode(new_ids)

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
