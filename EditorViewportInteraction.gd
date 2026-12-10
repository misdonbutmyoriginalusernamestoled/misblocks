# EditorViewportInteraction.gd
# Интерактивное взаимодействие с 3D сценой: клики мыши, Drag&Drop, Marquee-выделение рамкой, контекстное 3D-меню.
class_name EditorViewportInteraction
extends RefCounted

const MarqueeRect = preload("res://MarqueeRect.gd")
const Units = preload("res://Units.gd")
const SettingsScript = preload("res://Settings.gd")
const UIScaleUtil = preload("res://UIScale.gd")
const SnapModes = preload("res://SnapModes.gd")

var builder: Node = null
# View-only режим Team Create: смотреть можно, редактировать — нет.
var team_view_only := false

# Drag & Drop состояние
var _drag_block: MeshInstance3D = null
var _drag_group_positions: Dictionary = {}
var _drag_anchor_initial: Vector3 = Vector3.ZERO
var _drag_plane_y: float = 0.0
var _drag_press_viewport: Vector2 = Vector2.ZERO
var _drag_active: bool = false
# Смещение между центром блока и точкой, за которую его взяли. Без него
# блок прыгал центром под курсор при захвате за край.
var _drag_grab_offset: Vector3 = Vector3.ZERO
# Плоскость, в которой блок движется, когда под курсором нет поверхности.
var _drag_plane_origin: Vector3 = Vector3.ZERO
# Открыт ли шаг Undo для ЭТОГО перетаскивания. Раньше драг мышью прямо во
# вьюпорте вообще не попадал в историю: Ctrl+Z отменял предыдущее действие
# (например, более ранний перенос), и казалось, что «возвращается не то».
var _drag_undo_open: bool = false

# Marquee рамка
var _marquee_control: Control = null
var _marquee_active: bool = false
var _marquee_vp_start: Vector2 = Vector2.ZERO
var _marquee_vp_cur: Vector2 = Vector2.ZERO

# Контекстное меню вьюпорта
var _viewport_menu: PopupMenu = null
var _viewport_menu_block_id: String = ""

# ПОВТОРНЫЙ КЛИК — СЛЕДУЮЩИЙ БЛОК ПОД КУРСОРОМ.
#
# Тонкий клин может стоять вплотную к большой плите: луч попадает сначала
# в плиту, и клин «невозможно выделить» — он всегда за чужим коллайдером.
# Запоминаем все блоки вдоль луча; повторный клик в ту же точку переключает
# выбор на следующий. Так до любого перекрытого блока можно добраться.
var _pick_hits: Array = []
var _pick_rids: Array = []
var _pick_index: int = 0
var _pick_screen: Vector2 = Vector2(-99999, -99999)
var _pick_msec: int = 0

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

# Идёт ли перетаскивание блока прямо сейчас. EditorUIBuilder проверял
# СВОЙ _drag_block, а состояние живёт здесь — из-за этого mouse-motion
# никогда не доходил до update_drag() и блок не двигался.
func is_dragging() -> bool:
	return _drag_block != null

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
	var script_panel = builder.layout.get_meta("script_view_panel", null)
	if script_panel != null and is_instance_valid(script_panel) and script_panel.visible:
		if script_panel.get_global_rect().has_point(mouse_global):
			return false
	# Curve — панель ПОВЕРХ вьюпорта. Клики по ней не должны
	# считаться кликами в 3D: иначе редактор снимал фокус с полей и мог
	# обрабатывать нажатие как выбор по сцене.
	var curve_panel = builder.get("curve_maker")
	if curve_panel != null and is_instance_valid(curve_panel) and curve_panel.visible:
		if curve_panel.get_global_rect().has_point(mouse_global):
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

func is_locked_node(node: Node) -> bool:
	var block = find_block_in_parent_chain(node)
	return block != null and bool(block.get_meta("locked", false))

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
	# В режиме Whole Model клик по любой части выделяет ВСЮ модель. Фокус в
	# Explorer обязан показывать ту же строку — модель, а не отдельный блок.
	#
	# Раньше здесь всегда звался focus_object(bid): он снимал выбор модели и
	# выделял строку конкретного блока. В итоге клик по модели выглядел как
	# выделение модели целиком, а Delete удалял только этот один блок —
	# «удаляю модель, а удаляется то, что я выделил в ней».
	var focus_id := bid
	if bool(builder.select_whole_model):
		var gm = _get_game_main()
		if gm != null and gm.has_method("get_root_entity_id"):
			var root := str(gm.get_root_entity_id(bid))
			if root != "":
				focus_id = root
	builder.my_explorer.focus_object(focus_id)

func viewport_mouse_pos(window_pos: Vector2) -> Vector2:
	if builder == null:
		return window_pos
	var container = builder.viewport_container
	var vp = builder.viewport_ref
	if container == null or vp == null:
		# Fallback для старой сцены без SubViewportContainer.
		if builder.layout == null or builder.layout.viewport_panel_ref == null:
			return window_pos
		return window_pos - builder.layout.viewport_panel_ref.get_global_rect().position
	# Координаты окна -> локальные координаты контейнера 3D-вида.
	var local: Vector2 = container.get_global_transform_with_canvas().affine_inverse() * window_pos
	# SubViewportContainer может растягивать SubViewport (stretch). Переводим
	# локальные координаты контейнера в координаты самого SubViewport.
	if container.size.x > 0.0 and container.size.y > 0.0:
		local *= Vector2(vp.size) / container.size
	return local

func window_from_viewport(vp: Vector2) -> Vector2:
	if builder == null:
		return vp
	var container = builder.viewport_container
	var sub = builder.viewport_ref
	if container == null or sub == null:
		if builder.layout == null or builder.layout.viewport_panel_ref == null:
			return vp
		return builder.layout.viewport_panel_ref.get_global_rect().position + vp
	var local := vp
	if container.size.x > 0.0 and container.size.y > 0.0:
		local *= container.size / Vector2(sub.size)
	return container.get_global_transform_with_canvas() * local

# ==================== ОБРАБОТКА НАЖАТИЙ И РЕЙКАСТОВ ====================

# Клик по пустому месту не должен оставлять курсор в поле ввода: иначе
# редактор считает, что идёт ввод текста, и блокирует горячие клавиши.
# TextEdit (редактор скриптов) намеренно не трогаем.
func _release_text_focus() -> void:
	if builder == null:
		return
	var vp := builder.get_viewport()
	if vp == null:
		return
	var focus_owner := vp.gui_get_focus_owner()
	if focus_owner is LineEdit or focus_owner is SpinBox:
		vp.gui_release_focus()

# Панель свойств после снятия выбора не должна продолжать показывать
# свойства старого блока.
func _refresh_properties() -> void:
	if builder != null and builder.has_method("_refresh_properties_for_selection"):
		builder._refresh_properties_for_selection()

# Все БЛОКИ вдоль луча, от ближнего к дальнему.
#
# `intersect_ray` возвращает только первый коллайдер. Если тонкий блок
# стоит вплотную к большой плите, первым всегда оказывается плита, и
# клин выбрать нельзя. Здесь луч повторяется с исключением уже найденных
# тел. Обход останавливается на первом НЕ-блоке (стена, пол), чтобы
# нельзя было «проткнуть» стену и выделить то, что за ней.
func _ray_hit_blocks(space_state, from: Vector3, to: Vector3) -> Array:
	var hits: Array = []
	var excluded: Array = []
	for _i in range(16):
		var q := PhysicsRayQueryParameters3D.new()
		q.from = from
		q.to = to
		q.collision_mask = 1 | 16
		q.collide_with_areas = false
		q.collide_with_bodies = true
		q.exclude = excluded
		var r: Dictionary = space_state.intersect_ray(q)
		if r.is_empty():
			break
		var col = r.get("collider")
		# Компонент (TextLabel/Decal/…) — отдельный слой выбора. Он лежит
		# на поверхности блока, поэтому должен выбираться раньше блока,
		# к которому прикреплён.
		if col is Node and bool((col as Node).get_meta("is_component_pick", false)):
			hits.append(r)
			break
		var is_block: bool = col is Node and find_block_in_parent_chain(col) != null
		if not is_block:
			# Первый не-блок возвращаем как обычный клик (сброс выбора).
			if hits.is_empty():
				hits.append(r)
			break
		hits.append(r)
		if col is CollisionObject3D:
			var rid: RID = (col as CollisionObject3D).get_rid()
			if rid.is_valid():
				excluded.append(rid)
			else:
				break
		else:
			break
	return hits

# Выбирает, какой из блоков вдоль луча отдать на этот клик.
#
# Если по той же экранной точке кликают повторно (в пределах нескольких
# пикселей и полутора секунд) — переключаемся на следующий блок в списке.
# Так тонкий клин, спрятанный за большой плитой, выделяется вторым кликом.
func _pick_result_at(space_state, from: Vector3, to: Vector3,
		screen_pos: Vector2) -> Dictionary:
	var hits: Array = _ray_hit_blocks(space_state, from, to)
	if hits.is_empty():
		_pick_hits = []
		_pick_rids = []
		_pick_index = 0
	# ПОДСКАЗКА ПО МЕЛКИМ БЛОКАМ.
	#
	# Тонкий клин на экране занимает несколько пикселей, и луч может пройти
	# мимо его грани или упереться в соседнюю плиту. Если клик попал внутрь
	# экранного габарита МАЛЕНЬКОГО блока, выделяем его напрямую, а не
	# заставляем кликать дважды.
	var assist := _small_block_at_screen_pos(screen_pos, from, hits)
	if not assist.is_empty():
		_pick_hits = []
		_pick_rids = []
		_pick_index = 0
		return assist
	if hits.is_empty():
		return {}
	var rids: Array = []
	for h in hits:
		var c = h.get("collider")
		if c is CollisionObject3D:
			rids.append((c as CollisionObject3D).get_rid())
		else:
			rids.append(RID())
	var now := Time.get_ticks_msec()
	var same_ray := screen_pos.distance_to(_pick_screen) <= 6.0 \
			and now - _pick_msec <= 1500 \
			and _rids_equal(_pick_rids, rids)
	if same_ray and hits.size() > 1:
		_pick_index = (_pick_index + 1) % hits.size()
	else:
		_pick_index = 0
	_pick_hits = hits
	_pick_rids = rids
	_pick_screen = screen_pos
	_pick_msec = now
	return hits[_pick_index]

func _rids_equal(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	for i in range(a.size()):
		if a[i] != b[i]:
			return false
	return true

# Ближайший МАЛЕНЬКИЙ блок под курсором (по экранной проекции AABB).
#
# Нужен для тонких деталей: клин толщиной 10 см на экране — полоска в
# несколько пикселей, и обычный луч либо проходит мимо, либо попадает в
# соседнюю плиту. Проецируем габарит каждого блока на экран; если клик
# внутри проекции и блок занимает мало места — считаем, что попали в него.
func _small_block_at_screen_pos(screen_pos: Vector2, from: Vector3,
		hits: Array) -> Dictionary:
	if builder == null or builder.camera_ref == null:
		return {}
	var cam: Camera3D = builder.camera_ref
	var gm = _get_game_main()
	if gm == null or not gm.has_method("get_blocks"):
		return {}
	# Сквозь стену/пол не выделяем: если первый луч упёрся в не-блок,
	# подсказка отключается.
	var front_dist := INF
	if not hits.is_empty():
		var front_col = hits[0].get("collider")
		if not (front_col is Node and find_block_in_parent_chain(front_col) != null):
			return {}
		front_dist = from.distance_to(hits[0].get("position", Vector3.ZERO))
	var best_block = null
	var best_area := INF
	var vp = cam.get_viewport()
	var vp_h := 900.0
	if vp != null:
		vp_h = maxf(vp.get_visible_rect().size.y, 1.0)
	var tan_half := tan(deg_to_rad(cam.fov) * 0.5)
	for b in gm.get_blocks():
		if not (b is MeshInstance3D) or not is_instance_valid(b):
			continue
		var aabb: AABB = (b as MeshInstance3D).get_aabb()
		if aabb.size.length_squared() <= 0.0:
			continue
		var xf: Transform3D = (b as MeshInstance3D).global_transform
		var cw := xf * aabb.get_center()
		if cam.is_position_behind(cw):
			continue
		var csp := cam.unproject_position(cw)
		if not is_finite(csp.x) or not is_finite(csp.y):
			continue
		var dist := from.distance_to(cw)
		if dist <= 0.001:
			continue
		var radius_world := aabb.size.length() * 0.5
		var radius_px := radius_world / maxf(dist * tan_half, 0.001) * (vp_h * 0.5)
		var pad := Vector2(radius_px + 6.0, radius_px + 6.0)
		if not Rect2(csp - pad, pad * 2.0).has_point(screen_pos):
			continue
		var mn := Vector2(INF, INF)
		var mx := Vector2(-INF, -INF)
		var behind := false
		for i in range(8):
			var wp: Vector3 = xf * aabb.get_endpoint(i)
			if cam.is_position_behind(wp):
				behind = true
				break
			var sp: Vector2 = cam.unproject_position(wp)
			mn = mn.min(sp)
			mx = mx.max(sp)
		if behind:
			continue
		var sz: Vector2 = mx - mn
		if sz.x <= 0.0 or sz.y <= 0.0:
			continue
		# «Маленький» = тонкий или мал по площади на экране.
		var area: float = sz.x * sz.y
		if minf(sz.x, sz.y) > 14.0 and area > 900.0:
			continue
		# Клик должен быть внутри самого габарита (без расширения),
		# иначе подсказка срабатывала бы рядом с мелкими блоками.
		var rect := Rect2(mn, sz)
		if not rect.has_point(screen_pos):
			continue
		var d: float = from.distance_to((b as Node3D).global_position)
		# Не дальше переднего попадания больше чем на 1.5 м: иначе
		# «подсвечивались» бы блоки за стеной.
		if front_dist < INF and d > front_dist + 1.5:
			continue
		if area < best_area:
			best_area = area
			best_block = b
	if best_block == null:
		return {}
	return {
		"collider": best_block,
		"position": (best_block as Node3D).global_position,
	}

func handle_viewport_press(event: InputEvent) -> void:
	if team_view_only:
		return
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
	var result = _pick_result_at(space_state, from, to, event.position)

	# КОМПОНЕНТ (подпись/декаль) под курсором: выбираем его как отдельный
	# объект, а не блок под ним. Иначе клик по картинке выделял блок, и у
	# компонента не было ни рамки, ни горячих клавиш.
	if result and result.has("collider"):
		var comp_col = result["collider"]
		if comp_col is Node and bool((comp_col as Node).get_meta("is_component_pick", false)):
			_release_text_focus()
			var comp_eid := str((comp_col as Node).get_meta("entity_id", ""))
			if comp_eid != "" and builder.has_method("_on_entity_selected"):
				builder._on_entity_selected(comp_eid)
			return

	if result and result.has("collider") and is_locked_node(result["collider"]):
		return

	# Активный режим Pick (родитель / PrimaryPart / Weld): клик в 3D
	# завершает выбор так же, как клик по строке в Explorer. Обычное
	# выделение и перетаскивание при этом не запускаются.
	if result and result.has("collider") and try_pick_block(result["collider"]):
		return

	if event.ctrl_pressed or event.shift_pressed:
		if result and result.has("collider"):
			if toggle_block_in_multi(result["collider"]):
				start_potential_drag(result["collider"],
						result.get("position", Vector3.INF), event.position)
		return

	if not result:
		# Клик по пустому месту — это «отмена фокуса»: снимаем ввод с
		# текстовых полей, убираем ручки/обводку и сбрасываем мультивыбор.
		_release_text_focus()
		if tool_active:
			if builder.connector_ref.has_method("clear_selection"):
				builder.connector_ref.clear_selection()
			if builder.has_method("_hide_light_gizmo"):
				builder._hide_light_gizmo()
			_refresh_properties()
		else:
			begin_marquee(event.position)
		return

	var collider = result["collider"]

	if tool_active:
		if collider is StaticBody3D and not node_has_block_id(collider):
			_release_text_focus()
			if builder.connector_ref.has_method("clear_selection"):
				builder.connector_ref.clear_selection()
			if builder.has_method("_hide_light_gizmo"):
				builder._hide_light_gizmo()
			_refresh_properties()
			return
		var already_selected := _is_already_selected(collider)
		if toggle_select_block(collider):
			# С АКТИВНЫМ РЕСАЙЗОМ клик по ТЕЛУ уже выбранного блока не
			# начинает перенос. Иначе промах мимо ручки (особенно у клина,
			# где ручки раньше висели в воздухе) выглядел как «тяну
			# ресайз, а блок просто двигается».
			if not (resize_tool_active() and already_selected):
				start_potential_drag(collider,
						result.get("position", Vector3.INF), event.position)
		return

	if collider is Node and node_has_block_id(collider):
		# A locked block cannot be selected with normal tools.
		var maybe_block = find_block_in_parent_chain(collider)
		if maybe_block != null and bool(maybe_block.get_meta("locked", false)):
			return
		if toggle_select_block(collider):
			start_potential_drag(collider,
					result.get("position", Vector3.INF), event.position)
	else:
		begin_marquee(event.position)

func handle_viewport_release(event: InputEvent) -> void:
	if team_view_only:
		return
	if _marquee_active:
		finish_marquee()
	if _drag_block != null:
		end_drag()

# Возвращает id, которые надо выделить для клика по block_id.
#
# В режиме Whole Model клик по любой части модели должен выделять ВСЮ
# модель. Раньше клик во вьюпорте шёл напрямую в Connector.select_block()
# и выбирал один кусочек, хотя галка «Whole Model» включена. Группировка
# учитывалась только при перетаскивании стрелками.
func _selection_ids_for(bid: String) -> Array:
	var ids: Array = [bid]
	if builder == null or not bool(builder.select_whole_model):
		return ids
	var gm = _get_game_main()
	if gm == null:
		return ids
	if not gm.has_method("get_root_entity_id") or not gm.has_method("get_entity_member_ids"):
		return ids
	var root := str(gm.get_root_entity_id(bid))
	if root == "":
		return ids
	var members: Array = gm.get_entity_member_ids(root)
	if not members.is_empty():
		ids = members
	return ids

func toggle_select_block(collider: Node) -> bool:
	var block = find_block_in_parent_chain(collider)
	if block == null or not block.has_meta("id"):
		return false
	if bool(block.get_meta("locked", false)):
		return false
	var bid: String = str(block.get_meta("id"))
	var conn = _ensure_connector()
	if conn:
		var ids := _selection_ids_for(bid)
		if ids.size() > 1 and conn.has_method("select_block_ids"):
			conn.select_block_ids(ids, false)  # без фокуса Explorer на блоке
			# При Whole Model выделена вся модель: selected_id должен
			# указывать на саму модель (сущность), а не на первый блок.
			if builder != null and bool(builder.select_whole_model):
				var gm = _get_game_main()
				if gm and gm.has_method("get_root_entity_id"):
					var root := str(gm.get_root_entity_id(bid))
					if root != "":
						conn.set_selected_id(root)
						if builder.my_explorer != null \
								and builder.my_explorer.has_method("focus_object"):
							builder.my_explorer.focus_object(root, false)
		elif conn.has_method("select_block"):
			# Обычный клик сворачивает прежний мультивыбор до одного блока.
			conn.select_block(bid, false)
	if builder != null and builder.has_method("_refresh_properties_for_selection"):
		builder._refresh_properties_for_selection()
	return true

# Активен ли сейчас инструмент ресайза (ручки размера).
func resize_tool_active() -> bool:
	var conn = _ensure_connector()
	if conn == null or not conn.has_method("get_resize_tool"):
		return false
	var rt = conn.get_resize_tool()
	return rt != null and bool(rt.resize_active)

# Был ли блок выбран ДО текущего клика. Проверяем до toggle_select_block,
# иначе клик всегда «выбирает» блок и отличить промах мимо ручки нельзя.
func _is_already_selected(collider: Node) -> bool:
	var block = find_block_in_parent_chain(collider)
	if block == null or not block.has_meta("id"):
		return false
	var conn = _ensure_connector()
	if conn == null:
		return false
	var bid := str(block.get_meta("id"))
	if conn.has_method("get_selected_id") and str(conn.get_selected_id()) == bid:
		return true
	if conn.has_method("get_multi_selection"):
		var ids: Array = conn.get_multi_selection()
		for it in ids:
			if str(it) == bid:
				return true
	return false

# Клик во вьюпорте в режиме Pick. Возвращает true, если он использован —
# тогда вызывающий код не выделяет блок и не начинает drag.
func try_pick_block(collider: Node) -> bool:
	if builder == null or not builder.has_method("_handle_pick_target"):
		return false
	var block = find_block_in_parent_chain(collider)
	if block == null or not block.has_meta("id"):
		return false
	return bool(builder._handle_pick_target(str(block.get_meta("id"))))

func toggle_block_in_multi(collider: Node) -> bool:
	var block = find_block_in_parent_chain(collider)
	if block == null or not block.has_meta("id"):
		return false
	if bool(block.get_meta("locked", false)):
		return false
	var bid: String = str(block.get_meta("id"))
	var conn = _ensure_connector()
	if conn == null:
		return false
	var ids := _selection_ids_for(bid)
	var current: Array = []
	if conn.has_method("get_multi_selection"):
		current = (conn.get_multi_selection() as Array).duplicate()
	# Обычный клик оставляет выбранным один блок, но НЕ заполняет
	# multi_selected_ids (select_block специально чистит список). Без этого
	# Ctrl+клик по второму блоку начинал мультивыбор с пустого списка и
	# терял первый — «мультивыбор не работает». Первый элемент текущего
	# одиночного выбора добавляем в базу.
	if current.is_empty() and conn.has_method("get_selected_id"):
		var primary := str(conn.get_selected_id())
		if not primary.is_empty():
			current = [primary]
	var all_present := not ids.is_empty()
	for id in ids:
		if not current.has(id):
			all_present = false
			break
	var next: Array = current.duplicate()
	if all_present:
		next = next.filter(func(id): return not ids.has(id))
	else:
		for id in ids:
			if not next.has(id):
				next.append(id)
	if next.is_empty():
		if conn.has_method("clear_selection"):
			conn.clear_selection()
	elif conn.has_method("set_multi_selection"):
		conn.set_multi_selection(next)
	if builder != null and builder.has_method("_refresh_properties_for_selection"):
		builder._refresh_properties_for_selection()
	return true

# ==================== MARQUEE (РАМКА ВЫДЕЛЕНИЯ) ====================

# Скрыть рамку без применения выделения. Нужно, когда начинается новый
# клик/драг, а рамка осталась висеть из-за потерянного mouse-up.
func cancel_marquee() -> void:
	_marquee_active = false
	if _marquee_control != null and is_instance_valid(_marquee_control):
		_marquee_control.visible = false

func _panel_local_from_window(window_pos: Vector2) -> Vector2:
	if builder == null or builder.layout == null or builder.layout.viewport_panel_ref == null:
		return window_pos
	return window_pos - builder.layout.viewport_panel_ref.get_global_rect().position

func begin_marquee(window_pos: Vector2) -> void:
	if team_view_only:
		return
	if builder == null or builder.layout == null:
		return
	# Новый drag-select не должен наследовать незавершённый перенос блока.
	if _drag_block != null:
		end_drag()
	_marquee_active = true
	_marquee_vp_start = viewport_mouse_pos(window_pos)
	_marquee_vp_cur = _marquee_vp_start
	if _marquee_control == null or not is_instance_valid(_marquee_control):
		_marquee_control = MarqueeRect.new()
		builder.layout.viewport_panel_ref.add_child(_marquee_control)
	_marquee_control.visible = true
	var pl := _panel_local_from_window(window_pos)
	_marquee_control.set_rect(pl, pl)

func update_marquee(event: InputEventMouseMotion) -> void:
	if not _marquee_active:
		return
	if builder == null or builder.layout == null:
		return
	# Рамку создаём и здесь, а не только в begin_marquee: до этого выделение
	# ломалось на первом же драге, начатом внутри блока/панели (контроля
	# ещё нет) — и работало «ровно один раз» после неудачной попытки.
	if _marquee_control == null or not is_instance_valid(_marquee_control):
		_marquee_control = MarqueeRect.new()
		builder.layout.viewport_panel_ref.add_child(_marquee_control)
	_marquee_control.visible = true
	_marquee_vp_cur = viewport_mouse_pos(event.position)
	_marquee_control.set_rect(_panel_local_from_window(window_from_viewport(_marquee_vp_start)), _panel_local_from_window(window_from_viewport(_marquee_vp_cur)))

# Идёт ли drag-select прямо сейчас. Нужен EditorUIBuilder: его собственный
# флаг _marquee_active никогда не выставлялся, поэтому update_marquee не
# вызывался и рамка «работала один раз» (только точка нажатия).
func is_marquee_active() -> bool:
	return _marquee_active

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
		# Это был обычный клик по пустоте, а не рамка: снимаем выделение.
		# Раньше здесь стоял просто return, поэтому старый блок оставался
		# выбранным и «дефокус» не работал.
		var empty_conn = _ensure_connector()
		if empty_conn and empty_conn.has_method("clear_selection"):
			empty_conn.clear_selection()
		if builder.has_method("_hide_light_gizmo"):
			builder._hide_light_gizmo()
		_refresh_properties()
		return
	var conn = _ensure_connector()
	var blocks_list = conn.get_blocks() if conn and conn.has_method("get_blocks") else []
	var selected_ids: Array = []
	var seen := {}
	for b in blocks_list:
		if b is Node3D and b.has_meta("id"):
			if bool(b.get_meta("locked", false)):
				continue
			var p3: Vector3 = (b as Node3D).global_position
			if builder.camera_ref.is_position_behind(p3):
				continue
			var p2: Vector2 = builder.camera_ref.unproject_position(p3)
			if r.has_point(p2):
				# В режиме Whole Model рамка тоже выделяет модель целиком,
				# а не отдельные кусочки, попавшие внутрь прямоугольника.
				for id in _selection_ids_for(str(b.get_meta("id"))):
					if not seen.has(id):
						seen[id] = true
						selected_ids.append(id)
	if conn and conn.has_method("set_multi_selection"):
		conn.set_multi_selection(selected_ids)
	if builder.has_method("_refresh_properties_for_selection"):
		builder._refresh_properties_for_selection()

# ==================== DRAG & DROP ====================

func start_potential_drag(collider: Node, hit_pos: Vector3 = Vector3.INF,
		window_pos: Vector2 = Vector2.INF) -> void:
	if team_view_only:
		return
	cancel_marquee()
	var block = find_block_in_parent_chain(collider)
	if block == null or not block.has_meta("id") or builder == null:
		return
	if bool(block.get_meta("locked", false)):
		return
	_drag_block = block
	var press_window := window_pos
	if press_window == Vector2.INF:
		press_window = builder.get_global_mouse_position()
	_drag_press_viewport = viewport_mouse_pos(press_window)
	_drag_anchor_initial = block.position
	_drag_plane_origin = block.position
	_drag_grab_offset = Vector3.ZERO
	if hit_pos != Vector3.INF:
		# Сохраняем, за какую точку блока взялись: блок не должен прыгать
		# центром под курсор. По Y смещение не нужно — высоту задаёт
		# поверхность под курсором.
		_drag_grab_offset = block.global_position - hit_pos
		_drag_grab_offset.y = 0.0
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
		# ТОЧКА ОТМЕНЫ: снимок мира ДО первого смещения. Раньше прямой драг
		# во вьюпорте не записывался вовсе, и Ctrl+Z отменял предыдущее
		# действие — «возвращалось что-то другое».
		if drag_conn and drag_conn.has_method("_push_undo"):
			_drag_undo_open = bool(drag_conn._push_undo("move"))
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
	var target := Vector3.ZERO
	if res:
		var hit: Vector3 = res["position"]
		var collider = res.get("collider") if res.has("collider") else null
		var top_y := 0.0
		if collider is Node:
			var target_block = find_block_in_parent_chain(collider)
			if target_block != null and is_instance_valid(target_block):
				top_y = target_block.position.y + target_block.get_aabb().size.y * target_block.scale.y * 0.5
		var half_h = _drag_block.get_aabb().size.y * _drag_block.scale.y * 0.5
		target = Vector3(
				hit.x + _drag_grab_offset.x,
				top_y + half_h,
				hit.z + _drag_grab_offset.z)
	else:
		# Под курсором нет поверхности (небо, край мира, пустота) — ведём
		# блок по плоскости, параллельной экрану. Раньше драг в такой
		# ситуации просто замирал.
		var cam_forward: Vector3 = -builder.camera_ref.global_transform.basis.z
		var plane := Plane(cam_forward, _drag_plane_origin)
		var plane_hit = plane.intersects_ray(origin, dir)
		if plane_hit == null:
			return
		target = plane_hit + _drag_grab_offset
	var step := 0.0
	if builder.grid_snap_enabled:
		step = Units.to_meters(builder._parse_snap_value(builder._get_snap_text()))
		if step > 0.0:
			target.x = snapped(target.x, step)
			target.z = snapped(target.z, step)
	# ПРИВЯЗКА КРАЯМИ К СОСЕДЯМ.
	#
	# Раньше прямой перенос мышью во вьюпорте привязывался ТОЛЬКО к сетке.
	# Если размер блока не кратен шагу, после привязки центра грани
	# оказывались на произвольном расстоянии от соседа — «на ровном месте
	# не получается поставить впритык».
	#
	# Теперь после сетки края дополнительно подтягиваются к граням
	# ближайших блоков. Точность — половина шага сетки: даже если сетка
	# поставила блок чуть в стороне, стык всё равно защёлкнется ровно.
	if SnapModes.edge_enabled and _drag_block != null:
		var half: Vector3 = SnapModes.world_half(_drag_block)
		var others: Array = []
		var gm_s: Node = _get_game_main()
		var all_blocks: Array = []
		if gm_s != null and gm_s.has_method("get_blocks"):
			all_blocks = gm_s.get_blocks()
		for ob in all_blocks:
			if not (ob is Node3D) or not is_instance_valid(ob):
				continue
			if _drag_group_positions.has(ob):
				continue
			others.append({
				"block": ob,
				"position": (ob as Node3D).position,
				"half": SnapModes.world_half(ob as Node3D),
				"rotation": (ob as Node3D).rotation,
				"shape": str((ob as Node3D).get_meta("type", "Cube")),
			})
		var tol: float = maxf(SnapModes.tolerance, step * 0.5 + 0.001)
		target.x = SnapModes.snap_edge(target, half, 0, others, tol)
		target.z = SnapModes.snap_edge(target, half, 2, others, tol)
	var delta = target - _drag_anchor_initial
	for b in _drag_group_positions:
		if is_instance_valid(b):
			b.position = _drag_group_positions[b] + delta

func end_drag() -> void:
	if _drag_active and _drag_block != null and not _drag_group_positions.is_empty():
		sync_dragged_positions()
	# КОНЕЦ ШАГА ИСТОРИИ: фиксируем «после». Позиции уже сохранены выше,
	# поэтому снимок содержит конечное положение блоков.
	if _drag_undo_open:
		_drag_undo_open = false
		var conn = _ensure_connector()
		if conn and conn.has_method("_commit_undo"):
			conn._commit_undo()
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
	if team_view_only:
		return
	if builder == null:
		return
	var hit = viewport_ray_hit(event.position)
	_viewport_menu_block_id = ""
	if hit and hit.has("collider"):
		var col = hit["collider"]
		if col is Node and node_has_block_id(col):
			var tb = find_block_in_parent_chain(col)
			if tb and tb.has_meta("id") and not bool(tb.get_meta("locked", false)):
				_viewport_menu_block_id = str(tb.get_meta("id"))

	if _viewport_menu == null:
		_viewport_menu = PopupMenu.new()
		_viewport_menu.name = "ViewportContextMenu"
		builder.add_child(_viewport_menu)
		if builder.has_method("_style_popup_menu"):
			builder._style_popup_menu(_viewport_menu)
		_viewport_menu.id_pressed.connect(on_viewport_menu_pressed)
		UIScaleUtil.apply(_viewport_menu, SettingsScript.get_ui_content_scale())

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
	add_sub.add_icon_item(builder._load_icon("clickdetector"), "TouchDetector", builder.VCTX_TOUCH)
	add_sub.add_icon_item(builder._load_icon("decal"), "Decal", builder.VCTX_DECAL)
	add_sub.add_icon_item(builder._load_icon("physicsmove"), "PhysicsMove", builder.VCTX_PHYSICSMOVE)
	add_sub.add_icon_item(builder._load_icon("weld"), "Weld", builder.VCTX_WELD)
	add_sub.id_pressed.connect(on_viewport_menu_pressed)
	if not _viewport_menu.has_node("ViewportAddSub"):
		_viewport_menu.add_child(add_sub)
	_viewport_menu.add_submenu_item("Add", "ViewportAddSub", 999)

	# Меню создаётся лениво — после стартового автоскейла. Применяем размер
	# к нему и вложенному подменю перед показом.
	UIScaleUtil.apply(_viewport_menu, SettingsScript.get_ui_content_scale())
	UIScaleUtil.apply(add_sub, SettingsScript.get_ui_content_scale())
	_viewport_menu.position = Vector2i(int(event.position.x), int(event.position.y))
	_viewport_menu.popup()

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
				var dup_root := ""
				var dup_gm = builder._get_game_main() if builder.has_method("_get_game_main") else null
				var dup_conn = builder._ensure_connector() if builder.has_method("_ensure_connector") else null
				if dup_gm != null and dup_conn != null \
						and dup_conn.has_method("is_whole_model_selection") \
						and bool(dup_conn.is_whole_model_selection(b_id)) \
						and dup_gm.has_method("get_root_entity_id"):
					dup_root = str(dup_gm.get_root_entity_id(b_id))
				if dup_root != "":
					builder._on_entity_duplicate(dup_root)
				else:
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
		builder.VCTX_TOUCH:
			if b_id != "":
				builder._on_component_add("TouchDetector", b_id)
		builder.VCTX_DECAL:
			if b_id != "":
				builder._on_component_add("Decal", b_id)
		builder.VCTX_PHYSICSMOVE:
			if b_id != "":
				builder._on_component_add("PhysicsMove", b_id)
		builder.VCTX_WELD:
			if b_id != "":
				builder._on_component_add("Weld", b_id)
		_:
			if id >= builder.VCTX_ADD_BASE and id < builder.VCTX_ADD_BASE + builder.ADD_SHAPES.size():
				builder._add_block(builder.ADD_SHAPES[id - builder.VCTX_ADD_BASE])
