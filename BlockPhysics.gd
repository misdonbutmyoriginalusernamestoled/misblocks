# BlockPhysics.gd
# Anchor tool support: a block is "anchored" (frozen) by default and has a
# StaticBody3D child. Unfreezing replaces that static collision with a real
# RigidBody3D so the block falls and collides, while the MeshInstance3D keeps
# following the body. Re-anchoring removes the body and freezes the block
# exactly where it stopped.
#
# The rigid body is a top_level child of the block: it does not inherit the
# block transform (otherwise the sync would feed back into itself), but it
# stays in the block's parent chain, so the editor raycast still resolves
# clicks on a moving block to its block id.
class_name BlockPhysics
extends Node

const BlockShapes = preload("res://BlockShapes.gd")

var block: MeshInstance3D = null
var body: RigidBody3D = null
# ГЛОБАЛЬНЫЙ масштаб блока на момент разморозки. Раньше брался локальный
# block.scale: у блока внутри масштабированной модели/родителя это давало
# неверный размер при каждом тике физики — сваренные части «ресайзились»
# в плейтесте.
var preserved_scale: Vector3 = Vector3.ONE
# Сварка: блок не имеет своего тела, а жёстко следует за ОБЩИМ телом
# сборки по неизменному локальному трансформу. Это даёт абсолютную
# жёсткость — относительное движение между блоками исключено на уровне
# физического движка, а не подбирается параметрами шарнира.
var is_weld_child := false
var local_transform: Transform3D = Transform3D.IDENTITY


func _physics_process(_delta: float) -> void:
	if not is_instance_valid(block) or not is_instance_valid(body):
		queue_free()
		return
	if is_weld_child:
		# Жёсткая привязка: блок = общее тело × постоянный локальный
		# трансформ. Масштаб и поворот входят в local_transform, поэтому
		# ничего не «плывёт» и не ресайзится.
		block.global_transform = body.global_transform * local_transform
		return
	# Body is authoritative for POSITION and ROTATION only.
	#
	# TransformBody приходит из физического сервера БЕЗ масштаба (basis
	# единичный), поэтому поворот + СОХРАНЁННЫЙ ГЛОБАЛЬНЫЙ масштаб
	# собираем вручную.
	var basis := body.global_transform.basis.orthonormalized()
	block.global_transform = Transform3D(_with_scale(basis, preserved_scale),
			body.global_transform.origin)


# Поворот + масштаб БЕЗ сдвига (shear).
#
# Godot-овский Basis.scaled(s) умножает масштаб СЛЕВА (S * R). Для
# неравномерного масштаба это даёт перекошенную матрицу: повёрнутый блок
# «расплющивается» и теряет форму. Правильный порядок — R * S, то есть
# масштабировать СТОЛБЦЫ повёрнутого базиса (оси самого блока).
static func _with_scale(rot: Basis, s: Vector3) -> Basis:
	return Basis(rot.x * s.x, rot.y * s.y, rot.z * s.z)


static func is_anchored(block: Node) -> bool:
	if not is_instance_valid(block):
		return true
	return bool(block.get_meta("anchored", true))


static func is_collidable(block: Node) -> bool:
	if not is_instance_valid(block):
		return true
	return bool(block.get_meta("can_collide", true))


# Переключает коллайдеры блока на месте (Can Collide из свойств/скрипта).
# В редакторе блок остаётся выбираемым: его статичный коллайдер там всегда
# на слое 1, а в игре слой 0 означает «не сталкивается».
static func apply_can_collide(block: MeshInstance3D) -> void:
	if not is_instance_valid(block):
		return
	var on := is_collidable(block)
	var body = block.get_meta("physics_body") if block.has_meta("physics_body") else null
	var weld := get_weld_body(block)
	if weld != null:
		# Форма двери лежит в общем теле сварки. Смена layer/mask всего тела
		# её не убирает: дверь становится прозрачной, но невидимая
		# коллизия остаётся и не даёт войти. Пересобираем формы блока.
		_refresh_weld_block_collision(weld, block)
		_refresh_weld_collision(weld)
	elif is_instance_valid(body) and body is RigidBody3D:
		(body as RigidBody3D).collision_layer = 1 if on else 0
		(body as RigidBody3D).collision_mask = 1 if on else 0
	for child in block.get_children():
		if child is StaticBody3D:
			child.collision_layer = 1 if on else 0
			child.collision_mask = 1 if on else 0
			child.set_meta("physics_disabled", not on)


# Обновляет коллизию ОДНОГО блока внутри сварного тела. Формы принадлежат
# телу, а не блоку, поэтому при can_collide=false их нужно физически убрать,
# иначе закрытая дверь остаётся невидимой стеной в проёме.
static func _refresh_weld_block_collision(body: RigidBody3D,
		block: MeshInstance3D) -> void:
	if not is_instance_valid(body) or not is_instance_valid(block):
		return
	for s in block.get_meta("weld_shapes", []):
		if s is CollisionShape3D and is_instance_valid(s):
			if s.get_parent() != null:
				s.get_parent().remove_child(s)
			s.queue_free()
	block.remove_meta("weld_shapes")
	if is_collidable(block):
		_add_weld_collision(body, block, _world_size(block))


# Общее тело сварки сталкивается, если сталкивается хотя бы одна её часть.
static func _refresh_weld_collision(body: RigidBody3D) -> void:
	if not is_instance_valid(body):
		return
	# IgnoreWorld (PhysicsMove) управляет collision_mask самостоятельно —
	# не перекрываем его при переключении can_collide у отдельных блоков
	# (например, дверей поезда), иначе состав начнёт цепляться за рельсы
	# на поворотах.
	if bool(body.get_meta("ignore_world", false)):
		return
	var any := false
	for m in body.get_meta("weld_blocks", []):
		if m is MeshInstance3D and is_instance_valid(m) and is_collidable(m):
			any = true
			break
	body.collision_layer = 1 if any else 0
	body.collision_mask = 1 if any else 0


static func set_anchored(block: MeshInstance3D, anchored: bool) -> bool:
	if not is_instance_valid(block):
		return true
	if anchored:
		_anchor(block)
	else:
		_unfreeze(block)
	return is_anchored(block)


static func toggle(block: MeshInstance3D) -> bool:
	return set_anchored(block, not is_anchored(block))


static func _unfreeze(block: MeshInstance3D) -> void:
	block.set_meta("anchored", false)
	var existing = block.get_meta("physics_body") if block.has_meta("physics_body") else null
	if is_instance_valid(existing):
		# Сварная сборка: «разморозить» один блок = разморозить всё её
		# тело, иначе PhysicsMove/скрипт не смог бы сдвинуть замороженную
		# сварку.
		if existing is RigidBody3D and block.has_meta("weld_body"):
			var wb := existing as RigidBody3D
			wb.freeze = false
			for m in wb.get_meta("weld_blocks", []):
				if m is MeshInstance3D and is_instance_valid(m):
					m.set_meta("anchored", false)
		return

	var shape_name := str(block.get_meta("type", "Cube"))
	var body := RigidBody3D.new()
	body.name = "PhysicsBody"
	body.top_level = true
	var collides := is_collidable(block)
	body.collision_layer = 1 if collides else 0
	body.collision_mask = 1 if collides else 0
	body.continuous_cd = true

	# РАЗМЕР = МАССА.
	#
	# Раньше масса была volume * 4 с потолком 80 на КАЖДОЕ тело. У сварки
	# из десятка блоков суммарная масса упиралась в сотни, и игрок физически
	# не мог её сдвинуть. Теперь масса каждого объекта равна его объёму в
	# кубических метрах: маленький блок — лёгкий, большая плита — тяжёлая,
	# а сборка весит ровно столько, сколько весят её части.
	var size := _world_size(block)
	var volume := maxf(size.x * size.y * size.z, 0.01)
	body.mass = clampf(volume, 0.1, 1000.0)

	var shape := CollisionShape3D.new()
	var col_shape := _collision_shape_for_size(shape_name, block.mesh, size)
	shape.shape = col_shape
	# Точные формы (выпуклая оболочка клина, тримеш тора) нельзя задать
	# размером в параметрах — масштабируем сам шейп. Примитивы (Box/
	# Sphere/Cylinder) уже имеют точный размер и в масштабе не нуждаются.
	if not (col_shape is BoxShape3D) and not (col_shape is SphereShape3D) \
			and not (col_shape is CylinderShape3D):
		shape.scale = size
	shape.position = Vector3.ZERO
	body.add_child(shape)

	block.add_child(body)
	# Тело top_level не наследует масштаб блока, поэтому его трансформ
	# берём БЕЗ масштаба — иначе размер коллизии применился бы дважды.
	body.global_transform = Transform3D(
			block.global_transform.basis.orthonormalized(),
			block.global_transform.origin)

	# Disable the static collider without deleting it: re-anchoring simply
	# turns it back on, keeping the original collision shape.
	for child in block.get_children():
		if child is StaticBody3D:
			child.collision_layer = 0
			child.collision_mask = 0
			child.process_mode = Node.PROCESS_MODE_DISABLED
			child.set_meta("physics_disabled", true)

	block.set_meta("physics_body", body)

	var sync := BlockPhysics.new()
	sync.block = block
	sync.body = body
	sync.preserved_scale = block.global_transform.basis.get_scale()
	block.add_child(sync)
	block.set_meta("physics_sync", sync)


# Фактический размер блока в метрах (с учётом масштаба родителей, если он
# есть). Меши у нас единичные, поэтому масштаб и есть размер.
static func _world_size(block: MeshInstance3D) -> Vector3:
	# Берём ЛОКАЛЬНЫЙ масштаб блока (он задан редактором) и домножаем на
	# масштаб родителя, если тот есть. global_transform здесь ненадёжен:
	# сразу после add_child() он ещё может быть не обновлён.
	var size := Vector3(
		maxf(absf(block.scale.x), 0.001),
		maxf(absf(block.scale.y), 0.001),
		maxf(absf(block.scale.z), 0.001))
	var parent := block.get_parent()
	if parent is Node3D:
		var pb: Basis = (parent as Node3D).global_transform.basis
		size *= Vector3(
			maxf(pb.x.length(), 0.001),
			maxf(pb.y.length(), 0.001),
			maxf(pb.z.length(), 0.001))
	return size


# Коллизия ровно по размеру блока. Тело top_level НЕ масштабируется вместе
# с блоком, поэтому единичный шейп нужно увеличить заранее. Для точных форм
# (клин/тор) масштабируем сам CollisionShape3D.
static func _collision_shape_for_size(shape_name: String, mesh: Mesh, size: Vector3) -> Shape3D:
	var shape := BlockShapes.create_collision_shape(shape_name, mesh)
	if shape is BoxShape3D:
		# 1 см запаса на стыках: визуальные блоки остаются вплотную, а
		# коллизии соседних полов/рельсов больше не образуют невидимые
		# «губы», за которые цепляется передняя часть поезда.
		(shape as BoxShape3D).size = Vector3(
			maxf(size.x - 0.01, 0.02),
			maxf(size.y - 0.01, 0.02),
			maxf(size.z - 0.01, 0.02))
	elif shape is SphereShape3D:
		(shape as SphereShape3D).radius = maxf(maxf(size.x, size.y), size.z) * 0.5
	elif shape is CylinderShape3D:
		var cyl := shape as CylinderShape3D
		cyl.radius = maxf(size.x, size.z) * 0.5
		cyl.height = size.y
	return shape


static func _anchor(block: MeshInstance3D) -> void:
	block.set_meta("anchored", true)

	# Сварная сборка замораживается ЦЕЛИКОМ: у всех её блоков общее тело,
	# заморозить один блок, оставив остальные в воздухе, физически нельзя.
	var weld_body := get_weld_body(block)
	if weld_body != null:
		var members: Array = weld_body.get_meta("weld_blocks", [])
		_release_weld_body(weld_body)
		for b in members:
			if b is MeshInstance3D and is_instance_valid(b):
				b.set_meta("anchored", true)
				_enable_static(b)
		return

	var body = block.get_meta("physics_body") if block.has_meta("physics_body") else null
	if is_instance_valid(body):
		# Freeze exactly where the body stopped, but keep the visual size.
		# global_rotation нельзя: он пересобирает basis и обнуляет масштаб.
		var saved_scale := block.global_transform.basis.get_scale()
		var body_basis := (body as Node3D).global_transform.basis.orthonormalized()
		block.global_transform = Transform3D(_with_scale(body_basis, saved_scale),
				(body as Node3D).global_transform.origin)
		body.queue_free()
	block.remove_meta("physics_body")

	var sync = block.get_meta("physics_sync") if block.has_meta("physics_sync") else null
	if is_instance_valid(sync):
		sync.queue_free()
	block.remove_meta("physics_sync")

	# The block already follows the body transform each tick; when the body
	# is freed the visual keeps its last position. Re-enable static collisions.
	block.set_meta("anchored", true)
	_enable_static(block)


# Отключить статичный коллайдер блока, пока им управляет физика.
static func _disable_static(block: MeshInstance3D) -> void:
	if not is_instance_valid(block):
		return
	for child in block.get_children():
		if child is StaticBody3D:
			child.collision_layer = 0
			child.collision_mask = 0
			child.process_mode = Node.PROCESS_MODE_DISABLED
			child.set_meta("physics_disabled", true)


# Вернуть статичный коллайдер после заморозки/расстёгивания сварки.
static func _enable_static(block: MeshInstance3D) -> void:
	if not is_instance_valid(block):
		return
	var on := is_collidable(block)
	for child in block.get_children():
		if child is StaticBody3D:
			child.collision_layer = 1 if on else 0
			child.collision_mask = 1 if on else 0
			child.process_mode = Node.PROCESS_MODE_INHERIT
			if on:
				child.remove_meta("physics_disabled")
			else:
				child.set_meta("physics_disabled", true)


# ==================== СВАРКА: ОДНО ОБЩЕЕ ТЕЛО ====================
#
# Раньше блоки сваривались Generic6DOFJoint3D с нулевыми пределами. Такие
# шарниры всё равно «дышат» под нагрузкой: тяжёлая сборка слегка изгибалась
# и разъезжалась. Теперь на всю сварную сборку создаётся ОДНО RigidBody3D
# с коллизиями всех блоков, а визуальные блоки жёстко следуют за ним по
# неизменным локальным трансформам. Относительное движение исключено
# полностью.

static func get_weld_body(block: Node) -> RigidBody3D:
	if not is_instance_valid(block):
		return null
	# get_meta без проверки has_meta печатает ошибку на каждый блок, у
	# которого ещё нет сварки, — в консоли это выглядело как «физика
	# сломана». Проверяем ключ явно.
	if not block.has_meta("weld_body"):
		return null
	var b = block.get_meta("weld_body")
	if b is RigidBody3D and is_instance_valid(b):
		return b
	return null


# Сварить набор блоков в одно жёсткое тело. Если какие-то блоки уже были
# сварены (в других сборках), их тела распускаются, а состав объединяется.
static func weld_blocks(blocks: Array) -> RigidBody3D:
	var union: Array = []
	var old_bodies: Array = []
	for raw in blocks:
		if not (raw is MeshInstance3D) or not is_instance_valid(raw):
			continue
		var b := raw as MeshInstance3D
		var wb := get_weld_body(b)
		if wb != null:
			if not old_bodies.has(wb):
				old_bodies.append(wb)
				for m in wb.get_meta("weld_blocks", []):
					if m is MeshInstance3D and is_instance_valid(m) and not union.has(m):
						union.append(m)
		if not union.has(b):
			union.append(b)
	if union.is_empty():
		return null

	# Как Weld в Roblox: сборка остаётся неподвижной, если ХОТЯ БЫ ОДНА
	# её часть Anchored (заякоренная деталь работает как корень, к которому
	# приварено остальное). Подвижна сборка только когда ВСЕ части обычные.
	# Раньше было наоборот: одна Anchored-деталь «размораживала» всю сборку,
	# и модель плавно падала вниз.
	var any_anchored := false
	for b in union:
		if is_anchored(b):
			any_anchored = true
			break

	# Распускаем старые сборки (их блоки остаются там, где стоят сейчас).
	for wb in old_bodies:
		if is_instance_valid(wb):
			_release_weld_body(wb)
	# Убираем и одиночные тела блоков, которые ещё не были сварены.
	for b in union:
		var body = b.get_meta("physics_body") if b.has_meta("physics_body") else null
		if body is RigidBody3D and is_instance_valid(body):
			_detach_sync(b)
			if (body as Node3D).get_parent() != null:
				(body as Node3D).get_parent().remove_child(body)
			body.queue_free()

	var ref: MeshInstance3D = union[0]
	var body := RigidBody3D.new()
	body.name = "WeldBody"
	body.top_level = true
	var any_collide := false
	for b in union:
		if is_collidable(b):
			any_collide = true
			break
	body.collision_layer = 1 if any_collide else 0
	body.collision_mask = 1 if any_collide else 0
	# CCD ВЫКЛЮЧЕН для сварных сборок.
	#
	# continuous_cd работает через motion-cast составного тела. На длинной
	# сварке (поезд, вагон, собранная модель) он на каждом стыке статичных
	# блоков «откатывает» тело назад и снова бросает вперёд: скорость
	# скачет 10 → 0 → 10 каждый тик, и поезд дёргается/делает стантик на
	# каждом стыке рельсов. Без CCD сборка едет по тем же стыкам ровно.
	# Одиночные тела оставляем с CCD: им он нужен от туннелирования.
	body.continuous_cd = false
	body.freeze = any_anchored
	ref.add_child(body)
	# Опорный кадр — трансформ первого блока без масштаба.
	body.global_transform = Transform3D(
			ref.global_transform.basis.orthonormalized(),
			ref.global_transform.origin)

	var total_volume := 0.0
	for b in union:
		var size := _world_size(b)
		total_volume += maxf(size.x * size.y * size.z, 0.01)
		_add_weld_collision(body, b, size)
	body.mass = clampf(total_volume, 0.1, 5000.0)
	# Общий центр вращения сборки — как у модели: габаритный центр, а не
	# центр масс, посчитанный по объёмам. Иначе модель с тяжёлой деталью
	# сбоку при толчке крутилась вокруг этой детали.
	var com := Vector3.ZERO
	for b in union:
		com += body.global_transform.affine_inverse() * (b as Node3D).global_position
	if not union.is_empty():
		com /= float(union.size())
		body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
		body.center_of_mass = com
	body.set_meta("weld_blocks", union)

	for b in union:
		b.set_meta("anchored", body.freeze)
		b.set_meta("weld_body", body)
		b.set_meta("physics_body", body)
		_disable_static(b)
		# Постоянный локальный трансформ: позиция + поворот + масштаб.
		# Именно он делает сварку абсолютно жёсткой.
		var inv: Transform3D = body.global_transform.affine_inverse()
		var lt: Transform3D = inv * (b as Node3D).global_transform
		# Убираем возможный перекос, накопленный старыми версиями поворота:
		# оставляем чистый поворот и масштаб по осям блока.
		lt.basis = _with_scale(lt.basis.orthonormalized(), lt.basis.get_scale())
		var sync := BlockPhysics.new()
		sync.block = b
		sync.body = body
		sync.is_weld_child = true
		sync.local_transform = lt
		b.add_child(sync)
		b.set_meta("physics_sync", sync)
	return body


# Коллизия блока внутри общего тела.
static func _add_weld_collision(body: RigidBody3D, block: MeshInstance3D,
		size: Vector3) -> void:
	if not is_collidable(block):
		return
	var shape_name := str(block.get_meta("type", "Cube"))
	var col_shape := _collision_shape_for_size(shape_name, block.mesh, size)
	var shape := CollisionShape3D.new()
	shape.shape = col_shape
	var local := body.global_transform.affine_inverse() * block.global_transform
	var rot := local.basis.orthonormalized()
	if col_shape is BoxShape3D or col_shape is SphereShape3D \
			or col_shape is CylinderShape3D:
		shape.transform = Transform3D(rot, local.origin)
	else:
		# Точные формы (клин/тор/GapFill) масштабируем самим узлом.
		shape.transform = Transform3D(_with_scale(rot, size), local.origin)
	body.add_child(shape)
	# Запоминаем формы за блоком: по этому списку их можно убрать, когда
	# скрипт выставит can_collide=false (двери поезда).
	shape.set_meta("weld_block_id", block.get_instance_id())
	var shapes: Array = block.get_meta("weld_shapes", [])
	shapes.append(shape)
	block.set_meta("weld_shapes", shapes)


# Снять синхронизацию блока с телом, зафиксировав его текущий трансформ.
static func _detach_sync(block: MeshInstance3D) -> void:
	if not is_instance_valid(block):
		return
	var sync = block.get_meta("physics_sync") if block.has_meta("physics_sync") else null
	var body = block.get_meta("physics_body") if block.has_meta("physics_body") else null
	if sync != null and is_instance_valid(sync) and body is RigidBody3D \
			and is_instance_valid(body):
		if bool(sync.is_weld_child):
			block.global_transform = (body as Node3D).global_transform * sync.local_transform
		else:
			var bs: Basis = (body as Node3D).global_transform.basis.orthonormalized()
			block.global_transform = Transform3D(_with_scale(bs, sync.preserved_scale),
					(body as Node3D).global_transform.origin)
	if sync != null and is_instance_valid(sync):
		sync.queue_free()
	block.remove_meta("physics_sync")
	block.remove_meta("physics_body")


# Распустить сварное тело, оставив блоки на текущих местах (замороженными
# по коллайдерам, но без физического тела).
static func _release_weld_body(body: RigidBody3D) -> void:
	if not is_instance_valid(body):
		return
	var members: Array = body.get_meta("weld_blocks", [])
	for b in members:
		if b is MeshInstance3D and is_instance_valid(b):
			_detach_sync(b)
			b.remove_meta("weld_body")
			b.remove_meta("weld_shapes")
			# Страховка: если новое тело почему-то не будет создано,
			# блок не должен остаться с выключенным статичным коллайдером
			# (иначе сквозь него можно пройти). Вызывающий код при
			# необходимости снова отключит статику.
			_enable_static(b)
	body.set_meta("weld_blocks", [])
	body.collision_layer = 0
	body.collision_mask = 0
	if body.get_parent() != null:
		body.get_parent().remove_child(body)
	body.queue_free()


# Расстегнуть сварку: каждый блок снова становится отдельным телом и
# продолжает падать/двигаться самостоятельно.
static func unweld_blocks(blocks: Array) -> void:
	var bodies: Array = []
	for raw in blocks:
		if not (raw is MeshInstance3D) or not is_instance_valid(raw):
			continue
		var wb := get_weld_body(raw)
		if wb != null and not bodies.has(wb):
			bodies.append(wb)
	for body in bodies:
		if not is_instance_valid(body):
			continue
		var members: Array = body.get_meta("weld_blocks", [])
		_release_weld_body(body)
		for b in members:
			if b is MeshInstance3D and is_instance_valid(b):
				b.set_meta("anchored", false)
				_enable_static(b)
				# При выходе из сцены новые тела не создаём.
				if b.is_inside_tree():
					_unfreeze(b)
