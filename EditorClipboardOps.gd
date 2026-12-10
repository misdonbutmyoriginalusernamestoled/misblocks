# EditorClipboardOps.gd
# Операции буфера обмена (Copy, Cut, Paste, Duplicate, Delete), множественное выделение, группировка, выбор Parent/PrimaryPart.
class_name EditorClipboardOps
extends RefCounted

var builder: Node = null

var picking_parent_for: String = ""
var picking_primary_for: String = ""
var picking_weld_for: String = ""
var picking_weld_field: String = ""

func _init(p_builder: Node = null) -> void:
	builder = p_builder

func _ensure_connector():
	if builder != null and builder.has_method("_ensure_connector"):
		return builder._ensure_connector()
	return null

func _get_game_main():
	if builder != null and builder.has_method("_get_game_main"):
		return builder._get_game_main()
	return null

# ==================== ОПЕРАЦИИ НАД БЛОКАМИ ====================

func on_block_copy(block_id: String) -> void:
	var conn = _ensure_connector()
	if conn and conn.has_method("copy_block_params"):
		conn.copy_block_params(block_id)

func on_block_cut(block_id: String) -> void:
	var conn = _ensure_connector()
	if conn and conn.has_method("cut_block"):
		conn.cut_block(block_id)

func on_block_paste() -> void:
	var conn = _ensure_connector()
	if conn == null or not conn.has_method("paste_block_from_clipboard"):
		return
	conn.paste_block_from_clipboard(paste_target())

func paste_target() -> Vector3:
	if builder == null or builder.camera_ref == null:
		return Vector3(0, 0, 0)
	var conn = _ensure_connector()
	var world_3d = conn.get_world_3d() if conn and conn.has_method("get_world_3d") else null
	if world_3d == null:
		return Vector3(0, 0, 0)
	
	var vp := Vector2.ZERO
	var panel = builder.layout.viewport_panel_ref if (builder.layout != null) else null
	if panel != null and builder.has_method("_is_over_viewport") and builder._is_over_viewport():
		vp = builder._viewport_mouse_pos(builder.get_global_mouse_position())
	elif panel != null and builder.has_method("_viewport_mouse_pos"):
		vp = builder._viewport_mouse_pos(panel.get_global_rect().get_center())
	
	var space = world_3d.direct_space_state
	if space == null:
		return Vector3(0, 0, 0)
	var cam: Camera3D = builder.camera_ref
	var origin = cam.project_ray_origin(vp)
	var dir = cam.project_ray_normal(vp)
	var q = PhysicsRayQueryParameters3D.new()
	q.from = origin
	q.to = origin + dir * 100000.0
	q.collision_mask = 1
	q.collide_with_areas = false
	q.collide_with_bodies = true
	var res = space.intersect_ray(q)
	if not res:
		return Vector3(origin.x + dir.x * 12.0, 0.0, origin.z + dir.z * 12.0)
	var hit: Vector3 = res["position"]
	var collider = res.get("collider", null)
	var top_y := 0.0
	if collider is Node and builder.has_method("_find_block_in_parent_chain"):
		var tb = builder._find_block_in_parent_chain(collider)
		if tb != null and is_instance_valid(tb):
			top_y = tb.position.y + tb.get_aabb().size.y * tb.scale.y * 0.5
	return Vector3(hit.x, top_y, hit.z)

func on_block_duplicate(block_id: String, at_original: bool) -> void:
	var conn = _ensure_connector()
	if conn and conn.has_method("duplicate_block"):
		if builder != null:
			builder._push_undo("duplicate")
		conn.duplicate_block(block_id, at_original)
		if builder != null:
			builder._finish_undo()
			if builder.my_explorer and builder.my_explorer.has_method("focus_object"):
				var sel_conn = _ensure_connector()
				if sel_conn and sel_conn.has_method("get_selected_id"):
					builder.my_explorer.focus_object(str(sel_conn.get_selected_id()))

func on_block_remove(block_id: String) -> void:
	var conn = _ensure_connector()
	if conn and conn.has_method("remove_block"):
		if builder != null:
			builder._push_undo("delete")
		conn.remove_block(block_id)
		if builder != null:
			builder._finish_undo()
			builder._refresh_entities_in_explorer()
			builder._update_explorer_blocks()
			builder._refresh_scripts_in_explorer()

# ==================== ГРУППИРОВКА И ВЫБОР РОДИТЕЛЯ ====================

func on_group_pressed() -> void:
	var gm = _get_game_main()
	if gm == null or not gm.has_method("group_blocks") or builder == null:
		return
	var ids: Array = builder._selected_group_block_ids() if builder.has_method("_selected_group_block_ids") else []
	if ids.is_empty():
		print("No blocks to group — select blocks first")
		return
	# Группировка — полноценное изменение мира: без шага истории Ctrl+Z
	# после неё откатывал ПРЕДЫДУЩЕЕ действие (например, создание модели
	# до группировки), и модель выглядела «разгруппированной».
	if builder.has_method("_push_undo"):
		builder._push_undo("group")
	var gid: String = gm.group_blocks(ids)
	if builder.has_method("_finish_undo"):
		builder._finish_undo()
	builder._refresh_entities_in_explorer()
	builder._update_explorer_blocks()
	if gid != "":
		builder._on_entity_selected(gid)

func on_group_menu_pressed(id: int) -> void:
	if id == 1:
		on_group_to_folder()

func on_group_to_folder() -> void:
	var gm = _get_game_main()
	if gm == null or not gm.has_method("group_to_folder") or builder == null:
		return
	var eid := selected_entity_id()
	if builder.has_method("_push_undo"):
		builder._push_undo("group to folder")
	var fid: String = gm.group_to_folder(eid)
	if builder.has_method("_finish_undo"):
		builder._finish_undo()
	builder._refresh_entities_in_explorer()
	builder._update_explorer_blocks()
	if fid != "":
		builder._on_entity_selected(fid)

func on_ungroup_pressed() -> void:
	var eid := selected_entity_id()
	if eid == "":
		print("No model selected to ungroup")
		return
	if builder != null and builder.has_method("_on_entity_ungroup"):
		builder._on_entity_ungroup(eid)

# Pick-режимы взаимоисключающие: начатый выбор сбрасывает остальные,
# иначе клик мог попасть в ранее активный режим.
func _clear_other_picks(keep: String) -> void:
	if keep != "parent":
		picking_parent_for = ""
		if builder != null:
			builder._picking_parent_for = ""
	if keep != "primary":
		picking_primary_for = ""
		if builder != null:
			builder._picking_primary_for = ""
	if keep != "weld":
		picking_weld_for = ""
		picking_weld_field = ""
		if builder != null:
			builder._picking_weld_for = ""
			builder._picking_weld_field = ""

func start_parent_pick(target_id: String) -> void:
	_clear_other_picks("parent")
	picking_parent_for = target_id
	if builder != null:
		builder._picking_parent_for = target_id
	print("👆 Click the object to become the parent (Esc — cancel)")

func start_primary_pick(entity_id: String) -> void:
	_clear_other_picks("primary")
	picking_primary_for = entity_id
	if builder != null:
		builder._picking_primary_for = entity_id
	print("👆 Click a block of THIS model to make it the PrimaryPart (Esc - cancel)")

# Выбор точки сварки (C0/C1) — тот же режим, что и выбор родителя:
# кнопка Pick включает ожидание клика по объекту, клик в Explorer или
# в 3D-вьюпорте применяет выбор, Esc отменяет.
func start_weld_pick(entity_id: String, field: String) -> void:
	_clear_other_picks("weld")
	picking_weld_for = entity_id
	picking_weld_field = field
	if builder != null:
		builder._picking_weld_for = entity_id
		builder._picking_weld_field = field
	print("👆 Click a block to set Weld ", field, " (Esc — cancel)")

func finish_weld_pick(picked_id: String) -> void:
	if picking_weld_for == "":
		return
	var gm = _get_game_main()
	var block_id := picked_id
	# Если кликнули по модели — сохраняем id МОДЕЛИ, а не первого блока:
	# Weld сам сварит все её блоки в один жёсткий кластер. Раньше здесь
	# брался members[0], поэтому у модели приваривалась только одна деталь,
	# а остальные проваливались друг в друга.
	if gm and gm.has_method("get_entity"):
		var ent: Dictionary = gm.get_entity(picked_id)
		if not ent.is_empty():
			var members: Array = gm.get_entity_member_ids(picked_id) if gm.has_method("get_entity_member_ids") else []
			if members.is_empty():
				print("⚠️ Weld: choose a block or a model that contains blocks")
				return
	var field := picking_weld_field
	var weld_id := picking_weld_for
	picking_weld_for = ""
	picking_weld_field = ""
	if builder != null:
		builder._picking_weld_for = ""
		builder._picking_weld_field = ""
		# Назначение C0/C1 меняет физику сборки — это тоже шаг истории.
		if builder.has_method("_push_undo"):
			builder._push_undo("weld")
		if builder.properties_panel and builder.properties_panel.has_method("apply_weld_pick"):
			builder.properties_panel.apply_weld_pick(field, block_id)
		elif gm and gm.has_method("update_weld_property"):
			gm.update_weld_property(weld_id, field, block_id)
		if builder.has_method("_finish_undo"):
			builder._finish_undo()
		return
	if gm and gm.has_method("update_weld_property"):
		gm.update_weld_property(weld_id, field, block_id)

func finish_primary_pick(picked_id: String) -> void:
	if picking_primary_for == "":
		return
	var gm = _get_game_main()
	if gm and gm.has_method("set_primary_part"):
		if gm.set_primary_part(picking_primary_for, picked_id):
			print("🎯 PrimaryPart: ", picking_primary_for, " -> ", picked_id)
	picking_primary_for = ""
	if builder != null:
		builder._picking_primary_for = ""
		if builder.properties_panel and builder.properties_panel.has_method("refresh_current"):
			builder.properties_panel.refresh_current.call_deferred()

func finish_parent_pick(picked_id: String) -> void:
	if picking_parent_for == "":
		return
	var gm = _get_game_main()
	var final_parent := picked_id
	if gm and gm.has_method("get_root_entity_id"):
		var root_eid = gm.get_root_entity_id(picked_id)
		if root_eid != "":
			final_parent = root_eid
	if gm and gm.has_method("set_parent") and final_parent != picking_parent_for:
		gm.set_parent(picking_parent_for, final_parent)
		print("🔗 Parent assigned: ", picking_parent_for, " -> ", final_parent)
	picking_parent_for = ""
	if builder != null:
		builder._picking_parent_for = ""
		builder._refresh_entities_in_explorer.call_deferred()
		builder._update_explorer_blocks.call_deferred()

func cancel_picks() -> void:
	if picking_parent_for != "":
		print("🚫 Parent pick cancelled")
		picking_parent_for = ""
	if picking_primary_for != "":
		print("🚫 PrimaryPart pick cancelled")
		picking_primary_for = ""
	if picking_weld_for != "":
		print("🚫 Weld pick cancelled")
		picking_weld_for = ""
		picking_weld_field = ""
	if builder != null:
		builder._picking_parent_for = ""
		builder._picking_primary_for = ""
		builder._picking_weld_for = ""
		builder._picking_weld_field = ""

# ==================== ОПЕРАЦИИ НАД МОДЕЛЯМИ И ВЫДЕЛЕНИЕМ ====================

func selected_entity_id() -> String:
	if builder != null and builder.model_ops != null:
		return builder.model_ops.selected_entity_id()
	return ""

func copy_model(entity_id: String) -> void:
	if builder != null and builder.model_ops != null:
		builder.model_ops.copy_model(entity_id)

func paste_model() -> void:
	if builder != null and builder.model_ops != null:
		builder.model_ops.paste_model()

func cut_model(entity_id: String) -> void:
	if builder != null and builder.model_ops != null:
		builder.model_ops.cut_model(entity_id)

func delete_model(entity_id: String) -> void:
	if builder != null and builder.model_ops != null:
		builder.model_ops.delete_model(entity_id)

func has_model_in_clipboard() -> bool:
	if builder != null and builder.model_ops != null:
		return builder.model_ops.has_model_in_clipboard()
	return false

func has_block_in_clipboard() -> bool:
	if builder != null and builder.model_ops != null:
		return builder.model_ops.has_block_in_clipboard()
	return false

func selection_ids(primary_id: String) -> Array:
	if builder != null and builder.model_ops != null:
		return builder.model_ops.selection_ids(primary_id)
	return [primary_id]

func copy_selection(primary_id: String) -> void:
	if builder != null and builder.model_ops != null:
		builder.model_ops.copy_selection(primary_id)

func cut_selection(primary_id: String) -> void:
	if builder != null and builder.model_ops != null:
		builder.model_ops.cut_selection(primary_id)

func duplicate_selection(primary_id: String) -> void:
	if builder != null and builder.model_ops != null:
		builder.model_ops.duplicate_selection(primary_id)

func duplicate_offset(ids: Array) -> Vector3:
	if builder != null and builder.model_ops != null:
		return builder.model_ops.duplicate_offset(ids)
	return Vector3(1, 0, 1)

func remove_selection(primary_id: String) -> void:
	if builder != null and builder.model_ops != null:
		builder.model_ops.remove_selection(primary_id)
