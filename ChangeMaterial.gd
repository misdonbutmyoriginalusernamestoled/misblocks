extends Node
class_name ChangeMaterial

# ==================== ChangeMaterial.gd ====================
# Смена материала блоков. Работает двумя способами:
#
#   1) ВЫДЕЛЕННОЕ — меняет материал у текущего выделения (блок или все
#      блоки модели).
#   2) ПО ID — меняет материал конкретного блока по его id.
#
# Материал меняется ТОЛЬКО у выбранных блоков: цвет, прозрачность, размер
# и позиция не трогаются.
#
# Доступные материалы (см. Materials.LIST):
#   Plastic, Smooth, Concrete, Bricks, Wood, Grass, Wool, Glass, Neon
#
# ПРИМЕР ИСПОЛЬЗОВАНИЯ (из другого скрипта или консоли):
#   var cm = ChangeMaterial.new()
#   add_child(cm)
#   cm.init(get_node("/root/World/Connector"))
#   cm.set_material_for_selection("Neon")
#   cm.set_material_by_id("12345_2", "Glass")
#   cm.set_material_for_all("Concrete")          # ОСТОРОЖНО: все блоки
#   cm.cycle_material_for_selection()            # следующий материал по кругу

const Materials = preload("res://Materials.gd")

# Ссылка на Connector (он знает выделение и блоки)
var connector: Node = null

func init(conn: Node) -> void:
	connector = conn


# ==================== ПУБЛИЧНОЕ API ====================

# Сменить материал у ВСЕГО выделения (блок или все блоки модели).
# Возвращает число изменённых блоков.
func set_material_for_selection(mat_name: String) -> int:
	if not _validate(mat_name):
		return 0
	var list := _selected_blocks()
	var n := 0
	for b in list:
		if _apply(b, mat_name):
			n += 1
	_after_change()
	print("🎨 Material '", mat_name, "' -> ", n, " block(s) in selection")
	return n


# Сменить материал у одного блока по id. Возвращает true при успехе.
func set_material_by_id(block_id: String, mat_name: String) -> bool:
	if not _validate(mat_name):
		return false
	var b := _block_by_id(block_id)
	if b == null:
		print("🎨 Block not found: ", block_id)
		return false
	var ok := _apply(b, mat_name)
	_after_change()
	print("🎨 Material '", mat_name, "' -> block ", block_id, " (", ok, ")")
	return ok


# Сменить материал у ВСЕХ блоков проекта. Возвращает число изменённых.
func set_material_for_all(mat_name: String) -> int:
	if not _validate(mat_name):
		return 0
	var n := 0
	for b in _all_blocks():
		if _apply(b, mat_name):
			n += 1
	_after_change()
	print("🎨 Material '", mat_name, "' -> ALL ", n, " block(s)")
	return n


# Переключить материал выделения на СЛЕДУЮЩИЙ из списка (по кругу).
# Удобно для быстрого перебора вариантов.
func cycle_material_for_selection() -> String:
	var list := _selected_blocks()
	if list.is_empty():
		print("🎨 Nothing selected")
		return ""
	var current := str(list[0].get_meta("material", "Plastic"))
	var idx := Materials.LIST.find(current)
	if idx < 0:
		idx = 0
	var next_name: String = Materials.LIST[(idx + 1) % Materials.LIST.size()]
	set_material_for_selection(next_name)
	return next_name


# Текущий материал выделения (первого блока).
func get_material_for_selection() -> String:
	var list := _selected_blocks()
	if list.is_empty():
		return ""
	return str(list[0].get_meta("material", "Plastic"))


# Список доступных материалов — для UI/подсказок.
func available_materials() -> Array:
	return Materials.LIST.duplicate()


# ==================== ВНУТРЕННЕЕ ====================

func _validate(mat_name: String) -> bool:
	if not Materials.is_valid(mat_name):
		print("🎨 Unknown material: '", mat_name,
			"'. Available: ", ", ".join(Materials.LIST))
		return false
	return true


# Применяет материал к блоку: мета + пересборка материала поверхности.
func _apply(block, mat_name: String) -> bool:
	if block == null or not is_instance_valid(block):
		return false
	if not (block is MeshInstance3D):
		return false
	var gm := _game_main()
	# Основной путь: GameMain.block_metadata — источник истины для панели
	# свойств и сохранения. Меняем material в словаре и пересобираем блок
	# его же функцией — так применяются текстуры, блеск и эмиссия Neon.
	if gm != null and gm.get("block_metadata") != null:
		var store: Dictionary = gm.block_metadata
		if store.has(block):
			var meta: Dictionary = store[block]
			meta["material"] = mat_name
			if gm.has_method("_apply_properties_to_block"):
				gm._apply_properties_to_block(block, meta)
				return true
	# Резервный путь: GameMain недоступен или блок ему неизвестен.
	block.set_meta("material", mat_name)
	_apply_direct(block, mat_name)
	return true


# Сборка материала: цвет/прозрачность блока + параметры выбранного материала.
func _apply_direct(block: MeshInstance3D, mat_name: String) -> void:
	var color := Color(str(block.get_meta("color", "#FFFFFF")))
	var alpha := 1.0 - float(block.get_meta("transparency", 0.0))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(color.r, color.g, color.b, alpha)
	if alpha < 1.0:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	else:
		# Непрозрачный блок: обычный материал с записью в буфер глубины,
		# иначе задние грани просвечивают сквозь передние.
		mat.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	# Wedge (PrismMesh) требует двустороннего рендера — у него перевёрнуты
	# нормали. Остальные фигуры замкнуты и рисуются обычным culling.
	var shape := str(block.get_meta("name", "Cube"))
	if shape == "Wedge":
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	else:
		mat.cull_mode = BaseMaterial3D.CULL_BACK
	var out: Material = Materials.apply(mat, mat_name, block.scale)
	block.set_surface_override_material(0, out)


func _selected_blocks() -> Array:
	var conn := _connector()
	if conn == null:
		return []
	var out: Array = []
	# Мультивыбор имеет приоритет
	if conn.has_method("get_multi_selection"):
		var ids: Array = conn.get_multi_selection()
		if not ids.is_empty():
			for bid in ids:
				var b := _block_by_id(str(bid))
				if b != null:
					out.append(b)
			return out
	var one = null
	if conn.has_method("get_selected_block"):
		one = conn.get_selected_block()
	if one != null and is_instance_valid(one):
		out.append(one)
	return out


func _all_blocks() -> Array:
	var gm := _game_main()
	if gm == null:
		return []
	if gm.has_method("get_blocks"):
		return gm.get_blocks()
	if "blocks" in gm:
		return gm.blocks
	return []


func _block_by_id(block_id: String):
	var gm := _game_main()
	if gm != null and gm.has_method("get_block_by_id"):
		return gm.get_block_by_id(block_id)
	for b in _all_blocks():
		if is_instance_valid(b) and b.has_meta("id") \
				and str(b.get_meta("id")) == block_id:
			return b
	return null


func _connector() -> Node:
	if connector != null and is_instance_valid(connector):
		return connector
	# Поиск по дереву сцены
	var root := get_tree().root if get_tree() != null else null
	if root == null:
		return null
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.get_script() != null and str(n.get_script().resource_path).ends_with("Connector.gd"):
			connector = n
			return n
		stack.append_array(n.get_children())
	return null


func _game_main() -> Node:
	# GameMain ищется через Connector (connector.game_main) или по дереву.
	var conn := _connector()
	if conn != null and conn.get("game_main") != null:
		return conn.game_main
	var root := get_tree().root if get_tree() != null else null
	if root == null:
		return null
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.get_script() != null and str(n.get_script().resource_path).ends_with("GameMain.gd"):
			return n
		stack.append_array(n.get_children())
	return null


# После смены материала: обновляем панель свойств, Explorer и запись в проект.
func _after_change() -> void:
	var conn := _connector()
	if conn == null:
		return
	if conn.has_method("_update_explorer"):
		conn._update_explorer()
	var gm := _game_main()
	if gm != null and gm.has_method("_sync_blocks_to_project"):
		gm._sync_blocks_to_project()
