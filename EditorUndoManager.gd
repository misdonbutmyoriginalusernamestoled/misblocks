# EditorUndoManager.gd
# Управление историей отмены/повтора (Undo/Redo), аварийными бэкапами и CrashGuard.
class_name EditorUndoManager
extends RefCounted

const UndoHistory = preload("res://UndoHistory.gd")

var builder: Node = null
var _crash_guard: Node = null
# Последняя запись аварийного бэкапа мира (мс). Раньше бэкап писался
# СИНХРОННО на каждое действие: чем больше блоков, тем дольше висела
# программа при добавлении/изменении объекта. Теперь — не чаще раза в 20 с.
var _last_backup_msec: int = -1000000
const BACKUP_MIN_INTERVAL_MS := 20000

func _init(p_builder: Node = null) -> void:
	builder = p_builder

func _get_game_main():
	if builder != null and builder.has_method("_get_game_main"):
		return builder._get_game_main()
	return null

func _ensure_connector():
	if builder != null and builder.has_method("_ensure_connector"):
		return builder._ensure_connector()
	return null

func setup_crash_guard() -> void:
	var guard = null
	var used := ""

	if OS.has_feature("dotnet"):
		var cg_script = load("res://CrashGuard.cs")
		if cg_script != null and cg_script.can_instantiate():
			guard = cg_script.new()
			used = "C# (CrashGuard.cs)"

	if guard == null:
		var gd_script = load("res://CrashGuard.gd")
		if gd_script != null:
			guard = gd_script.new()
			used = "GDScript (CrashGuard.gd)"

	if guard == null:
		push_warning("Crash guard unavailable: neither CrashGuard.cs nor CrashGuard.gd loaded")
		return
	if builder != null:
		builder.add_child(guard)
	_crash_guard = guard
	print("🛡️ Crash guard active: ", used)

func push_undo(label: String = "") -> void:
	# ОДИН снимок мира на действие.
	#
	# Раньше здесь было ТРИ полных копии мира (dump_world_backup,
	# current_world_snapshot и undo_snapshot_now) плюс ещё одна в
	# finish_undo. При 200+ блоках это заметно подвешивало редактор, а на
	# больших проектах забивало память/своп.
	var snap: Dictionary = current_world_snapshot()
	if snap.is_empty():
		return
	# Бэкап на диск — не чаще раза в BACKUP_MIN_INTERVAL_MS.
	dump_world_backup(label, snap)
	UndoHistory.force_close(snap)
	# Глубина истории зависит от размера мира: 50 полных копий большого
	# проекта — это сотни мегабайт. Для крупных миров храним меньше шагов.
	var n := 0
	var arr = snap.get("blocks", [])
	if typeof(arr) == TYPE_ARRAY:
		n = (arr as Array).size()
	UndoHistory.set_max_depth(_depth_for_blocks(n))
	UndoHistory.begin(label, snap)
	print("↩️ Undo begin: ", label)

# Разумная глубина истории под размер мира: каждый шаг хранит ДВА полных
# снимка. Ограничиваем суммарный объём памяти, чтобы редактор не уходил
# в своп и не зависал на больших проектах.
func _depth_for_blocks(n: int) -> int:
	if n > 2000:
		return 6
	if n > 1000:
		return 10
	if n > 500:
		return 16
	if n > 200:
		return 25
	return 50

func dump_world_backup(label: String, snap: Dictionary = {}) -> void:
	if snap.is_empty():
		snap = current_world_snapshot()
	if snap.is_empty():
		return
	# ТРОТТЛИНГ: полноценный JSON всего мира на каждое действие — самая
	# дорогая синхронная операция при добавлении объектов. Пишем редко.
	var now := Time.get_ticks_msec()
	if now - _last_backup_msec < BACKUP_MIN_INTERVAL_MS:
		return
	_last_backup_msec = now
	var n := (snap.get("blocks", []) as Array).size() if typeof(snap.get("blocks", [])) == TYPE_ARRAY else 0
	if n == 0:
		return
	var path_cur := "user://undo_backup.json"
	var path_prev := "user://undo_backup_prev.json"
	if FileAccess.file_exists(path_cur):
		DirAccess.copy_absolute(
			ProjectSettings.globalize_path(path_cur),
			ProjectSettings.globalize_path(path_prev))
	var f := FileAccess.open(path_cur, FileAccess.WRITE)
	if f == null:
		return
	var data := {
		"meta": {"name": "undo_backup (" + label + ")"},
		"project_path": str(_get_game_main().get_project_path()) if _get_game_main() != null and _get_game_main().has_method("get_project_path") else "",
		"blocks": snap.get("blocks", []),
		"entities": snap.get("entities", []),
		"scripts": snap.get("scripts", [])
	}
	f.store_string(JSON.stringify(data, "  "))
	f.close()

func current_world_snapshot() -> Dictionary:
	var gm = _get_game_main()
	if gm == null or not gm.has_method("get_world_snapshot"):
		return {}
	return gm.get_world_snapshot()

func finish_undo() -> void:
	undo_snapshot_now("end", "")

func undo_snapshot_now(kind: String, label: String) -> bool:
	var gm = _get_game_main()
	if gm == null:
		print("⚠️ undo: GameMain not found (kind=", kind, ")")
		return false
	if not gm.has_method("get_world_snapshot"):
		print("⚠️ undo: GameMain has no get_world_snapshot")
		return false
	var snap: Dictionary = gm.get_world_snapshot()
	if kind == "begin":
		UndoHistory.begin(label, snap)
	else:
		UndoHistory.end(snap)
	return true

func undo_last() -> void:
	var gm = _get_game_main()
	if gm == null or not gm.has_method("restore_world_snapshot"):
		return
	# Если шаг ещё открыт (например, Ctrl+Z нажали сразу после драга, до
	# отпускания мыши), сначала фиксируем его текущим состоянием. Иначе
	# begin_restore()/end_restore() молча выбросили бы «до», и отменять
	# было бы нечего.
	if UndoHistory.has_pending():
		UndoHistory.force_close(current_world_snapshot())
	if not UndoHistory.can_undo():
		print("↩️ Nothing to undo")
		return
	UndoHistory.begin_restore()
	var snap := UndoHistory.undo()
	UndoHistory.end_restore()
	if snap.is_empty() or not snap.has("blocks"):
		print("⚠️ Undo: snapshot is empty or has no blocks — world untouched")
		return
	var n_snap := (snap.get("blocks", []) as Array).size()
	var n_live: int = 0
	var conn_now = _ensure_connector()
	if conn_now != null and conn_now.has_method("get_blocks"):
		var lb = conn_now.get_blocks()
		if typeof(lb) == TYPE_ARRAY:
			n_live = (lb as Array).size()
	if n_snap == 0 and n_live > 0:
		print("🛑 UNDO BLOCKED: snapshot has 0 blocks, but the scene has ", n_live, ". The world was NOT touched.")
		return
	print("↩️ Undo: restoring ", n_snap, " blocks (currently ", n_live, ")")
	gm.restore_world_snapshot(snap)
	resync_after_restore(_ensure_connector())
	print("↩️ Undo (", UndoHistory.debug_info(), ")")

func redo_last() -> void:
	var gm = _get_game_main()
	if gm == null or not gm.has_method("restore_world_snapshot"):
		return
	if UndoHistory.has_pending():
		UndoHistory.force_close(current_world_snapshot())
	if not UndoHistory.can_redo():
		print("↪️ Nothing to redo")
		return
	UndoHistory.begin_restore()
	var snap := UndoHistory.redo()
	UndoHistory.end_restore()
	if snap.is_empty() or not snap.has("blocks"):
		print("⚠️ Redo: snapshot is empty or has no blocks — world untouched")
		return
	gm.restore_world_snapshot(snap)
	resync_after_restore(_ensure_connector())
	print("↪️ Redo (", UndoHistory.debug_info(), ")")

func resync_after_restore(conn) -> void:
	var gm = _get_game_main()
	if conn == null or gm == null:
		return
	var _perf_t0 := Time.get_ticks_msec()
	if conn.has_method("set_blocks"):
		conn.set_blocks(gm.blocks)
	else:
		conn.blocks = gm.blocks
	if conn.has_method("clear_selection"):
		conn.clear_selection()
	if builder != null:
		# ОДНА перестройка дерева вместо трёх.
		#
		# update_entities / update_blocks / update_scripts пересобирают дерево
		# целиком каждый раз — после Ctrl+Z это три синхронные перестройки
		# подряд (~20-40 мс каждая на большом проекте). update_all_chunked
		# обновляет все три списка и строит дерево порциями по кадрам.
		if builder.has_method("_refresh_after_world_change"):
			builder._refresh_after_world_change("", true)
		print("[PERF] resync_after_restore: total_ms=", Time.get_ticks_msec() - _perf_t0)

func backup_project_file() -> void:
	if builder == null or builder.project_manager == null:
		return
	var pm = builder.project_manager
	var path := str(pm.get_project_path())
	if path == "" or not FileAccess.file_exists(path):
		return
	if project_blocks_for_guard() <= 0:
		return
	var bak := path + ".bak"
	var src := FileAccess.open(path, FileAccess.READ)
	if src == null:
		return
	var text := src.get_as_text()
	src.close()
	var tmp := bak + ".tmp"
	var dst := FileAccess.open(tmp, FileAccess.WRITE)
	if dst == null:
		return
	dst.store_string(text)
	dst.close()
	DirAccess.rename_absolute(tmp, bak)

func project_blocks_for_guard() -> int:
	if builder == null or builder.project_manager == null:
		return 0
	var pm = builder.project_manager
	if pm.has_method("get_project_data"):
		var pd = pm.get_project_data()
		if typeof(pd) == TYPE_DICTIONARY:
			var arr = (pd as Dictionary).get("blocks", [])
			if typeof(arr) == TYPE_ARRAY and (arr as Array).size() > 0:
				return (arr as Array).size()
	var path := str(pm.get_project_path())
	if path == "" or not FileAccess.file_exists(path):
		return 0
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return 0
	var txt := f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(txt)
	if typeof(parsed) != TYPE_DICTIONARY:
		return 0
	var barr = (parsed as Dictionary).get("blocks", [])
	if typeof(barr) != TYPE_ARRAY:
		return 0
	return (barr as Array).size()
