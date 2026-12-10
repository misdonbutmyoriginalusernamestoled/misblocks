extends Object
class_name MisLuaVM

# ==================== MisLuaVM.gd ====================
# Стековая виртуальная машина для байткода MisLua.
# Один экземпляр = один запущенный скрипт (свой стек фреймов/значений).
# tick(now) выполняет порцию инструкций; возвращает статус:
#   "running" - бюджет исчерпан, продолжим в следующий тик
#   "done"    - скрипт завершён
#   "waiting" - скрипт уснул на wait(); проснётся когда now >= wake_time
#   "error"   - ошибка (error/error_line)

# Ссылка на глобальный класс MisLuaCompiler (без preload-зависимости)
# прямой доступ к опкодам: MisLuaCompiler.OP_*

# «Коробка» для локали, которую захватило замыкание: внешняя функция и
# вложенная видят один и тот же объект и, значит, одно значение.
class MisLuaBox:
	var v = null
	func _init(initial = null):
		v = initial

static func _unbox(value):
	if value is MisLuaBox:
		return value.v
	return value

var frames: Array = []     # {"code","ip","locals","base","name","upvals"}
var stack: Array = []
var globals: Dictionary = {}
var now := 0.0
var wake_time := -1.0
var done := false
var error := ""
var error_line := 0
var script_name := "script"
# Бюджет на один кадр и на один непрерывный прогон (между wait()).
# 20k шагов/кадр — лёгкая нагрузка (доли мс), UI не лагает даже при
# тяжёлом цикле; 5M шагов за прогон — запас на долгую инициализацию,
# а сброс счётчика при wake() даёт вечную жизнь скриптам с wait().
var steps_per_tick := 20000
var max_total_steps := 5000000
var total_steps := 0
var max_frames := 2048
# Сколько кадров ПОДРЯД скрипт съедает полный бюджет без wait() —
# считаем зависанием (~1.5 сек при 60 fps), чтобы ошибка приходила
# быстро, а не после минут лагов.
const FULL_BUDGET_LIMIT := 90
var _consecutive_full := 0

# ==================== СОБЫТИЯ (OnClick / OnTouch / PlayerTouch ...) ====================
#
# Игровой мир вызывает call_function("OnClick", [...]), VM кладёт вызов в
# очередь и выполняет его отдельным фреймом поверх главного потока скрипта
# (или отдельно, если главный поток уже завершился). Так обработчики работают
# даже когда скрипт «спит» на wait() или закончился.

# Очередь отложенных вызовов: [{"func": {kind:"func",...}, "args": Array}, ...]
var pending_calls: Array = []
# Главный поток скрипта завершился, но события ещё не выполнены.
var main_done := false
# Будильник главного потока, спрятанный на время выполнения события:
# событие (и его собственные wait()) не должны разбудить и не должны
# перезаписать время пробуждения main'а.
var _main_wake := -1.0

func setup(p_globals: Dictionary, p_code: Array, p_name: String):
	globals = p_globals
	script_name = p_name
	frames.append({"code": p_code, "ip": 0, "locals": [], "base": 0, "name": "<main>", "upvals": []})
	done = false
	error = ""
	error_line = 0
	wake_time = -1.0
	total_steps = 0
	_consecutive_full = 0
	pending_calls = []
	main_done = false
	_main_wake = -1.0

func tick(now_t: float) -> String:
	now = now_t
	# ОТЛОЖЕННЫЕ СОБЫТИЯ (OnClick/OnTouch/...): выполняются даже когда
	# главный поток скрипта спит на wait() или уже завершился. Флаг done
	# снимаем: после скрипта-«коротышки» события всё равно должны работать.
	if frames.size() <= 1 and not pending_calls.is_empty():
		_push_event_frame()
		if done:
			done = false
	if wake_time >= 0.0:
		if now < wake_time:
			if frames.size() == 1:
				return "waiting"
			# есть активный фрейм события — продолжаем его
		else:
			wake_time = -1.0
			# Проснулись после wait(): сбрасываем счётчики, иначе лимиты
			# убьют долгоживущий цикл с wait().
			total_steps = 0
			_consecutive_full = 0
	var budget := 0
	while budget < steps_per_tick and not done and error == "" and frames.size() > 0:
		# Событие завершилось, главный поток снова один — возвращаем ему
		# будильник (событие могло поставить свой wait() вместо main'а).
		if frames.size() == 1 and pending_calls.is_empty() and _main_wake >= 0.0:
			wake_time = _main_wake
			_main_wake = -1.0
		# Главный поток всё ещё спит, а событий больше нет — выходим на wait.
		if frames.size() == 1 and wake_time >= 0.0 and now < wake_time:
			return "waiting"
		budget += 1
		total_steps += 1
		if total_steps > max_total_steps:
			error = "script '" + script_name + "': too many operations without wait() (possible infinite loop)"
			return "error"
		var st := _step()
		match st:
			"done":
				# Главный поток завершился, но ещё есть события — скрипт
				# продолжает жить, пока не выполнит их все.
				if frames.is_empty() and not pending_calls.is_empty():
					main_done = true
					_push_event_frame()
					continue
				done = true
				return "done"
			"error":
				return "error"
			"wait":
				return "waiting"
	if error != "":
		return "error"
	if done or frames.is_empty():
		done = true
		return "done"
	# Мы здесь только если скрипт съел полный кадровый бюджет и продолжает
	# работать без wait(): несколько таких кадров подряд = вечный цикл.
	_consecutive_full += 1
	if _consecutive_full > FULL_BUDGET_LIMIT:
		error = "script '" + script_name + "': too many operations without wait() (possible infinite loop)"
		return "error"
	return "running"

func _fail(msg: String, line: int) -> String:
	error = "script '" + script_name + "' line " + str(line) + ": " + msg
	error_line = line
	return "error"

# ---------------------------------------------------------------- helpers

func _pop():
	if stack.is_empty():
		return null
	return stack.pop_back()

# Truthiness по Lua: только nil и false ложны. Важно: НЕ сравнивать Object с
# bool напрямую — GDScript кидает «Invalid operands 'Object' and 'bool'».
func _truthy(v) -> bool:
	if typeof(v) == TYPE_NIL:
		return false
	if typeof(v) == TYPE_BOOL:
		return bool(v)
	return true

func _is_number(v) -> bool:
	return typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT

func _to_num(v) -> float:
	return float(v)

# ---------------------------------------------------------------- step

func _step() -> String:
	if frames.is_empty():
		return "done"
	var f: Dictionary = frames.back()
	var fcode: Array = f["code"]
	if f["ip"] >= fcode.size():
		return _ret(f)
	var ins: Array = fcode[f["ip"]]
	f["ip"] = f["ip"] + 1
	var op: int = ins[0]
	var line: int = ins[3] if ins.size() > 3 else 0
	match op:
		MisLuaCompiler.OP_PUSHK:
			stack.append(ins[1])
		MisLuaCompiler.OP_GETG:
			stack.append(globals.get(ins[1], null))
		MisLuaCompiler.OP_SETG:
			globals[ins[1]] = _pop()
		MisLuaCompiler.OP_GETL:
			var locs: Array = f["locals"]
			if ins[1] >= 0 and ins[1] < locs.size():
				stack.append(_unbox(locs[ins[1]]))
			else:
				stack.append(null)
		MisLuaCompiler.OP_SETL:
			var locs2: Array = f["locals"]
			if ins[1] >= 0 and ins[1] < locs2.size():
				var nv = _pop()
				if locs2[ins[1]] is MisLuaBox:
					locs2[ins[1]].v = nv
				else:
					locs2[ins[1]] = nv
			else:
				_pop()
		MisLuaCompiler.OP_GETU:
			var ups: Array = f.get("upvals", [])
			if ins[1] >= 0 and ins[1] < ups.size():
				stack.append(_unbox(ups[ins[1]]))
			else:
				stack.append(null)
		MisLuaCompiler.OP_SETU:
			var ups2: Array = f.get("upvals", [])
			if ins[1] >= 0 and ins[1] < ups2.size():
				var uv = _pop()
				if ups2[ins[1]] is MisLuaBox:
					ups2[ins[1]].v = uv
				else:
					ups2[ins[1]] = uv
			else:
				_pop()
		MisLuaCompiler.OP_CLOSURE:
			var fn_def: Dictionary = ins[1]
			var closure := fn_def.duplicate(true)
			var captured: Array = []
			var flocals: Array = f["locals"]
			var fupvals: Array = f.get("upvals", [])
			for desc in fn_def.get("upvals", []):
				if str(desc.get("kind", "")) == "local":
					var li := int(desc.get("idx", -1))
					if li >= 0 and li < flocals.size():
						captured.append(flocals[li])
					else:
						captured.append(MisLuaBox.new())
				else:
					var ui := int(desc.get("idx", -1))
					if ui >= 0 and ui < fupvals.size():
						captured.append(fupvals[ui])
					else:
						captured.append(MisLuaBox.new())
			closure["upvals_captured"] = captured
			stack.append(closure)
		MisLuaCompiler.OP_GETF:
			var key = _pop()
			var obj = _pop()
			if obj is Dictionary:
				stack.append(obj.get(key, null))
			elif obj is String and typeof(key) == TYPE_STRING:
				# строка: методы .length() и т.п. не реализуем — nil
				stack.append(null)
			elif obj != null and typeof(obj) == TYPE_OBJECT:
				# API-объекты (output/apperance): сначала свойства (mis_get_prop),
				# затем методы как Callable — поддерживает output.print(...) через точку
				var m := str(key)
				if obj.has_method("mis_get_prop"):
					var pv = obj.mis_get_prop(m)
					if pv != null:
						stack.append(pv)
					elif obj.has_method(m):
						stack.append(Callable(obj, m))
					else:
						stack.append(null)
				elif obj.has_method(m):
					stack.append(Callable(obj, m))
				else:
					stack.append(null)
			else:
				stack.append(null)
		MisLuaCompiler.OP_SETF:
			var value = _pop()
			var key2 = _pop()
			var obj2 = _pop()
			if obj2 is Dictionary:
				obj2[key2] = value
			elif obj2 != null and typeof(obj2) == TYPE_OBJECT:
				# API-объект с сеттерами — попытка записать свойство
				if obj2.has_method("mis_set_prop"):
					obj2.mis_set_prop(str(key2), value)
		MisLuaCompiler.OP_NEWTBL:
			stack.append({})
		MisLuaCompiler.OP_TBLSET:
			var v = _pop()
			var k = _pop()
			var t = _pop()
			if t is Dictionary:
				t[k] = v
			stack.append(t)
		MisLuaCompiler.OP_DUP:
			stack.append(stack.back())
		MisLuaCompiler.OP_SELF:
			var obj = _pop()
			var m: String = ins[1]
			var method = null
			if obj is Dictionary:
				method = obj.get(m, null)
			elif obj != null and typeof(obj) == TYPE_OBJECT and obj.has_method(m):
				method = Callable(obj, m)
			stack.append(method)
			stack.append(obj)
		MisLuaCompiler.OP_CALL:
			return _call(int(ins[1]), line)
		MisLuaCompiler.OP_RET:
			return _ret(f)
		MisLuaCompiler.OP_POP:
			_pop()
		MisLuaCompiler.OP_JMP:
			f["ip"] = ins[1]
		MisLuaCompiler.OP_JF:
			var v = _pop()
			if not _truthy(v):
				f["ip"] = ins[1]
		MisLuaCompiler.OP_JT:
			var v2 = _pop()
			if _truthy(v2):
				f["ip"] = ins[1]
		MisLuaCompiler.OP_FORCHECK:
			var step = _pop()
			var end = _pop()
			var cur = _pop()
			if not (_is_number(cur) and _is_number(end) and _is_number(step)):
				return _fail("for loop value is not a number", line)
			var out: bool = (step >= 0.0 and cur > end) or (step < 0.0 and cur < end)
			if out:
				f["ip"] = ins[1]
		MisLuaCompiler.OP_ITER_NEXT:
			# Итератор живёт в локали (индекс - аргумент инструкции)
			var locs: Array = f["locals"]
			var iter = locs[ins[1]] if (ins[1] >= 0 and ins[1] < locs.size()) else null
			if iter is Dictionary and iter.get("kind", "") == "pairs_iter":
				iter["i"] = int(iter.get("i", 0)) + 1
				var keys: Array = iter["keys"]
				if int(iter["i"]) <= keys.size():
					var k = keys[int(iter["i"]) - 1]
					var val = null
					if iter["t"] is Dictionary:
						val = (iter["t"] as Dictionary).get(k, null)
					elif iter["t"] is Array:
						val = (iter["t"] as Array)[int(k) - 1]
					stack.append(k)
					stack.append(val)
				else:
					stack.append(null)
					stack.append(null)
			else:
				stack.append(null)
				stack.append(null)
		MisLuaCompiler.OP_BINOP:
			var res = _binop(ins[1], line)
			if res is String and res.begins_with("ERR:"):
				return _fail(res.substr(4), line)
			stack.append(res)
		MisLuaCompiler.OP_UNOP:
			var x = _pop()
			match ins[1]:
				"-":
					stack.append(-_to_num(x) if _is_number(x) else 0.0)
				"not":
					stack.append(not _truthy(x))
				"#":
					if x is String:
						stack.append(float(x.length()))
					elif x is Dictionary:
						stack.append(float(x.size()))
					else:
						stack.append(0.0)
				_:
					stack.append(null)
		MisLuaCompiler.OP_LEN:
			var v = _pop()
			if v is String:
				stack.append(float(v.length()))
			elif v is Dictionary:
				stack.append(float(v.size()))
			else:
				stack.append(0.0)
		MisLuaCompiler.OP_WAIT:
			var t = _pop()
			var secs := 0.0
			if _is_number(t):
				secs = maxf(0.0, _to_num(t))
			wake_time = now + secs
			return "wait"
		MisLuaCompiler.OP_STOP:
			return "done"
		MisLuaCompiler.OP_DECL:
			var boxed := ins[1] != null and int(ins[1]) != 0
			(f["locals"] as Array).append(MisLuaBox.new() if boxed else null)
		_:
			return _fail("unknown opcode " + str(op), line)
	return "run"

# ---------------------------------------------------------------- call/ret/binop

func _call(n_args: int, line: int) -> String:
	if n_args < 0:
		return _fail("bad argument count", line)
	# ---------------------------------------------------- WaitForChild/WaitForChildOfClass
	# Этим методам нужно ЖДАТЬ между кадрами. Обычный Callable синхронный,
	# поэтому VM распознаёт их до вызова: если ребёнка нет — инструкция
	# откатывается на один шаг, ставится будильник, и через 30 мс вызов
	# повторяется. Скрипт при этом не блокирует поток и не съедает бюджет.
	var func_index := stack.size() - n_args - 1
	if func_index >= 0:
		var fv = stack[func_index]
		if fv is Callable:
			var method := str(fv.get_method())
			if method in ["WaitForChild", "wait_for_child",
					"WaitForChildOfClass", "wait_for_child_of_class"]:
				var target = fv.get_object()
				if target is MisLuaAPI.InstanceBase:
					var colon: bool = n_args >= 1 and stack[func_index + 1] == target
					var arg_start := func_index + (2 if colon else 1)
					var arg_count := n_args - (1 if colon else 0)
					if arg_count >= 1 and arg_start < stack.size():
						var wanted := str(stack[arg_start])
						var timeout = null
						if arg_count >= 2 and _is_number(stack[arg_start + 1]):
							timeout = maxf(0.0, float(stack[arg_start + 1]))
						var found = target._h_find_child(wanted, false)
						if method in ["WaitForChildOfClass", "wait_for_child_of_class"]:
							found = target._h_find_child_of_class(wanted, false)
						var fr: Dictionary = frames.back()
						if found != null:
							fr.erase("wait_child_ip")
							fr.erase("wait_child_start")
						else:
							var retry_ip := int(fr["ip"]) - 1
							if int(fr.get("wait_child_ip", -1)) != retry_ip:
								fr["wait_child_ip"] = retry_ip
								fr["wait_child_start"] = now
							var started := float(fr.get("wait_child_start", now))
							if timeout != null and (now - started) >= float(timeout):
								# Таймаут: как в Roblox, возвращаем nil.
								for _i in range(n_args):
									_pop()
								_pop()
								fr.erase("wait_child_ip")
								fr.erase("wait_child_start")
								stack.append(null)
								return "run"
							fr["ip"] = retry_ip
							wake_time = now + 0.03
							return "wait"
	var args: Array = []
	for i in range(n_args):
		args.push_front(_pop())
	var func_value = _pop()
	if func_value is Dictionary and func_value.get("kind", "") == "func":
		if frames.size() >= max_frames:
			return _fail("stack overflow (recursion too deep)", line)
		if func_value.has("error") and func_value["error"] != "":
			return _fail("internal: function compile error " + str(func_value["error"]), line)
		var base := stack.size()
		var frame_locals := args.duplicate()
		for bi in func_value.get("boxed_params", []):
			var pidx := int(bi)
			if pidx >= 0 and pidx < frame_locals.size():
				frame_locals[pidx] = MisLuaBox.new(frame_locals[pidx])
		frames.append({
			"code": func_value["code"],
			"ip": 0,
			"locals": frame_locals,
			"base": base,
			"name": str(func_value.get("name", "<anonymous>")),
			"upvals": func_value.get("upvals_captured", [])
		})
	elif func_value is Callable:
		var result = func_value.callv(args)
		stack.append(result)
	elif func_value is Dictionary:
		return _fail("attempt to call a table value", line)
	else:
		return _fail("attempt to call a " + _type_name(func_value) + " value", line)
	return "run"

# ==================== СОБЫТИЯ: вызов извне ====================

# Поставить функцию-обработчик события (OnClick/OnTouch/PlayerTouch/...) в
# очередь выполнения. Функция ищется в ГЛОБАЛАХ скрипта (то, что объявлено
# как `function OnClick() ... end`). Аргументы кладутся в локали фрейма —
# как при обычном вызове. Возвращает true, если функция найдена.
func call_function(func_name: String, args_in: Array = []) -> bool:
	if func_name == "":
		return false
	var f = globals.get(func_name, null)
	if not (f is Dictionary and f.get("kind", "") == "func"):
		return false
	pending_calls.append({"func": f, "args": args_in.duplicate()})
	return true

# Есть ли невыполненные события (нужно рантайму, чтобы не «усыплять» скрипт).
func has_pending_calls() -> bool:
	return not pending_calls.is_empty()


# Уже выполняется (или ждёт в очереди) обработчик с таким именем?
# Нужно, чтобы периодические события (PlayerTouch при постоянном касании)
# не наслаивались друг на друга.
func has_active_handler(func_name: String) -> bool:
	for pc in pending_calls:
		var pf: Variant = pc.get("func", {})
		if pf is Dictionary and str(pf.get("name", "")) == func_name:
			return true
	for f in frames:
		if bool(f.get("is_event", false)) and str(f.get("name", "")) == func_name:
			return true
	return false

# Поднимает следующий отложенный вызов отдельным фреймом поверх главного.
# Результат события НА СТЕК ГЛАВНОГО НЕ ПОПАДАЕТ (см. _ret: is_event).
func _push_event_frame() -> void:
	if pending_calls.is_empty():
		return
	var pc: Dictionary = pending_calls.pop_front()
	var f: Dictionary = pc["func"]
	# Главный поток спит на wait() — прячем его будильник: событие (и его
	# собственный wait()) не должны разбудить main и не должны затереть
	# время его пробуждения.
	if frames.size() == 1 and wake_time >= 0.0:
		_main_wake = wake_time
		wake_time = -1.0
	var ev_locals := (pc["args"] as Array).duplicate()
	for bi in f.get("boxed_params", []):
		var pidx := int(bi)
		if pidx >= 0 and pidx < ev_locals.size():
			ev_locals[pidx] = MisLuaBox.new(ev_locals[pidx])
	frames.append({
		"code": f["code"],
		"ip": 0,
		"locals": ev_locals,
		"base": stack.size(),
		"name": str(f.get("name", "<event>")),
		"is_event": true,
		"upvals": f.get("upvals_captured", []),
	})

func _ret(f: Dictionary) -> String:
	var result = null
	if stack.size() > f["base"]:
		result = _pop()
	var base: int = f["base"]
	# убираем фрейм(ы) до текущего включительно
	while not frames.is_empty():
		var cur = frames.pop_back()
		if cur == f:
			break
	stack.resize(base)
	# Событийный фрейм не оставляет результата на стеке главного потока:
	# иначе `nil` после обработчика сдвинул бы стек main'а.
	if not f.get("is_event", false):
		stack.append(result)
	if frames.is_empty():
		return "done"
	return "run"

func _binop(op: String, line: int):
	var r = _pop()
	var l = _pop()
	match op:
		"+":
			if _is_number(l) and _is_number(r):
				return _to_num(l) + _to_num(r)
			if (l is String or l is float or l is int) and (r is String or r is float or r is int):
				return str(l) + str(r)
			return "ERR:attempt to perform arithmetic on a non-number value"
		"-":
			if _is_number(l) and _is_number(r):
				return _to_num(l) - _to_num(r)
			return "ERR:attempt to perform arithmetic on a non-number value"
		"*":
			if _is_number(l) and _is_number(r):
				return _to_num(l) * _to_num(r)
			return "ERR:attempt to perform arithmetic on a non-number value"
		"/":
			if _is_number(l) and _is_number(r):
				if _to_num(r) == 0.0:
					return 0.0 if _to_num(l) == 0.0 else INF
				return _to_num(l) / _to_num(r)
			return "ERR:attempt to perform arithmetic on a non-number value"
		"%":
			if _is_number(l) and _is_number(r):
				return fmod(_to_num(l), _to_num(r))
			return "ERR:attempt to perform arithmetic on a non-number value"
		"^":
			if _is_number(l) and _is_number(r):
				return pow(_to_num(l), _to_num(r))
			return "ERR:attempt to perform arithmetic on a non-number value"
		"..":
			return _to_str(l) + _to_str(r)
		"==":
			return l == r
		"~=":
			return not (l == r)
		"<":
			if not _is_number(l) or not _is_number(r):
				return "ERR:attempt to compare " + _type_name(l) + " with " + _type_name(r)
			return _to_num(l) < _to_num(r)
		">":
			if not _is_number(l) or not _is_number(r):
				return "ERR:attempt to compare " + _type_name(l) + " with " + _type_name(r)
			return _to_num(l) > _to_num(r)
		"<=":
			if not _is_number(l) or not _is_number(r):
				return "ERR:attempt to compare " + _type_name(l) + " with " + _type_name(r)
			return _to_num(l) <= _to_num(r)
		">=":
			if not _is_number(l) or not _is_number(r):
				return "ERR:attempt to compare " + _type_name(l) + " with " + _type_name(r)
			return _to_num(l) >= _to_num(r)
	return "ERR:unknown operator " + op

func _type_name(v) -> String:
	match typeof(v):
		TYPE_NIL: return "nil"
		TYPE_BOOL: return "boolean"
		TYPE_FLOAT, TYPE_INT: return "number"
		TYPE_STRING: return "string"
		TYPE_DICTIONARY: return "table"
		TYPE_CALLABLE: return "function"
	return "userdata"

func _to_str(v) -> String:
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
