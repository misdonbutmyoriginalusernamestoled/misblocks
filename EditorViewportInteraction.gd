# EditorViewportInteraction.gd
# Интерактивное взаимодействие с 3D сценой: клики мыши, Drag&Drop, Marquee-выделение рамкой, контекстное 3D-меню.
class_name EditorViewportInteraction
extends RefCounted

const MarqueeRect = preload("res://MarqueeRect.gd")
const Units = preload("res://Units.gd")

var builder: Node = null

# Drag & Drop состояние
var _drag_block: MeshInstance3D = null
var _drag_group_positions: Dictionary = {}
var _drag_anchor_initial: Vector3 = Vector3.ZERO
var _drag_plane_y: float = 0.0
var _drag_press_viewport: Vector2 = Vector2.ZERO
var _drag_active: bool = false

# Marquee рамка
var _marquee_control: Control = null
var _marquee_active: bool = false
var _marquee_vp_start: Vector2 = Vector2.ZERO
var _marquee_vp_cur: Vector2 = Vector2.ZERO

# Контекстное меню вьюпорта
var _viewport_menu: PopupMenu = null
var _viewport_menu_block_id: String = ""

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

func is_over_viewport() -> bool:
	if builder == null or builder.layout == null:
		return false
	if builder.has_method("get_active_tab") and builder.get_active_tab() == "script":
		return false
	if builder._active_tab == "script":
		return false
	var mouse_global = builder.get_global_mouse_position()
	var panel = builder.layout.viewport_panel_ref
	if panel == null:
		return false
	if not panel.get_global_rect().has_point(mouse_global):
		return false
	if builder.layout.right_panel and builder.layout.right_panel.get_global_rect().has_point(mouse_global):
		return false
	return true

func node_has_block_id(node: Node) -> bool:
	var current: Node = node
	while current:
		if current is MeshInstance3D and current.has_meta("id"):
			return true
		current = current.get_parent()
	return false

func find_block_in_parent_chain(node: Node) -> MeshInstance3D:
	var current: Node = node
	var depth = 0
	while current and depth < 20:
		if current is MeshInstance3D and current.has_meta("id"):
			return current as MeshInstance3D
		current = current.get_parent()
		depth += 1
	return null

func block_id_from_node(node: Node) -> String:
	var n: Node = node
	var depth := 0
	while n != null and depth < 6:
		if n.has_meta("id") and n is MeshInstance3D:
			return str(n.get_meta("id"))
		n = n.get_parent()
		depth += 1
	return ""

func focus_explorer_on_block(collider: Node) -> void:
	if builder == null or builder.my_explorer == null or not builder.my_explorer.has_method("focus_object"):
		return
	var bid := block_id_from_node(collider)
	if bid == "":
		return
	builder.my_explorer.focus_object(bid)

func viewport_mouse_pos(window_pos: Vector2) -> Vector2:
	if builder == null or builder.layout == null:
		return window_pos
	var panel = builder.layout.viewport_panel_ref
	if panel == null:
		return window_pos
	return window_pos - panel.get_global_rect().position

func window_from_viewport(vp: Vector2) -> Vector2:
	if builder == null or builder.layout == null:
		return vp
	var panel = builder.layout.viewport_panel_ref
	if panel == null:
		return vp
	return panel.get_global_rect().position + vp

# ==================== ОБРАБОТКА НАЖАТИЙ И РЕЙКАСТОВ ====================

func handle_viewport_press(event: InputEvent) -> void:
	if builder == null or builder.camera_ref == null or builder.connector_ref == null or builder.layout == null:
		return
	var vp = viewport_mouse_pos(event.position)
	var world_3d = builder.connector_ref.get_world_3d()
	if world_3d == null:
		return
	var space_state = world_3d.direct_space_state
	if space_state == null:
		return
	var from = builder.camera_ref.project_ray_origin(vp)
	var dir = builder.camera_ref.project_ray_normal(vp)
	var to = from + dir * 100000.0

	var tool_active = builder._is_tool_active() if builder.has_method("_is_tool_active") else false

	if tool_active:
		var h_query := PhysicsRayQueryParameters3D.new()
		h_query.from = from
		h_query.to = to
		h_query.collision_mask = 2 | 4 | 8
		h_query.collide_with_areas = false
		h_query.collide_with_bodies = true
		var h_result = space_state.intersect_ray(h_query)
		if h_result and h_result.has("collider"):
			var h_collider = h_result["collider"]
			if h_collider.has_meta("is_handle") or h_collider.has_meta("is_arrow") or h_collider.has_meta("is_ring"):
				return

	var query = PhysicsRayQueryParameters3D.new()
	query.from = from
	query.to = to
	query.collision_mask = 1
	query.collide_with_areas = false
	query.collide_with_bodies = true
	var result = space_state.intersect_ray(query)

	if event.ctrl_pressed or event.shift_pressed:
		if result and result.has("collider"):
			if toggle_block_in_multi(result["collider"]):
				start_potential_drag(result["collider"])
		return

	if not result:
		if tool_active:
			if builder.connector_ref.has_method("clear_selection"):
				builder.connector_ref.clear_selection()
			if builder.has_method("_hide_light_gizmo"):
				builder._hide_light_gizmo()
		else:
			begin_marquee(event.position)
		return

	var collider = result["collider"]

	if tool_active:
		if collider is StaticBody3D and not node_has_block_id(collider):
			if builder.connector_ref.has_method("clear_selection"):
				builder.connector_ref.clear_selection()
			if builder.has_method("_hide_light_gizmo"):
				builder._hide_light_gizmo()
			return
		if toggle_select_block(collider):
			start_potential_drag(collider)
			focus_explorer_on_block(collider)
		return

	if collider is Node and node_has_block_id(collider):
		if toggle_select_block(collider):
			start_potential_drag(collider)
			focus_explorer_on_block(collider)
	else:
		begin_marquee(event.position)

func handle_viewport_release(event: InputEvent) -> void:
	if _marquee_active:
		finish_marquee()
	if _drag_block != null:
		end_drag()

func toggle_select_block(collider: Node) -> bool:
	var block = find_block_in_parent_chain(collider)
	if block == null or not block.has_meta("id"):
		return false
	var bid: String = str(block.get_meta("id"))
	var conn = _ensure_connector()
	if conn and conn.has_method("select_block"):
		conn.select_block(bid)
	if builder != null and builder.has_method("_refresh_properties_for_selection"):
		builder._refresh_properties_for_selection()
	return true

func toggle_block_in_multi(collider: Node) -> bool:
	var block = find_block_in_parent_chain(collider)
	if block == null or not block.has_meta("id"):
		return false
	var bid: String = str(block.get_meta("id"))
	var conn = _ensure_connector()
	if conn == null:
		return false
	if conn.has_method("toggle_multi_selection"):
		conn.toggle_multi_selection(bid)
	if builder != null and builder.has_method("_refresh_properties_for_selection"):
		builder._refresh_properties_for_selection()
	return true

# ==================== MARQUEE (РАМКА ВЫДЕЛЕНИЯ) ====================

func begin_marquee(window_pos: Vector2) -> void:
	if builder == null or builder.layout == null:
		return
	_marquee_active = true
	_marquee_vp_start = viewport_mouse_pos(window_pos)
	_marquee_vp_cur = _marquee_vp_start
	if _marquee_control == null:
		_marquee_control = MarqueeRect.new()
		builder.layout.viewport_panel_ref.add_child(_marquee_control)
	_marquee_control.visible = true
	_marquee_control.set_rect(_marquee_vp_start, _marquee_vp_cur)

func update_marquee(event: InputEventMouseMotion) -> void:
	if not _marquee_active:
		return
	_marquee_vp_cur = viewport_mouse_pos(event.position)
	if _marquee_control != null:
		_marquee_control.set_rect(_marquee_vp_start, _marquee_vp_cur)

func finish_marquee() -> void:
	_marquee_active = false
	if _marquee_control != null:
		_marquee_control.visible = false
	if builder == null or builder.camera_ref == null or builder.connector_ref == null:
		return
	var r := Rect2(
		minf(_marquee_vp_start.x, _marquee_vp_cur.x),
		minf(_marquee_vp_start.y, _marquee_vp_cur.y),
		absf(_marquee_vp_cur.x - _marquee_vp_start.x),
		absf(_marquee_vp_cur.y - _marquee_vp_start.y)
	)
	if r.size.x < 4.0 and r.size.y < 4.0:
		return
	var conn = _ensure_connector()
	var blocks_list = conn.get_blocks() if conn and conn.has_method("get_blocks") else []
	var selected_ids: Array = []
	for b in blocks_list:
		if b is Node3D and b.has_meta("id"):
			var p3: Vector3 = (b as Node3D).global_position
			if builder.camera_ref.is_position_behind(p3):
				continue
			var p2: Vector2 = builder.camera_ref.unproject_position(p3)
			if r.has_point(p2):
				selected_ids.append(str(b.get_meta("id")))
	if conn and conn.has_method("set_multi_selection"):
		conn.set_multi_selection(selected_ids)
	if builder.has_method("_refresh_properties_for_selection"):
		builder._refresh_properties_for_selection()

# ==================== DRAG & DROP ====================

func start_potential_drag(collider: Node) -> void:
	var block = find_block_in_parent_chain(collider)
	if block == null or not block.has_meta("id") or builder == null:
		return
	_drag_block = block
	_drag_press_viewport = viewport_mouse_pos(builder.get_global_mouse_position())
	_drag_anchor_initial = block.position
	_drag_plane_y = block.position.y
	var bid := str(block.get_meta("id"))
	var ids: Array = [bid]
	var gm = _get_game_main()
	var conn = _ensure_connector()
	if conn != null and conn.has_method("get_multi_selection"):
		var multi: Array = conn.get_multi_selection()
		if multi.size() > 1 and multi.has(bid):
			ids = multi.duplicate()
	elif gm and builder.select_whole_model and gm.has_method("get_root_entity_id"):
		var root = gm.get_root_entity_id(bid)
		if root != "" and gm.has_method("get_entity_member_ids"):
			ids = gm.get_entity_member_ids(root)
	_drag_group_positions.clear()
	for drag_bid in ids:
		var b = gm.get_block_by_id(drag_bid) if gm and gm.has_method("get_block_by_id") else null
		if b != null and is_instance_valid(b):
			_drag_group_positions[b] = b.position

func update_drag(event: InputEventMouseMotion) -> void:
	if _drag_block == null or not is_instance_valid(_drag_block) or builder == null or builder.camera_ref == null:
		return
	var vp = viewport_mouse_pos(event.position)
	if not _drag_active:
		if vp.distance_to(_drag_press_viewport) < 6.0:
			return
		_drag_active = true
		var drag_conn = _ensure_connector()
		if drag_conn and drag_conn.has_method("remove_tool_handles"):
			drag_conn.remove_tool_handles()
	var world_3d = builder.camera_ref.get_world_3d()
	if world_3d == null:
		return
	var space = world_3d.direct_space_state
	if space == null:
		return
	var origin = builder.camera_ref.project_ray_origin(vp)
	var dir = builder.camera_ref.project_ray_normal(vp)
	var q = PhysicsRayQueryParameters3D.new()
	q.from = origin
	q.to = origin + dir * 100000.0
	q.collision_mask = 1
	q.collide_with_areas = false
	q.collide_with_bodies = true
	q.exclude = drag_excluded_rids()
	var res = space.intersect_ray(q)
	if not res:
		return
	var hit: Vector3 = res["position"]
	var collider = res.get("collider") if res.has("collider") else null
	var top_y := 0.0
	if collider is Node:
		var target_block = find_block_in_parent_chain(collider)
		if target_block != null and is_instance_valid(target_block):
			top_y = target_block.position.y + target_block.get_aabb().size.y * target_block.scale.y * 0.5
	var half_h = _drag_block.get_aabb().size.y * _drag_block.scale.y * 0.5
	var target = Vector3(hit.x, top_y + half_h, hit.z)
	if builder.grid_snap_enabled:
		var step: float = Units.to_meters(builder._parse_snap_value(builder._get_snap_text()))
		if step > 0.0:
			target.x = snapped(target.x, step)
			target.z = snapped(target.z, step)
	var delta = target - _drag_anchor_initial
	for b in _drag_group_positions:
		if is_instance_valid(b):
			b.position = _drag_group_positions[b] + delta

func end_drag() -> void:
	if _drag_block != null and not _drag_group_positions.is_empty():
		sync_dragged_positions()
	_drag_block = null
	_drag_group_positions.clear()
	_drag_active = false

func sync_dragged_positions() -> void:
	var conn = _ensure_connector()
	if conn == null or not conn.has_method("save_block_to_json"):
		return
	for b in _drag_group_positions:
		if is_instance_valid(b):
			conn.save_block_to_json(b)

func drag_excluded_rids() -> Array:
	var rids: Array = []
	for b in _drag_group_positions:
		if not is_instance_valid(b):
			continue
		for child in b.get_children():
			if child is StaticBody3D:
				rids.append(child.get_rid())
	return rids

# ==================== КОНТЕКСТНОЕ МЕНЮ 3D ====================

func viewport_ray_hit(window_pos: Vector2) -> Dictionary:
	if builder == null or builder.camera_ref == null or builder.connector_ref == null:
		return {}
	var vp = viewport_mouse_pos(window_pos)
	var world_3d = builder.connector_ref.get_world_3d()
	if world_3d == null:
		return {}
	var space = world_3d.direct_space_state
	if space == null:
		return {}
	var from = builder.camera_ref.project_ray_origin(vp)
	var dir = builder.camera_ref.project_ray_normal(vp)
	var q = PhysicsRayQueryParameters3D.new()
	q.from = from
	q.to = from + dir * 100000.0
	q.collision_mask = 1
	q.collide_with_areas = false
	q.collide_with_bodies = true
	return space.intersect_ray(q)

func show_viewport_context_menu(event: InputEvent) -> void:
	if builder == null:
		return
	var hit = viewport_ray_hit(event.position)
	_viewport_menu_block_id = ""
	if hit and hit.has("collider"):
		var col = hit["collider"]
		if col is Node and node_has_block_id(col):
			var tb = find_block_in_parent_chain(col)
			if tb and tb.has_meta("id"):
				_viewport_menu_block_id = str(tb.get_meta("id"))

	if _viewport_menu == null:
		_viewport_menu = PopupMenu.new()
		_viewport_menu.name = "ViewportContextMenu"
		builder.add_child(_viewport_menu)
		if builder.has_method("_style_popup_menu"):
			builder._style_popup_menu(_viewport_menu)
		_viewport_menu.id_pressed.connect(on_viewport_menu_pressed)

	_viewport_menu.clear()
	var b_id = _viewport_menu_block_id
	var has_b = (b_id != "")
	var has_clip_block = builder._has_block_in_clipboard() if builder.has_method("_has_block_in_clipboard") else false
	var has_clip_model = builder._has_model_in_clipboard() if builder.has_method("_has_model_in_clipboard") else false
	var can_paste = has_clip_block or has_clip_model

	_viewport_menu.add_icon_item(builder._load_icon("cut"), "Cut", builder.VCTX_CUT, KEY_X | KEY_MASK_CTRL)
	_viewport_menu.set_item_disabled(_viewport_menu.get_item_count() - 1, not has_b)
	_viewport_menu.add_icon_item(builder._load_icon("copy"), "Copy", builder.VCTX_COPY, KEY_C | KEY_MASK_CTRL)
	_viewport_menu.set_item_disabled(_viewport_menu.get_item_count() - 1, not has_b)
	_viewport_menu.add_icon_item(builder._load_icon("paste"), "Paste", builder.VCTX_PASTE, KEY_V | KEY_MASK_CTRL)
	_viewport_menu.set_item_disabled(_viewport_menu.get_item_count() - 1, not can_paste)
	_viewport_menu.add_icon_item(builder._load_icon("duplicate"), "Duplicate", builder.VCTX_CP, KEY_D | KEY_MASK_CTRL)
	_viewport_menu.set_item_disabled(_viewport_menu.get_item_count() - 1, not has_b)
	_viewport_menu.add_separator()
	_viewport_menu.add_icon_item(builder._load_icon("delete"), "Delete", builder.VCTX_REMOVE, KEY_DELETE)
	_viewport_menu.set_item_disabled(_viewport_menu.get_item_count() - 1, not has_b)
	_viewport_menu.add_icon_item(builder._load_icon("rename"), "Rename", builder.VCTX_RENAME, KEY_F2)
	_viewport_menu.set_item_disabled(_viewport_menu.get_item_count() - 1, not has_b)
	_viewport_menu.add_separator()
	_viewport_menu.add_icon_item(builder._load_icon("group"), "Group as Model", builder.VCTX_GROUP, KEY_G | KEY_MASK_CTRL)
	_viewport_menu.set_item_disabled(_viewport_menu.get_item_count() - 1, not has_b)

	var add_sub = PopupMenu.new()
	add_sub.name = "ViewportAddSub"
	if builder.has_method("_style_popup_menu"):
		builder._style_popup_menu(add_sub)
	for i in builder.ADD_SHAPES.size():
		add_sub.add_icon_item(builder._load_icon(builder.ADD_SHAPES[i].to_lower()), builder.ADD_SHAPES[i], builder.VCTX_ADD_BASE + i)
	add_sub.add_separator()
	add_sub.add_icon_item(builder._load_icon("script"), "Script", builder.VCTX_SCRIPT)
	add_sub.add_icon_item(builder._load_icon("model"), "Model", builder.VCTX_MODEL)
	add_sub.add_icon_item(builder._load_icon("light"), "Light", builder.VCTX_LIGHT)
	add_sub.add_icon_item(builder._load_icon("sound"), "Sound", builder.VCTX_SOUND)
	add_sub.add_icon_item(builder._load_icon("textlabel"), "TextLabel", builder.VCTX_TEXT)
	add_sub.add_icon_item(builder._load_icon("clickdetector"), "ClickDetector", builder.VCTX_CLICK)
	add_sub.id_pressed.connect(on_viewport_menu_pressed)
	if not _viewport_menu.has_node("ViewportAddSub"):
		_viewport_menu.add_child(add_sub)
	_viewport_menu.add_submenu_item("Add", "ViewportAddSub", 999)

	_viewport_menu.position = Vector2i(int(event.position.x), int(event.position.y))
	_viewport_menu.popup()
	if builder.has_method("_fade_popup_later"):
		builder._fade_popup_later(_viewport_menu)

func on_viewport_menu_pressed(id: int) -> void:
	if builder == null:
		return
	var b_id = _viewport_menu_block_id
	match id:
		builder.VCTX_COPY:
			if b_id != "":
				builder._on_block_copy(b_id)
		builder.VCTX_PASTE:
			builder._on_block_paste()
		builder.VCTX_CUT:
			if b_id != "":
				builder._on_block_cut(b_id)
		builder.VCTX_CP:
			if b_id != "":
				builder._on_block_duplicate(b_id, false)
		builder.VCTX_REMOVE:
			if b_id != "":
				builder._on_block_remove(b_id)
		builder.VCTX_RENAME:
			if b_id != "":
				builder._show_rename_dialog(b_id)
		builder.VCTX_GROUP:
			builder._on_group_pressed()
		builder.VCTX_SCRIPT:
			builder._on_script_new(b_id)
		builder.VCTX_MODEL:
			builder._on_entity_add("Model")
		builder.VCTX_LIGHT:
			builder._on_lighting_selected(1)
		builder.VCTX_SOUND:
			if b_id != "":
				builder._on_component_add("Sound", b_id)
		builder.VCTX_TEXT:
			if b_id != "":
				builder._on_component_add("TextLabel", b_id)
		builder.VCTX_CLICK:
			if b_id != "":
				builder._on_component_add("ClickDetector", b_id)
		_:
			if id >= builder.VCTX_ADD_BASE and id < builder.VCTX_ADD_BASE + builder.ADD_SHAPES.size():
				builder._add_block(builder.ADD_SHAPES[id - builder.VCTX_ADD_BASE])
