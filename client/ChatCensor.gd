extends RefCounted

const HARD_TERMS := [
	"nigger", "nigga", "niggas", "niggah", "niggress",
	"faggot", "fagot", "faggots", "fags",
	"bitch", "bitches", "bitching",
	"cunt", "cunts",
	"whore", "whores",
	"slut", "sluts",
	"tranny", "trannies",
	"retard", "retards", "retarded",
	"kike", "spic", "spics", "chink", "chinks", "wetback",
	"coon", "coons",
	"пидор", "пидорас", "пидарас", "пидорасы", "пидоры",
	"педофил", "педофилы",
	"шлюха", "шлюхи",
	"ниггер", "ниггеры", "нига",
	"жид", "жиды", "хач", "хачи", "чурка", "чурки", "даун", "дауны",
	"негр", "негры",
	"fotze", "schwuchtel", "neger", "negerin",
	"maricon", "negrata",
	"pede", "negre",
	"frocio", "negro", "negri",
	"pedał", "pedal", "żyd", "zyd",
]

const LEET := {
	"0": "o", "1": "i", "2": "z", "3": "e", "4": "a", "5": "s",
	"6": "g", "7": "t", "8": "b", "9": "g", "@": "a", "$": "s",
	"!": "i", "|": "l", "+": "t",
}

const HOMOGLYPHS := {
	"а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "e",
	"ж": "zh", "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m",
	"н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u",
	"ф": "f", "х": "h", "ц": "c", "ч": "ch", "ш": "sh", "щ": "sch", "ъ": "",
	"ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya",
	"і": "i", "ї": "i", "є": "e", "ґ": "g", "ј": "j", "ѕ": "s", "һ": "h",
	"ԁ": "d", "ԛ": "q", "ԝ": "w",
	"α": "a", "β": "b", "γ": "y", "δ": "d", "ε": "e", "ζ": "z", "η": "n",
	"θ": "o", "ι": "i", "κ": "k", "λ": "l", "μ": "m", "ν": "v", "ξ": "x",
	"ο": "o", "π": "n", "ρ": "p", "σ": "o", "τ": "t", "υ": "u", "φ": "f",
	"χ": "x", "ψ": "w", "ω": "w",
	"à": "a", "á": "a", "â": "a", "ã": "a", "ä": "a", "å": "a",
	"è": "e", "é": "e", "ê": "e", "ë": "e", "ì": "i", "í": "i",
	"î": "i", "ï": "i", "ò": "o", "ó": "o", "ô": "o", "õ": "o",
	"ö": "o", "ù": "u", "ú": "u", "û": "u", "ü": "u", "ç": "c",
	"ñ": "n", "ý": "y", "ÿ": "y", "š": "s", "ž": "z", "ć": "c",
	"č": "c", "ě": "e", "ř": "r", "ů": "u", "ń": "n", "ł": "l",
	"ą": "a", "ę": "e", "ś": "s", "ż": "z", "ź": "z",
}

const ZERO_WIDTH := ["\u200b", "\u200c", "\u200d", "\u200e", "\u200f",
	"\u202a", "\u202b", "\u202c", "\u202d", "\u202e", "\u2060", "\u2061",
	"\u2062", "\u2063", "\u2064", "\ufeff"]

static var _patterns: Array = []

static func _ensure_patterns() -> void:
	if not _patterns.is_empty():
		return
	for term in HARD_TERMS:
		var folded := fold(term)
		if folded.is_empty():
			continue
		var pattern := ""
		for i in folded.length():
			pattern += folded.substr(i, 1) + "+"
		var re := RegEx.new()
		if re.compile(pattern) == OK:
			_patterns.append(re)

static func fold(text: String) -> String:
	var lowered := text.to_lower()
	var mapped := ""
	for i in lowered.length():
		var ch := lowered.substr(i, 1)
		if ZERO_WIDTH.has(ch):
			continue
		if HOMOGLYPHS.has(ch):
			mapped += HOMOGLYPHS[ch]
		else:
			mapped += ch
	var out := ""
	for i in mapped.length():
		var ch := mapped.substr(i, 1)
		if LEET.has(ch):
			ch = LEET[ch]
		for j in ch.length():
			var part := ch.substr(j, 1)
			var code := part.unicode_at(0)
			if (code >= 97 and code <= 122) or (code >= 1072 and code <= 1103):
				out += part
	return out

static func matches_hard_term(text: String) -> bool:
	_ensure_patterns()
	var normalized := fold(text)
	for re in _patterns:
		if re.search(normalized) != null:
			return true
	return false

static func sanitize(text: String, replacement: String = "[message hidden]") -> String:
	if matches_hard_term(text):
		return replacement
	return text
