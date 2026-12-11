extends Tree
class_name SceneExplorer

# ==================== SceneExplorer.gd ====================
# Дерево мира: сущности (Model/Group), блоки и скрипты + контекстное меню
# по ПКМ (Copy/Paste/Cut/Copy+Paste/Rename/Remove/Copy Parameters).
# Rename — мини-окно: заголовок, поле и Cancel (F2 или двойной клик).

# Построчная диагностика дерева — только для отладки. В обычной работе
# выключена: печать каждого блока при каждой перестройке сильно тормозит.
const DEBUG_TREE_LOG := false
const TREE_CHUNK := 40

var blocks = []
var selected_id = ""
var hovered_item: TreeItem = null
var _updating = false
var _tree_chunking := false
# Состояние нажатия ЛКМ: клик по элементу, уже входящему в мультивыбор,
# может быть началом перетаскивания — выбор не сбрасываем до отпускания.
var _press_item: TreeItem = null
var _press_was_multi := false
# Идёт мультивыбор (Ctrl/Shift+клик). Пока флаг поднят, _on_item_selected
# НЕ отправляет одиночный выбор: Tree испускает item_selected на каждый
# select(), и без этого выделение сбрасывалось к одному объекту.
var _multi_selecting := false
var _suppress_item_selected_signals := false
var _context_item_id = ""
# Скрипты MisLua: массив словарей {Id, Name, ParentId, Source, Enabled}.
var scripts: Array = []
var selected_script_id = ""
var _context_item_type = ""
var _context_parent_id = ""
# Сущности Model/Group: {Id, Type, Name, ParentId}
var entities: Array = []
var selected_entity_id = ""
var search_query: String = ""
# Индексы «родитель -> дети», строятся один раз на перестройку дерева.
# Раньше для каждого блока/сущности заново перебирались ВСЕ блоки, скрипты
# и сущности — получался O(N²), из-за чего на большом мире добавление и
# выделение объектов сильно фризили.
var _by_parent_blocks: Dictionary = {}
var _by_parent_scripts: Dictionary = {}
var _by_parent_entities: Dictionary = {}
var _all_object_ids: Dictionary = {}

signal block_selected(block_id: String)
signal block_copy_requested(block_id: String)
signal block_cut_requested(block_id: String)
signal block_paste_requested()
signal block_duplicate_requested(block_id: String, at_original: bool)
signal block_rename_requested(block_id: String)
signal block_remove_requested(block_id: String)
# Save to JSON: выбранный блок/модель + дочерние объекты.
signal object_save_json_requested(object_id: String)
# Новый блок из пункта «Add Element» (parent_id: сущность-родитель или "")
signal block_add_requested(shape_name: String, parent_id: String)
signal script_selected(script_id: String)
# parent_block_id: Id блока-владельца ("" = мировой скрипт)
signal script_new_requested(parent_block_id: String)
signal script_rename_requested(script_id: String)
signal script_delete_requested(script_id: String)
signal script_copy_requested(script_id: String)
signal script_paste_requested(parent_id: String)
signal script_cut_requested(script_id: String)
signal script_duplicate_requested(script_id: String)
# Сущности Model/Group
signal entity_selected(entity_id: String)
signal entity_rename_requested(entity_id: String)
signal entity_remove_requested(entity_id: String)
signal entity_add_requested(entity_type: String)
# Раздел Lighting (время суток и глобальное освещение)
signal lighting_selected()
# Копирование модели (Copy+Paste из контекстного меню)
signal entity_duplicate_requested(entity_id: String)
signal entity_export_requested(entity_id: String)
# Разгруппировка модели (блоки обратно в мир/родителю, сущность удаляется)
signal entity_ungroup_requested(entity_id: String)
# Group: сгруппировать текущее выделение (обрабатывает EditorUIBuilder)
signal group_selection_requested()
# Множественный выбор (блоки; "E:" + id = сущность -> разворачивается в члены)
signal multi_objects_selected(ids: Array)
# Перетаскивание: ids -> новый родитель ("" = мир)
signal reparent_requested(ids: Array, parent_id: String)
# Инлайн-ренейм (имя уже введено прямо в дереве)
signal block_rename_inline_requested(block_id: String, new_name: String)
signal script_rename_inline_requested(script_id: String, new_name: String)
signal entity_rename_inline_requested(entity_id: String, new_name: String)

# id пунктов контекстного меню
const CTX_COPY = 10
const CTX_PASTE = 11
const CTX_CUT = 12
const CTX_CP = 20
const CTX_CP_ORIG = 21
const CTX_UNGROUP = 22
const CTX_GROUP = 23
const CTX_DUPLICATE = 24
const CTX_RENAME = 14
const CTX_REMOVE = 15
const CTX_COPY_PARAMS = 16
const CTX_SELECT_CHILDREN = 17
const CTX_SELECT_PARENT = 18
const CTX_SCRIPT_NEW = 30
const CTX_SCRIPT_RENAME = 31
const CTX_SCRIPT_DELETE = 32
const CTX_EXPORT_MODEL = 33
# Пункт «Add Element»: Script + формы блоков (подменю)
const CTX_ADD_SCRIPT = 40
const CTX_ADD_CUBE = 41
const CTX_ADD_SPHERE = 42
const CTX_ADD_CYLINDER = 43
const CTX_ADD_WEDGE = 44
const CTX_ADD_TORUS = 45
# Сущности Model/Group/Light и компоненты в подменю «Add Element»
const CTX_ADD_MODEL = 50
const CTX_ADD_GROUP = 51
const CTX_ADD_LIGHT = 52
const CTX_ADD_SOUND = 53
const CTX_ADD_TEXT = 54
const CTX_ADD_CLICK = 55
const CTX_ADD_DECAL = 56
const CTX_ADD_PHYSICSMOVE = 57
const CTX_ADD_WELD = 58
const CTX_ADD_VALUE = 59
const CTX_ADD_TOUCH = 60

# Формы, доступные в подменю «Add Element» (без Capsule, как в тулбаре)
const ADD_SHAPES = ["Cube", "Sphere", "Cylinder", "Wedge", "Torus", "Sculpture"]

var context_menu: PopupMenu

# --- ренейм: мини-окно (заголовок Rename + поле + Cancel) ---
var _rename_popup: PopupPanel = null
var _rename_field: LineEdit = null
var _rename_item: TreeItem = null
var _editing := false
var _context_item: TreeItem = null

func _ready():
	columns = 1
	column_titles_visible = false
	# ПОИСК ПО КЛАВИШАМ В ДЕРЕВЕ ОТКЛЮЧЁН.
	# У Tree есть встроенный allow_search: нажатие буквы перескакивает на
	# элемент с таким именем. В Explorer это мешало — буквы уходили в дерево
	# вместо камеры/горячих клавиш, а фильтр уже есть в отдельном поле.
	allow_search = false
	item_selected.connect(_on_item_selected)
	item_activated.connect(_on_item_activated)
	# SELECT_MULTI нужен для ВИЗУАЛЬНОЙ подсветки нескольких строк и работы
	# get_next_selected. Сам выбор полностью управляем вручную в _gui_input:
	# обычный клик — один элемент (deselect_all + select), Ctrl/Shift+клик —
	# добавление в мультивыбор. Tree свои нажатия не обрабатывает (accept).
	select_mode = Tree.SELECT_MULTI
	# Дроп только НА элемент (без «между»): перетаскивание на модель надёжнее,
	# и колесо прокрутки не сбивает цель при большом дереве.
	drop_mode_flags = Tree.DROP_MODE_ON_ITEM
	# Перетаскивание элементов на другие (смена родителя)
	set_drag_forwarding(
		Callable(self, "_get_drag_data"),
		Callable(self, "_can_drop_data"),
		Callable(self, "_drop_data"))
	
	mouse_entered.connect(_on_mouse_entered_tree)
	mouse_exited.connect(_on_mouse_exited_tree)
	
	_build_tree_theme()
	_build_context_menu()

func _build_tree_theme():
	var flat_style = StyleBoxFlat.new()
	flat_style.corner_radius_top_left = 0
	flat_style.corner_radius_top_right = 0
	flat_style.corner_radius_bottom_left = 0
	flat_style.corner_radius_bottom_right = 0
	
	var bg = flat_style.duplicate()
	bg.bg_color = Stylesheet.TREE_BG
	add_theme_stylebox_override("bg", bg)
	
	var normal = flat_style.duplicate()
	normal.bg_color = Stylesheet.TREE_BG
	add_theme_stylebox_override("normal", normal)
	
	var hover = flat_style.duplicate()
	hover.bg_color = Stylesheet.TREE_HOVER
	add_theme_stylebox_override("hover", hover)
	
	var selected = flat_style.duplicate()
	selected.bg_color = Stylesheet.TREE_SELECTED
	add_theme_stylebox_override("selected", selected)
	
	var selected_focus = flat_style.duplicate()
	selected_focus.bg_color = Stylesheet.TREE_SELECTED
	add_theme_stylebox_override("selected_focus", selected_focus)
	
	var selected_hover = flat_style.duplicate()
	selected_hover.bg_color = Stylesheet.TREE_SELECTED
	add_theme_stylebox_override("selected_hover", selected_hover)
	
	add_theme_color_override("font_color", Stylesheet.TREE_TEXT)
	add_theme_color_override("font_selected_color", Stylesheet.BUTTON_TEXT_HOVER)
	add_theme_color_override("font_hover_color", Stylesheet.BUTTON_TEXT_HOVER)
	
	add_theme_constant_override("icon_max_width", 16)
	add_theme_constant_override("icon_max_height", 16)

func refresh_theme() -> void:
	_build_tree_theme()
	if context_menu != null:
		context_menu.add_theme_stylebox_override("panel", Stylesheet.popup_menu_style())
		context_menu.add_theme_stylebox_override("normal", Stylesheet.popup_item_normal())
		context_menu.add_theme_stylebox_override("hover", Stylesheet.popup_item_hover())
		context_menu.add_theme_stylebox_override("pressed", Stylesheet.popup_item_pressed())
		context_menu.add_theme_stylebox_override("separator", Stylesheet.popup_separator())
		context_menu.add_theme_color_override("font_color", Stylesheet.POPUP_TEXT_COLOR)
		context_menu.add_theme_color_override("font_hover_color", Stylesheet.POPUP_TEXT_HOVER)
	queue_redraw()

func _icon(name: String) -> Texture2D:
	# У TouchDetector и ClickDetector одна и та же маркерная иконка.
	if name == "touchdetector":
		name = "clickdetector"
	var path = "res://icons/" + name + ".svg"
	if ResourceLoader.exists(path):
		return load(path)
	return null

# Иконка блока по типу формы: Cube->cube.svg, Sphere->sphere.svg и т.д.
# Неизвестные/новые формы получают иконку куба как fallback.
func _icon_for_shape(shape: String) -> Texture2D:
	var name = shape.to_lower()
	if not ["cube", "sphere", "cylinder", "wedge", "torus", "sculpture", "spawnblock", "seatblock"].has(name):
		name = "cube"
	return _icon(name)

func _style_popup(popup: PopupMenu):
	popup.add_theme_stylebox_override("panel", Stylesheet.popup_menu_style())
	popup.add_theme_stylebox_override("normal", Stylesheet.popup_item_normal())
	popup.add_theme_stylebox_override("hover", Stylesheet.popup_item_hover())
	popup.add_theme_stylebox_override("pressed", Stylesheet.popup_item_pressed())
	popup.add_theme_stylebox_override("separator", Stylesheet.popup_separator())
	popup.add_theme_color_override("font_color", Stylesheet.POPUP_TEXT_COLOR)
	# Иконки пунктов меню - 16px
	popup.add_theme_constant_override("icon_max_width", 16)
	popup.add_theme_constant_override("icon_max_height", 16)

func _build_context_menu():
	context_menu = PopupMenu.new()
	context_menu.name = "BlockContextMenu"
	_style_popup(context_menu)
	
	# «Add Element» — как в Roblox Studio: подменю с Script и всеми формами блоков.
	# Script добавляется ребёнком элемента под курсором, блок — на уровне мира.
	var add_menu = PopupMenu.new()
	add_menu.name = "AddElementMenu"
	_style_popup(add_menu)
	add_menu.add_icon_item(_icon("script"), "Script", CTX_ADD_SCRIPT)
	add_menu.add_separator()
	for i in ADD_SHAPES.size():
		add_menu.add_icon_item(_icon_for_shape(ADD_SHAPES[i]), ADD_SHAPES[i], CTX_ADD_CUBE + i)
	add_menu.add_separator()
	# Тип сущности только Model: компонент Group убран — он дублировал Model
	# и путал выбор. Группировка блоков осталась отдельным пунктом «Group»
	# в главном меню (CTX_GROUP) и создаёт Model.
	add_menu.add_icon_item(_icon("model"), "Model", CTX_ADD_MODEL)
	add_menu.add_icon_item(_icon("light"), "Light", CTX_ADD_LIGHT)
	add_menu.add_icon_item(_icon("sound"), "Sound", CTX_ADD_SOUND)
	add_menu.add_icon_item(_icon("textlabel"), "TextLabel", CTX_ADD_TEXT)
	add_menu.add_icon_item(_icon("clickdetector"), "ClickDetector", CTX_ADD_CLICK)
	add_menu.add_icon_item(_icon("clickdetector"), "TouchDetector", CTX_ADD_TOUCH)
	add_menu.add_icon_item(_icon("decal"), "Decal", CTX_ADD_DECAL)
	add_menu.add_icon_item(_icon("physicsmove"), "PhysicsMove", CTX_ADD_PHYSICSMOVE)
	add_menu.add_icon_item(_icon("weld"), "Weld", CTX_ADD_WELD)
	add_menu.add_icon_item(_icon("value"), "Value", CTX_ADD_VALUE)
	context_menu.add_child(add_menu)
	context_menu.add_submenu_item("Add Element", "AddElementMenu")
	context_menu.add_separator()
	
	context_menu.add_icon_item(_icon("copy"), "Copy", CTX_COPY, KEY_C | KEY_MASK_CTRL)
	context_menu.add_icon_item(_icon("paste"), "Paste", CTX_PASTE, KEY_V | KEY_MASK_CTRL)
	context_menu.add_icon_item(_icon("cut"), "Cut", CTX_CUT, KEY_X | KEY_MASK_CTRL)
	context_menu.add_icon_item(_icon("duplicate"), "Duplicate", CTX_DUPLICATE)
	
	var cp_menu = PopupMenu.new()
	cp_menu.name = "CopyPasteMenu"
	_style_popup(cp_menu)
	cp_menu.add_icon_item(_icon("duplicate"), "Copy+Paste", CTX_CP, KEY_D | KEY_MASK_CTRL)
	cp_menu.add_icon_item(_icon("duplicate"), "Copy+Paste in Original Location", CTX_CP_ORIG)
	context_menu.add_child(cp_menu)
	context_menu.add_submenu_item("Copy+Paste", "CopyPasteMenu")
	# Ungroup: только для Model/Group (в остальных случаях пункт неактивен)
	context_menu.add_icon_item(_icon("group"), "Ungroup", CTX_UNGROUP)
	# Group: сгруппировать блоки/выделение (для блоков, скриптов и корня)
	context_menu.add_icon_item(_icon("model"), "Group", CTX_GROUP, KEY_G | KEY_MASK_CTRL)
	context_menu.add_separator()
	# Выбор детей/родителя прямо из дерева (как в Roblox Studio).
	context_menu.add_icon_item(_icon("select"), "Select Children", CTX_SELECT_CHILDREN)
	context_menu.add_icon_item(_icon("select"), "Select Parent", CTX_SELECT_PARENT)
	context_menu.add_separator()
	
	# Rename/Remove универсальны: действуют и на блоки, и на скрипты, и на сущности
	context_menu.add_icon_item(_icon("edit"), "Rename", CTX_RENAME, KEY_F2)
	context_menu.add_icon_item(_icon("remove"), "Remove", CTX_REMOVE, KEY_DELETE)
	context_menu.add_separator()
	context_menu.add_icon_item(_icon("open"), "Save to JSON", CTX_COPY_PARAMS)
	# Экспорт готового объекта в формат AssetBox (только для Model/Group).
	context_menu.add_icon_item(_icon("assetbox"), "Export to .mbmodel", CTX_EXPORT_MODEL)
	context_menu.add_separator()
	context_menu.add_icon_item(_icon("add"), "New Script", CTX_SCRIPT_NEW)
	
	context_menu.id_pressed.connect(_on_context_action)
	cp_menu.id_pressed.connect(_on_context_action)
	add_menu.id_pressed.connect(_on_context_action)
	add_child(context_menu)

func _on_mouse_entered_tree():
	pass

func _on_mouse_exited_tree():
	hovered_item = null

func update_blocks(new_blocks: Array):
	blocks = new_blocks
	_rebuild_tree()

func update_scripts(new_scripts: Array):
	scripts = new_scripts
	_rebuild_tree()

func update_entities(new_entities: Array):
	entities = new_entities
	_rebuild_tree()

# Пакетное обновление: сущности + скрипты + блоки за ОДНУ перестройку.
# Раньше три отдельных update_* перестраивали всё дерево три раза подряд —
# при большом мире добавление объекта заметно подвешивало редактор.
func update_all(new_entities: Array, new_scripts: Array, new_blocks: Array):
	entities = new_entities
	scripts = new_scripts
	blocks = new_blocks
	_rebuild_tree()


# ==================== ФОКУСИРОВКА ====================
#
# Прокручивает дерево к объекту, раскрывает всех его родителей и
# подсвечивает строку. Нужно после выделения в 3D, добавления, дубля и
# любых действий: иначе объект «теряется» где-то в длинном списке.

# Находит TreeItem по id объекта (блок/сущность/скрипт).
func _find_item_by_id(target_id: String) -> TreeItem:
	if target_id == "":
		return null
	var stack: Array = []
	var r := get_root()
	if r != null:
		stack.append(r)
	while not stack.is_empty():
		var it: TreeItem = stack.pop_back()
		if _item_id(it) == target_id:
			return it
		var ch := it.get_first_child()
		while ch != null:
			stack.append(ch)
			ch = ch.get_next()
	return null


# Прокручивает к объекту и подсвечивает его.
#
# По умолчанию разворачивает родителей: выбор из 3D/кода должен показывать
# объект, даже если модель свёрнута. Программный вызов не должен ломать
# ручное свёртывание стрелкой — EditorUIBuilder вызывает focus_object только
# когда выбор пришёл НЕ из клика по дереву.
func focus_object(focus_id: String, need_scroll: bool = true, expand_parents: bool = true) -> bool:
	var it := _find_item_by_id(focus_id)
	if it == null:
		print("🎯 focus_object: '", focus_id, "' NOT FOUND in the tree")
		return false
	_suppress_selection_signals()
	print("🎯 focus_object: '", focus_id, "' found, scroll=", need_scroll)
	if expand_parents:
		var p: TreeItem = it.get_parent()
		while p != null:
			if p != get_root() and p.collapsed:
				p.collapsed = false
				var pid: String = _item_id(p)
				if pid != "":
					_collapsed_persist.erase(pid)
			p = p.get_parent()
	_skip_single_emit = true
	deselect_all()
	it.select(0)
	_set_selected_fields(it)
	_skip_single_emit = false
	if need_scroll:
		scroll_to_item(it)
	return true


# Флаг: пропустить отправку одиночного выбора при программном select().
var _skip_single_emit := false


# ---------------------------------------------------------------- дерево

func _rebuild_tree():
	if _updating:
		return
	var _perf_t0 := Time.get_ticks_msec()
	_updating = true
	_suppress_selection_signals()
	_finish_edit()
	
	# СВЁРНУТОСТЬ МОДЕЛЕЙ ПЕРЕЖИВАЕТ ПЕРЕСТРОЙКУ.
	#
	# clear() уничтожает все TreeItem, поэтому раскрытые/свёрнутые ветки
	# терялись, и модели снова разворачивались сами. Состояние копится в
	# _collapsed_persist и восстанавливается после построения. При первом
	# же построении (дерево пустое) поле остаётся пустым — блокировок нет.
	var collapsed_ids := _collect_collapsed_ids()
	
	clear()
	hovered_item = null
	# Диагностические построчные print'ы УБРАНЫ: они печатали ВСЕ блоки и
	# сущности при каждой перестройке дерева (а она идёт при добавлении,
	# выделении, смене родителя). На большом мире это заметно фризило и
	# раздувало лог/консоль. При необходимости включайте через переменную.
	if DEBUG_TREE_LOG:
		print("🌳 rebuild_tree: blocks=", blocks.size(),
				" entities=", entities.size(), " scripts=", scripts.size())

	_prepare_tree_indexes()
	
	var root = create_item()
	root.set_text(0, "World")
	root.set_meta("type", "root")
	
	# --- Сущности Model/Group: сначала верхний уровень, затем вложенные ---
	var placed := {}
	for e in entities:
		if str(e.get("ParentId", "")) != "":
			continue
		_append_entity_item(root, e, placed)
	# «Осиротевшие» (родитель не найден/удалён) — тоже на верхний уровень.
	# Если ParentId указывает на существующий объект (блок/сущность), элемент
	# добавится туда как ребёнок (например, Light-компонент блока или модели).
	for e in entities:
		if not placed.has(str(e.get("Id", ""))):
			var pid := str(e.get("ParentId", ""))
			if pid != "" and _object_exists(pid):
				continue
			_append_entity_item(root, e, placed)
	
	# --- Блоки БЕЗ родителя: прямо под "World" (групп форм больше нет) ---
	for block in blocks:
		if not is_instance_valid(block):
			continue
		if str(block.get_meta("parent_id", "")) != "":
			continue  # блок принадлежит сущности
		_append_block_item(root, block, placed)
	
	# Мировые скрипты (ParentId пуст) — дети корня "World"
	for s in scripts:
		if typeof(s) != TYPE_DICTIONARY:
			continue
		if str(s.get("ParentId", "")) != "":
			continue
		_append_script_item(root, s)

	# Раздел Lighting (глобальное освещение: время суток) — отдельный корень
	# дерева (не ребёнок World), как и раздел "World".
	var light_root = create_item()
	light_root.set_text(0, "Lighting")
	light_root.set_icon(0, _icon("light"))
	light_root.set_meta("type", "lighting")
	
	# ВОССТАНАВЛИВАЕМ СВЁРНУТЫЕ ВЕТКИ
	_apply_collapsed_ids(collapsed_ids)
	if search_query != "":
		_apply_search_filter()
	
	_updating = false
	print("[PERF] SceneExplorer._rebuild_tree: blocks=", blocks.size(),
			" entities=", entities.size(), " scripts=", scripts.size(),
			" ms=", Time.get_ticks_msec() - _perf_t0)


func update_all_chunked(new_entities: Array, new_scripts: Array, new_blocks: Array, on_done: Callable = Callable()) -> void:
	entities = new_entities
	scripts = new_scripts
	blocks = new_blocks
	print("[PERF] SceneExplorer.update_all_chunked: entities=", entities.size(), " scripts=", scripts.size(), " blocks=", blocks.size())
	_rebuild_tree_chunked(on_done)


func _rebuild_tree_chunked(on_done: Callable = Callable()) -> void:
	if _updating or _tree_chunking:
		return
	var t0 := Time.get_ticks_msec()
	_tree_chunking = true
	_updating = true
	_finish_edit()
	var collapsed_ids := _collect_collapsed_ids()
	clear()
	hovered_item = null
	_prepare_tree_indexes()

	var root = create_item()
	root.set_text(0, "World")
	root.set_meta("type", "root")

	var placed := {}
	var root_seen := {}
	var jobs: Array = []
	for e in entities:
		if typeof(e) != TYPE_DICTIONARY:
			continue
		var eid := str(e.get("Id", ""))
		if eid == "" or root_seen.has(eid):
			continue
		if str(e.get("ParentId", "")) == "":
			root_seen[eid] = true
			jobs.append({"kind": "entity", "parent": root, "data": e})
	for e in entities:
		if typeof(e) != TYPE_DICTIONARY:
			continue
		var eid2 := str(e.get("Id", ""))
		if eid2 == "" or root_seen.has(eid2):
			continue
		var pid := str(e.get("ParentId", ""))
		if pid != "" and _object_exists(pid):
			continue
		root_seen[eid2] = true
		jobs.append({"kind": "entity", "parent": root, "data": e})
	for block in blocks:
		if not is_instance_valid(block):
			continue
		if str(block.get_meta("parent_id", "")) == "":
			jobs.append({"kind": "block", "parent": root, "data": block})
	for s in scripts:
		if typeof(s) != TYPE_DICTIONARY:
			continue
		if str(s.get("ParentId", "")) == "":
			jobs.append({"kind": "script", "parent": root, "data": s})

	var light_root = create_item()
	light_root.set_text(0, "Lighting")
	light_root.set_icon(0, _icon("light"))
	light_root.set_meta("type", "lighting")

	var cursor := 0
	var frames := 0
	while cursor < jobs.size():
		var stop := mini(cursor + TREE_CHUNK, jobs.size())
		while cursor < stop:
			var job: Dictionary = jobs[cursor]
			cursor += 1
			var parent_item: TreeItem = job.get("parent")
			if parent_item == null:
				continue
			var kind := str(job.get("kind", ""))
			if kind == "entity":
				var e: Dictionary = job.get("data", {})
				var eid3 := str(e.get("Id", ""))
				if eid3 == "" or placed.has(eid3):
					continue
				var item := _make_entity_item(parent_item, e)
				if item == null:
					continue
				placed[eid3] = true
				for b in _by_parent_blocks.get(eid3, []):
					if is_instance_valid(b):
						jobs.append({"kind": "block", "parent": item, "data": b})
				for s2 in _by_parent_scripts.get(eid3, []):
					if typeof(s2) == TYPE_DICTIONARY:
						jobs.append({"kind": "script", "parent": item, "data": s2})
				for e2 in _by_parent_entities.get(eid3, []):
					if typeof(e2) == TYPE_DICTIONARY:
						jobs.append({"kind": "entity", "parent": item, "data": e2})
			elif kind == "block":
				var block = job.get("data")
				if not is_instance_valid(block):
					continue
				var block_item := _make_block_item(parent_item, block)
				if block_item == null:
					continue
				var bid := ""
				if block.has_meta("id"):
					bid = str(block.get_meta("id"))
				for child in _by_parent_blocks.get(bid, []):
					if is_instance_valid(child):
						jobs.append({"kind": "block", "parent": block_item, "data": child})
				for s3 in _by_parent_scripts.get(bid, []):
					if typeof(s3) == TYPE_DICTIONARY:
						jobs.append({"kind": "script", "parent": block_item, "data": s3})
				for e3 in _by_parent_entities.get(bid, []):
					if typeof(e3) == TYPE_DICTIONARY:
						var etype := str(e3.get("Type", ""))
						if ["Light", "Sound", "TextLabel", "ClickDetector", "TouchDetector", "Decal", "PhysicsMove", "Weld", "Value"].has(etype):
							jobs.append({"kind": "entity", "parent": block_item, "data": e3})
			elif kind == "script":
				var s4: Dictionary = job.get("data", {})
				_append_script_item(parent_item, s4)
		await get_tree().process_frame
		frames += 1

	var t_post := Time.get_ticks_msec()
	_apply_collapsed_ids(collapsed_ids)
	if search_query != "":
		_apply_search_filter()
	var post_ms := Time.get_ticks_msec() - t_post
	_updating = false
	_tree_chunking = false
	print("[PERF] SceneExplorer._rebuild_tree_chunked: jobs=", jobs.size(), " frames=", frames, " post_ms=", post_ms, " total_ms=", Time.get_ticks_msec() - t0)
	if on_done.is_valid():
		on_done.call()


func _prepare_tree_indexes() -> void:
	_by_parent_blocks.clear()
	_by_parent_scripts.clear()
	_by_parent_entities.clear()
	_all_object_ids.clear()
	for b in blocks:
		if not is_instance_valid(b):
			continue
		var bpid := str(b.get_meta("parent_id", ""))
		if not _by_parent_blocks.has(bpid):
			_by_parent_blocks[bpid] = []
		_by_parent_blocks[bpid].append(b)
		if b.has_meta("id"):
			_all_object_ids[str(b.get_meta("id"))] = true
	for s in scripts:
		if typeof(s) != TYPE_DICTIONARY:
			continue
		var spid := str(s.get("ParentId", ""))
		if not _by_parent_scripts.has(spid):
			_by_parent_scripts[spid] = []
		_by_parent_scripts[spid].append(s)
	for e in entities:
		if typeof(e) != TYPE_DICTIONARY:
			continue
		var epid := str(e.get("ParentId", ""))
		if not _by_parent_entities.has(epid):
			_by_parent_entities[epid] = []
		_by_parent_entities[epid].append(e)
		_all_object_ids[str(e.get("Id", ""))] = true


# Собирает id СВЁРНУТЫХ узлов (модели, блоки с детьми) до перестройки.
#
# РЕЗУЛЬТАТ КОПИТСЯ В ПОЛЕ _collapsed_persist.
#
# clear() уничтожает TreeItem, поэтому состояние «свёрнуто» существует
# только до перестройки. Запоминать в ЛОКАЛЬНОЙ переменной недостаточно:
# update_blocks/update_scripts/update_entities вызывают _rebuild_tree по
# три раза подряд, и второй вызов не видел бы, что пользователь свернул
# модель при первом. Поле живёт между вызовами.
func _collect_collapsed_ids() -> Dictionary:
	var stack: Array = []
	var r := get_root()
	if r != null:
		stack.append(r)
	while not stack.is_empty():
		var it: TreeItem = stack.pop_back()
		# Свёрнутый = есть дети, но узел закрыт
		if it.get_child_count() > 0 and it.collapsed:
			var id := _item_id(it)
			if id != "":
				_collapsed_persist[id] = true
		# Развёрнутый вручную — убираем из списка свёрнутых
		if it.get_child_count() > 0 and not it.collapsed:
			var id2 := _item_id(it)
			if id2 != "":
				_collapsed_persist.erase(id2)
		var ch := it.get_first_child()
		while ch != null:
			stack.append(ch)
			ch = ch.get_next()
	return _collapsed_persist.duplicate()


# Проставляет свёрнутость узлам по их id после перестройки.
func _apply_collapsed_ids(collapsed: Dictionary) -> void:
	if collapsed.is_empty():
		return
	var stack: Array = []
	var r := get_root()
	if r != null:
		stack.append(r)
	while not stack.is_empty():
		var it: TreeItem = stack.pop_back()
		var id := _item_id(it)
		if id != "" and collapsed.has(id):
			it.collapsed = true
		var ch := it.get_first_child()
		while ch != null:
			stack.append(ch)
			ch = ch.get_next()


# id объекта, привязанный к TreeItem (блок/сущность/скрипт).
#
# Узлы хранят разные метки: "entity_id", "block_id", "script_id".
# Возвращает первый непустой.
func _item_id(it: TreeItem) -> String:
	for key in ["entity_id", "block_id", "script_id", "id"]:
		if it.has_meta(key):
			var v := str(it.get_meta(key))
			if v != "":
				return v
	return ""

# Существует ли объект с данным id (блок или сущность)?
func _object_exists(target_id: String) -> bool:
	if target_id == "":
		return true
	return _all_object_ids.has(target_id)

# Элемент сущности Model/Group + её дети (блоки, скрипты, вложенные сущности)
func _append_entity_item(parent_item: TreeItem, e: Dictionary, placed: Dictionary):
	var eid := str(e.get("Id", ""))
	if eid == "" or placed.has(eid):
		return
	placed[eid] = true
	var item := _make_entity_item(parent_item, e)
	if item == null:
		return
	
	# Блоки-дети (ParentId == eid)
	for block in _by_parent_blocks.get(eid, []):
		if is_instance_valid(block):
			_append_block_item(item, block, placed)
	# Скрипты-дети (ParentId == eid)
	for s in _by_parent_scripts.get(eid, []):
		_append_script_item(item, s)
	# Вложенные сущности
	for e2 in _by_parent_entities.get(eid, []):
		_append_entity_item(item, e2, placed)

func _append_block_item(parent_item: TreeItem, block, placed: Dictionary):
	var block_item := _make_block_item(parent_item, block)
	if block_item == null:
		return
	var block_id = ""
	if block.has_meta("id"):
		block_id = str(block.get_meta("id"))
	
	# Блоки-дети (ParentId == block_id) — блок-в-блоке, рекурсивно
	for child in _by_parent_blocks.get(str(block_id), []):
		if is_instance_valid(child):
			_append_block_item(block_item, child, placed)
	# Скрипты-дети блока (ParentId == block_id)
	for s in _by_parent_scripts.get(str(block_id), []):
		_append_script_item(block_item, s)
	# Компоненты блока (Light/Sound/TextLabel/ClickDetector) — дети блока
	for e in _by_parent_entities.get(str(block_id), []):
		if ["Light", "Sound", "TextLabel", "ClickDetector", "TouchDetector", "Decal", "PhysicsMove", "Weld", "Value"].has(str(e.get("Type", ""))):
			_append_entity_item(block_item, e, placed)

func _append_script_item(parent_item: TreeItem, s: Dictionary):
	var s_id = str(s.get("Id", ""))
	var s_item = create_item(parent_item)
	if s_item == null:
		return
	s_item.set_text(0, str(s.get("Name", "Script")))
	s_item.set_icon(0, _icon("script"))
	s_item.set_meta("type", "script")
	s_item.set_meta("script_id", s_id)
	s_item.set_meta("parent_block_id", str(s.get("ParentId", "")))
	s_item.set_meta("raw_name", str(s.get("Name", "Script")))
	s_item.collapsed = false
	if s_id == selected_script_id:
		s_item.select(0)

func _make_entity_item(parent_item: TreeItem, e: Dictionary) -> TreeItem:
	var eid := str(e.get("Id", ""))
	if eid == "":
		return null
	var etype := str(e.get("Type", "Model"))
	var ename := str(e.get("Name", etype))
	var item := create_item(parent_item)
	if item == null:
		return null
	item.set_text(0, ename)
	item.set_icon(0, _icon(etype.to_lower()))
	item.set_meta("type", "entity")
	item.set_meta("entity_id", eid)
	item.set_meta("entity_type", etype)
	item.set_meta("raw_name", ename)
	if eid == selected_entity_id:
		item.select(0)
	return item


func _make_block_item(parent_item: TreeItem, block) -> TreeItem:
	var block_item = create_item(parent_item)
	if block_item == null:
		return null
	var block_id = ""
	if block.has_meta("id"):
		block_id = str(block.get_meta("id"))
	var block_name = "Block"
	if block.has_meta("name"):
		block_name = block.get_meta("name")
	block_item.set_text(0, block_name)
	block_item.set_icon(0, _icon_for_shape(str(block.get_meta("type", "Cube"))))
	block_item.set_meta("type", "block")
	block_item.set_meta("block_id", block_id)
	block_item.set_meta("block_ref", block)
	block_item.set_meta("raw_name", block_name)
	if block_id == selected_id:
		block_item.select(0)
	return block_item


func _suppress_selection_signals() -> void:
	_suppress_item_selected_signals = true

func _clear_programmatic_suppression() -> void:
	_suppress_item_selected_signals = false

func _on_item_selected():
	if _updating:
		print("⚠️ _on_item_selected skipped (_updating stuck?)")
		return
	if _suppress_item_selected_signals:
		return
	# ПРОГРАММНЫЙ ВЫБОР (focus_object) не должен рассылать сигналы:
	# он вызывается ПОСЛЕ выделения в 3D, и отправка block_selected
	# снова запустила бы цепочку выбора — выделение «прыгало» бы.
	if _skip_single_emit:
		return
	# ВО ВРЕМЯ МУЛЬТИВЫБОРА не шлём одиночный выбор.
	#
	# Tree испускает item_selected на КАЖДЫЙ select()/deselect(), в том числе
	# при Ctrl+клике. Без этой проверки обработчик отправлял block_selected
	# с одним id, редактор сбрасывал выделение к одному объекту — и в
	# Explorer подсвечивалась одна строка вместо нескольких.
	if _multi_selecting:
		return
	var selected = get_selected()
	if selected == null:
		return
	# SELECT_SINGLE гарантирует: после обычного клика выбран ровно один
	# элемент (Tree сам снимает остальных). Отправляем его наружу.
	_sync_and_emit(selected)

func _count_selected() -> int:
	var n := 0
	var it := get_next_selected(null)
	while it != null:
		n += 1
		it = get_next_selected(it)
	return n

func _emit_multi_selection():
	var ids: Array = _raw_selected_ids()
	if not ids.is_empty():
		print("🎯 Explorer -> multi: ", ids)
		multi_objects_selected.emit(ids)

# Сырой выбор дерева: блоки обычным id, сущности с префиксом "E:".
# Нужен операциям (Group), чтобы отличить «выбрана модель» от «выбраны
# отдельные блоки внутри модели».
func _raw_selected_ids() -> Array:
	var ids: Array = []
	var it := get_next_selected(null)
	while it != null:
		var t := str(it.get_meta("type", ""))
		if t == "block":
			ids.append(str(it.get_meta("block_id", "")))
		elif t == "entity":
			ids.append("E:" + str(it.get_meta("entity_id", "")))
		it = get_next_selected(it)
	return ids

func get_raw_selected_ids() -> Array:
	return _raw_selected_ids()

func get_selected_script_id() -> String:
	var it := get_selected()
	if it != null and str(it.get_meta("type", "")) == "script":
		var sid := str(it.get_meta("script_id", ""))
		if sid != "":
			selected_script_id = sid
			return sid
	return ""

func _set_selected_fields(item: TreeItem):
	selected_id = ""
	selected_entity_id = ""
	selected_script_id = ""
	if item == null:
		return
	match str(item.get_meta("type", "")):
		"block":
			selected_id = str(item.get_meta("block_id", ""))
		"entity":
			selected_entity_id = str(item.get_meta("entity_id", ""))
		"script":
			selected_script_id = str(item.get_meta("script_id", ""))

func _sync_and_emit(item: TreeItem):
	# Во время мультивыбора одиночный выбор не отправляем: он сбросил бы
	# выделение к одному объекту (см. _multi_selecting).
	if _multi_selecting:
		return
	_set_selected_fields(item)
	# ПОМЕТКА «ВЫБОР ПРИШЁЛ ОТ КЛИКА В ДЕРЕВЕ».
	#
	# _on_block_selected затем зовёт focus_object(), который РАСКРЫВАЕТ
	# родителей и прокручивает к объекту. Если пользователь только что
	# СВЕРНУЛ модель, клик по стрелке тоже даёт item_selected — и фокус
	# тут же разворачивал её обратно: «не могу закрыть стрелочкой».
	#
	# Флаг взводится на время отправки сигнала: редактор видит его и
	# пропускает раскрытие/прокрутку — пользователь и так смотрит в дерево.
	_came_from_explorer_click = true
	var item_type = item.get_meta("type", "")
	if item_type == "block":
		var block_id = item.get_meta("block_id", "")
		if block_id != "":
			selected_id = block_id
			selected_entity_id = ""
			print("📦 Explorer -> block_selected: ", block_id)
			block_selected.emit(block_id)
	elif item_type == "script":
		var script_id = item.get_meta("script_id", "")
		if script_id != "":
			selected_script_id = script_id
			script_selected.emit(script_id)
	elif item_type == "entity":
		var entity_id = item.get_meta("entity_id", "")
		if entity_id != "":
			selected_entity_id = entity_id
			selected_id = ""
			print("🧩 Explorer -> entity_selected: ", entity_id)
			entity_selected.emit(entity_id)
	elif item_type == "lighting":
		selected_entity_id = ""
		selected_id = ""
		print("💡 Explorer -> lighting selected")
		lighting_selected.emit()
	_came_from_explorer_click = false


# true, пока отправляется выбор, инициированный КЛИКОМ в дереве.
# Читается редактором: в этом случае фокус/раскрытие не нужны.
var _came_from_explorer_click := false

# Свёрнутые узлы (id -> true). Живёт МЕЖДУ перестройками дерева.
#
# clear() в _rebuild_tree уничтожает все TreeItem вместе с их состоянием
# collapsed. Без этого поля пользователь не мог свернуть модель: тройная
# перестройка (entities -> scripts -> blocks) сбрасывала состояние.
var _collapsed_persist: Dictionary = {}


func came_from_explorer_click() -> bool:
	return _came_from_explorer_click

func _on_item_activated():
	# Двойной клик по элементу — ренейм-попап
	if _updating:
		return
	_start_inline_rename(get_selected())

# ------------------------------------------------------------ ренейм-попап

# Ренейм — мини-окно: заголовок «Rename», поле ввода и кнопка Cancel.
# Enter — применить, Esc / Cancel / клик вне — отмена. Позиция — глобальная
# позиция элемента (как у контекстного меню).
func _build_rename_popup():
	if _rename_popup != null:
		return
	_rename_popup = PopupPanel.new()
	_rename_popup.name = "RenamePopup"
	_rename_popup.add_theme_stylebox_override("panel", Stylesheet.popup_menu_style())
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	var title := Label.new()
	title.text = "Rename"
	title.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT_HOVER)
	title.add_theme_font_size_override("font_size", 14)
	_rename_field = LineEdit.new()
	_rename_field.custom_minimum_size = Vector2(160, 0)
	_rename_field.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	_rename_field.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	_rename_field.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	_rename_field.add_theme_color_override("caret_color", Stylesheet.BUTTON_TEXT_HOVER)
	_rename_field.text_submitted.connect(_on_edit_submitted)
	_rename_field.focus_exited.connect(_on_edit_cancelled)
	_rename_field.gui_input.connect(_on_edit_gui_input)
	var cancel := Button.new()
	cancel.text = "Cancel"
	cancel.add_theme_stylebox_override("normal", Stylesheet.button_normal())
	cancel.add_theme_stylebox_override("hover", Stylesheet.button_hover())
	cancel.add_theme_stylebox_override("pressed", Stylesheet.button_pressed())
	cancel.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	cancel.add_theme_color_override("font_hover_color", Stylesheet.BUTTON_TEXT_HOVER)
	cancel.add_theme_color_override("font_pressed_color", Stylesheet.BUTTON_TEXT_HOVER)
	cancel.pressed.connect(_on_edit_cancelled)
	var btns := HBoxContainer.new()
	btns.alignment = BoxContainer.ALIGNMENT_END
	btns.add_child(cancel)
	vbox.add_child(title)
	vbox.add_child(_rename_field)
	vbox.add_child(btns)
	_rename_popup.add_child(vbox)
	# Закрытие окна любым способом (клик вне / потеря фокуса) = отмена
	_rename_popup.popup_hide.connect(_on_edit_cancelled)
	add_child(_rename_popup)

func _start_inline_rename(item: TreeItem):
	# is_instance_valid: дерево могло перестроиться, пока контекстное меню
	# было открыто — обращение к freed TreeItem роняет приложение (segfault).
	if item == null or not is_instance_valid(item) or _editing:
		return
	var itype := str(item.get_meta("type", ""))
	if itype != "block" and itype != "script" and itype != "entity":
		return
	_build_rename_popup()
	_rename_item = item
	_editing = true
	_rename_field.text = str(item.get_meta("raw_name", item.get_text(0)))
	
	# ПОЛОЖЕНИЕ ОКНА — ПО СТРОКЕ ДЕРЕВА.
	#
	# get_item_area_rect() в Godot 4 возвращает прямоугольник УЖЕ в
	# координатах виджета, то есть с учётом прокрутки. Раньше отсюда
	# дополнительно вычитался get_scroll(), и при прокрученном дереве
	# окно уезжало от строки ровно на величину прокрутки.
	var rect: Rect2 = get_item_area_rect(item)
	var base := get_screen_position() + rect.position
	# Окно под строкой; если снизу нет места — над строкой
	var est_h := 92.0
	var screen_h := float(DisplayServer.screen_get_size(DisplayServer.window_get_current_screen()).y)
	var below := base.y + rect.size.y + est_h <= screen_h
	var popup_pos := Vector2(base.x + 2, base.y + rect.size.y if below else base.y - est_h)
	_rename_popup.popup(Rect2i(Vector2i(popup_pos), Vector2i.ZERO))
	# Фокус откладываем: нативное окно попапа должно сначала показаться.
	# Анимацию размера здесь НЕ применяем: внутри поле ввода, и изменение
	# размера окна во время ввода сбивало бы расположение текста и курсора.
	_rename_field.grab_focus.call_deferred()
	_rename_field.select_all.call_deferred()

func _on_edit_submitted(new_text: String):
	if not _editing:
		return
	var item = _rename_item
	var name := new_text.strip_edges()
	_editing = false
	_finish_edit()
	if item == null or not is_instance_valid(item) or name == "":
		return
	match str(item.get_meta("type", "")):
		"block":
			block_rename_inline_requested.emit(str(item.get_meta("block_id", "")), name)
		"script":
			script_rename_inline_requested.emit(str(item.get_meta("script_id", "")), name)
		"entity":
			entity_rename_inline_requested.emit(str(item.get_meta("entity_id", "")), name)

func _on_edit_cancelled():
	if not _editing:
		return
	_editing = false
	_finish_edit()

func _on_edit_gui_input(event: InputEvent):
	if event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed:
		_editing = false
		_finish_edit()
		accept_event()

func _finish_edit():
	if _rename_popup:
		_rename_popup.hide()
	_rename_item = null

# ------------------------------------------------------------ обработка ввода

func _gui_input(event: InputEvent):
	_suppress_item_selected_signals = false
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		# Страховка от «залипшего» _updating после ошибки внутри _rebuild_tree:
		# клик пользователя означает, что перестройка давно завершилась, и
		# флаг должен быть сброшен (иначе все клики молча игнорируются).
		if _updating:
			print("⚠️ _updating was stuck — reset on click")
			_updating = false
		var clicked := get_item_at_position(get_local_mouse_position())
		if clicked != null:
			# Клик по стрелке сворачивания — отдаём Tree (он сам свернёт)
			var r: Rect2 = get_item_area_rect(clicked)
			r.position -= get_scroll()
			if event.position.x < r.position.x + 18.0:
				return
			# Ctrl/Shift+клик — добавление/снятие в мультивыбор.
			#
			# _multi_selecting поднимаем на время изменения выбора: select()
			# и deselect() испускают item_selected, и без флага обработчик
			# отправлял одиночный выбор, сбрасывая мультивыбор к одному
			# объекту. Флаг снимаем ДО отправки списка.
			if event.ctrl_pressed or event.shift_pressed:
				_multi_selecting = true
				_suppress_item_selected_signals = true
				if clicked.is_selected(0):
					clicked.deselect(0)
				else:
					clicked.select(0)
				_multi_selecting = false
				_clear_programmatic_suppression.call_deferred()
				_emit_multi_selection()
			else:
				# Обычный клик.
				# Элемент УЖЕ входит в мультивыбор — выбор не трогаем:
				# это может быть начало перетаскивания НЕСКОЛЬКИХ объектов
				# (сбросим к одному на отпускании, если не тащили).
				if clicked.is_selected(0) and _count_selected() > 1:
					_press_item = clicked
					_press_was_multi = true
				else:
					_multi_selecting = true
					_suppress_item_selected_signals = true
					deselect_all()
					clicked.select(0)
					_multi_selecting = false
					_clear_programmatic_suppression.call_deferred()
					_sync_and_emit(clicked)
			# Tree не должен трогать выбор своими правилами
			accept_event()
			if event.double_click:
				_on_item_activated()
			return
	# Отпускание ЛКМ после клика по элементу мультивыбора: если перетаскивания
	# не было (релиза дождались мы, а не дроп-механизм) — сводим выбор к одному.
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		if _press_was_multi:
			_press_was_multi = false
			var pit := _press_item
			_press_item = null
			if pit != null and is_instance_valid(pit):
				deselect_all()
				pit.select(0)
				_sync_and_emit(pit)
			accept_event()
			return
	# ПРОКРУТКА КОЛЕСОМ В ДЕРЕВЕ ВКЛЮЧЕНА.
	#
	# Раньше здесь стоял accept_event(), который ГЛУШИЛ колесо: дерево не
	# скроллилось вообще, и добраться до нижних строк было невозможно.
	# Причина, по которой скролл когда-то отключили (колесо мешало
	# перетаскиванию), не подтверждается: drag начинается по ЛКМ, а колесо
	# во время него не используется. CameraController теперь не трогает
	# камеру над панелями, поэтому событие спокойно доходит до Tree.
	if event is InputEventMouseButton:
		var w: int = event.button_index
		if w == MOUSE_BUTTON_WHEEL_UP or w == MOUSE_BUTTON_WHEEL_DOWN:
			# Отдаём событие стандартному скроллу Tree
			return
	# «Прокрутка удержанием ЛКМ»: движок скроллит Tree как тачскрин
	# (drag_touching), когда в системе доступен тачскрин. Движение с зажатой
	# ЛКМ не доходит до внутренней обработки — дерево не едет само.
	if event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
		accept_event()
		return
	# Контекстное меню по ПКМ на элементе
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		var item = get_item_at_position(get_local_mouse_position())
		if item == null:
			return
		_context_item = item
		_context_item_type = str(item.get_meta("type", ""))
		_context_parent_id = ""
		if _context_item_type == "block":
			_context_item_id = str(item.get_meta("block_id", ""))
			_context_parent_id = _context_item_id
		elif _context_item_type == "script":
			_context_item_id = str(item.get_meta("script_id", ""))
			_context_parent_id = str(item.get_meta("parent_block_id", ""))
		elif _context_item_type == "entity":
			_context_item_id = str(item.get_meta("entity_id", ""))
			_context_parent_id = _context_item_id
		else:
			_context_item_id = ""
		# Позиция в СКРИН-координатах: get_screen_position() учитывает положение
		# окна, заголовок и HiDPI/масштаб, поэтому меню открывается точно под
		# курсором, а не со смещением (DisplayServer.mouse_get_position() даёт
		# глобальные экранные координаты, которые popup трактует иначе).
		var popup_pos = get_screen_position() + get_local_mouse_position()
		# Ungroup активен только для Model/Group; Group — для остальных
		var ungroup_idx := context_menu.get_item_index(CTX_UNGROUP)
		if ungroup_idx >= 0:
			context_menu.set_item_disabled(ungroup_idx, _context_item_type != "entity")
		var group_idx := context_menu.get_item_index(CTX_GROUP)
		if group_idx >= 0:
			var group_entity_ok := true
			if _context_item_type == "entity":
				var etype := str(_context_item.get_meta("entity_type", ""))
				group_entity_ok = etype == "Model" or etype == "Group" or etype == "Folder"
			context_menu.set_item_disabled(group_idx, not group_entity_ok)
		var export_idx := context_menu.get_item_index(CTX_EXPORT_MODEL)
		if export_idx >= 0:
			context_menu.set_item_disabled(export_idx, _context_item_type != "entity")
		var save_idx := context_menu.get_item_index(CTX_COPY_PARAMS)
		if save_idx >= 0:
			context_menu.set_item_disabled(save_idx,
					_context_item_type != "block" and _context_item_type != "entity")
		var children_idx := context_menu.get_item_index(CTX_SELECT_CHILDREN)
		if children_idx >= 0:
			context_menu.set_item_disabled(children_idx, _selectable_children(item).is_empty())
		var parent_idx := context_menu.get_item_index(CTX_SELECT_PARENT)
		if parent_idx >= 0:
			context_menu.set_item_disabled(parent_idx, not _is_selectable_parent(item.get_parent()))
		context_menu.popup(Rect2i(Vector2i(popup_pos), Vector2i.ZERO))
		accept_event()
		return
	
	# F2 — ренейм-попап выделенного элемента
	if event is InputEventKey and event.pressed and event.keycode == KEY_F2:
		_start_inline_rename(get_selected())
		accept_event()

func _on_context_action(id: int):
	# Дерево могло перестроиться, пока контекстное меню было открыто:
	# freed TreeItem нельзя трогать (segfault) — сообщаем о краше.
	if _context_item != null and not is_instance_valid(_context_item):
		_context_item = null
		return
	# «Add Element» работает для любого элемента (блок/скрипт/корень/группа)
	if id >= CTX_ADD_CUBE and id <= CTX_ADD_TORUS:
		var idx = id - CTX_ADD_CUBE
		if idx >= 0 and idx < ADD_SHAPES.size():
			# ПКМ по Model/Group — блок создаётся ВНУТРИ неё (родитель)
			var parent_id := ""
			if _context_item_type == "entity":
				parent_id = _context_item_id
			block_add_requested.emit(ADD_SHAPES[idx], parent_id)
		return
	if id == CTX_ADD_SCRIPT:
		# Script становится ребёнком элемента под курсором ("" = мировой)
		script_new_requested.emit(_context_parent_id)
		return
	# Тип сущности: Model/Light + компоненты Sound/TextLabel/ClickDetector.
	if id == CTX_ADD_MODEL or id == CTX_ADD_LIGHT or id == CTX_ADD_SOUND \
			or id == CTX_ADD_TEXT or id == CTX_ADD_CLICK or id == CTX_ADD_TOUCH \
			or id == CTX_ADD_DECAL or id == CTX_ADD_PHYSICSMOVE or id == CTX_ADD_WELD \
			or id == CTX_ADD_VALUE:
		entity_add_requested.emit({
			CTX_ADD_MODEL: "Model",
			CTX_ADD_LIGHT: "Light",
			CTX_ADD_SOUND: "Sound",
			CTX_ADD_TEXT: "TextLabel",
			CTX_ADD_CLICK: "ClickDetector",
			CTX_ADD_TOUCH: "TouchDetector",
			CTX_ADD_DECAL: "Decal",
			CTX_ADD_PHYSICSMOVE: "PhysicsMove",
			CTX_ADD_WELD: "Weld",
			CTX_ADD_VALUE: "Value"
		}[id])
		return
	if id == CTX_GROUP:
		# Группировка выделения создаёт MODEL (раньше — Group). Модели и
		# папки тоже можно вкладывать в новую модель (Model into Model).
		var can_group: bool = _context_item_type != "entity"
		if _context_item_type == "entity":
			var etype := str(_context_item.get_meta("entity_type", ""))
			can_group = etype == "Model" or etype == "Group" or etype == "Folder"
		if can_group:
			group_selection_requested.emit()
		return
	if id == CTX_SELECT_CHILDREN:
		_select_children_of(_context_item)
		return
	if id == CTX_SELECT_PARENT:
		_select_parent_of(_context_item)
		return
	if _context_item_type == "block":
		_handle_block_action(id)
	elif _context_item_type == "script":
		_handle_script_action(id)
	elif _context_item_type == "entity":
		_handle_entity_action(id)
	else:
		if id == CTX_SCRIPT_NEW:
			# ПКМ по корню/группе — мировой скрипт
			script_new_requested.emit("")

# Может ли строка быть родителем для Select Parent: блок или Model/Group.
func _is_selectable_parent(item: TreeItem) -> bool:
	if item == null or not is_instance_valid(item):
		return false
	var t := str(item.get_meta("type", ""))
	if t == "block":
		return true
	if t == "entity":
		var etype := str(item.get_meta("entity_type", ""))
		return etype == "Model" or etype == "Group"
	return false


# Прямые дети объекта, которые имеет смысл выделять: блоки и вложенные
# Model/Group. Компоненты (Light/Sound/TextLabel/...) и скрипты пропускаем —
# они не двигаются как обычные объекты.
func _selectable_children(item: TreeItem) -> Array:
	var out: Array = []
	if item == null or not is_instance_valid(item):
		return out
	var ch := item.get_first_child()
	while ch != null:
		var t := str(ch.get_meta("type", ""))
		if t == "block":
			out.append(ch)
		elif t == "entity":
			var etype := str(ch.get_meta("entity_type", ""))
			if etype == "Model" or etype == "Group":
				out.append(ch)
		ch = ch.get_next()
	return out


# Select Children: выделяет всех прямых детей (блоки и вложенные модели).
func _select_children_of(item: TreeItem) -> void:
	var children := _selectable_children(item)
	if children.is_empty():
		return
	_multi_selecting = true
	deselect_all()
	for ch in children:
		ch.select(0)
	_multi_selecting = false
	if children.size() == 1:
		_sync_and_emit(children[0])
		return
	selected_id = ""
	selected_entity_id = ""
	selected_script_id = ""
	_emit_multi_selection()


# Select Parent: выделяет родительский блок/модель текущего элемента.
func _select_parent_of(item: TreeItem) -> void:
	if item == null or not is_instance_valid(item):
		return
	var parent_item := item.get_parent()
	if not _is_selectable_parent(parent_item):
		return
	_multi_selecting = true
	deselect_all()
	parent_item.select(0)
	_multi_selecting = false
	_sync_and_emit(parent_item)


func _handle_block_action(id: int):
	match id:
		CTX_COPY:
			block_copy_requested.emit(_context_item_id)
		CTX_PASTE:
			block_paste_requested.emit()
		CTX_CUT:
			block_cut_requested.emit(_context_item_id)
		CTX_CP:
			block_duplicate_requested.emit(_context_item_id, false)
		CTX_CP_ORIG:
			block_duplicate_requested.emit(_context_item_id, true)
		CTX_DUPLICATE:
			block_duplicate_requested.emit(_context_item_id, true)
		CTX_RENAME:
			# Инлайн-ренейм прямо в дереве (текстбокс вместо имени)
			_start_inline_rename(_context_item)
		CTX_REMOVE:
			block_remove_requested.emit(_context_item_id)
		CTX_COPY_PARAMS:
			object_save_json_requested.emit(_context_item_id)
		CTX_SCRIPT_NEW:
			# Новый скрипт-ребёнок блока (как в Roblox Studio)
			script_new_requested.emit(_context_item_id)

func _handle_script_action(id: int):
	match id:
		CTX_SCRIPT_NEW:
			script_new_requested.emit(_context_parent_id)
		CTX_COPY:
			script_copy_requested.emit(_context_item_id)
		CTX_PASTE:
			script_paste_requested.emit(_context_parent_id)
		CTX_CUT:
			script_cut_requested.emit(_context_item_id)
		CTX_CP:
			script_duplicate_requested.emit(_context_item_id)
		CTX_DUPLICATE:
			script_duplicate_requested.emit(_context_item_id)
		CTX_RENAME:
			# Инлайн-ренейм прямо в дереве
			_start_inline_rename(_context_item)
		CTX_REMOVE:
			# Общий пункт «Remove» для скрипта
			print("🗑️ Explorer: remove script id='", _context_item_id,
					"' type='", _context_item_type,
					"' parent='", _context_parent_id, "'")
			script_delete_requested.emit(_context_item_id)
		CTX_SCRIPT_RENAME:
			_start_inline_rename(_context_item)
		CTX_SCRIPT_DELETE:
			print("🗑️ Explorer: delete script id='", _context_item_id,
					"' parent='", _context_parent_id, "'")
			script_delete_requested.emit(_context_item_id)

func _handle_entity_action(id: int):
	match id:
		CTX_RENAME:
			# Инлайн-ренейм прямо в дереве
			_start_inline_rename(_context_item)
		CTX_REMOVE:
			entity_remove_requested.emit(_context_item_id)
		CTX_CP, CTX_CP_ORIG:
			# Копия модели: сама сущность + все её блоки/вложенные модели
			entity_duplicate_requested.emit(_context_item_id)
		CTX_DUPLICATE:
			entity_duplicate_requested.emit(_context_item_id)
		CTX_UNGROUP:
			# Разгруппировать: блоки/вложенные сущности — родителю, сама удаляется
			entity_ungroup_requested.emit(_context_item_id)
		CTX_SCRIPT_NEW:
			# Новый скрипт-ребёнок сущности (как у блока)
			script_new_requested.emit(_context_item_id)
		CTX_EXPORT_MODEL:
			entity_export_requested.emit(_context_item_id)
		CTX_COPY_PARAMS:
			object_save_json_requested.emit(_context_item_id)

func select_block(block_id: String):
	if _updating:
		return
	_suppress_selection_signals()
	selected_id = block_id
	selected_entity_id = ""
	selected_script_id = ""
	_skip_single_emit = true
	deselect_all()
	_select_item_by_id(get_root(), block_id, "block")
	_skip_single_emit = false

func select_entity(entity_id: String):
	if _updating:
		return
	_suppress_selection_signals()
	selected_entity_id = entity_id
	selected_id = ""
	selected_script_id = ""
	_skip_single_emit = true
	deselect_all()
	_select_item_by_id(get_root(), entity_id, "entity")
	_skip_single_emit = false


# Подсветить НЕСКОЛЬКО строк сразу (мультивыбор из 3D-вьюпорта).
#
# ids — id блоков; id сущности помечается префиксом "E:". Строки, которых
# нет в дереве, пропускаются. Выбор ставим БЕЗ отправки одиночного сигнала:
# иначе редактор сбросил бы мультивыбор к одному объекту.
func select_ids(ids: Array):
	if _updating:
		return
	_suppress_selection_signals()
	_multi_selecting = true
	deselect_all()
	# ОДИН обход дерева строит карту id -> строка. Раньше для каждого id
	# заново рекурсивно искали по всему дереву (O(M×N)) — при выделении
	# сотен объектов это давало заметный лаг.
	var block_items: Dictionary = {}
	var entity_items: Dictionary = {}
	var stack: Array = []
	var r := get_root()
	if r != null:
		stack.append(r)
	while not stack.is_empty():
		var it = stack.pop_back()
		var t := str(it.get_meta("type", ""))
		if t == "block":
			block_items[str(it.get_meta("block_id", ""))] = it
		elif t == "entity":
			entity_items[str(it.get_meta("entity_id", ""))] = it
		for c in it.get_children():
			stack.append(c)
	for raw in ids:
		var sid := str(raw)
		if sid.begins_with("E:"):
			var ei = entity_items.get(sid.substr(2))
			if ei != null:
				ei.select(0)
		else:
			var bi = block_items.get(sid)
			if bi != null:
				bi.select(0)
	# Флаг снимаем ОТЛОЖЕННО.
	#
	# Tree испускает item_selected не в момент select(), а позже — в конце
	# кадра. Если снять флаг сразу, отложенный сигнал придёт уже без защиты
	# и обработчик отправит одиночный выбор, сбросив мультивыбор к одному
	# объекту (в логе это выглядело как block_selected после multi).
	_clear_multi_flag.call_deferred()
	# Основное выделение — первый элемент списка
	if not ids.is_empty():
		var first := str(ids[0])
		if first.begins_with("E:"):
			selected_entity_id = first.substr(2)
			selected_id = ""
		else:
			selected_id = first
			selected_entity_id = ""
		selected_script_id = ""


# Снимает флаг мультивыбора в конце кадра — после отложенных сигналов Tree.
func _clear_multi_flag() -> void:
	_multi_selecting = false

func _select_item_by_id(item: TreeItem, target_id: String, kind: String) -> bool:
	if item == null:
		return false
	if item.get_meta("type", "") == kind and item.get_meta("entity_id" if kind == "entity" else "block_id", "") == target_id:
		item.select(0)
		return true
	for child in item.get_children():
		if _select_item_by_id(child, target_id, kind):
			return true
	return false

# ------------------------------------------------------- перетаскивание (DnD)

# Перетащить элементы на другой: ids элементов (блоки; "E:" + id = сущность)
func _get_drag_data(at_position: Vector2):
	var item = get_item_at_position(at_position)
	if item == null:
		return null
	var ids: Array = []
	var sel := _get_selected_items()
	if sel.size() > 1 and sel.has(item):
		for it in sel:
			var t := str(it.get_meta("type", ""))
			if t == "block":
				ids.append(str(it.get_meta("block_id", "")))
			elif t == "entity":
				ids.append("E:" + str(it.get_meta("entity_id", "")))
			elif t == "script":
				ids.append("S:" + str(it.get_meta("script_id", "")))
	else:
		var t := str(item.get_meta("type", ""))
		if t == "block":
			ids.append(str(item.get_meta("block_id", "")))
		elif t == "entity":
			ids.append("E:" + str(item.get_meta("entity_id", "")))
		elif t == "script":
			ids.append("S:" + str(item.get_meta("script_id", "")))
	if ids.is_empty():
		return null
	var preview := Label.new()
	preview.text = str(ids.size()) + " object(s)"
	preview.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	set_drag_preview(preview)
	return {"type": "explorer_reparent", "ids": ids}

# Все выделенные элементы дерева (у Tree нет get_selected_items; обход через
# get_next_selected(null) -> ... по кольцу выбора).
func _get_selected_items() -> Array:
	var out: Array = []
	var it := get_next_selected(null)
	while it != null:
		out.append(it)
		it = get_next_selected(it)
	return out


func _can_drop_data(at_position: Vector2, data) -> bool:
	return data is Dictionary and data.get("type", "") == "explorer_reparent"

func _drop_data(at_position: Vector2, data):
	if not (data is Dictionary) or data.get("type", "") != "explorer_reparent":
		return
	var ids: Array = data.get("ids", [])
	var target = get_item_at_position(at_position)
	var parent_id := ""
	if target != null:
		var t := str(target.get_meta("type", ""))
		if t == "entity":
			parent_id = str(target.get_meta("entity_id", ""))
		elif t == "block":
			# Блок может быть родителем: дроп на блок делает его родителем
			# (блок-в-блоке, как парт под партом в Roblox).
			parent_id = str(target.get_meta("block_id", ""))
		elif t == "script":
			# Дроп НА скрипт означает «в того же родителя, что и скрипт»:
			# скрипт — лист дерева, детей у него быть не может.
			parent_id = _script_parent_id(str(target.get_meta("script_id", "")))
	# Дроп на скрипт/корень = в мир ("").
	reparent_requested.emit(ids, parent_id)


# Родитель скрипта. Нужен, когда бросают объект НА строку скрипта: скрипт
# не может иметь детей, поэтому объект уходит туда же, где лежит скрипт.
func _script_parent_id(script_id: String) -> String:
	for s in scripts:
		if str(s.get("Id", "")) == script_id:
			return str(s.get("ParentId", ""))
	return ""


# Что удалять по Delete: выбранные в Explorer элементы. Скрипт/сущность/блок
# различаются по типу пункта дерева — благодаря этому Delete по скрипту
# удаляет сам скрипт, а не его родительский блок.
func selected_delete_targets() -> Array:
	var out: Array = []
	var it := get_next_selected(null)
	while it != null:
		var t := str(it.get_meta("type", ""))
		if t == "script":
			var sid := str(it.get_meta("script_id", ""))
			if sid != "":
				out.append({"type": "script", "id": sid})
		elif t == "entity":
			var eid := str(it.get_meta("entity_id", ""))
			if eid != "":
				out.append({"type": "entity", "id": eid})
		elif t == "block":
			var bid := str(it.get_meta("block_id", ""))
			if bid != "":
				out.append({"type": "block", "id": bid})
		it = get_next_selected(it)
	return out


func set_search_query(q: String) -> void:
	search_query = q.strip_edges().to_lower()
	_apply_search_filter()

func _apply_search_filter() -> void:
	var r := get_root()
	if r == null:
		return
	if search_query == "":
		_set_item_tree_visible(r, true)
		return
	_filter_tree_item(r, search_query)

func _set_item_tree_visible(it: TreeItem, vis: bool) -> void:
	if it == null:
		return
	it.visible = vis
	var ch := it.get_first_child()
	while ch != null:
		_set_item_tree_visible(ch, vis)
		ch = ch.get_next()

func _filter_tree_item(it: TreeItem, q: String) -> bool:
	if it == null:
		return false
	var self_match := it.get_text(0).to_lower().contains(q)
	var any_child_matched := false
	var ch := it.get_first_child()
	while ch != null:
		if _filter_tree_item(ch, q):
			any_child_matched = true
		ch = ch.get_next()
	# Корень World/Lighting показываем если внутри есть совпадения
	var it_type := str(it.get_meta("type", ""))
	if it_type == "root" or it_type == "lighting":
		it.visible = (q == "" or any_child_matched)
		if any_child_matched:
			it.collapsed = false
		return any_child_matched or (q == "")
	var vis := self_match or any_child_matched
	it.visible = vis
	if any_child_matched:
		it.collapsed = false
	return vis
