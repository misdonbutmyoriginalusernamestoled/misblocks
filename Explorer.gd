extends Tree
class_name BlockExplorer

var blocks = []
var selected_id = ""

signal block_selected(block_id: String)

func _ready():
	# Настройки дерева
	columns = 1
	column_titles_visible = false
	
	# Подключаем сигнал выбора
	item_selected.connect(_on_item_selected)

func update_blocks(new_blocks: Array):
	blocks = new_blocks
	_rebuild_tree()

func _rebuild_tree():
	clear()
	
	# Создаем корневой элемент "World"
	var root = create_item()
	root.set_text(0, "🌍 World")
	root.set_meta("type", "root")
	
	# Группируем блоки по типу
	var groups = {}
	for block in blocks:
		if not is_instance_valid(block):
			continue
		var block_type = "Block"
		if block.has_meta("type"):
			block_type = block.get_meta("type")
		if not groups.has(block_type):
			groups[block_type] = []
		groups[block_type].append(block)
	
	# Добавляем группы в дерево
	for group_name in groups:
		var group_item = create_item(root)
		group_item.set_text(0, "📦 " + group_name + " (" + str(groups[group_name].size()) + ")")
		group_item.set_meta("type", "group")
		group_item.set_meta("group_name", group_name)
		
		# Добавляем блоки в группу
		for block in groups[group_name]:
			if not is_instance_valid(block):
				continue
			var block_item = create_item(group_item)
			var block_id = ""
			if block.has_meta("id"):
				block_id = block.get_meta("id")
			var block_name = "Block"
			if block.has_meta("name"):
				block_name = block.get_meta("name")
			
			# Показываем ID и позицию
			var pos = block.position
			block_item.set_text(0, str(block_name) + " [" + str(pos.x) + ", " + str(pos.y) + ", " + str(pos.z) + "]")
			block_item.set_meta("type", "block")
			block_item.set_meta("block_id", block_id)
			block_item.set_meta("block_ref", block)
			
			# Если блок выделен - подсвечиваем
			if block_id == selected_id:
				block_item.select(0)

func _on_item_selected():
	var selected = get_selected()
	if selected == null:
		return
	
	var item_type = selected.get_meta("type", "")
	if item_type == "block":
		var block_id = selected.get_meta("block_id", "")
		if block_id != "":
			selected_id = block_id
			block_selected.emit(block_id)
			print("Selected block: ", block_id)

func select_block(block_id: String):
	selected_id = block_id
	_rebuild_tree()
