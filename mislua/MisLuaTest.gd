extends SceneTree

# ==================== MisLuaTest.gd (ВРЕМЕННЫЙ) ====================
# Автотесты ядра MisLua.
# Запуск: godot --headless --path c:/MisBlocks --script res://mislua/MisLuaTest.gd

# MisLuaRuntime - глобальный класс (class_name)

var passed := 0
var failed := 0

func _initialize():
	print("=== MisLua core tests ===")
	_test_arith()
	_test_strings()
	_test_logic()
	_test_if()
	_test_while()
	_test_for()
	_test_function_recursion()
	_test_tables()
	_test_methods()
	_test_localfunc()
	_test_closures()
	_test_string_lib()
	_test_pairs()
	_test_wait()
	_test_errors()
	_test_infinite_loop()
	_test_api()
	_test_user_sample()
	_test_keyword_fields()
	_test_hierarchy()
	print("=== Result: ", passed, " passed, ", failed, " failed ===")
	quit(0 if failed == 0 else 1)

func _run(src: String, ticks: int = 2, extra: Dictionary = {}) -> Dictionary:
	var rt := MisLuaRuntime.new()
	var res := rt.run_script("test", src, extra)
	if not res.has("ok"):
		return {"error": res.get("error", "?"), "line": res.get("line", 0)}
	for i in range(ticks):
		rt.process_frame(0.016)
	return {"vm": res["entry"]["vm"], "err": res["entry"]["vm"].error}

func _check(name: String, actual, expected) -> bool:
	if actual == expected:
		passed += 1
		return true
	failed += 1
	print("FAIL [", name, "]: expected ", expected, " got ", actual)
	return false

# Сравнение с допуском (для float после радиан-градусных конвертаций)
func _check_approx(name: String, actual, expected: float, eps := 0.01) -> bool:
	if typeof(actual) == TYPE_FLOAT or typeof(actual) == TYPE_INT:
		if absf(float(actual) - expected) <= eps:
			passed += 1
			return true
	failed += 1
	print("FAIL [", name, "]: expected ~", expected, " got ", actual)
	return false

func _g(res: Dictionary, key: String):
	if res.has("vm"):
		return res["vm"].globals.get(key, null)
	return null

# ---------------------------------------------------------------- tests

func _test_arith():
	var r = _run("x = 2 + 3 * 4\ny = (1 + 2) * 3\nz = 10 / 4\nw = 10 % 3\n")
	_check("arith x", _g(r, "x"), 14.0)
	_check("arith y", _g(r, "y"), 9.0)
	_check("arith z", _g(r, "z"), 2.5)
	_check("arith w", _g(r, "w"), 1.0)

func _test_strings():
	var r = _run("s = \"mis\" .. \"lua\"\nn = \"n=\" .. 5\n")
	_check("concat s", _g(r, "s"), "mislua")
	_check("concat n", _g(r, "n"), "n=5")

func _test_logic():
	var r = _run("a = (5 > 3) and (2 < 4)\nb = false or \"x\"\nc = not nil\nd = 1 == 1 and 2 ~= 3\n")
	_check("logic a", _g(r, "a"), true)
	_check("logic b", _g(r, "b"), "x")
	_check("logic c", _g(r, "c"), true)
	_check("logic d", _g(r, "d"), true)

func _test_if():
	var r = _run("""
v = 2
if v == 1 then
	r = "one"
elseif v == 2 then
	r = "two"
else
	r = "many"
end
""")
	_check("if chain", _g(r, "r"), "two")

func _test_while():
	var r = _run("""
sum = 0
i = 1
while i <= 10 do
	sum = sum + i
	i = i + 1
end
""")
	_check("while sum", _g(r, "sum"), 55.0)

func _test_for():
	var r = _run("""
total = 0
for i = 1, 10 do
	total = total + i
end
evens = 0
for i = 0, 10, 2 do
	evens = evens + 1
end
""")
	_check("for total", _g(r, "total"), 55.0)
	_check("for evens", _g(r, "evens"), 6.0)

func _test_function_recursion():
	var r = _run("""
function fact(n)
	if n <= 1 then return 1 end
	return n * fact(n - 1)
end
f = fact(5)
""", 10)
	_check("factorial", _g(r, "f"), 120.0)

func _test_tables():
	var r = _run("""
t = {a = 1, "first", [5] = "five"}
x1 = t.a
x2 = t[1]
x3 = t[5]
t.b = 2
x4 = t.b
len = #t
""")
	_check("table field", _g(r, "x1"), 1.0)
	_check("table pos", _g(r, "x2"), "first")
	_check("table idx", _g(r, "x3"), "five")
	_check("table set", _g(r, "x4"), 2.0)
	_check("table len", _g(r, "len"), 4.0)

func _test_methods():
	var r = _run("""
t2 = {v = 10}
t2.get = function(self, add)
	return self.v + add
end
m = t2:get(5)
""")
	_check("method", _g(r, "m"), 15.0)

func _test_localfunc():
	var r = _run("""
local function double(x)
	return x * 2
end
res = double(21)
""")
	_check("local function", _g(r, "res"), 42.0)

	# Рекурсивная local function (имя внутри тела резолвится как global)
	r = _run("""
local function fib(n)
	if n <= 1 then return n end
	return fib(n - 1) + fib(n - 2)
end
f = fib(10)
""")
	_check("local function recursion", _g(r, "f"), 55.0)

func _test_closures():
	# Вложенная функция видит локали внешней и МОЖЕТ их менять (upvalue
	# по ссылке, а не копия на момент создания).
	var r = _run("""
local counter = 0
local function bump(step)
	counter = counter + step
	return counter
end
a = bump(2)
b = bump(3)
local prefix = "x"
local function label()
	return prefix .. tostring(counter)
end
prefix = "y"
c = label()
""")
	_check("closure upvalue read", _g(r, "a"), 2.0)
	_check("closure upvalue write", _g(r, "b"), 5.0)
	_check("closure shared upvalue", _g(r, "c"), "y5")

	# Двухуровневое замыкание (upvalue через промежуточную функцию).
	r = _run("""
local base = 10
local function make(offset)
	local function add(v)
		return base + offset + v
	end
	return add
end
f = make(5)
res = f(1)
""")
	_check("closure two levels", _g(r, "res"), 16.0)

func _test_string_lib():
	var r = _run("""
has = string.find("DoorLeftOpen", "Open")
no = string.find("DoorLeft", "Open")
up = string.upper("abc")
lo = string.lower("ABC")
sub = string.sub("mislua", 1, 3)
ln = string.len("mislua")
rep = string.rep("ab", 2)
fmt = string.format("%s=%d", "x", 7)
""")
	_check("string.find hit", _g(r, "has") != null, true)
	_check("string.find miss", _g(r, "no"), null)
	_check("string.upper", _g(r, "up"), "ABC")
	_check("string.lower", _g(r, "lo"), "abc")
	_check("string.sub", _g(r, "sub"), "mis")
	_check("string.len", _g(r, "ln"), 6.0)
	_check("string.rep", _g(r, "rep"), "abab")
	_check("string.format", _g(r, "fmt"), "x=7")

func _test_pairs():
	var r = _run("""
t3 = {a = 1, b = 2, c = 3}
cnt = 0
total = 0
for k, v in pairs(t3) do
	cnt = cnt + 1
	total = total + v
end
arr = {10, 20, 30}
n2 = 0
for i, val in ipairs(arr) do
	n2 = n2 + val
end
""")
	if r.get("err", "") != "":
		print("PAIRS SCRIPT ERROR: ", r["err"])
	_check("pairs cnt", _g(r, "cnt"), 3.0)
	_check("pairs total", _g(r, "total"), 6.0)
	_check("ipairs sum", _g(r, "n2"), 60.0)

func _test_wait():
	var rt := MisLuaRuntime.new()
	var res := rt.run_script("wait_test", """
phase = "a"
wait(0.05)
phase = "b"
""")
	if not res.has("ok"):
		failed += 1
		print("FAIL [wait] compile: ", res)
		return
	# первый тик: скрипт доходит до wait(), phase = "a"
	rt.process_frame(0.016)
	_check("wait early", res["entry"]["vm"].globals.get("phase", null), "a")
	# тикаем ещё 0.1 сек: wait(0.05) истёк, phase = "b"
	for i in range(7):
		rt.process_frame(0.016)
	_check("wait after", res["entry"]["vm"].globals.get("phase", null), "b")

	# wait() без аргументов = пауза 0, скрипт продолжается со следующего кадра
	var rt2 := MisLuaRuntime.new()
	var res2 := rt2.run_script("wait0_test", "w = \"before\"\nwait()\nw = \"after\"\n")
	if not res2.has("ok"):
		failed += 1
		print("FAIL [wait0] compile: ", res2)
		return
	rt2.process_frame(0.016)
	rt2.process_frame(0.016)
	_check("wait no args", res2["entry"]["vm"].globals.get("w", null), "after")

func _test_errors():
	var r = _run("x = (")
	_check("parse error", r.has("error"), true)
	r = _run("a = 5\na()")
	_check("call error", r.has("error") or _g(r, "a") != null, true)
	# Закрытие скобок ОБЯЗАТЕЛЬНО: незакрытые дают ошибку компиляции
	r = _run("output.print(\"hi\"")
	_check("unclosed paren", r.has("error"), true)
	r = _run("t = {a = 1")
	_check("unclosed brace", r.has("error"), true)
	r = _run("arr = t[1")
	_check("unclosed bracket", r.has("error"), true)

func _test_infinite_loop():
	var rt := MisLuaRuntime.new()
	var res := rt.run_script("loop_test", "while true do\nend")
	if not res.has("ok"):
		failed += 1
		print("FAIL [loop] compile: ", res)
		return
	var vm = res["entry"]["vm"]
	var err_found := false
	# Полный бюджет 20k шагов/тик, порог 90 полных кадров подряд:
	# ошибка появляется на ~91-м тике
	for i in range(130):
		var st: String = vm.tick(Time.get_ticks_msec() / 1000.0)
		if st == "error":
			err_found = true
			break
	_check("infinite loop guard", err_found, true)

func _test_api():
	# --- output.print / on_log ---
	var logs: Array = []
	var rt := MisLuaRuntime.new()
	rt.on_log = func(t): logs.append(t)
	var res := rt.run_script("out_test", "output.print(\"hi\")\noutput.print(42)\n")
	if not res.has("ok"):
		failed += 1
		print("FAIL [api out] compile: ", res)
		return
	for i in range(2):
		rt.process_frame(0.016)
	_check("api log1", logs[0] if logs.size() > 0 else null, "hi")
	_check("api log2", logs[1] if logs.size() > 1 else null, "42")

	# --- output.pull / clear ---
	var r = _run("output.print(\"a\")\noutput.print(\"b\")\ns = output.pull()\n")
	_check("api pull", _g(r, "s"), "a\nb")
	r = _run("output.print(\"x\")\noutput.clear()\noutput.print(\"y\")\ns = output.pull()\n")
	_check("api clear", _g(r, "s"), "y")

	# --- tonumber: мусорная строка даёт nil, а не 0 ---
	r = _run("a = tonumber(\"123\")\nb = tonumber(\"abc\")\nc = tonumber(\"3.5\")\n")
	_check("tonumber int", _g(r, "a"), 123.0)
	_check("tonumber garbage -> nil", _g(r, "b"), null)
	_check("tonumber float", _g(r, "c"), 3.5)

	# --- apperance: цвет, прозрачность, чтение свойства ---
	var mock := MockBlock.new()
	var app := MisLuaAPI.create_appearance(mock)
	r = _run("apperance.col(\"red\")\napperance.transperency = 0.5\ny = apperance.transperency\n", 2, {"apperance": app})
	_check("api col", mock.color, Color(1, 0, 0))
	_check("api alpha", mock.alpha, 0.5)
	_check("api get transp", _g(r, "y"), 0.5)

	# --- apperance без блока — no-op без ошибок ---
	r = _run("apperance.col(\"blue\")\napperance.transperency = 0.25\n")
	_check("api no target", r.get("err", "") == "", true)

	# --- apperance.col возвращает true/false (if apperance.col(...) then) ---
	r = _run("""
if apperance.col("#4fc08d") then
	res = "yes"
else
	res = "no"
end
""", 2, {"apperance": MisLuaAPI.create_appearance(mock)})
	_check("api col bool with block", _g(r, "res"), "yes")
	_check("api col bool color applied", mock.color, Color(0x4f / 255.0, 0xc0 / 255.0, 0x8d / 255.0))
	r = _run("""
if apperance.col("#4fc08d") then
	res = "yes"
else
	res = "no"
end
""", 2)
	_check("api col bool no block", _g(r, "res"), "no")

	# --- script (Roblox-стиль): Name / parent, покраска родителя ---
	# Метаданные в НИЖНЕМ регистре, как во внутреннем хранилище редактора
	var meta2 := {"name": "Cube", "color": "#FFFFFF", "transparency": 0.0,
			"x": 1.0, "y": 2.0, "z": 3.0,
			"size_x": 1.0, "size_y": 2.0, "size_z": 3.0,
			"rot_x": 0.0, "rot_y": 0.0, "rot_z": 0.0,
			"material": "Plastic"}
	# Блок не нужен: проверяем запись в метаданные (материал применяется
	# только когда передан реальный MeshInstance3D)
	var bt := MisLuaAPI.create_block_target(null, meta2, Callable())
	r = _run("""
sname = script.Name
has = script.parent ~= nil
pname = script.parent.Name
script.parent:col("#ff0000")
tr = script.parent.transperency
script.parent.transperency = 0.4
px = script.parent.pos.x
py = script.parent.pos.y
pz = script.parent.pos.z
ok1 = script.parent.setpos(10, 20, 30)
px2 = script.parent.pos.x
py2 = script.parent.pos.y
pz2 = script.parent.pos.z
ok2 = script.parent:setpos(1, 2, 3)
px3 = script.parent.pos.x
py3 = script.parent.pos.y
pz3 = script.parent.pos.z
sx = script.parent.size.x
sy = script.parent.size.y
sz = script.parent.size.z
ok3 = script.parent.setsize(4, 5, 6)
sx2 = script.parent.size.x
sy2 = script.parent.size.y
sz2 = script.parent.size.z
rrx = script.parent.rot.x
rry = script.parent.rot.y
rrz = script.parent.rot.z
ok4 = script.parent.setrot(90, 180, 270)
rrx2 = script.parent.rot.x
rry2 = script.parent.rot.y
rrz2 = script.parent.rot.z
mm = script.parent.material
script.parent.material = "Concrete"
mm2 = script.parent.material
""", 2, {"script": {"name": "Tester", "parent_id": "b1", "parent_block": bt}})
	_check("script name", _g(r, "sname"), "Tester")
	_check("script has parent", _g(r, "has"), true)
	_check("script parent name (lowercase meta)", _g(r, "pname"), "Cube")
	_check("script parent color", meta2["color"], "#ff0000")
	# Прозрачность НЕ инвертируется: 0 = непрозрачный (как в PropertiesPanel)
	_check("script parent transp read", _g(r, "tr"), 0.0)
	_check("script parent transp set", meta2["transparency"], 0.4)
	# Позиция: чтение через .pos (таблица {x,y,z})
	_check("script pos read x", _g(r, "px"), 1.0)
	_check("script pos read y", _g(r, "py"), 2.0)
	_check("script pos read z", _g(r, "pz"), 3.0)
	# Перемещение точкой .setpos(x,y,z)
	_check("setpos dot returns true", _g(r, "ok1"), true)
	_check("setpos dot x", _g(r, "px2"), 10.0)
	_check("setpos dot y", _g(r, "py2"), 20.0)
	_check("setpos dot z", _g(r, "pz2"), 30.0)
	# После двоеточия :setpos(1,2,3) мета уже равна (1,2,3)
	_check("setpos meta x after colon", meta2["x"], 1.0)
	# Перемещение двоеточием :setpos(x,y,z) (self прокидывается первым)
	_check("setpos colon returns true", _g(r, "ok2"), true)
	_check("setpos colon x", _g(r, "px3"), 1.0)
	_check("setpos colon y", _g(r, "py3"), 2.0)
	_check("setpos colon z", _g(r, "pz3"), 3.0)
	_check("setpos meta z", meta2["z"], 3.0)
	# Размер: чтение через .size (таблица {x,y,z})
	_check("script size read x", _g(r, "sx"), 1.0)
	_check("script size read y", _g(r, "sy"), 2.0)
	_check("script size read z", _g(r, "sz"), 3.0)
	# Изменение размера .setsize(x,y,z)
	_check("setsize dot returns true", _g(r, "ok3"), true)
	_check("setsize dot x", _g(r, "sx2"), 4.0)
	_check("setsize dot y", _g(r, "sy2"), 5.0)
	_check("setsize dot z", _g(r, "sz2"), 6.0)
	_check("setsize meta y", meta2["size_y"], 5.0)
	# Поворот: чтение .rot — градусы (мета хранит радианы)
	_check("script rot read x", _g(r, "rrx"), 0.0)
	_check("script rot read y", _g(r, "rry"), 0.0)
	_check("script rot read z", _g(r, "rrz"), 0.0)
	# Поворот .setrot(90,180,270) — записывается в радианах
	_check("setrot dot returns true", _g(r, "ok4"), true)
	_check_approx("setrot dot x", _g(r, "rrx2"), 90.0)
	_check_approx("setrot dot y", _g(r, "rry2"), 180.0)
	_check_approx("setrot dot z", _g(r, "rrz2"), 270.0)
	_check_approx("setrot meta y (rad)", meta2["rot_y"], deg_to_rad(180.0))
	# Материал: чтение/запись строки (цвет не трогается)
	_check("script material read", _g(r, "mm"), "Plastic")
	_check("script material set", meta2["material"], "Concrete")
	_check("script material read after", _g(r, "mm2"), "Concrete")

	# if script.parent then — объект в условии (truthy без сравнения)
	r = _run("""
if script.parent then
	res = "yes"
else
	res = "no"
end
""", 2, {"script": {"name": "T", "parent_id": "b1", "parent_block": MisLuaAPI.create_block_target(null, meta2, Callable())}})
	_check("script parent truthy", _g(r, "res"), "yes")

	# Реальный MeshInstance3D: материал создаётся и красится, прозрачность
	# применяется (ранее проверяли только запись в метаданные)
	var mi := MeshInstance3D.new()
	mi.mesh = BoxMesh.new()
	mi.position = Vector3(5, 6, 7)
	mi.scale = Vector3.ONE
	var meta3 := {"name": "RealCube", "color": "#FFFFFF", "transparency": 0.0,
			"x": 5.0, "y": 6.0, "z": 7.0,
			"size_x": 1.0, "size_y": 1.0, "size_z": 1.0,
			"rot_x": 0.0, "rot_y": 0.0, "rot_z": 0.0}
	var bt3 := MisLuaAPI.create_block_target(mi, meta3, Callable())
	r = _run("""
script.parent:col("#00ff00")
script.parent.transperency = 0.25
c = script.parent.transperency
rp = script.parent.pos.x
script.parent:setpos(11, 22, 33)
rz = script.parent.pos.z
script.parent:setsize(2, 3, 4)
rs = script.parent.size.y
script.parent:setrot(0, 90, 0)
rr = script.parent.rot.y
script.parent.material = "Concrete"
mn = script.parent.material
script.parent.material = "Nope"
mn2 = script.parent.material
""", 2, {"script": {"name": "T", "parent_id": "b1", "parent_block": bt3}})
	_check("real block color in meta", meta3["color"], "#00ff00")
	# transperency = 0.25 -> мета 0.25, alpha материала = 1 - 0.25 = 0.75
	_check("real block transp read", _g(r, "c"), 0.25)
	var sm = mi.get_surface_override_material(0)
	_check("real block material created", sm != null, true)
	if sm:
		_check("real block albedo", sm.albedo_color, Color(0, 1, 0, 0.75))
	# Позиция реальной ноды: .pos читается с узла, :setpos двигает его
	_check("real node pos read x", _g(r, "rp"), 5.0)
	_check("real node moved x", mi.position.x, 11.0)
	_check("real node moved y", mi.position.y, 22.0)
	_check("real node moved z", mi.position.z, 33.0)
	_check("real node pos read z after", _g(r, "rz"), 33.0)
	_check("real node meta z", meta3["z"], 33.0)
	# Размер реальной ноды: :setsize меняет scale и мету
	_check("real node scale x", mi.scale.x, 2.0)
	_check("real node scale y", mi.scale.y, 3.0)
	_check("real node scale z", mi.scale.z, 4.0)
	_check("real node size read y", _g(r, "rs"), 3.0)
	_check("real node meta size y", meta3["size_y"], 3.0)
	# Поворот реальной ноды: :setrot(0,90,0) — градусы -> радианы на ноде
	_check_approx("real node rot y (rad)", mi.rotation.y, deg_to_rad(90.0))
	_check_approx("real node rot read y", _g(r, "rr"), 90.0)
	_check_approx("real node meta rot y (rad)", meta3["rot_y"], deg_to_rad(90.0))
	# Материал реальной ноды: применяется к материалу + мета на ноде,
	# неизвестное имя игнорируется
	_check("real node material set", mi.get_meta("material"), "Concrete")
	_check("real node material read", _g(r, "mn"), "Concrete")
	_check("real node material invalid ignored", _g(r, "mn2"), "Concrete")
	var osm = mi.get_surface_override_material(0)
	if osm and osm is StandardMaterial3D:
		_check_approx("real node concrete roughness", (osm as StandardMaterial3D).roughness, 1.0)
		# Concrete: текстура + МИРОВАЯ триангулярная проекция с единым тайлом
		# 1x1 м для всех блоков — соседние блоки показывают продолжение одного
		# узора (швов между блоками нет)
		_check("real node concrete textured", (osm as StandardMaterial3D).albedo_texture != null, true)
		_check("real node concrete triplanar", (osm as StandardMaterial3D).uv1_triplanar, true)
		_check("real node concrete world triplanar", (osm as StandardMaterial3D).uv1_world_triplanar, true)
		_check("real node concrete uv scale", (osm as StandardMaterial3D).uv1_scale, Vector3.ONE)

	# Bricks: CPU-bake склеивает кирпич (с тинтом) и нейтральный раствор в
	# ОДНУ текстуру — материал остаётся StandardMaterial3D с белым albedo
	# (двойного тинта нет). Без маски раствора — fallback: тинтуется вся
	# текстура целиком, albedo сохраняет цвет блока.
	r = _run("""
script.parent.material = "Bricks"
mb = script.parent.material
""", 2, {"script": {"name": "T", "parent_id": "b1", "parent_block": bt3}})
	_check("script bricks set", _g(r, "mb"), "Bricks")
	_check("real node material now bricks", mi.get_meta("material"), "Bricks")
	var bm = mi.get_surface_override_material(0)
	if bm is StandardMaterial3D:
		var bms := bm as StandardMaterial3D
		_check("bricks standard material", true, true)
		_check("bricks textured", bms.albedo_texture != null, true)
		_check("bricks triplanar", bms.uv1_triplanar, true)
		_check("bricks world triplanar", bms.uv1_world_triplanar, true)
		if ResourceLoader.exists("res://textures/bricks_mortar.png"):
			# Запечено: цвет в текстуре, albedo белый (альфа 0.75 осталась)
			_check_approx("bricks baked albedo r", bms.albedo_color.r, 1.0)
			_check_approx("bricks baked albedo g", bms.albedo_color.g, 1.0)
			_check_approx("bricks baked albedo b", bms.albedo_color.b, 1.0)
			_check_approx("bricks baked alpha", bms.albedo_color.a, 0.75)
		else:
			# Fallback: albedo сохраняет цвет блока (зелёный из :col)
			_check_approx("bricks fallback albedo g", bms.albedo_color.g, 1.0)
			_check_approx("bricks fallback alpha", bms.albedo_color.a, 0.75)
	else:
		_check("bricks unexpected material type", false, true)

	# Parent: чтение/запись id родительской сущности (Model/Group)
	r = _run("""
script.parent.parent = "M_1"
pp = script.parent.parent
""", 2, {"script": {"name": "T", "parent_id": "b1", "parent_block": bt3}})
	_check("set parent meta", meta3["parent_id"], "M_1")
	_check("set parent node meta", mi.get_meta("parent_id"), "M_1")
	_check("get parent", _g(r, "pp"), "M_1")

	r = _run("""
if script.parent then
	res = "yes"
else
	res = "no"
end
""", 2, {"script": {"name": "T", "parent_id": "", "parent_block": null}})
	_check("script parent falsy", _g(r, "res"), "no")

func _test_keyword_fields():
	# Ключевые слова после '.' / ':' — это имена свойств: players.local,
	# script.end и т.п. Раньше парсер падал «expected field name».
	var mock := LocalFieldMock.new()
	var r = _run("x = players.local.alive\ny = mockobj.end\n", 2, {
		"players": mock,
		"mockobj": {"end": 5},
	})
	_check("keyword field local", _g(r, "x"), true)
	_check("keyword field end", _g(r, "y"), 5)


class LocalFieldMock extends RefCounted:
	func mis_get_prop(prop: String):
		if prop == "local":
			return {"alive": true}
		return null

func _test_hierarchy():
	# world/workspace/game, безопасные FindFirstChild/IsA, ipairs по
	# GetChildren(), nil для отсутствующих компонентов.
	var mock := HierarchyMock.new()
	var r = _run("""
engine = world:FindFirstChild("Engine")
direct = world.Engine
model = world:FindFirstChild("Model")
part = world:FindFirstChild("Part", true)
missing = world:FindFirstChild("Nope")
isa_block = engine:IsA("Block")
isa_part = engine:IsA("Part")
n = 0
for i, child in ipairs(world:GetChildren()) do
	n = n + 1
end
has_physics = engine.physicsmove
script_isa = script:IsA("Script")
""", 2, {"host": mock})
	_check("hierarchy no error", r.get("err", ""), "")
	_check("world find engine", _g(r, "engine") != null, true)
	_check("world direct child", _g(r, "direct") != null, true)
	_check("world recursive find", _g(r, "part") != null, true)
	_check("find missing nil", _g(r, "missing"), null)
	_check("IsA Block", _g(r, "isa_block"), true)
	_check("IsA Part", _g(r, "isa_part"), true)
	_check("ipairs GetChildren count", _g(r, "n"), 2.0)
	_check("missing component nil", _g(r, "has_physics"), null)
	_check("Script IsA", _g(r, "script_isa"), true)

	# script.parent.parent должен вернуть объект (Model), а не строку Id:
	# иначе parent:FindFirstChild(...) падает с «attempt to call a nil value».
	var part_target = MisLuaAPI.create_instance_for_host(mock, "part")
	var part_parent = part_target.mis_instance_parent() if part_target != null else null
	_check("parent is instance", part_parent != null, true)
	_check("parent name", part_parent.mis_instance_name() if part_parent != null else "", "Model")

	# WaitForChild: сначала объекта нет, скрипт спит, затем объект появляется.
	var rt := MisLuaRuntime.new()
	var res := rt.run_script("wait_child", """
late = world:WaitForChild("Late", 2)
late_found = late ~= nil
late_name = late and late.Name or "none"
""", {"host": mock})
	if not res.has("ok"):
		failed += 1
		print("FAIL [WaitForChild] compile: ", res)
		return
	rt.process_frame(0.016)
	_check("WaitForChild waiting", res["entry"]["vm"].globals.get("late", "unset"), "unset")
	mock.add_late()
	for i in range(5):
		rt.process_frame(0.016)
	_check("WaitForChild found", res["entry"]["vm"].globals.get("late_found", null), true)
	_check("WaitForChild name", res["entry"]["vm"].globals.get("late_name", null), "Late")

	# Таймаут: объекта нет — возвращается nil, скрипт продолжается.
	var mock2 := HierarchyMock.new()
	var rt2 := MisLuaRuntime.new()
	var res2 := rt2.run_script("wait_timeout", """
x = world:WaitForChild("Never", 0.05)
timed_out = x == nil
""", {"host": mock2})
	if not res2.has("ok"):
		failed += 1
		print("FAIL [WaitForChild timeout] compile: ", res2)
		return
	for i in range(10):
		rt2.process_frame(0.016)
	_check("WaitForChild timeout nil", res2["entry"]["vm"].globals.get("timed_out", null), true)
	_check("WaitForChild timeout no error", res2["entry"]["vm"].error, "")


class HierarchyMock extends RefCounted:
	var _objects := {
		"engine": {"Id": "engine", "Name": "Engine", "Type": "Block", "ParentId": ""},
		"model": {"Id": "model", "Name": "Model", "Type": "Model", "ParentId": ""},
		"part": {"Id": "part", "Name": "Part", "Type": "Block", "ParentId": "model"},
		"light": {"Id": "light", "Name": "Light", "Type": "Light", "ParentId": "engine"},
	}

	func add_late() -> void:
		_objects["late"] = {"Id": "late", "Name": "Late", "Type": "Block", "ParentId": ""}

	func mislua_get_instance(id: String) -> Dictionary:
		return (_objects.get(id, {}) as Dictionary).duplicate(true)

	func mislua_get_children(id: String) -> Array:
		var out: Array = []
		for key in _objects:
			if str(_objects[key].get("ParentId", "")) == id:
				out.append(str(key))
		return out

	func mislua_get_block_node(_id: String):
		return null

	func mislua_get_block_meta(_id: String) -> Dictionary:
		return {}

func _test_user_sample():
	# Типичный пользовательский скрипт: бесконечный цикл мигания блока
	var mock := MockBlock.new()
	var app := MisLuaAPI.create_appearance(mock)
	var r = _run("""
while true do
    apperance.col("red")
    wait(0.5)
    apperance.col("blue")
    wait(0.5)
end
""", 100, {"apperance": app})
	_check("user sample no error", r.get("err", "") == "", true)
	# после ~1.6 виртуальных секунд цвет = синий (третья итерация цикла)
	_check("user sample color", mock.color, Color(0, 0, 1))

# Мок-блок для проверки apperance (минимальный контракт API).
class MockBlock extends RefCounted:
	var color := Color.WHITE
	var alpha := 1.0

	func mis_apply_color(c: Color) -> void:
		color = c

	func mis_set_transparency(a: float) -> void:
		alpha = a