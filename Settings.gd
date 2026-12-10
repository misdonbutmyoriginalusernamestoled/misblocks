extends Object
class_name Settings

# ==================== Settings.gd ====================
# Глобальные настройки редактора. Хранятся в файле user://settings.cfg и
# переживают перезапуск.
#
# Модуль статический: значения читаются и пишутся без создания экземпляра,
# как в Units.gd. Сохранение — сразу при изменении (файл крошечный).

const SECTION := "general"

# Единый файл настроек для Godot и экспортированного приложения.
# Snap-Godot имеет другой HOME/user://, поэтому используем реальный HOME.
static func _path() -> String:
	if OS.get_name() != "Linux":
		return OS.get_config_dir().path_join("MisBlocks").path_join("settings.cfg")
	var home := OS.get_environment("SNAP_REAL_HOME")
	if home == "":
		home = OS.get_environment("HOME")
	var snap_at := home.find("/snap/")
	if snap_at >= 0:
		home = home.substr(0, snap_at)
	if home == "":
		home = OS.get_environment("USER")
		if home != "":
			home = "/home/" + home
	if home == "":
		return OS.get_config_dir().path_join("MisBlocks").path_join("settings.cfg")
	# Видимая папка, а не ~/.config: snap не видит скрытые каталоги в HOME.
	return home.path_join("MisBlocks").path_join("settings.cfg")


static func _ensure_dir() -> void:
	DirAccess.make_dir_recursive_absolute(_path().get_base_dir())

# Показывать счётчик кадров в углу вьюпорта.
static var fps_counter := false

# Показывать активность игры в Discord (Rich Presence). Работает только
# в игровом клиенте; в редакторе и headless ничего не запускается.
static var discord_presence := true

# Тени от солнца. Как в классическом Roblox: мягкие тени дают объём,
# но их можно выключить для ровного «плоского» освещения и производительности.
static var shadows_enabled := true

# Плавный цикл дня и ночи: время суток в редакторе идёт само.
# По умолчанию выключено — иначе выставленный вручную час в проекте
# «убегал» бы, и сохранённое время не совпадало с видимым.
static var day_cycle := false

# Длительность полных суток в секундах (при включённом цикле).
static var day_cycle_length := 240.0

# Общая громкость, 0.0 … 1.0. Применяется к шине Master.
static var master_volume := 1.0

# Чувствительность камеры в игре: множитель к базовой скорости мыши.
# 1.0 — как раньше, меньше — медленнее, больше — быстрее.
static var camera_sensitivity := 1.0
# Инверсия горизонтальной и вертикальной осей обзора.
static var camera_invert_x := false
static var camera_invert_y := false

const CAMERA_SENSITIVITY_MIN := 0.1
const CAMERA_SENSITIVITY_MAX := 3.0

# Принятие Terms of Service в игровом клиенте (показывается один раз).
# Версия в файле: если текст правил обновится, можно поднять TERMS_VERSION,
# и согласие будет запрошено снова.
const TERMS_VERSION := 1
static var terms_accepted := false

# Масштаб интерфейса — ИТОГОВЫЙ относительно исходного 100%; -1 — авто по DPI.
const UI_SCALE_AUTO := -1.0
static var ui_scale := 1.0

# Тема интерфейса редактора.
static var editor_theme := "dark"

# Базовое (дизайнерское) разрешение интерфейса. В этих координатах строятся
# все панели; масштаб накладывает движок через content_scale_factor, поэтому
# шрифты и иконки перерисовываются в нужном размере, а не растягиваются.
const DESIGN_SIZE := Vector2i(1152, 640)
const BASE_DPI := 96.0


# Загружен ли файл. Нужен, чтобы не читать диск повторно и не затирать
# значения по умолчанию, если файла ещё нет.
static var _loaded := false


# Читает настройки с диска. Вызывается один раз при первом обращении.
static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_ensure_dir()
	var cfg := ConfigFile.new()
	if cfg.load(_path()) != OK:
		# Первый запуск общего файла: переносим старые настройки из user://,
		# но ui_scale НЕ переносим — иначе экспорт и Godot снова разойдутся.
		var old := ConfigFile.new()
		if old.load("user://settings.cfg") == OK:
			fps_counter = bool(old.get_value(SECTION, "fps_counter", false))
			discord_presence = bool(old.get_value(SECTION, "discord_presence", true))
			day_cycle = bool(old.get_value(SECTION, "day_cycle", false))
			shadows_enabled = bool(old.get_value(SECTION, "shadows_enabled", true))
			day_cycle_length = float(old.get_value(SECTION, "day_cycle_length", 240.0))
			master_volume = clampf(float(old.get_value(SECTION, "master_volume", 1.0)), 0.0, 1.0)
			camera_sensitivity = clampf(float(old.get_value(
					SECTION, "camera_sensitivity", 1.0)),
					CAMERA_SENSITIVITY_MIN, CAMERA_SENSITIVITY_MAX)
			camera_invert_x = bool(old.get_value(SECTION, "camera_invert_x", false))
			camera_invert_y = bool(old.get_value(SECTION, "camera_invert_y", false))
		ui_scale = 1.0
		apply_audio()
		return
	fps_counter = bool(cfg.get_value(SECTION, "fps_counter", false))
	discord_presence = bool(cfg.get_value(SECTION, "discord_presence", true))
	day_cycle = bool(cfg.get_value(SECTION, "day_cycle", false))
	shadows_enabled = bool(cfg.get_value(SECTION, "shadows_enabled", true))
	day_cycle_length = float(cfg.get_value(SECTION, "day_cycle_length", 240.0))
	editor_theme = str(cfg.get_value(SECTION, "editor_theme", "dark"))
	master_volume = clampf(float(cfg.get_value(SECTION, "master_volume", 1.0)), 0.0, 1.0)
	camera_sensitivity = clampf(float(cfg.get_value(
			SECTION, "camera_sensitivity", 1.0)),
			CAMERA_SENSITIVITY_MIN, CAMERA_SENSITIVITY_MAX)
	camera_invert_x = bool(cfg.get_value(SECTION, "camera_invert_x", false))
	camera_invert_y = bool(cfg.get_value(SECTION, "camera_invert_y", false))
	terms_accepted = bool(cfg.get_value(SECTION, "terms_accepted", false)) \
			and int(cfg.get_value(SECTION, "terms_version", 0)) >= TERMS_VERSION
	var saved_ui_scale := float(cfg.get_value(SECTION, "ui_scale", 1.0))
	if saved_ui_scale < 0.0:
		ui_scale = UI_SCALE_AUTO
	else:
		ui_scale = clampf(maxf(saved_ui_scale, 1.0), 1.0, 2.5)
	apply_theme()
	# Одноразовая миграция Windows: старые версии сохраняли сюда авто-масштаб
	# по DPI (125–200%), из-за чего после исправления интерфейс оставался
	# огромным. Сбрасываем такое значение к 100%, но только один раз — если
	# игрок потом сам выберет масштаб, он сохранится как обычно.
	if OS.get_name() == "Windows" and not bool(cfg.get_value(SECTION, "ui_scale_windows_v2", false)):
		ui_scale = 1.0
		cfg.set_value(SECTION, "ui_scale", 1.0)
		cfg.set_value(SECTION, "ui_scale_windows_v2", true)
		cfg.save(_path())
	apply_audio()


# ---- Звук ----

static func get_master_volume() -> float:
	_ensure_loaded()
	return master_volume


static func set_master_volume(value: float) -> void:
	_ensure_loaded()
	master_volume = clampf(value, 0.0, 1.0)
	apply_audio()
	var cfg := ConfigFile.new()
	cfg.load(_path())
	cfg.set_value(SECTION, "master_volume", master_volume)
	cfg.save(_path())


# ---- Камера ----

static func get_camera_sensitivity() -> float:
	_ensure_loaded()
	return camera_sensitivity


static func set_camera_sensitivity(value: float) -> void:
	_ensure_loaded()
	camera_sensitivity = clampf(value, CAMERA_SENSITIVITY_MIN, CAMERA_SENSITIVITY_MAX)
	var cfg := ConfigFile.new()
	cfg.load(_path())
	cfg.set_value(SECTION, "camera_sensitivity", camera_sensitivity)
	cfg.save(_path())


static func get_camera_invert_x() -> bool:
	_ensure_loaded()
	return camera_invert_x


static func set_camera_invert_x(enabled: bool) -> void:
	_ensure_loaded()
	camera_invert_x = enabled
	var cfg := ConfigFile.new()
	cfg.load(_path())
	cfg.set_value(SECTION, "camera_invert_x", enabled)
	cfg.save(_path())


static func get_camera_invert_y() -> bool:
	_ensure_loaded()
	return camera_invert_y


static func set_camera_invert_y(enabled: bool) -> void:
	_ensure_loaded()
	camera_invert_y = enabled
	var cfg := ConfigFile.new()
	cfg.load(_path())
	cfg.set_value(SECTION, "camera_invert_y", enabled)
	cfg.save(_path())


# ---- Terms of Service ----

static func has_accepted_terms() -> bool:
	_ensure_loaded()
	return terms_accepted


static func accept_terms() -> void:
	_ensure_loaded()
	terms_accepted = true
	var cfg := ConfigFile.new()
	cfg.load(_path())
	cfg.set_value(SECTION, "terms_accepted", true)
	cfg.set_value(SECTION, "terms_version", TERMS_VERSION)
	cfg.save(_path())


# Громкость в AudioServer: линейная доля -> децибелы. 0 выключает шину.
static func apply_audio() -> void:
	var bus := AudioServer.get_bus_index("Master")
	if bus < 0:
		return
	AudioServer.set_bus_mute(bus, master_volume <= 0.001)
	AudioServer.set_bus_volume_db(bus, linear_to_db(maxf(master_volume, 0.001)))


# ---- Масштаб интерфейса ----

# Встроенные подокна (по умолчанию так) рисуются внутри главного окна и
# наследуют его масштаб. Их нельзя масштабировать ещё раз — иначе меню и
# окна становятся вдвое крупнее интерфейса.
static func uses_embedded_subwindows() -> bool:
	return bool(ProjectSettings.get_setting(
			"display/window/subwindows/embed_subwindows", true))


# На этих платформах оконные единицы — ЛОГИЧЕСКИЕ, а композитор сам умножает
# окно на системный масштаб. Под Wayland screen_get_scale округляет дробный
# масштаб вверх (150% -> 2.0), поэтому делить на него нельзя: окно получается
# на четверть меньше нужного, а кадр композитор потом растягивает — мелко и
# мыльно. На X11/Windows единицы физические, там масштаб нужно угадывать по DPI.
static func compositor_scales_window() -> bool:
	var ds := DisplayServer.get_name()
	return ds == "Wayland" or ds == "macOS" or ds == "Android"


static func get_display_scale() -> float:
	# Windows: окно и координаты Godot уже физические, делить на системный
	# scale нельзя — иначе окно становится меньше, а UI кажется крупнее.
	if OS.get_name() == "Windows":
		return 1.0
	if compositor_scales_window():
		return 1.0
	var screen := DisplayServer.window_get_current_screen()
	var s := float(DisplayServer.screen_get_scale(screen))
	if s <= 0.0 or is_nan(s):
		return 1.0
	return maxf(s, 1.0)


# Авто-масштаб: подбирается под DPI монитора.
# 96 dpi -> 100%, 144 dpi -> 150%, 192 dpi и выше -> 200%.
# Там, где окно масштабирует композитор (Wayland), DPI уже учтён системой:
# добавлять его второй раз нельзя, поэтому базовый масштаб — 100%.
static func default_ui_scale() -> float:
	# Windows — DPI-aware приложение: окно задаётся в физических пикселях,
	# поэтому на экране 150–200% окно 1152x640 выглядит крошечным, а текст
	# нечитаемым. screen_get_scale на Windows не всегда достоверен, поэтому
	# берём максимум из него и DPI/96. Раньше здесь принудительно стояло 1.0
	# (борьба с двойным масштабом, которого уже нет) — из-за этого клиент
	# открывался «в неполном окне».
	if compositor_scales_window():
		return 1.0
	var screen := DisplayServer.window_get_current_screen()
	var guess := get_display_scale()
	var screen_scale := float(DisplayServer.screen_get_scale(screen))
	if screen_scale > 0.0 and not is_nan(screen_scale):
		guess = maxf(guess, screen_scale)
	var dpi := float(DisplayServer.screen_get_dpi(screen))
	if dpi > 0.0:
		guess = maxf(guess, dpi / BASE_DPI)
	# Крупнее 200% окно уже не помещается на ноутбучных 4K-экранах.
	guess = clampf(guess, 1.0, 2.0)
	# Округляем до 25%, чтобы не было случайных 133% и «пляшущих» шрифтов.
	return roundf(guess * 4.0) / 4.0


static func get_ui_scale() -> float:
	_ensure_loaded()
	if ui_scale < 0.0:
		return default_ui_scale()
	# Меньше 100% интерфейс пришлось бы уменьшать готовой картинкой —
	# это и даёт «мыло». Дизайнерские 1152x640 и так помещаются на любой
	# актуальный экран, поэтому снизу ограничиваем единицей.
	return clampf(ui_scale, 1.0, 2.5)


# Масштаб для ручных расчётов (попапы, нативные окна). Основной UI
# масштабируется движком и остаётся в координатах DESIGN_SIZE.
static func get_ui_content_scale() -> float:
	return get_ui_scale()


static func set_ui_scale(value: float) -> void:
	_ensure_loaded()
	ui_scale = UI_SCALE_AUTO if value < 0.0 else clampf(maxf(value, 1.0), 1.0, 2.5)
	var cfg := ConfigFile.new()
	cfg.load(_path())
	cfg.set_value(SECTION, "ui_scale", ui_scale)
	cfg.save(_path())


static func get_editor_theme() -> String:
	_ensure_loaded()
	return editor_theme


static func set_editor_theme(value: String) -> void:
	_ensure_loaded()
	editor_theme = value
	var cfg := ConfigFile.new()
	cfg.load(_path())
	cfg.set_value(SECTION, "editor_theme", editor_theme)
	cfg.save(_path())
	apply_theme()


static func apply_theme() -> void:
	_ensure_loaded()
	var ss = load("res://Stylesheet.gd")
	if ss != null and ss.has_method("apply_theme"):
		ss.apply_theme(editor_theme)


# Размер окна в единицах DisplayServer для дизайнерского размера base.
# На Wayland единицы логические, но композитор сам добавляет системный
# масштаб, поэтому делить не нужно (get_display_scale() там равен 1).
# На X11/Windows/при дробном XWayland единицы физические — окно растёт до
# base * ui_scale.
static func window_size_for(base: Vector2i, scale: float) -> Vector2i:
	var os_scale := get_display_scale()
	return Vector2i(
			maxi(1, roundi(base.x * clampf(scale, 0.5, 3.0) / os_scale)),
			maxi(1, roundi(base.y * clampf(scale, 0.5, 3.0) / os_scale)))


# Целевой размер окна при текущем масштабе: окно растёт вместе с UI, чтобы
# заголовки, Properties и тулбар не обрезались.
static func target_window_size(scale: float) -> Vector2i:
	var target := window_size_for(DESIGN_SIZE, scale)
	var usable := DisplayServer.screen_get_usable_rect(
			DisplayServer.window_get_current_screen())
	var max_size := Vector2i(int(usable.size.x * 0.9), int(usable.size.y * 0.9))
	target.x = mini(target.x, max_size.x)
	target.y = mini(target.y, max_size.y)
	return target


# Масштаб UI задаётся множителем контента при выключенном stretch (так
# рекомендует делать сам Godot для приложений). Контент остаётся в
# координатах DESIGN_SIZE, движок сам рисует его в физическом разрешении:
# шрифты перерисовываются (oversampling), картинка не мылится.
static func apply_window_scale(scale: float) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return
	var win := tree.root
	var s := clampf(scale, 0.5, 3.0)
	var os_scale := get_display_scale()
	win.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	win.content_scale_size = Vector2i.ZERO
	# На Wayland масштаб композитора уже учтён в логических единицах окна
	# (get_display_scale() там 1), поэтому множитель контента равен ui_scale.
	# На X11 окно физическое и делится на масштаб экрана (обычно 1).
	win.content_scale_factor = clampf(s / os_scale, 0.5, 3.0)
	win.min_size = window_size_for(Vector2i(DESIGN_SIZE.x / 2, DESIGN_SIZE.y / 2), s)
	if win.mode != Window.MODE_WINDOWED:
		return
	var target := target_window_size(s)
	# Защита от нулевого/крошечного рабочего стола (RDP, кривой драйвер):
	# не сжимаем окно ниже минимального, иначе оно выглядит как «не открылось».
	var min_target := window_size_for(Vector2i(DESIGN_SIZE.x / 2, DESIGN_SIZE.y / 2), s)
	if target.x < min_target.x or target.y < min_target.y:
		target = Vector2i(maxi(target.x, min_target.x), maxi(target.y, min_target.y))
	DisplayServer.window_set_size(target)
	var usable := DisplayServer.screen_get_usable_rect(
			DisplayServer.window_get_current_screen())
	DisplayServer.window_set_position(
			usable.position + (usable.size - target) / 2)


static func get_fps_counter() -> bool:
	_ensure_loaded()
	return fps_counter


# Включает/выключает счётчик кадров и сохраняет выбор в файл.
static func set_fps_counter(enabled: bool) -> void:
	_ensure_loaded()
	fps_counter = enabled
	var cfg := ConfigFile.new()
	# Перечитываем существующий файл, чтобы не потерять другие ключи
	cfg.load(_path())
	cfg.set_value(SECTION, "fps_counter", enabled)
	cfg.save(_path())


# ---- Discord Rich Presence ----

static func get_discord_presence() -> bool:
	_ensure_loaded()
	return discord_presence


static func set_discord_presence(enabled: bool) -> void:
	_ensure_loaded()
	discord_presence = enabled
	var cfg := ConfigFile.new()
	cfg.load(_path())
	cfg.set_value(SECTION, "discord_presence", enabled)
	cfg.save(_path())


# ---- Плавный цикл дня и ночи ----

# ---- Тени ----

static func get_shadows() -> bool:
	_ensure_loaded()
	return shadows_enabled


static func set_shadows(enabled: bool) -> void:
	_ensure_loaded()
	shadows_enabled = enabled
	var cfg := ConfigFile.new()
	cfg.load(_path())
	cfg.set_value(SECTION, "shadows_enabled", enabled)
	cfg.save(_path())


static func get_day_cycle() -> bool:
	_ensure_loaded()
	return day_cycle


static func set_day_cycle(enabled: bool) -> void:
	_ensure_loaded()
	day_cycle = enabled
	var cfg := ConfigFile.new()
	cfg.load(_path())
	cfg.set_value(SECTION, "day_cycle", enabled)
	cfg.save(_path())


static func get_day_cycle_length() -> float:
	_ensure_loaded()
	return day_cycle_length


# Длительность суток в секундах (0 или меньше — цикл не двигается).
static func set_day_cycle_length(seconds: float) -> void:
	_ensure_loaded()
	day_cycle_length = maxf(seconds, 0.0)
	var cfg := ConfigFile.new()
	cfg.load(_path())
	cfg.set_value(SECTION, "day_cycle_length", day_cycle_length)
	cfg.save(_path())
