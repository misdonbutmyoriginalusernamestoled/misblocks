extends Node3D
class_name WeldNode

# ==================== WeldNode.gd ====================
# Weld — ЖЁСТКО склеивает блоки/модели. Сваренные части не двигаются друг
# относительно друга вообще: на всю сборку создаётся ОДНО RigidBody3D с
# коллизиями всех блоков (см. BlockPhysics.weld_blocks). Визуальные блоки
# жёстко следуют за общим телом по неизменным локальным трансформам.
#
# Параметры сущности:
#   C0 — опорный блок или модель
#   C1 — блок или модель, которые приваривают к C0
#
# Если C0/C1 указывает на Model, в сборку входят ВСЕ блоки этой модели.
# Сварка «супержёсткая»: никаких шарниров и люфтов, части двигаются как
# единый монолит.

const BlockPhysics = preload("res://BlockPhysics.gd")

var entity: Dictionary = {}
var _gm: Node = null
var _body: RigidBody3D = null
var _blocks: Array = []
var _retry_timer := 0.0


func setup(gm: Node, data: Dictionary) -> void:
	_gm = gm
	apply(data)


func apply(data: Dictionary) -> void:
	entity = data.duplicate(true)
	_rebuild()


func _rebuild() -> void:
	_retry_timer = 0.0
	if _gm == null or not is_instance_valid(_gm):
		return

	# C0/C1 могут указывать как на БЛОК, так и на МОДЕЛЬ. Для модели берём
	# ВСЕ её блоки.
	var blocks_a: Array = _resolve_blocks(str(entity.get("C0", "")))
	var blocks_b: Array = _resolve_blocks(str(entity.get("C1", "")))
	var all_blocks: Array = []
	for b in blocks_a:
		if b != null and is_instance_valid(b) and not all_blocks.has(b):
			all_blocks.append(b)
	for b in blocks_b:
		if b != null and is_instance_valid(b) and not all_blocks.has(b):
			all_blocks.append(b)
	if all_blocks.size() < 2:
		return

	# Если все нужные блоки уже входят в ОДНО живое сварное тело (его
	# создал другой Weld с пересекающимся составом), просто используем его.
	# Раньше два Weld-компонента на одни блоки бесконечно отбирали тело
	# друг у друга: на кадр коллайдеры выключались, и игрок проходил сквозь
	# модель.
	var shared := BlockPhysics.get_weld_body(all_blocks[0])
	if shared != null and _body_has_shapes(shared):
		var all_same := true
		for b in all_blocks:
			if BlockPhysics.get_weld_body(b) != shared:
				all_same = false
				break
		if all_same:
			_body = shared
			_blocks = all_blocks
			return

	# Битое тело (нет коллизий) пересобираем, даже если состав совпадает.
	if _body != null and is_instance_valid(_body) and not _body_has_shapes(_body):
		BlockPhysics.unweld_blocks(_blocks)
		_body = null
		_blocks.clear()

	# Уже собраны в это же тело — ничего не пересоздаём. Сравниваем ВЕСЬ
	# состав: если C1 поменяли на другую модель, первый блок может совпасть,
	# но сборку всё равно нужно перестроить.
	if _body != null and is_instance_valid(_body) \
			and BlockPhysics.get_weld_body(all_blocks[0]) == _body \
			and _blocks.size() == all_blocks.size():
		var same := true
		for b in all_blocks:
			if not _blocks.has(b):
				same = false
				break
		if same:
			return

	# Состав изменился (например, C1 переназначили): сначала честно
	# расстёгиваем старую сборку, иначе weld_blocks подхватил бы её блоки
	# как «уже сваренные» и оставил в новой сборке лишние части.
	if _body != null and is_instance_valid(_body) and not _blocks.is_empty():
		BlockPhysics.unweld_blocks(_blocks)
		_body = null
		_blocks.clear()

	_body = BlockPhysics.weld_blocks(all_blocks)
	_blocks = all_blocks


func _physics_process(delta: float) -> void:
	var alive := _body != null and is_instance_valid(_body) \
			and not _blocks.is_empty() and _body.is_inside_tree()
	if alive:
		# Тело без коллизий = «сварка есть, а физики нет»: сквозь такую
		# модель можно пройти. Проверяем, что формы реально созданы.
		if not _body_has_shapes(_body):
			alive = false
		for b in _blocks:
			if b == null or not is_instance_valid(b):
				alive = false
				break
	if alive:
		return
	_retry_timer -= delta
	if _retry_timer > 0.0:
		return
	_retry_timer = 0.0
	_rebuild()


func _body_has_shapes(body: RigidBody3D) -> bool:
	for c in body.get_children():
		if c is CollisionShape3D and c.shape != null:
			return true
	return false


func _exit_tree() -> void:
	# Weld удалили/выключили: расстёгиваем сборку, чтобы блоки не остались
	# навсегда склеенными невидимым телом. Если блоки уже пересобраны другим
	# Weld'ом, ничего не трогаем.
	if _body != null and is_instance_valid(_body) and not _blocks.is_empty() \
			and is_instance_valid(_blocks[0]) \
			and BlockPhysics.get_weld_body(_blocks[0]) == _body:
		BlockPhysics.unweld_blocks(_blocks)
	_body = null
	_blocks.clear()


# Все блоки, к которым относится ссылка C0/C1. Блок -> он сам; модель/
# папка -> все блоки её поддерева (с учётом вложенных моделей).
func _resolve_blocks(target_id: String) -> Array:
	var out: Array = []
	target_id = target_id.strip_edges()
	# Explorer может хранить сущности с префиксом "E:" — в игровом мире
	# это не id блока, поэтому снимаем его перед поиском.
	if target_id.begins_with("E:"):
		target_id = target_id.substr(2)
	if target_id == "" or _gm == null or not is_instance_valid(_gm):
		return out
	if _gm.has_method("get_block_by_id"):
		var b = _gm.get_block_by_id(target_id)
		if b != null:
			out.append(b)
			return out
	if _gm.has_method("get_entity_member_ids"):
		for bid in _gm.get_entity_member_ids(target_id):
			if not _gm.has_method("get_block_by_id"):
				continue
			var mb = _gm.get_block_by_id(str(bid))
			if mb != null and not out.has(mb):
				out.append(mb)
	return out
