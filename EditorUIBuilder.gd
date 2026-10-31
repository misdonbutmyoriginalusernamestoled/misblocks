extends Control

const MarqueeRect = preload("res://MarqueeRect.gd")
const Atmosphere = preload("res://Atmosphere.gd")

const CameraController = preload("res://CameraController.gd")
const Actions = preload("res://Actions.gd")
const SceneExplorer = preload("res://SceneExplorer.gd")
const PropertiesPanel = preload("res://PropertiesPanel.gd")
const SnapCheck = preload("res://SnapCheck.gd")
const WorldBuilder = preload("res://WorldBuilder.gd")
const MisLuaScriptEditorUI = preload("res://mislua/ScriptEditor.gd")
const MisLuaConsoleUI = preload("res://mislua/MisLuaConsole.gd")
# Вынесенные модули редактора: хоткеи и операции над выделением/моделями.
# Файл EditorUIBuilder был на 2700+ строк — эти две зоны ответственности
# вынесены отдельно, чтобы он не разрастался дальше.
const EditorHotkeys = preload("res://EditorHotkeys.gd")
const EditorModelOps = preload("res://EditorModelOps.gd")
const EditorUndoManager = preload("res://EditorUndoManager.gd")
const EditorTabsAndWindows = preload("res://EditorTabsAndWindows.gd")
const EditorMenu = preload("res://EditorMenu.gd")
const EditorTransformBar = preload("res://EditorTransformBar.gd")
const EditorClipboardOps = preload("res://EditorClipboardOps.gd")
const EditorViewportInteraction = preload("res://EditorViewportInteraction.gd")
# Окно настроек (Edit -> Settings...): раздел General с единицами измерения
const SettingsWindowUI = preload("res://SettingsWindow.gd")
# Единицы измерения (см/м/мм/футы) для меток и поля Snap
const Units = preload("res://Units.gd")
# Глобальные настройки редактора (FPS-счётчик и прочее)
const Settings = preload("res://Settings.gd")
# История изменений мира для Ctrl+Z / Ctrl+Y
const UndoHistory = preload("res://UndoHistory.gd")
# Плавное появление попапов (меню File/Edit/Test, контекстные меню)
const PopupFade = preload("res://PopupFade.gd")
# Плавный цикл дня и ночи (двигает время суток, свет обновляет Connector)
const DayCycleScript = preload("res://DayCycle.gd")

# Формы, доступные через стрелочку рядом с "Add Cube" (порядок = id в меню).
# Capsule убрана из меню добавления; старые проекты с Capsule по-прежнему
# загружаются (см. _create_shape_mesh в GameMain).
const ADD_SHAPES = ["Cube", "Sphere", "Cylinder", "Wedge", "Torus", "SpawnBlock", "SeatBlock"]
# Размеры полей и подписей в блоке Snap: единые для обеих строк, чтобы
# колонки сетки были одинаковой ширины и строки выстраивались ровно.
const SNAP_FIELD_W := 56
const SNAP_FIELD_H := 22
const SNAP_UNIT_W := 22
# id пунктов меню «Add Element» (Other Tools): формы + Script/Model/Light
const AE_BASE = 100
const AE_SCRIPT = 200
const AE_MODEL = 201
# Тип Group убран: его роль выполняет Model. Константа удалена, чтобы
# мёртвый пункт меню нельзя было вернуть случайно.
const AE_LIGHT = 203
# Компоненты объекта: звук, объёмная подпись, детектор кликов
const AE_SOUND = 204
const AE_TEXT = 205
const AE_CLICK = 206
# id пунктов контекстного меню 3D-вьюпорта (ПКМ)
const VCTX_COPY = 1
const VCTX_PASTE = 2
const VCTX_CUT = 3
const VCTX_CP = 4
const VCTX_RENAME = 5
const VCTX_REMOVE = 6
const VCTX_CP_PARAMS = 7
const VCTX_GROUP = 8
const VCTX_ADD_BASE = 100
const VCTX_SCRIPT = 200
const VCTX_MODEL = 201
# VCTX_GROUP_NEW удалён вместе с компонентом Group (его роль у Model).
const VCTX_LIGHT = 203
const VCTX_SOUND = 204
const VCTX_TEXT = 205
const VCTX_CLICK = 206
# Файл списка последних проектов (File → Recent Projects)
const RECENT_CFG := "user://recent_projects.cfg"

var layout: Layout
var actions: Actions
var camera_controller: CameraController
var project_manager: ProjectManager
var my_explorer: SceneExplorer
var properties_panel: PropertiesPanel
# Вынесенные модули (см. preload выше)
var hotkeys: EditorHotkeys
var model_ops: EditorModelOps
var undo_manager: EditorUndoManager
var tabs_and_windows: EditorTabsAndWindows
var menu_manager: EditorMenu
var transform_bar: EditorTransformBar
var clipboard_ops: EditorClipboardOps
var viewport_interaction: EditorViewportInteraction
# Окно Settings (создаётся по первому открытию)
var settings_window: Window = null
# Счётчик кадров в углу вьюпорта (включается в Settings -> General)
var fps_label: Label = null
var script_editor
var rename_dialog: AcceptDialog
var rename_line: LineEdit
var _rename_target_id = ""
var script_rename_dialog: AcceptDialog
var script_rename_line: LineEdit
var _script_rename_target_id = ""
var _active_tab := "view"
# true, пока применяется мир, вернувшийся из плейтеста. По этому флагу
# _on_project_loaded не меняет имя проекта и заголовок окна: иначе после
# Play заголовок становился «MisBlocks - Play session», а путь проекта
# терялся — и мир приходилось сохранять заново.
var _is_play_restore_pending := false
# Модуль плавного цикла дня (создаётся вместе с Коннектором)
var day_cycle = null
# Вкладка Script считается «открытой», пока пользователь не закрыл её
# крестиком — переключение на View её не закрывает.
var _script_tab_open := false
var tab_view_btn: Button
var tab_script_btn: Button
var console: Window
var world_instance: Node = null
var connector_ref: Node = null
var viewport_ref: SubViewport = null
var viewport_container: SubViewportContainer = null
var camera_ref: Camera3D = null
# Состояние галочки Snap (включена по умолчанию)
var grid_snap_enabled = true
# Поле углового снапа для колец Rotate (в градусах)
var rot_snap_value: LineEdit = null
# Галочка снапа для ПОВОРОТА: своя, независимая от Snap перемещения.
# Выключена — угол выставляется свободно, без кратности шагу.
var rot_snap_enabled = true
# C# перехватчик unhandled-исключений (CrashGuard.cs)
var _crash_guard: Node = null

# ==================== ГЛОБАЛЬНЫЙ СТИЛЬ ПОДСКАЗОК (tooltips) ====================
#
# ЧТО БЫЛО НЕ ТАК. По умолчанию Godot рисует подсказки скруглёнными и
# полупрозрачными: на тёмной панели редактора текст в них читался плохо,
# особенно на светлом 3D-виде под ними.
#
# Теперь: ПРЯМЫЕ углы, ПОЛНОСТЬЮ НЕПРОЗРАЧНЫЙ тёмный фон, светлая рамка
# и полный белый текст. Стиль задаётся в ТЕМЕ ПРОЕКТА, поэтому действует
# на все подсказки разом — не нужно обходить каждый контрол.
func _apply_tooltip_theme() -> void:
	if menu_manager != null:
		menu_manager.apply_tooltip_theme()

func _translate_tooltips(root_node: Node) -> void:
	if menu_manager != null:
		menu_manager.translate_tooltips(root_node)

func _fade_active_tooltip() -> void:
	if menu_manager != null:
		menu_manager.fade_active_tooltip()


func _ready():
	# Вложенный экземпляр EditorUI (внутри World.tscn, живёт в SubViewport)
	# не должен строить интерфейс — пропускаем его по viewport, а не по
	# статике (иначе после возврата из игры редактор не пересоздаётся).
	if get_viewport() != get_tree().root:
		return
	
	ProjectSignals.project_loaded.connect(_on_project_loaded)
	ProjectSignals.project_saved.connect(_on_project_saved)
	_load_recent_projects()
	# ГЛОБАЛЬНЫЙ СТИЛЬ ПОДСКАЗОК — ставим ДО создания UI, чтобы тема
	# применилась ко всем контролам сразу (см. _apply_tooltip_theme).
	_apply_tooltip_theme()

	project_manager = ProjectManager.new()
	add_child(project_manager)
	
	layout = Layout.new()
	layout.anchor_right = 1.0
	layout.anchor_bottom = 1.0
	add_child(layout)
	
	_create_menus()
	_create_actions()
	_create_tabs()
	_create_3d_viewport()
	_create_explorer()
	_create_console()
	_setup_crash_guard()
	undo_manager = EditorUndoManager.new(self)
	tabs_and_windows = EditorTabsAndWindows.new(self)
	menu_manager = EditorMenu.new(self)
	transform_bar = EditorTransformBar.new(self)
	clipboard_ops = EditorClipboardOps.new(self)
	viewport_interaction = EditorViewportInteraction.new(self)
	# Вынесенные модули: хоткеи и операции над выделением/моделями.
	# Инициализируем ПОСЛЕ создания UI, чтобы им были доступны панели.
	model_ops = EditorModelOps.new()
	model_ops.init(self)
	hotkeys = EditorHotkeys.new()
	hotkeys.init(self)
	# СБРОС «ЗАЖАТОЙ» КЛАВИШИ ПРИ ПОТЕРЕ ФОКУСА.
	#
	# После удаления блока (Delete) окно могло потерять фокус — например, при
	# клике в системное меню. Тогда Input.is_physical_key_pressed(KEY_DELETE)
	# продолжал возвращать true, пометка в EditorHotkeys залипала, и
	# следующий Delete игнорировался: «удалил один блок — дальше не работает».
	focus_exited.connect(_on_editor_focus_exited)
	# Рамка выделения (marquee) поверх всего UI — рисует прямоугольник драга
	_marquee_control = MarqueeRect.new()
	_marquee_control.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_marquee_control)
	# Регистрируем .mbproj в Windows (двойной клик открывает проект) —
	# делаем это отложенно, чтобы не задерживать старт редактора.
	call_deferred("_register_mbproj_assoc")
	# Подсказки — на английский (UI уже построен). Отложенно: к этому
	# моменту все панели (Explorer, Properties, скрипты) уже созданы.
	_translate_tooltips.call_deferred(self)
	# FPS-счётчик: восстанавливаем выбор из настроек прошлого запуска
	_set_fps_counter_visible(Settings.get_fps_counter())
	# ВОЗВРАТ ИЗ ПЛЕЙТЕСТА: восстанавливаем мир, который GameRoot передал
	# при выходе. Без этого редактор грузил проект с диска заново, и все
	# несохранённые изменения (блоки, модели, компоненты) ПРОПАДАЛИ —
	# после Play мир выглядел так, будто игру не запускали.
	_restore_pending_world.call_deferred()


# Восстанавливает мир, переданный из игрового режима.
#
# Вызывается ОТЛОЖЕННО: к этому моменту UI и Connector уже готовы
# (см. _create_explorer и _load_world): до этого мир из плейтеста
# мог не восстановиться.
func _restore_pending_world() -> void:
	# Ничего не передано — обычный запуск редактора, грузим с диска
	if WorldBuilder.pending_world_blocks.is_empty() \
			and WorldBuilder.pending_world_entities.is_empty():
		return
	var blocks: Array = WorldBuilder.pending_world_blocks
	var scripts: Array = WorldBuilder.pending_world_scripts
	var entities: Array = WorldBuilder.pending_world_entities
	# Очищаем буфер ДО применения: иначе повторный вызов задвоит мир
	WorldBuilder.pending_world_blocks = []
	WorldBuilder.pending_world_scripts = []
	WorldBuilder.pending_world_entities = []
	print("🎮 Restoring editor world from play session: ", blocks.size(),
			" blocks, ", scripts.size(), " scripts, ",
			entities.size(), " entities")
	# ГЛАВНОЕ: чистим мир редактора, иначе его блоки задвоятся с
	# восстановленными из плейтеста.
	var conn = _ensure_connector()
	if conn != null and conn.has_method("get_game_main"):
		var gm = conn.get_game_main()
		if gm != null and gm.has_method("_clear_blocks"):
			gm._clear_blocks()
	# Применяем как обычный загруженный проект.
	#
	# _is_play_restore_pending=true сообщает _on_project_loaded, что это
	# ВОЗВРАТ ИЗ ИГРЫ, а не открытие файла: имя проекта и путь менять
	# нельзя, иначе заголовок окна превращался в «Play session», а проект
	# терял связь с файлом на диске.
	_is_play_restore_pending = true
	ProjectSignals.project_loaded.emit({
		"meta": {"name": "Play session"},
		"blocks": blocks,
		"scripts": scripts,
		"entities": entities,
		"sky": {}
	})
	# Панели должны показать новые данные.
	#
	# ВАЖНО: скрипты тоже! Раньше здесь обновлялись только сущности и блоки,
	# и после выхода из Play ветка Scripts в Explorer оставалась пустой —
	# скрипты «пропадали», пока что-нибудь не перестроит дерево.
	if my_explorer != null:
		call_deferred("_refresh_scripts_in_explorer")
		call_deferred("_refresh_entities_in_explorer")
		call_deferred("_update_explorer_blocks")


# Кадровый цикл редактора. Нужен для счётчика кадров: он обновляется
# каждый кадр, поэтому цифры «живые», а не застывшие на старте.
func _process(_delta):
	_update_fps_counter()
	# Плавное появление подсказок (Godot не даёт сигнала о их показе)
	_fade_active_tooltip()

# Ассоциация .mbproj в Windows: чтобы двойной клик по файлу проекта
# сразу открывал его в MisBlocks, а не спрашивал «каким приложением».
func _register_mbproj_assoc():
	if project_manager and project_manager.has_method("register_file_association"):
		project_manager.register_file_association()

# Гард крашей. Пробуем C#-версию (CrashGuard.cs), но она работает ТОЛЬКО на
# сборке Godot с .NET. На обычной сборке load() вернёт null — тогда берём
# GDScript-дублёр CrashGuard.gd. Раньше при неудаче функция молча выходила
# (return без сообщений), поэтому падения были невидимыми.
func _setup_crash_guard() -> void:
	if undo_manager == null:
		undo_manager = EditorUndoManager.new(self)
	undo_manager.setup_crash_guard()
	_crash_guard = undo_manager._crash_guard

func _load_icon(file_name: String) -> Texture2D:
	if menu_manager != null:
		return menu_manager.load_icon(file_name)
	return null

func _add_menu_item(popup: PopupMenu, icon_name: String, label: String, id: int, accel: int = 0) -> void:
	if menu_manager != null:
		menu_manager.add_menu_item(popup, icon_name, label, id, accel)

func _create_tool_button(text: String, icon_name: String, toggle: bool = false) -> Button:
	if menu_manager != null:
		return menu_manager.create_tool_button(text, icon_name, toggle)
	return Button.new()

func _fade_popup_later(popup: PopupMenu) -> void:
	if menu_manager != null:
		menu_manager.fade_popup_later(popup)

func _make_menu_button(label: String) -> MenuButton:
	if menu_manager != null:
		return menu_manager.make_menu_button(label)
	return MenuButton.new()

func _create_menus() -> void:
	if menu_manager == null:
		menu_manager = EditorMenu.new(self)
	menu_manager.create_menus()

func _style_popup_menu(popup: PopupMenu) -> void:
	if menu_manager != null:
		menu_manager.style_popup_menu(popup)
	# Анимация появления подключается в местах показа (popup()), а не здесь:
	# сигнал about_to_popup срабатывает ДО того, как окно станет видимым, и
	# прозрачность, выставленная в нём, перезаписывается при показе.
	# См. PopupFade.fade_in() — он вызывается сразу после popup().

# Вкладки нижней части: постоянная View (мир) + Script (редактор кода).
# Кнопка Script появляется в табаре, только когда открыт редактор скрипта,
# и исчезает при закрытии крестиком в шапке редактора.
func _create_tabs() -> void:
	if tabs_and_windows != null:
		tabs_and_windows.create_tabs()

func _make_tab_button(text: String) -> Button:
	if tabs_and_windows != null:
		return tabs_and_windows.make_tab_button(text)
	return Button.new()

func _show_tab(tab_name: String) -> void:
	if tabs_and_windows != null:
		tabs_and_windows.show_tab(tab_name)

func _open_script_tab() -> void:
	if tabs_and_windows != null:
		tabs_and_windows.open_script_tab()

func _close_script_tab() -> void:
	if tabs_and_windows != null:
		tabs_and_windows.close_script_tab()

func _create_actions():
	actions = Actions.new()
	actions.init(self, null, project_manager, self)
	
	var file_btn = get_meta("file_btn")
	var edit_btn = get_meta("edit_btn")
	var test_btn = get_meta("test_btn")
	
	if file_btn:
		file_btn.get_popup().id_pressed.connect(actions.on_file_menu_pressed)
	if edit_btn:
		edit_btn.get_popup().id_pressed.connect(actions.on_edit_menu_pressed)
	if test_btn:
		test_btn.get_popup().id_pressed.connect(actions.on_test_menu_pressed)

func play_game():
	# Сохраняем текущий мир для игрового режима и переключаем сцену.
	# Ргровой режим (Game.tscn) построит мир из этих данных.
	var conn = _ensure_connector()
	var blocks_data: Array = []
	var scripts_data: Array = []
	var entities_data: Array = []
	var project_path := ""
	var gm: Object = null
	if conn and conn.has_method("get_game_main"):
		gm = conn.get_game_main()
		if gm and gm.has_method("get_all_blocks_data"):
			blocks_data = gm.get_all_blocks_data()
		if gm and gm.has_method("get_scripts"):
			scripts_data = gm.get_scripts()
		if gm and gm.has_method("get_entities"):
			entities_data = gm.get_entities()
	WorldBuilder.pending_world_blocks = blocks_data
	WorldBuilder.pending_world_scripts = scripts_data
	WorldBuilder.pending_world_entities = entities_data
	# Путь проекта нужен игре для поиска звуков рядом с .mbproj
	if gm and gm.has_method("get_project_path"):
		project_path = str(gm.get_project_path())
	WorldBuilder.pending_project_path = project_path
	print("🎮 Play: carrying ", blocks_data.size(), " blocks, ",
			scripts_data.size(), " scripts, ", entities_data.size(),
			" entities to game scene")
	# Штатный переход в плейтест: гард не должен счесть его аварией
	CrashGuardGDScript.begin_scene_switch()
	# ОСТАНОВКА РЕНДЕРА РЕДАКТОРА ПЕРЕД СМЕНОЙ СЦЕНЫ.
	#
	# SubViewport редактора продолжает рисовать 3D-мир до самого удаления
	# узла. При смене сцены он на один-два кадра остаётся активным, и на
	# экране видно «замороженную» картинку редактора, поверх которой ещё
	# не появился игровой мир.
	#
	# Отключаем обновление и прячем панель вьюпорта СРАЗУ: следующая сцена
	# получает чистый экран и рисуется без наложения.
	if viewport_ref != null and is_instance_valid(viewport_ref):
		viewport_ref.render_target_update_mode = SubViewport.UPDATE_DISABLED
	if viewport_container != null and is_instance_valid(viewport_container):
		viewport_container.visible = false
	# Панели UI тоже прячем: иначе поверх игры на кадр мелькает редактор
	if layout != null and is_instance_valid(layout):
		layout.visible = false
	get_tree().change_scene_to_file("res://Game.tscn")

func save_project_from_menu():
	# Сохранение ВСЕГДА кладёт актуальные блоки из живой сцены в
	# ProjectManager и затем пишет файл. Не зависит от того, нашёл ли
	# GameMain свой ProjectManager (иначе падение в fallback писало
	# пустой JSON с дефолтным небом).
	var blocks_data: Array = []
	var scripts_data: Array = []
	var conn = _ensure_connector()
	if conn and conn.has_method("get_game_main"):
		var gm = conn.get_game_main()
		if gm and gm.has_method("get_all_blocks_data"):
			blocks_data = gm.get_all_blocks_data()
		if gm and gm.has_method("get_scripts"):
			scripts_data = gm.get_scripts()
	# Страховка: если GameMain.blocks пуст, собираем блоки прямо из дерева
	# сцены (дети Connector с мета-тегом id).
	if blocks_data.is_empty() and conn and conn.has_method("collect_blocks_from_scene"):
		blocks_data = conn.collect_blocks_from_scene()
		print("💾 fallback: collected ", blocks_data.size(), " blocks from scene tree")
	
	print("💾 save_project_from_menu: ", blocks_data.size(), " blocks to save")

	# ====================================================================
	# ЗАЩИТА ОТ УНИЧТОЖЕНИЯ МИРА ПУСТЫМ СОХРАНЕНИЕМ — ЗДЕСЬ ТОЖЕ.
	#
	# Такая защита была только в GameMain.save_project, а меню идёт СВОИМ
	# путём (project_manager.update_blocks + save_project). Если мир в
	# сцене оказывался пуст (сбой загрузки, возврат из игры, гонка при
	# старте), файл затирался пустым списком — в JSON оставался только
	# «CLEAR», и мир терялся навсегда.
	#
	# Правило: пустой список НЕ пишем, если в данных проекта или в файле
	# уже есть блоки. Осмысленно очистить мир можно только через
	# File -> New Project, где файл ещё не существует.
	# ====================================================================
	if blocks_data.is_empty() and project_manager:
		var existing := _project_blocks_for_guard()
		if existing > 0:
			print("🛑 SAVE BLOCKED (menu): blocks in scene = 0, but project ",
					"has ", existing, " block(s). Файл НЕ перезаписан. Верх мира ",
					"не уничтожен. Если пустой мир действительно нужен — ",
					"File -> New Project.")
			return

	if project_manager:
		# БЭКАП ПЕРЕД ЗАПИСЬЮ.
		#
		# Копия текущего файла кладётся рядом с расширением .bak. Это
		# последняя страховка от любой ошибки сохранения: даже если мир
		# будет затёрт пустым или неполным списком, рядом лежит копия
		# предыдущей версии, которую можно вернуть переименованием.
		_backup_project_file()
		project_manager.update_blocks(blocks_data)
		# Скрипты MisLua тоже кладём в данные проекта, иначе после Ctrl+S
		# секция scripts в JSON остаётся старой/пустой.
		project_manager.update_scripts(scripts_data)
		# Сущности Model/Group тоже в данные проекта (Ctrl+S)
		if conn and conn.has_method("get_game_main"):
			var egm = conn.get_game_main()
			if egm and egm.has_method("get_entities"):
				project_manager.update_entities(egm.get_entities())
		# Небо тоже берём из живой сцены, чтобы в JSON попадали видимые цвета
		if conn and conn.has_method("collect_sky_data"):
			var sky_data = conn.collect_sky_data()
			if not sky_data.is_empty():
				project_manager.update_sky(sky_data)
		if project_manager.get_project_path() != "":
			project_manager.save_project()
			# ЗАГОЛОВОК ОКНА ПОСЛЕ СОХРАНЕНИЯ.
			#
			# При «Save As» проекта меняется путь и имя, но заголовок
			# оставался прежним («новый мир сохранён, а заголовок старый»).
			# Обновляем его из фактических данных проекта.
			_update_window_title_from_project()
		elif actions:
			actions._on_save_project_as()


# БЭКАП ФАЙЛА ПРОЕКТА перед записью.
#
# Копирует текущий .mbproj в тот же файл с расширением .bak. Это
# последняя линия защиты: если сохранение всё же затрёт мир (любой
# неизвестный пока путь), рядом остаётся предыдущая рабочая версия.
#
# Бэкап делается ТОЛЬКО если файл существует и в нём реально есть блоки —
# иначе пустой/битый файл затирал бы хороший бэкап.
func _backup_project_file() -> void:
	if undo_manager != null:
		undo_manager.backup_project_file()

func _project_blocks_for_guard() -> int:
	if undo_manager != null:
		return undo_manager.project_blocks_for_guard()
	return 0


# Обновляет заголовок окна по имени текущего проекта.
func _update_window_title_from_project() -> void:
	var name := ""
	if project_manager != null:
		var data = project_manager.current_project_data
		if typeof(data) == TYPE_DICTIONARY:
			name = str(data.get("meta", {}).get("name", ""))
		if name == "":
			# Имени нет — берём имя файла без расширения
			var path := project_manager.get_project_path()
			if path != "":
				name = path.get_file().get_basename()
	if name == "":
		name = "Untitled"
	DisplayServer.window_set_title("MisBlocks - " + name)
	print("🏷️ Window title: MisBlocks - ", name)

func _on_add_cube_pressed():
	_add_block("Cube")

func _on_add_shape_selected(id: int):
	if id >= 0 and id < ADD_SHAPES.size():
		_add_block(ADD_SHAPES[id])

# Добавление блока из контекстного меню Explorer («Add Element»)
# parent_id: сущность-родитель ("" = мир)
func _on_block_add_from_explorer(shape_name: String, parent_id: String = ""):
	_add_block(shape_name, parent_id)

func _add_block(shape_name: String, parent_id: String = ""):
	print("🧊 Add block pressed: ", shape_name, " parent=", parent_id)
	if connector_ref == null or not connector_ref.has_method("add_block"):
		connector_ref = _find_connector()
	if connector_ref and connector_ref.has_method("add_block"):
		# ШАГ ИСТОРИИ вокруг добавления: снимок «до» -> добавление -> «после»
		_push_undo("add " + shape_name)
		connector_ref.add_block(shape_name, parent_id)
		_finish_undo()
		# ФОКУС на новом блоке в Explorer
		if my_explorer and my_explorer.has_method("focus_object"):
			if connector_ref.has_method("get_selected_id"):
				my_explorer.focus_object(str(connector_ref.get_selected_id()))
	else:
		print("❌ Connector not found for add_block!")

func _on_move_toggle() -> void:
	if transform_bar != null:
		transform_bar.on_move_toggle()

func _on_resize_toggle() -> void:
	if transform_bar != null:
		transform_bar.on_resize_toggle()

func _on_rotate_toggle() -> void:
	if transform_bar != null:
		transform_bar.on_rotate_toggle()

func _on_select_toggle() -> void:
	if transform_bar != null:
		transform_bar.on_select_toggle()

func _on_grid_snap_toggled(value: bool) -> void:
	if transform_bar != null:
		transform_bar.on_grid_snap_toggled(value)

func _on_snap_value_gui_input(event: InputEvent) -> void:
	if transform_bar != null:
		transform_bar.on_snap_value_gui_input(event)

func _on_grid_snap_value_changed(new_text: String) -> void:
	if transform_bar != null:
		transform_bar.on_grid_snap_value_changed(new_text)

func _on_snap_field_submitted(_text: String, field) -> void:
	if transform_bar != null:
		transform_bar.on_snap_field_submitted(_text, field)


# ==================== UNDO / REDO (Ctrl+Z / Ctrl+Y) ====================
#
# Механика: ПЕРЕД изменением мира сохраняем снимок в историю. Отмена
# восстанавливает предыдущий снимок целиком. Это покрывает ВСЕ операции
# одинаково — перемещение, ресайз, поворот, дублирование, удаление,
# группировку, добавление блоков и т.д., без написания «обратных
# операций» для каждой.

# Записывает шаг истории как ПАРУ «до/после».
#
# Для мгновенных операций (добавить/удалить/дублировать/повернуть) удобно
# так: состояние фиксируется ДО изменения, затем выполняем действие, затем
# закрываем шаг. Для длинных перетаскиваний инструменты сами зовут
# Connector._push_undo (начало) и Connector._commit_undo (конец).
func _push_undo(label: String = "") -> void:
	if undo_manager != null:
		undo_manager.push_undo(label)

func _dump_world_backup(label: String) -> void:
	if undo_manager != null:
		undo_manager.dump_world_backup(label)

func _current_world_snapshot() -> Dictionary:
	if undo_manager != null:
		return undo_manager.current_world_snapshot()
	return {}

func _finish_undo() -> void:
	if undo_manager != null:
		undo_manager.finish_undo()

func _undo_snapshot_now(kind: String, label: String) -> bool:
	if undo_manager != null:
		return undo_manager.undo_snapshot_now(kind, label)
	return false

func undo_last() -> void:
	if undo_manager != null:
		undo_manager.undo_last()

func redo_last() -> void:
	if undo_manager != null:
		undo_manager.redo_last()

func _resync_after_restore(conn) -> void:
	if undo_manager != null:
		undo_manager.resync_after_restore(conn)

func _get_snap_text() -> String:
	if transform_bar != null:
		return transform_bar.get_snap_text()
	return "50"

func _parse_snap_value(text: String) -> float:
	if transform_bar != null:
		return transform_bar.parse_snap_value(text)
	return 50.0

func _refresh_snap_field_for_units() -> void:
	if transform_bar != null:
		transform_bar.refresh_snap_field_for_units()

func _apply_grid_snap_to_connector() -> void:
	if transform_bar != null:
		transform_bar.apply_grid_snap_to_connector()

func _on_rot_snap_toggled(enabled: bool) -> void:
	if transform_bar != null:
		transform_bar.on_rot_snap_toggled(enabled)

func _get_rot_snap_deg() -> float:
	if transform_bar != null:
		return transform_bar.get_rot_snap_deg()
	return 15.0
	var f := rot_snap_value.text.replace(",", ".").to_float()
	if f <= 0.0 or is_nan(f) or is_inf(f):
		return 15.0
	return f

func _create_explorer():
	var explorer_panel = layout.get_meta("explorer_panel", null)
	
	if explorer_panel == null:
		print("Explorer panel not found!")
		return
	
	# Удаляем старое дерево и строку поиска, НЕ трогая заголовок "Explorer"
	for child in explorer_panel.get_children():
		if child is Tree or child.name == "ExplorerSearchEdit":
			child.queue_free()
	
	await get_tree().process_frame
	
	var explorer_search := LineEdit.new()
	explorer_search.name = "ExplorerSearchEdit"
	explorer_search.placeholder_text = "Search explorer..."
	explorer_search.clear_button_enabled = true
	explorer_search.set_meta("is_rename_field", true)
	explorer_search.anchor_left = 0.0
	explorer_search.anchor_top = 0.0
	explorer_search.anchor_right = 1.0
	explorer_search.offset_top = 28
	explorer_search.offset_left = 5
	explorer_search.offset_right = -5
	explorer_search.offset_bottom = 52
	explorer_search.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	explorer_search.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	explorer_search.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	explorer_panel.add_child(explorer_search)

	my_explorer = SceneExplorer.new()
	my_explorer.anchor_left = 0.0
	my_explorer.anchor_top = 0.0
	my_explorer.anchor_right = 1.0
	my_explorer.anchor_bottom = 1.0
	my_explorer.offset_top = 56
	my_explorer.offset_left = 5
	my_explorer.offset_right = -5
	my_explorer.offset_bottom = -5
	explorer_search.text_changed.connect(my_explorer.set_search_query)
	
	my_explorer.block_selected.connect(_on_block_selected)
	my_explorer.block_copy_requested.connect(_on_block_copy)
	my_explorer.block_cut_requested.connect(_on_block_cut)
	my_explorer.block_paste_requested.connect(_on_block_paste)
	my_explorer.block_duplicate_requested.connect(_on_block_duplicate)
	my_explorer.block_rename_requested.connect(_show_rename_dialog)
	my_explorer.block_remove_requested.connect(_on_block_remove)
	my_explorer.block_copy_params_requested.connect(_on_block_copy)
	my_explorer.block_add_requested.connect(_on_block_add_from_explorer)
	
	explorer_panel.add_child(my_explorer)
	
	print("SceneExplorer created with block_selected signal")
	
	if connector_ref and connector_ref.has_method("set_explorer"):
		connector_ref.set_explorer(my_explorer)
		print("✅ Explorer passed to Connector")
		var blocks = connector_ref.get_blocks()
		if blocks and not blocks.is_empty():
			my_explorer.update_blocks(blocks)
			print("✅ Explorer updated with existing blocks")
	
	# Панель свойств выбранного блока (ниже Explorer)
	properties_panel = PropertiesPanel.new()
	properties_panel.init(self)
	properties_panel.anchor_right = 1.0
	properties_panel.anchor_bottom = 1.0
	layout.props_container.add_child(properties_panel)
	print("✅ Properties panel created")

	# Панель редактирования скриптов MisLua (в плавающей нижней панели)
	my_explorer.script_selected.connect(_on_script_selected)
	my_explorer.script_new_requested.connect(_on_script_new)
	my_explorer.script_rename_requested.connect(_show_script_rename_dialog)
	my_explorer.script_delete_requested.connect(_on_script_delete)
	# Сущности Model/Group + инлайн-ренейм
	my_explorer.entity_add_requested.connect(_on_entity_add)
	my_explorer.entity_selected.connect(_on_entity_selected)
	# Раздел Lighting (глобальное освещение)
	my_explorer.lighting_selected.connect(_on_lighting_selected)
	my_explorer.entity_remove_requested.connect(_on_entity_remove)
	my_explorer.entity_duplicate_requested.connect(_on_entity_duplicate)
	my_explorer.entity_ungroup_requested.connect(_on_entity_ungroup)
	my_explorer.group_selection_requested.connect(_on_group_pressed)
	my_explorer.block_rename_inline_requested.connect(_on_block_rename_inline)
	my_explorer.script_rename_inline_requested.connect(_on_script_rename_inline)
	my_explorer.entity_rename_inline_requested.connect(_on_entity_rename_inline)
	# Множественный выбор + перетаскивание (смена родителя)
	my_explorer.multi_objects_selected.connect(_on_multi_selected)
	my_explorer.reparent_requested.connect(_on_reparent)
	script_editor = MisLuaScriptEditorUI.new()
	script_editor.init(self)
	var script_panel = layout.get_meta("script_view_panel", null)
	if script_panel:
		# Растягиваем редактор на всю площадь вкладки (MarginContainer)
		script_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		script_editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
		script_panel.add_child(script_editor)
		print("✅ Script editor panel created")
	else:
		print("❌ script_view_panel not found in Layout!")

# Окно Output (MisLua) — отдельное нативное окно (Test/Debug -> Output)
func _create_console() -> void:
	if tabs_and_windows != null:
		tabs_and_windows.create_console()

func _open_console() -> void:
	if tabs_and_windows != null:
		tabs_and_windows.open_console()

func _console_log(text: String) -> void:
	if tabs_and_windows != null:
		tabs_and_windows.console_log(text)

func _console_log_level(text: String, level: int = MisLuaConsole.Level.INFO) -> void:
	if tabs_and_windows != null:
		tabs_and_windows.console_log_level(text, level)

func _on_block_selected(block_id: String):
	_hide_light_gizmo()
	print("🎯 Block selected in UI: ", block_id)
	# ФОКУС В EXPLORER: прокрутить к блоку и раскрыть его модель.
	#
	# ТОЛЬКО когда выбор пришёл НЕ из дерева. Клик по стрелке раскрытия в
	# Explorer тоже даёт item_selected: если в этот момент звать фокус, он
	# мгновенно разворачивал свёрнутую модель обратно — «не могу закрыть
	# стрелочкой». Поэтому выбор из самого дерева фокус не трогает.
	if my_explorer and my_explorer.has_method("focus_object"):
		var from_tree := false
		if my_explorer.has_method("came_from_explorer_click"):
			from_tree = bool(my_explorer.came_from_explorer_click())
		if not from_tree:
			my_explorer.focus_object(block_id)
	# Режим выбора родителя: клик по блоку назначает его родителем
	if _picking_parent_for != "":
		_finish_parent_pick(block_id)
		return

	# Режим выбора PrimaryPart: клик по блоку делает его главным у модели
	if _picking_primary_for != "":
		_finish_primary_pick(block_id)
		return
	var conn = _ensure_connector()
	if conn and conn.has_method("select_block"):
		conn.select_block(block_id)
		# Отложенный дубль: если сигнал пришёл во время перестройки дерева
		# Explorer, обводка в 3D всё равно появится после её завершения.
		# Страховка — прямой путь highlight_blocks (без поиска target_block).
		if conn.has_method("highlight_blocks"):
			conn.highlight_blocks.call_deferred([block_id])
		else:
			conn.select_block.call_deferred(block_id)
		# Панель свойств заполняем НАПРЯМУЮ (слежение _process может быть
		# заблокировано entity_mode после выбора Model/Group).
		if properties_panel and properties_panel.has_method("show_block_props"):
			var sel = conn.get_selected_block() if conn.has_method("get_selected_block") else null
			if sel:
				properties_panel.show_block_props(sel)
			else:
				print("❌ get_selected_block returned null for ", block_id)
	else:
		print("❌ Connector not found!")

func _ensure_connector():
	if connector_ref == null or not is_instance_valid(connector_ref):
		connector_ref = _find_connector()
	return connector_ref

# ===== Контекстное меню Explorer =====
func _on_block_copy(block_id: String) -> void:
	if clipboard_ops != null:
		clipboard_ops.on_block_copy(block_id)

func _on_block_cut(block_id: String) -> void:
	if clipboard_ops != null:
		clipboard_ops.on_block_cut(block_id)

func _on_block_paste() -> void:
	if clipboard_ops != null:
		clipboard_ops.on_block_paste()

func _paste_target() -> Vector3:
	if clipboard_ops != null:
		return clipboard_ops.paste_target()
	return Vector3.ZERO

func _on_block_duplicate(block_id: String, at_original: bool) -> void:
	if clipboard_ops != null:
		clipboard_ops.on_block_duplicate(block_id, at_original)

func _on_block_remove(block_id: String) -> void:
	if clipboard_ops != null:
		clipboard_ops.on_block_remove(block_id)

# ===== Сущности Model/Group =====

func _on_entity_add(entity_type: String):
	var gm = _get_game_main()
	if gm == null or not gm.has_method("add_entity"):
		print("❌ GameMain not found for entity creation")
		return
	# Свет — компонент объекта: обязан быть прикреплён к блоку/модели.
	# Если родителя нет (ничего не выбрано) — отказываемся создавать.
	var needs_parent := ["Light", "Sound", "TextLabel", "ClickDetector"]
	var parent_id := ""
	if needs_parent.has(entity_type):
		parent_id = _selected_target_for_light()
		if parent_id == "":
			print("⚠️ ", entity_type, " needs a parent object — select a block or model first")
			return
		if gm.has_method("get_entity") and not gm.get_entity(parent_id).is_empty() \
				and needs_parent.has(str(gm.get_entity(parent_id).get("Type", ""))):
			print("⚠️ ", entity_type, " cannot be attached to another component")
			return
	_push_undo("add " + entity_type)
	var e = gm.add_entity(entity_type, "", parent_id)
	if e.is_empty():
		print("❌ Failed to create ", entity_type)
		_finish_undo()
		return
	_finish_undo()
	print("➕ ", entity_type, " created: ", e.get("Name", ""), " (", e.get("Id", ""), ")")
	_refresh_entities_in_explorer()
	_on_entity_selected(str(e.get("Id", "")))

# Объект для прикрепления нового Light: ПКМ-блок во вьюпорте, иначе выбранная
# в Explorer сущность, иначе текущее выделение (блок). Пусто — света нет.
func _selected_target_for_light() -> String:
	if _viewport_menu_block_id != "":
		return _viewport_menu_block_id
	# СНАЧАЛА БЛОК, ПОТОМ МОДЕЛЬ.
	#
	# Раньше был обратный порядок: если когда-то была выделена модель, она
	# помнилась в _last_selected_entity_id и перекрывала текущий выбор
	# блока. Свет уезжал в модель, хотя выделен конкретный кубик.
	var conn = _ensure_connector()
	if conn and conn.has_method("get_selected_id"):
		var sel := str(conn.get_selected_id())
		if sel != "":
			return sel
	# Блока нет — тогда (и только тогда) сущность.
	if _last_selected_entity_id != "":
		return _last_selected_entity_id
	return ""

# Клик по разделу Lighting в Explorer: показываем время суток в панели
func _on_lighting_selected():
	_hide_light_gizmo()
	var conn = _ensure_connector()
	var time := 12.0
	if conn and conn.has_method("get_time_of_day"):
		time = conn.get_time_of_day()
	if properties_panel and properties_panel.has_method("show_lighting_props"):
		properties_panel.show_lighting_props(time)

func _refresh_entities_in_explorer():
	if my_explorer == null:
		print("🔎 refresh_entities: my_explorer is NULL")
		return
	var gm: Object = _get_game_main()
	if gm == null or not gm.has_method("get_entities"):
		print("🔎 refresh_entities: gamemain unavailable (gm=", gm, ")")
		return
	# ВАЖНО: ПЕРЕД перестройкой дерева обновляем список БЛОКОВ у Explorer.
	#
	# update_entities полностью пересобирает дерево, а блоки он берёт из
	# собственного поля `blocks`. Если там устаревший (пустой) список —
	# после перестройки исчезают и блоки, и дети моделей: дерево остаётся
	# с одной моделью без содержимого.
	var live_blocks = gm.blocks if typeof(gm.blocks) == TYPE_ARRAY else null
	if live_blocks != null:
		my_explorer.blocks = live_blocks
	var ents: Array = gm.get_entities()
	print("🔎 refresh_entities: ", ents.size(), " entities -> explorer (blocks=",
			(live_blocks.size() if live_blocks != null else -1), ")")
	for e in ents:
		print("   • ", e.get("Type", "?"), " «", e.get("Name", ""), "» id=",
				e.get("Id", ""), " parent=", e.get("ParentId", ""))
	my_explorer.update_entities(ents)

func _on_entity_selected(entity_id: String):
	_hide_light_gizmo()
	print("🧩 Entity selected: ", entity_id)
	# Режим выбора родителя: клик по сущности назначает её родителем
	if _picking_parent_for != "":
		_finish_parent_pick(entity_id)
		return
	var conn = _ensure_connector()
	if conn == null:
		return
	var gm = _get_game_main()
	var member_ids: Array = []
	if gm and gm.has_method("get_entity_member_ids"):
		member_ids = gm.get_entity_member_ids(entity_id)
	if conn.has_method("select_block_ids"):
		conn.select_block_ids(member_ids)
		# Отложенный дубль — как в _on_block_selected (перестройка дерева)
		conn.select_block_ids.call_deferred(member_ids)
	else:
		conn.set_selected_id(entity_id)
	# Компонент (Light/Sound/TextLabel/ClickDetector): не запоминается как
	# кандидат в родители — показывает свои свойства в панели.
	var component_types := ["Light", "Sound", "TextLabel", "ClickDetector"]
	if gm and gm.has_method("get_entity"):
		var ge2: Dictionary = gm.get_entity(entity_id)
		if not ge2.is_empty() and not component_types.has(str(ge2.get("Type", ""))):
			_last_selected_entity_id = entity_id
		if not ge2.is_empty():
			match str(ge2.get("Type", "")):
				"Light":
					if properties_panel and properties_panel.has_method("show_light_props"):
						properties_panel.show_light_props(entity_id, ge2)
					_show_light_gizmo(entity_id, ge2)
					return
				"Sound":
					if properties_panel and properties_panel.has_method("show_sound_props"):
						properties_panel.show_sound_props(entity_id, ge2)
					return
				"TextLabel":
					if properties_panel and properties_panel.has_method("show_text_props"):
						properties_panel.show_text_props(entity_id, ge2)
					return
				"ClickDetector":
					if properties_panel and properties_panel.has_method("show_click_props"):
						properties_panel.show_click_props(entity_id, ge2)
					return
	# Панель свойств Model/Group: имя + родитель
	if properties_panel and properties_panel.has_method("show_entity_props") and gm and gm.has_method("get_entity"):
		var e = gm.get_entity(entity_id)
		var pname := ""
		var pid := str(e.get("ParentId", ""))
		if pid != "" and gm.has_method("get_object_name"):
			pname = gm.get_object_name(pid)
		properties_panel.show_entity_props(entity_id, str(e.get("Name", "Model")), pname)

func _on_entity_remove(entity_id: String):
	_hide_light_gizmo()
	var gm = _get_game_main()
	if gm and gm.has_method("remove_entity"):
		gm.remove_entity(entity_id)
	_refresh_entities_in_explorer()
	_update_explorer_blocks()

# Копирование модели (Copy+Paste в контекстном меню): новая модель +
# все блоки-члены с новыми id; выбираем копию.
func _on_entity_duplicate(entity_id: String):
	var gm = _get_game_main()
	if gm and gm.has_method("duplicate_entity"):
		var new_id: String = gm.duplicate_entity(entity_id)
		print("📦 Model duplicated: ", new_id)
		_refresh_entities_in_explorer()
		_update_explorer_blocks()
		if new_id != "":
			_on_entity_selected(new_id)

# Разгруппировать модель: блоки/вложенные сущности — родителю (или в мир),
# сама сущность удаляется.
func _on_entity_ungroup(entity_id: String):
	var gm = _get_game_main()
	if gm and gm.has_method("ungroup_entity"):
		_push_undo("ungroup")
		gm.ungroup_entity(entity_id)
		_finish_undo()
	_refresh_entities_in_explorer()
	_update_explorer_blocks()
	var conn = _ensure_connector()
	if conn and conn.has_method("clear_selection"):
		conn.clear_selection()

# -------- Snap: поле угла для колец Rotate --------

# Разрешаем в поле угла только цифры — как у поля шага.
func _on_rot_snap_gui_input(event: InputEvent) -> void:
	if transform_bar != null:
		transform_bar.on_rot_snap_gui_input(event)

func _on_rot_snap_changed(text: String) -> void:
	if transform_bar != null:
		transform_bar.on_rot_snap_changed(text)

# -------- Other Tools: Group / Ungroup / Add Element --------

# GROUP: собрать блоки текущего выделения и ПЕРЕМЕСТИТЬ их в новую модель.
#
# Берутся блоки мультивыбора (Ctrl+клик во вьюпорте или в Explorer) либо
# один выделенный блок. Все они становятся детьми новой Model, поэтому в
# Explorer переезжают внутрь неё, и дальше двигаются как единое целое.
func _on_group_pressed() -> void:
	if clipboard_ops != null:
		clipboard_ops.on_group_pressed()

func _on_group_menu_pressed(id: int) -> void:
	if clipboard_ops != null:
		clipboard_ops.on_group_menu_pressed(id)

func _on_group_to_folder() -> void:
	if clipboard_ops != null:
		clipboard_ops.on_group_to_folder()

func _on_ungroup_pressed() -> void:
	if clipboard_ops != null:
		clipboard_ops.on_ungroup_pressed()

func _on_add_element_selected(id: int):
	if id >= AE_BASE and id < AE_BASE + ADD_SHAPES.size():
		_add_block(ADD_SHAPES[id - AE_BASE])
	elif id == AE_SCRIPT:
		_on_script_new("")
	elif id == AE_MODEL:
		_on_entity_add("Model")
	elif id == AE_LIGHT:
		_on_entity_add("Light")
	elif id == AE_SOUND:
		_on_entity_add("Sound")
	elif id == AE_TEXT:
		_on_entity_add("TextLabel")
	elif id == AE_CLICK:
		_on_entity_add("ClickDetector")

# Блоки для группировки: мультивыбор из вьюпорта/Explorer либо один блок.
#
# Берём ТОЛЬКО мировые блоки (вне моделей) и пропускаем сущности: блоки,
# уже входящие в модель, повторно группировать не нужно — они и так внутри.
# Найденные блоки затем ПЕРЕЕЗЖАЮТ в новую модель (см. GameMain.group_blocks).
func _selected_group_block_ids() -> Array:
	var conn = _ensure_connector()
	var gm = _get_game_main()
	if conn == null or gm == null:
		return []
	var ids: Array = []
	if conn.has_method("get_multi_selection"):
		var multi: Array = conn.get_multi_selection()
		for raw in multi:
			var s := str(raw)
			if s.begins_with("E:"):
				continue
			if gm.has_method("get_root_entity_id") and gm.get_root_entity_id(s) == "":
				ids.append(s)
		if not ids.is_empty():
			return ids
	var sel := str(conn.get_selected_id())
	if sel == "":
		return []
	if gm.has_method("get_entity") and not gm.get_entity(sel).is_empty():
		return []
	if gm.has_method("get_root_entity_id") and gm.get_root_entity_id(sel) == "":
		ids.append(sel)
	return ids

func _on_block_rename_inline(block_id: String, new_name: String):
	var gm = _get_game_main()
	if gm == null:
		return
	var block = gm.get_block_by_id(block_id) if gm.has_method("get_block_by_id") else null
	if block and gm.has_method("rename_block"):
		gm.rename_block(block, new_name)
	_update_explorer_blocks()

func _on_script_rename_inline(script_id: String, new_name: String):
	var gm = _get_game_main()
	if gm and gm.has_method("rename_script"):
		gm.rename_script(script_id, new_name)
	_refresh_scripts_in_explorer()

func _on_entity_rename_inline(entity_id: String, new_name: String):
	var gm = _get_game_main()
	if gm and gm.has_method("rename_entity"):
		gm.rename_entity(entity_id, new_name)
	_refresh_entities_in_explorer()

func _update_explorer_blocks():
	if my_explorer == null:
		return
	var conn = _ensure_connector()
	if conn and conn.has_method("get_blocks"):
		my_explorer.update_blocks(conn.get_blocks())

# Множественный выбор из Explorer: ids блоков (двигаются вместе в Move)
func _on_multi_selected(raw_ids: Array):
	print("🎯 Multi-selected: ", raw_ids)
	var gm = _get_game_main()
	var ids: Array = []
	for raw in raw_ids:
		var sid := str(raw)
		if sid.begins_with("E:"):
			var eid := sid.substr(2)
			if gm and gm.has_method("get_entity_member_ids"):
				ids.append_array(gm.get_entity_member_ids(eid))
		else:
			ids.append(sid)
	var conn = _ensure_connector()
	if conn and conn.has_method("set_multi_selection"):
		conn.set_multi_selection(ids)
	if properties_panel and properties_panel.has_method("_set_multi_mode"):
		properties_panel._set_multi_mode(ids.size())

# Перетаскивание в Explorer: назначить родителя перетащенным элементам
func _on_reparent(ids: Array, parent_id: String):
	var gm = _get_game_main()
	if gm == null or not gm.has_method("set_parent"):
		return
	for raw in ids:
		var sid := str(raw)
		if sid.begins_with("E:"):
			gm.set_parent(sid.substr(2), parent_id, "entity")
		else:
			gm.set_parent(sid, parent_id, "block")
	_refresh_entities_in_explorer()
	_update_explorer_blocks()

# Режим выделения: вся модель целиком / по кусочкам (тулбар -> Whole Model).
# Включён по умолчанию.
var select_whole_model := true

# Выбор родителя кликом (Pick в панели свойств): id элемента-«ребёнка»
var _picking_parent_for := ""
var _picking_primary_for := ""   # модель, для которой выбираем PrimaryPart

# --- Драг блока мышью (работает в ЛЮБОМ режиме, ручки не трогает) ---
var _drag_block = null                       # блок под курсором при нажатии
var _drag_group_positions: Dictionary = {}   # block -> позиция на момент нажатия
var _drag_anchor_initial := Vector3.ZERO     # стартовая позиция якоря
var _drag_plane_y := 0.0                     # плоскость XZ под курсором
var _drag_press_viewport := Vector2.ZERO     # точка нажатия (во вьюпорте)
var _drag_active := false                    # драг пересёк порог движения
# Рамка выделения (marquee) в 3D-вьюпорте
var _marquee_control: Control = null
var _marquee_active := false
var _marquee_vp_start := Vector2.ZERO
var _marquee_vp_cur := Vector2.ZERO
# Контекстное меню ПКМ во вьюпорте
var _viewport_menu: PopupMenu = null
var _viewport_menu_block_id := ""
# Последняя выбранная в Explorer сущность Model/Group (для прикрепления Light)
var _last_selected_entity_id := ""
# ПКМ во вьюпорте: меню открывается ТОЛЬКО по отпусканию кнопки и без драга
var _rbm_press_pos := Vector2.ZERO
var _rbm_dragged := false
# Последние открытые проекты (File → Recent Projects)
var _recent_projects: Array = []
var _recent_menu: PopupMenu = null
# Рндикатор компонента Light: полоска направления + яркость в 3D
var _light_gizmo_root: Node3D = null
var _light_gizmo_line: MeshInstance3D = null
var _light_gizmo_mat: StandardMaterial3D = null
var _light_gizmo_label: Label3D = null
var _light_gizmo_id := ""

# Показать индикатор Light: тонкая полоска дальности (вниз от света) и
# число яркости под её нижним концом. Цвет полоски = цвет света.
func _show_light_gizmo(entity_id: String, data: Dictionary) -> void:
	if transform_bar != null:
		transform_bar.show_light_gizmo(entity_id, data)

func _update_light_gizmo(entity_id: String, data: Dictionary) -> void:
	if transform_bar != null:
		transform_bar.update_light_gizmo(entity_id, data)

func _refresh_light_gizmo(entity_id: String) -> void:
	if transform_bar != null:
		transform_bar.refresh_light_gizmo(entity_id)

func _hide_light_gizmo() -> void:
	if transform_bar != null:
		transform_bar.hide_light_gizmo()

func _start_parent_pick(target_id: String) -> void:
	if clipboard_ops != null:
		clipboard_ops.start_parent_pick(target_id)

func _start_primary_pick(entity_id: String) -> void:
	if clipboard_ops != null:
		clipboard_ops.start_primary_pick(entity_id)

func _finish_primary_pick(picked_id: String) -> void:
	if clipboard_ops != null:
		clipboard_ops.finish_primary_pick(picked_id)

func _finish_parent_pick(picked_id: String) -> void:
	if clipboard_ops != null:
		clipboard_ops.finish_parent_pick(picked_id)
	if properties_panel and properties_panel.has_method("refresh_current"):
		properties_panel.refresh_current.call_deferred()

func _on_model_select_toggle(value: bool) -> void:
	if transform_bar != null:
		transform_bar.on_model_select_toggle(value)

func _apply_select_mode_to_connector() -> void:
	if transform_bar != null:
		transform_bar.apply_select_mode_to_connector()

# ===== Скрипты MisLua (Этап C2/C3) =====

func _get_game_main():
	var conn = _ensure_connector()
	if conn and conn.has_method("get_game_main"):
		return conn.get_game_main()
	return null

# parent_id: блок-владелец ("" = мировой скрипт)
func _on_script_new(parent_id: String):
	print("📜 New script (parent=", parent_id, ")")
	_create_script(parent_id)

func _create_script(parent_id: String):
	var gm = _get_game_main()
	if gm == null or not gm.has_method("add_script"):
		print("❌ GameMain not found for script creation")
		return
	var s = gm.add_script("New Script", parent_id)
	_refresh_scripts_in_explorer()
	if script_editor:
		script_editor.open_script(str(s.get("Id", "")))
	_open_script_tab()

func _on_script_selected(script_id: String):
	print("📜 Script selected: ", script_id)
	if script_editor:
		script_editor.open_script(script_id)
	_open_script_tab()

func _on_script_delete(script_id: String):
	var gm = _get_game_main()
	if gm and gm.has_method("remove_script"):
		gm.remove_script(script_id)
	_refresh_scripts_in_explorer()
	if script_editor and script_editor.current_script_id == script_id:
		script_editor.clear()
		# Вкладка удалённого скрипта закрывается сама
		_close_script_tab()

func _refresh_scripts_in_explorer():
	if my_explorer == null:
		return
	var gm = _get_game_main()
	if gm and gm.has_method("get_scripts"):
		# ПЕРЕД перестройкой обновляем у Explorer СПИСКИ БЛОКОВ и СУЩНОСТЕЙ.
		#
		# update_scripts() пересобирает дерево ЦЕЛИКОМ, а блоки и сущности
		# берёт из СВОИХ полей. Без этой синхронизации после дублирования
		# дерево строилось по устаревшему списку блоков, и скрипт-копия
		# не находил своего родителя — «внутри нет скрипта».
		if typeof(gm.blocks) == TYPE_ARRAY:
			my_explorer.blocks = gm.blocks
		if gm.has_method("get_entities"):
			my_explorer.entities = gm.get_entities()
		my_explorer.update_scripts(gm.get_scripts())
	else:
		my_explorer.update_scripts([])

func _get_block_for_script(parent_id: String):
	var gm = _get_game_main()
	if gm == null or parent_id == "":
		return null
	var block = gm.get_block_by_id(parent_id) if gm.has_method("get_block_by_id") else null
	if block == null:
		return null
	var meta: Dictionary = {}
	if gm.has_method("get_block_metadata"):
		meta = gm.get_block_metadata(block)
	var on_changed := Callable()
	if gm.has_method("refresh_block_from_meta"):
		on_changed = Callable(gm, "refresh_block_from_meta").bind(block)
	# После изменения блок скриптом — ещё и обновляем панель свойств
	if has_method("_refresh_properties_panel"):
		var prev := on_changed
		on_changed = func():
			if prev.is_valid():
				prev.call()
			_refresh_properties_panel()
	# Доступ к Light-компоненту, прикреплённому к блоку скрипта:
	# script.parent.light.range = 25 — редактирование света через код.
	var light_provider := Callable()
	if gm.has_method("get_light_entity_for_parent"):
		light_provider = func():
			return MisLuaAPI.create_light_target(gm, str(gm.get_light_entity_for_parent(parent_id)))
	# Компоненты Sound/TextLabel/ClickDetector — те же провайдеры, что в игре
	var sound_provider := Callable()
	if gm.has_method("get_sound_entity_for_parent"):
		sound_provider = func():
			return MisLuaAPI.create_sound_target(gm, str(gm.get_sound_entity_for_parent(parent_id)))
	var text_provider := Callable()
	if gm.has_method("get_text_entity_for_parent"):
		text_provider = func():
			return MisLuaAPI.create_text_target(gm, str(gm.get_text_entity_for_parent(parent_id)))
	var click_provider := Callable()
	if gm.has_method("get_click_entity_for_parent"):
		click_provider = func():
			return MisLuaAPI.create_click_target(gm, str(gm.get_click_entity_for_parent(parent_id)))
	return MisLuaAPI.create_block_target(block, meta, on_changed,
			light_provider, sound_provider, text_provider, click_provider)

func _refresh_properties_panel():
	if properties_panel and properties_panel.has_method("refresh_current"):
		properties_panel.refresh_current()

# Fallback-цель для apperance при Run: если скрипт мировой (ParentId пуст),
# применяем эффект к текущему выбранному в редакторе блоку.
func _get_selected_block_target():
	var conn = _ensure_connector()
	if conn == null or not conn.has_method("get_selected_id"):
		return null
	var sid := str(conn.get_selected_id())
	if sid == "":
		return null
	return _get_block_for_script(sid)

func _show_script_rename_dialog(script_id: String) -> void:
	if tabs_and_windows != null:
		tabs_and_windows.show_script_rename_dialog(script_id)

func _on_script_rename_confirmed() -> void:
	if tabs_and_windows != null:
		tabs_and_windows._on_script_rename_confirmed()

func _show_rename_dialog(block_id: String) -> void:
	if tabs_and_windows != null:
		tabs_and_windows.show_rename_dialog(block_id)

func _on_rename_confirmed() -> void:
	if tabs_and_windows != null:
		tabs_and_windows._on_rename_confirmed()

func _open_settings() -> void:
	if tabs_and_windows != null:
		tabs_and_windows.open_settings()

static var _search_printed = false

func _find_connector():
	if not _search_printed:
		print("🔍 Searching for Connector...")
		_search_printed = true
	
	if world_instance:
		if world_instance.has_method("select_block"):
			return world_instance
		var connector = world_instance.find_child("Connector", true, false)
		if connector:
			return connector
	
	if viewport_ref:
		for child in viewport_ref.get_children():
			if child.has_method("select_block"):
				world_instance = child
				return child
			var connector = child.find_child("Connector", true, false)
			if connector:
				world_instance = child
				return connector
	
	var root = get_tree().root
	for child in root.get_children():
		var connector = child.find_child("Connector", true, false)
		if connector:
			return connector
	
	return null

func _create_3d_viewport():
	var panel = layout.viewport_panel_ref
	if panel == null:
		print("ERROR: viewport_panel is null!")
		return
	
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	panel.focus_mode = Control.FOCUS_NONE
	
	for child in panel.get_children():
		if child is SubViewportContainer:
			return
	
	var container = SubViewportContainer.new()
	container.anchor_left = 0.0
	container.anchor_top = 0.0
	container.anchor_right = 1.0
	container.anchor_bottom = 1.0
	container.stretch = true
	# ВАЖНО: SubViewportContainer передаёт ввод во вложенный SubViewport
	# только при MOUSE_FILTER_PASS/STOP. IGNORE блокирует _input у всех
	# нод 3D-сцены (MoveTool/ResizeTool/RotateTool) - инструменты не работают.
	container.mouse_filter = Control.MOUSE_FILTER_PASS
	container.focus_mode = Control.FOCUS_NONE
	viewport_container = container
	
	viewport_ref = SubViewport.new()
	viewport_ref.transparent_bg = false
	viewport_ref.size = panel.size
	viewport_ref.size_2d_override = panel.size
	viewport_ref.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	# Нужно, чтобы события мыши доходили до нод внутри SubViewport.
	viewport_ref.gui_disable_input = false
	viewport_ref.msaa_3d = Viewport.MSAA_2X
	viewport_ref.msaa_2d = Viewport.MSAA_DISABLED
	
	var world_3d = World3D.new()
	viewport_ref.world_3d = world_3d
	
	camera_ref = Camera3D.new()
	camera_ref.current = true
	camera_ref.position = Vector3(0, 5, 8)
	camera_ref.rotation = Vector3(-0.3, 0, 0)
	viewport_ref.add_child(camera_ref)
	
	camera_controller = CameraController.new()
	add_child(camera_controller)
	camera_controller.init(camera_ref)
	# Контейнер 3D-вида: по нему контроллер понимает, что мышь над сценой
	# (а не над панелями), и не блокирует камеру. Без этой ссылки колесо и
	# средняя кнопка не работали бы над самим вьюпортом.
	camera_controller.viewport_control = container
	
	container.add_child(viewport_ref)
	panel.add_child(container)
	
	# Синхронизация размера SubViewport с панелью: при растягивании окна
	# контейнер масштабирует содержимое, а без обновления size лучи из
	# мыши «уплывают» от центра (координаты окна ≠ координаты SubViewport).
	panel.resized.connect(_on_viewport_panel_resized)
	_on_viewport_panel_resized()
	
	_load_world(viewport_ref, camera_ref)

func _on_viewport_panel_resized():
	# Размер SubViewport следует за размером панели (строки 1:1 с окном)
	if viewport_ref == null or layout == null or layout.viewport_panel_ref == null:
		return
	var new_size = layout.viewport_panel_ref.size
	if new_size.x > 0 and new_size.y > 0:
		viewport_ref.size = new_size
		viewport_ref.size_2d_override = new_size

func _load_world(viewport: SubViewport, camera: Camera3D):
	for child in viewport.get_children():
		if child is Node3D and child.has_method("setup_camera"):
			return
	
	var world_path = "res://World.tscn"
	
	if not ResourceLoader.exists(world_path):
		_create_default_world(viewport, camera)
		return
	
	var world_scene = load(world_path)
	if world_scene == null:
		_create_default_world(viewport, camera)
		return
	
	world_instance = world_scene.instantiate()
	viewport.add_child(world_instance)
	
	if world_instance.has_method("setup_camera"):
		world_instance.setup_camera(camera)
	
	connector_ref = _find_connector()
	if connector_ref:
		print("✅ Connector found and saved!")
		if connector_ref.has_method("set_explorer") and my_explorer:
			connector_ref.set_explorer(my_explorer)
			print("✅ Explorer passed to Connector")
		_apply_grid_snap_to_connector()
		_apply_select_mode_to_connector()
		# ЦИКЛ ДНЯ. По умолчанию выключен: время суток задаётся в панели
		# Lighting вручную. Включается галочкой в Settings.
		_setup_day_cycle()
	else:
		print("❌ Connector not found!")

	# Проект из аргументов командной строки (двойной клик по .mbproj)
	_load_project_from_args()


# Создаёт модуль плавного цикла дня и подключает его к Коннектору.
#
# Модуль живёт отдельной нодой в редакторе: он каждый кадр двигает время
# суток, а свет и небо пересчитывает уже существующий код Коннектора.
func _setup_day_cycle() -> void:
	if day_cycle != null and is_instance_valid(day_cycle):
		return
	day_cycle = DayCycleScript.new()
	day_cycle.name = "DayCycle"
	add_child(day_cycle)
	day_cycle.setup(connector_ref)
	# Сохранённая длительность суток и стартовое время — из текущего проекта,
	# чтобы цикл продолжал с того часа, который стоит в Lighting.
	day_cycle.set_day_length(Settings.get_day_cycle_length())
	# Выключен, пока пользователь не включит галочку: иначе время в проекте
	# начнёт «убегать» само, и сохранённый час перестанет быть тем, что
	# выставили вручную.
	day_cycle.set_paused(not Settings.get_day_cycle())


# Включение/выключение цикла дня (вызывается из Settings).
func _set_day_cycle_enabled(enabled: bool) -> void:
	Settings.set_day_cycle(enabled)
	if day_cycle != null and is_instance_valid(day_cycle):
		day_cycle.set_paused(not enabled)
	print("🌅 Day cycle: ", enabled)


# Смена длительности суток из окна Settings.
func _set_day_length(seconds: float) -> void:
	Settings.set_day_cycle_length(seconds)
	if day_cycle != null and is_instance_valid(day_cycle):
		day_cycle.set_day_length(seconds)

func update_explorer(blocks: Array):
	if my_explorer:
		my_explorer.update_blocks(blocks)
		print("Explorer updated with ", blocks.size(), " blocks")

func _load_project_from_args():
	var args = OS.get_cmdline_args()
	for arg in args:
		if arg.ends_with(".mbproj") or arg.ends_with(".mproj") or arg.ends_with(".json") or arg.ends_with(".project"):
			project_manager.load_project(arg)
			return

func _on_project_loaded(data: Dictionary):
	# ИМЯ ПРОЕКТА НЕ ЛОМАЕТСЯ ВОЗВРАТОМ ИЗ PLAY.
	#
	# Возврат из плейтеста шлёт project_loaded с meta.name = "Play session"
	# (см. _restore_pending_world). Это перезаписывало имя реального
	# проекта: заголовок окна становился «MisBlocks - Play session», а
	# ProjectManager терял путь — отсюда «мир остаётся, но сохранять надо
	# заново» и «новый мир, а заголовок старый».
	#
	# Поэтому специальное имя восстановления НЕ применяем и путь не трогаем.
	var is_play_restore := _is_play_restore_pending
	_is_play_restore_pending = false
	var project_name = data.get("meta", {}).get("name", "Untitled")
	if not is_play_restore:
		DisplayServer.window_set_title("MisBlocks - " + project_name)
		print("UI: Project loaded - ", project_name)
	else:
		print("UI: Play session restored (title/path kept)")
	# НОВЫЙ ПРОЕКТ — НОВАЯ ИСТОРИЯ.
	#
	# Отменять действия, сделанные в ДРУГОМ проекте, бессмысленно и опасно:
	# снимок вернул бы блоки чужого мира. Поэтому история очищается.
	UndoHistory.clear()
	# ДИАГНОСТИКА: видно, что пришло в СИГНАЛЕ (до обработки GameMain).
	#
	# Если здесь entities.size() > 0, а в дереве их нет — проблема в Explorer.
	# Если 0 — проблема в ProjectManager (он не передаёт ключ в сигнал).
	var sig_ent = data.get("entities", data.get("Entities", []))
	var sig_n := 0
	if typeof(sig_ent) == TYPE_ARRAY:
		sig_n = sig_ent.size()
	print("UI: project_loaded signal: blocks=",
			(data.get("blocks", []).size() if typeof(data.get("blocks", [])) == TYPE_ARRAY else -1),
			" entities=", sig_n, " keys=", data.keys())
	# Регистрируем в Recent Projects
	if project_manager:
		_add_recent_project(project_manager.get_project_path())
	# Обновляем ветку Scripts (GameMain уже обработал data к этому моменту)
	call_deferred("_refresh_scripts_in_explorer")
	# СУЩНОСТИ (Model/Folder/Light) ТОЖЕ ОБНОВЛЯЕМ.
	#
	# Раньше при открытии проекта обновлялась только ветка Scripts. Блоки
	# попадали в Explorer через Connector, а Model и Light — НЕТ: они
	# оставались только в памяти GameMain, и в дереве их не было видно,
	# хотя сам мир загружался и свет горел.
	#
	# Отложенно, потому что GameMain обрабатывает тот же сигнал и заполняет
	# entities; к моменту вызова всё уже готово.
	call_deferred("_refresh_entities_in_explorer")
	# ВТОРОЙ ЗАХОД С ЗАДЕРЖКОЙ.
	#
	# Соединения на один сигнал вызываются в порядке подключения: GameMain
	# подключается в Connector.init(), то есть РАНЬШЕ редактора. Но если
	# GameMain оказался подключён позже (пересоздание мира), данные придут
	# после нашего call_deferred — и дерево построится по пустому списку.
	# Повторный вызов через кадр гарантирует, что entities уже заполнены.
	_refresh_entities_later()


# Обновление дерева на следующем кадре — страховка от порядка сигналов.
func _refresh_entities_later() -> void:
	await get_tree().process_frame
	_refresh_entities_in_explorer()

func _on_project_saved(data: Dictionary):
	print("UI: Project saved")
	if project_manager:
		_add_recent_project(project_manager.get_project_path())

# ===================== Recent Projects =====================

func _load_recent_projects() -> void:
	if menu_manager != null:
		menu_manager.load_recent_projects()

func _save_recent_projects() -> void:
	if menu_manager != null:
		menu_manager.save_recent_projects()

func _add_recent_project(path: String) -> void:
	if menu_manager != null:
		menu_manager.add_recent_project(path)

func _rebuild_recent_menu() -> void:
	if menu_manager != null:
		menu_manager.rebuild_recent_menu()

func _on_recent_project_pressed(id: int) -> void:
	if menu_manager != null:
		menu_manager.on_recent_project_pressed(id)

func _create_default_world(viewport: SubViewport, camera: Camera3D):
	var world = Node3D.new()
	viewport.add_child(world)
	
	var env := Atmosphere.build_environment(Atmosphere.is_night(12.0))
	var world_env = WorldEnvironment.new()
	world_env.environment = env
	world.add_child(world_env)
	
	var sun = DirectionalLight3D.new()
	sun.rotation = Vector3(-45, 45, 0)
	Atmosphere.configure_sun(sun)
	world.add_child(sun)
	
	var ground = MeshInstance3D.new()
	ground.mesh = BoxMesh.new()
	ground.mesh.size = Vector3(20, 0.5, 20)
	ground.position = Vector3(0, -0.25, 0)
	var ground_mat = StandardMaterial3D.new()
	ground_mat.albedo_color = Color(0.12, 0.12, 0.12)
	ground.mesh.surface_set_material(0, ground_mat)
	world.add_child(ground)

func _input(event: InputEvent):
	# ГОРЯЧИЕ КЛАВИШИ — ЗДЕСЬ, а не в _unhandled_key_input.
	#
	# _unhandled_key_input вызывается ТОЛЬКО если событие не поглотил никто
	# другой. После работы с инструментами (ресайз/поворот) фокус мог
	# оказаться на UI-элементе, и событие до редактора не доходило: Ctrl+D
	# не дублировал блок, а буква D уводила камеру вправо.
	#
	# _input вызывается ВСЕГДА, поэтому хоткеи работают в любом состоянии.
	if event is InputEventKey:
		# ТЕКСТОВЫЙ ВВОД ИМЕЕТ ПРИОРИТЕТ.
		#
		# Если фокус в поле, куда реально вводят текст (редактор скриптов,
		# имя объекта, поиск), горячие клавиши НЕ перехватываем: иначе
		# буква D уводила камеру вместо ввода, а Ctrl+D дублировал блок
		# во время набора.
		#
		# Числовые поля (SpinBox) и поля настроек (Snap в тулбаре) сюда НЕ
		# относятся: в них буквы не набираются, и хоткеи должны работать.
		# Дополнительно любой клик в 3D-вид снимает фокус с LineEdit
		# (см. обработку InputEventMouseButton ниже).
		if _is_text_input_focused():
			return
		# DELETE / BACKSPACE В ПОЛЕ ВВОДА — ЭТО СТИРАНИЕ СИМВОЛА, А НЕ ОБЪЕКТА.
		#
		# _is_text_input_focused() намеренно НЕ считает текстовым вводом
		# SpinBox (иначе ломались Ctrl+D и прочие хоткеи). Но Delete и
		# Backspace в ЛЮБОМ фокусированном поле должны стирать символ, а не
		# удалять выделенный блок: иначе в поле «Прозрачность» или в окне
		# переименования нельзя стереть ни одной цифры — вместо этого
		# пропадает объект на сцене.
		#
		# Поэтому отдельная, БОЛЕЕ ШИРОКАЯ проверка: если фокус в LineEdit
		# или TextEdit (в том числе внутри SpinBox), Delete/Backspace
		# отдаём полю и хоткей не трогаем.
		var kc0: int = (event as InputEventKey).keycode
		if kc0 == KEY_DELETE or kc0 == KEY_BACKSPACE:
			var focus_now := get_viewport().gui_get_focus_owner()
			if focus_now is LineEdit or focus_now is TextEdit:
				return
		# CTRL+БУКВА — ЭТО ВСЕГДА ХОТКЕЙ, А НЕ ДВИЖЕНИЕ КАМЕРЫ.
		#
		# Главная причина «Ctrl+D двигает камеру»: камера читает
		# Input.is_key_pressed(KEY_D) в своём _process и НЕ ЗНАЕТ, что
		# пользователь нажал Ctrl. Блокировка _wasd_lock работала только
		# 0.35 с и срабатывала лишь если _lock_camera вызвался.
		#
		# Здесь гасим событие нажатия Ctrl+любая клавиша ДО того, как оно
		# дойдёт до остальных узлов, и дополнительно ставим блокировку
		# камеры на всё время, пока Ctrl зажат.
		if event.ctrl_pressed:
			_lock_camera_wasd()
			# Всё равно отдаём клавишу хоткеям (Ctrl+D и т.п.), но событие
			# не должно уйти дальше в камеру.
			if hotkeys != null:
				hotkeys.handle_key(event)
			get_viewport().set_input_as_handled()
			return
		if hotkeys != null:
			# handle_key сам проверяет pressed/echo и возвращает true,
			# если клавиша обработана — тогда гасим событие, чтобы буква
			# не ушла дальше в камеру.
			if hotkeys.handle_key(event):
				get_viewport().set_input_as_handled()
		return

	# Клики обрабатываются только над 3D-вьюпортом (см. _is_over_viewport).
	# ЛКМ: выбор / Ctrl-мультивыбор / рамка на пустом / драг блока.
	# ПКМ: контекстное меню как в Explorer.
	if event is InputEventMouseButton:
		# КЛИК В 3D-ВЬЮПОРТ СБРАСЫВАЕТ ФОКУС ПОЛЕЙ ВВОДА.
		#
		# Причина, по которой Ctrl+D «умирал навсегда»: поле Snap в
		# тулбаре (LineEdit внутри GridContainer) удерживало фокус после
		# ввода. Клик по блоку в 3D фокус НЕ снимал — редактор считал, что
		# идёт ввод текста, и блокировал все горячие клавиши.
		#
		# Пока пользователь работает с 3D-видом, ни одно поле ввода не
		# должно держать фокус.
		if event.pressed and _is_over_viewport():
			var fo := get_viewport().gui_get_focus_owner()
			# Снимаем фокус ТОЛЬКО с числовых/настроечных полей (LineEdit),
			# но не с редактора скриптов: там работа с кодом продолжается.
			if fo is LineEdit:
				(fo as LineEdit).release_focus()
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				if _is_over_viewport():
					_handle_viewport_press(event)
			else:
				_handle_viewport_release(event)
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			if event.pressed:
				# Запоминаем точку нажатия; меню покажем только при отпускании
				_rbm_press_pos = event.position
				_rbm_dragged = false
			else:
				# Меню — только если ПКМ отпущен БЕЗ драга: движение с зажатой
				# ПКМ — это облёт камеры, контекстное меню не мешаем.
				if not _rbm_dragged and _is_over_viewport():
					_show_viewport_context_menu(event)
				_rbm_dragged = false
	elif event is InputEventMouseMotion:
		if _drag_block != null and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
			_update_drag(event)
		elif _marquee_active and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
			_update_marquee(event)
		elif (event.button_mask & MOUSE_BUTTON_MASK_RIGHT) != 0:
			if event.position.distance_to(_rbm_press_pos) > 4.0:
				_rbm_dragged = true

# _unhandled_key_input БОЛЬШЕ НЕ ИСПОЛЬЗУЕТСЯ: хоткеи переехали в _input,
# потому что _unhandled_key_input не вызывается, когда событие поглощено
# UI-элементом (после ресайза фокус мог уйти на виджет, и Ctrl+D не работал).
# Оставлено пустым для совместимости — если Godot вызовет, ничего не сломается.


# Есть ли фокус в ТЕКСТОВОМ поле, где печатают ПРОИЗВОЛЬНЫЙ текст.
#
# СОЗНАТЕЛЬНО НЕ СЧИТАЕМ ТЕКСТОВЫМ ВВОДОМ:
#   * SpinBox — его LineEdit принимает только числа, а буквенные хоткеи
#     (Ctrl+D, Ctrl+R, Ctrl+T) в нём всё равно не набираются. При этом
#     SpinBox в панели Properties держал фокус ПОСЛЕ клика по полю, и
#     горячие клавиши переставали работать навсегда — жалоба «Ctrl+D не
#     работает» происходила именно из-за этого (@LineEdit@NNN в логе).
#   * Tree (Explorer) — там нет ввода.
#
# Текстовыми остаются только LineEdit, куда реально вводят ИМЕНА и КОД:
# переименование (#rename), поиск, редактор скриптов, консоль.
func _is_text_input_focused() -> bool:
	var fo := get_viewport().gui_get_focus_owner()
	if fo == null:
		return false
	# CodeEdit наследует TextEdit — тоже текстовый ввод (скрипты)
	if fo is TextEdit:
		return true
	if fo is LineEdit:
		# ВНУТРЕННИЙ LineEdit у SpinBox — это ЧИСЛОВОЕ поле, не текстовое.
		#
		# ПРОВЕРЯЕМ ВСЮ ЦЕПОЧКУ РОДИТЕЛЕЙ, а не только прямого отца.
		# В Godot 4 SpinBox строит LineEdit НЕ напрямую, а внутри
		# HBoxContainer, поэтому `fo.get_parent() is SpinBox` давало
		# false — и фокус продолжал блокировать хоткеи (@LineEdit@NNN).
		var node: Node = fo.get_parent()
		var depth := 0
		while node != null and depth < 6:
			if node is SpinBox:
				return false
			node = node.get_parent()
			depth += 1
		# Поле переименования: сюда действительно печатают имя
		if fo.get_meta("is_rename_field", false):
			return true
		# Остальные LineEdit (поиск, консоль, поля ввода) — текстовые
		return true
	return false


# ENTER В ЛЮБОМ LineEdit СНИМАЕТ ФОКУС.
#
# Глобальный страховочный обработчик: даже если у поля не подключён
# text_submitted, Enter отпускает фокус. Без этого поле продолжало
# считаться «активным вводом», и _is_text_input_focused() блокировал
# ВСЕ горячие клавиши — Ctrl+D, Delete, Ctrl+R, Ctrl+T.
#
# Через gui_input ловим Enter на уровне ПОЛЯ, а не всего редактора:
# так работает и для полей, созданных в других панелях (свойства,
# консоль, ренейм), где мы не можем подключить сигнал вручную.
func _auto_release_focus_on_enter(field: Control) -> void:
	if field == null or not is_instance_valid(field):
		return
	field.gui_input.connect(_release_focus_on_enter_input.bind(field))


func _release_focus_on_enter_input(event: InputEvent, field: Control) -> void:
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and (k.keycode == KEY_ENTER
				or k.keycode == KEY_KP_ENTER):
			field.release_focus()
			get_viewport().set_input_as_handled()

# Окно редактора потеряло фокус — снимаем пометку «зажатой» клавиши.
#
# Без этого Delete срабатывал только один раз: после удаления фокус уходил
# из редактора, Input.is_physical_key_pressed продолжал считать клавишу
# зажатой, и повторное нажатие блокировалось как «повтор».
func _on_editor_focus_exited() -> void:
	if hotkeys != null:
		hotkeys.clear_held()


# Отмена активных режимов выбора (Esc).
func _cancel_picks() -> void:
	if clipboard_ops != null:
		clipboard_ops.cancel_picks()

func _selected_entity_id() -> String:
	if clipboard_ops != null:
		return clipboard_ops.selected_entity_id()
	return ""

func _copy_model(entity_id: String) -> void:
	if clipboard_ops != null:
		clipboard_ops.copy_model(entity_id)

func _paste_model() -> void:
	if clipboard_ops != null:
		clipboard_ops.paste_model()

func _cut_model(entity_id: String) -> void:
	if clipboard_ops != null:
		clipboard_ops.cut_model(entity_id)

func _delete_model(entity_id: String) -> void:
	if clipboard_ops != null:
		clipboard_ops.delete_model(entity_id)

func _has_model_in_clipboard() -> bool:
	if clipboard_ops != null:
		return clipboard_ops.has_model_in_clipboard()
	return false

func _has_block_in_clipboard() -> bool:
	if clipboard_ops != null:
		return clipboard_ops.has_block_in_clipboard()
	return false

func _selection_ids(primary_id: String) -> Array:
	if clipboard_ops != null:
		return clipboard_ops.selection_ids(primary_id)
	return [primary_id]

func _copy_selection(primary_id: String) -> void:
	if clipboard_ops != null:
		clipboard_ops.copy_selection(primary_id)

func _cut_selection(primary_id: String) -> void:
	if clipboard_ops != null:
		clipboard_ops.cut_selection(primary_id)

func _duplicate_selection(primary_id: String) -> void:
	if clipboard_ops != null:
		clipboard_ops.duplicate_selection(primary_id)

func _duplicate_offset(ids: Array) -> Vector3:
	if clipboard_ops != null:
		return clipboard_ops.duplicate_offset(ids)
	return Vector3(1, 0, 1)

func _remove_selection(primary_id: String) -> void:
	if clipboard_ops != null:
		clipboard_ops.remove_selection(primary_id)

# Блокируем WASD-движение камеры после горячей клавиши Ctrl+буква:
# например, Ctrl+D дублирует блок, а не уводит камеру вправо.
func _lock_camera_wasd():
	if camera_controller and camera_controller.has_method("lock_wasd"):
		# 0.45 с: при серии нажатий Ctrl+D пауза перекрывается и камера
		# не успевает поехать между ними.
		camera_controller.lock_wasd(0.45)

# F: плавная фокусировка камеры на выделенном объекте (блок/модель/группа).
# Центр и дистанция считаются по общему AABB выделенных блоков.
func _focus_camera_on_selection():
	if camera_controller == null or not camera_controller.has_method("focus_on_target"):
		return
	var conn = _ensure_connector()
	if conn == null or model_ops == null:
		return
	var gm = _get_game_main()
	if gm == null:
		return
	var ids: Array = []
	if conn.has_method("get_multi_selection"):
		ids = conn.get_multi_selection()
	if ids.is_empty() and conn.has_method("get_selected_id"):
		var sid := str(conn.get_selected_id())
		if sid != "":
			# Выделена сама сущность Model/Group — берём её блоки-члены
			if gm.has_method("get_entity_member_ids"):
				var members: Array = gm.get_entity_member_ids(sid)
				if not members.is_empty():
					ids = members
				else:
					ids = [sid]
			else:
				ids = [sid]
	if ids.is_empty():
		return
	# Габариты всех блоков считает model_ops — та же логика, что для дубликата
	var box: AABB = model_ops.blocks_aabb(ids)
	if box.size == Vector3.ZERO:
		return
	var distance := clampf(box.size.length() * 1.2 + 2.0, 4.0, 40.0)
	camera_controller.focus_on_target(box.get_center(), distance)


# ПОВОРОТ ВЫДЕЛЕНИЯ НА УГОЛ (горячие клавиши Ctrl+R / Ctrl+T).
#
# deg_x/deg_y/deg_z — приращение в ГРАДУСАХ по мировым осям.
#
# Поворот выполняет GameMain.rotate_entity: он пересчитывает базис блоков
# вокруг общего центра и СОХРАНЯЕТ МАСШТАБ (без этого модель «раздувалась»
# при повороте — это уже было отдельным багом).
#
# entity_id передаём пустым: тогда центр вращения считается по габаритам
# переданных позиций из from_pos, а не по текущей сцене.
func _rotate_selection_by(ids: Array, deg_x: float, deg_y: float, deg_z: float) -> void:
	var gm = _get_game_main()
	if gm == null or not gm.has_method("rotate_entity"):
		return
	if ids.is_empty():
		return
	# ТОЧКА ОТМЕНЫ до поворота по хоткею
	_push_undo("rotate-key")
	# Снимок текущего состояния ДО поворота.
	#
	# ВАЖНО: from_rot хранит ЭЙЛЕРОВЫ УГЛЫ (Vector3), а не Basis.
	# GameMain.rotate_entity вызывает Basis.from_euler(from_rot[bid]) —
	# передача туда Basis давала ошибку «Trying to assign value of type
	# 'Basis' to a variable of type 'Vector3'».
	var from_rot := {}
	var from_pos := {}
	var from_scale := {}
	for raw in ids:
		var bid := str(raw)
		var b = gm.get_block_by_id(bid) if gm.has_method("get_block_by_id") else null
		if b == null or not is_instance_valid(b):
			continue
		from_rot[bid] = b.rotation
		from_pos[bid] = b.global_position
		from_scale[bid] = b.scale
	if from_pos.is_empty():
		return
	# Применяем поворот по каждой ненулевой оси отдельным вызовом —
	# rotate_entity принимает ОДНУ ось (Vector3).
	if absf(deg_x) > 0.001:
		gm.rotate_entity("", Vector3.RIGHT, deg_to_rad(deg_x),
				from_rot, from_pos, from_scale)
		_refresh_rotation_snapshot(gm, ids, from_rot, from_pos, from_scale)
	if absf(deg_y) > 0.001:
		gm.rotate_entity("", Vector3.UP, deg_to_rad(deg_y),
				from_rot, from_pos, from_scale)
		_refresh_rotation_snapshot(gm, ids, from_rot, from_pos, from_scale)
	if absf(deg_z) > 0.001:
		gm.rotate_entity("", Vector3.BACK, deg_to_rad(deg_z),
				from_rot, from_pos, from_scale)
	_finish_undo()
	_update_explorer_blocks()
	print("🔄 Rotated selection by (", deg_x, ", ", deg_y, ", ", deg_z, ")°")


# Обновляет снимок позиций/поворотов после промежуточного поворота,
# чтобы следующий вызов rotate_entity (по другой оси) считал от нового
# состояния, а не от исходного.
func _refresh_rotation_snapshot(gm, ids: Array, from_rot: Dictionary,
		from_pos: Dictionary, from_scale: Dictionary) -> void:
	for raw in ids:
		var bid := str(raw)
		var b = gm.get_block_by_id(bid) if gm.has_method("get_block_by_id") else null
		if b == null or not is_instance_valid(b):
			continue
		from_rot[bid] = b.rotation
		from_pos[bid] = b.global_position
		from_scale[bid] = b.scale


func _is_over_viewport() -> bool:
	if viewport_interaction != null:
		return viewport_interaction.is_over_viewport()
	return false

func _node_has_block_id(node: Node) -> bool:
	if viewport_interaction != null:
		return viewport_interaction.node_has_block_id(node)
	return false

func _find_block_in_parent_chain(node: Node) -> MeshInstance3D:
	if viewport_interaction != null:
		return viewport_interaction.find_block_in_parent_chain(node)
	return null

func _handle_viewport_press(event: InputEvent) -> void:
	if viewport_interaction != null:
		viewport_interaction.handle_viewport_press(event)

func _focus_explorer_on_block(collider: Node) -> void:
	if viewport_interaction != null:
		viewport_interaction.focus_explorer_on_block(collider)

func _block_id_from_node(node: Node) -> String:
	if viewport_interaction != null:
		return viewport_interaction.block_id_from_node(node)
	return ""

func _handle_viewport_release(event: InputEvent) -> void:
	if viewport_interaction != null:
		viewport_interaction.handle_viewport_release(event)

func _begin_marquee(window_pos: Vector2) -> void:
	if viewport_interaction != null:
		viewport_interaction.begin_marquee(window_pos)

func _update_marquee(event: InputEventMouseMotion) -> void:
	if viewport_interaction != null:
		viewport_interaction.update_marquee(event)

func _finish_marquee() -> void:
	if viewport_interaction != null:
		viewport_interaction.finish_marquee()

func _window_from_viewport(vp: Vector2) -> Vector2:
	if viewport_interaction != null:
		return viewport_interaction.window_from_viewport(vp)
	return vp

func _toggle_block_in_multi(collider: Node) -> bool:
	if viewport_interaction != null:
		return viewport_interaction.toggle_block_in_multi(collider)
	return false

func _show_viewport_context_menu(event: InputEvent) -> void:
	if viewport_interaction != null:
		viewport_interaction.show_viewport_context_menu(event)

func _viewport_ray_hit(window_pos: Vector2) -> Dictionary:
	if viewport_interaction != null:
		return viewport_interaction.viewport_ray_hit(window_pos)
	return {}

func _on_viewport_menu_pressed(id: int) -> void:
	if viewport_interaction != null:
		viewport_interaction.on_viewport_menu_pressed(id)

func _toggle_select_block(collider: Node) -> bool:
	if viewport_interaction != null:
		return viewport_interaction.toggle_select_block(collider)
	return false

func _viewport_mouse_pos(window_pos: Vector2) -> Vector2:
	if viewport_interaction != null:
		return viewport_interaction.viewport_mouse_pos(window_pos)
	return window_pos

func _start_potential_drag(collider: Node) -> void:
	if viewport_interaction != null:
		viewport_interaction.start_potential_drag(collider)

func _update_drag(event: InputEventMouseMotion) -> void:
	if viewport_interaction != null:
		viewport_interaction.update_drag(event)

func _end_drag() -> void:
	if viewport_interaction != null:
		viewport_interaction.end_drag()

func _sync_dragged_positions() -> void:
	if viewport_interaction != null:
		viewport_interaction.sync_dragged_positions()

func _drag_excluded_rids() -> Array:
	if viewport_interaction != null:
		return viewport_interaction.drag_excluded_rids()
	return []

# Показ свойств текущего выделения в панели (для прямых 3D-кликов)
func _refresh_properties_for_selection():
	_hide_light_gizmo()
	if properties_panel == null:
		return
	var conn = _ensure_connector()
	if conn == null or not conn.has_method("get_selected_id"):
		return
	# МУЛЬТИВЫБОР: панель свойств показывает количество объектов.
	#
	# Проверка ОБЯЗАТЕЛЬНА и стоит до всего остального: ниже панель
	# заполняется свойствами ОДНОГО блока (show_block_props), и при
	# Ctrl+клике во вьюпорте это затирало мультирежим — в Properties
	# отображался один объект, и перемещался тоже один.
	if conn.has_method("get_multi_selection"):
		var multi: Array = conn.get_multi_selection()
		if multi.size() > 1:
			if properties_panel.has_method("_set_multi_mode"):
				properties_panel._set_multi_mode(multi.size())
			return
	var gm = _get_game_main()
	var sid := str(conn.get_selected_id())
	if sid == "":
		return
	# Выделена сущность Model/Group — показываем её свойства
	if gm and gm.has_method("get_entity") and not gm.get_entity(sid).is_empty():
		var e = gm.get_entity(sid)
		var pid := str(e.get("ParentId", ""))
		var pname := ""
		if pid != "" and gm.has_method("get_object_name"):
			pname = gm.get_object_name(pid)
		if properties_panel.has_method("show_entity_props"):
			properties_panel.show_entity_props(sid, str(e.get("Name", "Model")), pname)
		return
	# Рначе — блок (в т.ч. первый член модели при whole-model выделении)
	if conn.has_method("get_selected_block"):
		var sel = conn.get_selected_block()
		if sel and properties_panel.has_method("show_block_props"):
			properties_panel.show_block_props(sel)


# ==================== FPS-СЧЁТЧИК ====================

# Создаёт подпись счётчика кадров в левом верхнем углу вьюпорта.
#
# Узел живёт ПОВЕРХ 3D-вида: SubViewportContainer не нужен, достаточно
# Control-ребёнка той же панели, что и вьюпорт.
func _ensure_fps_label() -> void:
	if tabs_and_windows != null:
		tabs_and_windows.ensure_fps_label()

func _set_fps_counter_visible(enabled: bool) -> void:
	if tabs_and_windows != null:
		tabs_and_windows.set_fps_counter_visible(enabled)

func _update_fps_counter() -> void:
	if tabs_and_windows != null:
		tabs_and_windows.update_fps_counter()


# ЗАКРЫТИЕ ОКНА: сохраняем мир перед выходом, но ТОЛЬКО если он реален.
#
# Сигнал ОС (крестик, Alt+F4) раньше никем не обрабатывался — проект
# закрывался без сохранения. Теперь делаем аккуратное сохранение, но с
# защитой от пустого мира: если блоки не загрузились, файл НЕ трогаем,
# иначе один неудачный старт уничтожил бы все данные.
func _notification(what: int) -> void:
	if what != NOTIFICATION_WM_CLOSE_REQUEST:
		return
	_save_on_close()


func _save_on_close() -> void:
	var gm = _get_game_main()
	if gm == null or not gm.has_method("save_project"):
		return
	# Сохраняем только при непустом мире: save_project сам проверяет
	# блоки в памяти и в файле, но лишний раз убедимся здесь, чтобы в
	# логе было видно, почему сохранение пропущено.
	var n := 0
	if "blocks" in gm and typeof(gm.blocks) == TYPE_ARRAY:
		n = gm.blocks.size()
	if n == 0:
		print("💤 Close: no blocks in scene — saving skipped (файл не тронут)")
		return
	print("💾 Close: saving project with ", n, " blocks")
	gm.save_project()
