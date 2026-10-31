extends Node
class_name DayCycle

# ==================== DayCycle.gd ====================
# ПЛАВНЫЙ цикл дня и ночи.
#
# Что делает: непрерывно «двигает» время суток вперёд, и каждый кадр
# пересчитывает положения солнца, небо, туман и ambient под это время.
#
# КАК ЭТО УСТРОЕНО В ПРОЕКТЕ. Вся математика освещения уже есть и
# разложена по двум местам:
#   * Connector.set_time_of_day(hour)          — задаёт время 0..24;
#   * Connector._apply_time_of_day_to_sun()    — ставит солнце по времени;
#   * Atmosphere.night_blend(hour)             — доля ночи 0..1.
# Поэтому новый модуль НЕ дублирует расчёты, а просто вызывает
# set_time_of_day с дробным часом. Плавность получается бесплатно:
# время меняется на малые доли, и все переходы (восход, закат, сумерки)
# идут без скачков.
#
# ВАЖНО ПРО ЧАСТОТУ ПЕРЕСЧЁТА. Connector._refresh_environment_for_time()
# ПЕРЕСОБИРАЕТ окружение только при изменении night_blend больше чем на
# 0.01 — это дорогая операция. Если обновлять каждый кадр, игра начнёт
# лагать. Поэтому здесь есть минимальный интервал обновления
# (UPDATE_INTERVAL), а время при этом всё равно копится непрерывно.

# Длительность полных суток в секундах игрового времени.
# 240 = 4 минуты на день. Классика: сутки проходят быстро, ночную сцену
# видно не «мельком».
const DEFAULT_DAY_LENGTH := 240.0

# Минимальный интервал между пересчётом света, секунды реального времени.
# 0.05 = 20 раз в секунду. Чаще бессмысленно: night_blend всё равно не
# успевает измениться на 0.01, а пересборка окружения дорогая.
const UPDATE_INTERVAL := 0.05

# С какого часа начинается день при старте.
const START_HOUR := 8.0

# --- настройки, которые можно менять извне ---

# Полная длительность суток в секундах. Не гоняем часы с огромной
# скоростью: при day_length <= 0 цикл считается выключенным.
var day_length: float = DEFAULT_DAY_LENGTH

# Текущее время суток в часах: 0.0 .. 24.0.
# float, поэтому время идёт плавно, а не «прыгает» по часам.
var hour: float = START_HOUR

# Пауза: время стоит, но всё остальное работает.
var paused := false

# Направление движения: 1 — вперёд (утро -> ночь), -1 — назад.
var direction := 1.0

# Ссылка на Коннектор: через него применяется свет.
# Тип Node, а не Connector: class_name у Коннектора не объявлен.
var connector: Node = null

# Накопленное время с последнего пересчёта — для UPDATE_INTERVAL.
var _accum := 0.0


func _ready() -> void:
	# Модуль не должен рисоваться, но должен получать _process.
	set_process(true)


# Подключение к миру. Вызывается из Коннектора (редактор) или GameRoot (игра).
func setup(target_node: Node) -> void:
	connector = target_node
	# Сразу применяем стартовое время, чтобы солнце встало на место ещё
	# до первого кадра — иначе первую секунду мир выглядит по-старому.
	_apply_now()
	print("🌅 DayCycle ready: ", hour, "h, day length ", day_length, "s")


func _process(delta: float) -> void:
	if paused or day_length <= 0.0:
		return
	# ПРОДВИЖЕНИЕ ВРЕМЕНИ.
	#
	# Сутки длиной day_length секунд: за delta реального времени время
	# суток растёт на 24 * delta / day_length часов.
	hour += (24.0 / day_length) * delta * direction
	# Заворот через полночь. fmod, а не просто сравнение с 24: dt может
	# быть большим (подгрузка/подвисание), и время перелетит сразу на
	# несколько часов — простое вычитание дало бы отрицательное значение.
	if hour >= 24.0:
		hour = fmod(hour, 24.0)
	elif hour < 0.0:
		hour = 24.0 - fmod(-hour, 24.0)

	# ПЕРЕСЧЁТ СВЕТА НЕ КАЖДЫЙ КАДР — см. комментарий про UPDATE_INTERVAL.
	_accum += delta
	if _accum < UPDATE_INTERVAL:
		return
	_accum = 0.0
	_apply_now()


# Отдаёт текущее время наружу — тому, кто умеет применять свет.
#
# В РЕДАКТОРЕ это Connector (метод apply_time_silent: без печати в лог и
# без записи в проект). В ИГРЕ — GameRoot (его set_time_of_day уже тихий).
#
# Почему не зовём set_time_of_day у Коннектора: там метод печатает строку
# и пишет время в проект. При 20 обновлениях в секунду это забило бы
# консоль и постоянно перезаписывало файл.
func _apply_now() -> void:
	if connector == null or not is_instance_valid(connector):
		return
	if connector.has_method("apply_time_silent"):
		connector.apply_time_silent(hour)
	elif connector.has_method("set_time_of_day"):
		# GameRoot (игра) или старый Коннектор без тихого метода
		connector.set_time_of_day(hour)


# ==================== Публичный API ====================

# Установить время немедленно (например, из UI-ползунка).
func set_hour(h: float) -> void:
	hour = clampf(h, 0.0, 24.0)
	_accum = UPDATE_INTERVAL   # следующий _process сразу применит
	_apply_now()


# Сменить длительность суток. 0 или меньше — цикл останавливается.
func set_day_length(seconds: float) -> void:
	day_length = maxf(seconds, 0.0)
	print("🌅 Day length: ", day_length, "s")


# Пауза/продолжение хода времени.
func set_paused(value: bool) -> void:
	paused = value
	print("🌅 DayCycle paused: ", paused)


# Ускорить время в N раз (полезно для отладки).
# Возвращает новый day_length: 1.0 = никогда не ускоряется.
func speed_multiplier(mult: float) -> void:
	if mult <= 0.0:
		return
	day_length = DEFAULT_DAY_LENGTH / mult


# Доля суток 0..1 — удобно для индикатора в UI.
func day_fraction() -> float:
	return hour / 24.0
