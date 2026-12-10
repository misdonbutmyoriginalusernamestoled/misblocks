extends Object
class_name UndoHistory

# ==================== UndoHistory.gd ====================
# История изменений мира для Ctrl+Z / Ctrl+Y.
#
# МОДЕЛЬ ДАННЫХ. Каждый шаг — это ПАРА снимков: «до» и «после».
#
#     step = { "before": {...}, "after": {...}, "label": "move" }
#
# Почему пара, а не просто стек состояний: действие может закончиться
# в любой момент (игрок отпустил мышь), и нам нужно ЗНАТЬ, к чему
# возвращаться. С одиночным стеком состояний приходилось гадать, записан
# ли уже «после», и первая отмена не работала вовсе.
#
# КАК ПИШУТ: begin(label) перед изменением, end() после. begin снимает
# состояние «до», end — «после» и добавляет шаг, если мир действительно
# изменился (сравнение по тексту снимка — дешёвая и надёжная проверка).
#
# ЦЕНА: два снимка мира на действие. История ограничена MAX_DEPTH.

const MAX_DEPTH := 50

# Текущий предел глубины. Меняется из EditorUndoManager в зависимости от
# размера мира (крупные проекты — меньше шагов, чтобы не съесть память).
static var _max_depth := MAX_DEPTH

static var _steps: Array = []
# Индекс следующего шага для повтора. Равен _steps.size(), когда все
# действия «в настоящем» (ничего не отменено).
static var _cursor := 0
# Временное состояние «до» текущего незавершённого действия.
static var _pending: Dictionary = {}
static var _pending_label := ""
static var _restoring := false


static func set_max_depth(depth: int) -> void:
	_max_depth = clampi(depth, 1, MAX_DEPTH)
	while _steps.size() > _max_depth:
		_steps.pop_front()
		if _cursor > 0:
			_cursor -= 1


static func clear() -> void:
	_steps.clear()
	_cursor = 0
	_pending = {}
	_pending_label = ""
	_restoring = false


# Начало действия: запоминаем состояние «до».
#
# Если шаг уже открыт (не завершён), повторный begin НЕ перезаписывает
# «до»: иначе при вложенных вызовах (инструмент начал перетаскивание, а
# затем редактор записал свою операцию) терялось бы исходное состояние и
# Ctrl+Z не возвращал бы блок на место.
static func begin(label: String, snapshot: Dictionary) -> void:
	if _restoring or snapshot.is_empty():
		return
	if not _pending.is_empty():
		# Незакрытый шаг. Раньше здесь стоял просто return, и это была
		# главная причина «Ctrl+Z откатывает сразу несколько действий»:
		# новый begin молча игнорировался, «до» оставалось от старого
		# действия, а следующий end() закрывал этот старый шаг текущим
		# состоянием — один шаг истории охватывал целую серию операций.
		#
		# Теперь висящий шаг фиксируется текущим снимком (он и есть его
		# «после»), а новое действие начинается с чистой «до».
		end(snapshot)
	var t0 := Time.get_ticks_msec()
	_pending = snapshot.duplicate(true)
	_pending_label = label
	print("[PERF] UndoHistory.begin: label='", label, "' size=", _snapshot_size_estimate(snapshot), " ms=", Time.get_ticks_msec() - t0)


# Открыт ли сейчас незавершённый шаг (между begin и end).
static func has_pending() -> bool:
	return not _pending.is_empty()


# Конец действия: запоминаем состояние «после» и добавляем шаг.
#
# Шаг добавляется ВСЕГДА, даже если «до» и «после» совпали. Раньше такие
# шаги пропускались ради экономии, но это ломало откаты: действие, которое
# вернуло мир к прежнему виду, не оставляло шага — и Ctrl+Z «не работал».
# Лишний шаг безвреден (отмена вернёт то же состояние), потерянный — нет.
static func end(snapshot: Dictionary) -> void:
	if _restoring:
		return
	if _pending.is_empty() or snapshot.is_empty():
		_pending = {}
		return
	var before := _pending
	var label := _pending_label
	_pending = {}
	_pending_label = ""
	# ПРОВЕРКА «СОСТОЯНИЕ НЕ ИЗМЕНИЛОСЬ» УБРАНА.
	#
	# Раньше здесь стояло сравнение JSON.stringify(before/snapshot), и шаг
	# не добавлялся при совпадении. Это ломало настоящие откаты: если
	# действие вернуло мир к прежнему виду (удалил -> отменил -> удалил
	# снова, или удалил A и B по очереди), снимки совпадали, шаг
	# ПРОПУСКАЛСЯ, и Ctrl+Z «отказывался работать» — объект терялся.
	#
	# Лишний шаг без изменений безвреден: отмена просто вернёт то же
	# состояние. А потерянный шаг вернуть нельзя.
	var n_before := _count_blocks(before)
	var n_after := _count_blocks(snapshot)
	if n_before == 0 and n_after == 0:
		print("📚 history: step \"", label, "\" skipped — both states have 0 blocks")
		return
	var t0 := Time.get_ticks_msec()
	print("📚 history: step \"", label, "\" (blocks: ", n_before, " -> ", n_after, ")")
	# Отменённые шаги «в будущем» больше не нужны
	if _cursor < _steps.size():
		_steps = _steps.slice(0, _cursor)
	var after_copy = snapshot.duplicate(true)
	_steps.append({
		"before": before,
		"after": after_copy,
		"label": label
	})
	while _steps.size() > _max_depth:
		_steps.pop_front()
	_cursor = _steps.size()
	print("[PERF] UndoHistory.end: label='", label, "' copy_ms=", Time.get_ticks_msec() - t0, " size=", _snapshot_size_estimate(snapshot), " -> ", debug_info())


# Сколько блоков в снимке (0 если снимок пуст/битый).
static func _count_blocks(snap: Dictionary) -> int:
	var arr = snap.get("blocks", [])
	if typeof(arr) != TYPE_ARRAY:
		return 0
	return (arr as Array).size()


static func _snapshot_size_estimate(snap: Dictionary) -> int:
	var blocks_arr = snap.get("blocks", [])
	var entities_arr = snap.get("entities", [])
	var scripts_arr = snap.get("scripts", [])
	var b := (blocks_arr as Array).size() if typeof(blocks_arr) == TYPE_ARRAY else 0
	var e := (entities_arr as Array).size() if typeof(entities_arr) == TYPE_ARRAY else 0
	var s := (scripts_arr as Array).size() if typeof(scripts_arr) == TYPE_ARRAY else 0
	return b + e + s


static func can_undo() -> bool:
	# ДИАГНОСТИКА: видно, ПОЧЕМУ откат недоступен.
	# Без неё «Ctrl+Z просто отказывается» невозможно отличить от «шаг не
	# записался» или «курсор на первом шаге».
	if _cursor <= 0:
		var pend := "empty" if _pending.is_empty() else "OPEN"
		print("↩️ can_undo=false: ", debug_info(), ", pending=", pend,
				"«", _pending_label, "»")
		return false
	return true


# ПРИНУДИТЕЛЬНО ЗАКРЫВАЕТ открытый шаг.
#
# Нужно перед началом нового действия: если предыдущее не вызвало end()
# (инструмент забыл, отпускание мыши не дошло), «до» оставалось от него,
# и begin() нового действия молча игнорировался — Ctrl+Z возвращал не то.
#
# snapshot — текущее состояние мира: оно станет «после» висящего шага.
# Если шаг не открыт — ничего не делает.
static func force_close(snapshot: Dictionary) -> void:
	if _restoring:
		return
	if _pending.is_empty():
		return
	if snapshot.is_empty():
		# Снимок недоступен — просто сбрасываем, не создавая битого шага
		_pending = {}
		_pending_label = ""
		return
	print("📚 history: force-closing a dangling step \"", _pending_label, "\"")
	end(snapshot)


static func can_redo() -> bool:
	return _cursor < _steps.size()


# Снимок, к которому надо вернуться при отмене, или {} если нечего.
static func undo() -> Dictionary:
	if not can_undo():
		return {}
	_cursor -= 1
	return (_steps[_cursor] as Dictionary).get("before", {}).duplicate(true)


# Снимок для повтора, или {} если нечего.
static func redo() -> Dictionary:
	if not can_redo():
		return {}
	var snap: Dictionary = (_steps[_cursor] as Dictionary).get("after", {})
	_cursor += 1
	return snap.duplicate(true)


static func begin_restore() -> void:
	_restoring = true


static func end_restore() -> void:
	_restoring = false
	_pending = {}


static func debug_info() -> String:
	return "steps=%d cursor=%d" % [_steps.size(), _cursor]
