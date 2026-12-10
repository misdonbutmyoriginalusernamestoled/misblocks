extends Node

const Units = preload("res://Units.gd")
# Материалы: пересчёт масштаба текстуры при изменении размера блока
const Materials = preload("res://Materials.gd")
# Дополнительные привязки (Snap Settings): края, длины, наклоны
const SnapModes = preload("res://SnapModes.gd")

# МИНИМАЛЬНЫЙ РАЗМЕР БЛОКА В МЕТРАХ.
#
# Раньше в двух местах стоял предел 0.1 м (10 см): до снапа и после него.
# Из-за этого блок нельзя было сделать меньше 10 сантиметров — ни мышью,
# ни ручкой. Для мелких деталей (глаз, кнопка, рамка) это было жёстким
# ограничением без причины.
#
# 1 мм — достаточно, чтобы блок не схлопнулся в невидимую точку, но
# позволяет делать действительно мелкие элементы.
const MIN_SIZE_METERS := 0.001

# Явные типы: без них свойства camera возвращают Variant, и любой := падает.
var parent: Node
var camera: Camera3D
var blocks: Array
var resize_active = false

var resize_handles = []
var dragging_handle = null
var drag_start_pos = Vector3.ZERO
var drag_axis = Vector3.ZERO
# Та же ось ручки, но в ЛОКАЛЬНОЙ системе блока. По ней меняется scale,
# когда блок повёрнут (у клина RotY=90° мировая X — это локальная Z).
var drag_local_axis = Vector3.ZERO
var drag_block = null
var drag_block_initial_scale = Vector3.ZERO
var drag_block_initial_pos = Vector3.ZERO
var is_dragging = false
# Открыт ли шаг истории именно этого ресайза (ровно один commit на драг).
var _undo_step_open := false
# ---- ЗАЩИТА ОТ СЛУЧАЙНОГО ДРАГА ----
# Раньше ресайз начинался СРАЗУ при клике по ручке: малейшее движение мыши
# меняло размер блока. Теперь между кликом и изменением размера есть порог
# движения (см. DRAG_THRESHOLD_PX и _process).
const DRAG_THRESHOLD_PX := 6.0
var drag_armed := false
var drag_press_mouse := Vector2.ZERO

# ---- РЕСАЙЗ МОДЕЛИ ЦЕЛИКОМ ----
# Когда ручки стоят по центру модели, тянем ВСЮ модель: меняем масштаб и
# положение всех её блоков так, чтобы общий центр оставался на месте.
#   anchored_block — блок-якорь (для базиса), обычно первый
#   anchored_center / anchored_half — центр и полуразмер модели на старте
var anchored_block = null
var anchored_center := Vector3.ZERO
var anchored_half := Vector3.ONE
var entity_id := ""
var entity_members: Array = []
var entity_from_scale: Dictionary = {}
var entity_from_pos: Dictionary = {}
# Полуразмер и центр модели НА СТАРТЕ драга: от них считаем коэффициент,
# чтобы модель росла плавно и ровно на столько, на сколько ушла мышь.
var entity_initial_half := Vector3.ONE
var entity_initial_center := Vector3.ZERO

var drag_plane = Plane()

const LAYER_HANDLES = 8
# Базовый радиус сферы ручки при масштабе 1.0. Экранный размер задаётся
# в _update_handles_scale: радиус = расстояние × размер пикселя × HANDLE_PIXELS.
const HANDLE_BASE_RADIUS := 0.11
# Желаемый радиус ручки на экране в пикселях. Постоянный на любой дистанции.
const HANDLE_PIXELS := 7.0
# Отступ ручки от грани/ребра блока (в метрах). Одна константа на создание
# и на обновление ручек, иначе они «прыгают» в момент начала драга.
const HANDLE_OFFSET := 0.06
var grid_snap = 0.5
var grid_snap_enabled = true
var handle_scale_distance = 10.0
var hover_scale_multiplier = 1.3
var hover_animation_speed = 15.0

var hovered_handle = null
var hover_scale_target = 1.0
var hover_scale_current = 1.0
var hover_scale_normal = 1.0
# Индикатор размера рядом с ручкой (метры)
var size_label: Label3D = null

var viewport
var world_3d

func init(parent_node, cam):
	parent = parent_node
	camera = cam
	blocks = parent.get_blocks()
	viewport = parent.get_viewport()
	world_3d = parent.get_world_3d()
	print("✅ ResizeTool initialized")
	set_process(true)
	set_process_input(true)

func set_resize_active(value: bool):
	resize_active = value
	# ДИАГНОСТИКА ЦЕПОЧКИ: без неё «ручки не появляются» невозможно
	# отличить от «инструмент не включился» или «блок не найден».
	print("📐 set_resize_active(", value, "), selected='",
			str(parent.get_selected_id()) if parent and parent.has_method("get_selected_id") else "?",
			"', blocks=",
			parent.get_blocks().size() if parent and parent.has_method("get_blocks") else -1)
	if not resize_active:
		_remove_resize_handles()
	else:
		var selected_id := ""
		if parent and parent.has_method("get_selected_id"):
			selected_id = str(parent.get_selected_id())
		# СРАВНЕНИЕ ЧЕРЕЗ str(): id блока может храниться как StringName или
		# число, и прямое == со строкой молча не срабатывает — ручки не
		# создавались.
		if selected_id != "":
			for block in parent.get_blocks():
				if is_instance_valid(block) and block.has_meta("id"):
					if str(block.get_meta("id")) == selected_id:
						print("📐 creating handles for ", selected_id)
						_create_resize_handles(block)
						return
			print("📐 set_resize_active: selected '", selected_id,
					"' not found among ", parent.get_blocks().size(), " block(s)")

func _create_resize_handles(block):
	_remove_resize_handles()
	if not is_instance_valid(block) or not camera:
		return
	# ПОЛУРАЗМЕР = ФАКТИЧЕСКИЙ ГАБАРИТ (меш × масштаб).
	#
	# block.scale / 2.0 верно только для куба (меш 1x1x1). У SeatBlock меш
	# 0.12 по высоте, и ручка по Y улетала на полметра выше блока.
	_create_resize_handles_at(block.position,
		_mesh_size(block) * block.scale / 2.0,
		block.global_transform.basis.orthonormalized(), block)

# Ручки ресайза В ЦЕНТРЕ МОДЕЛИ (общий AABB всех её блоков).
#
# Раньше для модели вызывалась обычная _create_resize_handles(первый блок),
# поэтому ручки висели на первом блоке, а не по центру. И ресайз модели
# не работал: он тянет ОДИН блок, а не всю модель.
func _create_resize_handles_for_center(center: Vector3, half: Vector3,
		anchor_block = null, single_block: bool = false) -> void:
	_remove_resize_handles()
	if not camera:
		return
	anchored_block = anchor_block
	anchored_center = center
	anchored_half = half
	var basis := Basis.IDENTITY
	if anchor_block != null and is_instance_valid(anchor_block):
		basis = anchor_block.global_transform.basis.orthonormalized()
	# single_block: выбран ОДИН блок (а не модель из многих). Только тогда
	# имеет смысл ставить ручки клина на его реальные грани.
	_create_resize_handles_at(center, half, basis,
			anchor_block if single_block else null)

# Общая часть: расставляет 6 ручек по граням AABB с центром pos и полуразмером half.
# block задан только для ОДИНОЧНОГО блока — тогда у клина ручки встают на его
# реальные грани. Для модели (block = null) используется общий AABB.
func _create_resize_handles_at(pos: Vector3, half: Vector3, basis: Basis,
		block = null) -> void:
	var arrow_material_red = _create_handle_material(Color.RED)
	var arrow_material_green = _create_handle_material(Color.GREEN)
	var arrow_material_blue = _create_handle_material(Color.BLUE)

	var distance = camera.global_position.distance_to(pos)
	# МАСШТАБ РУЧЕК ОТ ДАЛЬНОСТИ.
	#
	# Раньше размер умножался ДВАЖДЫ: scale_factor (0.7..1.3) на узле ручки
	# И size_multiplier (0.5..1.5) на сфере. В сумме при дальнем камере
	# получалось 1.3 * 1.5 = 1.95 от базового — ручки выглядели огромными.
	#
	# Теперь оба диапазона узкие и вокруг единицы: ручка почти не меняет
	# размер, оставаясь удобной на любом удалении.
	var scale_factor: float = clampf(distance / handle_scale_distance, 0.85, 1.15)
	var size_multiplier: float = clampf(distance / 15.0, 0.75, 1.2)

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
		var handle = _create_single_handle(axis, mat, pos, half, scale_factor,
				size_multiplier, basis, block)
		resize_handles.append(handle)

# Найти блок по id среди блоков родителя (для ресайза модели).
func _find_block(bid: String):
	if parent == null or not parent.has_method("get_blocks"):
		return null
	for b in parent.get_blocks():
		if is_instance_valid(b) and b.has_meta("id") and str(b.get_meta("id")) == bid:
			return b
	return null

# Переставить ручки в текущий центр модели (после ресайза/поворота).
# Имя отличается от _update_all_handles_position(block) ниже: та двигает
# ручки вслед за ОДНИМ блоком, эта — за центром всей модели.
func _recenter_handles_for_entity() -> void:
	if anchored_block == null or not is_instance_valid(anchored_block):
		return
	var c := anchored_center
	var h := anchored_half
	if entity_id != "" and not entity_members.is_empty():
		# Центр и полуразмер — по ФАКТИЧЕСКОМУ AABB всех блоков модели,
		# в мировых координатах. Раньше центр считался как среднее позиций:
		# у модели с несимметричными деталями ручки уезжали с габарита.
		var min_p := Vector3.ZERO
		var max_p := Vector3.ZERO
		var started := false
		for bid in entity_members:
			var b = _find_block(str(bid))
			if b == null or not is_instance_valid(b):
				continue
			var s: Vector3 = b.get_aabb().size * b.scale
			var p: Vector3 = b.global_position
			if not started:
				min_p = p - s * 0.5
				max_p = p + s * 0.5
				started = true
			else:
				min_p = min_p.min(p - s * 0.5)
				max_p = max_p.max(p + s * 0.5)
		if started:
			c = (min_p + max_p) * 0.5
			h = (max_p - min_p) * 0.5
	_create_resize_handles_for_center(c, h, anchored_block)

# Фактический AABB модели по её блокам (мировые координаты).
# Возвращает {"center": Vector3, "half": Vector3} либо {}.
func _entity_bounds() -> Dictionary:
	if entity_members.is_empty():
		return {}
	var mn := Vector3.ZERO
	var mx := Vector3.ZERO
	var started := false
	for bid in entity_members:
		var b = _find_block(str(bid))
		if b == null or not is_instance_valid(b):
			continue
		var s: Vector3 = b.get_aabb().size * b.scale
		var p: Vector3 = b.global_position
		if not started:
			mn = p - s * 0.5
			mx = p + s * 0.5
			started = true
		else:
			mn = mn.min(p - s * 0.5)
			mx = mx.max(p + s * 0.5)
	if not started:
		return {}
	return {"center": (mn + mx) * 0.5, "half": (mx - mn) * 0.5}


# Двигает УЖЕ СОЗДАННЫЕ ручки под новый центр/полуразмер, не пересоздавая
# их. Пересоздание сбрасывает состояние драга, поэтому во время
# перетаскивания модели используем именно этот метод.
func _update_handles_at_center(center: Vector3, half: Vector3) -> void:
	if resize_handles.is_empty():
		return
	var basis := Basis.IDENTITY
	if anchored_block != null and is_instance_valid(anchored_block):
		basis = anchored_block.global_transform.basis.orthonormalized()
	var directions = [
		Vector3.RIGHT, Vector3.LEFT,
		Vector3.UP, Vector3.DOWN,
		Vector3.FORWARD, Vector3.BACK
	]
	for i in range(mini(resize_handles.size(), directions.size())):
		var handle = resize_handles[i]
		if handle != null and is_instance_valid(handle):
			var offset = _handle_offset(directions[i], half, basis, null)
			handle.position = center + basis * offset

func _remove_resize_handles():
	for handle in resize_handles:
		if is_instance_valid(handle):
			handle.queue_free()
	resize_handles.clear()
	hovered_handle = null
	hover_scale_current = hover_scale_normal
	hover_scale_target = hover_scale_normal
	is_dragging = false
	dragging_handle = null
	drag_block = null
	drag_local_axis = Vector3.ZERO
	# МЕТКУ РАЗМЕРА УДАЛЯЕМ ПОЛНОСТЬЮ, а не прячем.
	#
	# Раньше здесь вызывался только _hide_size_label(): метка становилась
	# невидимой, но оставалась в сцене. При каждом включении инструмента
	# добавлялась новая, и в мире накапливались десятки старых меток.
	if size_label != null and is_instance_valid(size_label):
		size_label.queue_free()
	size_label = null

func _create_handle_material(color):
	var mat = StandardMaterial3D.new()
	mat.albedo_color = Color(color.r, color.g, color.b, 0.9)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return mat

func _create_xray_handle_material(color):
	var mat = StandardMaterial3D.new()
	mat.albedo_color = Color(color.r * 1.5, color.g * 1.5, color.b * 1.5, 0.3)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.no_depth_test = true
	mat.render_priority = 15
	return mat

# Смещение ручки от центра блока для оси dir (единичный вектор).
#
# Для обычных форм ручка стоит у грани AABB. У клина (Wedge) AABB включает
# ПУСТОЕ пространство: верх и передняя часть коробки пустые, поэтому ручки
# «+Y» и «-Z» висели в воздухе далеко от самого клина — было непонятно, что
# тянуть, и вместо ресайза пользователь хватал сам блок (то есть двигал его).
#
# Для клина ставим ручки на РЕАЛЬНЫЕ видимые грани и рёбра:
#   ±X — центры боковых треугольников;
#   +Y — верхняя задняя кромка;
#   -Y — нижняя грань;
#   +Z — задняя вертикальная стенка;
#   -Z — передняя нижняя кромка (острие клина).
func _handle_offset(dir: Vector3, half: Vector3, basis: Basis, block = null) -> Vector3:
	# ФИКСИРОВАННЫЙ ОТСТУП ОТ ГРАНИ.
	#
	# Раньше он зависел от размера блока (min_half * 0.4). При ресайзе
	# min_half менялся каждый кадр, и ручки «ползли» к грани или от неё —
	# выглядело как постоянное изменение расстояния. Теперь отступ
	# постоянный (6 см), как у куба.
	var off: float = HANDLE_OFFSET
	# Мировая ось ручки переводится в ЛОКАЛЬНУЮ ось блока. Иначе у
	# повёрнутого блока (клин с RotY=90°) ручка «+X» вставала на
	# локальную +X (то есть на мировую -Z), а масштаб менялся по другой
	# оси — ручки и ресайз расходились.
	var local_dir: Vector3 = _principal_axis(basis.inverse() * dir)
	var is_wedge: bool = block != null and is_instance_valid(block) \
			and str(block.get_meta("type", "")) == "Wedge"
	if not is_wedge:
		return (half + Vector3(off, off, off)) * local_dir

	if local_dir.x != 0.0:
		# Центр бокового треугольника: y = -h/3, z = +h/3.
		return Vector3(local_dir.x * (half.x + off), -half.y / 3.0, half.z / 3.0)
	if local_dir.y > 0.0:
		# Верхняя задняя кромка (единственное место, где клин достаёт до +Y).
		return Vector3(0.0, half.y + off, half.z)
	if local_dir.y < 0.0:
		# Центр нижней грани.
		return Vector3(0.0, -half.y - off, 0.0)
	if local_dir.z > 0.0:
		# Центр задней стенки.
		return Vector3(0.0, 0.0, half.z + off)
	# Передняя нижняя кромка.
	return Vector3(0.0, -half.y, -half.z - off)


func _create_single_handle(axis, mat, block_pos, half, scale_factor, size_multiplier = 1.0, basis = Basis(), block = null):
	var handle = StaticBody3D.new()
	handle.input_ray_pickable = true
	handle.collision_layer = LAYER_HANDLES
	handle.collision_mask = 0
	# Масштаб ноды НЕ трогаем: размер ручки пересчитывается каждый кадр
	# по расстоянию до камеры (см. _update_handles_scale), чтобы на экране
	# она всегда была одного размера.
	handle.scale = Vector3.ONE
	
	var dir = Vector3.ZERO
	if axis.x != 0:
		dir = Vector3(sign(axis.x), 0, 0)
	elif axis.y != 0:
		dir = Vector3(0, sign(axis.y), 0)
	elif axis.z != 0:
		dir = Vector3(0, 0, sign(axis.z))
	
	# БАЗОВЫЙ РАЗМЕР РУЧКИ.
	#
	# 0.11 м при масштабе 1.0. Реальный экранный размер задаётся в
	# _update_handles_scale: радиус = расстояние × размер пикселя ×
	# HANDLE_PIXELS. Поэтому вблизи ручка маленькая, а вдали крупная —
	# на экране она всегда одинаковая и по ней всегда можно попасть.
	var sphere_size: float = 0.11
	var sphere = MeshInstance3D.new()
	sphere.mesh = SphereMesh.new()
	sphere.mesh.radius = sphere_size
	sphere.mesh.height = sphere_size * 2
	sphere.mesh.surface_set_material(0, mat)
	sphere.position = dir * 0.0
	handle.add_child(sphere)
	
	var xray_mat = _create_xray_handle_material(mat.albedo_color)
	
	var xray_sphere = MeshInstance3D.new()
	xray_sphere.mesh = sphere.mesh.duplicate()
	xray_sphere.mesh.surface_set_material(0, xray_mat)
	xray_sphere.position = sphere.position
	xray_sphere.scale = Vector3(1.02, 1.02, 1.02)
	xray_sphere.set_meta("is_xray", true)
	handle.add_child(xray_sphere)
	
	var shape = CollisionShape3D.new()
	var col_sphere = SphereShape3D.new()
	col_sphere.radius = sphere_size
	shape.shape = col_sphere
	shape.position = dir * 0.0
	handle.add_child(shape)
	
	# РУЧКА ПРИЖАТА К ГРАНИ.
	#
	# Отступ был 0.25 м от грани — ручки «висели в воздухе» далеко от
	# блока и зрительно раздували габарит. Теперь 0.06 м: сфера сидит
	# прямо на грани (её радиус 0.11, значит примерно половина выступает
	# наружу, половина накрывает грань).
	# Для клина смещение считается по его реальным граням (см. _handle_offset).
	var offset = _handle_offset(dir, half, basis, block)
	# Ручка крепится к ЛОКАЛЬНОЙ грани блока (учитываем его поворот)
	handle.position = block_pos + basis * offset
	parent.add_child(handle)
	
	handle.set_meta("is_handle", true)
	handle.set_meta("handle_axis", dir)
	# Базовый цвет: подсветка задаёт цвет ЯВНО от него, а не домножением —
	# иначе повторные вызовы накапливали затемнение.
	handle.set_meta("base_color", mat.albedo_color)
	# СРАЗУ СТАВИМ ЭКРАННЫЙ РАЗМЕР.
	#
	# Без этого первый кадр ручка жила с базовым радиусом 0.11 м и вблизи
	# выглядела огромной, пока _process не пересчитает её.
	_apply_handle_radius(handle, _screen_handle_radius(handle.global_position))
	
	return handle

func try_grab_handle():
	if not resize_active or not camera:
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
	query.collision_mask = LAYER_HANDLES
	var result = space_state.intersect_ray(query)
	
	if result and result.collider.has_meta("is_handle"):
		var axis = result.collider.get_meta("handle_axis")
		dragging_handle = result.collider
		drag_axis = axis
		
		if hovered_handle != null and is_instance_valid(hovered_handle):
			_set_handle_highlight(hovered_handle, false)
			hovered_handle = null
			hover_scale_target = hover_scale_normal
		
		var selected_id = ""
		if parent and parent.has_method("get_selected_id"):
			selected_id = parent.get_selected_id()
		
		# --- МОДЕЛЬ ЦЕЛИКОМ ---
		# Ресайз всей модели включается ТОЛЬКО когда выбрана сама модель
		# (строка сущности в Explorer или Whole Model во вьюпорте). Если
		# выбран дочерний блок — тянем только его, даже если он входит в
		# Model/Group. Раньше здесь проверялось просто «у блока есть
		# родительская модель», из-за чего ЛЮБОЙ дочерний блок растягивал
		# всю модель.
		var gm = parent.get_game_main() if parent and parent.has_method("get_game_main") else null
		entity_id = ""
		entity_members.clear()
		entity_from_scale.clear()
		entity_from_pos.clear()
		var whole_model := false
		if parent != null and parent.has_method("is_whole_model_selection"):
			whole_model = bool(parent.is_whole_model_selection(selected_id))
		if whole_model and gm and gm.has_method("get_root_entity_id"):
			var root := str(gm.get_root_entity_id(selected_id))
			if root == "" and gm.has_method("_is_entity_id") and bool(gm._is_entity_id(selected_id)):
				root = selected_id
			if root != "" and gm.has_method("get_entity_member_ids"):
				var members: Array = gm.get_entity_member_ids(root)
				if members.size() > 1:
					entity_id = root
					entity_members = members
					for b in parent.get_blocks():
						if is_instance_valid(b) and b.has_meta("id") \
								and members.has(str(b.get_meta("id"))):
							# МИРОВЫЕ координаты: pivot (anchored_center) тоже
							# мировой, смешивать системы нельзя.
							entity_from_scale[str(b.get_meta("id"))] = b.scale
							entity_from_pos[str(b.get_meta("id"))] = b.global_position

		# --- МУЛЬТИВЫБОР БЕЗ МОДЕЛИ ---
		#
		# Если выделено несколько отдельных блоков (Ctrl+клик во вьюпорте
		# или в Explorer), ручки стоят по общему центру группы. Раньше
		# тянулся только ОДИН блок (selected_id), потому что entity_id
		# оставался пустым. Теперь вся группа масштабируется как модель.
		if entity_id == "" and parent != null and parent.has_method("get_multi_selection"):
			var multi: Array = parent.get_multi_selection()
			var members: Array = []
			for mid in multi:
				var s_mid := str(mid)
				if s_mid == "" or s_mid.begins_with("E:"):
					continue
				if not members.has(s_mid):
					members.append(s_mid)
			if members.size() > 1:
				entity_id = "__multi__"
				entity_members = members
				for b in parent.get_blocks():
					if is_instance_valid(b) and b.has_meta("id") \
							and members.has(str(b.get_meta("id"))):
						entity_from_scale[str(b.get_meta("id"))] = b.scale
						entity_from_pos[str(b.get_meta("id"))] = b.global_position
		
		# Блок-представитель для расчёта драга.
		#
		# ВАЖНО: selected_id может быть id САМОЙ МОДЕЛИ (её выбирают в
		# Explorer) — тогда цикла по блокам ниже НЕДОСТАТОЧНО: он не найдёт
		# блок с таким id, drag_block останется null, и ручка не захватится.
		# Поэтому при выборе модели берём ЛЮБОЙ её блок (якорь).
		drag_block = null
		if selected_id != "":
			for block in parent.get_blocks():
				if is_instance_valid(block) and block.has_meta("id") \
						and str(block.get_meta("id")) == selected_id:
					drag_block = block
					break
		if drag_block == null and entity_id != "":
			for block in parent.get_blocks():
				if is_instance_valid(block) and block.has_meta("id") \
						and entity_members.has(str(block.get_meta("id"))):
					drag_block = block
					break
		if drag_block == null:
			return false
		
		drag_block_initial_scale = drag_block.scale
		drag_block_initial_pos = drag_block.position
		entity_initial_half = anchored_half
		entity_initial_center = anchored_center
		
		# Плоскость перетаскивания должна быть ПАРАЛЛЕЛЬНА экрану (как в MoveTool).
		# Если взять плоскость, перпендикулярную оси, то delta по этой оси
		# всегда равна нулю - ресайз никогда не сработает.
		#
		# Точку отсчёта берём в ЦЕНТРЕ МОДЕЛИ (anchored_center), а не в блоке:
		# ручки стоят по центру, и считать дельту от блока значило бы мерить
		# движение от другой точки.
		var ref_pos: Vector3 = anchored_center if entity_id != "" else drag_block.position
		var cam_forward = -camera.global_transform.basis.z
		drag_plane = Plane(cam_forward, ref_pos)
		
		var intersection = drag_plane.intersects_ray(origin, ray_dir)
		drag_start_pos = intersection if intersection != null else ref_pos
		
		# Только «взводим» захват: ресайз начнётся после порога
		# движения мыши (см. _process). Иначе случайный клик по
		# ручке сразу менял размер блока.
		drag_armed = true
		drag_press_mouse = viewport.get_mouse_position()
		is_dragging = false
		return true
	return false

func _process(delta):
	# «Взведённый» захват: ждём порог движения мыши — защита от случайного
	# клика по ручке ресайза.
	if drag_armed and not is_dragging:
		if viewport.get_mouse_position().distance_to(drag_press_mouse) < DRAG_THRESHOLD_PX:
			return
		drag_armed = false
		is_dragging = true
		# ДИАГНОСТИКА КЛИНА: помогает отличить «ресайз не начался» от
		# «ресайз идёт, но визуально похож на перемещение».
		if drag_block != null and str(drag_block.get_meta("type", "")) == "Wedge":
			print("📐 Wedge resize start: axis=", drag_axis,
					" scale=", drag_block.scale, " pos=", drag_block.position)
		# ТОЧКА ОТМЕНЫ: состояние мира ДО ресайза. Записываем при реальном
		# старте движения (порог пройден), чтобы клик по ручке без drag не
		# создавал лишний шаг истории.
		if parent != null and parent.has_method("_push_undo"):
			_undo_step_open = bool(parent._push_undo("resize"))

	if is_dragging and dragging_handle != null and drag_block != null:
		var mouse_pos = viewport.get_mouse_position()
		var origin = camera.project_ray_origin(mouse_pos)
		var ray_dir = camera.project_ray_normal(mouse_pos)
		
		var intersection = drag_plane.intersects_ray(origin, ray_dir)
		
		if intersection != null:
			var world_delta = intersection - drag_start_pos
			# Переводим движение в ЛОКАЛЬНУЮ систему блока - так ресайз
			# корректно работает и для повёрнутых блоков.
			var basis = drag_block.global_transform.basis.orthonormalized()
			# Ось ручки задана в МИРОВЫХ координатах, а scale — локальный.
			# У повёрнутого блока (например, клин с RotY=90°) мировая +X
			# соответствует локальной -Z. Раньше дельта проецировалась на
			# МИРОВУЮ ось, а масштаб менялся по ЛОКАЛЬНОЙ с тем же именем —
			# из-за этого клин ресайзился не в ту сторону и «не подгонялся».
			var local_delta: Vector3 = basis.inverse() * world_delta
			var local_axis: Vector3 = _principal_axis(basis.inverse() * drag_axis)
			drag_local_axis = local_axis
			# signed_delta со знаком: правая ручка (+) движение вправо -
			# увеличение, левая (-) - уменьшение.
			var signed_delta = local_delta.dot(local_axis)

			# ПЕРЕСЧЁТ МЕТРОВ В МАСШТАБ.
			#
			# signed_delta — движение мыши в МИРОВЫХ метрах, а scale — это
			# МНОЖИТЕЛЬ размера меша. У куба меш 1x1x1, поэтому 1.0 масштаба
			# = 1 метр и прибавление метра к масштабу совпадало с реальным
			# ростом блока.
			#
			# У SpawnBlock меш толщиной 0.1, у SeatBlock — 0.12. Для них
			# масштаб 1.0 = 0.1 метра, и прибавление дельты напрямую давало
			# в 10 раз меньший рост: ресайз «еле полз» и шёл не в ту сторону
			# относительно ожиданий.
			#
			# Делим дельту на размер меша по этой оси — тогда рост в метрах
			# совпадает с движением мыши при любой толщине меша.
			var mesh_size := _mesh_size(drag_block)
			var axis_size := 1.0
			if local_axis.x != 0:
				axis_size = mesh_size.x
			elif local_axis.y != 0:
				axis_size = mesh_size.y
			elif local_axis.z != 0:
				axis_size = mesh_size.z
			# Защита от нуля/мусора
			if not is_finite(axis_size) or axis_size <= 0.0001:
				axis_size = 1.0
			# ЯВНЫЙ ТИП: signed_delta приходит из dot() как Variant, и без
			# приведения := не может вывести float — компиляция падала с
			# «Cannot infer the type of scale_delta».
			var delta_m: float = float(signed_delta)
			var scale_delta: float = delta_m / axis_size

			var new_scale = drag_block_initial_scale
			
			# Ctrl = симметричный ресайз от центра: блок растёт/сжимается
			# с ОБЕИХ сторон по выбранной оси (как в Roblox Studio).
			var symmetric = Input.is_key_pressed(KEY_CTRL)
			
			# МИНИМАЛЬНЫЙ РАЗМЕР — 1 ММ, А НЕ 10 СМ.
			#
			# Раньше здесь стояло 0.1 / axis_size, то есть 10 САНТИМЕТРОВ:
			# блок нельзя было сделать меньше 10 см ни мышью, ни ручкой.
			# Для мелких деталей (глаз, кнопка, рамка) это было жёстким
			# ограничением без всякой причины.
			#
			# MIN_SIZE_METERS — константа класса (см. выше), одна на все
			# места в файле: и до снапа, и после него.
			var min_scale := MIN_SIZE_METERS / axis_size
			
			if local_axis.x != 0:
				new_scale.x = max(drag_block_initial_scale.x + scale_delta, min_scale)
			if local_axis.y != 0:
				new_scale.y = max(drag_block_initial_scale.y + scale_delta, min_scale)
			if local_axis.z != 0:
				new_scale.z = max(drag_block_initial_scale.z + scale_delta, min_scale)
			
			if grid_snap_enabled:
				# Снап ДЕЛЬТЫ (кратно шагу от начального размера), а не
				# абсолютного значения. Иначе при большом шаге (например,
				# 5 м) snapped(1.0, 5) = 0 - блок схлопывался в 0.1 и
				# «уезжал», а размер не рос.
				#
				# Клавиши точности, как в 3D-редакторах:
				#   Shift — мелкий шаг (шаг/10), точная подгонка размера;
				#   Ctrl  — крупный шаг (шаг × 4).
				var step: float = grid_snap
				if Input.is_key_pressed(KEY_SHIFT):
					step = maxf(grid_snap * 0.1, 0.01)
				elif Input.is_key_pressed(KEY_CTRL):
					step = grid_snap * 4.0
				# СНАП ПРИМЕНЯЕМ В МЕТРАХ, А НЕ В МАСШТАБЕ.
				#
				# Шаг сетки (0.5 м) должен совпадать с реальным размером
				# блока. Для меша 0.1 (SpawnBlock) дельта в масштабе — это
				# уже метры*10, и snappedf(d, 0.5) обнуляло любое движение:
				# ресайз визуально «не работал».
				#
				# Переводим дельту масштаба в метры, снапим, и обратно.
				# ЯВНЫЕ ТИПЫ: new_scale объявлен без типа (копия Variant-поля),
				# и без приведения := не может вывести float.
				var d_x: float = float(new_scale.x) - float(drag_block_initial_scale.x)
				var d_y: float = float(new_scale.y) - float(drag_block_initial_scale.y)
				var d_z: float = float(new_scale.z) - float(drag_block_initial_scale.z)
				var mx: float = _mesh_size(drag_block).x
				var my: float = _mesh_size(drag_block).y
				var mz: float = _mesh_size(drag_block).z
				if mx <= 0.0001: mx = 1.0
				if my <= 0.0001: my = 1.0
				if mz <= 0.0001: mz = 1.0
				new_scale.x = float(drag_block_initial_scale.x) + snappedf(d_x * mx, step) / mx
				new_scale.y = float(drag_block_initial_scale.y) + snappedf(d_y * my, step) / my
				new_scale.z = float(drag_block_initial_scale.z) + snappedf(d_z * mz, step) / mz
				# Минимум — 1 ММ в пересчёте на масштаб этой оси.
				# Раньше здесь стояло 0.1 (10 см) и после снапа размер
				# снова упирался в этот предел — второй источник того же
				# ограничения «не меньше 10 см».
				new_scale.x = maxf(float(new_scale.x), MIN_SIZE_METERS / mx)
				new_scale.y = maxf(float(new_scale.y), MIN_SIZE_METERS / my)
				new_scale.z = maxf(float(new_scale.z), MIN_SIZE_METERS / mz)
			
			var new_pos = drag_block_initial_pos
			if not symmetric:
				# Несимметричный ресайз: противоположная грань остаётся на
				# месте. Позицию считаем ОТ ЭТОЙ ГРАНИ, чтобы при включённом
				# snap масштаб и позиция были согласованы - иначе блок
				# «уплывает» и «трясётся» при ресайзе на большие значения.
				# transposed() вместо inverse(): базис ортонормальный, для
				# него это одно и то же, но inverse() делит на определитель
				# и на вырожденной матрице даёт NaN — блок улетал.
				var basis_inv = basis.transposed()
				var local_center = basis_inv * drag_block_initial_pos
				# ЯВНЫЕ float: new_scale объявлен без типа, и арифметика с ним
				# даёт Variant — := не может вывести тип.
				var ns_x: float = float(new_scale.x)
				var ns_y: float = float(new_scale.y)
				var ns_z: float = float(new_scale.z)
				# РЕАЛЬНЫЕ РАЗМЕРЫ В МЕТРАХ.
				#
				# Позиция блока считается как «неподвижная грань + половина
				# нового размера». Размер берём в МЕТРАХ (масштаб × размер
				# меша), иначе для тонких форм (SeatBlock 0.12, SpawnBlock 0.1)
				# смещение центра получалось в 8-10 раз больше нужного, и
				# блок визуально «уезжал» и выглядел растянутым.
				var msz: Vector3 = _mesh_size(drag_block)
				var is_x: float = float(drag_block_initial_scale.x) * msz.x
				var is_y: float = float(drag_block_initial_scale.y) * msz.y
				var is_z: float = float(drag_block_initial_scale.z) * msz.z
				var ns_mx: float = ns_x * msz.x
				var ns_my: float = ns_y * msz.y
				var ns_mz: float = ns_z * msz.z
				if local_axis.x != 0:
					var fixed_x = local_center.x - local_axis.x * (is_x * 0.5)
					local_center.x = fixed_x + local_axis.x * (ns_mx * 0.5)
				if local_axis.y != 0:
					var fixed_y = local_center.y - local_axis.y * (is_y * 0.5)
					local_center.y = fixed_y + local_axis.y * (ns_my * 0.5)
				if local_axis.z != 0:
					var fixed_z = local_center.z - local_axis.z * (is_z * 0.5)
					local_center.z = fixed_z + local_axis.z * (ns_mz * 0.5)
				new_pos = basis * local_center
			
			# --- РЕСАЙЗ ВСЕЙ МОДЕЛИ ---
			# Когда ручки стоят по центру модели, тянем модель целиком:
			#   * масштаб КАЖДОГО блока умножается на коэффициент;
			#   * позиции пересчитываются относительно центра, поэтому
			#     модель растёт «от центра», а не разъезжается.
			if entity_id != "" and not entity_members.is_empty():
				# МАСШТАБ МОДЕЛИ: Ctrl = растянуть одну ось, без Ctrl = равномерно.
				#
				# Без Ctrl модель масштабируется ПРОПОРЦИОНАЛЬНО по всем
				# осям (габарит растёт целиком). С Ctrl растягивается только
				# та ось, за ручку которой взялись. В обоих случаях
				# противоположная грань модели остаётся на месте — модель
				# растёт «от неё», как обычный блок.
				#
				# Фактор считаем от реального полуразмера модели, поэтому
				# 1 метр движения мыши = 1 метр роста габарита (с учётом снапа).
				var drag_basis: Basis = drag_block.global_transform.basis.orthonormalized()
				# drag_axis уже МИРОВОЙ (так его задаёт ручка). Раньше его
				# ещё раз поворачивали базисом якоря — у повёрнутой модели
				# ось ресайза уезжала.
				var world_axis: Vector3 = drag_axis.normalized()
				var ref_half: float = absf(world_axis.x) * entity_initial_half.x \
						+ absf(world_axis.y) * entity_initial_half.y \
						+ absf(world_axis.z) * entity_initial_half.z
				if not is_finite(ref_half) or ref_half <= 0.001:
					ref_half = 0.5

				# СНАП ГАБАРИТА МОДЕЛИ.
				# Снапим движение мыши в МЕТРАХ (а не коэффициент), тогда
				# грани модели встают на те же позиции, что и при
				# перемещении/ресайзе одиночного блока.
				# Shift — мелкий шаг для точной подгонки.
				var snap_delta_m: float = float(signed_delta)
				if grid_snap_enabled:
					var snap_step: float = grid_snap
					if Input.is_key_pressed(KEY_SHIFT):
						snap_step = maxf(grid_snap * 0.1, 0.01)
					snap_delta_m = snappedf(snap_delta_m, snap_step)
				var axis_factor: float = (ref_half + snap_delta_m) / ref_half
				axis_factor = clampf(axis_factor, 0.02, 1000.0)

				# Ctrl — растянуть ТОЛЬКО ось ручки, иначе равномерный масштаб.
				var stretch_axis := Input.is_key_pressed(KEY_CTRL)
				var factor_vec := Vector3.ONE * axis_factor
				if stretch_axis:
					factor_vec = Vector3.ONE
					if drag_axis.x != 0:
						factor_vec.x = axis_factor
					elif drag_axis.y != 0:
						factor_vec.y = axis_factor
					else:
						factor_vec.z = axis_factor

				# Противоположная грань модели — неподвижная точка.
				var pivot: Vector3 = entity_initial_center - world_axis * ref_half

				for bid in entity_from_scale.keys():
					var b = _find_block(str(bid))
					if b == null or not is_instance_valid(b):
						continue
					var s0: Vector3 = entity_from_scale[bid]
					var p0: Vector3 = entity_from_pos[bid]
					# Нижний предел — MIN_SIZE_METERS (1 мм), а не 0.1 (10 см):
					# иначе всю модель нельзя было сжать мельче 10 см.
					var ns := Vector3(
						maxf(s0.x * factor_vec.x, MIN_SIZE_METERS),
						maxf(s0.y * factor_vec.y, MIN_SIZE_METERS),
						maxf(s0.z * factor_vec.z, MIN_SIZE_METERS))
					b.scale = ns
					# Текстура масштабируется вместе с блоком: uv1_scale
					# задан при создании материала и сам по себе не меняется.
					_refresh_block_uv(b, ns)
					# AutoScale/Stretch подписей и декалей пересчитываем
					# сразу: иначе они остаются размера до ресайза.
					_refresh_block_components(b)
					# Равномерный масштаб — вокруг неподвижной точки по всем
					# осям. Растяжение оси — двигаем только проекцию на ось.
					var np: Vector3
					if stretch_axis:
						var off := p0 - pivot
						var along := off.dot(world_axis)
						np = pivot + off + world_axis * (along * (axis_factor - 1.0))
					else:
						np = pivot + (p0 - pivot) * axis_factor
					# Не пишем неконечные координаты: иначе один «плохой»
					# блок заражает модель и утаскивает её в NaN.
					if not (is_finite(np.x) and is_finite(np.y) and is_finite(np.z)):
						continue
					b.global_position = np
				# Новый фактический габарит модели и живые ручки на нём.
				var bnd := _entity_bounds()
				if not bnd.is_empty():
					anchored_center = bnd["center"]
					anchored_half = bnd["half"]
				_ensure_size_label()
				_update_size_label(anchored_half * 2.0)
				# ВАЖНО: не _recenter_handles_for_entity() — она пересоздаёт
				# ручки и сбрасывает is_dragging, из-за чего драг обрывался
				# после первого же кадра («увеличивается только на метр»).
				_update_handles_at_center(anchored_center, anchored_half)
				# НЕ return из _process: ниже стоит общая обработка отпускания
				# кнопки мыши. Раньше здесь был `return`, и при ресайзе модели
				# отпускание ЛКМ не обрабатывалось вообще — ручка «залипала» и
				# продолжала тянуться после того, как кнопку отпустили.
				if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
					_end_drag()
				return
			
			# ПРИВЯЗКА ПО ДЛИНЕ (Snap Settings → Same Length).
			#
			# Если рядом есть блок с почти таким же размером по тянущейся
			# оси — фиксируем РОВНО его размер. Потянешь дальше, размер
			# выйдет из допуска и привязка отпустит: ресайз продолжается
			# свободно, без ощущения «залипания».
			if SnapModes.length_enabled and local_axis.length() > 0.01:
				var axis_idx: int = 0
				if local_axis.y != 0.0:
					axis_idx = 1
				elif local_axis.z != 0.0:
					axis_idx = 2
				var others: Array = _snap_neighbors(drag_block)
				var snapped_new: float = SnapModes.snap_length(
					new_scale, axis_idx, others, SnapModes.length_tolerance)
				# Размер изменился привязкой — пересчитываем позицию так,
				# чтобы противоположная грань осталась на месте (центр
				# сдвигается на половину прироста).
				var old_size: float = new_scale[axis_idx]
				var delta_size: float = snapped_new - old_size
				if absf(delta_size) > 0.0001:
					if axis_idx == 0:
						new_scale.x = snapped_new
					elif axis_idx == 1:
						new_scale.y = snapped_new
					else:
						new_scale.z = snapped_new
					var shift: Vector3 = local_axis.normalized() * (delta_size * 0.5)
					new_pos += shift

			drag_block.scale = new_scale
			drag_block.position = new_pos
			# Текстура следует за новым размером (см. _refresh_block_uv)
			_refresh_block_uv(drag_block, new_scale)
			# Подписи/декали: пересчёт AutoScale/Stretch под новый размер.
			_refresh_block_components(drag_block)
			
			# Показываем текущий габарит по растягиваемой оси
			_ensure_size_label()
			_update_size_label(new_scale)
			
			_update_all_handles_position(drag_block)
	
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and is_dragging:
		_end_drag()
		return
	
	_update_handles_scale()
	_update_hover_animation(delta)
	
	if resize_active and not is_dragging and not resize_handles.is_empty():
		_check_handle_hover()

# Завершение драга ресайза: отпускание ЛКМ.
#
# Вынесено в отдельную функцию, потому что ресайз МОДЕЛИ выходит из _process
# своим `return` (см. ветку entity_id выше). Раньше там стоял обычный return,
# и общий код отпускания внизу не выполнялся: is_dragging оставался true,
# ручка продолжала тянуться без нажатой кнопки.
func _end_drag() -> void:
	_save_block_scale()
	is_dragging = false
	dragging_handle = null
	drag_block = null
	drag_local_axis = Vector3.ZERO
	_hide_size_label()
	# КОНЕЦ ШАГА ИСТОРИИ: фиксируем состояние «после».
	#
	# _push_undo("resize") снял «до» при старте драга. Без этого
	# вызова шаг НИКОГДА не закрывался: «после» не записывалось, и
	# Ctrl+Z после ресайза возвращал состояние ещё до него — блок
	# «возвращался» к размеру, который был до последнего ресайза.
	if _undo_step_open and parent != null and parent.has_method("_commit_undo"):
		_undo_step_open = false
		parent._commit_undo()
	# РУЧКИ — НА НОВЫЙ ГАБАРИТ БЛОКА.
	#
	# Без пересоздания ручки оставались по ПРЕЖНЕМУ размеру: блок уже
	# растянут, а сферы висят там, где были — «инструмент не вернулся».
	if parent != null and parent.has_method("_refresh_tool_handles"):
		var sel := ""
		if parent.has_method("get_selected_id"):
			sel = str(parent.get_selected_id())
		parent._refresh_tool_handles(sel)

# Соседи для привязки по длине: все блоки мира, кроме растягиваемого.
#
# Возвращает массив {block, position, half, rotation} — формат, который
# ожидает SnapModes.snap_length.
#
# БЛОКИ БЕРЁМ У РОДИТЕЛЯ В МОМЕНТ ВЫЗОВА: поле `blocks` присваивается один
# раз в init(), когда проект ещё не загружен, и остаётся пустым снимком.
func _snap_neighbors(block) -> Array:
	var out: Array = []
	var all_blocks: Array = []
	if parent != null and parent.has_method("get_blocks"):
		all_blocks = parent.get_blocks()
	else:
		all_blocks = blocks
	for b in all_blocks:
		if not is_instance_valid(b) or b == block:
			continue
		out.append({
			"block": b,
			"position": b.position,
			"half": SnapModes.world_half(b),
			"rotation": b.rotation,
			"shape": str(b.get_meta("type", "Cube")),
		})
	return out


# Обновляет масштаб текстуры блока после изменения размера.
#
# uv1_scale задаётся при создании материала и сам по себе не меняется, а
# block.scale при ресайзе меняется. Без этого вызова текстура растягивалась
# бы вместе с блоком — на большой грани узор «размазывался».
func _refresh_block_uv(block, new_scale: Vector3) -> void:
	if block == null or not is_instance_valid(block):
		return
	var mat: Material = block.get_surface_override_material(0)
	if mat == null:
		mat = block.get_active_material(0)
	if mat == null:
		return
	Materials.refresh_uv_scale(mat, new_scale)

func _update_all_handles_position(block):
	if resize_handles.is_empty() or not is_instance_valid(block):
		return
	
	# ФАКТИЧЕСКИЙ ГАБАРИТ, а не block.scale / 2.0: у форм с неединичным мешем
	# (и у клина) это разные вещи. И тот же отступ, что при создании ручек,
	# иначе ручки «прыгают» в первый кадр драга.
	var half = _mesh_size(block) * block.scale / 2.0
	var directions = [
		Vector3.RIGHT, Vector3.LEFT,
		Vector3.UP, Vector3.DOWN,
		Vector3.FORWARD, Vector3.BACK
	]
	var basis = block.global_transform.basis.orthonormalized()
	
	for i in range(6):
		if i < resize_handles.size() and is_instance_valid(resize_handles[i]):
			var offset = _handle_offset(directions[i], half, basis, block)
			resize_handles[i].position = block.position + basis * offset

func _update_handles_scale():
	if resize_handles.is_empty() or camera == null:
		return
	# ВО ВРЕМЯ ДРАГА РАЗМЕР РУЧЕК ЗАМОРОЖЕН.
	#
	# Иначе при растягивании блока ручки уезжают от камеры, и их размер
	# пересчитывался каждый кадр — они «пульсировали» прямо под курсором.
	# Фиксируем экранный размер на момент захвата.
	if is_dragging or drag_armed:
		return
	for handle in resize_handles:
		if not is_instance_valid(handle):
			continue
		_apply_handle_radius(handle,
				_screen_handle_radius(handle.global_position))

# Радиус ручки в МИРОВЫХ метрах, дающий постоянные HANDLE_PIXELS на экране.
func _screen_handle_radius(world_pos: Vector3) -> float:
	if camera == null:
		return HANDLE_BASE_RADIUS
	var vp_h: float = 900.0
	if viewport != null and viewport.has_method("get_visible_rect"):
		vp_h = maxf(viewport.get_visible_rect().size.y, 1.0)
	var tan_half: float = tan(deg_to_rad(camera.fov) * 0.5)
	# Метров на пиксель на расстоянии 1 м.
	var per_px_at_unit: float = 2.0 * tan_half / vp_h
	var d: float = camera.global_position.distance_to(world_pos)
	return clampf(d * per_px_at_unit * HANDLE_PIXELS, 0.008, 25.0)

# Ставит видимую сферу и хитбокс ручки на нужный мировой радиус.
func _apply_handle_radius(handle, target_r: float) -> void:
	if not is_instance_valid(handle):
		return
	var f: float = target_r / HANDLE_BASE_RADIUS
	for child in handle.get_children():
		if child is MeshInstance3D:
			if child.has_meta("is_xray"):
				child.scale = Vector3.ONE * f * 1.02
			else:
				child.scale = Vector3.ONE * f
		elif child is CollisionShape3D:
			# ХИТБОКС = ВИДИМАЯ СФЕРА, поэтому тоже обновляем.
			var sh = child.shape
			if sh is SphereShape3D:
				sh.radius = target_r

# Анимация размера при наведении УБРАНА: ручки не «раздуваются» под
# курсором. Функция оставлена пустой — её вызывает _process.
func _update_hover_animation(_dt):
	hover_scale_current = hover_scale_normal
	hover_scale_target = hover_scale_normal

func _check_handle_hover():
	if camera == null:
		return
	
	var mouse_pos = viewport.get_mouse_position()
	var origin = camera.project_ray_origin(mouse_pos)
	var end = origin + camera.project_ray_normal(mouse_pos) * 100000.0
	
	var space_state = world_3d.direct_space_state
	var query = PhysicsRayQueryParameters3D.create(origin, end)
	query.collide_with_bodies = true
	query.collision_mask = LAYER_HANDLES
	var result = space_state.intersect_ray(query)
	
	if result and result.collider.has_meta("is_handle"):
		var new_hovered = result.collider
		if new_hovered != hovered_handle:
			if hovered_handle != null and is_instance_valid(hovered_handle):
				_set_handle_highlight(hovered_handle, false)
			hovered_handle = new_hovered
			hover_scale_target = hover_scale_multiplier
			_set_handle_highlight(hovered_handle, true)
	else:
		if hovered_handle != null and is_instance_valid(hovered_handle):
			_set_handle_highlight(hovered_handle, false)
			hovered_handle = null
			hover_scale_target = hover_scale_normal

# ПОДСВЕТКА РУЧКИ ПОД КУРСОРОМ — ТОЛЬКО ЯРЧЕ.
#
# Никакого свечения и изменения размера: под курсором ручка просто
# становится светлее. Цвет задаётся ЯВНО из базового, иначе повторные
# вызовы накапливали бы затемнение.
func _set_handle_highlight(handle, highlighted):
	if not is_instance_valid(handle):
		return
	var base: Color = handle.get_meta("base_color", Color.WHITE)
	for child in handle.get_children():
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

# ==================== ИНДИКАТОР РАЗМЕРА ====================
# Показывает текущие габариты блока рядом с ручкой — как в 3D-редакторах.

func _ensure_size_label() -> void:
	if size_label != null and is_instance_valid(size_label):
		return
	size_label = Label3D.new()
	size_label.no_depth_test = true
	size_label.fixed_size = true
	size_label.pixel_size = 0.0012
	size_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	size_label.render_priority = 30
	size_label.modulate = Color(1.0, 1.0, 0.35)
	size_label.outline_size = 12
	size_label.outline_modulate = Color(0, 0, 0, 0.9)
	size_label.text = "1.0"
	parent.add_child(size_label)

func _update_size_label(size: Vector3) -> void:
	if size_label == null or not is_instance_valid(size_label):
		return
	size_label.visible = true
	# Показываем габарит по той оси, которую тянем
	var v := 1.0
	var axis: Vector3 = drag_local_axis if drag_local_axis != Vector3.ZERO else drag_axis
	if axis.x != 0:
		v = size.x
	elif axis.y != 0:
		v = size.y
	else:
		v = size.z
	# В ЕДИНИЦАХ ИЗ SETTINGS (см, м, мм, футы).
	#
	# ПОКАЗЫВАЕМ РЕАЛЬНЫЙ РАЗМЕР В МЕТРАХ, а не масштаб: для тонких форм
	# (SpawnBlock 0.1, SeatBlock 0.12) масштаб 1.0 означает 0.1 метра, и
	# подпись «1.0» вводила в заблуждение.
	var real := v
	if is_instance_valid(drag_block):
		var ms := _mesh_size(drag_block)
		if axis.x != 0:
			real = v * ms.x
		elif axis.y != 0:
			real = v * ms.y
		else:
			real = v * ms.z
	size_label.text = Units.format(real)
	# Тернарник даёт Variant — разворачиваем в if, иначе := не выводит тип.
	var base: Vector3 = Vector3.ZERO
	if is_instance_valid(drag_block):
		base = drag_block.position
	size_label.global_position = base + Vector3(0, 1.2, 0)

func _hide_size_label() -> void:
	if size_label != null and is_instance_valid(size_label):
		size_label.visible = false


# РАЗМЕР МЕША блока в его собственных единицах (без учёта block.scale).
#
# Нужен, чтобы переводить движение мыши в метрах в изменение масштаба:
# у куба меш 1x1x1 (1.0 масштаба = 1 метр), у SpawnBlock толщина 0.1
# (1.0 масштаба = 0.1 метра). Без этого пересчёта тонкие формы
# ресайзились в 10 раз медленнее куба.
func _principal_axis(v: Vector3) -> Vector3:
	# Ближайшая главная ось: у повёрнутого на 90° блока локальная ось
	# почти точно совпадает с одной из X/Y/Z, но из-за float-погрешности
	# компоненты не равны нулю. Округляем до чистого направления.
	var ax := absf(v.x)
	var ay := absf(v.y)
	var az := absf(v.z)
	if ax >= ay and ax >= az:
		return Vector3(signf(v.x) if ax > 0.0001 else 1.0, 0.0, 0.0)
	if ay >= az:
		return Vector3(0.0, signf(v.y) if ay > 0.0001 else 1.0, 0.0)
	return Vector3(0.0, 0.0, signf(v.z) if az > 0.0001 else 1.0)

func _mesh_size(block) -> Vector3:
	if block == null or not is_instance_valid(block):
		return Vector3.ONE
	var mi := block as MeshInstance3D
	if mi == null or mi.mesh == null:
		return Vector3.ONE
	var s: Vector3 = mi.mesh.get_aabb().size
	# Защита от пустого/битого меша
	if not is_finite(s.x) or s.x <= 0.0001:
		s.x = 1.0
	if not is_finite(s.y) or s.y <= 0.0001:
		s.y = 1.0
	if not is_finite(s.z) or s.z <= 0.0001:
		s.z = 1.0
	return s


# Пересчитать привязанные к блоку компоненты (TextLabel/Decal) после
# изменения масштаба. Connector знает про GameMain, поэтому основная
# логика там, а здесь — безопасный вызов.
func _refresh_block_components(block) -> void:
	if block == null or not is_instance_valid(block):
		return
	if parent != null and parent.has_method("refresh_components_for_block"):
		parent.refresh_components_for_block(block)

func _save_block_scale():
	# Для модели сохраняем ВСЕ её блоки: масштаб и позиции меняются у всех,
	# а не только у блока-якоря. Раньше в metadata попадал один блок, и
	# после перезагрузки проекта модель возвращалась нерастянутой.
	if entity_id != "" and not entity_members.is_empty():
		for bid in entity_members:
			var b = _find_block(str(bid))
			if b != null and is_instance_valid(b):
				if parent and parent.has_method("save_block_to_json"):
					parent.save_block_to_json(b)
		return
	if drag_block != null and is_instance_valid(drag_block):
		print("📏 ResizeTool save: scale=", drag_block.scale, " pos=", drag_block.position)
		if parent and parent.has_method("save_block_to_json"):
			parent.save_block_to_json(drag_block)

func _input(event):
	if not resize_active or not camera:
		return
	
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			try_grab_handle()
		else:
			# Завершение настоящего драга делает _process: там же сохранение
			# масштаба и пересоздание ручек по НОВОМУ габариту. Если гасить
			# is_dragging здесь, _process уже не увидит отпускание и ручки
			# останутся на старом месте.
			drag_armed = false
