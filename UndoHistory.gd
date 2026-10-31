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

static var _steps: Array = []
# Индекс следующего шага для повтора. Равен _steps.size(), когда все
# действия «в настоящем» (ничего не отменено).
static var _cursor := 0
# Временное состояние «до» текущего незавершённого действия.
static var _pending: Dictionary = {}
static var _pending_label := ""
static var _restoring := false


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
		return
	_pending = snapshot.duplicate(true)
	_pending_label = label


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
		print("📚 history: шаг «", label, "» пропущен — в обоих состояниях 0 блоков")
		return
	print("📚 history: шаг «", label, "» (блоков: ", n_before, " -> ", n_after, ")")
	# Отменённые шаги «в будущем» больше не нужны
	if _cursor < _steps.size():
		_steps = _steps.slice(0, _cursor)
	_steps.append({
		"before": before,
		"after": snapshot.duplicate(true),
		"label": label
	})
	while _steps.size() > MAX_DEPTH:
		_steps.pop_front()
	_cursor = _steps.size()
	print("📚 history step added: ", label, " -> ", debug_info())


# Сколько блоков в снимке (0 если снимок пуст/битый).
static func _count_blocks(snap: Dictionary) -> int:
	var arr = snap.get("blocks", [])
	if typeof(arr) != TYPE_ARRAY:
		return 0
	return (arr as Array).size()


static func can_undo() -> bool:
	# ДИАГНОСТИКА: видно, ПОЧЕМУ откат недоступен.
	# Без неё «Ctrl+Z просто отказывается» невозможно отличить от «шаг не
	# записался» или «курсор на первом шаге».
	if _cursor <= 0:
		var pend := "пусто" if _pending.is_empty() else "ОТКРЫТ"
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
	print("📚 history: принудительно закрываю висящий шаг «", _pending_label, "»")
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
