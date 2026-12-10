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
	OP_DECL,
	OP_CLOSURE, OP_GETU, OP_SETU
}

var code: Array = []
var scopes: Array = []      # стек словарей: {"names": {name: index}}
var locals_count := 0       # счётчик слотов текущей функции
var break_stack: Array = [] # списки адресов JMP для патча 'break'
var loop_breaks: Array = [] # текущий список break-адресов

# --- Замыкания (upvalues) ---
# fstack хранит контексты ВНЕШНИХ функций, пока компилируется вложенная.
# Каждый контекст: code/scopes/locals_count/upvals/upval_keys/decl/boxed/
# break_stack/loop_breaks. Текущая функция — то, что лежит в полях выше.
var fstack: Array = []
var cur_upvals: Array = []          # [{kind:"local"|"upval", idx:int}]
var cur_upval_keys: Dictionary = {} # имя -> индекс upvalue в этой функции
var cur_decl: Dictionary = {}       # индекс локали -> адрес OP_DECL
var cur_boxed: Dictionary = {}      # индексы локалей, захваченных замыканием

func compile(program: Array) -> Dictionary:
	code = []
	scopes = []
	locals_count = 0
	loop_breaks = []
	fstack = []
	cur_upvals = []
	cur_upval_keys = {}
	cur_decl = {}
	cur_boxed = {}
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

func _declare_local(name: String, line: int = 0) -> int:
	var idx := locals_count
	locals_count += 1
	scopes.back()["names"][name] = idx
	# OP_DECL: arg=1 означает «значение живёт в коробке» (захвачено
	# замыканием). Флаг проставляется позже, если вложенная функция
	# обратится к этой локали.
	cur_decl[idx] = emit(OP_DECL, 0, null, line)
	return idx

func _resolve(name: String) -> Dictionary:
	for s in range(scopes.size() - 1, -1, -1):
		if scopes[s]["names"].has(name):
			return {"kind": "local", "idx": scopes[s]["names"][name]}
	# Не локаль текущей функции — возможно, это upvalue внешней функции.
	var owner := _find_owner(name)
	if owner < 0:
		return {"kind": "global"}
	var upidx := _upval_for(fstack.size(), name, owner)
	if upidx < 0:
		return {"kind": "global"}
	return {"kind": "upval", "idx": upidx}

# Уровень (индекс в fstack) внешней функции, где объявлена name.
func _find_owner(name: String) -> int:
	for level in range(fstack.size() - 1, -1, -1):
		var ctx: Dictionary = fstack[level]
		var cscopes: Array = ctx["scopes"]
		for s in range(cscopes.size() - 1, -1, -1):
			if cscopes[s]["names"].has(name):
				return level
	return -1

func _ctx_local_idx(ctx: Dictionary, name: String) -> int:
	var cscopes: Array = ctx["scopes"]
	for s in range(cscopes.size() - 1, -1, -1):
		if cscopes[s]["names"].has(name):
			return int(cscopes[s]["names"][name])
	return -1

# Зарегистрировать upvalue-слот в функции уровня level. Возвращает индекс
# в её списке upvalues (для текущей функции — cur_upvals).
func _add_upval_slot(level: int, name: String, desc: Dictionary) -> int:
	var keys: Dictionary
	var arr: Array
	if level == fstack.size():
		keys = cur_upval_keys
		arr = cur_upvals
	else:
		var ctx: Dictionary = fstack[level]
		keys = ctx["upval_keys"]
		arr = ctx["upvals"]
	if keys.has(name):
		return int(keys[name])
	arr.append(desc)
	keys[name] = arr.size() - 1
	return arr.size() - 1

# Получить upvalue-дескриптор для функции уровня cur_level, ссылающейся на
# name, объявленную в функции уровня owner. По пути помечает локали
# «коробочными», чтобы замыкание и внешняя функция видели одно значение.
func _upval_for(cur_level: int, name: String, owner: int) -> int:
	if cur_level - 1 == owner:
		var pctx: Dictionary = fstack[owner]
		var idx := _ctx_local_idx(pctx, name)
		if idx < 0:
			return -1
		pctx["boxed"][idx] = true
		var decl: Dictionary = pctx["decl"]
		if decl.has(idx):
			(pctx["code"] as Array)[int(decl[idx])][1] = 1
		return _add_upval_slot(cur_level, name, {"kind": "local", "idx": idx})
	# Сначала промежуточная функция должна сама получить этот upvalue.
	var parent_slot := _upval_for(cur_level - 1, name, owner)
	if parent_slot < 0:
		return -1
	return _add_upval_slot(cur_level, name, {"kind": "upval", "idx": parent_slot})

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
			var idx := _declare_local(st["name"], int(st.get("line", 0)))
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
			elif r.kind == "upval":
				emit(OP_SETU, r.idx, null, int(st.get("line", 0)))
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
			emit(OP_CLOSURE, closure, null, line)
			emit(OP_SETG, st["name"], null, line)
			emit(OP_POP, null, null, line)
		"localfunc":
			var line3 := int(st.get("line", 0))
			var lidx := _declare_local(st["name"], line3)
			var closure3 := _compile_function(st["params"], st["body"], st["name"])
			emit(OP_CLOSURE, closure3, null, line3)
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
	var idx_end := _declare_local("__end", line)
	var idx_step := _declare_local("__step", line)
	var idx_var := _declare_local(st["var"], line)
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
	var idx_iter := _declare_local("__iter", line)
	var idx_k := _declare_local(st["vars"][0], line)
	var idx_v := -1
	if st["vars"].size() > 1:
		idx_v = _declare_local(st["vars"][1], line)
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
	# Контекст внешней функции замораживаем и кладём в стек: во время
	# компиляции тела вложенной функции к нему будут обращаться замыкания.
	var parent_ctx := {
		"code": code,
		"scopes": scopes,
		"locals_count": locals_count,
		"loop_breaks": loop_breaks,
		"break_stack": break_stack,
		"upvals": cur_upvals,
		"upval_keys": cur_upval_keys,
		"decl": cur_decl,
		"boxed": cur_boxed,
	}
	fstack.append(parent_ctx)
	code = []
	scopes = []
	locals_count = 0
	loop_breaks = []
	break_stack = []
	cur_upvals = []
	cur_upval_keys = {}
	cur_decl = {}
	cur_boxed = {}
	_promote()
	# параметры - первые слоты локалей
	for p in params:
		scopes.back()["names"][p] = locals_count
		locals_count += 1
	var err := _compile_block(body)
	var fn_code := code
	var fn_upvals := cur_upvals
	var fn_decl := cur_decl
	var fn_boxed := cur_boxed
	# Захваченные параметры не имеют OP_DECL — их «коробки» создаст VM при
	# входе в функцию.
	var boxed_params: Array = []
	for idx in fn_boxed.keys():
		if not fn_decl.has(idx):
			boxed_params.append(int(idx))
	# Восстанавливаем внешнюю функцию.
	code = parent_ctx["code"]
	scopes = parent_ctx["scopes"]
	locals_count = parent_ctx["locals_count"]
	loop_breaks = parent_ctx["loop_breaks"]
	break_stack = parent_ctx["break_stack"]
	cur_upvals = parent_ctx["upvals"]
	cur_upval_keys = parent_ctx["upval_keys"]
	cur_decl = parent_ctx["decl"]
	cur_boxed = parent_ctx["boxed"]
	fstack.pop_back()
	if err != "":
		return {"kind": "func", "code": [], "params": params.size(),
				"name": name, "error": err, "upvals": [], "boxed_params": []}
	emit_in(fn_code, OP_PUSHK, null, null, 0)
	emit_in(fn_code, OP_RET, null, null, 0)
	return {
		"kind": "func", "code": fn_code, "params": params.size(),
		"name": name, "error": "",
		"upvals": fn_upvals, "boxed_params": boxed_params,
	}

# emit для уже собранного массива (тело вложенной функции).
func emit_in(target: Array, op: int, a = null, b = null, line: int = 0) -> int:
	target.append([op, a, b, line])
	return target.size() - 1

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
			elif r.kind == "upval":
				emit(OP_GETU, r.idx, null, int(e.get("line", 0)))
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
			emit(OP_CLOSURE, closure, null, int(e.get("line", 0)))
		_:
			emit(OP_PUSHK, null, null, 0)