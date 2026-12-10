extends Node

# camera типизирована как Camera3D: без типа её свойства (global_transform,
# project_ray_origin и т.д.) возвращают Variant, и любой := от них падает.
var parent: Node
var camera: Camera3D
var blocks: Array
var rotate_active = false

var rotate_rings = []
var dragging_ring = null
var drag_start_pos = Vector3.ZERO
var drag_axis = Vector3.ZERO
var drag_block = null
var drag_block_initial_rotation = Vector3.ZERO
var drag_block_initial_pos = Vector3.ZERO
# Снимок ОРИЕНТАЦИИ/МАСШТАБА блока на момент захвата. Поворот одиночного
# блока считается от этого снимка в МИРОВЫХ осях, а не сложением углов
# Эйлера: у уже повёрнутого блока сложение .rotation.x/y/z крутит совсем
# не ту ось, которую показывает кольцо.
var drag_block_initial_basis: Basis = Basis.IDENTITY
var drag_block_initial_scale: Vector3 = Vector3.ONE
var drag_block_initial_global_pos: Vector3 = Vector3.ZERO
var is_dragging = false
# Открыт ли шаг истории именно этого поворота (ровно один commit на драг).
var _undo_step_open := false
# ---- ЗАЩИТА ОТ СЛУЧАЙНОГО ДРАГА ----
# Раньше поворот начинался СРАЗУ при клике по кольцу: малейшее движение
# мыши вращало блок. Теперь между кликом и поворотом есть порог движения.
const DRAG_THRESHOLD_PX := 6.0
var drag_armed := false
var drag_press_mouse := Vector2.ZERO
# Последний выведенный в лог угол: печатаем только при изменении, иначе
# диагностика вращения зальёт консоль строкой на каждый кадр.
var _last_logged_angle := 0.0

# ---- ПОВОРОТ МОДЕЛИ ЦЕЛИКОМ ----
# Когда выбран блок внутри Model/Group (и включён режим «вся модель»),
# крутится ВСЯ модель вокруг оси PrimaryPart. Здесь храним её состояние:
#   entity_id      — id модели ("" — крутим одиночный блок)
#   entity_members — id всех блоков модели
#   entity_from_rot / entity_from_pos — их повороты и позиции в начале
#                                      вращения (чтобы не накапливать угол)
#   drag_pivot     — центр вращения (PrimaryPart)
var entity_id := ""
var entity_members: Array = []
var entity_from_rot: Dictionary = {}
var entity_from_pos: Dictionary = {}
# Снимок РАЗМЕРОВ членов модели на момент начала вращения.
# Нужен, чтобы поворот не терял масштаб блоков (иначе ступеньки «растут»).
var _entity_from_scale: Dictionary = {}
var drag_pivot := Vector3.ZERO
# Кольца по центру модели: якорь, центр и полуразмер на момент построения
var anchored_block = null
var anchored_center := Vector3.ZERO
var anchored_half := Vector3.ONE

var drag_plane = Plane()
var initial_click_vector = Vector3.ZERO
var current_rotation_vector = Vector3.ZERO
# Вектор направления в ПРЕДЫДУЩЕМ кадре. Оставлен для совместимости с
# другими вызовами; угол теперь считается от начального вектора захвата.
var prev_rotation_vector = Vector3.ZERO
# Суммарный угол поворота за текущий захват (радианы)
var total_angle := 0.0
# Индикатор угла рядом с курсором
var angle_label: Label3D = null
var accumulated_angle = 0.0
var display_angle = 0.0
# Угол поворота за текущий захват (радианы), БЕЗ привязки. Считается как
# полный угол между начальным вектором и текущим положением курсора —
# поэтому пропущенные кадры не накапливают ошибку. Привязка применяется
# отдельно, к accumulated_angle.
var raw_angle := 0.0

const LAYER_RINGS = 4  # Изменено с 3 на 4
var grid_snap = 15.0
var grid_snap_enabled = true
var ring_scale_distance = 10.0
var hover_scale_multiplier = 1.2
var hover_animation_speed = 15.0

var hovered_ring = null
var hover_scale_target = 1.0
var hover_scale_current = 1.0
var hover_scale_normal = 1.0

var viewport
var world_3d

func init(parent_node, cam):
	parent = parent_node
	camera = cam
	blocks = parent.get_blocks()
	viewport = parent.get_viewport()
	world_3d = parent.get_world_3d()

func set_rotate_active(value: bool):
	rotate_active = value
	if not rotate_active:
		_remove_rotate_rings()
	else:
		var selected_id = ""
		if parent and parent.has_method("get_selected_id"):
			selected_id = parent.get_selected_id()
		
		if selected_id != "":
			for block in parent.get_blocks():
				if is_instance_valid(block) and block.has_meta("id"):
					if block.get_meta("id") == selected_id:
						_create_rotate_rings(block)
						return

func _create_rotate_rings(block):
	_remove_rotate_rings()
	if not is_instance_valid(block) or not camera:
		return
	# Радиус ФИКСИРОВАННЫЙ (0.0 = взять стандартный 1.5 м).
	#
	# Раньше здесь стояло block.scale.length() * 0.5 — то есть радиус зависел
	# от размера блока: у большого блока кольца раздувались в несколько раз.
	# Это и было «кольцо меняется в зависимости от размера блока».
	_create_rotate_rings_at(block.position, 0.0)

# Кольца поворота В ЦЕНТРЕ МОДЕЛИ (общий AABB всех её блоков) с радиусом,
# охватывающим всю модель. Раньше для модели вызывалась обычная версия от
# первого блока: кольца висели на нём, а не по центру.
func _create_rotate_rings_for_center(center: Vector3, half: Vector3,
		anchor_block = null) -> void:
	_remove_rotate_rings()
	if not camera:
		return
	anchored_block = anchor_block
	anchored_center = center
	anchored_half = half
	# Радиус колец.
	#
	# Кольца — это ГАДЖЕТ управления, а не граница модели. Делать их по всему
	# габариту неправильно: у модели 10 м получалось кольцо 11 м, которое
	# занимало весь экран и перехватывало клики.
	#
	# ВОЗВРАТ К ИСХОДНОМУ МАКЕТУ КОЛЕЦ.
	#
	# Изначально кольца были ФИКСИРОВАННОГО радиуса (1.5) — одинаковые для
	# блока и для модели, просто по центру выделения. Все попытки «подгонять»
	# радиус под габариты модели давали гигантские кольца, которые лезли в
	# экран и мешали работать. Возвращаем как было: фиксированный радиус,
	# меняется только положение (всегда центр выделения).
	_create_rotate_rings_at(center, 0.0)

# Общая часть: три кольца (X/Y/Z) с центром в pos и заданным радиусом.
func _create_rotate_rings_at(pos: Vector3, radius: float) -> void:
	# Чистим ПЕРЕД созданием. Все внешние вызовы тоже зовут
	# _remove_rotate_rings(), но повторный вызов безвреден, а забытый —
	# приводил бы к двум наборам колец в сцене.
	_remove_rotate_rings()
	var ring_material_red = _create_ring_material(Color.RED)
	var ring_material_green = _create_ring_material(Color.GREEN)
	var ring_material_blue = _create_ring_material(Color.BLUE)

	var distance: float = camera.global_position.distance_to(pos)
	# АВТОРАЗМЕР БЕЗ ОГРАНИЧЕНИЙ — см. _update_rings_scale.
	var scale_factor: float = maxf(distance / ring_scale_distance, 0.1)

	# ТРИ КОЛЬЦА ОДНОГО РАДИУСА, РУЧКИ РАЗВЕДЕНЫ БЕЗ ПЕРЕСЕЧЕНИЙ.
	#
	# Зелёное — ГОРИЗОНТАЛЬНОЕ, остальные два ВЕРТИКАЛЬНЫЕ. Чтобы ручки
	# колец не попадали в одни и те же точки, каждому задан свой доворот
	# вокруг собственной оси (knob_angle). Доворот не меняет положение
	# самого кольца — оно симметрично, — а только место ручек на ободе.
	#
	# Считаем, куда попадают ручки (локальный угол 0° = локальная ось X,
	# далее применяется поворот кольца):
	#
	#   Зелёное (ось Y, без поворота):
	#       доворот 0°  -> ручки (±r, 0, 0)  — мировая ось X
	#       доворот 90° -> ручки (0, 0, ±r)  — мировая ось Z
	#
	#   Синее (ось X, поворот вокруг Z на 90°):
	#       доворот 0°  -> локально (±r,0,0) -> Rz(90°) -> (0, ∓r, 0) — ось Y
	#       доворот 90° -> локально (0,0,±r) -> Rz(90°) -> (0, 0, ±r) — ось Z
	#
	#   Красное (ось Z, поворот вокруг X на 90°):
	#       доворот 0°  -> локально (±r,0,0) -> Rx(90°) -> (±r, 0, 0) — ось X
	#       доворот 90° -> локально (0,0,±r) -> Rx(90°) -> (0, ∓r, 0) — ось Y
	#
	# На целых четвертях доступны всего ТРИ точки: (±r,0,0), (0,±r,0),
	# (0,0,±r). Три кольца нужно развести по ним БЕЗ совпадений — значит
	# каждая точка занимается ровно один раз:
	#
	#   зелёное — ось X  (доворот 0°)
	#   синее   — ось Z  (доворот 90°)
	#   красное — ось Y  (доворот 90°)
	#
	# Это единственная комбинация без конфликтов. Варианты, где два кольца
	# попадают на одну ось, отброшены: там ручки стоят друг на друге, и
	# красное в паре с синим ещё и попадало в точку пересечения их обручей
	# (вертикальные кольца пересекаются по оси Y).
	var rings_data = [
		{"axis": Vector3(1, 0, 0), "mat": ring_material_blue, "name": "RingX",
			"knob_angle": PI / 2.0},
		{"axis": Vector3(0, 1, 0), "mat": ring_material_green, "name": "RingY",
			"knob_angle": 0.0},
		{"axis": Vector3(0, 0, 1), "mat": ring_material_red, "name": "RingZ",
			"knob_angle": PI / 2.0},
	]

	for ring_data in rings_data:
		var base_r: float = radius if radius > 0.1 else 1.5
		var ring = _create_single_ring(ring_data["axis"], ring_data["mat"],
			pos, scale_factor, ring_data["name"], base_r,
			float(ring_data["knob_angle"]))
		rotate_rings.append(ring)

func _remove_rotate_rings():
	# Удаляем СРАЗУ из дерева, а не только queue_free().
	#
	# queue_free() удаляет узел в КОНЦЕ кадра, поэтому если пересоздание
	# вызвано дважды за кадр, старые кольца ещё живы и в сцене оказываются
	# ДВА набора колец («два торуса»). remove_child() убирает их немедленно.
	for ring in rotate_rings:
		if is_instance_valid(ring):
			if ring.get_parent() != null:
				ring.get_parent().remove_child(ring)
			ring.queue_free()
	# Страховка: подчищаем узлы колец, оставшиеся от прошлых вызовов.
	# Проверяем и имя, и мету is_ring — чтобы не задеть чужие узлы.
	if parent != null and is_instance_valid(parent):
		for child in parent.get_children():
			if child.name.begins_with("Ring") and child.has_meta("is_ring"):
				parent.remove_child(child)
				child.queue_free()
	rotate_rings.clear()
	hovered_ring = null
	hover_scale_current = hover_scale_normal
	hover_scale_target = hover_scale_normal
	is_dragging = false
	dragging_ring = null
	drag_block = null
	_hide_angle_label()

# ==================== ИНДИКАТОР УГЛА ====================
# Показывает текущий угол прямо в 3D рядом с центром вращения — как в
# Blender/Roblox. Видно и величину, и знак, и куда именно довернулось.

func _ensure_angle_label() -> void:
	if angle_label != null and is_instance_valid(angle_label):
		return
	angle_label = Label3D.new()
	# no_depth_test: цифры видны СКВОЗЬ модель, иначе их перекрывает блок
	angle_label.no_depth_test = true
	angle_label.fixed_size = true          # не уменьшается с расстоянием
	angle_label.pixel_size = 0.0012        # читаемый размер
	angle_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	angle_label.render_priority = 30
	angle_label.modulate = Color(1.0, 1.0, 0.35)
	angle_label.outline_size = 12
	angle_label.outline_modulate = Color(0, 0, 0, 0.9)
	angle_label.text = "0°"
	parent.add_child(angle_label)

func _update_angle_label(at: Vector3) -> void:
	if angle_label == null or not is_instance_valid(angle_label):
		return
	angle_label.visible = true
	angle_label.global_position = at
	# УГОЛ В ДИАПАЗОНЕ -180..+180, БЕЗ СКАЧКА ЗНАКА НА ГРАНИЦЕ.
	#
	# total_angle копится без ограничения, поэтому приводим его к одному
	# полуобороту — 180° максимум по модулю.
	#
	# Обычный wrapf(deg, -180, 180) на самой границе даёт скачок: +180 и
	# -180 это ОДНА точка окружности, и цифры меняли знак, «идя обратно».
	#
	# Поэтому считаем так:
	#   * берём остаток по 360 -> [0, 360);
	#   * если он больше 180, вычитаем 360 -> получаем (-180, 180].
	# Значение ровно 180 остаётся ПОЛОЖИТЕЛЬНЫМ и не перескакивает:
	# +180 -> +180, а дальше уже -179.
	#
	# Проверка: 0 -> 0, 90 -> 90, 180 -> 180, 181 -> -179, 270 -> -90,
	#           359 -> -1, -15 -> -15, 540 -> 180 (полный оборот + 180).
	var deg: float = fposmod(rad_to_deg(total_angle), 360.0)
	if deg > 180.0:
		deg -= 360.0
	angle_label.text = "%+.1f°" % deg

func _hide_angle_label() -> void:
	if angle_label != null and is_instance_valid(angle_label):
		angle_label.visible = false

func _create_ring_material(color):
	var mat = StandardMaterial3D.new()
	mat.albedo_color = Color(color.r, color.g, color.b, 0.7)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	# ALWAYS ON TOP: кольцо видно СКВОЗЬ блоки и модель.
	# no_depth_test отключает проверку глубины, а render_priority поднимает
	# кольцо в очередь отрисовки поверх всей геометрии.
	mat.no_depth_test = true
	mat.render_priority = 20
	return mat

func _create_xray_material(color):
	var mat = StandardMaterial3D.new()
	mat.albedo_color = Color(color.r, color.g, color.b, 0.3)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = true
	mat.render_priority = 15
	return mat

func _create_single_ring(axis, mat, block_pos, scale_factor, ring_name,
		radius_override: float = 0.0, knob_angle: float = 0.0):
	# Явные типы для числовых параметров: без них аргументы приходят как
	# Variant, и любое вычисление с ними тоже становится Variant —
	# тогда оператор := не может вывести тип и компиляция падает.
	var sf: float = float(scale_factor)
	var rad: float = float(radius_override)
	var ka0: float = float(knob_angle)
	var ring = StaticBody3D.new()
	ring.input_ray_pickable = true
	ring.collision_layer = LAYER_RINGS  # = 4
	ring.scale = Vector3(sf, sf, sf)
	ring.name = ring_name
	
	var radius: float = rad if rad > 0.1 else 1.5
	
	# TorusMesh в Godot 4:
	#   outer_radius — радиус ВСЕГО кольца (от центра до внешнего края);
	#   inner_radius — радиус ДЫРКИ внутри кольца.
	# ТОЛЩИНА трубки = outer_radius - inner_radius.
	#
	# Путаница с этим приводила к двум крайностям: при inner = radius - 0.1
	# трубка выходила 0.2 м, а при inner = tube (0.12) дырка схлопывалась и
	# кольцо становилось ЖИРНЫМ.
	#
	# Задаём трубку явно и выводим дырку из неё: inner = outer - tube.
	# Трубка тонкая и в разумных пределах.
	var tube: float = clampf(radius * 0.06, 0.06, 0.14)
	var torus_mesh = TorusMesh.new()
	torus_mesh.outer_radius = radius
	torus_mesh.inner_radius = radius - tube      # дырка = радиус минус трубка
	torus_mesh.rings = 64
	torus_mesh.ring_segments = 12
	
	var mesh_instance = MeshInstance3D.new()
	mesh_instance.mesh = torus_mesh
	mesh_instance.mesh.surface_set_material(0, mat)
	ring.add_child(mesh_instance)

	# РУЧКИ-КРУЖОЧКИ по ободу — ТЯНУТЬ НАДО ЗА НИХ.
	#
	# Само кольцо ТОНКОЕ, попасть в него сложно. По ДВА шарика на кольцо,
	# друг напротив друга (0° и 180°) — крупные цели, за которые и тянем.
	# Четыре ручки на кольцо выглядели перегруженно и мешали попадать в
	# блоки внутри.
	#
	# Сферы-коллизии по всему ободу убраны: они перехватывали клики по
	# блокам внутри кольца, и по объекту в центре попасть было нельзя.
	var knob_mesh := SphereMesh.new()
	knob_mesh.radius = tube * 2.6
	knob_mesh.height = tube * 5.2
	var knob_segments := 2
	for ki in range(knob_segments):
		# ka0 — доворот пары кружков ЭТОГО кольца вокруг его оси.
		# Нужен, чтобы ручки трёх колец не оказывались в одних точках.
		var ka := TAU * float(ki) / float(knob_segments) + ka0
		var knob_pos := Vector3(cos(ka) * radius, 0.0, sin(ka) * radius)
		# Видимый шарик
		var knob_mi := MeshInstance3D.new()
		knob_mi.mesh = knob_mesh
		knob_mi.mesh.surface_set_material(0, mat)
		knob_mi.position = knob_pos
		ring.add_child(knob_mi)
		# Коллизия шарика: увеличиваем зону захвата
		var knob_shape := CollisionShape3D.new()
		var knob_sph := SphereShape3D.new()
		knob_sph.radius = maxf(tube * 2.6, 0.12)
		knob_shape.shape = knob_sph
		knob_shape.position = knob_pos
		knob_shape.set_meta("is_knob", true)
		ring.add_child(knob_shape)

	# Ориентация кольца под его ось вращения — КАК В ROBLOX.
	#
	# TorusMesh по умолчанию лежит в XZ (ось вращения — Y). Поэтому:
	#   ось Y -> поворот не нужен: кольцо горизонтальное, кружки 0°/180°
	#            ложатся на мировую ось X (слева и справа);
	#   ось X -> поворот на 90° вокруг Z: кольцо вертикальное (плоскость
	#            YZ), кружки 0°/180° ложатся на мировую ось Y (верх и низ);
	#   ось Z -> поворот на 90° вокруг X: кольцо вертикальное (плоскость
	#            XY), кружки 0°/180° ложатся на мировую ось Y (верх и низ).
	#
	# У красного (ось Z) и синего (ось X) кружки после этих поворотов
	# оказываются В ОДНИХ И ТЕХ ЖЕ точках — сверху и снизу. В Roblox это
	# выглядит точно так же: ручки вертикальных колец совмещены, и это
	# нормально — кольца различаются плоскостью, а не положением ручек.
	# Доворот вокруг собственной оси здесь НЕ нужен: он как раз разводил
	# ручки и ломал привычный вид.
	if axis.x != 0:
		ring.rotation = Vector3(0, 0, PI / 2)
	elif axis.y != 0:
		ring.rotation = Vector3(0, 0, 0)
	elif axis.z != 0:
		ring.rotation = Vector3(PI / 2, 0, 0)
	
	ring.position = block_pos
	parent.add_child(ring)
	
	ring.set_meta("is_ring", true)
	ring.set_meta("ring_axis", axis)
	ring.set_meta("ring_name", ring_name)
	# Базовый цвет запоминаем: подсветка задаёт цвет ЯВНО от него, а не
	# домножением, иначе повторные вызовы накапливали затемнение.
	ring.set_meta("base_color", mat.albedo_color)
	
	return ring

# Точка в мире под курсором: пересечение луча с плоскостью, проходящей через
# центры колец перпендикулярно взгляду камеры. Нужна как «якорь» для выбора
# ближайшего к курсору кольца.
func _mouse_world_point(origin: Vector3, ray_dir: Vector3) -> Vector3:
	var anchor := Vector3.ZERO
	var have := false
	for ring in rotate_rings:
		if is_instance_valid(ring):
			anchor += ring.global_position
			have = true
	if not have:
		return origin + ray_dir * 10.0
	anchor /= float(rotate_rings.size())
	var cam_fwd: Vector3 = -camera.global_transform.basis.z
	var plane := Plane(cam_fwd, anchor)
	# intersects_ray возвращает Variant (Vector3 ИЛИ null), поэтому явно
	# приводим: без этого возврат из функции с типом Vector3 не собирается.
	var hit = plane.intersects_ray(origin, ray_dir)
	if hit == null:
		return anchor
	return hit as Vector3

# Собирает ВСЕ пересечения луча с кольцами.
#
# Godot даёт intersect_ray (одно, ближайшее) — для выбора «того кольца,
# в которое целишься» этого мало: при наложении колец ближайшее к камере
# не совпадает с нужным. Здесь прогоняем луч по каждому кольцу отдельно
# через intersect_ray с исключением остальных — проще и надёжнее, чем
# разбирать список исключений.
func _gather_ring_hits(space_state, origin: Vector3, end: Vector3) -> Array:
	var out: Array = []
	for ring in rotate_rings:
		if not is_instance_valid(ring):
			continue
		var q = PhysicsRayQueryParameters3D.create(origin, end)
		q.collide_with_bodies = true
		q.collision_mask = LAYER_RINGS
		q.hit_from_inside = true
		# Исключаем все остальные кольца — остаётся только это
		var ex: Array = []
		for other in rotate_rings:
			if other != ring and is_instance_valid(other):
				ex.append(other.get_rid())
		q.exclude = ex
		var h = space_state.intersect_ray(q)
		if h:
			out.append(h)
	return out

func try_grab_ring():
	if not rotate_active or not camera:
		return false
	if is_dragging:
		return false
	
	var mouse_pos = viewport.get_mouse_position()
	var origin = camera.project_ray_origin(mouse_pos)
	var ray_dir = camera.project_ray_normal(mouse_pos)
	var end = origin + ray_dir * 100000.0
	
	var space_state = world_3d.direct_space_state
	
	# ВЫБОР КОЛЬЦА ПО БЛИЗОСТИ К КУРСОРУ.
	#
	# Обычный intersect_ray отдаёт ближайшее к КАМЕРЕ кольцо. Когда кольца
	# накладываются друг на друга (смотришь на модель прямо — все три видны
	# «с ребра»), ближайшим оказывается не то, в которое целишься, и попасть
	# в нужную ось почти невозможно.
	#
	# Поэтому собираем попадания по всем кольцам и берём то, чья точка
	# пересечения ближе всего к позиции курсора в мире: пользователь ведёт
	# мышью именно по нему.
	var all_hits: Array = _gather_ring_hits(space_state, origin, end)
	var result = null
	if not all_hits.is_empty():
		if all_hits.size() == 1:
			result = all_hits[0]
		else:
			var mouse_world := _mouse_world_point(origin, ray_dir)
			var best_d := INF
			for h in all_hits:
				var hp: Vector3 = h.get("position", Vector3.ZERO)
				var d: float = hp.distance_to(mouse_world)
				if d < best_d:
					best_d = d
					result = h
	
	if result and result.collider.has_meta("is_ring"):
		var axis = result.collider.get_meta("ring_axis")
		var ring_name = result.collider.get_meta("ring_name")
		dragging_ring = result.collider
		drag_axis = axis
		
		if hovered_ring != null and is_instance_valid(hovered_ring):
			_set_ring_highlight(hovered_ring, false)
			hovered_ring = null
			hover_scale_target = hover_scale_normal
		
		var selected_id = ""
		if parent and parent.has_method("get_selected_id"):
			selected_id = parent.get_selected_id()
		
		# --- МОДЕЛЬ ЦЕЛИКОМ ---
		# Если выбранный блок входит в Model/Group, вращаем ВСЮ модель вокруг
		# оси PrimaryPart. Логика — как в MoveTool: он определяет членство
		# просто через get_entity_member_ids и НЕ проверяет режим выделения.
		#
		# ВАЖНО: раньше здесь стояла проверка parent.get_select_mode(), но
		# такого метода у Connector НЕТ (есть только set_select_mode и
		# переменная select_whole_model). Из-за этого условие всегда было
		# ложным, entity_id оставался пустым, и модель НЕ поворачивалась.
		var gm = parent.get_game_main() if parent and parent.has_method("get_game_main") else null
		entity_id = ""
		entity_members.clear()
		entity_from_rot.clear()
		entity_from_pos.clear()
		_entity_from_scale.clear()
		if gm and gm.has_method("get_root_entity_id"):
			var root := str(gm.get_root_entity_id(selected_id))
			if root != "" and gm.has_method("get_entity_member_ids"):
				var members: Array = gm.get_entity_member_ids(root)
				# Моделью считаем только если в ней БОЛЬШЕ ОДНОГО блока:
				# иначе это обычный блок, и его надо крутить как одиночный.
				if members.size() > 1:
					entity_id = root
					entity_members = members
		
		# Точка вращения: у модели — PrimaryPart/центр, у блока — он сам.
		#
		# ВАЖНО: всё считается в МИРОВЫХ координатах. Раньше сюда попадало
		# block.position (локальная), а pivot из get_primary_origin (мировая) —
		# смешение систем координат заставляло модель «улетать» при повороте.
		var pivot: Vector3 = Vector3.ZERO
		var pivot_block = null
		if entity_id != "" and gm.has_method("get_primary_origin"):
			# СНИМОК состояния делаем ПЕРВЫМ, а точку опоры считаем по нему.
			# Если взять pivot из сцены, а позиции из снимка, они разойдутся
			# на кадр и модель поедет.
			for block in parent.get_blocks():
				if is_instance_valid(block) and block.has_meta("id") \
						and entity_members.has(str(block.get_meta("id"))):
					var mbid := str(block.get_meta("id"))
					entity_from_rot[mbid] = block.global_rotation
					entity_from_pos[mbid] = block.global_position
					# СНИМОК МАСШТАБА — на момент начала вращения.
					#
					# GameMain.rotate_entity восстанавливает размер блока из
					# этого снимка. Если брать текущий scale из сцены, то
					# после первого же кадра (где размер мог сброситься)
					# значение станет неверным и блок «поплывёт».
					_entity_from_scale[mbid] = block.scale
			# Точка опоры — из снимка, а не из сцены.
			# Присваиваем через Vector3(...): методы GameMain объявлены без
			# возвращаемого типа, поэтому возвращают Variant, и без явного
			# приведения pivot снова становится Variant.
			if gm.has_method("_pivot_from_positions"):
				pivot = Vector3(gm._pivot_from_positions(entity_id, entity_from_pos))
			else:
				pivot = Vector3(gm.get_primary_origin(entity_id))
			if pivot.length() < 0.0001 and not entity_from_pos.is_empty():
				# Страховка: пустой центр — берём среднее по членам
				pivot = Vector3.ZERO
				for k in entity_from_pos:
					pivot += entity_from_pos[k]
				pivot /= float(entity_from_pos.size())
		else:
			for block in parent.get_blocks():
				if is_instance_valid(block) and block.has_meta("id") and block.get_meta("id") == selected_id:
					pivot_block = block
					pivot = block.global_position
					break
		
		if entity_id == "" and pivot_block == null:
			return false
		
		# Тернарники заменены на if: они дают Variant, а это ломает вывод
		# типов у всего, что от них зависит.
		if pivot_block != null:
			drag_block = pivot_block
		else:
			drag_block = get_block_for_entity(gm)
		drag_block_initial_rotation = Vector3.ZERO
		if drag_block != null and is_instance_valid(drag_block):
			drag_block_initial_rotation = drag_block.rotation
			# Мировой снимок: basis без масштаба + отдельный масштаб.
			# Применяем поворот как Basis(ось, угол) * снимок — это верно
			# для блока в любой исходной ориентации.
			drag_block_initial_basis = drag_block.global_transform.basis.orthonormalized()
			drag_block_initial_scale = drag_block.scale
			drag_block_initial_global_pos = drag_block.global_position
		drag_block_initial_pos = pivot
		drag_pivot = pivot
		
		# ПЛОСКОСТЬ ОТСЧЁТА УГЛА.
		#
		# Берём плоскость, ПЕРПЕНДИКУЛЯРНУЮ ВЗГЛЯДУ камеры (как в трекболе
		# и в большинстве 3D-редакторов). Это ключевой момент:
		#
		#   * луч всегда пересекает такую плоскость под хорошим углом, точка
		#     не «улетает» и не проходит через центр — захват устойчив для
		#     ЛЮБОГО кольца и ЛЮБОГО ракурса;
		#   * раньше плоскость бралась по нормали кольца, и для ЗЕЛЁНОГО
		#     кольца (оно лежит горизонтально) при взгляде прямо луч шёл
		#     почти перпендикулярно, точка проходила через центр вращения,
		#     вектор обнулялся — кольцо «залипало» и крутилось рывками.
		#
		# Ось вращения остаётся drag_axis — то есть крутится именно та ось,
		# за кольцо которой взялся пользователь.
		var axis_normal := Vector3.ZERO
		if axis.x != 0:
			axis_normal = Vector3(1, 0, 0)
		elif axis.y != 0:
			axis_normal = Vector3(0, 1, 0)
		else:
			axis_normal = Vector3(0, 0, 1)
		
		var cam_fwd: Vector3 = -camera.global_transform.basis.z
		# Плоскость по взгляду камеры. Чуть подмешиваем ось кольца, чтобы
		# при строго вертикальном взгляде сверху плоскость не совпала с
		# направлением луча (иначе пересечения нет вовсе).
		var plane_normal := cam_fwd
		if absf(plane_normal.dot(Vector3.UP)) > 0.98:
			plane_normal = (cam_fwd + axis_normal * 0.2).normalized()
		
		drag_plane = Plane(plane_normal, pivot)
		
		var intersection = drag_plane.intersects_ray(origin, ray_dir)
		
		# Вектор от центра вращения к точке клика.
		#
		# ЗАЩИТА ОТ NaN: если луч попал почти в центр кольца, вектор
		# (intersection - pivot) близок к нулю, и normalized() даёт NaN —
		# дальше этот NaN уезжает в углы и координаты блоков, и модель
		# «пуляет» в никуда. Поэтому проверяем длину.
		var click_vec := Vector3.ZERO
		if intersection != null:
			click_vec = intersection - pivot
		
		if click_vec.length() >= 0.01:
			initial_click_vector = click_vec.normalized()
			current_rotation_vector = initial_click_vector
			prev_rotation_vector = initial_click_vector
			accumulated_angle = 0.0
			raw_angle = 0.0
			total_angle = 0.0
			display_angle = 0.0
			drag_start_pos = intersection
		else:
			# Точка клика совпала с центром — направление берём из проекции
			# луча на плоскость кольца (устойчиво и не даёт NaN).
			var projected_ray = ray_dir - plane_normal * ray_dir.dot(plane_normal)
			if projected_ray.length() > 0.001:
				projected_ray = projected_ray.normalized()
				initial_click_vector = projected_ray
				current_rotation_vector = projected_ray
				prev_rotation_vector = projected_ray
				accumulated_angle = 0.0
				raw_angle = 0.0
				total_angle = 0.0
				display_angle = 0.0
				drag_start_pos = pivot + projected_ray * 1.0
			else:
				# Луч параллелен плоскости — направление взять неоткуда.
				# Отказываемся от захвата, чтобы не пустить NaN дальше.
				dragging_ring = null
				drag_armed = false
				return false
		
		# Индикатор угла создаём/показываем при захвате
		_ensure_angle_label()
		_update_angle_label(pivot)
		
		# Только «взводим» захват: поворот начнётся после порога
		# движения мыши (см. _process). Иначе случайный клик по
		# кольцу сразу поворачивал блок.
		drag_armed = true
		drag_press_mouse = viewport.get_mouse_position()
		is_dragging = false
		return true
	return false

# Блок-представитель модели: нужен только для позиционирования колец и
# обводки. Это НЕ центр вращения — центр считает GameMain.get_entity_pivot().
#
# Раньше функция возвращала блок ТОЛЬКО по PrimaryPart, а если он не задан
# (это нормальный режим по умолчанию!), возвращала null. Из-за этого
# drag_block оставался null и ПОВОРОТ НЕ РАБОТАЛ вовсе.
# Теперь при отсутствии PrimaryPart берём любой блок модели.
func get_block_for_entity(gm):
	if gm == null or entity_id == "":
		return null
	var pid := str(gm.get_primary_part(entity_id)) if gm.has_method("get_primary_part") else ""
	# 1) По PrimaryPart, если он задан
	if pid != "":
		for block in parent.get_blocks():
			if is_instance_valid(block) and block.has_meta("id") \
					and str(block.get_meta("id")) == pid:
				return block
	# 2) PrimaryPart нет — берём первый существующий блок модели
	for block in parent.get_blocks():
		if is_instance_valid(block) and block.has_meta("id") \
				and entity_members.has(str(block.get_meta("id"))):
			return block
	return null

func _basis_is_finite(b: Basis) -> bool:
	return is_finite(b.x.x) and is_finite(b.x.y) and is_finite(b.x.z) \
		and is_finite(b.y.x) and is_finite(b.y.y) and is_finite(b.y.z) \
		and is_finite(b.z.x) and is_finite(b.z.y) and is_finite(b.z.z)

func _process(delta):
	# «Взведённый» захват: ждём порог движения — защита от случайного клика
	if drag_armed and not is_dragging:
		if viewport.get_mouse_position().distance_to(drag_press_mouse) < DRAG_THRESHOLD_PX:
			return
		drag_armed = false
		is_dragging = true
		# ТОЧКА ОТМЕНЫ: состояние мира ДО поворота (порог пройден).
		if parent != null and parent.has_method("_push_undo"):
			_undo_step_open = bool(parent._push_undo("rotate"))

	if is_dragging and dragging_ring != null and drag_block != null:
		var mouse_pos = viewport.get_mouse_position()
		var origin = camera.project_ray_origin(mouse_pos)
		var ray_dir = camera.project_ray_normal(mouse_pos)
		
		var intersection = drag_plane.intersects_ray(origin, ray_dir)
		
		# ЗАЩИТА ОТ NaN.
		#
		# Когда курсор проходит ровно через ЦЕНТР кольца, вектор
		# (intersection - drag_pivot) обращается в ноль, и .normalized()
		# возвращает NaN. Дальше NaN попадает в угол, оттуда — в позиции и
		# повороты блоков, и модель «пуляется» в никуда.
		#
		# В такой момент просто ПРОПУСКАЕМ кадр: угол сохраняется прежним,
		# модель остаётся на месте, а как только курсор уйдёт от центра,
		# вращение продолжится с того же места.
		var rot_vec := Vector3.ZERO
		if intersection != null:
			rot_vec = intersection - drag_pivot
		
		# ПРОПУСК КАДРА ВБЛИЗИ ЦЕНТРА.
		#
		# Когда курсор у самого центра, вектор rot_vec вырожден: его
		# направление скачет от пикселя к пикселю, а normalized() может дать
		# NaN. Такой кадр не считаем — угол сохраняется.
		if rot_vec.length() < 0.05 or initial_click_vector.length() < 0.01:
			# Курсор ровно в центре — направление взять неоткуда
			_update_all_rings_position(drag_block)
			return
		
		current_rotation_vector = rot_vec.normalized()

		# УГОЛ НАКАПЛИВАЕМ МАЛЫМИ ПРИРАЩЕНИЯМИ.
		#
		# signed_angle_to даёт КРАТЧАЙШИЙ угол в -180..+180. Если считать им
		# угол от начального вектора, то на 180° знак мгновенно меняется:
		# 179° -> -179°. В логе это выглядит как «15 -> 0 -> -15» — метка
		# возвращается к нулю, хотя мышь двигалась в одну сторону.
		#
		# Поэтому берём приращение между СОСЕДНИМИ кадрами (оно всегда много
		# меньше 180°) и складываем. Угол растёт непрерывно в любую сторону
		# и проходит 180° без разрыва.
		var prev: Vector3 = current_rotation_vector
		if prev_rotation_vector.length() > 0.01:
			prev = prev_rotation_vector
		var sign_normal: Vector3 = drag_axis.normalized()
		var rot_delta: float = prev.signed_angle_to(
			current_rotation_vector, sign_normal)
		prev_rotation_vector = current_rotation_vector
		if is_nan(rot_delta) or is_inf(rot_delta):
			_update_all_rings_position(drag_block)
			return
		# ПРИРАЩЕНИЕ ПРИНИМАЕМ ВСЕГДА, БЕЗ ОГРАНИЧЕНИЯ СВЕРХУ.
		#
		# Раньше здесь стоял отбой для |rot_delta| > 30°: считалось, что за
		# кадр мышь столько не пройдёт, значит вектор вырожден. Но при
		# быстром движении или низком FPS приращение легко превышает 30°, и
		# такой кадр ВЫБРАСЫВАЛСЯ — поворот терялся, метка стояла на месте.
		# Это и был «пропуск градуса».
		#
		# Никакого ограничения тут не нужно: signed_angle_to уже возвращает
		# угол в пределах ±180°, а вырожденные случаи отсекает проверка
		# длины вектора выше. Просто складываем.
		raw_angle += rot_delta

		# ---- ПРИВЯЗКА УГЛА ----
		#
		# Shift — шаг 1° (точная доводка);
		# Ctrl  — шаг 45° (быстрые четверти);
		# иначе — шаг из поля угла, если Snap включён;
		# Shift+Ctrl — свободный поворот.
		var snap_step := 0.0
		var shift := Input.is_key_pressed(KEY_SHIFT)
		var ctrl := Input.is_key_pressed(KEY_CTRL)
		if shift and not ctrl:
			snap_step = 1.0
		elif ctrl and not shift:
			snap_step = 45.0
		elif grid_snap_enabled:
			snap_step = maxf(grid_snap, 1.0)

		if snap_step > 0.0:
			# ПРИВЯЗКА: ОКРУГЛЕНИЕ К БЛИЖАЙШЕЙ ЧЕТВЕРТИ ШАГА.
			#
			# Порог перехода — РОВНО середина шага (7.5° при шаге 15°).
			# Это важно: если порог сдвинуть, диапазон 0..порог «залипает»
			# на нуле, и кажется, что нулевой градус пропускается.
			#
			# EPS гасит ТОЛЬКО погрешность float: угол 180° даёт
			# 180/15 = 12 в теории, но из-за радиан выходит 11.99999, и
			# roundf вернул бы 11 — то есть 165° вместо 180°. Сдвиг 1e-4
			# превращает 11.99999 в 12.0000, не влияя на честные значения
			# (11.4 + 0.0001 остаётся 11.4).
			const EPS := 1e-4
			var ratio := rad_to_deg(raw_angle) / snap_step
			var steps := 0.0
			if ratio >= 0.0:
				steps = roundf(ratio + EPS)
			else:
				steps = -roundf(-ratio + EPS)
			accumulated_angle = deg_to_rad(steps * snap_step)
		else:
			accumulated_angle = raw_angle
		# ДИАГНОСТИКА: печатаем только при РЕАЛЬНОМ изменении угла, иначе
		# лог заливается строкой на каждый кадр движения мыши.
		var shown := rad_to_deg(accumulated_angle)
		if absf(shown - _last_logged_angle) > 0.01:
			_last_logged_angle = shown
			print("🔄 raw=", "%.1f" % rad_to_deg(raw_angle),
				" snap=", "%.0f" % snap_step,
				" -> ", "%.1f" % shown)
		
		display_angle = accumulated_angle
		total_angle = accumulated_angle
		# Индикатор угла следует за центром вращения
		_update_angle_label(drag_pivot)
		
		if entity_id != "" and not entity_members.is_empty():
			# ПОВОРОТ ВСЕЙ МОДЕЛИ вокруг PrimaryPart
			var gm = parent.get_game_main() if parent and parent.has_method("get_game_main") else null
			if gm and gm.has_method("rotate_entity"):
				gm.rotate_entity(entity_id, drag_axis, accumulated_angle,
					entity_from_rot, entity_from_pos, _entity_from_scale)
		else:
			# Одиночный блок: крутим его самого.
			#
			# ПОВОРОТ В МИРОВЫХ ОСЯХ, А НЕ СЛОЖЕНИЕ ЭЙЛЕРА.
			#
			# Раньше к .rotation.x/y/z прибавлялся угол. Для повёрнутого
			# блока локальные оси уже не совпадают с мировыми, поэтому
			# кольцо X крутило Y/Z, а кольца «вращали не ту ось». Теперь
			# берём Orientation на момент захвата и умножаем её на поворот
			# вокруг мировой оси кольца — результат не зависит от исходного
			# поворота.
			var axis_world: Vector3 = drag_axis.normalized()
			var rot_basis: Basis = Basis(axis_world, accumulated_angle) \
					* drag_block_initial_basis
			if _basis_is_finite(rot_basis):
				# Масштаб — СПРАВА (R * S). Basis.scaled() умножает слева
				# (S * R) и при неравномерном масштабе даёт сдвиг/перекос:
				# повёрнутый блок терял форму.
				var scaled := Basis(
					rot_basis.x * drag_block_initial_scale.x,
					rot_basis.y * drag_block_initial_scale.y,
					rot_basis.z * drag_block_initial_scale.z)
				drag_block.global_transform = Transform3D(
					scaled, drag_block_initial_global_pos)
		
		# Обводку пересоздаём ТОЛЬКО для одиночного блока.
		#
		# Для модели это не нужно и вредно: _update_outline_position
		# строит одиночную обводку вокруг переданного блока, поэтому
		# при повороте модели оранжевая рамка «прыгала» на случайный
		# блок. У модели обводка уже общая (selection.select_blocks_unified)
		# и обновляется сама в _process у Selection.
		if entity_id == "":
			_update_outline_position(drag_block)
		
		_update_all_rings_position(drag_block)
	
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and is_dragging:
		_save_block_rotation()
		is_dragging = false
		dragging_ring = null
		drag_block = null
		_hide_angle_label()
		# КОНЕЦ ШАГА ИСТОРИИ: фиксируем «после».
		if _undo_step_open and parent != null and parent.has_method("_commit_undo"):
			_undo_step_open = false
			parent._commit_undo()
		# КОЛЬЦА — ПО НОВОЙ ОРИЕНТАЦИИ БЛОКА.
		#
		# Без пересоздания кольца оставались в прежней плоскости: блок уже
		# повёрнут, а инструмент показывает старое положение.
		if parent != null and parent.has_method("_refresh_tool_handles"):
			var sel := ""
			if parent.has_method("get_selected_id"):
				sel = str(parent.get_selected_id())
			parent._refresh_tool_handles(sel)
		return
	
	_update_rings_scale()
	_update_hover_animation(delta)
	
	if rotate_active and not is_dragging and not rotate_rings.is_empty():
		_check_ring_hover()

func _update_outline_position(block):
	# Selection._process обновляет обводку каждый кадр сам (и умеет
	# несколько блоков). Пересоздание каркаса здесь каждый кадр вращения
	# было лишней работой и плодило/удаляло десятки нод в секунду.
	pass

# Держит кольца в ЦЕНТРЕ вращения.
#
# Раньше здесь стояло ring.position = block.position — то есть кольца
# каждый кадр прикреплялись к БЛОКУ, затирая центрирование по модели.
# Отсюда «кольца прилипают к объекту».
#
# Теперь:
#   * модель   -> центр пересчитывается по текущим позициям членов
#                 (модель двигается/вращается — кольца следуют за центром);
#   * один блок -> его позиция.
func _update_all_rings_position(block):
	if rotate_rings.is_empty():
		return

	var target := Vector3.ZERO
	if entity_id != "" and not entity_members.is_empty() and parent != null:
		# Центр модели по её членам
		var acc := Vector3.ZERO
		var n := 0
		for b in parent.get_blocks():
			if is_instance_valid(b) and b.has_meta("id") \
					and entity_members.has(str(b.get_meta("id"))):
				acc += b.position
				n += 1
		if n > 0:
			target = acc / n
		elif is_instance_valid(block):
			target = block.position
	else:
		if not is_instance_valid(block):
			return
		target = block.position

	for ring in rotate_rings:
		if is_instance_valid(ring):
			ring.position = target

# АВТОРАЗМЕР ПО ДИСТАНЦИИ — как в исходной версии.
#
# Масштабируем саму НОДУ кольца: так же, как это делалось изначально, когда
# всё работало. Вместе с нодой масштабируется и тор, и коллизия-цилиндр.
func _update_rings_scale():
	if rotate_rings.is_empty() or camera == null:
		return
	var center := Vector3.ZERO
	var count := 0
	for ring in rotate_rings:
		if is_instance_valid(ring):
			center += ring.position
			count += 1
	if count == 0:
		return
	center /= float(count)
	var distance: float = camera.global_position.distance_to(center)
	# АВТОРАЗМЕР БЕЗ ОГРАНИЧЕНИЙ: кольцо растёт пропорционально дистанции.
	#
	# clampf держал размер в узком диапазоне, поэтому вблизи и вдали кольцо
	# «упиралось» в предел и переставало меняться. Теперь масштаб растёт
	# линейно — кольцо занимает одинаковую долю экрана с любого расстояния.
	var s: float = maxf(distance / ring_scale_distance, 0.1)
	for ring in rotate_rings:
		if is_instance_valid(ring):
			ring.scale = Vector3(s, s, s)

# Применяет масштаб ко всем МЕШАМ кольца (включая вложенные), не трогая
# коллизии: иначе хитбокс рос бы вместе с кольцом.
func _apply_ring_mesh_scale(ring: Node, s: float) -> void:
	for mesh in _collect_ring_meshes(ring):
		mesh.scale = Vector3.ONE * s

# Анимация размера при наведении УБРАНА по просьбе: кольца не «раздуваются»
# под курсором. Функция оставлена пустой, потому что её вызывает _process,
# и удаление потребовало бы править ещё и там.
# Наведение теперь показывается только цветом (_set_ring_highlight).
func _update_hover_animation(_dt):
	hover_scale_current = hover_scale_normal
	hover_scale_target = hover_scale_normal

func _check_ring_hover():
	if camera == null:
		return
	
	var mouse_pos = viewport.get_mouse_position()
	var origin = camera.project_ray_origin(mouse_pos)
	var end = origin + camera.project_ray_normal(mouse_pos) * 100000.0
	
	var space_state = world_3d.direct_space_state
	var query = PhysicsRayQueryParameters3D.create(origin, end)
	query.collide_with_bodies = true
	query.collision_mask = LAYER_RINGS  # = 4
	var result = space_state.intersect_ray(query)
	
	if result and result.collider.has_meta("is_ring"):
		var new_hovered = result.collider
		if new_hovered != hovered_ring:
			if hovered_ring != null and is_instance_valid(hovered_ring):
				_set_ring_highlight(hovered_ring, false)
			hovered_ring = new_hovered
			hover_scale_target = hover_scale_multiplier
			_set_ring_highlight(hovered_ring, true)
	else:
		if hovered_ring != null and is_instance_valid(hovered_ring):
			_set_ring_highlight(hovered_ring, false)
			hovered_ring = null
			hover_scale_target = hover_scale_normal

# ПОДСВЕТКА КОЛЬЦА ПОД КУРСОРОМ — ТОЛЬКО ЯРЧЕ.
#
# Никакого свечения и изменения размера: под курсором кольцо просто
# становится светлее. Цвет задаётся ЯВНО из базового, иначе повторные
# вызовы накапливали бы затемнение.
func _set_ring_highlight(ring, highlighted):
	if not is_instance_valid(ring):
		return
	var base: Color = ring.get_meta("base_color", Color.WHITE)
	for mesh in _collect_ring_meshes(ring):
		if mesh.mesh == null:
			continue
		var mat = mesh.mesh.surface_get_material(0)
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
			mat.albedo_color = Color(base.r, base.g, base.b, 0.55)

# Собирает ВСЕ MeshInstance3D внутри кольца, включая вложенные в контейнеры
# обода. Обод собран из множества кусков-цилиндров, и они лежат глубже
# одного уровня — простой перебор детей их не находил.
func _collect_ring_meshes(node: Node) -> Array:
	var out: Array = []
	for child in node.get_children():
		if child is MeshInstance3D:
			if child.mesh != null:
				out.append(child)
		elif child is Node3D:
			out.append_array(_collect_ring_meshes(child))
	return out

func _save_block_rotation():
	if drag_block != null and is_instance_valid(drag_block):
		if parent and parent.has_method("save_block_to_json"):
			parent.save_block_to_json(drag_block)

func _input(event):
	if not rotate_active or not camera:
		return
	
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			try_grab_ring()
		else:
			if is_dragging:
				_save_block_rotation()
				is_dragging = false
				dragging_ring = null
				drag_block = null
			# Снимаем «взведённый» захват: клик без движения — не поворот
			drag_armed = false
