extends Object
class_name Settings

# ==================== Settings.gd ====================
# Глобальные настройки редактора. Хранятся в файле user://settings.cfg и
# переживают перезапуск.
#
# Модуль статический: значения читаются и пишутся без создания экземпляра,
# как в Units.gd. Сохранение — сразу при изменении (файл крошечный).

const CONFIG_PATH := "user://settings.cfg"
const SECTION := "general"

# Показывать счётчик кадров в углу вьюпорта.
static var fps_counter := false

# Плавный цикл дня и ночи: время суток в редакторе идёт само.
# По умолчанию выключено — иначе выставленный вручную час в проекте
# «убегал» бы, и сохранённое время не совпадало с видимым.
static var day_cycle := false

# Длительность полных суток в секундах (при включённом цикле).
static var day_cycle_length := 240.0

# Загружен ли файл. Нужен, чтобы не читать диск повторно и не затирать
# значения по умолчанию, если файла ещё нет.
static var _loaded := false


# Читает настройки с диска. Вызывается один раз при первом обращении.
static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) != OK:
		return                       # файла нет — остаются значения по умолчанию
	fps_counter = bool(cfg.get_value(SECTION, "fps_counter", false))
	day_cycle = bool(cfg.get_value(SECTION, "day_cycle", false))
	day_cycle_length = float(cfg.get_value(SECTION, "day_cycle_length", 240.0))


static func get_fps_counter() -> bool:
	_ensure_loaded()
	return fps_counter


# Включает/выключает счётчик кадров и сохраняет выбор в файл.
static func set_fps_counter(enabled: bool) -> void:
	_ensure_loaded()
	fps_counter = enabled
	var cfg := ConfigFile.new()
	# Перечитываем существующий файл, чтобы не потерять другие ключи
	cfg.load(CONFIG_PATH)
	cfg.set_value(SECTION, "fps_counter", enabled)
	cfg.save(CONFIG_PATH)


# ---- Плавный цикл дня и ночи ----

static func get_day_cycle() -> bool:
	_ensure_loaded()
	return day_cycle


static func set_day_cycle(enabled: bool) -> void:
	_ensure_loaded()
	day_cycle = enabled
	var cfg := ConfigFile.new()
	cfg.load(CONFIG_PATH)
	cfg.set_value(SECTION, "day_cycle", enabled)
	cfg.save(CONFIG_PATH)


static func get_day_cycle_length() -> float:
	_ensure_loaded()
	return day_cycle_length


# Длительность суток в секундах (0 или меньше — цикл не двигается).
static func set_day_cycle_length(seconds: float) -> void:
	_ensure_loaded()
	day_cycle_length = maxf(seconds, 0.0)
	var cfg := ConfigFile.new()
	cfg.load(CONFIG_PATH)
	cfg.set_value(SECTION, "day_cycle_length", day_cycle_length)
	cfg.save(CONFIG_PATH)
