extends Object
class_name MisLuaParser

# ==================== MisLuaParser.gd ====================
# Recursive descent: tokens -> AST (Dictionary nodes).
# Language reference: docs/en/mislua.md.

var _tokens: Array = []
var _pos := 0
# Фатальная синтаксическая ошибка (например, незакрытая скобка): как только
# _expect не находит ожидаемый токен, парсинг останавливается с этой ошибкой.
var _fatal: Dictionary = {}

func parse(tokens: Array) -> Dictionary:
	_tokens = tokens
	_pos = 0
	_fatal = {}
	var stmts: Array = []
	while not _check(MisLuaLexer.TK_EOF):
		var s = _statement()
		if s is Dictionary and s.has("error"):
			return s
		stmts.append(s)
	if not _fatal.is_empty():
		return _fatal
	return {"program": stmts}

# ---------------------------------------------------------------- helpers

func _cur() -> Dictionary:
	# При фатальной ошибке выдаём EOF: все циклы/проверки завершаются,
	# а parse() возвращает _fatal.
	if not _fatal.is_empty():
		return {"type": MisLuaLexer.TK_EOF, "value": null, "line": int(_fatal.get("line", 0))}
	return _tokens[_pos]

func _peek_tok() -> Dictionary:
	if _pos + 1 < _tokens.size():
		return _tokens[_pos + 1]
	return _tokens[_tokens.size() - 1]

func _check(type: int) -> bool:
	return _cur()["type"] == type

func _match(type: int) -> bool:
	if _check(type):
		_pos += 1
		return true
	return false

func _expect(type: int, what: String) -> Dictionary:
	if _check(type):
		var t := _cur()
		_pos += 1
		return t
	if _fatal.is_empty():
		var cur: Dictionary = _tokens[_pos] if _pos < _tokens.size() else {"value": "?", "line": 0}
		_fatal = {
			"error": "expected " + what + " but found '" + str(cur.get("value", "?")) + "'",
			"line": int(cur.get("line", 0))
		}
	return _fatal

func _err(msg: String) -> Dictionary:
	return {"error": msg, "line": _cur()["line"]}

# Имена свойств и методов после '.' / ':' могут совпадать с ключевыми
# словами: players.local, obj.end, obj.for и т.п. Лексер отдаёт их не как
# TK_NAME, а отдельными типами, из-за чего _expect(TK_NAME) падал с
# «expected field name but found 'local'». Здесь принимаем оба варианта.
const PROPERTY_KEYWORDS := [
	MisLuaLexer.TK_LOCAL, MisLuaLexer.TK_FUNCTION, MisLuaLexer.TK_END,
	MisLuaLexer.TK_IF, MisLuaLexer.TK_THEN, MisLuaLexer.TK_ELSEIF,
	MisLuaLexer.TK_ELSE, MisLuaLexer.TK_WHILE, MisLuaLexer.TK_DO,
	MisLuaLexer.TK_FOR, MisLuaLexer.TK_IN, MisLuaLexer.TK_RETURN,
	MisLuaLexer.TK_BREAK, MisLuaLexer.TK_NIL, MisLuaLexer.TK_TRUE,
	MisLuaLexer.TK_FALSE, MisLuaLexer.TK_AND, MisLuaLexer.TK_OR,
	MisLuaLexer.TK_NOT
]

func _expect_property(what: String) -> Dictionary:
	var t := _cur()
	if int(t.get("type", -1)) == MisLuaLexer.TK_NAME \
			or PROPERTY_KEYWORDS.has(int(t.get("type", -1))):
		_pos += 1
		return t
	if _fatal.is_empty():
		_fatal = {
			"error": "expected " + what + " but found '" + str(t.get("value", "?")) + "'",
			"line": int(t.get("line", 0))
		}
	return _fatal

func _semicolon():
	_match(MisLuaLexer.TK_SEMI)

# ---------------------------------------------------------------- statements

func _statement() -> Dictionary:
	var t := _cur()
	match t["type"]:
		MisLuaLexer.TK_LOCAL:
			return _stmt_local()
		MisLuaLexer.TK_FUNCTION:
			return _stmt_function()
		MisLuaLexer.TK_IF:
			return _stmt_if()
		MisLuaLexer.TK_WHILE:
			return _stmt_while()
		MisLuaLexer.TK_FOR:
			return _stmt_for()
		MisLuaLexer.TK_RETURN:
			return _stmt_return()
		MisLuaLexer.TK_BREAK:
			_pos += 1
			_semicolon()
			return {"k": "break", "line": t["line"]}
		_:
			return _stmt_expr_or_assign()

func _stmt_local() -> Dictionary:
	var line: int = _cur()["line"]
	_pos += 1  # local
	# local function name(params) body end — локальная функция
	if _check(MisLuaLexer.TK_FUNCTION):
		_pos += 1
		var fn_name_tok := _expect(MisLuaLexer.TK_NAME, "function name")
		if fn_name_tok.has("error"):
			return fn_name_tok
		var params: Array = _params()
		if params.size() == 1 and typeof(params[0]) == TYPE_DICTIONARY and params[0].has("error"):
			return params[0]
		var body = _block([MisLuaLexer.TK_END])
		if body is Dictionary and body.has("error"):
			return body
		_expect(MisLuaLexer.TK_END, "'end'")
		_semicolon()
		return {"k": "localfunc", "name": fn_name_tok["value"], "params": params, "body": body, "line": line}
	var name_tok := _expect(MisLuaLexer.TK_NAME, "variable name")
	if name_tok.has("error"):
		return name_tok
	var init = null
	if _match(MisLuaLexer.TK_ASSIGN):
		init = _expr()
		if init is Dictionary and init.has("error"):
			return init
	_semicolon()
	return {"k": "local", "name": name_tok["value"], "init": init, "line": line}

func _stmt_function() -> Dictionary:
	var line: int = _cur()["line"]
	_pos += 1  # function
	var name_tok := _expect(MisLuaLexer.TK_NAME, "function name")
	if name_tok.has("error"):
		return name_tok
	var params: Array = []
	var p = _params()
	if p is Dictionary and p.has("error"):
		return p
	params = p
	var body = _block([MisLuaLexer.TK_END])
	if body is Dictionary and body.has("error"):
		return body
	_expect(MisLuaLexer.TK_END, "'end'")
	_semicolon()
	return {"k": "function", "name": name_tok["value"], "params": params, "body": body, "line": line}

func _stmt_if() -> Dictionary:
	var line: int = _cur()["line"]
	_pos += 1  # if
	var cond = _expr()
	if cond is Dictionary and cond.has("error"):
		return cond
	_expect(MisLuaLexer.TK_THEN, "'then'")
	var then_block = _block([MisLuaLexer.TK_ELSEIF, MisLuaLexer.TK_ELSE, MisLuaLexer.TK_END])
	if then_block is Dictionary and then_block.has("error"):
		return then_block
	var elseifs: Array = []
	var els: Array = []
	while _match(MisLuaLexer.TK_ELSEIF):
		var c = _expr()
		if c is Dictionary and c.has("error"):
			return c
		_expect(MisLuaLexer.TK_THEN, "'then'")
		var b = _block([MisLuaLexer.TK_ELSEIF, MisLuaLexer.TK_ELSE, MisLuaLexer.TK_END])
		if b is Dictionary and b.has("error"):
			return b
		elseifs.append([c, b])
	if _match(MisLuaLexer.TK_ELSE):
		var els_res = _block([MisLuaLexer.TK_END])
		if els_res is Dictionary and els_res.has("error"):
			return els_res
		els = els_res
	_expect(MisLuaLexer.TK_END, "'end'")
	_semicolon()
	return {"k": "if", "cond": cond, "then": then_block, "elseifs": elseifs, "els": els, "line": line}

func _stmt_while() -> Dictionary:
	var line: int = _cur()["line"]
	_pos += 1  # while
	var cond = _expr()
	if cond is Dictionary and cond.has("error"):
		return cond
	_expect(MisLuaLexer.TK_DO, "'do'")
	var body = _block([MisLuaLexer.TK_END])
	if body is Dictionary and body.has("error"):
		return body
	_expect(MisLuaLexer.TK_END, "'end'")
	_semicolon()
	return {"k": "while", "cond": cond, "body": body, "line": line}

func _stmt_for() -> Dictionary:
	var line: int = _cur()["line"]
	_pos += 1  # for
	var name_tok := _expect(MisLuaLexer.TK_NAME, "loop variable")
	if name_tok.has("error"):
		return name_tok
	# числовой for: for i = a, b (, c)?
	if _match(MisLuaLexer.TK_ASSIGN):
		var start = _expr()
		if start is Dictionary and start.has("error"):
			return start
		_expect(MisLuaLexer.TK_COMMA, "','")
		var end = _expr()
		if end is Dictionary and end.has("error"):
			return end
		var step = null
		if _match(MisLuaLexer.TK_COMMA):
			step = _expr()
			if step is Dictionary and step.has("error"):
				return step
		_expect(MisLuaLexer.TK_DO, "'do'")
		var body = _block([MisLuaLexer.TK_END])
		if body is Dictionary and body.has("error"):
			return body
		_expect(MisLuaLexer.TK_END, "'end'")
		_semicolon()
		return {"k": "for", "var": name_tok["value"], "start": start, "end": end, "step": step, "body": body, "line": line}
	# generic for: for k (, v)? in expr do
	var vars: Array = [name_tok["value"]]
	if _match(MisLuaLexer.TK_COMMA):
		var v2 := _expect(MisLuaLexer.TK_NAME, "loop variable")
		if v2.has("error"):
			return v2
		vars.append(v2["value"])
	_expect(MisLuaLexer.TK_IN, "'in'")
	var iter_expr = _expr()
	if iter_expr is Dictionary and iter_expr.has("error"):
		return iter_expr
	_expect(MisLuaLexer.TK_DO, "'do'")
	var body2 = _block([MisLuaLexer.TK_END])
	if body2 is Dictionary and body2.has("error"):
		return body2
	_expect(MisLuaLexer.TK_END, "'end'")
	_semicolon()
	return {"k": "forin", "vars": vars, "iter": iter_expr, "body": body2, "line": line}

func _stmt_return() -> Dictionary:
	var t := _cur()
	_pos += 1  # return
	var value = null
	if not _check(MisLuaLexer.TK_EOF) and not _check(MisLuaLexer.TK_END) \
			and not _check(MisLuaLexer.TK_ELSEIF) and not _check(MisLuaLexer.TK_ELSE) \
			and not _check(MisLuaLexer.TK_SEMI):
		value = _expr()
		if value is Dictionary and value.has("error"):
			return value
	_semicolon()
	return {"k": "return", "value": value, "line": t["line"]}

func _stmt_expr_or_assign() -> Dictionary:
	var line: int = _cur()["line"]
	var e = _expr()
	if e is Dictionary and e.has("error"):
		return e
	if _match(MisLuaLexer.TK_ASSIGN):
		var value = _expr()
		if value is Dictionary and value.has("error"):
			return value
		_semicolon()
		# преобразуем цель присваивания
		match e["k"]:
			"var":
				return {"k": "assign", "name": e["name"], "value": value, "line": line}
			"get":
				if typeof(e["key"]) == TYPE_STRING:
					return {"k": "assign_field", "obj": e["obj"], "field": e["key"], "value": value, "line": line}
				return {"k": "assign_index", "obj": e["obj"], "index": e["key"], "value": value, "line": line}
			_:
				return _err("invalid assignment target")
	# иначе это должен быть вызов
	if e["k"] != "call" and e["k"] != "call_method":
		return _err("unexpected expression")
	_semicolon()
	return {"k": "call_stmt", "expr": e, "line": line}

# Блок до любого из терминирующих токенов (не потребляет их).
func _block(terminators: Array) -> Array:
	var stmts: Array = []
	while true:
		if _check(MisLuaLexer.TK_EOF):
			return stmts
		if terminators.has(_cur()["type"]):
			return stmts
		var s := _statement()
		if s is Dictionary and s.has("error"):
			return [s]
		stmts.append(s)
	return stmts

func _params() -> Array:
	var out: Array = []
	_expect(MisLuaLexer.TK_LPAREN, "'('")
	if _match(MisLuaLexer.TK_RPAREN):
		return out
	while true:
		var t := _expect(MisLuaLexer.TK_NAME, "parameter name")
		if t.has("error"):
			return [t]
		out.append(t["value"])
		if not _match(MisLuaLexer.TK_COMMA):
			break
	_expect(MisLuaLexer.TK_RPAREN, "')'")
	return out

# ---------------------------------------------------------------- expressions

func _expr() -> Dictionary:
	return _or_expr()

func _or_expr() -> Dictionary:
	var left = _and_expr()
	if left is Dictionary and left.has("error"):
		return left
	while _match(MisLuaLexer.TK_OR):
		var right = _and_expr()
		if right is Dictionary and right.has("error"):
			return right
		left = {"k": "bin", "op": "or", "l": left, "r": right, "line": left.get("line", 0)}
	return left

func _and_expr() -> Dictionary:
	var left = _not_expr()
	if left is Dictionary and left.has("error"):
		return left
	while _match(MisLuaLexer.TK_AND):
		var right = _not_expr()
		if right is Dictionary and right.has("error"):
			return right
		left = {"k": "bin", "op": "and", "l": left, "r": right, "line": left.get("line", 0)}
	return left

func _not_expr() -> Dictionary:
	if _match(MisLuaLexer.TK_NOT):
		var x = _not_expr()
		if x is Dictionary and x.has("error"):
			return x
		return {"k": "un", "op": "not", "x": x, "line": x.get("line", 0)}
	return _cmp_expr()

func _cmp_expr() -> Dictionary:
	var left = _add_expr()
	if left is Dictionary and left.has("error"):
		return left
	while _check(MisLuaLexer.TK_EQ) or _check(MisLuaLexer.TK_NE) or _check(MisLuaLexer.TK_LT) \
			or _check(MisLuaLexer.TK_GT) or _check(MisLuaLexer.TK_LE) or _check(MisLuaLexer.TK_GE):
		var op_tok := _cur()
		_pos += 1
		var right = _add_expr()
		if right is Dictionary and right.has("error"):
			return right
		left = {"k": "bin", "op": op_tok["value"], "l": left, "r": right, "line": op_tok["line"]}
	return left

func _add_expr() -> Dictionary:
	var left = _mul_expr()
	if left is Dictionary and left.has("error"):
		return left
	while _check(MisLuaLexer.TK_PLUS) or _check(MisLuaLexer.TK_MINUS) or _check(MisLuaLexer.TK_DOTDOT):
		var op_tok := _cur()
		_pos += 1
		var right = _mul_expr()
		if right is Dictionary and right.has("error"):
			return right
		left = {"k": "bin", "op": op_tok["value"], "l": left, "r": right, "line": op_tok["line"]}
	return left

func _mul_expr() -> Dictionary:
	var left = _unary()
	if left is Dictionary and left.has("error"):
		return left
	while _check(MisLuaLexer.TK_STAR) or _check(MisLuaLexer.TK_SLASH) or _check(MisLuaLexer.TK_PERCENT) or _check(MisLuaLexer.TK_CARET):
		var op_tok := _cur()
		_pos += 1
		var right = _unary()
		if right is Dictionary and right.has("error"):
			return right
		left = {"k": "bin", "op": op_tok["value"], "l": left, "r": right, "line": op_tok["line"]}
	return left

func _unary() -> Dictionary:
	if _match(MisLuaLexer.TK_MINUS):
		var x = _unary()
		if x is Dictionary and x.has("error"):
			return x
		return {"k": "un", "op": "-", "x": x, "line": x.get("line", 0)}
	if _match(MisLuaLexer.TK_HASH):
		var x2 = _unary()
		if x2 is Dictionary and x2.has("error"):
			return x2
		return {"k": "un", "op": "#", "x": x2, "line": x2.get("line", 0)}
	return _postfix()

func _postfix() -> Dictionary:
	var base = _primary()
	if base is Dictionary and base.has("error"):
		return base
	while true:
		if _match(MisLuaLexer.TK_DOT):
			var name_tok := _expect_property("field name")
			if name_tok.has("error"):
				return name_tok
			base = {"k": "get", "obj": base, "key": name_tok["value"], "line": name_tok["line"]}
		elif _match(MisLuaLexer.TK_LBRACKET):
			var idx = _expr()
			if idx is Dictionary and idx.has("error"):
				return idx
			_expect(MisLuaLexer.TK_RBRACKET, "']'")
			base = {"k": "get", "obj": base, "key": idx, "line": base.get("line", 0)}
		elif _match(MisLuaLexer.TK_COLON):
			var name_tok2 := _expect_property("method name")
			if name_tok2.has("error"):
				return name_tok2
			var args: Array = _args()
			if args.size() == 1 and typeof(args[0]) == TYPE_DICTIONARY and args[0].has("error"):
				return args[0]
			base = {"k": "call_method", "obj": base, "name": name_tok2["value"], "args": args, "line": name_tok2["line"]}
		elif _check(MisLuaLexer.TK_LPAREN):
			# '(' потребляется внутри _args() (там же проверяется закрытие)
			var args2: Array = _args()
			if args2.size() == 1 and typeof(args2[0]) == TYPE_DICTIONARY and args2[0].has("error"):
				return args2[0]
			base = {"k": "call", "fn": base, "args": args2, "line": base.get("line", 0)}
		else:
			break
	return base

func _primary() -> Dictionary:
	var t := _cur()
	match t["type"]:
		MisLuaLexer.TK_NUMBER:
			_pos += 1
			return {"k": "num", "v": t["value"], "line": t["line"]}
		MisLuaLexer.TK_STRING:
			_pos += 1
			return {"k": "str", "v": t["value"], "line": t["line"]}
		MisLuaLexer.TK_TRUE:
			_pos += 1
			return {"k": "bool", "v": true, "line": t["line"]}
		MisLuaLexer.TK_FALSE:
			_pos += 1
			return {"k": "bool", "v": false, "line": t["line"]}
		MisLuaLexer.TK_NIL:
			_pos += 1
			return {"k": "nil", "line": t["line"]}
		MisLuaLexer.TK_NAME:
			_pos += 1
			return {"k": "var", "name": t["value"], "line": t["line"]}
		MisLuaLexer.TK_LPAREN:
			_pos += 1
			var e = _expr()
			if e is Dictionary and e.has("error"):
				return e
			_expect(MisLuaLexer.TK_RPAREN, "')'")
			return e
		MisLuaLexer.TK_FUNCTION:
			return _anon_function()
		MisLuaLexer.TK_LBRACE:
			return _table()
		_:
			return _err("unexpected token '" + str(t["value"]) + "'")

func _anon_function() -> Dictionary:
	var t := _cur()
	_pos += 1  # function
	var params: Array = _params()
	if params.size() == 1 and typeof(params[0]) == TYPE_DICTIONARY and params[0].has("error"):
		return params[0]
	var body = _block([MisLuaLexer.TK_END])
	if body is Dictionary and body.has("error"):
		return body
	_expect(MisLuaLexer.TK_END, "'end'")
	return {"k": "anfunc", "params": params, "body": body, "line": t["line"]}

func _table() -> Dictionary:
	var t := _cur()
	_pos += 1  # {
	var fields: Array = []
	if _match(MisLuaLexer.TK_RBRACE):
		return {"k": "table", "fields": fields, "line": t["line"]}
	while true:
		if _check(MisLuaLexer.TK_NAME) and _peek_tok()["type"] == MisLuaLexer.TK_ASSIGN:
			var name_tok := _cur()
			_pos += 2  # name =
			var value = _expr()
			if value is Dictionary and value.has("error"):
				return value
			fields.append({"key": name_tok["value"], "value": value})
		elif _match(MisLuaLexer.TK_LBRACKET):
			var idx = _expr()
			if idx is Dictionary and idx.has("error"):
				return idx
			_expect(MisLuaLexer.TK_RBRACKET, "']'")
			_expect(MisLuaLexer.TK_ASSIGN, "'='")
			var value2 = _expr()
			if value2 is Dictionary and value2.has("error"):
				return value2
			fields.append({"key": idx, "value": value2})
		else:
			var value3 = _expr()
			if value3 is Dictionary and value3.has("error"):
				return value3
			fields.append({"key": null, "value": value3})
		if not _match(MisLuaLexer.TK_COMMA):
			break
		if _match(MisLuaLexer.TK_RBRACE):
			return {"k": "table", "fields": fields, "line": t["line"]}
	_expect(MisLuaLexer.TK_RBRACE, "'}'")
	return {"k": "table", "fields": fields, "line": t["line"]}

func _args() -> Array:
	var out: Array = []
	_expect(MisLuaLexer.TK_LPAREN, "'('")
	if _match(MisLuaLexer.TK_RPAREN):
		return out
	while true:
		var e = _expr()
		if e is Dictionary and e.has("error"):
			return [e]
		out.append(e)
		if not _match(MisLuaLexer.TK_COMMA):
			break
	_expect(MisLuaLexer.TK_RPAREN, "')'")
	return out