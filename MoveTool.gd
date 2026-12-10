extends Node

const Units = preload("res://Units.gd")
# Дополнительные привязки (Snap Settings): края, длины, наклоны
const SnapModes = preload("res://SnapModes.gd")

# Явные типы: без них свойства camera возвращают Variant, и любой := падает.
var parent: Node
var camera: Camera3D
var blocks: Array
var move_active = false

var move_arrows = []
var dragging_arrow = null
var drag_start_pos = Vector3.ZERO
var drag_axis = Vector3.ZERO
var drag_block = null
var drag_block_initial_pos = Vector3.ZERO
# Несколько блоков одновременно (движение всей Model/Group)
var drag_blocks: Array = []
var drag_initial_positions: Array = []
var is_dragging = false
# Открыт ли шаг истории именно ЭТОГО драга. Нужен, чтобы отпускание мыши
# закрывало только свой шаг и ровно один раз: два пути завершения
# (_process и _input) не должны трогать историю повторно.
var _undo_step_open := false
# ---- ЗАЩИТА ОТ СЛУЧАЙНОГО ДРАГА ----
# При клике по стрелке драг раньше начинался СРАЗУ: стрелка «захватывалась»
# и блок следовал за малейшим сдвигом мыши. Любой щелчок с дрожью руки
# сдвигал блок. Теперь между кликом и началом движения есть порог:
#   * блок запоминается (drag_armed = true), но НЕ двигается;
#   * движение начинается только когда мышь ушла дальше DRAG_THRESHOLD_PX.
# До этого момента блок стоит на месте, и случайный клик ничего не меняет.
const DRAG_THRESHOLD_PX := 6.0
var drag_armed := false              # стрелка захвачена, но драг ещё не начат
var drag_press_mouse := Vector2.ZERO  # позиция мыши в момент захвата
var _drag_armed_block = null          # блок, который будет двигаться
var _drag_armed_axis := Vector3.ZERO
var _drag_armed_blocks: Array = []
var _drag_armed_positions: Array = []
# Ручка по центру модели: якорь-блок, смещение центра и половина габаритов
var arrows_anchor_block = null
var arrows_center_offset := Vector3.ZERO
var arrows_half := Vector3.ONE

const LAYER_ARROWS = 2
# Шаг снапа в МЕТРАХ и его вкл/выкл. Типы ЯВНЫЕ: эти поля читаются в
# горячем пути драга, а неявный Variant заставлял движок приводить типы
# на каждом кадре и мешал выводу типов в выражениях вида delta + grid_snap.
var grid_snap: float = 0.5
var grid_snap_enabled: bool = true
var arrow_scale_distance = 10.0
var hover_scale_multiplier = 1.3
var hover_animation_speed = 15.0

var hovered_arrow = null
var hover_scale_target = 1.0
var hover_scale_current = 1.0
var hover_scale_normal = 1.0
# Индикатор перемещения рядом со стрелками (метры)
var distance_label: Label3D = null

var viewport
var world_3d

func init(parent_node, cam):
	parent = parent_node
	camera = cam
	blocks = parent.get_blocks()
	viewport = parent.get_viewport()
	world_3d = parent.get_world_3d()

func set_move_active(value: bool):
	move_active = value
	if not move_active:
		_remove_move_arrows()
	else:
		var selected_id = ""
		if parent and parent.has_method("get_selected_id"):
			selected_id = parent.get_selected_id()
		
		if selected_id != "":
			for block in parent.get_blocks():
				if is_instance_valid(block) and block.has_meta("id"):
					if block.get_meta("id") == selected_id:
						create_move_arrows(block)
						return

func create_move_arrows(block):
	_remove_move_arrows()
	if not is_instance_valid(block) or not camera:
		return
	arrows_anchor_block = block
	arrows_center_offset = Vector3.ZERO
	arrows_half = block.scale / 2.0
	_build_arrows(block.position, arrows_half)

# Ручки по центру модели (общий AABB всех членов): стрелки следуют за
# якорем-блоком со смещением до центра — при движении модели не разъезжаются.
func create_move_arrows_for_center(center: Vector3, half: Vector3, anchor_block = null):
	_remove_move_arrows()
	if not camera:
		return
	arrows_anchor_block = anchor_block
	arrows_center_offset = Vector3.ZERO
	arrows_half = half
	if anchor_block != null and is_instance_valid(anchor_block):
		arrows_center_offset = center - anchor_block.position
	_build_arrows(center, half)

func _build_arrows(block_pos: Vector3, half: Vector3):
	if not camera:
		return
	var arrow_material_red = _create_arrow_material(Color.RED)
	var arrow_material_green = _create_arrow_material(Color.GREEN)
	var arrow_material_blue = _create_arrow_material(Color.BLUE)
	
	var distance = camera.global_position.distance_to(block_pos)
	var scale_factor = clamp(distance / arrow_scale_distance, 0.8, 3.0)
	
	var directions = [
		Vector3.RIGHT, Vector3.LEFT,
		Vector3.UP, Vector3.DOWN,
		Vector3.FORWARD, Vector3.BACK
	]
	var materials = [
		arrow_material_red, arrow_material_red,
		arrow_material_green, arrow_material_green,
		arrow_material_blue, arrow_material_blue
	]
	
	for i in range(6):
		var axis = directions[i]
		var mat = materials[i]
		move_arrows.append(_create_single_arrow(axis, mat, block_pos, half, scale_factor))

func _remove_move_arrows():
	for arrow in move_arrows:
		if is_instance_valid(arrow):
			arrow.queue_free()
	move_arrows.clear()
	# МЕТКУ РАССТОЯНИЯ УДАЛЯЕМ ПОЛНОСТЬЮ, а не прячем.
	#
	# Раньше вызывался только _hide_dist_label(): метка оставалась в сцене,
	# и при каждом включении инструмента добавлялась новая — в мире
	# накапливались десятки невидимых меток.
	if distance_label != null and is_instance_valid(distance_label):
		distance_label.queue_free()
	distance_label = null
	hovered_arrow = null
	hover_scale_current = hover_scale_normal
	hover_scale_target = hover_scale_normal
	is_dragging = false
	dragging_arrow = null
	drag_block = null

func _create_arrow_material(color):
	var mat = StandardMaterial3D.new()
	mat.albedo_color = Color(color.r, color.g, color.b, 0.85)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return mat

func _create_xray_arrow_material(color):
	var mat = StandardMaterial3D.new()
	mat.albedo_color = Color(color.r * 1.5, color.g * 1.5, color.b * 1.5, 0.3)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = true
	mat.render_priority = 15
	return mat

func _create_single_arrow(axis, mat, block_pos, half, scale_factor):
	var arrow = StaticBody3D.new()
	arrow.input_ray_pickable = true
	arrow.collision_layer = LAYER_ARROWS
	arrow.scale = Vector3(scale_factor, scale_factor, scale_factor)
	
	var dir = Vector3.ZERO
	var abs_dir = Vector3.ZERO
	if axis.x != 0:
		dir = Vector3(sign(axis.x), 0, 0)
		abs_dir = Vector3(abs(axis.x), 0, 0)
	elif axis.y != 0:
		dir = Vector3(0, sign(axis.y), 0)
		abs_dir = Vector3(0, abs(axis.y), 0)
	elif axis.z != 0:
		dir = Vector3(0, 0, sign(axis.z))
		abs_dir = Vector3(0, 0, abs(axis.z))
	
	var stem = MeshInstance3D.new()
	stem.mesh = BoxMesh.new()
	if abs_dir.x > 0:
		stem.mesh.size = Vector3(1.2, 0.15, 0.15)
		stem.position = dir * 0.6
	elif abs_dir.y > 0:
		stem.mesh.size = Vector3(0.15, 1.2, 0.15)
		stem.position = dir * 0.6
	elif abs_dir.z > 0:
		stem.mesh.size = Vector3(0.15, 0.15, 1.2)
		stem.position = dir * 0.6
	stem.mesh.surface_set_material(0, mat)
	arrow.add_child(stem)
	
	var head_size = 0.4
	var head = MeshInstance3D.new()
	# ГОЛОВКА СТРЕЛКИ — КОНУС, а не куб.
	# Раньше здесь стоял BoxMesh: на конце стержня получался квадратный
	# кубик, который при некоторых ракурсах читался как буква или цифра
	# («B», «S»), а не как остриё стрелки.
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0            # вершина — остриё
	cone.bottom_radius = head_size * 0.55
	cone.height = head_size * 1.5
	cone.radial_segments = 12
	cone.rings = 1
	cone.material = mat
	head.mesh = cone
	# Цилиндр/конус по умолчанию стоит вдоль +Y (остриё вверх) — разворачиваем
	# по нужной оси.
	#
	# ВАЖНО: для оси Y поворот НУЖЕН ТОЛЬКО ДЛЯ ОТРИЦАТЕЛЬНОГО направления.
	# Раньше ветки для Y не было вообще, и нижняя ручка (Y-) показывала конус
	# остриём ВВЕРХ — то есть внутрь стержня, а не наружу.
	if abs_dir.x > 0:
		head.rotation = Vector3(0, 0, -PI / 2.0 * sign(axis.x))
	elif abs_dir.z > 0:
		head.rotation = Vector3(PI / 2.0 * sign(axis.z), 0, 0)
	elif abs_dir.y > 0 and axis.y < 0:
		# Y- : переворачиваем конус, чтобы остриё смотрело вниз
		head.rotation = Vector3(PI, 0, 0)
	head.position = dir * (1.2 + head_size * 0.75)
	arrow.add_child(head)
	
	# X-RAY КОПИЯ
	var xray_mat = _create_xray_arrow_material(mat.albedo_color)
	
	var xray_stem = MeshInstance3D.new()
	xray_stem.mesh = stem.mesh.duplicate()
	xray_stem.mesh.surface_set_material(0, xray_mat)
	xray_stem.position = stem.position
	xray_stem.scale = Vector3(1.02, 1.02, 1.02)
	arrow.add_child(xray_stem)
	
	var xray_head = MeshInstance3D.new()
	xray_head.mesh = head.mesh.duplicate()
	xray_head.mesh.surface_set_material(0, xray_mat)
	xray_head.position = head.position
	# Поворот копии обязателен: конус развёрнут по своей оси, и без переноса
	# rotation копия смотрела бы вверх, а не вдоль стрелки.
	xray_head.rotation = head.rotation
	xray_head.scale = Vector3(1.02, 1.02, 1.02)
	arrow.add_child(xray_head)
	
	var shape = CollisionShape3D.new()
	var col_box = BoxShape3D.new()
	var col_width = 0.3
	if abs_dir.x > 0:
		col_box.size = Vector3(1.6, col_width, col_width)
	elif abs_dir.y > 0:
		col_box.size = Vector3(col_width, 1.6, col_width)
	elif abs_dir.z > 0:
		col_box.size = Vector3(col_width, col_width, 1.6)
	shape.shape = col_box
	shape.position = dir * 0.7
	arrow.add_child(shape)
	
	var offset = (half + Vector3(0.3, 0.3, 0.3)) * dir
	arrow.position = block_pos + offset
	parent.add_child(arrow)
	
	arrow.set_meta("is_arrow", true)
	arrow.set_meta("arrow_axis", dir)
	# Базовый цвет: подсветка задаёт цвет ЯВНО от него, а не домножением —
	# иначе повторные вызовы накапливали затемнение.
	arrow.set_meta("base_color", mat.albedo_color)
	
	return arrow

func try_grab_arrow():
	if not move_active or not camera:
		return false
	if is_dragging:
		return false
	
	var mouse_pos = viewport.get_mouse_position()
	var origin = camera.project_ray_origin(mouse_pos)
	var ray_dir = camera.project_ray_normal(mouse_pos)
	var end = origin + ray_dir * 100000.0
	
	var space_state = world_3d.direct_space_state
	var query = PhysicsRayQueryParameters3D.create(origin, end)
	query.collide_with_bodies = true
	query.collision_mask = LAYER_ARROWS
	var result = space_state.intersect_ray(query)
	
	if result and result.collider.has_meta("is_arrow"):
		var axis = result.collider.get_meta("arrow_axis")
		dragging_arrow = result.collider
		drag_axis = axis
		
		if hovered_arrow != null and is_instance_valid(hovered_arrow):
			_set_arrow_highlight(hovered_arrow, false)
			hovered_arrow = null
			hover_scale_target = hover_scale_normal
		
		var selected_id = ""
		if parent and parent.has_method("get_selected_id"):
			selected_id = parent.get_selected_id()
		
		# Собираем все блоки для перетаскивания: сам выбранный + члены сущности
		# + блоки множественного выбора из Explorer
		drag_blocks.clear()
		drag_initial_positions.clear()
		var member_ids: Array = []
		if parent and parent.has_method("get_game_main"):
			var gm = parent.get_game_main()
			if gm and gm.has_method("get_entity_member_ids"):
				member_ids = gm.get_entity_member_ids(selected_id)
		var multi_ids: Array = []
		if parent and parent.has_method("get_multi_selection"):
			multi_ids = parent.get_multi_selection()
		for block in parent.get_blocks():
			if not is_instance_valid(block) or not block.has_meta("id"):
				continue
			var bid := str(block.get_meta("id"))
			if bid == selected_id or member_ids.has(bid) or multi_ids.has(bid):
				# ВЫБРАННЫЙ БЛОК — СТРОГО ПЕРВЫМ.
				#
				# По drag_blocks[0] считается привязка (снап), и от него же
				# берётся общее смещение модели. Обход parent.get_blocks()
				# идёт в произвольном порядке, поэтому без этой вставки
				# «ведущим» мог оказаться ЛЮБОЙ член модели — и снап
				# привязывался бы к чужой позиции.
				if bid == selected_id and not drag_blocks.is_empty() and \
						str(drag_blocks[0].get_meta("id")) != selected_id:
					drag_blocks.push_front(block)
					drag_initial_positions.push_front(block.position)
				else:
					drag_blocks.append(block)
					drag_initial_positions.append(block.position)
		
		if drag_blocks.is_empty():
			return false
		drag_block = drag_blocks[0]
		drag_block_initial_pos = drag_initial_positions[0]
		
		var cam_forward = -camera.global_transform.basis.z
		var drag_plane = Plane(cam_forward, drag_block.position)
		var intersection = drag_plane.intersects_ray(origin, end)
		drag_start_pos = intersection if intersection != null else drag_block.position
		
		# ВМЕСТО немедленного старта драга — только «взводим» захват.
		# Сам драг начнётся в _process, когда мышь уйдёт за порог.
		# Так случайный клик по стрелке не сдвигает блок.
		drag_armed = true
		drag_press_mouse = viewport.get_mouse_position()
		_drag_armed_block = drag_block
		_drag_armed_axis = drag_axis
		_drag_armed_blocks = drag_blocks.duplicate()
		_drag_armed_positions = drag_initial_positions.duplicate()
		is_dragging = false
		return true
	return false

# Соседи для привязки краёв и наклонов: все блоки мира, КРОМЕ тех, что
# сейчас тащим сами.
#
# Возвращает массив словарей {block, position, half, rotation} — ровно то,
# что ожидают SnapModes.snap_edge / snap_vertical / snap_slope_rotation.
# Снап работает по ТЕКУЩИМ позициям: блоки, перетаскиваемые вместе, не
# должны «прилипать» друг к другу.
func _snap_neighbors(moving: Node) -> Array:
	var out: Array = []
	# БЛОКИ БЕРЁМ У РОДИТЕЛЯ В МОМЕНТ ВЫЗОВА, а не из поля `blocks`.
	#
	# `blocks` присваивается один раз в init() из parent.get_blocks(). На
	# момент init() проект ещё не загружен, массив пуст, и GameMain позже
	# ЗАМЕНЯЕТ свой массив на новый — поле остаётся указывать на старый
	# пустой. Из-за этого привязка видела neighbors=0 и не работала.
	var all_blocks: Array = []
	if parent != null and parent.has_method("get_blocks"):
		all_blocks = parent.get_blocks()
	else:
		all_blocks = blocks
	for b in all_blocks:
		if not is_instance_valid(b) or b == moving:
			continue
		# Пропускаем остальные двигаемые блоки группы
		if drag_blocks.has(b):
			continue
		var half: Vector3 = SnapModes.world_half(b)
		out.append({
			"block": b,
			"position": b.position,
			"half": half,
			"rotation": b.rotation,
			# Тип формы нужен SnapModes: у клина/тора AABB включает пустое
			# пространство и «верх» коробки не является реальной опорой.
			"shape": str(b.get_meta("type", "Cube")),
		})
	return out


# Ищет НАКЛОННЫЙ блок прямо под указанной точкой (в её XZ).
#
# Нужен для привязки по наклонам: когда блок опускают на скат (клин), он
# должен повторить его угол. Проверяем соседей, чей центр по XZ попадает в
# габарит двигаемого блока, и возвращаем ПЕРВЫЙ с ненулевым наклоном.
# Пустой словарь — наклона рядом нет.
func _find_slope_under(target_pos: Vector3) -> Dictionary:
	var best: Dictionary = {}
	var best_dist := INF
	# Блоки — у родителя в момент вызова (см. _snap_neighbors: поле `blocks`
	# может остаться пустым снимком от init()).
	var all_blocks: Array = []
	if parent != null and parent.has_method("get_blocks"):
		all_blocks = parent.get_blocks()
	else:
		all_blocks = blocks
	for b in all_blocks:
		if not is_instance_valid(b) or drag_blocks.has(b):
			continue
		# Наклон есть только по X или Z
		var rx: float = absf(wrapf(b.rotation.x, -PI, PI))
		var rz: float = absf(wrapf(b.rotation.z, -PI, PI))
		if rx < deg_to_rad(1.0) and rz < deg_to_rad(1.0):
			continue
		# Сосед должен быть рядом по горизонтали и НИЖЕ двигаемого блока
		var dx: float = absf(b.position.x - target_pos.x)
		var dz: float = absf(b.position.z - target_pos.z)
		var reach: float = maxf(b.scale.x, b.scale.z) * 0.5 + \
				SnapModes.tolerance
		if dx > reach or dz > reach:
			continue
		if b.position.y > target_pos.y + 0.01:
			continue
		var d: float = dx + dz
		if d < best_dist:
			best_dist = d
			best = {
				"block": b,
				"position": b.position,
				"half": b.scale * 0.5,
				"rotation": b.rotation,
			}
	return best


func _process(delta):
	# «Взведённый» захват: ждём, пока мышь уйдёт за порог.
	# До этого блок НЕ двигается — защита от случайного клика по стрелке.
	if drag_armed and not is_dragging:
		var now_pos = viewport.get_mouse_position()
		if now_pos.distance_to(drag_press_mouse) < DRAG_THRESHOLD_PX:
			_update_all_arrows_position(drag_block)
			return
		# Порог пройден — начинаем настоящий драг
		drag_armed = false
		is_dragging = true
		drag_block = _drag_armed_block
		drag_axis = _drag_armed_axis
		drag_blocks = _drag_armed_blocks
		drag_initial_positions = _drag_armed_positions
		# ТОЧКА ОТМЕНЫ: состояние мира ДО перемещения.
		#
		# Записываем именно ЗДЕСЬ (порог пройден, блок ещё не сдвинут), а
		# не при «взведении»: случайный клик по стрелке без движения не
		# создаёт лишний шаг истории.
		if parent != null and parent.has_method("_push_undo"):
			_undo_step_open = bool(parent._push_undo("move"))

	if is_dragging and dragging_arrow != null and drag_block != null:
		var mouse_pos = viewport.get_mouse_position()
		var origin = camera.project_ray_origin(mouse_pos)
		var ray_dir = camera.project_ray_normal(mouse_pos)
		var end = origin + ray_dir * 100000.0
		
		var cam_forward = -camera.global_transform.basis.z
		var drag_plane = Plane(cam_forward, drag_start_pos)
		var intersection = drag_plane.intersects_ray(origin, end)
		
		if intersection != null:
			# ЯВНЫЕ ТИПЫ: intersection из intersects_ray() — Variant, и всё,
			# что от него зависит, тоже Variant. Без приведения `var x :=`
			# не выводит тип, и компиляция падает.
			var current_point: Vector3 = intersection
			var world_delta: Vector3 = current_point - drag_start_pos
			var projected_delta: Vector3 = world_delta.dot(drag_axis) * drag_axis
			
			# ПРИВЯЗКА СЧИТАЕТСЯ ДЛЯ ОДНОГО БЛОКА, А ПРИМЕНЯЕТСЯ КО ВСЕМ.
			#
			# Раньше снап выполнялся В ЦИКЛЕ ПО КАЖДОМУ БЛОКУ: каждый член
			# модели подтягивался к СВОЕЙ ближайшей точке сетки. Блоки стояли
			# в разных позициях, и у каждого получался свой сдвиг — модель
			# буквально рассыпалась при перетаскивании.
			#
			# Теперь снап считается ДЛЯ ВЕДУЩЕГО блока (того, за стрелку
			# которого тянут), а полученное смещение применяется к остальным
			# БЕЗ изменений. Все блоки двигаются как единое твёрдое тело.
			var step := 0.0
			if grid_snap_enabled:
				step = grid_snap
				if Input.is_key_pressed(KEY_SHIFT):
					step = maxf(grid_snap * 0.1, 0.05)
				elif Input.is_key_pressed(KEY_CTRL):
					step = grid_snap * 4.0

			# 1) Целевая позиция ведущего блока — с привязкой
			var lead_start: Vector3 = drag_initial_positions[0]
			var lead_target: Vector3 = lead_start + projected_delta
			if step > 0.0:
				if drag_axis.x != 0.0:
					lead_target.x = snappedf(lead_target.x, step)
				elif drag_axis.y != 0.0:
					lead_target.y = snappedf(lead_target.y, step)
				elif drag_axis.z != 0.0:
					lead_target.z = snappedf(lead_target.z, step)
			if SnapModes.edge_enabled:
				var lead_half: Vector3 = SnapModes.world_half(drag_blocks[0])
				var lead_others: Array = _snap_neighbors(drag_blocks[0])
				# Допуск не меньше половины шага сетки: иначе после
				# привязки центра к сетке грань могла оказаться дальше
				# допуска, и блок не вставал впритык к соседу.
				var tol: float = maxf(SnapModes.tolerance, step * 0.5 + 0.001)
				if drag_axis.x != 0.0:
					lead_target.x = SnapModes.snap_edge(
						lead_target, lead_half, 0, lead_others, tol)
				elif drag_axis.y != 0.0:
					lead_target.y = SnapModes.snap_vertical(
						lead_target, lead_half, lead_others, tol)
				elif drag_axis.z != 0.0:
					lead_target.z = SnapModes.snap_edge(
						lead_target, lead_half, 2, lead_others, tol)
				# НЕ ДАЁМ БЛОКУ УТОНУТЬ В СОСЕДЕ.
				#
				# Горизонтальная привязка ставит блок вплотную, но высоту не
				# трогает: если по Y объёмы перекрывались, блок оказывался
				# ВНУТРИ соседа. Здесь поднимаем его на верхнюю грань —
				# блок касается поверхности, а не тонет в ней.
				lead_target.y = SnapModes.avoid_inside(
					lead_target, lead_half, lead_others,
					str(drag_blocks[0].get_meta("type", "Cube")))

			# 2) Общее смещение, РАВНОЕ ДЛЯ ВСЕХ блоков модели
			var applied_delta: Vector3 = lead_target - lead_start

			# 3) Раскладываем позиции ВСЕМ блокам по этому смещению
			for i in drag_blocks.size():
				if not is_instance_valid(drag_blocks[i]):
					continue
				var start_i: Vector3 = drag_initial_positions[i]
				var target_pos: Vector3 = start_i + applied_delta

				# ПРИВЯЗКА ПО НАКЛОНАМ (Snap Settings → Slopes): блок, который
				# опустили на наклонную поверхность, повторяет её угол.
				#
				# ВАЖНО: для модели наклон ВЫКЛЮЧЕН. Иначе каждый блок
				# поворачивался бы под свой найденный склон, и модель
				# перекашивалась бы (а с ней — вся её геометрия).
				if SnapModes.slope_enabled and drag_blocks.size() == 1:
					var slope_entry: Dictionary = _find_slope_under(target_pos)
					if not slope_entry.is_empty():
						var b2 = drag_blocks[i]
						var new_rot: Vector3 = SnapModes.snap_slope_rotation(
							b2.rotation, slope_entry, SnapModes.slope_angle_tolerance)
						if new_rot != b2.rotation:
							b2.rotation = new_rot

				drag_blocks[i].position = target_pos
			
			# Показываем РЕАЛЬНОЕ смещение: после снапа позиция отличается от
			# исходной именно на эту величину, а не на «сырое» движение мыши.
			#
			# Тип задаём ЯВНО: элементы массивов приходят как Variant, и
			# `var shown_delta := ...` не может вывести тип — компиляция
			# падала с «Cannot infer the type of shown_delta».
			var shown_delta: Vector3 = projected_delta
			if not drag_blocks.is_empty() and is_instance_valid(drag_blocks[0]):
				var now_pos: Vector3 = drag_blocks[0].position
				var start_pos: Vector3 = drag_initial_positions[0]
				shown_delta = now_pos - start_pos
			_ensure_dist_label()
			_update_dist_label(shown_delta)
			
			_update_outline_position()
		
		_update_all_arrows_position(drag_block)
	
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and is_dragging:
		_save_block_position()
		is_dragging = false
		dragging_arrow = null
		drag_block = null
		drag_blocks.clear()
		drag_initial_positions.clear()
		_hide_dist_label()
		# КОНЕЦ ШАГА ИСТОРИИ: фиксируем «после».
		# Без этого шаг оставался открытым, и Ctrl+Z возвращал состояние,
		# предшествующее предыдущему действию.
		if _undo_step_open and parent != null and parent.has_method("_commit_undo"):
			_undo_step_open = false
			parent._commit_undo()
		# СТРЕЛКИ — НА НОВОЕ МЕСТО БЛОКА.
		#
		# Без этого стрелки оставались там, где были ДО перетаскивания:
		# блок уехал, а инструмент «висит» на старом месте — выглядит так,
		# будто он не вернулся. Пересоздаём ручки по текущему выделению.
		_refresh_arrows_after_drag()
		return
	
	_update_arrows_scale()
	_update_hover_animation(delta)
	
	if move_active and not is_dragging and not move_arrows.is_empty():
		_check_arrow_hover()

func _update_outline_position():
	# Обводки Selection обновляются сами каждый кадр (_process) и умеют
	# работать со списком блоков (модель целиком) — ничего не пересоздаём.
	pass

func _update_all_arrows_position(block):
	if move_arrows.is_empty():
		return
	
	var base: Vector3
	var half: Vector3
	if arrows_anchor_block != null and is_instance_valid(arrows_anchor_block):
		# Стрелки центра модели: следуют за якорем + смещение до центра
		base = arrows_anchor_block.position + arrows_center_offset
		half = arrows_half
	elif is_instance_valid(block):
		base = block.position
		half = block.scale / 2.0
	else:
		return
	
	var directions = [
		Vector3.RIGHT, Vector3.LEFT,
		Vector3.UP, Vector3.DOWN,
		Vector3.FORWARD, Vector3.BACK
	]
	
	for i in range(6):
		if i < move_arrows.size() and is_instance_valid(move_arrows[i]):
			var axis = directions[i]
			var offset = (half + Vector3(0.3, 0.3, 0.3)) * axis
			move_arrows[i].position = base + offset

func _update_arrows_scale():
	if move_arrows.is_empty() or camera == null:
		return
	var center = Vector3.ZERO
	var count = 0
	for arrow in move_arrows:
		if is_instance_valid(arrow):
			center += arrow.position
			count += 1
	if count == 0:
		return
	center /= count
	
	var distance = camera.global_position.distance_to(center)
	var scale_factor = clampf(distance / arrow_scale_distance, 0.8, 3.0)
	
	# Анимация «раздувания» под курсором убрана: стрелки всегда одного
	# размера. Наведение показывается только цветом.
	for arrow in move_arrows:
		if is_instance_valid(arrow):
			var base_scale = scale_factor * hover_scale_normal
			arrow.scale = Vector3(base_scale, base_scale, base_scale)

# Анимация размера при наведении УБРАНА: стрелки не «раздуваются» под
# курсором. Функция оставлена пустой — её вызывает _process.
func _update_hover_animation(_dt):
	hover_scale_current = hover_scale_normal
	hover_scale_target = hover_scale_normal

func _check_arrow_hover():
	if camera == null:
		return
	
	var mouse_pos = viewport.get_mouse_position()
	var origin = camera.project_ray_origin(mouse_pos)
	var end = origin + camera.project_ray_normal(mouse_pos) * 100000.0
	
	var space_state = world_3d.direct_space_state
	var query = PhysicsRayQueryParameters3D.create(origin, end)
	query.collide_with_bodies = true
	query.collision_mask = LAYER_ARROWS
	var result = space_state.intersect_ray(query)
	
	if result and result.collider.has_meta("is_arrow"):
		var new_hovered = result.collider
		if new_hovered != hovered_arrow:
			if hovered_arrow != null and is_instance_valid(hovered_arrow):
				_set_arrow_highlight(hovered_arrow, false)
			hovered_arrow = new_hovered
			hover_scale_target = hover_scale_multiplier
			_set_arrow_highlight(hovered_arrow, true)
	else:
		if hovered_arrow != null and is_instance_valid(hovered_arrow):
			_set_arrow_highlight(hovered_arrow, false)
			hovered_arrow = null
			hover_scale_target = hover_scale_normal

# ПОДСВЕТКА СТРЕЛКИ ПОД КУРСОРОМ — ТОЛЬКО ЯРЧЕ.
#
# Никакого свечения и изменения размера: под курсором стрелка просто
# становится светлее. Цвет задаётся ЯВНО из базового, иначе повторные
# вызовы накапливали бы затемнение.
func _set_arrow_highlight(arrow, highlighted):
	if not is_instance_valid(arrow):
		return
	var base: Color = arrow.get_meta("base_color", Color.WHITE)
	for child in arrow.get_children():
		if not (child is MeshInstance3D):
			continue
		if child.mesh == null:
			continue
		var mat = child.mesh.surface_get_material(0)
		if mat == null or not (mat is StandardMaterial3D):
			continue
		if highlighted:
			# Светлее к белому, плотность полная
			mat.albedo_color = Color(
				minf(base.r * 0.4 + 0.6, 1.0),
				minf(base.g * 0.4 + 0.6, 1.0),
				minf(base.b * 0.4 + 0.6, 1.0),
				1.0)
		else:
			mat.albedo_color = Color(base.r, base.g, base.b, 0.85)

# ==================== ИНДИКАТОР ПЕРЕМЕЩЕНИЯ ====================
# Показывает смещение в метрах рядом со стрелками — как в 3D-редакторах.

func _ensure_dist_label() -> void:
	if distance_label != null and is_instance_valid(distance_label):
		return
	distance_label = Label3D.new()
	distance_label.no_depth_test = true
	distance_label.fixed_size = true
	distance_label.pixel_size = 0.0012
	distance_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	distance_label.render_priority = 30
	distance_label.modulate = Color(1.0, 1.0, 0.35)
	distance_label.outline_size = 12
	distance_label.outline_modulate = Color(0, 0, 0, 0.9)
	distance_label.text = "0"
	parent.add_child(distance_label)

func _update_dist_label(delta: Vector3) -> void:
	if distance_label == null or not is_instance_valid(distance_label):
		return
	distance_label.visible = true
	# Показываем только смещение ВДОЛЬ выбранной оси, со знаком.
	# Разворачиваем тернарник в if: тернарные операторы дают Variant, и
	# var amount: float = ... на них не собирается.
	var amount: float = delta.length()
	if drag_axis.length() > 0.01:
		amount = delta.dot(drag_axis)
	# В ЕДИНИЦАХ ИЗ SETTINGS (см, м, мм, футы), а не всегда в метрах
	distance_label.text = Units.format_signed(amount)
	var base: Vector3 = Vector3.ZERO
	if is_instance_valid(drag_block):
		base = drag_block.position
	distance_label.global_position = base + Vector3(0, 1.2, 0)

func _hide_dist_label() -> void:
	if distance_label != null and is_instance_valid(distance_label):
		distance_label.visible = false

func _save_block_position():
	if drag_blocks.is_empty():
		if drag_block != null and is_instance_valid(drag_block):
			if parent and parent.has_method("save_block_to_json"):
				parent.save_block_to_json(drag_block)
		return
	for b in drag_blocks:
		if is_instance_valid(b) and parent and parent.has_method("save_block_to_json"):
			parent.save_block_to_json(b)

func _input(event):
	if not move_active or not camera:
		return
	
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			try_grab_arrow()
		else:
			if is_dragging:
				_save_block_position()
				is_dragging = false
				dragging_arrow = null
				drag_block = null
				drag_blocks.clear()
				drag_initial_positions.clear()
				if _undo_step_open and parent != null and parent.has_method("_commit_undo"):
					_undo_step_open = false
					parent._commit_undo()
				_refresh_arrows_after_drag()
			# Снимаем «взведённый» захват: клик был, но драг не начался —
			# значит это был случайный клик, и блок остаётся на месте.
			drag_armed = false


# Возвращает стрелки инструмента на блок ПОСЛЕ перетаскивания.
#
# Раньше в конце драга просто обнулялись drag_block/drag_blocks, и стрелки
# оставались на прежних координатах: блок уже уехал, а инструмент висел в
# воздухе — «инструмент не возвращается». Просим Коннектор расставить
# ручки заново по актуальному выделению.
func _refresh_arrows_after_drag() -> void:
	if parent == null:
		return
	# «Взведённый» захват тоже снимаем, иначе следующий клик считался бы
	# продолжением прежнего драга.
	drag_armed = false
	if not move_arrows.is_empty() and arrows_anchor_block != null \
			and is_instance_valid(arrows_anchor_block):
		_update_all_arrows_position(arrows_anchor_block)
		return
	if parent.has_method("_refresh_tool_handles"):
		var sel := ""
		if parent.has_method("get_selected_id"):
			sel = str(parent.get_selected_id())
		parent._refresh_tool_handles(sel)
