extends Object
class_name MisLuaLexer

# ==================== MisLuaLexer.gd ====================
# Лексер диалекта MisLua: текст -> токены.
# Токен: {"type": int, "value": Variant, "line": int}

enum {
	TK_EOF, TK_NAME, TK_NUMBER, TK_STRING,
	TK_LOCAL, TK_FUNCTION, TK_END, TK_IF, TK_THEN, TK_ELSEIF, TK_ELSE,
	TK_WHILE, TK_DO, TK_FOR, TK_IN, TK_RETURN, TK_BREAK,
	TK_NIL, TK_TRUE, TK_FALSE, TK_AND, TK_OR, TK_NOT,
	TK_PLUS, TK_MINUS, TK_STAR, TK_SLASH, TK_PERCENT, TK_CARET,
	TK_DOTDOT, TK_EQ, TK_NE, TK_LT, TK_GT, TK_LE, TK_GE,
	TK_ASSIGN, TK_LPAREN, TK_RPAREN, TK_LBRACE, TK_RBRACE,
	TK_LBRACKET, TK_RBRACKET, TK_COMMA, TK_DOT, TK_COLON, TK_SEMI, TK_HASH
}

const KEYWORDS := {
	"local": TK_LOCAL, "function": TK_FUNCTION, "end": TK_END,
	"if": TK_IF, "then": TK_THEN, "elseif": TK_ELSEIF, "else": TK_ELSE,
	"while": TK_WHILE, "do": TK_DO, "for": TK_FOR, "in": TK_IN,
	"return": TK_RETURN, "break": TK_BREAK,
	"nil": TK_NIL, "true": TK_TRUE, "false": TK_FALSE,
	"and": TK_AND, "or": TK_OR, "not": TK_NOT
}

var _src := ""
var _pos := 0
var _line := 1
var tokens: Array = []

# Возвращает {"tokens": [...]} или {"error": "...", "line": N}
func tokenize(source: String) -> Dictionary:
	_src = source
	_pos = 0
	_line = 1
	tokens = []
	var err := _scan_all()
	if err != "":
		return {"error": err, "line": _line}
	tokens.append(_tok(TK_EOF, null))
	return {"tokens": tokens}

func _tok(type: int, value) -> Dictionary:
	return {"type": type, "value": value, "line": _line}

func _peek() -> String:
	if _pos < _src.length():
		return _src[_pos]
	return ""

func _peek2() -> String:
	if _pos + 1 < _src.length():
		return _src[_pos + 1]
	return ""

func _advance() -> String:
	var ch := _peek()
	_pos += 1
	if ch == "\n":
		_line += 1
	return ch

func _scan_all() -> String:
	while _pos < _src.length():
		var ch := _peek()
		# пробелы
		if ch == " " or ch == "\t" or ch == "\r" or ch == "\n":
			_advance()
			continue
		# комментарий: -- до конца строки
		if ch == "-" and _peek2() == "-":
			while _pos < _src.length() and _peek() != "\n":
				_advance()
			continue
		# числа
		if ch.is_valid_int() or ch == ".":
			if ch.is_valid_int():
				var num_str := ""
				while _pos < _src.length() and (_peek().is_valid_int() or _peek() == "."):
					num_str += _advance()
				# Важно: целые числа без точки -> int, иначе Dictionary различает ключи int 1 и float 1.0
				var has_dot := num_str.contains(".")
				tokens.append(_tok(TK_NUMBER, num_str.to_int() if not has_dot else num_str.to_float()))
				continue
		# строки
		if ch == "\"" or ch == "'":
			var err := _scan_string(ch)
			if err != "":
				return err
			continue
		# имена/ключевые слова
		if ch.is_valid_identifier() or ch == "_":
			var name := ""
			while _pos < _src.length() and (_peek().is_valid_identifier() or _peek().is_valid_int() or _peek() == "_"):
				name += _advance()
			if KEYWORDS.has(name):
				tokens.append(_tok(KEYWORDS[name], name))
			else:
				tokens.append(_tok(TK_NAME, name))
			continue
		# операторы/символы
		var two := ch + _peek2()
		match two:
			"..":
				_advance(); _advance()
				tokens.append(_tok(TK_DOTDOT, ".."))
				continue
			"==":
				_advance(); _advance()
				tokens.append(_tok(TK_EQ, "=="))
				continue
			"~=":
				_advance(); _advance()
				tokens.append(_tok(TK_NE, "~="))
				continue
			"<=":
				_advance(); _advance()
				tokens.append(_tok(TK_LE, "<="))
				continue
			">=":
				_advance(); _advance()
				tokens.append(_tok(TK_GE, ">="))
				continue
		match ch:
			"+": _advance(); tokens.append(_tok(TK_PLUS, "+"))
			"-": _advance(); tokens.append(_tok(TK_MINUS, "-"))
			"*": _advance(); tokens.append(_tok(TK_STAR, "*"))
			"/": _advance(); tokens.append(_tok(TK_SLASH, "/"))
			"%": _advance(); tokens.append(_tok(TK_PERCENT, "%"))
			"^": _advance(); tokens.append(_tok(TK_CARET, "^"))
			"=": _advance(); tokens.append(_tok(TK_ASSIGN, "="))
			"<": _advance(); tokens.append(_tok(TK_LT, "<"))
			">": _advance(); tokens.append(_tok(TK_GT, ">"))
			"(": _advance(); tokens.append(_tok(TK_LPAREN, "("))
			")": _advance(); tokens.append(_tok(TK_RPAREN, ")"))
			"{": _advance(); tokens.append(_tok(TK_LBRACE, "{"))
			"}": _advance(); tokens.append(_tok(TK_RBRACE, "}"))
			"[": _advance(); tokens.append(_tok(TK_LBRACKET, "["))
			"]": _advance(); tokens.append(_tok(TK_RBRACKET, "]"))
			",": _advance(); tokens.append(_tok(TK_COMMA, ","))
			".": _advance(); tokens.append(_tok(TK_DOT, "."))
			":": _advance(); tokens.append(_tok(TK_COLON, ":"))
			";": _advance(); tokens.append(_tok(TK_SEMI, ";"))
			"#": _advance(); tokens.append(_tok(TK_HASH, "#"))
			_:
				return "unexpected character '" + ch + "'"
	return ""

func _scan_string(quote: String) -> String:
	_advance()  # открывающая кавычка
	var value := ""
	while _pos < _src.length():
		var ch := _advance()
		if ch == quote:
			tokens.append(_tok(TK_STRING, value))
			return ""
		if ch == "\\":
			if _pos >= _src.length():
				return "unfinished string"
			var esc := _advance()
			match esc:
				"n": value += "\n"
				"t": value += "\t"
				"r": value += "\r"
				"\\": value += "\\"
				"\"": value += "\""
				"'": value += "'"
				_:
					value += esc
		else:
			value += ch
	return "unfinished string"