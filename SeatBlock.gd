extends Object
class_name SeatBlock

# ==================== SeatBlock.gd ====================
# Сиденье: блок, на который можно СЕСТЬ. Как Seat в Roblox Studio.
#
# Появление сиденья рядом с блоком настраивается полем «Facing» — стороной,
# к которой приставляется сиденье (как Light.Facing): Top/Bottom/Front/
# Back/Left/Right.
#
# Геометрия: сиденье — сплюснутая коробка толщиной SEAT_THICKNESS, которая
# стоит вертикально у выбранной грани, на высоте сиденья (SEAT_HEIGHT от
# пола). Игрок садится, и его ноги остаются на полу — поэтому высота
# фиксирована, а не «на блоке».

# Размер площадки сиденья по горизонтали
const SEAT_SIZE := 1.0
# Толщина спинки/площадки сиденья
const SEAT_THICKNESS := 0.12
# Высота сиденья от пола: стандартная (0.45 м — как стул)
const SEAT_HEIGHT := 0.45

# Куда смещается сиденье относительно центра блока по каждой грани.
# Возвращает мировой сдвиг: грань + отступ НАРУЖУ, чтобы сиденье стояло
# снаружи блока, а не внутри него.
static func facing_offset(facing: String, block_scale: Vector3) -> Vector3:
	var half := block_scale * 0.5
	var out := SEAT_THICKNESS * 0.5 + 0.005
	match facing:
		"Top":
			return Vector3(0, 0, 0)             # на верхней грани
		"Bottom":
			return Vector3(0, 0, 0)             # снизу — некорректно, fallback
		"Front":
			return Vector3(0, 0, -half.z - out)
		"Back":
			return Vector3(0, 0, half.z + out)
		"Left":
			return Vector3(-half.x - out, 0, 0)
		"Right":
			return Vector3(half.x + out, 0, 0)
	return Vector3(0, 0, -half.z - out)


# Высота центра сиденья относительно центра блока — по выбранной грани.
static func facing_height(facing: String, block_scale: Vector3) -> float:
	match facing:
		"Top":
			# На верхней грани: площадка лежит на поверхности блока
			return block_scale.y * 0.5 + SEAT_THICKNESS * 0.5
		_:
			# Сбоку: сиденье на стандартной высоте от пола, а не от блока
			return 0.0


# Поворот сиденья под направление грани: спинка смотрит В БЛОК,
# сидящий — спиной к блоку.
static func facing_rotation(facing: String) -> Vector3:
	match facing:
		"Front":
			return Vector3(0, PI, 0)
		"Back":
			return Vector3(0, 0, 0)
		"Left":
			return Vector3(0, -PI * 0.5, 0)
		"Right":
			return Vector3(0, PI * 0.5, 0)
	return Vector3(0, 0, 0)


# Позиция, на которую встаёт ИГРОК, севший на это сиденье.
#
# seat_global — мировая позиция сиденья.
# Возвращает точку ВЫСОТЫ СИДЕНЬЯ (плюс небольшой подъём), чтобы
# CharacterBody3D не проваливался сквозь площадку.
static func sitting_position(seat_global: Vector3) -> Vector3:
	return seat_global + Vector3(0, SEAT_THICKNESS * 0.5 + 0.02, 0)
