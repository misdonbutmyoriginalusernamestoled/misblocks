extends Object
class_name Units

# ==================== Units.gd ====================
# Единицы измерения для меток редактора (Move / Resize) и панели свойств.
#
# Внутри всё хранится в МЕТРАХ — так работает 3D. Этот модуль переводит
# метры в выбранную пользователем единицу и обратно, а также даёт подпись.

# Доступные единицы (значение = сколько МЕТРОВ в одной единице)
enum Unit { METERS, CENTIMETERS, MILLIMETERS, FEET }

# Текущая единица. Меняется из Settings -> General.
static var current: Unit = Unit.CENTIMETERS

# Сколько метров в одной единице выбранного типа.
static func meters_per_unit(u: Unit = current) -> float:
	match u:
		Unit.METERS:
			return 1.0
		Unit.CENTIMETERS:
			return 0.01
		Unit.MILLIMETERS:
			return 0.001
		Unit.FEET:
			return 0.3048
	return 1.0

# Короткая подпись единицы для UI
static func suffix(u: Unit = current) -> String:
	match u:
		Unit.METERS:
			return "m"
		Unit.CENTIMETERS:
			return "cm"
		Unit.MILLIMETERS:
			return "mm"
		Unit.FEET:
			return "ft"
	return "m"

# Название для списка выбора в Settings
static func display_name(u: Unit) -> String:
	match u:
		Unit.METERS:
			return "Meters"
		Unit.CENTIMETERS:
			return "Centimeters"
		Unit.MILLIMETERS:
			return "Millimeters"
		Unit.FEET:
			return "Feet"
	return "Meters"

# Метры -> число в текущей единице
static func from_meters(meters: float, u: Unit = current) -> float:
	return meters / meters_per_unit(u)

# Число в текущей единице -> метры
static func to_meters(value: float, u: Unit = current) -> float:
	return value * meters_per_unit(u)

# ТОЧНОСТЬ ОТОБРАЖЕНИЯ — 4 знака после запятой.
#
# Компромисс между читаемостью и точностью: 1.5473 cm вместо 1.5, при этом
# строка не разрастается до десятков символов в футах. Хвостовые нули
# убираются, поэтому целые значения остаются короткими ("2", а не "2.0000").
const DECIMALS := 4

# Убирает хвостовые нули: "1.5000" -> "1.5", "2.0000" -> "2".
static func _trim(s: String) -> String:
	if not s.contains("."):
		return s
	s = s.rstrip("0")
	if s.ends_with("."):
		s = s.substr(0, s.length() - 1)
	return s

# Отформатированная строка со знаком: "+150.5 cm"
static func format_signed(meters: float, u: Unit = current) -> String:
	return "%s %s" % [_trim("%+.*f" % [DECIMALS, from_meters(meters, u)]), suffix(u)]

# Отформатированная строка без знака: "1.547 m"
static func format(meters: float, u: Unit = current) -> String:
	return "%s %s" % [_trim("%.*f" % [DECIMALS, from_meters(meters, u)]), suffix(u)]

# Отформатированная строка без единицы: "+150.5"
static func format_number_signed(meters: float, u: Unit = current) -> String:
	return _trim("%+.*f" % [DECIMALS, from_meters(meters, u)])

# Значение шага сетки в текущих единицах, переведённое в метры.
# Нужно для полей, где пользователь вводит шаг уже в СВОИХ единицах.
static func snap_step_to_meters(value: float, u: Unit = current) -> float:
	return to_meters(value, u)

# Все варианты для выпадающего списка (порядок как в Settings)
static func all_units() -> Array:
	return [Unit.FEET, Unit.METERS, Unit.CENTIMETERS, Unit.MILLIMETERS]
