extends Object
class_name EditorHotkeys

# ==================== EditorHotkeys.gd ====================
# Горячие клавиши редактора: Ctrl+C/V/X/D/G/U, F, F2, Delete, Esc.
# Вынесено из EditorUIBuilder, чтобы тот не разрастался.
#
# Связь с редактором — через ui (ссылка на EditorUI). Все тяжёлые операции
# живут в EditorModelOps, буфер — в GameMain/Connector, поэтому здесь только
# разбор клавиши и выбор нужного действия.

var ui: Control
# Клавиша, которая сейчас удерживается: повторные события той же клавиши
# игнорируются, пока она не отпущена. Заменяет кулдаун по времени, из-за
# которого первое нажатие иногда «съедалось».
var _held_key := 0

func init(ui_node: Control) -> void:
	ui = ui_node

# Сброс «зажатой» клавиши извне.
#
# Нужен, когда между нажатиями фокус уходил из редактора (нажатие в другое
# окно, потеря фокуса): Input.is_physical_key_pressed в такой ситуации может
# продолжать возвращать true, и пометка _held_key залипает — повторное
# нажатие той же клавиши (например, Delete) перестаёт работать.
func clear_held() -> void:
	_held_key = 0


# Разбор нажатия. Возвращает true, если клавиша обработана.
func handle_key(event: InputEventKey) -> bool:
	# echo — это АВТОПОВТОР удержания, его и нужно отсекать. Настоящее
	# повторное нажатие всегда приходит с echo = false.
	if not event.pressed or event.echo:
		return false

	# Esc отменяет выбор родителя / PrimaryPart
	if event.keycode == KEY_ESCAPE:
		if ui != null and ui.has_method("_cancel_picks"):
			ui._cancel_picks()
			return true
		return false

	var conn = _connector()
	if conn == null:
		return false

	var selected := str(conn.get_selected_id())
	var ctrl := event.ctrl_pressed

	# БЛОКИРОВКА КАМЕРА — ДО любых проверок и кулдауна.
	#
	# Ctrl+буква — хоткей редактора, а не WASD-движение камеры. Буква
	# остаётся физически зажатой, и без блокировки камера уезжает.
	if ctrl and event.keycode in [KEY_C, KEY_V, KEY_X, KEY_D, KEY_G, KEY_U,
			KEY_R, KEY_T, KEY_Z, KEY_Y]:
		_lock_camera()

	# ЗАЩИТА ОТ ПОВТОРА ПО _held_key УБРАНА.
	#
	# Раньше здесь стояло:
	#     if _held_key == event.keycode: return ctrl
	#     _held_key = event.keycode
	# Пометка снималась только когда приходила ДРУГАЯ клавиша и физическая
	# проверка Input.is_physical_key_pressed(old) давала false. При быстрых
	# нажатиях Delete подряд физическая клавиша ещё «нажата» для Input,
	# пометка залипала, и каждый второй и последующие Delete молча
	# игнорировались — «удаление работает через раз».
	#
	# Защита была не нужна: автоповтор удержания отсекается по event.echo
	# в самом начале функции. Настоящее повторное нажатие — это отдельное
	# событие с echo = false, и оно обязано срабатывать.
	_held_key = event.keycode

	match event.keycode:
		KEY_Z:
			# Ctrl+Z — отменить последнее изменение.
			if ctrl and not event.shift_pressed:
				_do_undo()
			elif ctrl and event.shift_pressed:
				# Ctrl+Shift+Z — тоже повтор (привычка из других редакторов)
				_do_redo()
		KEY_Y:
			# Ctrl+Y — повторить отменённое.
			if ctrl:
				_do_redo()
		KEY_C:
			# selected — лишь подсказка: если выделение пусто, действие
			# всё равно вызывается, и уже там решается, что копировать.
			_do_copy(selected)
		KEY_V:
			if ctrl:
				_do_paste()
		KEY_X:
			_do_cut(selected)
		KEY_D:
			if ctrl:
				_do_duplicate(selected)
		KEY_R:
			# Ctrl+R — поворот на 90° по оси Y (вокруг вертикали).
			# Можно жать сколько угодно раз: каждый раз добавляется 90°.
			if ctrl:
				_rotate_selection(0, 90.0, 0)
		KEY_T:
			# Ctrl+T — поворот на 90° по оси X (наклон вперёд-назад).
			# Тоже накопительный: каждое нажатие +90°.
			if ctrl:
				_rotate_selection(90.0, 0, 0)
		KEY_G:
			if ctrl and selected != "":
				if event.shift_pressed:
					_call("_on_group_to_folder")
				else:
					_call("_on_group_pressed")
		KEY_U:
			if ctrl and selected != "":
				_call("_on_ungroup_pressed")
		KEY_F:
			if not ctrl and not event.shift_pressed:
				_call("_focus_camera_on_selection")
		KEY_F2:
			if selected != "":
				_call("_show_rename_dialog", selected)
		KEY_DELETE:
			# УДАЛЕНИЕ — ТОЛЬКО НА DELETE.
			#
			# Backspace при работе с текстом (поля Properties, переименование)
			# стирает символы — вешать на него удаление объектов опасно.
			if selected != "":
				_do_remove(selected)
		KEY_BACKSPACE:
			# Backspace НЕ удаляет объекты: он останавливает событие, чтобы
			# клавиша не проваливалась в камеру, но ничего не трогает.
			pass
		_:
			return false
	return true

# --- внутренние ---

func _connector() -> Node:
	if ui == null:
		return null
	if ui.has_method("_ensure_connector"):
		var c = ui._ensure_connector()
		return c as Node
	return null

# Ссылка на модуль операций. Явный тип EditorModelOps обязателен: без него
# ops получается Variant, и все вызовы от него (selected_entity_id) тоже
# становятся Variant — тогда := не может вывести тип и компиляция падает.
func _ops() -> EditorModelOps:
	if ui == null:
		return null
	return ui.model_ops

# Вызов метода редактора по имени, если он есть.
func _call(method: String, arg = null) -> void:
	if ui == null or not ui.has_method(method):
		return
	if arg == null:
		ui.call(method)
	else:
		ui.call(method, arg)

func _lock_camera() -> void:
	if ui != null and ui.has_method("_lock_camera_wasd"):
		ui._lock_camera_wasd()

func _game_main() -> Node:
	if ui != null and ui.has_method("_get_game_main"):
		return ui._get_game_main() as Node
	var conn = _connector()
	if conn != null and conn.has_method("get_game_main"):
		return conn.get_game_main() as Node
	return null

func _selected_script_id() -> String:
	if ui == null:
		return ""
	var ex = ui.get("my_explorer")
	if ex != null and is_instance_valid(ex) and ex.has_method("get_selected_script_id"):
		return str(ex.get_selected_script_id())
	return ""

# Ctrl+C: блок внутри Model/Group копирует МОДЕЛЬ целиком, иначе выделение.
func _do_copy(selected: String) -> void:
	var ops := _ops()
	if ops == null:
		return
	# Скрипт, выделенный в Explorer: копируем скрипт.
	var sid := _selected_script_id()
	if sid != "":
		_call("_on_script_copy", sid)
		return
	# Явно выделенный блок в Explorer (строка блока) — копируем блок,
	# даже если включён режим Whole Model. Иначе Ctrl+C по блоку внутри
	# модели копировал всю модель.
	var bids: Array = ops.selected_block_ids()
	if not bids.is_empty():
		ops.copy_selection(str(bids[0]), bids)
		return
	var eid: String = ops.selected_entity_id()
	if eid != "":
		ops.copy_model(eid)
	else:
		ops.copy_selection(selected)

func _do_cut(selected: String) -> void:
	var ops := _ops()
	if ops == null:
		return
	var sid := _selected_script_id()
	if sid != "":
		_call("_on_script_cut", sid)
		return
	var bids: Array = ops.selected_block_ids()
	if not bids.is_empty():
		ops.cut_selection(str(bids[0]), bids)
		return
	var eid: String = ops.selected_entity_id()
	if eid != "":
		ops.cut_model(eid)
	else:
		ops.cut_selection(selected)

func _do_duplicate(selected: String) -> void:
	var ops := _ops()
	if ops == null:
		return
	var sid := _selected_script_id()
	if sid != "":
		_call("_on_script_duplicate", sid)
		return
	# Смешанный выбор (модели + обычные блоки): дублируем и то, и другое.
	# Проверяем ДО selected_entity_ids(), иначе модели забирали всё себе.
	if ops.has_method("selected_mixed_targets") and ops.has_method("duplicate_mixed"):
		var mixed: Dictionary = ops.selected_mixed_targets()
		var mixed_entities: Array = mixed.get("entities", [])
		var mixed_blocks: Array = mixed.get("blocks", [])
		if not mixed_entities.is_empty() and not mixed_blocks.is_empty():
			ops.duplicate_mixed(mixed_entities, mixed_blocks)
			return
	# Несколько выделенных моделей из вьюпорта: каждая копия — отдельная
	# модель верхнего уровня, а не новые блоки внутри старых.
	var entity_ids: Array = ops.selected_entity_ids()
	if not entity_ids.is_empty():
		ops.duplicate_models(entity_ids)
		return
	var bids: Array = ops.selected_block_ids()
	if not bids.is_empty():
		ops.duplicate_selection(str(bids[0]), bids)
		return
	var eid: String = ops.selected_entity_id()
	if eid != "":
		_call("_on_entity_duplicate", eid)
	else:
		ops.duplicate_selection(selected)


# Ctrl+Z — отмена. Вся логика истории живёт в редакторе (UndoHistory),
# здесь только вызов: снимок восстанавливается целиком, поэтому отдельные
# действия не требуют обратных операций.
func _do_undo() -> void:
	if ui != null and ui.has_method("undo_last"):
		ui.undo_last()


# Ctrl+Y (и Ctrl+Shift+Z) — повтор отменённого.
func _do_redo() -> void:
	if ui != null and ui.has_method("redo_last"):
		ui.redo_last()


# Поворот выделения на заданный угол в ГРАДУСАХ по осям X/Y/Z.
#
# Используется горячими клавишами:
#   Ctrl+R — на 90° по Z (как «повернуть блок» в редакторах);
#   Ctrl+T — на 90° по Y (доворот вокруг вертикали).
#
# Вызываем публичный метод редактора: он сам разбирается, блок это или
# модель, и применяет поворот через GameMain.rotate_entity, сохраняя
# масштаб и позицию.
func _rotate_selection(deg_x: float, deg_y: float, deg_z: float) -> void:
	var ops := _ops()
	if ops == null:
		return
	var ids: Array = ops.selection_ids("")
	if ids.is_empty() and ui != null and ui.has_method("_ensure_connector"):
		var conn = ui._ensure_connector()
		if conn != null and conn.has_method("get_selected_id"):
			var sid := str(conn.get_selected_id())
			if sid != "":
				ids = [sid]
	if ids.is_empty():
		return
	if ui != null and ui.has_method("_rotate_selection_by"):
		ui._rotate_selection_by(ids, deg_x, deg_y, deg_z)

# Ctrl+V: скрипт/модель/блок по приоритету буфера и текущему выбору.
func _do_paste() -> void:
	var ops := _ops()
	if ops == null:
		return
	var gm = _game_main()
	if gm != null and gm.has_method("has_script_clipboard") and gm.has_script_clipboard():
		var parent_id := ""
		var sid := _selected_script_id()
		if sid != "" and gm.has_method("get_script_by_id"):
			parent_id = str(gm.get_script_by_id(sid).get("ParentId", ""))
		_call("_on_script_paste", parent_id)
		return
	if ops.has_model_in_clipboard():
		ops.paste_model()
	elif ops.has_block_in_clipboard():
		_call("_on_block_paste")

func _do_remove(selected: String) -> void:
	# СНАЧАЛА — выбор в Explorer: он знает ТИП каждого выбранного элемента
	# (скрипт/сущность/блок). Без этого Delete по дочернему скрипту или
	# модели уходил в выделение 3D и не удалял то, что выбрано в дереве.
	if ui != null and ui.has_method("_delete_from_explorer"):
		if ui._delete_from_explorer():
			return
	var ops := _ops()
	if ops == null:
		return
	var eid: String = ops.selected_entity_id()
	if eid != "":
		ops.delete_model(eid)
	else:
		ops.remove_selection(selected)
