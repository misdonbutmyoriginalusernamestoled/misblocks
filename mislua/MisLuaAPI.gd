extends RefCounted
class_name MisLuaAPI

# ==================== MisLuaAPI.gd ====================
# Глобальные объекты MisLua: output и apperance (по мини-документации).
#
#   output.print("text")   -- печать строки в консоль/панель Output
#   output.clear()         -- очистить вывод
#   output.pull()          -- вернуть весь текущий вывод одной строкой
#
#   apperance.col("red")   -- изменить цвет привязанного блока
#   apperance.transperency = n   -- прозрачность блока (0..1)
#
# Позиция/размер/поворот блока (Position/Size/Rotation в PropertiesPanel):
#   script.parent.pos.x / .y / .z        -- чтение (таблица {x,y,z})
#   script.parent.setpos(x, y, z)        -- переместить блок (. или :)
#   script.parent.pos = {x=..,y=..,z=..} -- то же самое (OP_SETF)
#   script.parent.size.x / .y / .z       -- чтение размера
#   script.parent.setsize(x, y, z)       -- изменить размер (. или :)
#   script.parent.size = {x=..,y=..,z=..}
#   script.parent.rot.x / .y / .z        -- чтение поворота (ГРАДУСЫ)
#   script.parent.setrot(x, y, z)        -- повернуть блок (. или :)
#   script.parent.rot = {x=..,y=..,z=..}
#   script.parent.material               -- материал ("Plastic"/"Concrete"/...)
#   script.parent.material = "Concrete"  -- сменить материал (цвет не трогает)
#
# apperance/script.parent применяются к «родительскому блоку» скрипта
# (ParentId). Блоком может быть любой Object с методами:
#   mis_apply_color(color: Color)
#   mis_set_transparency(alpha: float)
# Если блока нет — операции являются no-op (без ошибок).

const NAMED_COLORS := {
	"red": Color(1, 0, 0),
	"green": Color(0, 1, 0),
	"blue": Color(0, 0, 1),
	"white": Color(1, 1, 1),
	"black": Color(0, 0, 0),
	"yellow": Color(1, 1, 0),
	"orange": Color(1, 0.647, 0),
	"purple": Color(0.502, 0, 0.502),
	"pink": Color(1, 0.412, 0.706),
	"cyan": Color(0, 1, 1),
	"gray": Color(0.5, 0.5, 0.5),
	"grey": Color(0.5, 0.5, 0.5),
	"brown": Color(0.545, 0.271, 0.075),
	"lime": Color(0.749, 1, 0),
}

# Фабрика объекта output. logger: Callable(text: String) -> void.
static func create_output(logger: Callable) -> Output:
	var o := Output.new()
	o._logger = logger
	return o

# Фабрика объекта apperance, привязанного к блоку (target может быть null).
static func create_appearance(target: Object = null) -> Appearance:
	var a := Appearance.new()
	a._target = target
	return a

# Фабрика адаптера блока для apperance. block - MeshInstance3D (или любой Node
# с мешем), meta - словарь метаданных блока (color/transparency), обновляется
# по ссылке. on_changed - Callable() -> void, вызывается после изменения.
# Провайдеры компонентов (script.parent.light / .sound / .textlabel / .detect):
# все принимают 0 аргументов и возвращают target или null. Если провайдер не
# задан — соответствующий компонент скрипту недоступен.
static func create_block_target(block: Node = null, meta: Dictionary = {},
		on_changed: Callable = Callable(), light_provider: Callable = Callable(),
		sound_provider: Callable = Callable(), text_provider: Callable = Callable(),
		click_provider: Callable = Callable()) -> BlockTarget:
	var bt := BlockTarget.new()
	bt._block = block
	bt._meta = meta
	bt._on_changed = on_changed
	bt._light_provider = light_provider
	bt._sound_provider = sound_provider
	bt._text_provider = text_provider
	bt._click_provider = click_provider
	return bt

# Фабрика адаптера Light-компонента. gm - объект с get_entity/update_light_property
# (GameMain), entity_id - id Light-сущности. Возвращает null, если сущности нет
# или она не типа Light (в Lua `if script.parent.light then ... end`).
static func create_light_target(gm: Object = null, entity_id: String = "") -> LightTarget:
	var lt := LightTarget.new()
	lt._gm = gm
	lt._entity_id = entity_id
	var d: Dictionary = {}
	if gm != null and gm.has_method("get_entity"):
		d = gm.get_entity(entity_id)
	if d.is_empty() or str(d.get("Type", "")) != "Light":
		return null
	return lt

# Фабрика адаптера Sound-компонента (script.parent.sound). gm - объект с
# get_entity/update_sound_property/sound_play/sound_stop (GameMain/GameRoot).
# Возвращает null, если у объекта нет Sound-компонента.
static func create_sound_target(gm: Object = null, entity_id: String = "") -> SoundTarget:
	var st := SoundTarget.new()
	st._gm = gm
	st._entity_id = entity_id
	var d: Dictionary = {}
	if gm != null and gm.has_method("get_entity"):
		d = gm.get_entity(entity_id)
	if d.is_empty() or str(d.get("Type", "")) != "Sound":
		return null
	return st

# Фабрика адаптера TextLabel-компонента (script.parent.textlabel). gm - объект
# с get_entity/update_text_property (GameMain/GameRoot).
static func create_text_target(gm: Object = null, entity_id: String = "") -> TextLabelTarget:
	var tt := TextLabelTarget.new()
	tt._gm = gm
	tt._entity_id = entity_id
	var d: Dictionary = {}
	if gm != null and gm.has_method("get_entity"):
		d = gm.get_entity(entity_id)
	if d.is_empty() or str(d.get("Type", "")) != "TextLabel":
		return null
	return tt

# Фабрика адаптера ClickDetector-компонента (script.parent.detect). gm - объект
# с get_entity/update_click_property (GameMain/GameRoot).
static func create_click_target(gm: Object = null, entity_id: String = "") -> ClickDetectorTarget:
	var ct := ClickDetectorTarget.new()
	ct._gm = gm
	ct._entity_id = entity_id
	var d: Dictionary = {}
	if gm != null and gm.has_method("get_entity"):
		d = gm.get_entity(entity_id)
	if d.is_empty() or str(d.get("Type", "")) != "ClickDetector":
		return null
	return ct

# Объект `script` (Roblox-стиль): Name / Id / ParentId и доступ к блоку-родителю.
static func create_script_ref(script_id: String, script_name: String, parent_id: String, parent_block: Object = null) -> ScriptRef:
	var s := ScriptRef.new()
	s.script_id = script_id
	s.script_name = script_name
	s.parent_id = parent_id
	s._parent_block = parent_block
	return s

# Подключить объект к дереву мира. host должен уметь:
#   mislua_get_instance(id) -> {Id, Name, Type, ParentId}
#   mislua_get_children(id) -> Array[id]
#   mislua_get_block_node(id), mislua_get_block_meta(id)  (для блоков)
# Это позволяет FindFirstChild/GetChildren видеть актуальную иерархию.
static func bind_hierarchy(target, host: Object, instance_id: String) -> void:
	if target == null or not (target is InstanceBase) or host == null:
		return
	if not host.has_method("mislua_get_instance"):
		return
	var data: Dictionary = host.mislua_get_instance(instance_id)
	target._h_name = str(data.get("Name", ""))
	target._h_class = str(data.get("Type", "Instance"))
	target._h_children_provider = func():
		return _host_children(host, instance_id)
	target._h_parent_provider = func():
		if not host.has_method("mislua_get_instance"):
			return null
		var current: Dictionary = host.mislua_get_instance(instance_id)
		var parent_id := str(current.get("ParentId", ""))
		if parent_id == "":
			return null
		return create_instance_for_host(host, parent_id)

# Создать API-объект по id из хоста (редактор/игра): блок, модель, скрипт или
# компонент. Используется обходом дерева и провайдерами компонентов.
static func create_instance_for_host(host: Object, instance_id: String):
	if host == null or instance_id == "" or not host.has_method("mislua_get_instance"):
		return null
	var data: Dictionary = host.mislua_get_instance(instance_id)
	if data.is_empty():
		return null
	var obj_type := str(data.get("Type", ""))
	var target = null
	match obj_type:
		"Block":
			var block = host.mislua_get_block_node(instance_id) if host.has_method("mislua_get_block_node") else null
			var meta: Dictionary = host.mislua_get_block_meta(instance_id) if host.has_method("mislua_get_block_meta") else {}
			var on_changed := Callable()
			if host.has_method("mislua_block_changed"):
				on_changed = host.mislua_block_changed(instance_id)
			elif block != null and host.has_method("refresh_block_from_meta"):
				on_changed = Callable(host, "refresh_block_from_meta").bind(block)
			target = create_block_target(block, meta, on_changed,
					_component_provider(host, instance_id, "Light"),
					_component_provider(host, instance_id, "Sound"),
					_component_provider(host, instance_id, "TextLabel"),
					_component_provider(host, instance_id, "ClickDetector"))
		"Light":
			target = create_light_target(host, instance_id)
		"Sound":
			target = create_sound_target(host, instance_id)
		"TextLabel":
			target = create_text_target(host, instance_id)
		"ClickDetector":
			target = create_click_target(host, instance_id)
	if target == null:
		if obj_type == "" or obj_type == "Block":
			return null
		target = InstanceRef.new()
	bind_hierarchy(target, host, instance_id)
	return target

static func _host_children(host: Object, instance_id: String) -> Array:
	var out: Array = []
	if host == null or not host.has_method("mislua_get_children"):
		return out
	var ids = host.mislua_get_children(instance_id)
	if not (ids is Array):
		return out
	for child_id in ids:
		var child = create_instance_for_host(host, str(child_id))
		if child != null:
			out.append(child)
	return out

static func _component_provider(host: Object, parent_id: String, obj_type: String) -> Callable:
	return func():
		if host == null or not host.has_method("mislua_get_children"):
			return null
		var ids = host.mislua_get_children(parent_id)
		if not (ids is Array):
			return null
		for child_id in ids:
			if not host.has_method("mislua_get_instance"):
				break
			var data: Dictionary = host.mislua_get_instance(str(child_id))
			if str(data.get("Type", "")) == obj_type:
				return create_instance_for_host(host, str(child_id))
		return null

# ---------------------------------------------------------------- helpers

# Сериализация значения в строку (та же логика, что в MisLuaRuntime._tostring).
static func value_to_string(v) -> String:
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

# Разбор цвета: имя ("red"), "#rrggbb" или "r,g,b" (0..1 или 0..255).
static func parse_color(s: String) -> Color:
	var t := s.strip_edges().to_lower()
	if NAMED_COLORS.has(t):
		return NAMED_COLORS[t]
	if t.begins_with("#"):
		var hex := t.substr(1)
		if hex.length() == 6:
			var ok := true
			var hv := 0
			for i in range(6):
				var c := hex[i]
				var d := 0
				if c >= "0" and c <= "9":
					d = int(c)
				elif c >= "a" and c <= "f":
					d = 10 + (ord(c) - ord("a"))
				else:
					ok = false
					break
				hv = hv * 16 + d
			if ok:
				return Color(
					float((hv >> 16) & 0xFF) / 255.0,
					float((hv >> 8) & 0xFF) / 255.0,
					float(hv & 0xFF) / 255.0)
	# "rrggbb" без решётки — Godot такой формат понимает (Color("ff8000")),
	# поэтому и наш парсер обязан: иначе один и тот же цвет для блока и для
	# света разбирался бы по-разному и давал белый.
	if t.length() == 6 and t.is_valid_hex_number(false):
		return Color(t)
	var parts := t.split(",")
	if parts.size() == 3:
		var r := parts[0].strip_edges().to_float()
		var g := parts[1].strip_edges().to_float()
		var b := parts[2].strip_edges().to_float()
		if not (is_nan(r) or is_nan(g) or is_nan(b)):
			var mx := maxf(maxf(r, g), b)
			if mx <= 1.0:
				return Color(r, g, b)
			return Color(r / 255.0, g / 255.0, b / 255.0)
	return Color.WHITE

# ---------------------------------------------------------------- hierarchy target

# Общая часть API-объектов:Roblox-подобный обход дерева (FindFirstChild,
# GetChildren, IsA и т.п.). Провайдеры задаются через bind_hierarchy():
# они возвращают актуальных детей/родителя, а не снимок на момент запуска.
class InstanceBase extends RefCounted:
	var _h_name := ""
	var _h_class := "Instance"
	var _h_children_provider := Callable()
	var _h_parent_provider := Callable()

	func mis_instance_name() -> String:
		return _h_name

	func mis_instance_class() -> String:
		return _h_class

	func _h_children() -> Array:
		if not _h_children_provider.is_valid():
			return []
		var value = _h_children_provider.call()
		return value if value is Array else []

	func mis_instance_parent():
		if not _h_parent_provider.is_valid():
			return null
		return _h_parent_provider.call()

	# Для методов, вызванных через ':' Lua передаёт объект первым аргументом.
	# Возвращает [фактический_аргумент, второй_аргумент].
	func _h_args(a, b) -> Array:
		if a is InstanceBase:
			return [b, null]
		return [a, b]

	func _h_find_child(child_name: String, recursive: bool):
		for child in _h_children():
			if child == null:
				continue
			if child.mis_instance_name() == child_name:
				return child
		if recursive:
			for child in _h_children():
				if child == null:
					continue
				var found = child._h_find_child(child_name, true)
				if found != null:
					return found
		return null

	func _h_find_child_of_class(wanted_class: String, recursive: bool):
		for child in _h_children():
			if child == null:
				continue
			if child.IsA(wanted_class):
				return child
		if recursive:
			for child in _h_children():
				if child == null:
					continue
				var found = child._h_find_child_of_class(wanted_class, true)
				if found != null:
					return found
		return null

	func _h_collect_descendants(out: Array, seen: Dictionary) -> void:
		for child in _h_children():
			if child == null:
				continue
			var iid: int = child.get_instance_id()
			if seen.has(iid):
				continue
			seen[iid] = true
			out.append(child)
			child._h_collect_descendants(out, seen)

	func _h_to_table(items: Array) -> Dictionary:
		var out := {}
		for i in items.size():
			out[i + 1] = items[i]
		return out

	# --- публичные методы (PascalCase как в Roblox + snake_case алиасы) ---

	func FindFirstChild(a, b = null, c = null):
		var args: Array = _h_args(a, b)
		var child_name := str(args[0])
		var recursive := bool(c) if a is InstanceBase else bool(b)
		if a is InstanceBase and c == null:
			recursive = false
		return _h_find_child(child_name, recursive)

	func find_first_child(a, b = null, c = null):
		return FindFirstChild(a, b, c)

	func FindFirstChildOfClass(a, b = null, c = null):
		var args: Array = _h_args(a, b)
		var wanted_class := str(args[0])
		var recursive := bool(c) if a is InstanceBase else bool(b)
		if a is InstanceBase and c == null:
			recursive = false
		return _h_find_child_of_class(wanted_class, recursive)

	func find_first_child_of_class(a, b = null, c = null):
		return FindFirstChildOfClass(a, b, c)

	func FindFirstChildWhichIsA(a, b = null, c = null):
		return FindFirstChildOfClass(a, b, c)

	func find_first_child_which_is_a(a, b = null, c = null):
		return FindFirstChildWhichIsA(a, b, c)

	func FindFirstAncestor(a, b = null, c = null):
		var args: Array = _h_args(a, b)
		var wanted := str(args[0])
		var node = mis_instance_parent()
		while node != null:
			if node.mis_instance_name() == wanted:
				return node
			node = node.mis_instance_parent()
		return null

	func find_first_ancestor(a, b = null, c = null):
		return FindFirstAncestor(a, b, c)

	func FindFirstAncestorOfClass(a, b = null, c = null):
		var args: Array = _h_args(a, b)
		var wanted := str(args[0])
		var node = mis_instance_parent()
		while node != null:
			if node.IsA(wanted):
				return node
			node = node.mis_instance_parent()
		return null

	func find_first_ancestor_of_class(a, b = null, c = null):
		return FindFirstAncestorOfClass(a, b, c)

	func GetChildren(_self = null) -> Dictionary:
		return _h_to_table(_h_children())

	func get_children(_self = null) -> Dictionary:
		return GetChildren()

	func GetDescendants(_self = null) -> Dictionary:
		var items: Array = []
		_h_collect_descendants(items, {})
		return _h_to_table(items)

	func get_descendants(_self = null) -> Dictionary:
		return GetDescendants()

	func GetFullName(_self = null) -> String:
		var parts: Array = [mis_instance_name()]
		var node = mis_instance_parent()
		while node != null:
			parts.push_front(node.mis_instance_name())
			node = node.mis_instance_parent()
		return ".".join(parts)

	func get_full_name(_self = null) -> String:
		return GetFullName()

	func IsA(a, b = null):
		var wanted_class := str(b) if a is InstanceBase else str(a)
		var actual := mis_instance_class()
		if actual == wanted_class or wanted_class == "Instance":
			return true
		# Наследование в терминах Roblox: блок — это Part/BasePart/PVInstance,
		# модель — PVInstance, скрипт — LuaSourceContainer.
		match actual:
			"Block":
				return ["Part", "BasePart", "PVInstance"].has(wanted_class)
			"Model":
				return wanted_class == "PVInstance"
			"Script":
				return wanted_class == "LuaSourceContainer"
		return false

	func is_a(a, b = null):
		return IsA(a, b)


# Лёгкий объект для Model/Folder/Script: свойства имени и обход дерева.
class InstanceRef extends InstanceBase:
	func mis_get_prop(prop: String):
		match prop:
			"Name":
				return mis_instance_name()
			"ClassName", "className":
				return mis_instance_class()
			"parent", "Parent":
				return mis_instance_parent()
		return null

	func mis_set_prop(_prop: String, _value) -> void:
		pass


# ---------------------------------------------------------------- block target

# Адаптер «живого» блока для apperance: применяет цвет/прозрачность к мешу и
# обновляет метаданные блока (цвет сохраняется в проект при Ctrl+S).
# Также выставляет компоненты-детей для скрипта: script.parent.light,
# script.parent.sound, script.parent.textlabel, script.parent.detect.
class BlockTarget extends InstanceBase:
	var _block: Node = null
	var _meta: Dictionary = {}
	var _on_changed: Callable = Callable()
	var _light_provider: Callable = Callable()
	var _sound_provider: Callable = Callable()
	var _text_provider: Callable = Callable()
	var _click_provider: Callable = Callable()

	# Внутренние метаданные блока хранят ключи в нижнем регистре (name/color/
	# transparency), игровые данные — в верхнем (Name/Color/Transparency).
	# Поддерживаем оба.
	func _meta_color_key() -> String:
		return "color" if _meta.has("color") else "Color"

	func _meta_transparency_key() -> String:
		return "transparency" if _meta.has("transparency") else "Transparency"

	func mis_apply_color(c: Color) -> void:
		_meta[_meta_color_key()] = "#" + c.to_html(false)
		_apply_material(c, _alpha())
		if _on_changed.is_valid():
			_on_changed.call()

	# tr — ПРОЗРАЧНОСТЬ в смысле редактора: 0 = непрозрачный, 1 = полностью
	# прозрачный (как Transparency в PropertiesPanel). Не инвертируем!
	func mis_set_transparency(tr: float) -> void:
		tr = clampf(tr, 0.0, 1.0)
		_meta[_meta_transparency_key()] = tr
		_apply_material(_color(), 1.0 - tr)
		if _on_changed.is_valid():
			_on_changed.call()

	# Покрасить блок из скрипта: script.parent.col("#hex") или :col(...).
	# Аргумент для двоеточия (self) просто игнорируется.
	func col(arg1, arg2 = null) -> bool:
		var color_str: String = str(arg1) if arg2 == null else str(arg2)
		mis_apply_color(MisLuaAPI.parse_color(color_str))
		return true

	# ------------------------------------------------------------ позиция

	func _is_number(x) -> bool:
		return typeof(x) == TYPE_FLOAT or typeof(x) == TYPE_INT

	# Текущая позиция блока: из живого узла, иначе из метаданных
	# (x/y/z во внутреннем хранилище редактора или X/Y/Z в игровых данных).
	func _pos_vec() -> Vector3:
		if _block != null and is_instance_valid(_block) and _block is Node3D:
			return (_block as Node3D).position
		return Vector3(
			float(_meta.get("x", _meta.get("X", 0.0))),
			float(_meta.get("y", _meta.get("Y", 0.0))),
			float(_meta.get("z", _meta.get("Z", 0.0)))
		)

	func _set_pos(v: Vector3) -> void:
		if _block != null and is_instance_valid(_block) and _block is Node3D:
			(_block as Node3D).position = v
		# Метаданные: обновляем ключи того регистра, который уже есть
		if _meta.has("x"):
			_meta["x"] = v.x
			_meta["y"] = v.y
			_meta["z"] = v.z
		if _meta.has("X"):
			_meta["X"] = v.x
			_meta["Y"] = v.y
			_meta["Z"] = v.z

	func _apply_pos_value(value) -> void:
		if not value is Dictionary:
			return
		_set_pos(Vector3(
			float(value.get("x", value.get("X", 0.0))),
			float(value.get("y", value.get("Y", 0.0))),
			float(value.get("z", value.get("Z", 0.0)))
		))
		if _on_changed.is_valid():
			_on_changed.call()

	# Переместить блок: script.parent.setpos(x, y, z) — точкой или двоеточием,
	# либо таблицей {x=.., y=.., z=..}. Возвращает true, если позиция применена.
	func setpos(a, b = null, c = null, d = null) -> bool:
		# Двоеточие :setpos(x,y,z) прокидывает сам объект первым аргументом
		if a is BlockTarget:
			a = b
			b = c
			c = d
		var v := Vector3.ZERO
		if a is Dictionary:
			v = Vector3(
				float(a.get("x", a.get("X", 0.0))),
				float(a.get("y", a.get("Y", 0.0))),
				float(a.get("z", a.get("Z", 0.0)))
			)
		elif _is_number(a) and _is_number(b) and _is_number(c):
			v = Vector3(float(a), float(b), float(c))
		else:
			return false
		_set_pos(v)
		if _on_changed.is_valid():
			_on_changed.call()
		return true

	# ------------------------------------------------------------ размер

	# Текущий размер блока: из живого узла (scale), иначе из метаданных
	# (size_x/y/z во внутреннем хранилище или SizeX/Y/Z в игровых данных).
	func _size_vec() -> Vector3:
		if _block != null and is_instance_valid(_block) and _block is Node3D:
			return (_block as Node3D).scale
		return Vector3(
			float(_meta.get("size_x", _meta.get("SizeX", 1.0))),
			float(_meta.get("size_y", _meta.get("SizeY", 1.0))),
			float(_meta.get("size_z", _meta.get("SizeZ", 1.0)))
		)

	func _set_size(v: Vector3) -> void:
		if _block != null and is_instance_valid(_block) and _block is Node3D:
			(_block as Node3D).scale = v
		if _meta.has("size_x"):
			_meta["size_x"] = v.x
			_meta["size_y"] = v.y
			_meta["size_z"] = v.z
		if _meta.has("SizeX"):
			_meta["SizeX"] = v.x
			_meta["SizeY"] = v.y
			_meta["SizeZ"] = v.z

	func _apply_size_value(value) -> void:
		if not value is Dictionary:
			return
		_set_size(Vector3(
			float(value.get("x", value.get("X", 1.0))),
			float(value.get("y", value.get("Y", 1.0))),
			float(value.get("z", value.get("Z", 1.0)))
		))
		if _on_changed.is_valid():
			_on_changed.call()

	# Изменить размер блока: script.parent.setsize(x, y, z) — точкой или
	# двоеточием, либо таблицей {x=.., y=.., z=..}. Возвращает true, если
	# применено.
	func setsize(a, b = null, c = null, d = null) -> bool:
		if a is BlockTarget:
			a = b
			b = c
			c = d
		var v := Vector3.ONE
		if a is Dictionary:
			v = Vector3(
				float(a.get("x", a.get("X", 1.0))),
				float(a.get("y", a.get("Y", 1.0))),
				float(a.get("z", a.get("Z", 1.0)))
			)
		elif _is_number(a) and _is_number(b) and _is_number(c):
			v = Vector3(float(a), float(b), float(c))
		else:
			return false
		_set_size(v)
		if _on_changed.is_valid():
			_on_changed.call()
		return true

	# -------------------------------------------------------- поворот

	# Поворот блока в ГРАДУСАХ (в мете/на ноде хранятся радианы, как в Godot).
	func _rot_vec() -> Vector3:
		if _block != null and is_instance_valid(_block) and _block is Node3D:
			var rot: Vector3 = (_block as Node3D).rotation
			return Vector3(rad_to_deg(rot.x), rad_to_deg(rot.y), rad_to_deg(rot.z))
		return Vector3(
			rad_to_deg(float(_meta.get("rot_x", _meta.get("RotX", 0.0)))),
			rad_to_deg(float(_meta.get("rot_y", _meta.get("RotY", 0.0)))),
			rad_to_deg(float(_meta.get("rot_z", _meta.get("RotZ", 0.0))))
		)

	func _set_rot(v: Vector3) -> void:
		# rad_to_deg/deg_to_rad работают только с float — конвертируем по осям
		var r := Vector3(deg_to_rad(v.x), deg_to_rad(v.y), deg_to_rad(v.z))
		if _block != null and is_instance_valid(_block) and _block is Node3D:
			(_block as Node3D).rotation = r
		if _meta.has("rot_x"):
			_meta["rot_x"] = r.x
			_meta["rot_y"] = r.y
			_meta["rot_z"] = r.z
		if _meta.has("RotX"):
			_meta["RotX"] = r.x
			_meta["RotY"] = r.y
			_meta["RotZ"] = r.z

	func _apply_rot_value(value) -> void:
		if not value is Dictionary:
			return
		_set_rot(Vector3(
			float(value.get("x", value.get("X", 0.0))),
			float(value.get("y", value.get("Y", 0.0))),
			float(value.get("z", value.get("Z", 0.0)))
		))
		if _on_changed.is_valid():
			_on_changed.call()

	# Повернуть блок: script.parent.setrot(x, y, z) — углы в ГРАДУСАХ,
	# точкой или двоеточием, либо таблицей {x=.., y=.., z=..}.
	func setrot(a, b = null, c = null, d = null) -> bool:
		if a is BlockTarget:
			a = b
			b = c
			c = d
		var v := Vector3.ZERO
		if a is Dictionary:
			v = Vector3(
				float(a.get("x", a.get("X", 0.0))),
				float(a.get("y", a.get("Y", 0.0))),
				float(a.get("z", a.get("Z", 0.0)))
			)
		elif _is_number(a) and _is_number(b) and _is_number(c):
			v = Vector3(float(a), float(b), float(c))
		else:
			return false
		_set_rot(v)
		if _on_changed.is_valid():
			_on_changed.call()
		return true

	# Чтение script.parent.transperency / .Name / .pos / .size / .rot (OP_GETF)
	func mis_get_prop(prop: String):
		if prop == "light" or prop == "Light":
			if _light_provider.is_valid():
				return _light_provider.call()
			return null
		if prop == "sound" or prop == "Sound":
			if _sound_provider.is_valid():
				return _sound_provider.call()
			return null
		if prop == "textlabel" or prop == "text" or prop == "TextLabel":
			if _text_provider.is_valid():
				return _text_provider.call()
			return null
		if prop == "detect" or prop == "clickdetector" or prop == "ClickDetector":
			if _click_provider.is_valid():
				return _click_provider.call()
			return null
		if prop == "transperency":
			return float(_meta.get("transparency", _meta.get("Transparency", 0.0)))
		if prop == "Name":
			return _meta.get("Name", _meta.get("name", ""))
		if prop == "ClassName" or prop == "className":
			return mis_instance_class()
		if prop == "pos" or prop == "Position":
			var p := _pos_vec()
			return {"x": p.x, "y": p.y, "z": p.z}
		if prop == "size" or prop == "Size":
			var s := _size_vec()
			return {"x": s.x, "y": s.y, "z": s.z}
		if prop == "rot" or prop == "Rotation":
			var r := _rot_vec()
			return {"x": r.x, "y": r.y, "z": r.z}
		if prop == "material" or prop == "Material":
			return _material_name()
		if prop == "color" or prop == "Color" or prop == "colour":
			# Цвет в стабильном формате "#rrggbb" (как у Light.color):
			# скрипты сравнивают строки, поэтому регистр и вид обязаны
			# совпадать независимо от того, кто записал цвет.
			return "#" + _color().to_html(false)
		if prop == "parent" or prop == "Parent":
			return str(_meta.get("parent_id", _meta.get("ParentId", "")))
		return null

	# Запись script.parent.transperency = n / .pos = {..} / .size = {..} /
	# .rot = {..} / .material = "..." (OP_SETF)
	func mis_set_prop(prop: String, value) -> void:
		if prop == "transperency":
			var t := float(value)
			if not is_finite(t):
				t = 0.0
			mis_set_transparency(clampf(t, 0.0, 1.0))
		elif prop == "pos" or prop == "Position":
			_apply_pos_value(value)
		elif prop == "size" or prop == "Size":
			_apply_size_value(value)
		elif prop == "rot" or prop == "Rotation":
			_apply_rot_value(value)
		elif prop == "material" or prop == "Material":
			_set_material(str(value))
		elif prop == "color" or prop == "Color" or prop == "colour":
			# Смена цвета блока (как Color в Properties). Формат тот же,
			# что принимает apperance.col: "#rrggbb", имя, "r,g,b".
			var c := MisLuaAPI.parse_color(str(value))
			_meta["color"] = "#" + c.to_html(false)
			if _meta.has("Color"):
				_meta["Color"] = "#" + c.to_html(false)
			mis_apply_color(c)
		elif prop == "parent" or prop == "Parent":
			var pid := str(value)
			_meta["parent_id"] = pid
			if _meta.has("ParentId"):
				_meta["ParentId"] = pid
			if _block != null and is_instance_valid(_block):
				_block.set_meta("parent_id", pid)
			if _on_changed.is_valid():
				_on_changed.call()

	# Сменить материал блока (цвет/прозрачность не трогаются).
	func _set_material(name: String) -> void:
		if not Materials.is_valid(name):
			return
		if _meta.has("material"):
			_meta["material"] = name
		if _meta.has("Material"):
			_meta["Material"] = name
		if _block != null and is_instance_valid(_block):
			_block.set_meta("material", name)
		# Пересоздаём материал с новыми параметрами поверхности
		mis_apply_color(_color())

	func _color() -> Color:
		return Color(str(_meta.get("color", _meta.get("Color", "#FFFFFF"))))

	func _alpha() -> float:
		return 1.0 - float(_meta.get("transparency", _meta.get("Transparency", 0.0)))

	# Текущий материал блока ("Plastic"/"Concrete"/...): из меты, иначе с ноды
	func _material_name() -> String:
		var n := str(_meta.get("material", _meta.get("Material", "")))
		if n == "" and _block != null and is_instance_valid(_block):
			n = str(_block.get_meta("material", "Plastic"))
		if n == "":
			n = "Plastic"
		return n

	func _apply_material(color: Color, alpha: float) -> void:
		if _block == null or not is_instance_valid(_block):
			return
		if not _block is MeshInstance3D:
			return
		var mi := _block as MeshInstance3D
		if mi.mesh == null or mi.mesh.get_surface_count() == 0:
			return
		# Материал на инстансе (override), а не в меше — не влияет на другие
		# блоки и не конфликтует с общей геометрией.
		var old = mi.get_surface_override_material(0)
		var base_mat: BaseMaterial3D = old if old is StandardMaterial3D else StandardMaterial3D.new()
		base_mat.albedo_color = Color(color.r, color.g, color.b, alpha)
		if alpha < 1.0:
			base_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		else:
			base_mat.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
		# Параметры поверхности; Bricks — CPU-bake: кирпич с тинтом и раствор
		# склеиваются в одну текстуру, материал остаётся StandardMaterial3D
		var mat_out: Material = Materials.apply(base_mat, _material_name(), mi.scale)
		mi.set_surface_override_material(0, mat_out)

# ---------------------------------------------------------------- light

# Адаптер компонента Light (сущность типа Light), прикреплённого к блоку
# скрипта. Доступ через script.parent.light:
#   script.parent.light.range = 25          -- дальность (0.5..200)
#   script.parent.light.brightness = 3      -- яркость (0..10)
#   script.parent.light.color = "#ffaa00"   -- цвет ("red"/"#hex"/"r,g,b")
#   script.parent.light.type = "Spot"       -- тип: "Point" / "Spot"
#   script.parent.light.angle = 60          -- угол конуса Spot (1..89)
#   r = script.parent.light.range           -- чтение
# Если у блока нет Light — script.parent.light равен nil.
class LightTarget extends InstanceBase:
	var _gm: Object = null
	var _entity_id := ""

	func _data() -> Dictionary:
		if _gm == null or not is_instance_valid(_gm) or not _gm.has_method("get_entity"):
			return {}
		return _gm.get_entity(_entity_id)

	func _apply_prop(prop: String, value) -> bool:
		if _gm == null or not is_instance_valid(_gm) or not _gm.has_method("update_light_property"):
			return false
		return _gm.update_light_property(_entity_id, prop, value)

	func _to_f(v, def: float) -> float:
		if typeof(v) != TYPE_FLOAT and typeof(v) != TYPE_INT:
			return def
		var f := float(v)
		return f if is_finite(f) else def

	func _num_value(prop: String, def: float) -> float:
		return _to_f(_data().get(prop, def), def)

	# Тип света: "Point" / "Spot"
	func get_type() -> String:
		return str(_data().get("LightType", "Point"))
	func set_type(t) -> bool:
		var s := str(t).capitalize()
		if s != "Point" and s != "Spot":
			s = "Point"
		return _apply_prop("LightType", s)

	# Дальность света
	func get_range() -> float:
		return _num_value("Range", 10.0)
	func set_range(r) -> bool:
		return _apply_prop("Range", clampf(_to_f(r, 10.0), 0.5, 200.0))

	# Яркость
	func get_brightness() -> float:
		return _num_value("Brightness", 1.0)
	func set_brightness(b) -> bool:
		return _apply_prop("Brightness", clampf(_to_f(b, 1.0), 0.0, 10.0))

	# Цвет — всегда в одном формате "#rrggbb" (нижний регистр).
	# Скрипты сравнивают строки (c == "#ff0000"), поэтому формат обязан быть
	# стабильным независимо от того, кто писал цвет: PropertiesPanel пишет
	# to_html() в нижнем регистре, add_entity — "#FFFFFF" в верхнем. Без
	# нормализации первое же сравнение проваливалось в else.
	func get_color() -> String:
		var c := MisLuaAPI.parse_color(str(_data().get("Color", "#FFFFFF")))
		# Без print: скрипт фонаря читает цвет/яркость каждый кадр, и
		# строка в логе на каждое обращение забила бы консоль.
		return "#" + c.to_html(false)
	func set_color(c) -> bool:
		var hex := "#" + MisLuaAPI.parse_color(str(c)).to_html(false)
		# Без print: при смене цвета в цикле (например, мигание) лог
		# заполнялся бы одной и той же строкой.
		return _apply_prop("Color", hex)

	# Угол конуса Spot (градусы)
	func get_angle() -> float:
		return _num_value("Angle", 89.0)
	func set_angle(a) -> bool:
		return _apply_prop("Angle", clampf(_to_f(a, 89.0), 1.0, 89.0))

	# Направление луча Spot (грань объекта): Top/Bottom/Front/Back/Left/Right
	func get_facing() -> String:
		return str(_data().get("Facing", "Top"))
	func set_facing(f) -> bool:
		var s := str(f).capitalize()
		if not ["Top", "Bottom", "Front", "Back", "Left", "Right"].has(s):
			s = "Top"
		return _apply_prop("Facing", s)

	# Свободный угол луча: наклон / доворот (градусы)
	func get_rot_x() -> float:
		return _num_value("RotX", 0.0)
	func set_rot_x(v) -> bool:
		return _apply_prop("RotX", clampf(_to_f(v, 0.0), -90.0, 90.0))
	func get_rot_y() -> float:
		return _num_value("RotY", 0.0)
	func set_rot_y(v) -> bool:
		return _apply_prop("RotY", clampf(_to_f(v, 0.0), -180.0, 180.0))

	# Чтение script.parent.light.range / .type / ... (OP_GETF)
	func mis_get_prop(prop: String):
		match prop.to_lower():
			"type":
				return get_type()
			"range":
				return get_range()
			"brightness":
				return get_brightness()
			"color":
				return get_color()
			"angle":
				return get_angle()
			"facing":
				return get_facing()
			"rotx":
				return get_rot_x()
			"roty":
				return get_rot_y()
		return null

	# Запись script.parent.light.range = 25 (OP_SETF)
	func mis_set_prop(prop: String, value) -> void:
		match prop.to_lower():
			"type":
				set_type(str(value))
			"range":
				set_range(value)
			"brightness":
				set_brightness(value)
			"color":
				set_color(str(value))
			"angle":
				set_angle(value)
			"facing":
				set_facing(str(value))
			"rotx":
				set_rot_x(value)
			"roty":
				set_rot_y(value)

# ---------------------------------------------------------------- sound

# Адаптер компонента Sound (сущность типа Sound), прикреплённого к объекту
# скрипта. Доступ через script.parent.sound:
#   script.parent.sound.play()             -- проиграть один раз
#   script.parent.sound.stop()             -- остановить
#   script.parent.sound.playing            -- играет ли сейчас (bool)
#   script.parent.sound.volume = 0.5       -- громкость (0..1)
#   script.parent.sound.range = 40         -- дальность слышимости (метры)
#   script.parent.sound.enabled = false    -- выключить звук (не играет)
#   script.parent.sound.looped = true      -- повторять по кругу
#   script.parent.sound.path               -- путь в проекте (чтение)
# Если у объекта нет Sound — script.parent.sound равен nil.
class SoundTarget extends InstanceBase:
	var _gm: Object = null
	var _entity_id := ""

	func _data() -> Dictionary:
		if _gm == null or not is_instance_valid(_gm) or not _gm.has_method("get_entity"):
			return {}
		return _gm.get_entity(_entity_id)

	func _apply_prop(prop: String, value) -> bool:
		if _gm == null or not is_instance_valid(_gm) or not _gm.has_method("update_sound_property"):
			return false
		return _gm.update_sound_property(_entity_id, prop, value)

	func _to_f(v, def: float) -> float:
		if typeof(v) != TYPE_FLOAT and typeof(v) != TYPE_INT:
			return def
		var f := float(v)
		return f if is_finite(f) else def

	func _num_value(prop: String, def: float) -> float:
		return _to_f(_data().get(prop, def), def)

	# Громкость (0..1)
	func get_volume() -> float:
		return _num_value("Volume", 1.0)
	func set_volume(v) -> bool:
		return _apply_prop("Volume", clampf(_to_f(v, 1.0), 0.0, 1.0))

	# Дальность слышимости в метрах (0 = слышно везде)
	func get_range() -> float:
		return _num_value("Range", 30.0)
	func set_range(v) -> bool:
		return _apply_prop("Range", clampf(_to_f(v, 30.0), 0.0, 500.0))

	# Включён ли звук (выключенный молчит, настройки сохраняются)
	func get_enabled() -> bool:
		return bool(_data().get("Enabled", true))
	func set_enabled(v) -> bool:
		return _apply_prop("Enabled", bool(v))

	# Повтор по кругу
	func get_looped() -> bool:
		return bool(_data().get("Looped", false))
	func set_looped(v) -> bool:
		return _apply_prop("Looped", bool(v))

	# Путь к файлу в проекте (относительный) — только чтение
	func get_path() -> String:
		return str(_data().get("Path", ""))

	# Проиграть один раз (независимо от флага Playing сущности)
	func play() -> bool:
		if _gm == null or not is_instance_valid(_gm) or not _gm.has_method("sound_play"):
			return false
		return _gm.sound_play(_entity_id)

	func stop() -> bool:
		if _gm == null or not is_instance_valid(_gm) or not _gm.has_method("sound_stop"):
			return false
		return _gm.sound_stop(_entity_id)

	func is_playing() -> bool:
		if _gm == null or not is_instance_valid(_gm) or not _gm.has_method("sound_is_playing"):
			return false
		return _gm.sound_is_playing(_entity_id)

	# OP_GETF: script.parent.sound.volume / .range / ...
	func mis_get_prop(prop: String):
		match prop.to_lower():
			"volume":
				return get_volume()
			"range":
				return get_range()
			"enabled":
				return get_enabled()
			"looped":
				return get_looped()
			"path":
				return get_path()
			"playing":
				return is_playing()
		return null

	# OP_SETF: script.parent.sound.volume = 0.5 и т.п.
	func mis_set_prop(prop: String, value) -> void:
		match prop.to_lower():
			"volume":
				set_volume(value)
			"range":
				set_range(value)
			"enabled":
				set_enabled(value)
			"looped":
				set_looped(value)

# ---------------------------------------------------------------- textlabel

# Адаптер компонента TextLabel (сущность типа TextLabel), прикреплённого к
# объекту скрипта. Доступ через script.parent.textlabel:
#   script.parent.textlabel.text = "Hi!"           -- текст подписи
#   script.parent.textlabel.face = "Top"           -- сторона ("Top"/"Bottom"/...)
#   script.parent.textlabel.color = "#ff0000"      -- цвет ("red"/"#hex"/"r,g,b")
#   script.parent.textlabel.fontsize = 64          -- размер (8..512)
#   script.parent.textlabel.bold = true            -- жирный
#   script.parent.textlabel.italic = true          -- курсив
#   script.parent.textlabel.offset = 0.3           -- отступ от грани
#   script.parent.textlabel.visible = false        -- скрыть подпись
class TextLabelTarget extends InstanceBase:
	var _gm: Object = null
	var _entity_id := ""

	func _data() -> Dictionary:
		if _gm == null or not is_instance_valid(_gm) or not _gm.has_method("get_entity"):
			return {}
		return _gm.get_entity(_entity_id)

	func _apply_prop(prop: String, value) -> bool:
		if _gm == null or not is_instance_valid(_gm) or not _gm.has_method("update_text_property"):
			return false
		return _gm.update_text_property(_entity_id, prop, value)

	func _to_f(v, def: float) -> float:
		if typeof(v) != TYPE_FLOAT and typeof(v) != TYPE_INT:
			return def
		var f := float(v)
		return f if is_finite(f) else def

	func get_text() -> String:
		return str(_data().get("Text", "Text"))
	func set_text(v) -> bool:
		return _apply_prop("Text", str(v))

	func get_face() -> String:
		return str(_data().get("Face", "Top"))
	func set_face(v) -> bool:
		var s := str(v).capitalize()
		if not ["Top", "Bottom", "Front", "Back", "Left", "Right"].has(s):
			s = "Top"
		return _apply_prop("Face", s)

	# Цвет всегда в стабильном формате "#rrggbb" (как у Light.color)
	func get_color() -> String:
		var c := MisLuaAPI.parse_color(str(_data().get("Color", "#FFFFFF")))
		return "#" + c.to_html(false)
	func set_color(v) -> bool:
		var hex := "#" + MisLuaAPI.parse_color(str(v)).to_html(false)
		return _apply_prop("Color", hex)

	func get_fontsize() -> float:
		return _num_value("FontSize", 48.0)
	func set_fontsize(v) -> bool:
		return _apply_prop("FontSize", clampi(int(_to_f(v, 48.0)), 8, 512))

	# Семейство шрифта: "default"/"mono"/"serif"/"hand"
	func get_font() -> String:
		return str(_data().get("Font", "default"))
	func set_font(v) -> bool:
		var fam := str(v).to_lower()
		if not ["default", "mono", "serif", "hand"].has(fam):
			fam = "default"
		return _apply_prop("Font", fam)

	func get_bold() -> bool:
		return bool(_data().get("Bold", false))
	func set_bold(v) -> bool:
		return _apply_prop("Bold", bool(v))

	func get_italic() -> bool:
		return bool(_data().get("Italic", false))
	func set_italic(v) -> bool:
		return _apply_prop("Italic", bool(v))

	func get_offset() -> float:
		return _num_value("Offset", 0.1)
	func set_offset(v) -> bool:
		return _apply_prop("Offset", _to_f(v, 0.1))

	func get_visible() -> bool:
		return bool(_data().get("Visible", true))
	func set_visible(v) -> bool:
		return _apply_prop("Visible", bool(v))

	func _num_value(prop: String, def: float) -> float:
		return _to_f(_data().get(prop, def), def)

	# OP_GETF ("font" — семейство шрифта, "fontsize" — размер)
	func mis_get_prop(prop: String):
		match prop.to_lower():
			"text":
				return get_text()
			"face":
				return get_face()
			"color":
				return get_color()
			"font":
				return get_font()
			"fontsize":
				return get_fontsize()
			"bold":
				return get_bold()
			"italic":
				return get_italic()
			"offset":
				return get_offset()
			"visible":
				return get_visible()
		return null

	# OP_SETF
	func mis_set_prop(prop: String, value) -> void:
		match prop.to_lower():
			"text":
				set_text(value)
			"face":
				set_face(value)
			"color":
				set_color(value)
			"font":
				set_font(value)
			"fontsize":
				set_fontsize(value)
			"bold":
				set_bold(value)
			"italic":
				set_italic(value)
			"offset":
				set_offset(value)
			"visible":
				set_visible(value)

# ---------------------------------------------------------------- clickdetector

# Адаптер компонента ClickDetector (сущность типа ClickDetector). Доступ через
# script.parent.detect (синоним script.parent.clickdetector):
#   script.parent.detect.leftclick = true     -- клики левой кнопкой
#   script.parent.detect.rightclick = true    -- правой кнопкой
#   script.parent.detect.wheelclick = false   -- средней кнопкой (колесо)
#   script.parent.detect.maxdistance = 20     -- дистанция клика (метры)
# События приходят функциями скрипта: OnClick(), OnRightClick(), OnWheelClick().
class ClickDetectorTarget extends InstanceBase:
	var _gm: Object = null
	var _entity_id := ""

	func _data() -> Dictionary:
		if _gm == null or not is_instance_valid(_gm) or not _gm.has_method("get_entity"):
			return {}
		return _gm.get_entity(_entity_id)

	func _apply_prop(prop: String, value) -> bool:
		if _gm == null or not is_instance_valid(_gm) or not _gm.has_method("update_click_property"):
			return false
		return _gm.update_click_property(_entity_id, prop, value)

	func _to_f(v, def: float) -> float:
		if typeof(v) != TYPE_FLOAT and typeof(v) != TYPE_INT:
			return def
		var f := float(v)
		return f if is_finite(f) else def

	func get_leftclick() -> bool:
		return bool(_data().get("LeftClick", true))
	func set_leftclick(v) -> bool:
		return _apply_prop("LeftClick", bool(v))

	func get_rightclick() -> bool:
		return bool(_data().get("RightClick", true))
	func set_rightclick(v) -> bool:
		return _apply_prop("RightClick", bool(v))

	func get_wheelclick() -> bool:
		return bool(_data().get("WheelClick", false))
	func set_wheelclick(v) -> bool:
		return _apply_prop("WheelClick", bool(v))

	func get_maxdistance() -> float:
		return _to_f(_data().get("MaxDistance", 50.0), 50.0)
	func set_maxdistance(v) -> bool:
		return _apply_prop("MaxDistance", maxf(_to_f(v, 50.0), 0.0))

	# OP_GETF
	func mis_get_prop(prop: String):
		match prop.to_lower():
			"leftclick":
				return get_leftclick()
			"rightclick":
				return get_rightclick()
			"wheelclick":
				return get_wheelclick()
			"maxdistance":
				return get_maxdistance()
		return null

	# OP_SETF
	func mis_set_prop(prop: String, value) -> void:
		match prop.to_lower():
			"leftclick":
				set_leftclick(value)
			"rightclick":
				set_rightclick(value)
			"wheelclick":
				set_wheelclick(value)
			"maxdistance":
				set_maxdistance(value)

# ---------------------------------------------------------------- daycycle

# Глобальный объект `daycycle`: время суток и цикл дня/ночи из скрипта.
#
# Использование в MisLua:
#   daycycle.set_hour(18)          -- поставить время (0..24)
#   daycycle.hour                  -- прочитать текущий час
#   daycycle.set_length(120)       -- длительность суток в секундах
#   daycycle.set_paused(false)     -- включить/остановить ход времени
#   daycycle.is_paused()           -- узнать, стоит ли время
#
# Хост (_host) — это нода DayCycle в мире. Если её нет, все вызовы
# безвредно ничего не делают (скрипт не падает).
class DayCycleRef extends RefCounted:
	var _host: Object = null

	func set_hour(h) -> bool:
		if _host == null or not is_instance_valid(_host):
			return false
		_host.set_hour(float(h))
		return true

	func get_hour() -> float:
		if _host == null or not is_instance_valid(_host):
			return 0.0
		return float(_host.hour)

	func set_length(sec) -> bool:
		if _host == null or not is_instance_valid(_host):
			return false
		_host.set_day_length(float(sec))
		return true

	func set_paused(value) -> bool:
		if _host == null or not is_instance_valid(_host):
			return false
		_host.set_paused(bool(value))
		return true

	func is_paused() -> bool:
		if _host == null or not is_instance_valid(_host):
			return true
		return bool(_host.paused)

	# Чтение daycycle.hour / daycycle.paused (VM OP_GETF)
	func mis_get_prop(prop: String):
		match prop.to_lower():
			"hour":
				return get_hour()
			"paused":
				return is_paused()
		return null

	# Запись daycycle.hour = 18 / daycycle.paused = true (VM OP_SETF)
	func mis_set_prop(prop: String, value) -> void:
		match prop.to_lower():
			"hour":
				set_hour(value)
			"paused":
				set_paused(value)


# Фабрика объекта daycycle. host — нода DayCycle (может быть null).
static func create_daycycle(host: Object = null) -> DayCycleRef:
	var d := DayCycleRef.new()
	d._host = host
	return d

# ---------------------------------------------------------------- script

# Глобальный объект `script` (как script.Parent в Roblox Studio).
class ScriptRef extends RefCounted:
	var script_id := ""
	var script_name := "script"
	var parent_id := ""
	var _parent_block: Object = null

	# Чтение script.parent / script.Name / script.Id (VM OP_GETF)
	func mis_get_prop(prop: String):
		match prop:
			"parent":
				return _parent_block
			"Name":
				return script_name
			"Id":
				return script_id
			"ParentId":
				return parent_id
		return null

	func mis_set_prop(prop: String, value) -> void:
		pass

# ---------------------------------------------------------------- output

class Output extends RefCounted:
	var _logger: Callable = Callable()
	var _lines: Array = []

	func print(text) -> void:
		var s := MisLuaAPI.value_to_string(text)
		_lines.append(s)
		if _logger.is_valid():
			_logger.call(s)

	func clear() -> void:
		_lines.clear()

	func pull() -> String:
		return "\n".join(_lines)

# ---------------------------------------------------------------- apperance

class Appearance extends RefCounted:
	var _target: Object = null
	# Прозрачность 0..1 в смысле редактора: 0 = непрозрачный, 1 = полностью
	# прозрачный (то же, что Transparency в PropertiesPanel). Имя — диалект.
	var transperency := 0.0

	# Возвращает true, если цвет применён к привязанному блоку (позволяет
	# писать `if apperance.col("#hex") then ... end`), иначе false.
	func col(color3) -> bool:
		var c: Color = MisLuaAPI.parse_color(str(color3))
		if _target != null and _target.has_method("mis_apply_color"):
			_target.mis_apply_color(c)
			return true
		return false

	# Вызывается VM при apperance.имя = значение (OP_SETF для API-объектов).
	func mis_set_prop(prop: String, value) -> void:
		if prop == "transperency":
			var t := float(value)
			if not is_finite(t):
				t = 0.0
			t = clampf(t, 0.0, 1.0)
			transperency = t
			if _target != null and _target.has_method("mis_set_transparency"):
				_target.mis_set_transparency(t)

	# Вызывается VM при чтении apperance.имя (OP_GETF для API-объектов).
	func mis_get_prop(prop: String):
		if prop == "transperency":
			return transperency
		return null
