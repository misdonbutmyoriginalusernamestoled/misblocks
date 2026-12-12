extends Node3D
class_name PhysicsMoveNode

# ==================== PhysicsMoveNode.gd ====================
# PhysicsMove — постоянная сила, которая тянет блок (или все блоки модели)
# в заданном направлении.
#
# Параметры сущности:
#   ParentId  — блок или модель, к которой прикреплён компонент
#   LookVector — направление тяги {x,y,z} (или Vector3/Array/"x,y,z")
#   Force      — сила тяги (Ньютоны)
#   Speed      — максимальная скорость вдоль направления (0 = без предела)
#   UseOwnDirection — тяга вдоль локальной -Z блока (CFrame.LookVector)
#   Enabled    — выключатель
#
# Блоки, к которым приложена сила, автоматически «размораживаются»
# (Anchored = false): иначе статичный блок не сдвинулся бы. Если позже
# пользователь/скрипт снова заякорит блок, PhysicsMove его не размораживает
# повторно до следующего применения настроек.

const BlockPhysics = preload("res://BlockPhysics.gd")

var entity: Dictionary = {}
var _gm: Node = null
var _blocks: Array = []
var _prepared: Dictionary = {}
var _entity_id := ""
# Кэш маршрута для FollowRails: центры сегментов Rails и их поворот.
var _rail_points: Array = []
var _rail_yaws: Array = []
var _rail_lens: Array = []
var _rail_timer := 0.0
var _rail_dir_smooth := Vector3.ZERO
var _stuck := {}
var _wall_check_at: Dictionary = {}
var _wall_state: Dictionary = {}


func setup(gm: Node, data: Dictionary) -> void:
	_gm = gm
	apply(data)


func apply(data: Dictionary) -> void:
	entity = data.duplicate(true)
	_entity_id = str(entity.get("Id", ""))
	_prepared.clear()
	_stuck.clear()
	_refresh_blocks()


func _refresh_blocks() -> void:
	_blocks.clear()
	if _gm == null or not is_instance_valid(_gm):
		return
	var parent_id := str(entity.get("ParentId", ""))
	if parent_id == "":
		return
	var direct = _gm.get_block_by_id(parent_id) if _gm.has_method("get_block_by_id") else null
	if direct != null:
		_blocks.append(direct)
		return
	if _gm.has_method("get_entity_member_ids"):
		var ids: Array = _gm.get_entity_member_ids(parent_id)
		for bid in ids:
			var b = _gm.get_block_by_id(str(bid)) if _gm.has_method("get_block_by_id") else null
			if b != null and is_instance_valid(b):
				_blocks.append(b)


# Собрать центры сегментов рельсов (модели с именем Rails). Делается
# периодически, потому что мир может строиться по кадрам.
func _collect_rails() -> void:
	_rail_points.clear()
	_rail_yaws.clear()
	_rail_lens.clear()
	var tree := get_tree()
	if tree == null:
		return
	var scene: Node = tree.current_scene
	if scene == null:
		scene = tree.root
	# 1) Старый путь: в редакторе/сцене модели — это отдельные ноды с именем
	#    Rails, внутри которых лежат меши. В игре блоки строятся ПЛОСКО:
	#    все меши лежат прямо под World и связаны с моделями только через
	#    метаданные (id / parent_id). Поэтому одного обхода нод недостаточно —
	#    иначе FollowRails никогда не находил рельсы в плейтесте.
	var found_nodes := _collect_rail_nodes(scene)
	if found_nodes:
		return
	_collect_rail_blocks(tree.root)


# Ноды-модели Rails (редактор/сцена).
func _collect_rail_nodes(scene: Node) -> bool:
	var found := false
	var stack: Array = [scene]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Node3D and str(n.name) == "Rails":
			var acc := Vector3.ZERO
			var cnt := 0
			var yaw := 0.0
			for c in n.get_children():
				if c is MeshInstance3D:
					acc += (c as Node3D).global_position
					if cnt == 0:
						yaw = (c as Node3D).global_rotation.y
					cnt += 1
			if cnt > 0:
				_rail_points.append(acc / float(cnt))
				_rail_yaws.append(yaw)
				_rail_lens.append(0.0)
				found = true
			continue
		for c in n.get_children():
			stack.append(c)
	return found


# Плоский игровой мир: каждый блок — MeshInstance3D с meta id/parent_id.
# Собираем центры сегментов по родительской сущности с именем Rails.
func _collect_rail_blocks(root: Node) -> void:
	if _gm == null or not is_instance_valid(_gm) or not _gm.has_method("get_entity"):
		return
	# model_id -> {acc, cnt, yaw, area}
	var groups: Dictionary = {}
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D and n.has_meta("id"):
			var pid := str(n.get_meta("parent_id", ""))
			if pid != "":
				var ent: Dictionary = _gm.get_entity(pid)
				if str(ent.get("Name", "")) == "Rails":
					var d: Dictionary = groups.get(pid, {})
					var acc: Vector3 = d.get("acc", Vector3.ZERO)
					var cnt: int = int(d.get("cnt", 0))
					acc += (n as Node3D).global_position
					cnt += 1
					# Yaw берём у самого крупного блока сегмента (основание):
					# боковые стенки и прозрачная крышка имеют тот же поворот,
					# но основание надёжнее определяет направление сегмента.
					var area: float = absf((n as Node3D).global_transform.basis.x.length()) \
							* absf((n as Node3D).global_transform.basis.z.length())
					var best_area: float = float(d.get("area", -1.0))
					var yaw: float = float(d.get("yaw", 0.0))
					var seg_len: float = float(d.get("len", 0.0))
					if area > best_area:
						best_area = area
						yaw = (n as Node3D).global_rotation.y
						var b3: Basis = (n as Node3D).global_transform.basis
						seg_len = Vector2(b3.z.x, b3.z.z).length()
					groups[pid] = {"acc": acc, "cnt": cnt, "yaw": yaw, "area": best_area, "len": seg_len}
		for c in n.get_children():
			stack.append(c)
	for pid in groups:
		var g: Dictionary = groups[pid]
		if int(g.get("cnt", 0)) > 0:
			_rail_points.append((g["acc"] as Vector3) / float(int(g["cnt"])))
			_rail_yaws.append(float(g.get("yaw", 0.0)))
			_rail_lens.append(float(g.get("len", 0.0)))


# Направление вдоль рельса в точке pos.
# Ищем не «ближайший центр» (на стыке он мог оказаться у СЛЕДУЮЩЕГО
# сегмента и резко дёрнуть состав), а ближайшую точку на ОТРЕЗКЕ рельса.
# Знак направления берём по фактической скорости (или по носу тела, если
# состав стоит), чтобы поезд не развернулся на 180° на ровном месте.
func _rail_direction(pos: Vector3) -> Vector3:
	if _rail_points.size() < 2:
		return Vector3.ZERO
	var near := INF
	var ni := 0
	var ntan := Vector3.ZERO
	for i in _rail_points.size():
		var rp: Vector3 = _rail_points[i]
		var yaw: float = float(_rail_yaws[i])
		var tan := Vector3(-sin(yaw), 0.0, -cos(yaw))
		var half := float(_rail_lens[i]) * 0.5 if float(_rail_lens[i]) > 0.0 else 1000.0
		var along := (pos - rp).dot(tan)
		along = clampf(along, -half, half)
		var closest := rp + tan * along
		var d: float = (pos - closest).length_squared()
		if d < near:
			near = d
			ni = i
			ntan = tan
	var tan2 := ntan if ntan.length_squared() > 0.000001 \
			else Vector3(-sin(float(_rail_yaws[ni])), 0.0, -cos(float(_rail_yaws[ni])))
	tan2 = tan2.normalized()
	# Направление движения тела: скорость, иначе — куда смотрит нос.
	var flow := Vector3.ZERO
	for b in _blocks:
		if not is_instance_valid(b):
			continue
		var body = b.get_meta("physics_body", null)
		if body is RigidBody3D and is_instance_valid(body):
			flow = (body as RigidBody3D).linear_velocity
			if Vector2(flow.x, flow.z).length() < 0.5:
				flow = -(body as Node3D).global_transform.basis.z
			break
	var dir := tan2
	if Vector2(flow.x, flow.z).dot(Vector2(tan2.x, tan2.z)) < 0.0:
		dir = -tan2
	# Сглаживание, чтобы на стыке двух сегментов тяга не дёргалась на 10°.
	if _rail_dir_smooth.length_squared() > 0.000001 \
			and dir.dot(_rail_dir_smooth) > 0.0:
		dir = _rail_dir_smooth.lerp(dir, 0.25).normalized()
	_rail_dir_smooth = dir
	return dir


func _apply_anti_stuck(body: RigidBody3D, dir: Vector3, force: float, speed: float, delta: float, body_key: int) -> void:
	if absf(force) < 0.001 or speed <= 0.1:
		_stuck.erase(body_key)
		return
	var state: Dictionary = _stuck.get(body_key, {"time": 0.0, "ref_y": body.global_position.y})
	var sign := 1.0 if force > 0.0 else -1.0
	var progress := body.linear_velocity.dot(dir) * sign
	if progress >= speed * 0.25:
		state["time"] = 0.0
		state["ref_y"] = body.global_position.y
		_stuck[body_key] = state
		return
	state["time"] = float(state.get("time", 0.0)) + delta
	if float(state["time"]) < 0.18:
		_stuck[body_key] = state
		return
	var ref_y := float(state.get("ref_y", body.global_position.y))
	var lift := ref_y - body.global_position.y
	if lift > 0.0 and lift < 0.75:
		var p := body.global_position
		p.y = ref_y
		body.global_position = p
		if body.linear_velocity.y < 0.0:
			body.linear_velocity.y = 0.0
	var impulse := clampf(absf(force) * delta * 0.9, 0.0, 90.0)
	body.apply_central_impulse(dir * (impulse * sign))
	body.angular_velocity = Vector3(body.angular_velocity.x * 0.5, body.angular_velocity.y, body.angular_velocity.z * 0.5)
	_stuck[body_key] = state


func _physics_process(_delta: float) -> void:
	if not bool(entity.get("Enabled", true)):
		return
	# В мультиплеере движением транспорта управляет хост: его трансформы
	# приходят через block_state. Локальная симуляция у гостя спорит с ними
	# (поезд дёргается, останавливается и едет назад) и грузит физику.
	if NetworkManager != null and NetworkManager.is_networked() and not NetworkManager.is_host:
		return
	var use_own := bool(entity.get("UseOwnDirection", false))
	var dir := _as_vec3(entity.get("LookVector", {"x": 0, "y": 1, "z": 0}))
	# LookVector — обычный 3D-вектор тяги (как VectorForce.Force в Roblox):
	# можно задать сразу X и Z, вектор нормализуется здесь.
	if dir.length_squared() < 0.000001:
		if not use_own:
			return
		dir = Vector3.ZERO
	else:
		dir = dir.normalized()
	# Force может быть отрицательной — это тормоз/реверс (тяга против
	# LookVector). Раньше значение зажималось до 0, и скрипты не могли
	# тормозить поезд (`pm.force = -2600` игнорировался).
	# FollowRails: ведём состав по центрам сегментов Rails и доворачиваем
	# корпус по пути. Это убирает «прыжки»/опрокидывание жёсткой сварки на
	# изогнутых рельсах: движение остаётся физическим (сила/скорость тела),
	# но направление берётся из маршрута, а не из контакта со стыками.
	var follow_align := false
	if bool(entity.get("FollowRails", false)):
		_rail_timer -= _delta
		if _rail_timer <= 0.0:
			_rail_timer = 1.0
			_collect_rails()
		var rpos := (self as Node3D).global_position
		for b in _blocks:
			if is_instance_valid(b):
				rpos = (b as Node3D).global_position
				break
		var rdir := _rail_direction(rpos)
		if rdir.length_squared() > 0.000001:
			dir = rdir
			use_own = false
			# В режиме рельсов корпус ОБЯЗАН доворачиваться по пути, иначе
			# сила ведёт вагон по кривой, а сам он остаётся повёрнутым прямо
			# и едет боком. Включаем доворот не требуя отдельного флага.
			follow_align = true
	var force := float(entity.get("Force", 50.0))
	var speed := maxf(0.0, float(entity.get("Speed", 10.0)))
	var keep_upright := bool(entity.get("KeepUpright", true)) \
			or bool(entity.get("FollowRails", false)) \
			or bool(entity.get("AlignToDirection", false))
	if not keep_upright and _gm != null and _gm.has_method("get_entity"):
		var parent_ent = _gm.get_entity(str(entity.get("ParentId", "")))
		if parent_ent is Dictionary:
			var parent_name := str((parent_ent as Dictionary).get("Name", "")).to_lower()
			if parent_name.contains("train") or parent_name.contains("engine") \
					or parent_name.contains("wagon") or parent_name.contains("carriage") \
					or parent_name.contains("locomotive") or parent_name.contains("поезд"):
				keep_upright = true
	# Сварная сборка имеет ОДНО тело на много блоков: силу нельзя прикладывать
	# по разу на каждый визуальный блок, иначе сборка разгоняется в N раз.
	var seen_bodies := {}
	for b in _blocks:
		if not is_instance_valid(b):
			continue
		var key: int = b.get_instance_id()
		if not _prepared.has(key):
			if BlockPhysics.is_anchored(b):
				BlockPhysics.set_anchored(b, false)
			_prepared[key] = true
		var body = b.get_meta("physics_body", null)
		if body is RigidBody3D and is_instance_valid(body):
			var body_key: int = (body as Object).get_instance_id()
			if seen_bodies.has(body_key):
				continue
			seen_bodies[body_key] = true
			# Тело под постоянной тягой не должно засыпать: на стыке оно
			# может на миг остановиться, уснуть и больше не отреагировать
			# на силу. Тогда поезд «застревает» на первом же стыке.
			(body as RigidBody3D).can_sleep = false
			(body as RigidBody3D).sleeping = false
			var body3d := body as RigidBody3D
			# Поезд не должен кувыркаться от микровыступов на рельсах:
			# блокируем крен и тангаж, оставляя свободным поворот по Y.
			if keep_upright:
				body3d.axis_lock_angular_x = true
				body3d.axis_lock_angular_z = true
				body3d.angular_damp = maxf(body3d.angular_damp, 8.0)
				body3d.angular_velocity = Vector3(0.0, body3d.angular_velocity.y, 0.0)
				# Материал без отскока: микровыступы на рельсах больше не
				# подбрасывают состав вверх.
				if not body3d.has_meta("train_stable"):
					var mat := PhysicsMaterial.new()
					# Низкое трение: передняя часть скользит по стыкам пола,
					# а не упирается в них и не переворачивает состав.
					mat.friction = 0.08
					mat.bounce = 0.0
					mat.rough = false
					mat.absorbent = true
					body3d.physics_material_override = mat
					body3d.linear_damp = maxf(body3d.linear_damp, 0.2)
					body3d.set_meta("train_stable", true)
			# Метка «этим телом управляет PhysicsMove». Игрок не толкает
			# такой транспорт (см. Player._push_rigid_bodies), иначе состав
			# можно сдвинуть/опрокинуть персонажем.
			body3d.set_meta("physics_move", true)
			# AntiGravity: движимое тело не падает на рельсы/пол. Иначе
			# поезд ложится днищем на рельсы, трение и толчки от рельсов
			# закручивают длинную сварку — состав «складывается» и едет
			# на боку. С выключенной гравитацией тяга остаётся строго
			# вдоль LookVector, без паразитного крутящего момента.
			body3d.gravity_scale = 0.0 if bool(entity.get("AntiGravity", false)) else 1.0
			# IgnoreWorld: тело не сталкивается с миром (рельсы, декорации),
			# но остаётся твёрдым для игроков (слой 1, маска 0). Длинный
			# состав не цепляет стыки рельсов и не «взбирается» на них.
			if bool(entity.get("IgnoreWorld", false)):
				body3d.collision_mask = 0
				body3d.set_meta("ignore_world", true)
			else:
				body3d.collision_mask = 1
				body3d.set_meta("ignore_world", false)
			var use_dir := dir
			if use_own:
				# Roblox-стиль: тяга вдоль «носа» самого тела (CFrame.LookVector).
				# Куда повёрнут блок — туда и едет; диагональ получается просто
				# поворотом блока, без осей X/Z в свойствах.
				var own: Vector3 = -(body as Node3D).global_transform.basis.z
				if own.length_squared() > 0.000001:
					use_dir = own.normalized()
			# AlignToDirection: доворачивает корпус по направлению тяги.
			# Нужно поезду, который едет по маршруту через LookVector: без
			# этого на повороте состав едет боком (тяга центральная, момент
			# не создаётся). Крен/тангаж гасим — вагон остаётся ровным.
			if follow_align or bool(entity.get("AlignToDirection", false)):
				var want_yaw := atan2(-use_dir.x, -use_dir.z)
				var cb: Basis = (body as Node3D).global_transform.basis
				var cur_yaw := atan2(cb.z.x, cb.z.z)
				var dyaw := wrapf(want_yaw - cur_yaw, -PI, PI)
				body3d.angular_velocity = Vector3(
					0.0, clampf(dyaw * 6.0, -2.5, 2.5), 0.0)
			_apply_anti_stuck(body3d, use_dir, force, speed, _delta, body_key)
			# Автоторможение перед стеной: луч на высоте кузова не цепляет
			# пол/рельсы, но видит препятствие впереди.
			var wall_ahead := bool(_wall_state.get(body_key, false))
			if keep_upright and speed > 0.5 and use_dir.length_squared() > 0.001:
				var now_ms := Time.get_ticks_msec()
				if now_ms >= int(_wall_check_at.get(body_key, 0)):
					_wall_check_at[body_key] = now_ms + 120
					var space := body3d.get_world_3d().direct_space_state
					if space != null:
						var from := body3d.global_position + Vector3.UP * 0.7
						var forward := use_dir.normalized()
						var look := clampf(speed * 0.9 + 0.8, 1.2, 8.0)
						var query := PhysicsRayQueryParameters3D.new()
						query.from = from
						query.to = from + forward * look
						query.collision_mask = 1
						query.exclude = [body3d.get_rid()]
						var hit := space.intersect_ray(query)
						wall_ahead = false
						if not hit.is_empty():
							var hit_normal: Vector3 = hit.get("normal", Vector3.UP)
							var hit_collider = hit.get("collider")
							var other_mover := hit_collider is Node and (hit_collider as Node).has_meta("physics_move")
							if hit_normal.y < 0.5 and not other_mover:
								wall_ahead = true
						_wall_state[body_key] = wall_ahead
			if force != 0.0:
				body.apply_central_force(use_dir * force)
			if speed > 0.0:
				var v: Vector3 = body.linear_velocity
				var along := v.dot(use_dir)
				if along > speed:
					body.linear_velocity = v - use_dir * (along - speed)
				elif along < -speed:
					body.linear_velocity = v + use_dir * (-speed - along)
				# На рельсах ограничиваем ПОЛНУЮ горизонтальную скорость, а не
				# только проекцию на тягу: на повороте старая боковая скорость
				# иначе суммировалась с новой и состав разгонялся до 30 м/с.
				if bool(entity.get("FollowRails", false)):
					var v2: Vector3 = body.linear_velocity
					var horiz := Vector3(v2.x, 0.0, v2.z)
					if horiz.length() > speed:
						horiz = horiz.normalized() * speed
						body.linear_velocity = Vector3(horiz.x, v2.y, horiz.z)
			# Микровыступ не должен подбрасывать вагон: гасим только
			# положительную вертикальную скорость, не мешая падению.
			if keep_upright:
				var v3: Vector3 = body3d.linear_velocity
				var along3 := v3.dot(use_dir)
				if wall_ahead and along3 > 0.0:
					body3d.linear_velocity = v3 - use_dir * minf(along3, 35.0 * _delta)
				elif force == 0.0:
					var damp := exp(-_delta * 1.6)
					body3d.linear_velocity = Vector3(v3.x * damp, v3.y, v3.z * damp)
				elif force * along3 < 0.0:
					# Усиливаем тормозной импульс скрипта: состав встаёт
					# раньше и не доезжает до стены.
					var brake := minf(absf(along3), (10.0 + absf(along3) * 2.0) * _delta)
					body3d.linear_velocity = v3 - use_dir * signf(along3) * brake
			if keep_upright:
				var vy: float = body3d.linear_velocity.y
				if vy > 0.01:
					body3d.linear_velocity.y = vy * 0.25

# Текущая скорость сборки вдоль направления тяги (со знаком: минус — едет
# назад). Скрипты используют это как `physicsmove.speed`.
func current_speed() -> float:
	var use_own := bool(entity.get("UseOwnDirection", false))
	var dir := _as_vec3(entity.get("LookVector", {"x": 0, "y": 1, "z": 0}))
	if dir.length_squared() > 0.000001:
		dir = dir.normalized()
	for b in _blocks:
		if not is_instance_valid(b):
			continue
		var body = b.get_meta("physics_body", null)
		if body is RigidBody3D and is_instance_valid(body):
			var use_dir := dir
			if use_own:
				var own: Vector3 = -(body as Node3D).global_transform.basis.z
				if own.length_squared() > 0.000001:
					use_dir = own.normalized()
			if use_dir.length_squared() < 0.000001:
				return 0.0
			return (body as RigidBody3D).linear_velocity.dot(use_dir)
	return 0.0


# Первое физическое тело сборки (у сварки одно тело на много блоков).
func _first_body() -> RigidBody3D:
	for b in _blocks:
		if not is_instance_valid(b):
			continue
		var body = b.get_meta("physics_body", null)
		if body is RigidBody3D and is_instance_valid(body):
			return body
	return null


# Текущее направление «носа» в мировых координатах: локальная -Z тела.
# Это НЕ LookVector (заданная тяга), а фактический поворот корпуса сейчас.
func get_forward_direction() -> Vector3:
	var body := _first_body()
	if body != null:
		var fwd: Vector3 = -body.global_transform.basis.z
		if fwd.length_squared() > 0.000001:
			return fwd.normalized()
	return Vector3(0, 0, -1)


# Текущая локальная ось X тела в мировых координатах (правая сторона).
func get_right_direction() -> Vector3:
	var body := _first_body()
	if body != null:
		var right: Vector3 = body.global_transform.basis.x
		if right.length_squared() > 0.000001:
			return right.normalized()
	return Vector3(1, 0, 0)


static func _as_vec3(value) -> Vector3:
	if value is Vector3:
		return value
	if value is Dictionary:
		return Vector3(
			float(value.get("x", value.get("X", 0.0))),
			float(value.get("y", value.get("Y", 1.0))),
			float(value.get("z", value.get("Z", 0.0)))
		)
	if value is Array and value.size() >= 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	if value is String:
		var parts: PackedStringArray = value.split(",", false)
		if parts.size() >= 3:
			return Vector3(float(parts[0]), float(parts[1]), float(parts[2]))
	return Vector3(0, 1, 0)
