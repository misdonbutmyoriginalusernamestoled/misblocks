extends RefCounted
class_name MisLuaRuntime

# ==================== MisLuaRuntime.gd ====================
# Точка входа ядра MisLua: компиляция + исполнение скриптов.
# Ведёт очередь экземпляров VM (активные/спящие на wait()).
# process_frame(delta) вызывается из игры (GameRoot) каждый кадр.

# Все компоненты ядра - глобальные классы (class_name), preload не нужен

const MAX_LOG_CHARS := 262144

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
		# Математика для скриптов движения: Roblox-стиль math.sin/cos/pi.
		"math": {
			"pi": PI,
			"sin": Callable(self, "_math_sin"),
			"cos": Callable(self, "_math_cos"),
			"tan": Callable(self, "_math_tan"),
			"atan2": Callable(self, "_math_atan2"),
			"sqrt": Callable(self, "_math_sqrt"),
			"abs": Callable(self, "_math_abs"),
			"floor": Callable(self, "_math_floor"),
			"ceil": Callable(self, "_math_ceil"),
			"min": Callable(self, "_math_min"),
			"max": Callable(self, "_math_max"),
			"rad": Callable(self, "_math_rad"),
			"deg": Callable(self, "_math_deg"),
			"random": Callable(self, "_math_random"),
		},
		# Строки в Roblox-стиле: string.find/sub/upper/lower/len/rep/format.
		# string.find ищет ПОДСТРОКУ (без Lua-шаблонов) и возвращает 1-индекс
		# или nil — этого достаточно для `if string.find(name, "Door") then`.
		"string": {
			"find": Callable(self, "_string_find"),
			"sub": Callable(self, "_string_sub"),
			"upper": Callable(self, "_string_upper"),
			"lower": Callable(self, "_string_lower"),
			"len": Callable(self, "_string_len"),
			"rep": Callable(self, "_string_rep"),
			"reverse": Callable(self, "_string_reverse"),
			"format": Callable(self, "_string_format"),
		},
	}
	g.merge(extra, true)
	return g

func _math_sin(x) -> float:
	return sin(float(x))

func _math_cos(x) -> float:
	return cos(float(x))

func _math_tan(x) -> float:
	return tan(float(x))

func _math_atan2(y, x) -> float:
	return atan2(float(y), float(x))

func _math_sqrt(x) -> float:
	return sqrt(maxf(0.0, float(x)))

func _math_abs(x) -> float:
	return absf(float(x))

func _math_floor(x) -> float:
	return floor(float(x))

func _math_ceil(x) -> float:
	return ceil(float(x))

func _math_min(a, b) -> float:
	return minf(float(a), float(b))

func _math_max(a, b) -> float:
	return maxf(float(a), float(b))

func _math_rad(d) -> float:
	return deg_to_rad(float(d))

func _math_deg(r) -> float:
	return rad_to_deg(float(r))

func _math_random(a = null, b = null) -> float:
	if a == null:
		return randf()
	if b == null:
		return randf() * float(a)
	return float(a) + randf() * (float(b) - float(a))

# ---------------------------------------------------------------- string

func _string_find(s, needle, init = null, _plain = null):
	var hay := str(s)
	var nd := str(needle)
	var from := 0
	if init != null:
		from = maxi(0, int(init) - 1)
	if from > hay.length():
		return null
	var idx := hay.find(nd, from)
	return idx + 1 if idx >= 0 else null

func _string_sub(s, i, j = null):
	var text := str(s)
	var n := text.length()
	var start := int(i) if i != null else 1
	var stop := int(j) if j != null else n
	# Отрицательные индексы в Lua считаются с конца (-1 = последний символ).
	if start < 0:
		start = n + start + 1
	if stop < 0:
		stop = n + stop + 1
	start = clampi(start, 1, n)
	stop = clampi(stop, 0, n)
	if stop < start:
		return ""
	return text.substr(start - 1, stop - start + 1)

func _string_upper(s) -> String:
	return str(s).to_upper()

func _string_lower(s) -> String:
	return str(s).to_lower()

func _string_len(s) -> int:
	return str(s).length()

func _string_rep(s, count) -> String:
	return str(s).repeat(maxi(0, int(count)))

func _string_reverse(s) -> String:
	var text := str(s)
	var out := ""
	for i in range(text.length() - 1, -1, -1):
		out += text[i]
	return out

# Мини-формат: %s, %d, %i, %f, %x, %% — остальное выводится как есть.
func _string_format(fmt, a = null, b = null, c = null, d = null) -> String:
	var args: Array = [a, b, c, d]
	var text := str(fmt)
	var out := ""
	var ai := 0
	var i := 0
	while i < text.length():
		var ch := text[i]
		if ch != "%" or i + 1 >= text.length():
			out += ch
			i += 1
			continue
		var spec := text[i + 1]
		if spec == "%":
			out += "%"
			i += 2
			continue
		var value = args[ai] if ai < args.size() else null
		match spec:
			"d", "i":
				out += str(int(value)) if value != null else "0"
			"f":
				out += ("%.6f" % float(value)) if value != null else "0.000000"
			"x":
				out += ("%x" % int(value)) if value != null else "0"
			"s", _:
				out += str(value) if value != null else "nil"
		ai += 1
		i += 2
	return out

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
	# Корень мира: world / workspace / game. Скрипт видит не только своего
	# родителя, но и всё дерево мира (FindFirstChild/GetChildren).
	var world_host = extra_globals.get("host", null)
	if world_host != null and typeof(world_host) == TYPE_OBJECT:
		var world = MisLuaAPI.create_world_target(world_host)
		globals["world"] = world
		globals["workspace"] = world
		globals["game"] = world
	# Служебный ключ не должен быть виден как глобал.
	globals.erase("host")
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
		# НЕ НАКАПЛИВАЕМ события: если обработчик уже выполняется (например,
		# PlayerTouch с циклом окончания), повторный вызов из периодического
		# касания создал бы вторую копию и урон шёл бы лавиной.
		if e["vm"].has_active_handler(handler):
			n += 1
			continue
		if e["vm"].call_function(handler, args):
			n += 1
	return n

# Удалить все запущенные скрипты
func stop_all():
	entries.clear()
	clear_log()

func clear_log():
	log_text = ""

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
	if log_text.length() > MAX_LOG_CHARS:
		log_text = log_text.substr(log_text.length() - MAX_LOG_CHARS)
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
	elif t is Array:
		for i in t.size():
			keys.append(i + 1)
	return {"kind": "pairs_iter", "t": t, "keys": keys, "i": 0}

func _ipairs(t) -> Dictionary:
	var keys: Array = []
	if t is Dictionary:
		var i := 1
		while t.has(i):
			keys.append(i)
			i += 1
	elif t is Array:
		for j in t.size():
			keys.append(j + 1)
	return {"kind": "pairs_iter", "t": t, "keys": keys, "i": 0}
