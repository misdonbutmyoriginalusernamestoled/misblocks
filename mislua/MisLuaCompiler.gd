extends Object
class_name MisLuaCompiler

# ==================== MisLuaCompiler.gd ====================
# AST -> байткод. Инструкция: [op:int, arg, arg2, line:int].
# Адреса JMP/JF/FORCHECK - АБСОЛЮТНЫЕ (индекс инструкции в code).

enum {
	OP_PUSHK, OP_GETG, OP_SETG, OP_GETL, OP_SETL,
	OP_GETF, OP_SETF, OP_NEWTBL, OP_TBLSET, OP_DUP,
	OP_CALL, OP_SELF, OP_RET, OP_POP,
	OP_JMP, OP_JF, OP_JT, OP_FORCHECK, OP_ITER_NEXT,
	OP_BINOP, OP_UNOP, OP_LEN, OP_WAIT, OP_STOP,
	OP_DECL
}

var code: Array = []
var scopes: Array = []      # стек словарей: {"names": {name: index}}
var locals_count := 0       # счётчик слотов текущей функции
var break_stack: Array = [] # списки адресов JMP для патча 'break'
var loop_breaks: Array = [] # текущий список break-адресов

func compile(program: Array) -> Dictionary:
	code = []
	scopes = []
	locals_count = 0
	loop_breaks = []
	_promote()  # корневой scope
	var err = _compile_block(program)
	if err != "":
		return {"error": err}
	# main завершается возвратом nil
	emit(OP_PUSHK, null, null, 0)
	emit(OP_RET, null, null, 0)
	return {"code": code}

# ---------------------------------------------------------------- helpers

func emit(op: int, a = null, b = null, line: int = 0) -> int:
	code.append([op, a, b, line])
	return code.size() - 1

func patch(idx: int, dest: int):
	code[idx][1] = dest

func _promote():
	scopes.append({"names": {}})

func _pop_scope():
	if scopes.size() > 1:
		scopes.pop_back()

func _declare_local(name: String) -> int:
	var idx := locals_count
	locals_count += 1
	scopes.back()["names"][name] = idx
	return idx

func _resolve(name: String) -> Dictionary:
	for s in range(scopes.size() - 1, -1, -1):
		if scopes[s]["names"].has(name):
			return {"kind": "local", "idx": scopes[s]["names"][name]}
	return {"kind": "global"}

func _err(msg: String) -> String:
	return msg

# ---------------------------------------------------------------- statements

func _compile_block(stmts: Array) -> String:
	for st in stmts:
		if st is Dictionary and st.has("error"):
			return str(st.get("error", "parse error"))
		var e := _compile_stmt(st)
		if e != "":
			return e
	return ""

func _compile_stmt(st: Dictionary) -> String:
	match st["k"]:
		"local":
			var idx := _declare_local(st["name"])
			emit(OP_DECL, null, null, int(st.get("line", 0)))
			if st.get("init") != null:
				_compile_expr(st["init"])
			else:
				emit(OP_PUSHK, null, null, int(st.get("line", 0)))
			emit(OP_SETL, idx, null, int(st.get("line", 0)))
		"assign":
			var r := _resolve(st["name"])
			_compile_expr(st["value"])
			if r.kind == "local":
				emit(OP_SETL, r.idx, null, int(st.get("line", 0)))
			else:
				emit(OP_SETG, st["name"], null, int(st.get("line", 0)))
		"assign_field":
			_compile_expr(st["obj"])
			emit(OP_PUSHK, st["field"], null, int(st.get("line", 0)))
			_compile_expr(st["value"])
			emit(OP_SETF, null, null, int(st.get("line", 0)))
		"assign_index":
			_compile_expr(st["obj"])
			_compile_expr(st["index"])
			_compile_expr(st["value"])
			emit(OP_SETF, null, null, int(st.get("line", 0)))
		"call_stmt":
			# wait(...) компилируется в инструкцию OP_WAIT (пауза скрипта)
			var ex = st["expr"]
			if ex is Dictionary and ex.get("k", "") == "call" \
					and ex["fn"] is Dictionary and ex["fn"].get("k", "") == "var" \
					and ex["fn"].get("name", "") == "wait":
				# wait() без аргументов = пауза 0 (без него это был бы вызов
				# несуществующей глобальной функции wait)
				if ex["args"].size() >= 1:
					_compile_expr(ex["args"][0])
				else:
					emit(OP_PUSHK, 0.0, null, int(st.get("line", 0)))
				emit(OP_WAIT, null, null, int(st.get("line", 0)))
			else:
				_compile_expr(st["expr"])
				emit(OP_POP, null, null, int(st.get("line", 0)))
		"if":
			var line := int(st.get("line", 0))
			# if cond then ...
			_compile_expr(st["cond"])
			var jf_then := emit(OP_JF, 0, null, line)
			_compile_block(st["then"])
			var jmp_next := emit(OP_JMP, 0, null, line)
			patch(jf_then, code.size())
			for ei in st["elseifs"]:
				_compile_expr(ei[0])
				var jf_el := emit(OP_JF, 0, null, line)
				_compile_block(ei[1])
				var jmp_next2 := emit(OP_JMP, 0, null, line)
				patch(jf_el, code.size())
				patch(jmp_next, code.size())
				jmp_next = jmp_next2
			if not st["els"].is_empty():
				_compile_block(st["els"])
			patch(jmp_next, code.size())
		"while":
			var line := int(st.get("line", 0))
			var loop_start := code.size()
			_compile_expr(st["cond"])
			var jf_end := emit(OP_JF, 0, null, line)
			break_stack.append([])
			var saved := loop_breaks
			loop_breaks = break_stack.back()
			_compile_block(st["body"])
			loop_breaks = saved
			emit(OP_JMP, loop_start, null, line)
			var end_addr := code.size()
			patch(jf_end, end_addr)
			for b in break_stack.back():
				patch(b, end_addr)
			break_stack.pop_back()
		"for":
			_compile_for(st)
		"forin":
			_compile_forin(st)
		"function":
			var line := int(st.get("line", 0))
			var closure := _compile_function(st["params"], st["body"], st["name"])
			emit(OP_PUSHK, closure, null, line)
			emit(OP_SETG, st["name"], null, line)
			emit(OP_POP, null, null, line)
		"localfunc":
			var line3 := int(st.get("line", 0))
			var lidx := _declare_local(st["name"])
			emit(OP_DECL, null, null, line3)
			var closure3 := _compile_function(st["params"], st["body"], st["name"])
			emit(OP_PUSHK, closure3, null, line3)
			# Дублируем значение: одна копия уходит в local, вторая в globals.
			# Внутри тела имя резолвится как global, поэтому рекурсивные
			# local function (fib(n-1)) работают — классического upvalue нет.
			emit(OP_DUP, null, null, line3)
			emit(OP_SETL, lidx, null, line3)
			emit(OP_SETG, st["name"], null, line3)
		"return":
			var line := int(st.get("line", 0))
			if st.get("value") != null:
				_compile_expr(st["value"])
			else:
				emit(OP_PUSHK, null, null, line)
			emit(OP_RET, null, null, line)
		"break":
			if loop_breaks.is_empty():
				return "break outside of loop"
			var jmp := emit(OP_JMP, 0, null, int(st.get("line", 0)))
			loop_breaks.append(jmp)
		_:
			return "unknown statement: " + str(st.get("k", "?"))
	return ""

func _compile_for(st: Dictionary) -> String:
	var line := int(st.get("line", 0))
	_promote()
	var idx_end := _declare_local("__end")
	var idx_step := _declare_local("__step")
	var idx_var := _declare_local(st["var"])
	emit(OP_DECL, null, null, line)
	emit(OP_DECL, null, null, line)
	emit(OP_DECL, null, null, line)
	# var = start
	_compile_expr(st["start"])
	emit(OP_SETL, idx_var, null, line)
	# __end = end
	_compile_expr(st["end"])
	emit(OP_SETL, idx_end, null, line)
	# __step = step (или 1)
	if st.get("step") != null:
		_compile_expr(st["step"])
	else:
		emit(OP_PUSHK, 1.0, null, line)
	emit(OP_SETL, idx_step, null, line)
	# проверка
	var loop_start := code.size()
	emit(OP_GETL, idx_var, null, line)
	emit(OP_GETL, idx_end, null, line)
	emit(OP_GETL, idx_step, null, line)
	var fc := emit(OP_FORCHECK, 0, null, line)
	# тело
	break_stack.append([])
	var saved := loop_breaks
	loop_breaks = break_stack.back()
	_compile_block(st["body"])
	loop_breaks = saved
	# инкремент
	emit(OP_GETL, idx_var, null, line)
	emit(OP_GETL, idx_step, null, line)
	emit(OP_BINOP, "+", null, line)
	emit(OP_SETL, idx_var, null, line)
	emit(OP_JMP, loop_start, null, line)
	var end_addr := code.size()
	patch(fc, end_addr)
	for b in break_stack.back():
		patch(b, end_addr)
	break_stack.pop_back()
	_pop_scope()
	return ""

func _compile_forin(st: Dictionary) -> String:
	var line := int(st.get("line", 0))
	_promote()
	var idx_iter := _declare_local("__iter")
	emit(OP_DECL, null, null, line)
	var idx_k := _declare_local(st["vars"][0])
	emit(OP_DECL, null, null, line)
	var idx_v := -1
	if st["vars"].size() > 1:
		idx_v = _declare_local(st["vars"][1])
		emit(OP_DECL, null, null, line)
	# iter = pairs(t)
	_compile_expr(st["iter"])
	emit(OP_SETL, idx_iter, null, line)
	# цикл: ITER_NEXT читает итератор из локали и кладёт k, v на стек
	var loop_start := code.size()
	emit(OP_ITER_NEXT, idx_iter, null, line)
	if idx_v >= 0:
		emit(OP_SETL, idx_v, null, line)
	emit(OP_SETL, idx_k, null, line)
	# k ~= nil ?
	emit(OP_GETL, idx_k, null, line)
	emit(OP_PUSHK, null, null, line)
	emit(OP_BINOP, "~=", null, line)
	var jf_end := emit(OP_JF, 0, null, line)
	# тело
	break_stack.append([])
	var saved := loop_breaks
	loop_breaks = break_stack.back()
	_compile_block(st["body"])
	loop_breaks = saved
	emit(OP_JMP, loop_start, null, line)
	var end_addr := code.size()
	patch(jf_end, end_addr)
	for b in break_stack.back():
		patch(b, end_addr)
	break_stack.pop_back()
	_pop_scope()
	return ""

func _compile_function(params: Array, body: Array, name: String) -> Dictionary:
	var old_code := code
	var old_scopes := scopes
	var old_locals := locals_count
	var old_breaks := loop_breaks
	code = []
	scopes = []
	locals_count = 0
	loop_breaks = []
	_promote()
	# параметры - первые слоты локалей
	for p in params:
		scopes.back()["names"][p] = locals_count
		locals_count += 1
	var err := _compile_block(body)
	if err != "":
		return {"kind": "func", "code": [], "params": params.size(), "name": name, "error": err}
	emit(OP_PUSHK, null, null, 0)
	emit(OP_RET, null, null, 0)
	var fn_code := code
	code = old_code
	scopes = old_scopes
	locals_count = old_locals
	loop_breaks = old_breaks
	return {"kind": "func", "code": fn_code, "params": params.size(), "name": name, "error": ""}

# ---------------------------------------------------------------- expressions

func _compile_expr(e: Dictionary):
	match e["k"]:
		"num":
			# Сохраняем int для целых литералов (иначе 1.0 != 1 в Dictionary-ключах таблиц)
			emit(OP_PUSHK, e["v"], null, int(e.get("line", 0)))
		"str":
			emit(OP_PUSHK, str(e["v"]), null, int(e.get("line", 0)))
		"bool":
			emit(OP_PUSHK, bool(e["v"]), null, int(e.get("line", 0)))
		"nil":
			emit(OP_PUSHK, null, null, int(e.get("line", 0)))
		"var":
			var r := _resolve(e["name"])
			if r.kind == "local":
				emit(OP_GETL, r.idx, null, int(e.get("line", 0)))
			else:
				emit(OP_GETG, e["name"], null, int(e.get("line", 0)))
		"get":
			_compile_expr(e["obj"])
			if typeof(e["key"]) == TYPE_STRING:
				emit(OP_PUSHK, e["key"], null, int(e.get("line", 0)))
			else:
				_compile_expr(e["key"])
			emit(OP_GETF, null, null, int(e.get("line", 0)))
		"call":
			_compile_expr(e["fn"])
			for a in e["args"]:
				_compile_expr(a)
			emit(OP_CALL, e["args"].size(), null, int(e.get("line", 0)))
		"call_method":
			_compile_expr(e["obj"])
			emit(OP_SELF, e["name"], null, int(e.get("line", 0)))
			for a in e["args"]:
				_compile_expr(a)
			emit(OP_CALL, e["args"].size() + 1, null, int(e.get("line", 0)))
		"table":
			var line := int(e.get("line", 0))
			emit(OP_NEWTBL, null, null, line)
			var pos := 1
			for f in e["fields"]:
				emit(OP_DUP, null, null, line)
				if f["key"] == null:
					# позиционные индексы - ЦЕЛЫЕ (иначе 1.0 != 1 в Dictionary)
					emit(OP_PUSHK, pos, null, line)
					pos += 1
				elif typeof(f["key"]) == TYPE_STRING:
					emit(OP_PUSHK, f["key"], null, line)
				else:
					_compile_expr(f["key"])
				_compile_expr(f["value"])
				emit(OP_TBLSET, null, null, line)
		"bin":
			if e["op"] == "and":
				# [l] -> DUP -> [l,l] -> JF end (falsy: результат l) -> POP -> [r]
				_compile_expr(e["l"])
				emit(OP_DUP, null, null, int(e.get("line", 0)))
				var jf := emit(OP_JF, 0, null, int(e.get("line", 0)))
				emit(OP_POP, null, null, int(e.get("line", 0)))
				_compile_expr(e["r"])
				patch(jf, code.size())
			elif e["op"] == "or":
				# [l] -> DUP -> [l,l] -> JT end (truthy: результат l) -> POP -> [r]
				_compile_expr(e["l"])
				emit(OP_DUP, null, null, int(e.get("line", 0)))
				var jt := emit(OP_JT, 0, null, int(e.get("line", 0)))
				emit(OP_POP, null, null, int(e.get("line", 0)))
				_compile_expr(e["r"])
				patch(jt, code.size())
			else:
				_compile_expr(e["l"])
				_compile_expr(e["r"])
				emit(OP_BINOP, e["op"], null, int(e.get("line", 0)))
		"un":
			_compile_expr(e["x"])
			emit(OP_UNOP, e["op"], null, int(e.get("line", 0)))
		"anfunc":
			var closure := _compile_function(e["params"], e["body"], "<anonymous>")
			emit(OP_PUSHK, closure, null, int(e.get("line", 0)))
		_:
			emit(OP_PUSHK, null, null, 0)