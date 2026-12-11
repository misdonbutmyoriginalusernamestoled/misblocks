extends RefCounted
class_name BlockShapes

# Фабрика геометрии блоков: меш по форме, коллизия по форме, полувысота.
# Вынесено из GameMain.gd: здесь только чистые функции, которым нужен
# единственный вход — shape_name. Состояния (blocks, metadata, scale) тут нет:
# реальный размер блока живёт в block.scale, а меши всегда единичные
# и центрированные.
#
# Явные preload-ы, а не только class_name — не зависит от кэша классов.

const SpawnBlockScript := preload("res://SpawnBlock.gd")
const SeatBlockScript := preload("res://SeatBlock.gd")


static var _mesh_cache: Dictionary = {}

static func create_mesh(shape_name: String) -> Mesh:
	if shape_name != "GapFill" and _mesh_cache.has(shape_name):
		return _mesh_cache[shape_name]
	var mesh := _build_mesh(shape_name)
	if shape_name != "GapFill" and mesh != null:
		_mesh_cache[shape_name] = mesh
	return mesh

static func _build_mesh(shape_name: String) -> Mesh:
	match shape_name:
		"Sphere":
			var m = SphereMesh.new()
			m.radius = 0.5
			m.height = 1.0
			return m
		"Cylinder":
			var m = CylinderMesh.new()
			m.top_radius = 0.5
			m.bottom_radius = 0.5
			m.height = 1.0
			return m
		"Wedge":
			return make_wedge_mesh()
		"Capsule":
			var m = CapsuleMesh.new()
			# Классическая капсула ~1x1: цилиндр высотой 0.5 + две полусферы 0.25
			m.radius = 0.25
			m.height = 0.5
			return m
		"Torus":
			var m = TorusMesh.new()
			# Больше сегментов - гладкое кольцо без «рваного» шва.
			# Внутренний/внешний радиус подобраны так, чтобы диаметр был ~1.
			m.rings = 64
			m.ring_segments = 32
			m.inner_radius = 0.35
			m.outer_radius = 0.55
			return m
		"SpawnBlock":
			# ЕДИНИЧНЫЙ БОКС: толщина задаётся МАСШТАБОМ, а не мешем.
			#
			# Раньше меш был сплюснутым (0.1 по высоте), а scale оставался
			# 1.0. Из-за этого ЛЮБАЯ логика, которая считает «масштаб =
			# метры», работала неверно: ресайз полз в 10 раз медленнее,
			# ручки улетали в стратосферу, позиция при растяжении
			# считалась от неверной полувысоты.
			#
			# Теперь как у куба: меш 1x1x1, а реальная толщина живёт в
			# block.scale.y (см. get_half_height и add_block в GameMain).
			return BoxMesh.new()
		"SeatBlock":
			# ЕДИНИЧНЫЙ БОКС по той же причине, что и SpawnBlock:
			# толщина сиденья задаётся масштабом, а не формой меша.
			return BoxMesh.new()
		"Sculpture":
			return BoxMesh.new()
		_:
			var m = BoxMesh.new()
			m.size = Vector3(1, 1, 1)
			return m


# Создаёт коллизию точно по форме блока (вместо «квадратного» бокса для всех):
# Cube -> Box, Sphere -> Sphere, Cylinder -> Cylinder,
# Wedge -> выпуклая оболочка вершин PrismMesh,
# Torus -> тримеш низкополигонального тора (у выпуклой оболочки дырка кольца
# залилась бы диском). Форма всегда единичного размера — масштаб даёт block.scale.
static var _shape_cache: Dictionary = {}

static func create_collision_shape(shape_name: String, mesh: Mesh = null) -> Shape3D:
	if shape_name != "GapFill" and _shape_cache.has(shape_name):
		var cached = _shape_cache[shape_name]
		if cached is Shape3D:
			return (cached as Shape3D).duplicate(true) as Shape3D
		return cached
	var shape := _build_collision_shape(shape_name, mesh)
	if shape != null:
		# Стандартный margin Godot (0.04) расширяет каждый блок на 4 см.
		# На стыках рельсов это невидимые «губы», об которые спотыкается
		# поезд. Уменьшаем зазор до 2 мм, визуальные размеры не меняются.
		shape.margin = 0.002
	if shape_name != "GapFill" and shape != null:
		_shape_cache[shape_name] = shape
	return shape

static func _build_collision_shape(shape_name: String, mesh: Mesh = null) -> Shape3D:
	match shape_name:
		"Sphere":
			var s = SphereShape3D.new()
			s.radius = 0.5
			return s
		"Cylinder":
			var s = CylinderShape3D.new()
			s.radius = 0.5
			s.height = 1.0
			return s
		"Wedge":
			# Выпуклая оболочка по НАШЕМУ замкнутому клину: у PrismMesh
			# открыто основание, и оболочка выходила неполной.
			# mesh может быть не передан (например, коллайдер строится
			# отдельно от меша) — тогда клин строится здесь же.
			var wedge: Mesh = mesh if mesh != null else make_wedge_mesh()
			var convex := wedge.create_convex_shape()
			if convex != null:
				return convex
		"GapFill":
			# Произвольная треугольная призма: точная выпуклая оболочка.
			# mesh передаётся из блока (см. GameMain._rebuild_gap_fill_geometry).
			if mesh != null:
				var gap_convex := mesh.create_convex_shape()
				if gap_convex != null:
					return gap_convex
		"Torus":
			var tm = TorusMesh.new()
			tm.rings = 24
			tm.ring_segments = 12
			tm.inner_radius = 0.35
			tm.outer_radius = 0.55
			var tri = tm.create_trimesh_shape()
			if tri != null:
				return tri
		"SpawnBlock":
			# Единичная коробка: толщина приходит от block.scale.y.
			#
			# Коллайдер — ребёнок блока и масштабируется ВМЕСТЕ с ним.
			# Сплюснутая коробка (0.1 по Y) применяла размер ДВАЖДЫ:
			# 0.1 × scale.y = 0.01 м при scale.y = 0.1, то есть крошечный
			# хитбокс в центре, и на площадку нельзя было встать.
			var spawn_box = BoxShape3D.new()
			spawn_box.size = Vector3.ONE
			return spawn_box
		"SeatBlock":
			# Единичная коробка по той же причине: толщина из масштаба.
			var seat_box = BoxShape3D.new()
			seat_box.size = Vector3.ONE
			return seat_box
		"Sculpture":
			if mesh != null:
				var sc := mesh.create_convex_shape()
				if sc != null:
					return sc
			var sbox = BoxShape3D.new()
			sbox.size = Vector3.ONE
			return sbox
		_:
			pass
	# Fallback (Cube, Capsule и неизвестные формы): единичный бокс
	var box = BoxShape3D.new()
	box.size = Vector3.ONE
	return box


# Полувысота формы в метрах при масштабе 1.0.
# SpawnBlock и SeatBlock — тонкие плиты, у остальных меш единичный (0.5).
static func get_half_height(shape_name: String) -> float:
	match shape_name:
		"SpawnBlock":
			return SpawnBlockScript.THICKNESS * 0.5
		"SeatBlock":
			return SeatBlockScript.SEAT_THICKNESS * 0.5
		_:
			# Все остальные меши единичные и центрированные
			return 0.5


# ==================== WEDGE ====================
# Клин строится вручную, ЗАМКНУТЫМ (5 граней).
#
# У PrismMesh нет нижнего основания, поэтому блок просвечивал — приходилось
# ставить CULL_DISABLED, а он ломал тени.
#
# ОБХОД ВЕРШИН ПРОВЕРЯЕТСЯ АВТОМАТИЧЕСКИ. Ручной подбор дважды дал неверный
# результат, поэтому здесь нормаль каждого треугольника СРАВНИВАЕТСЯ с
# направлением от центра фигуры: если нормаль смотрит внутрь, порядок вершин
# треугольника меняется на обратный. Такой меш корректен независимо от
# принятого в движке направления обхода.
static func make_wedge_mesh() -> ArrayMesh:
	var h := 0.5
	var v0 := Vector3(-h, -h, -h)   # низ перед лево
	var v1 := Vector3( h, -h, -h)   # низ перед право
	var v2 := Vector3( h, -h,  h)   # низ зад  право
	var v3 := Vector3(-h, -h,  h)   # низ зад  лево
	var v4 := Vector3(-h,  h,  h)   # верх зад лево
	var v5 := Vector3( h,  h,  h)   # верх зад право

	# Каждая грань — два треугольника. Порядок вершин здесь произвольный:
	# он будет проверен и при необходимости исправлен ниже.
	var tris := [
		# нижнее основание
		[v0, v1, v2], [v0, v2, v3],
		# задняя стенка
		[v3, v2, v5], [v3, v5, v4],
		# наклонная плоскость
		[v0, v4, v5], [v0, v5, v1],
		# боковая левая
		[v0, v3, v4],
		# боковая правая
		[v1, v5, v2],
	]

	# ОРИЕНТАЦИЯ ГРАНЕЙ — ЕДИНЫЙ ПОДХОД.
	#
	# В Godot лицевой считается сторона, обходимая ПО ЧАСОВОЙ стрелке при
	# взгляде снаружи. Векторное произведение (b-a)x(c-a) даёт нормаль для
	# обхода ПРОТИВ часовой, то есть для лицевой стороны Godot его нужно
	# БРАТЬ С ОБРАТНЫМ ЗНАКОМ.
	#
	# Отсюда и брались «внутренности»: нормаль по cross смотрела наружу,
	# но сам треугольник был ориентирован как задний и отсекался.
	# Поэтому разворачиваем обход так, чтобы cross смотрел ВНУТРЬ — тогда
	# лицевая сторона Godot оказывается снаружи. Нормаль для освещения
	# задаём явно и направляем НАРУЖУ.
	var inner := Vector3(0.0, -0.25, 0.15)
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	for t in tris:
		var a: Vector3 = t[0]
		var b: Vector3 = t[1]
		var c: Vector3 = t[2]
		var mid := (a + b + c) / 3.0
		var outward := (mid - inner).normalized()
		var n := (b - a).cross(c - a)
		if n.dot(outward) > 0.0:
			# cross смотрит наружу -> обход разворачиваем, иначе Godot
			# посчитает грань задней и отсечёт её
			var tmp := b
			b = c
			c = tmp
			n = (b - a).cross(c - a)
		# Нормаль для освещения — перпендикуляр к грани, направленный
		# наружу. Нормируем и при необходимости меняем знак.
		n = n.normalized()
		if n.dot(outward) < 0.0:
			n = -n
		# UV ПО ГРАНИ. Раньше массив UV был нулевой: для материалов без
		# трипланарной проекции (и для любых будущих) вся грань выбирала
		# один пиксель текстуры. Строим простую планарную развёртку по
		# доминирующей оси нормали.
		var an := n.abs()
		for p in [a, b, c]:
			var uv := Vector2.ZERO
			if an.x >= an.y and an.x >= an.z:
				uv = Vector2(p.z, p.y)
			elif an.y >= an.z:
				uv = Vector2(p.x, p.z)
			else:
				uv = Vector2(p.x, p.y)
			uvs.append(uv + Vector2(0.5, 0.5))
		verts.append(a); verts.append(b); verts.append(c)
		norms.append(n); norms.append(n); norms.append(n)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# ==================== GAP FILL (треугольная призма) ====================
#
# points: 6 вершин — СНАЧАЛА нижний треугольник (0,1,2), затем верхний
# (3,4,5), причём 3 = 0 + высота, 4 = 1 + высота, 5 = 2 + высота.
#
# Призма выпуклая, поэтому ориентацию каждой грани проверяем по центру
# фигуры (как у клина): если нормаль треугольника смотрит внутрь, меняем
# обход. Так меш корректен при любом порядке точек, который придёт из
# выделения двух блоков.
static func make_prism_mesh(points: PackedVector3Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	if points.size() != 6:
		return mesh
	var b0 := points[0]
	var b1 := points[1]
	var b2 := points[2]
	var t0 := points[3]
	var t1 := points[4]
	var t2 := points[5]
	var center := Vector3.ZERO
	for p in points:
		center += p
	center /= 6.0

	var tris := [
		[b0, b1, b2],
		[t0, t1, t2],
		[b0, b1, t1], [b0, t1, t0],
		[b1, b2, t2], [b1, t2, t1],
		[b2, b0, t0], [b2, t0, t2],
	]

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	for t in tris:
		var a: Vector3 = t[0]
		var b: Vector3 = t[1]
		var c: Vector3 = t[2]
		var mid := (a + b + c) / 3.0
		var outward := mid - center
		if outward.length() < 0.000001:
			outward = Vector3.UP
		outward = outward.normalized()
		var n := (b - a).cross(c - a)
		if n.dot(outward) > 0.0:
			# cross наружу -> для лицевой стороны Godot обход разворачиваем
			var tmp := b
			b = c
			c = tmp
			n = (b - a).cross(c - a)
		n = n.normalized()
		if n.dot(outward) < 0.0:
			n = -n
		verts.append(a); verts.append(b); verts.append(c)
		norms.append(n); norms.append(n); norms.append(n)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	var uvs := PackedVector2Array()
	uvs.resize(verts.size())
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# Плоские координаты 6 вершин -> PackedVector3Array. Поддерживает и
# массив чисел [x,y,z,...], и массив Vector3 (для снимков в памяти).
static func points_from_flat(raw) -> PackedVector3Array:
	var out := PackedVector3Array()
	if raw == null:
		return out
	if typeof(raw) == TYPE_PACKED_VECTOR3_ARRAY:
		return raw
	if typeof(raw) != TYPE_ARRAY:
		return out
	if (raw as Array).size() == 6 and typeof(raw[0]) == TYPE_VECTOR3:
		for v in raw:
			out.append(v)
		return out
	var flat: Array = raw
	if flat.size() != 18:
		return out
	for i in range(0, 18, 3):
		out.append(Vector3(float(flat[i]), float(flat[i + 1]), float(flat[i + 2])))
	return out
