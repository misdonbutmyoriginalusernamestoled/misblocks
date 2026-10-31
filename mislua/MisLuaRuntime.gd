extends RefCounted
class_name MisLuaRuntime

# ==================== MisLuaRuntime.gd ====================
# Точка входа ядра MisLua: компиляция + исполнение скриптов.
# Ведёт очередь экземпляров VM (активные/спящие на wait()).
# process_frame(delta) вызывается из игры (GameRoot) каждый кадр.

# Все компоненты ядра - глобальные классы (class_name), preload не нужен

# {"id": String, "vm": MisLuaVM, "state": "active"|"waiting"|"done"|"error", "wake": float}
var entries: Array = []
var log_text := ""
# Колбэк для вывода (output.print / print). Ставится извне.
var on_log: Callable = Callable()
# Колбэк для ОШИБОК выполнения скрипта (отдельно от обычного вывода).
var on_error: Callable = Callable()
# Виртуальные часы: накапливаются из delta в process_frame.
var _clock := 0.0

func _ready():
	pass

# ---------------------------------------------------------------- API

# Глобальное окружение: встроенные функции + пространства output/apperance.
# extra - доп. глобалы (например привязка к конкретному блоку для apperance).
func make_globals(extra: Dictionary = {}) -> Dictionary:
	var g := {
		"tostring": Callable(self, "_tostring"),
		"tonumber": Callable(self, "_tonumber"),
		"type": Callable(self, "_type"),
		"pairs": Callable(self, "_pairs"),
		"ipairs": Callable(self, "_ipairs"),
		# Игровой API (Этап B): вывод + внешний вид привязанного блока.
		# apperance по умолчанию без блока; игра передаёт свой через extra_globals.
		"output": MisLuaAPI.create_output(Callable(self, "_log")),
		"apperance": MisLuaAPI.create_appearance(null),
		# Время суток: глобал есть ВСЕГДА, чтобы `daycycle.xxx` не давал
		# «attempt to call a nil value». Хост подставляется позже (игра
		# передаёт живой узел через extra_globals), а без него все вызовы
		# безвредно возвращают false — скрипт не падает.
		"daycycle": MisLuaAPI.create_daycycle(null),
	}
	g.merge(extra, true)
	return g

# ---------------------------------------------------------------- запуск

# Возвращает {"ok": true, "entry": {...}} или {"error": "...", "line": N}
func run_script(script_id: String, source: String, extra_globals: Dictionary = {}) -> Dictionary:
	var lexer := MisLuaLexer.new()
	var lres := lexer.tokenize(source)
	if lres.has("error"):
		return {"error": lres["error"], "line": lres.get("line", 0)}
	var parser := MisLuaParser.new()
	var pres := parser.parse(lres["tokens"])
	if pres.has("error"):
		return {"error": pres["error"], "line": pres.get("line", 0)}
	var compiler := MisLuaCompiler.new()
	var cres := compiler.compile(pres["program"])
	if cres.has("error"):
		return {"error": cres["error"], "line": 0}
	var globals := make_globals(extra_globals)
	# Глобальный объект `script` (Roblox-стиль): Name / Id / parent-блок.
	# Вызывающий может передать в extra {"script": {name, parent_id, parent_block}}.
	var script_info: Dictionary = {}
	if extra_globals.has("script") and typeof(extra_globals["script"]) == TYPE_DICTIONARY:
		script_info = extra_globals["script"]
	globals["script"] = MisLuaAPI.create_script_ref(
		str(script_info.get("id", script_id)),
		str(script_info.get("name", "script")),
		str(script_info.get("parent_id", "")),
		script_info.get("parent_block", null)
	)
	var vm := MisLuaVM.new()
	vm.setup(globals, cres["code"], script_id)
	# parent_id — объект, к которому привязан скрипт (блок/модель). По нему
	# emit_event находит обработчики событий (OnClick/OnTouch/...).
	var entry := {
		"id": script_id,
		"vm": vm,
		"state": "active",
		"wake": -1.0,
		"parent_id": str(script_info.get("parent_id", ""))
	}
	entries.append(entry)
	return {"ok": true, "entry": entry}

# ==================== СОБЫТИЯ (OnClick / OnTouch / PlayerTouch ...) ====================

# Вызывает функцию-обработчик у ВСЕХ скриптов, привязанных к объекту
# parent_id (блок/модель). handler — имя глобальной функции скрипта
# ("OnClick", "OnTouch", "PlayerTouch", ...). args — аргументы вызова.
# Возвращает число скриптов, получивших событие.
func emit_event(parent_id: String, handler: String, args: Array = []) -> int:
	var n := 0
	for e in entries:
		if str(e.get("parent_id", "")) != parent_id:
			continue
		if e["vm"].call_function(handler, args):
			n += 1
	return n

# Удалить все запущенные скрипты
func stop_all():
	entries.clear()

func active_count() -> int:
	var n := 0
	for e in entries:
		if e["state"] == "active" or e["state"] == "waiting":
			n += 1
		elif e["state"] == "done" and e["vm"].has_pending_calls():
			# Скрипт завершился, но получил событие (OnClick и т.п.):
			# продолжаем его тикать, пока события не выполнятся.
			n += 1
	return n

# Тик всех скриптов (вызывается каждый кадр). Время - виртуальные часы,
# накопленные из delta (не зависит от реального времени между кадрами).
func process_frame(delta: float):
	_clock += maxf(0.0, delta)
	var t := _clock
	for e in entries:
		var st: String = e["state"]
		if st == "error":
			continue
		var vm: MisLuaVM = e["vm"]
		if st == "done":
			# Скрипт завершился, но мог получить событие (OnClick/OnTouch...).
			# Пока в VM есть невыполненные вызовы — продолжаем его крутить.
			if not vm.has_pending_calls():
				continue
			st = "active"
		elif st == "waiting":
			# Событие (OnClick/OnTouch) не должно ждать, пока main проснётся:
			# если в VM есть отложенные вызовы — обрабатываем их сразу.
			if t < e["wake"] and not vm.has_pending_calls():
				continue
			st = "active"
		var res := vm.tick(t)
		match res:
			"done":
				e["state"] = "done"
			"waiting":
				e["state"] = "waiting"
				e["wake"] = vm.wake_time
			"error":
				e["state"] = "error"
				_log(vm.error)
				if on_error.is_valid():
					on_error.call(vm.error)

func _log(text: String):
	log_text += text + "\n"
	if on_log.is_valid():
		on_log.call(text)

# ---------------------------------------------------------------- builtins

func _tostring(v):
	if v == null:
		return "nil"
	if v is bool:
		return "true" if v else "false"
	if v is Dictionary:
		return "[table]"
	if v is Callable:
		return "function"
	if typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT:
		return _fmt_number(float(v))
	return str(v)

static func _fmt_number(f: float) -> String:
	if is_nan(f):
		return "nan"
	if is_inf(f):
		return "inf" if f > 0 else "-inf"
	if f == floor(f) and absf(f) < 1e15:
		return str(int(f))
	return str(f)

func _tonumber(v):
	if typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT:
		return float(v)
	if v is String:
		# Godot String.to_float() возвращает 0.0 для мусора ("abc") —
		# поэтому сначала валидируем строку как число (nil вместо 0).
		var s := (v as String).strip_edges()
		if s.is_valid_float():
			return s.to_float()
	return null

func _type(v) -> String:
	match typeof(v):
		TYPE_NIL: return "nil"
		TYPE_BOOL: return "boolean"
		TYPE_FLOAT, TYPE_INT: return "number"
		TYPE_STRING: return "string"
		TYPE_DICTIONARY: return "table"
		TYPE_CALLABLE: return "function"
	return "userdata"

func _pairs(t) -> Dictionary:
	var keys: Array = []
	if t is Dictionary:
		keys = t.keys()
	return {"kind": "pairs_iter", "t": t, "keys": keys, "i": 0}

func _ipairs(t) -> Dictionary:
	var keys: Array = []
	if t is Dictionary:
		var i := 1
		while t.has(i):
			keys.append(i)
			i += 1
	return {"kind": "pairs_iter", "t": t, "keys": keys, "i": 0}
