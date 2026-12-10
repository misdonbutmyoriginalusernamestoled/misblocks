extends Node
class_name CrashGuardGDScript

# ==================== CrashGuard.gd ====================
# GDScript-дублёр C#-гарда (CrashGuard.cs). Нужен потому, что проект
# запускается на сборке Godot БЕЗ .NET: load("res://CrashGuard.cs")
# возвращает null, C# не исполняется вообще, и ловушка unhandled-исключений
# мертва. В итоге приложение падало молча, без сообщения об ошибке.
#
# Как это работает:
#  * При старте гард ЧИТАЕТ пометку прошлой сессии и только ПОТОМ пишет свою.
#    Если в файле лежало "running" — прошлый процесс не закрылся штатно
#    (его убил драйвер или ОС). Отчёт доступен через ReadCrashReport().
#  * При штатном закрытии пометка снимается ("closed").
#
# Чего НЕ умеет: перехватывать падение в его момент — GDScript-код в этот
# момент уже не исполняется. Поэтому детект отложенный: «в прошлый раз мы
# не завершились штатно». Именно так ловится тихий выход без ошибки.

const SESSION_PATH := "user://session_state.json"

var _session_marker_written := false
# Отчёт о прошлой аварии, прочитанный ДО записи новой пометки
var _pending_report := ""

# Флаг «сейчас идёт штатная смена сцены».
# Переход редактор <-> плейтест (change_scene_to_file) уничтожает узлы
# текущей сцены, но ПРОЦЕСС остаётся жив. Без этого флага гард видел
# оставшуюся от прежней сцены пометку "running" и принимал нормальный
# возврат из плейтеста за аварию.
static var scene_switch_in_progress := false

func _ready() -> void:
	# СНАЧАЛА читаем состояние прошлой сессии, ПОТОМ пишем своё.
	# Обратный порядок затирал бы улику и давал ложные срабатывания.
	_pending_report = _read_previous_state()
	_write_session_marker()

# Вызывается ПЕРЕД сменой сцены: помечает переход как штатный, чтобы новая
# сцена не приняла оставшуюся пометку "running" за аварию.
static func begin_scene_switch() -> void:
	scene_switch_in_progress = true

# Возвращает текст отчёта, если прошлая сессия оборвалась аварийно.
# Пустая строка — прошлый запуск завершился нормально.
func ReadCrashReport() -> String:
	return _pending_report

# Совместимость с прежним API C#-гарда
func ReadCrashLog() -> String:
	return _pending_report

func ClearCrashLog() -> void:
	_pending_report = ""
	_clear_session_marker()

# ------------------------------------------------------------------ внутр.
func _read_previous_state() -> String:
	if not FileAccess.file_exists(SESSION_PATH):
		return ""
	var f := FileAccess.open(SESSION_PATH, FileAccess.READ)
	if f == null:
		return ""
	var raw := f.get_as_text()
	f.close()
	var data = JSON.parse_string(raw)
	if typeof(data) != TYPE_DICTIONARY:
		return ""
	# Пометка «running» осталась → процесс убили, не дав закрыться
	if str(data.get("state", "")) != "running":
		return ""

	# НО: если сейчас идёт штатный переход между сценами (выход из плейтеста
	# в редактор), пометка осталась от прежней сцены того же живого процесса.
	# Это не авария — молчим.
	if scene_switch_in_progress:
		scene_switch_in_progress = false
		return ""

	var lines: Array[String] = []
	lines.append("The previous session ended unexpectedly (without a clean shutdown).")
	lines.append("")
	lines.append("Started:     " + str(data.get("started", "?")))
	lines.append("Engine:      " + str(data.get("engine", "?")))
	lines.append("PID:         " + str(data.get("pid", "?")))
	lines.append("")
	lines.append("This is NOT a script error: GDScript was no longer running when the process died.")
	lines.append("Common causes of a silent exit:")
	lines.append("  * a Vulkan driver crash while creating a native subwindow")
	lines.append("    (window/subwindows/embed_subwindows=false — menus, color pickers);")
	lines.append("  * an engine build mismatch (.NET vs standard) when the project")
	lines.append("    contains C# files.")
	lines.append("")
	lines.append("What to try:")
	lines.append("  1) set window/subwindows/embed_subwindows=true in project.godot")
	lines.append("  2) run with --rendering-driver opengl3")
	lines.append("  3) remove C# from the project or install Godot 4.7.2 .NET")
	return "\n".join(lines)

func _write_session_marker() -> void:
	var f := FileAccess.open(SESSION_PATH, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({
		"state": "running",
		"started": Time.get_datetime_string_from_system(),
		"engine": Engine.get_version_info().get("string", "?"),
		"pid": OS.get_process_id()
	}))
	f.close()
	_session_marker_written = true

func _clear_session_marker() -> void:
	_session_marker_written = false
	var f := FileAccess.open(SESSION_PATH, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({"state": "closed"}))
	f.close()

func _notification(what: int) -> void:
	# Снимаем пометку ТОЛЬКО по явному запросу закрытия окна.
	# NOTIFICATION_PREDELETE здесь намеренно НЕ обрабатывается: при падении
	# драйвера/ОС движок успевает уничтожить узлы, и снятие пометки в
	# PREDELETE маскировало бы аварию под штатное закрытие.
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_clear_session_marker()
