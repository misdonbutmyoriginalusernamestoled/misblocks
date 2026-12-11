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
# MisBlocks Studio: аккаунт сайта, публикация и список своих игр
const StudioUIScript = preload("res://StudioUI.gd")
# Team Create: совместное редактирование мира по коду сессии
const TeamCreateUI = preload("res://TeamCreate.gd")
# AssetBox: библиотека готовых .mbmodel-объектов из MisCreate
const AssetBoxUI = preload("res://AssetBox.gd")
const CurveMakerUI = preload("res://CurveMaker.gd")
const UIScaleUtil = preload("res://UIScale.gd")
# Единицы измерения (см/м/мм/футы) для меток и поля Snap
const Units = preload("res://Units.gd")
# Глобальные настройки редактора (FPS-счётчик и прочее)
const Settings = preload("res://Settings.gd")
# История изменений мира для Ctrl+Z / Ctrl+Y
const UndoHistory = preload("res://UndoHistory.gd")
# Плавный цикл дня и ночи (двигает время суток, свет обновляет Connector)
const DayCycleScript = preload("res://DayCycle.gd")

# Формы, доступные через стрелочку рядом с "Add Cube" (порядок = id в меню).
# Capsule убрана из меню добавления; старые проекты с Capsule по-прежнему
# загружаются (см. BlockShapes.create_mesh).
const ADD_SHAPES = ["Cube", "Sphere", "Cylinder", "Wedge", "Torus", "SpawnBlock", "SeatBlock", "Sculpture"]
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
# Картинка из библиотеки MisCreate (AssetID astid:<число>)
const AE_DECAL = 207
const AE_PHYSICSMOVE = 208
const AE_WELD = 209
const AE_VALUE = 210
const AE_TOUCH = 211
const AE_UNION = 220
const AE_NEGATE = 221
const AE_SEPARATE = 222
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
const VCTX_DECAL = 207
const VCTX_PHYSICSMOVE = 208
const VCTX_WELD = 209
const VCTX_TOUCH = 211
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
# MisBlocks Studio (аккаунт, публикация, список игр)
var studio_ui: Control = null
var team_create: Control = null
var asset_box: Control = null
var curve_maker: Control = null
# Всплывающее уведомление (например, «Project saved to the server»).
var _toast_panel: PanelContainer = null
var _toast_label: Label = null
var _toast_tween: Tween = null
# Custom accessory publishing (Cosmetics menu).
var _publish_accessory_dialog: AcceptDialog = null
var _publish_accessory_name: LineEdit = null
var _publish_accessory_category: OptionButton = null
var _publish_accessory_status: Label = null
var _publish_accessory_btn: Button = null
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
# Проверка аварийного бэкапа выполняется один раз за запуск редактора.
var _recovery_checked := false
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
# true, когда гость Team Create с правом View: редактор только смотрит мир.
var team_view_only := false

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

func _ready():
	# Вложенный экземпляр EditorUI (внутри World.tscn, живёт в SubViewport)
	# не должен строить интерфейс — пропускаем его по viewport, а не по
	# статике (иначе после возврата из игры редактор не пересоздаётся).
	if get_viewport() != get_tree().root:
		return
	
	ProjectSignals.project_loaded.connect(_on_project_loaded)
	ProjectSignals.project_saved.connect(_on_project_saved)
	# Discord Rich Presence для студии: только в собранном приложении,
	# не в запуске из Godot. Имя проекта обновится в _on_project_loaded.
	var presence = get_node_or_null("/root/DiscordPresence")
	if presence != null and presence.has_method("start_studio"):
		presence.start_studio()
		presence.set_studio("")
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
	
	# Менеджер вкладок создаётся ДО _create_tabs(): иначе кнопки вкладок
	# некому было бы построить и таб-бар оставался пустым.
	tabs_and_windows = EditorTabsAndWindows.new(self)
	
	_create_menus()
	_create_actions()
	_create_tabs()
	_create_3d_viewport()
	_create_explorer()
	_create_console()
	_setup_crash_guard()
	undo_manager = EditorUndoManager.new(self)
	transform_bar = EditorTransformBar.new(self)
	clipboard_ops = EditorClipboardOps.new(self)
	viewport_interaction = EditorViewportInteraction.new(self)
	# Вынесенные модули: хоткеи и операции над выделением/моделями.
	# Инициализируем ПОСЛЕ создания UI, чтобы им были доступны панели.
	model_ops = EditorModelOps.new()
	model_ops.init(self)
	hotkeys = EditorHotkeys.new()
	hotkeys.init(self)
	# ST Studio: отдельный модуль, чтобы огромный EditorUIBuilder не рос
	# ещё и на сетевую часть. Окно создаётся скрытым и открывается из меню.
	studio_ui = StudioUIScript.new()
	studio_ui.name = "StudioUI"
	add_child(studio_ui)
	studio_ui.init(self)
	studio_ui.server_save_finished.connect(_show_toast)
	studio_ui.account_changed.connect(_on_studio_account_changed)
	if menu_manager != null:
		var logged: bool = studio_ui.api != null and studio_ui.api.is_logged_in()
		var account_name := str(studio_ui.api.username) if studio_ui.api != null else ""
		menu_manager.update_account_button(logged, account_name)
	print("🧪 StudioUI ready=", studio_ui, " valid=", is_instance_valid(studio_ui), " in_tree=", studio_ui.is_inside_tree())
	# Team Create: отдельное окно, но использует тот же аккаунт Studio.
	team_create = TeamCreateUI.new()
	team_create.name = "TeamCreate"
	add_child(team_create)
	team_create.init(self)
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
	# FPS-счётчик: восстанавливаем выбор из настроек прошлого запуска
	_set_fps_counter_visible(Settings.get_fps_counter())
	# ВОЗВРАТ ИЗ ПЛЕЙТЕСТА: восстанавливаем мир, который GameRoot передал
	# при выходе. Без этого редактор грузил проект с диска заново, и все
	# несохранённые изменения (блоки, модели, компоненты) ПРОПАДАЛИ —
	# после Play мир выглядел так, будто игру не запускали.
	_restore_pending_world.call_deferred()
	# Масштаб UI — после построения всех панелей.
	_apply_ui_scale_to_ui.call_deferred()
	# Диагностический скриншот в реальном разрешении рендера.
	for _arg in OS.get_cmdline_args():
		if _arg.begins_with("--screenshot="):
			call_deferred("_debug_screenshot", _arg.substr("--screenshot=".length()))
			break


func _debug_screenshot(path: String) -> void:
	await get_tree().create_timer(1.5).timeout
	print("📸 Shot state: window=", DisplayServer.window_get_size(),
			" viewport=", get_viewport().size,
			" content=", get_window().content_scale_factor,
			" cs_size=", get_window().content_scale_size,
			" final=", get_viewport().get_final_transform().get_scale(),
			" mode=", DisplayServer.window_get_mode(),
			" 3d=", get_viewport().scaling_3d_scale)
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("📸 Screenshot: ", path, " ", img.get_size())
	var scr := DisplayServer.window_get_current_screen()
	print("📸 Screen state: screen=", DisplayServer.screen_get_size(scr),
			" usable=", DisplayServer.screen_get_usable_rect(scr),
			" scale=", DisplayServer.screen_get_scale(scr),
			" dpi=", DisplayServer.screen_get_dpi(scr),
			" win_ds=", DisplayServer.window_get_size(),
			" win=", get_window().size,
			" viewport=", get_viewport().size)
	if viewport_ref != null and viewport_container != null:
		print("📸 3D sizes: sub=", viewport_ref.size,
				" container=", viewport_container.size,
				" container_global=", viewport_container.get_global_rect().size,
				" root=", get_viewport().size,
				" final=", get_viewport().get_final_transform().get_scale(),
				" screen_xf=", get_viewport().get_screen_transform().get_scale(),
				" win=", DisplayServer.window_get_size(),
				" content=", get_window().content_scale_factor)
	get_tree().quit()


func _apply_ui_scale_to_ui() -> void:
	var s := Settings.get_ui_content_scale()
	if layout != null and layout.has_method("apply_ui_scale"):
		layout.apply_ui_scale(s)
	UIScaleUtil.apply(self, s)
	UIScaleUtil.apply_windows(get_tree().root, s)
	if not get_tree().node_added.is_connected(_on_ui_window_added):
		get_tree().node_added.connect(_on_ui_window_added)
	# Explorer/Properties создаются отложенно — повторяем после кадра.
	await get_tree().process_frame
	await get_tree().process_frame
	s = Settings.get_ui_content_scale()
	if layout != null and layout.has_method("apply_ui_scale"):
		layout.apply_ui_scale(s)
	UIScaleUtil.apply(self, s)
	UIScaleUtil.apply_windows(get_tree().root, s)


func _on_ui_window_added(node: Node) -> void:
	if node is Window and node.get_parent() != null and not node is PopupMenu:
		_scale_new_window(node as Window)


func _scale_new_window(win: Window) -> void:
	await get_tree().process_frame
	if is_instance_valid(win):
		UIScaleUtil.apply_single_window(win, Settings.get_ui_content_scale())


func apply_ui_theme() -> void:
	var s := Settings.get_ui_content_scale()
	if layout != null and layout.has_method("apply_ui_scale"):
		layout.apply_ui_scale(s)
	UIScaleUtil.apply(self, s)
	UIScaleUtil.apply_windows(get_tree().root, s)
	if my_explorer != null and is_instance_valid(my_explorer) and my_explorer.has_method("refresh_theme"):
		my_explorer.refresh_theme()
	if script_editor != null and is_instance_valid(script_editor) and script_editor.has_method("refresh_theme"):
		script_editor.refresh_theme()
	_show_toast("Theme: " + Settings.get_editor_theme())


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
	WorldBuilder.pending_editor_snapshot = {}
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
	#
	# НЕ проверяем my_explorer здесь: во время восстановления он ещё null
	# (см. _refresh_explorer_after_restore_later), и проверка съедала вызов.
	_refresh_explorer_after_restore_later()


# ОДНА перестройка дерева после возврата из Play: синхронизируем блоки,
# сущности и скрипты из GameMain и строим дерево один раз.
func _refresh_explorer_after_restore() -> void:
	if my_explorer == null:
		return
	var gm: Object = _get_game_main()
	if gm == null:
		return
	var live_blocks: Array = []
	if typeof(gm.blocks) == TYPE_ARRAY:
		live_blocks = gm.blocks
	if live_blocks.is_empty():
		var conn = _ensure_connector()
		if conn != null and conn.has_method("get_blocks"):
			live_blocks = conn.get_blocks()
	my_explorer.blocks = live_blocks
	if gm.has_method("get_entities"):
		my_explorer.entities = gm.get_entities()
	if gm.has_method("get_scripts"):
		my_explorer.scripts = gm.get_scripts()
	print("🌳 Explorer restore refresh: blocks=", live_blocks.size(),
			" entities=", my_explorer.entities.size(),
			" scripts=", my_explorer.scripts.size())
	# update_blocks() пересобирает дерево целиком, используя все три поля.
	my_explorer.update_blocks(live_blocks)


# ЖДЁМ СОЗДАНИЯ ДЕРЕВА.
#
# _create_explorer() — корутина: внутри неё есть await process_frame, и
# my_explorer присваивается только ПОСЛЕ этого кадра. _restore_pending_world
# вызывается отложенно, но всё равно может выполниться раньше, чем дерево
# появится. Тогда любое обновление Explorer молча пропускается (my_explorer
# == null), и дочерние объекты видны только после создания нового объекта.
func _refresh_explorer_after_restore_later() -> void:
	while my_explorer == null:
		await get_tree().process_frame
	_refresh_explorer_after_restore()
	# Второй проход: данные мира к этому моменту гарантированно загружены.
	await get_tree().process_frame
	_refresh_explorer_after_restore()


# Кадровый цикл редактора. Нужен для счётчика кадров: он обновляется
# каждый кадр, поэтому цифры «живые», а не застывшие на старте.
func _process(_delta):
	_update_fps_counter()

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
	# ОСВЕЩЕНИЕ ПРОЕКТА (раздел Lighting): без этого плейтест всегда
	# стартовал с дефолтным временем суток, а выставленное в редакторе
	# время не доходило до игры.
	var lighting_data: Dictionary = {}
	if conn != null and conn.has_method("get_time_of_day"):
		lighting_data["time"] = clampf(float(conn.get_time_of_day()), 0.0, 24.0)
	WorldBuilder.pending_world_lighting = lighting_data
	# Путь проекта нужен игре для поиска звуков рядом с .mbproj
	if gm and gm.has_method("get_project_path"):
		project_path = str(gm.get_project_path())
	WorldBuilder.pending_project_path = project_path
	# СНИМОК ДО ПЛЕЙТЕСТА: именно его вернём в редактор. Живой мир игры
	# (упавшие блоки, снятый Anchor, отработавшие скрипты) для возврата
	# не годится — пользователь ожидает увидеть то же, что было до Play.
	WorldBuilder.pending_editor_snapshot = {
		"blocks": blocks_data.duplicate(true),
		"scripts": scripts_data.duplicate(true),
		"entities": entities_data.duplicate(true),
		"lighting": lighting_data.duplicate(true),
		"project_path": project_path,
	}
	print("🎮 Play: carrying ", blocks_data.size(), " blocks, ",
			scripts_data.size(), " scripts, ", entities_data.size(),
			" entities to game scene")
	# ===== ПЛЕЙТЕСТ = ОТДЕЛЬНЫЙ КЛИЕНТ =====
	#
	# По Play редактор больше не переключает собственную сцену: он пишет
	# текущий мир в JSON и запускает standalone-клиент MisBlocksClient с
	# флагом --world=<файл>. Редактор остаётся открытым, а игрок получает
	# настоящее клиентское окно. Если клиент не найден (запуск из исходников
	# без сборки), остаётся старый режим — Game.tscn внутри редактора.
	var world_path := ProjectSettings.globalize_path("user://playtest_world.json")
	var payload := {
		"meta": {"name": "Play session"},
		"blocks": blocks_data,
		"scripts": scripts_data,
		"entities": entities_data,
		"lighting": lighting_data,
		"project_path": project_path,
	}
	var f := FileAccess.open(world_path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(payload))
		f.close()
		var client_bin := _find_client_binary()
		if client_bin != "":
			var pid := OS.create_process(client_bin,
					["--client", "--offline", "--world=" + world_path])
			if pid > 0:
				print("🎮 Playtest client launched: ", client_bin, " pid=", pid)
				_console_log("Playtest: launched client (pid " + str(pid) + ")")
				return
			push_warning("Play: failed to launch client: " + client_bin)
	# Фолбэк: старый плейтест внутри редактора.
	# Фолбэк: клиент не найден/не запустился. Вместо встроенного плейтеста
	# сообщаем пользователю — по запросу редактор должен открывать именно
	# клиент, а не старую встроенную сцену.
	_show_toast("MisBlocks Client not found. Install/build MisBlocksClient to play from editor.")
	push_warning("Play: MisBlocksClient not found, embedded playtest disabled")


# ==================== COSMETICS: MANNEQUIN / PUBLISH ====================

func _on_cosmetics_menu_about_to_popup(popup: PopupMenu) -> void:
	var gm = _get_game_main()
	var visible: bool = gm != null and gm.has_method("is_mannequin_visible") and bool(gm.is_mannequin_visible())
	if popup != null:
		popup.set_item_checked(popup.get_item_index(0), visible)

func _on_cosmetics_menu_pressed(id: int) -> void:
	match id:
		0:
			var gm = _get_game_main()
			if gm == null or not gm.has_method("toggle_mannequin"):
				_show_toast("Mannequin is not available in this scene.")
				return
			var on := bool(gm.toggle_mannequin())
			_show_toast("Mannequin on: fit the accessory around the model." if on else "Mannequin hidden.")
		1:
			show_publish_accessory_dialog()

func show_publish_accessory_dialog() -> void:
	if _publish_accessory_dialog == null:
		_publish_accessory_dialog = AcceptDialog.new()
		_publish_accessory_dialog.title = "Publish Accessory"
		_publish_accessory_dialog.ok_button_text = "Submit for moderation"
		_publish_accessory_dialog.dialog_hide_on_ok = false
		_publish_accessory_dialog.min_size = Vector2i(420, 0)
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 8)
		var hint := Label.new()
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.custom_minimum_size = Vector2(400, 0)
		hint.text = "Turn on the mannequin, fit the selected model around its head (or back) and submit. The model is saved relative to the attachment point, so it will sit correctly on every player."
		box.add_child(hint)
		var name_row := HBoxContainer.new()
		var name_label := Label.new()
		name_label.text = "Name"
		name_label.custom_minimum_size = Vector2(90, 0)
		name_row.add_child(name_label)
		_publish_accessory_name = LineEdit.new()
		_publish_accessory_name.placeholder_text = "My hat"
		_publish_accessory_name.max_length = 60
		_publish_accessory_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_row.add_child(_publish_accessory_name)
		box.add_child(name_row)
		var cat_row := HBoxContainer.new()
		var cat_label := Label.new()
		cat_label.text = "Worn on"
		cat_label.custom_minimum_size = Vector2(90, 0)
		cat_row.add_child(cat_label)
		_publish_accessory_category = OptionButton.new()
		_publish_accessory_category.add_item("Hat", 0)
		_publish_accessory_category.add_item("Glasses", 1)
		_publish_accessory_category.add_item("Mask", 2)
		_publish_accessory_category.add_item("Back", 3)
		_publish_accessory_category.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cat_row.add_child(_publish_accessory_category)
		box.add_child(cat_row)
		_publish_accessory_status = Label.new()
		_publish_accessory_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_publish_accessory_status.custom_minimum_size = Vector2(400, 0)
		box.add_child(_publish_accessory_status)
		_publish_accessory_dialog.add_child(box)
		_publish_accessory_dialog.confirmed.connect(_on_publish_accessory_confirmed)
		add_child(_publish_accessory_dialog)
		var api = _studio_api()
		if api != null:
			if not api.cosmetic_submitted.is_connected(_on_accessory_submitted):
				api.cosmetic_submitted.connect(_on_accessory_submitted)
			if not api.cosmetic_submit_failed.is_connected(_on_accessory_submit_failed):
				api.cosmetic_submit_failed.connect(_on_accessory_submit_failed)
	_publish_accessory_name.text = ""
	_publish_accessory_status.text = ""
	_publish_accessory_dialog.popup_centered()

func _studio_api():
	if studio_ui == null or not is_instance_valid(studio_ui):
		return null
	return studio_ui.api

func _on_publish_accessory_confirmed() -> void:
	var gm = _get_game_main()
	var conn = _ensure_connector()
	if gm == null or conn == null:
		_set_publish_status("The editor world is not ready.", true)
		return
	if not gm.has_method("is_mannequin_visible") or not bool(gm.is_mannequin_visible()):
		gm.set_mannequin_visible(true)
		_set_publish_status("Mannequin enabled. Fit the accessory around the model, then submit again.", true)
		return
	var name := _publish_accessory_name.text.strip_edges()
	if name.length() < 2:
		_set_publish_status("Give the accessory a name of at least 2 characters.", true)
		return
	var sel := str(conn.get_selected_id())
	if sel.is_empty():
		_set_publish_status("Select the model you want to publish first.", true)
		return
	var entity_id := sel if not gm.get_entity(sel).is_empty() else str(gm.find_entity_for_block(sel))
	if entity_id.is_empty():
		_set_publish_status("Select a Model entity (not a single block) to publish.", true)
		return
	var categories := ["hat", "glasses", "mask", "back"]
	var category: String = categories[_publish_accessory_category.selected] if _publish_accessory_category.selected >= 0 and _publish_accessory_category.selected < categories.size() else "hat"
	var model: Dictionary = gm.build_accessory_mbmodel(entity_id, category)
	if model.is_empty():
		_set_publish_status("The selected model has no visible blocks.", true)
		return
	var api = _studio_api()
	if api == null or not api.is_logged_in():
		_set_publish_status("Sign in to Studio first (Account menu).", true)
		return
	var safe_name := ""
	for i in name.length():
		var ch := name.unicode_at(i)
		var keep := (ch >= 97 and ch <= 122) or (ch >= 65 and ch <= 90) or (ch >= 48 and ch <= 57)
		safe_name += String.chr(ch) if keep else "_"
		if safe_name.length() >= 40:
			break
	if safe_name.is_empty():
		safe_name = "accessory"
	var dir := "user://cosmetic_upload"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var path := dir.path_join(safe_name + "_" + str(Time.get_ticks_msec()) + ".mbmodel")
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_set_publish_status("Could not write the temporary model file.", true)
		return
	f.store_string(JSON.stringify(model, "\t"))
	f.close()
	_set_publish_status("Uploading for moderation...", false)
	if _publish_accessory_dialog != null:
		_publish_accessory_dialog.get_ok_button().disabled = true
	api.submit_cosmetic("accessory", name, category, path)

func _set_publish_status(text: String, is_error: bool) -> void:
	if _publish_accessory_status == null:
		return
	_publish_accessory_status.text = text
	_publish_accessory_status.add_theme_color_override("font_color",
			Color(0.85, 0.25, 0.2) if is_error else Color(0.35, 0.65, 0.35))

func _on_accessory_submitted(message: String) -> void:
	if _publish_accessory_dialog != null:
		_publish_accessory_dialog.get_ok_button().disabled = false
		_publish_accessory_dialog.hide()
	_show_toast(message)
	_set_publish_status("", false)

func _on_accessory_submit_failed(message: String) -> void:
	if _publish_accessory_dialog != null:
		_publish_accessory_dialog.get_ok_button().disabled = false
	_set_publish_status(message, true)



# Ищем standalone-клиент рядом с редактором/в каталоге установки.
# Возвращает "" если клиент не найден — тогда Play идёт старым путём.
func _find_client_binary() -> String:
	var names := ["MisBlocksClient.x86_64", "MisBlocksClient.exe",
			"MisBlocksClient.bin", "MisBlocksClient"]
	var dirs: Array = []
	var exe := OS.get_executable_path()
	if exe != "":
		var exe_dir := exe.get_base_dir()
		dirs.append(exe_dir)
		# Лаунчер ~/.local/bin/misblocks -> бинарники в ~/.local/share/misblocks
		dirs.append(exe_dir.path_join("../share/misblocks"))
	var home := OS.get_environment("HOME")
	if home != "":
		dirs.append(home.path_join(".local/share/misblocks"))
		dirs.append(home.path_join(".local/bin"))
	# Сначала клиент рядом с редактором (установленная сборка), затем
	# launcher-каталоги. Внутри каталога предпочитаем launcher, а не .bin.
	for d in dirs:
		for n in names:
			var p := str(d).path_join(str(n))
			if FileAccess.file_exists(p):
				return p
	var bin_launcher := home.path_join(".local/bin/misblocks-client") if home != "" else ""
	if bin_launcher != "" and FileAccess.file_exists(bin_launcher):
		return bin_launcher
	return ""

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
	# старте), файл затирался пустым списком блоков, и мир терялся.
	# (Отдельный случай, когда в .mbproj попадало слово CLEAR, был багом
	# highlight-пути — он исправлен в FileInteractions/Connector.)
	#
	# Правило: пустой список НЕ пишем, если в данных проекта или в файле
	# уже есть блоки. Осмысленно очистить мир можно только через
	# File -> New Project, где файл ещё не существует.
	# ====================================================================
	if blocks_data.is_empty() and project_manager:
		var existing := _project_blocks_for_guard()
		if existing > 0:
			print("🛑 SAVE BLOCKED (menu): blocks in scene = 0, but project ",
					"has ", existing, " block(s). The file was NOT overwritten. ",
					"The world is intact. If an empty world is really intended, use ",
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
			# File -> Save Project также кладёт проект на сервер черновиком,
			# не публикуя его. Локальный файл уже записан, поэтому при ошибке
			# сети мир не теряется.
			if studio_ui != null and studio_ui.has_method("save_project_to_server"):
				var ppath := str(project_manager.get_project_path())
				var pname := ppath.get_file().get_basename()
				var pdata = project_manager.current_project_data
				if pdata is Dictionary:
					var meta_name := str((pdata as Dictionary).get("meta", {}).get("name", ""))
					if not meta_name.is_empty():
						pname = meta_name
				studio_ui.save_project_to_server(pname, ppath)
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


# Небольшое всплывающее уведомление внизу экрана. Нужно для Save Project:
# сохранение на сервер идёт фоном, и без сообщения непонятно, сработало ли.
func _show_toast(message: String, ok: bool = true) -> void:
	if _toast_panel == null:
		_toast_panel = PanelContainer.new()
		_toast_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
		_toast_panel.offset_left = -280
		_toast_panel.offset_right = 280
		_toast_panel.offset_top = -104
		_toast_panel.offset_bottom = -36
		_toast_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_toast_panel.add_theme_stylebox_override("panel", Stylesheet.popup_window_style())
		_toast_label = Label.new()
		_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_toast_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_toast_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_toast_label.add_theme_font_size_override("font_size", 12)
		_toast_panel.add_child(_toast_label)
		add_child(_toast_panel)
	_toast_panel.visible = true
	_toast_panel.modulate.a = 1.0
	_toast_label.text = message
	_toast_label.add_theme_color_override("font_color",
			Color(0.55, 0.88, 0.6) if ok else Color(0.95, 0.5, 0.45))
	if _toast_tween != null and _toast_tween.is_valid():
		_toast_tween.kill()
	_toast_tween = create_tween()
	_toast_tween.tween_interval(2.8)
	_toast_tween.tween_property(_toast_panel, "modulate:a", 0.0, 0.5)
	_toast_tween.tween_callback(func():
		if _toast_panel != null:
			_toast_panel.visible = false)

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

# ==================== STUDIO: АККАУНТ И ПУБЛИКАЦИЯ ====================

# Пункты меню Studio (EditorMenu.create_menus).
func _on_studio_account_changed(logged: bool, username: String) -> void:
	if menu_manager != null:
		menu_manager.update_account_button(logged, username)

func open_studio() -> void:
	print("🗔 Studio open requested ui=", studio_ui, " valid=", is_instance_valid(studio_ui))
	if studio_ui == null:
		return
	studio_ui.call_deferred("open")

func _on_studio_menu_pressed(id: int) -> void:
	print("🗔 Studio menu id=", id, " ui=", studio_ui, " valid=", is_instance_valid(studio_ui))
	if studio_ui == null:
		return
	match id:
		0, 4:
			open_studio()
		1:
			if is_team_guest():
				studio_ui.call_deferred("open")
				studio_ui.call_deferred("_set_games_status", "Only the owner can publish this Team Create world.", true)
				return
			studio_ui.call_deferred("open")
			studio_ui.call_deferred("_open_publish")
		2:
			studio_ui.call_deferred("open")
			studio_ui.call_deferred("_open_new_game")
		3:
			OS.shell_open(studio_ui.api.site_url if studio_ui.api != null else "https://misblocks.ru")

func _on_team_menu_pressed(_id: int) -> void:
	if team_create != null and is_instance_valid(team_create):
		team_create.open()

func is_team_guest() -> bool:
	return team_create != null and is_instance_valid(team_create) \
			and team_create.has_method("is_guest") and bool(team_create.is_guest())

func set_team_view_only(value: bool) -> void:
	team_view_only = value
	if viewport_interaction != null: 
		viewport_interaction.team_view_only = value

# Собирает текущий мир в формат .mbproj — без записи на диск. Нужен для
# публикации: на сайт уходит ровно то, что видно в редакторе, включая
# несохранённые изменения.
func collect_project_data() -> Dictionary:
	var conn = _ensure_connector()
	var blocks_data: Array = []
	var scripts_data: Array = []
	var entities_data: Array = []
	var gm: Object = null
	if conn and conn.has_method("get_game_main"):
		gm = conn.get_game_main()
		if gm and gm.has_method("get_all_blocks_data"):
			blocks_data = gm.get_all_blocks_data()
		if gm and gm.has_method("get_scripts"):
			scripts_data = gm.get_scripts()
		if gm and gm.has_method("get_entities"):
			entities_data = gm.get_entities()
	if blocks_data.is_empty() and conn and conn.has_method("collect_blocks_from_scene"):
		blocks_data = conn.collect_blocks_from_scene()
	var sky_data: Dictionary = {}
	if conn and conn.has_method("collect_sky_data"):
		sky_data = conn.collect_sky_data()
	var lighting: Dictionary = {}
	if conn and conn.has_method("get_time_of_day"):
		lighting["time"] = clampf(float(conn.get_time_of_day()), 0.0, 24.0)
	var project_name := "My Game"
	if project_manager != null:
		var data = project_manager.current_project_data
		if data is Dictionary:
			project_name = str(data.get("meta", {}).get("name", project_name))
		if project_name == "My Game" and project_manager.get_project_path() != "":
			project_name = project_manager.get_project_path().get_file().get_basename()
	return {
		"meta": {
			"name": project_name,
			"format": 2,
			"created": Time.get_datetime_string_from_system(),
			"modified": Time.get_datetime_string_from_system(),
		},
		"sky": sky_data if not sky_data.is_empty() else ProjectManager.DEFAULT_SKY,
		"lighting": lighting if not lighting.is_empty() else ProjectManager.DEFAULT_LIGHTING,
		"blocks": blocks_data,
		"entities": entities_data,
		"scripts": scripts_data,
	}

# Снимок 3D-вьюпорта для обложки/иконки игры. Пишет PNG по указанному пути.
# Вызывается из StudioUI после скрытия окна студии, чтобы её интерфейс не
# попал в кадр.
func capture_studio_cover(path: String) -> void:
	if viewport_ref == null or not is_instance_valid(viewport_ref):
		return
	await RenderingServer.frame_post_draw
	var image := viewport_ref.get_texture().get_image()
	if image == null or image.is_empty():
		return
	var max_side := 1000
	if maxi(image.get_width(), image.get_height()) > max_side:
		var scale := float(max_side) / float(maxi(image.get_width(), image.get_height()))
		var target := Vector2i(maxi(1, int(image.get_width() * scale)),
				maxi(1, int(image.get_height() * scale)))
		image.resize(target.x, target.y, Image.INTERPOLATE_LANCZOS)
	var dir := path.get_base_dir()
	if not dir.is_empty():
		DirAccess.make_dir_recursive_absolute(dir)
	image.save_png(path)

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

# Применяет настройку теней ко всем солнцам редактора. Вызывается из окна
# Settings при переключении чекбокса Shadows.
func _apply_shadows_enabled(enabled: bool) -> void:
	for n in get_tree().root.find_children("*", "DirectionalLight3D", true, false):
		if n is DirectionalLight3D:
			(n as DirectionalLight3D).shadow_enabled = enabled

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
	
	# Координаты дизайнерские: масштаб добавляет движок (content_scale_factor).
	var _uis := 1.0
	var explorer_search := LineEdit.new()
	explorer_search.name = "ExplorerSearchEdit"
	explorer_search.placeholder_text = "Search explorer..."
	explorer_search.clear_button_enabled = true
	explorer_search.set_meta("is_rename_field", true)
	explorer_search.anchor_left = 0.0
	explorer_search.anchor_top = 0.0
	explorer_search.anchor_right = 1.0
	explorer_search.offset_top = 28.0 * _uis
	explorer_search.offset_left = 5.0 * _uis
	explorer_search.offset_right = -5.0 * _uis
	explorer_search.offset_bottom = 52.0 * _uis
	explorer_search.add_theme_stylebox_override("normal", Stylesheet.line_edit_normal())
	explorer_search.add_theme_stylebox_override("focus", Stylesheet.line_edit_focus())
	explorer_search.add_theme_color_override("font_color", Stylesheet.BUTTON_TEXT)
	explorer_panel.add_child(explorer_search)

	my_explorer = SceneExplorer.new()
	my_explorer.anchor_left = 0.0
	my_explorer.anchor_top = 0.0
	my_explorer.anchor_right = 1.0
	my_explorer.anchor_bottom = 1.0
	my_explorer.offset_top = 56.0 * _uis
	my_explorer.offset_left = 5.0 * _uis
	my_explorer.offset_right = -5.0 * _uis
	my_explorer.offset_bottom = -5.0 * _uis
	explorer_search.text_changed.connect(my_explorer.set_search_query)
	
	my_explorer.block_selected.connect(_on_block_selected)
	my_explorer.block_copy_requested.connect(_on_block_copy)
	my_explorer.block_cut_requested.connect(_on_block_cut)
	my_explorer.block_paste_requested.connect(_on_block_paste)
	my_explorer.block_duplicate_requested.connect(_on_block_duplicate)
	my_explorer.block_rename_requested.connect(_show_rename_dialog)
	my_explorer.block_remove_requested.connect(_on_block_remove)
	my_explorer.object_save_json_requested.connect(_on_object_save_json)
	my_explorer.block_add_requested.connect(_on_block_add_from_explorer)
	
	explorer_panel.add_child(my_explorer)
	
	print("SceneExplorer created with block_selected signal")
	
	if connector_ref and connector_ref.has_method("set_explorer"):
		connector_ref.set_explorer(my_explorer)
		print("✅ Explorer passed to Connector")
		# Если проект загрузился ДО создания дерева (запуск с .mbproj в
		# аргументах / двойной клик по файлу), GameMain уже содержит модели и
		# скрипты. Раньше сюда передавались только блоки, и в Explorer не было
		# ни одной модели — их приходилось переоткрывать через File → Open.
		var gm_early = _get_game_main()
		if gm_early != null:
			if gm_early.has_method("get_entities"):
				my_explorer.entities = gm_early.get_entities()
			if gm_early.has_method("get_scripts"):
				my_explorer.scripts = gm_early.get_scripts()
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
	# Explorer/Properties создаются после первого прохода UIScale — применяем
	# масштаб ещё раз, чтобы дерево и поля были того же размера, что тулбар.
	UIScaleUtil.apply(self, Settings.get_ui_content_scale())

	# Панель редактирования скриптов MisLua (в плавающей нижней панели)
	my_explorer.script_selected.connect(_on_script_selected)
	my_explorer.script_new_requested.connect(_on_script_new)
	my_explorer.script_rename_inline_requested.connect(_on_script_rename_inline)
	my_explorer.script_delete_requested.connect(_on_script_delete)
	my_explorer.script_copy_requested.connect(_on_script_copy)
	my_explorer.script_paste_requested.connect(_on_script_paste)
	my_explorer.script_cut_requested.connect(_on_script_cut)
	my_explorer.script_duplicate_requested.connect(_on_script_duplicate)
	# Сущности Model/Group + инлайн-ренейм
	my_explorer.entity_add_requested.connect(_on_entity_add)
	my_explorer.entity_selected.connect(_on_entity_selected)
	# Раздел Lighting (глобальное освещение)
	my_explorer.lighting_selected.connect(_on_lighting_selected)
	my_explorer.entity_remove_requested.connect(_on_entity_remove)
	my_explorer.entity_duplicate_requested.connect(_on_entity_duplicate)
	my_explorer.entity_export_requested.connect(_on_entity_export_mbmodel)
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
	# Режимы Pick (родитель / PrimaryPart / Weld): клик по объекту
	# завершает выбор и НЕ меняет обычное выделение.
	if _handle_pick_target(block_id):
		return
	var conn = _ensure_connector()
	if conn and conn.has_method("select_block"):
		# ВАЖНО: клик по блоку в Explorer всегда выбирает именно этот блок.
		# Whole Model влияет только на клики во вьюпорте; иначе дочерние
		# объекты модели нельзя было выделить и отредактировать отдельно.
		conn.select_block(block_id, false)
		# Отложенный дубль: если сигнал пришёл во время перестройки дерева
		# Explorer, обводка в 3D всё равно появится после её завершения.
		# Только highlight — select_block.call_deferred перебивал бы новый выбор.
		if conn.has_method("highlight_blocks"):
			conn.highlight_blocks.call_deferred([block_id])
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
	var needs_parent := ["Light", "Sound", "TextLabel", "ClickDetector", "TouchDetector", "Decal", "PhysicsMove", "Weld", "Value"]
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
	my_explorer.update_entities(ents)

func _refresh_after_world_change(focus_id: String = "", chunked: bool = false) -> void:
	if my_explorer == null:
		return
	var gm = _get_game_main()
	var conn = _ensure_connector()
	var ents: Array = gm.get_entities() if gm != null and gm.has_method("get_entities") else []
	var scrs: Array = gm.get_scripts() if gm != null and gm.has_method("get_scripts") else []
	var blocks: Array = conn.get_blocks() if conn != null and conn.has_method("get_blocks") else []
	if chunked and my_explorer.has_method("update_all_chunked"):
		my_explorer.update_all_chunked(ents, scrs, blocks,
				Callable(self, "_on_chunked_refresh_done").bind(focus_id, gm))
		return
	if my_explorer.has_method("update_all"):
		my_explorer.update_all(ents, scrs, blocks)
	else:
		my_explorer.update_entities(ents)
		my_explorer.update_scripts(scrs)
		my_explorer.update_blocks(blocks)
	if focus_id != "" and gm != null and gm.has_method("get_entity"):
		if not (gm.get_entity(focus_id) as Dictionary).is_empty():
			_on_entity_selected(focus_id)

func _on_chunked_refresh_done(focus_id: String, gm) -> void:
	if focus_id == "" or gm == null or not gm.has_method("get_entity"):
		return
	if not (gm.get_entity(focus_id) as Dictionary).is_empty():
		var t := Time.get_ticks_msec()
		_on_entity_selected(focus_id)
		print("[PERF] EditorUIBuilder: entity_select_after_import_ms=", Time.get_ticks_msec() - t)

func _on_entity_selected(entity_id: String):
	_hide_light_gizmo()
	print("🧩 Entity selected: ", entity_id)
	# Режимы Pick (родитель / PrimaryPart / Weld): клик по сущности
	# завершает выбор и НЕ меняет обычное выделение.
	if _handle_pick_target(entity_id):
		return
	var conn = _ensure_connector()
	if conn == null:
		return
	var gm = _get_game_main()
	# Тип сущности нужен ДО выделения: компоненты (TextLabel/Decal/…) не
	# имеют блоков-членов, и старый путь select_block_ids([]) снимал выбор,
	# оставляя компонент без рамки и без горячих клавиш.
	var component_types := ["Light", "Sound", "TextLabel", "ClickDetector", "TouchDetector", "Decal", "PhysicsMove", "Weld", "Value"]
	var probe: Dictionary = {}
	if gm and gm.has_method("get_entity"):
		probe = gm.get_entity(entity_id)
	var is_component := not probe.is_empty() \
			and component_types.has(str(probe.get("Type", "")))
	var member_ids: Array = []
	if gm and gm.has_method("get_entity_member_ids"):
		member_ids = gm.get_entity_member_ids(entity_id)
	if is_component:
		# Рамка компонента + снятие выделения блока: иначе Delete/Ctrl+C
		# продолжали работать со старым блоком, а не с компонентом.
		if conn.has_method("select_entity_outline"):
			conn.select_entity_outline(entity_id)
		elif conn.has_method("set_selected_id"):
			conn.set_selected_id(entity_id)
	elif conn.has_method("select_block_ids"):
		# sync_explorer = false: выделяем блоки модели в 3D, но НЕ заменяем
		# ими строку модели в Explorer. Раньше select_block_ids() выбирал
		# строки всех дочерних блоков, из-за чего Delete/Ctrl+D и Curve
		# работали с блоками вместо модели (модель «не удалялась»).
		conn.select_block_ids(member_ids, false)
		# Отложенный дубль убран: он повторно строил обводку и ручки для
		# ВСЕЙ модели. На сложной модели это удваивало нагрузку и могло
		# подвесить редактор.
	else:
		conn.set_selected_id(entity_id)
	# Программный выбор модели (из меню/контекста) должен показать её строку
	# в Explorer. Выбор из самого дерева трогать нельзя — там уже стоит она.
	if my_explorer != null and my_explorer.has_method("focus_object"):
		var from_tree := false
		if my_explorer.has_method("came_from_explorer_click"):
			from_tree = bool(my_explorer.came_from_explorer_click())
		if not from_tree:
			my_explorer.focus_object(entity_id, false)
	# Компонент (Light/Sound/TextLabel/ClickDetector): не запоминается как
	# кандидат в родители — показывает свои свойства в панели.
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
				"TouchDetector":
					# У TouchDetector нет настроек кроме имени/родителя:
					# показываем обычную карточку сущности.
					if properties_panel and properties_panel.has_method("show_entity_props"):
						var parent_name := str(ge2.get("ParentId", ""))
						if gm and gm.has_method("get_entity"):
							var pe: Dictionary = gm.get_entity(parent_name)
							if not pe.is_empty():
								parent_name = str(pe.get("Name", parent_name))
						properties_panel.show_entity_props(entity_id,
								str(ge2.get("Name", "TouchDetector")), parent_name)
					return
				"Decal":
					if properties_panel and properties_panel.has_method("show_decal_props"):
						properties_panel.show_decal_props(entity_id, ge2)
					return
				"PhysicsMove":
					if properties_panel and properties_panel.has_method("show_physicsmove_props"):
						properties_panel.show_physicsmove_props(entity_id, ge2)
					return
				"Weld":
					if properties_panel and properties_panel.has_method("show_weld_props"):
						properties_panel.show_weld_props(entity_id, ge2)
					return
				"Value":
					if properties_panel and properties_panel.has_method("show_value_props"):
						properties_panel.show_value_props(entity_id, ge2)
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
	if gm and gm.has_method("delete_entity"):
		# Remove в контекстном меню Explorer ДОЛЖЕН быть отменяемым.
		# Раньше здесь не было шага истории, и Ctrl+Z после удаления модели
		# откатывал ПРЕДЫДУЩЕЕ действие — модель «не появлялась» обратно.
		# delete_entity удаляет модель вместе с содержимым (как Delete),
		# а снимок «до» возвращает и модель, и все её блоки.
		_push_undo("delete")
		gm.delete_entity(entity_id)
		_finish_undo()
	elif gm and gm.has_method("remove_entity"):
		_push_undo("remove")
		gm.remove_entity(entity_id)
		_finish_undo()
	_refresh_entities_in_explorer()
	_update_explorer_blocks()

# Копирование модели (Copy+Paste в контекстном меню): новая модель +
# все блоки-члены с новыми id; выбираем копию.
func _on_entity_duplicate(entity_id: String):
	var gm = _get_game_main()
	if gm and gm.has_method("duplicate_entity"):
		var new_id: String = gm.duplicate_entity(entity_id, true)
		print("📦 Model duplicated: ", new_id)
		_refresh_entities_in_explorer()
		_update_explorer_blocks()
		if new_id != "":
			_on_entity_selected(new_id)

# Save to JSON: выбранный блок/модель вместе со всеми дочерними объектами.
func _on_object_save_json(object_id: String) -> void:
	var gm = _get_game_main()
	if gm == null or not gm.has_method("export_object_json"):
		print("⚠️ Save to JSON: GameMain unavailable")
		return
	# Имя по умолчанию: имя модели или блока.
	var obj_name := object_id
	var e: Dictionary = gm.get_entity(object_id) if gm.has_method("get_entity") else {}
	if not e.is_empty():
		obj_name = str(e.get("Name", object_id))
	elif gm.has_method("get_block_by_id"):
		var b = gm.get_block_by_id(object_id)
		if b != null and gm.has_method("get_block_metadata"):
			var md: Dictionary = gm.get_block_metadata(b)
			obj_name = str(md.get("name", md.get("Name", object_id)))
	obj_name = obj_name.strip_edges().validate_filename()
	if obj_name == "":
		obj_name = "object"
	var dlg := FileDialog.new()
	dlg.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	dlg.access = FileDialog.ACCESS_FILESYSTEM
	dlg.add_filter("*.json", "JSON (*.json)")
	dlg.title = "Save to JSON"
	dlg.use_native_dialog = true
	dlg.current_dir = ProjectSettings.globalize_path("user://")
	dlg.current_file = obj_name + ".json"
	dlg.add_theme_stylebox_override("panel", Stylesheet.popup_window_style())
	dlg.file_selected.connect(func(path: String):
		if not path.to_lower().ends_with(".json"):
			path += ".json"
		if gm.export_object_json(object_id, path):
			print("💾 Saved object to JSON: ", path)
		else:
			print("⚠️ Could not save object to JSON: ", object_id)
		dlg.queue_free()
	)
	dlg.canceled.connect(func():
		dlg.queue_free()
	)
	add_child(dlg)
	dlg.popup_centered_ratio(0.6)

# Экспорт модели в .mbmodel (готовый объект для AssetBox).
func _on_entity_export_mbmodel(entity_id: String):
	var gm = _get_game_main()
	if gm == null or not gm.has_method("export_entity_model"):
		return
	var dlg := FileDialog.new()
	dlg.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	dlg.access = FileDialog.ACCESS_FILESYSTEM
	dlg.add_filter("*.mbmodel", "MisBlocks Model (*.mbmodel)")
	dlg.title = "Export to .mbmodel"
	dlg.use_native_dialog = true
	dlg.current_dir = ProjectSettings.globalize_path("user://")
	dlg.add_theme_stylebox_override("panel", Stylesheet.popup_window_style())
	dlg.file_selected.connect(func(path: String):
		if not path.to_lower().ends_with(".mbmodel"):
			path += ".mbmodel"
		if gm.export_entity_model(entity_id, path):
			print("💾 Exported model: ", path)
		else:
			print("⚠️ Could not export model: ", entity_id)
		dlg.queue_free()
	)
	dlg.canceled.connect(func():
		dlg.queue_free()
	)
	add_child(dlg)
	dlg.popup_centered_ratio(0.6)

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
	elif id == AE_TOUCH:
		_on_entity_add("TouchDetector")
	elif id == AE_DECAL:
		_on_entity_add("Decal")
	elif id == AE_PHYSICSMOVE:
		_on_entity_add("PhysicsMove")
	elif id == AE_WELD:
		_on_entity_add("Weld")
	elif id == AE_VALUE:
		_on_entity_add("Value")
	elif id == AE_UNION:
		_sculpt_union()
	elif id == AE_NEGATE:
		_sculpt_negate()
	elif id == AE_SEPARATE:
		_sculpt_separate()


func _selected_block_ids_for_sculpt() -> Array:
	var conn = _ensure_connector()
	if conn == null:
		return []
	var raw: Array = []
	if my_explorer != null and my_explorer.has_method("get_raw_selected_ids"):
		raw = my_explorer.get_raw_selected_ids()
	if raw.is_empty() and conn.has_method("get_multi_selection"):
		raw = conn.get_multi_selection()
	if raw.is_empty() and conn.has_method("get_selected_id"):
		var sid := str(conn.get_selected_id())
		if sid != "":
			raw = [sid]
	var ids: Array = []
	var gm = _get_game_main()
	for r in raw:
		var s := str(r)
		if s.begins_with("E:"):
			continue
		if gm != null and gm.has_method("get_entity") and not gm.get_entity(s).is_empty():
			continue
		if not ids.has(s):
			ids.append(s)
	return ids

func _sculpt_union() -> void:
	var gm = _get_game_main()
	if gm == null or not gm.has_method("sculpt_union_selected"):
		return
	var ids := _selected_block_ids_for_sculpt()
	if ids.size() < 2:
		_show_toast("Select 2+ blocks for Union")
		return
	_push_undo("sculpt union")
	var res = await gm.sculpt_union_selected(ids)
	_finish_undo()
	_refresh_after_world_change(str(res.get("id", "")) if typeof(res) == TYPE_DICTIONARY else "", true)
	if typeof(res) == TYPE_DICTIONARY and str(res.get("id", "")) != "":
		_show_toast("Union applied")
	else:
		_show_toast("Union failed")

func _sculpt_negate() -> void:
	var gm = _get_game_main()
	if gm == null or not gm.has_method("sculpt_negate_selected"):
		return
	var ids := _selected_block_ids_for_sculpt()
	if ids.is_empty():
		_show_toast("Select blocks for Negate")
		return
	_push_undo("sculpt negate")
	var changed: int = gm.sculpt_negate_selected(ids)
	_finish_undo()
	_refresh_after_world_change("", true)
	_show_toast("Negate: %d" % changed)

func _sculpt_separate() -> void:
	var gm = _get_game_main()
	if gm == null or not gm.has_method("sculpt_separate_selected"):
		return
	var ids := _selected_block_ids_for_sculpt()
	if ids.is_empty():
		_show_toast("Select a Sculpture to Separate")
		return
	_push_undo("sculpt separate")
	var res = await gm.sculpt_separate_selected(ids)
	_finish_undo()
	var focus := ""
	if typeof(res) == TYPE_DICTIONARY:
		var restored: Array = res.get("restored", [])
		if not restored.is_empty():
			focus = str(restored[0])
	_refresh_after_world_change(focus, true)
	_show_toast("Separated")


# Добавить компонент к КОНКРЕТНОМУ объекту (ПКМ во вьюпорте -> Add).
# Раньше этой функции не было вовсе: контекстное меню звало её, и Godot
# падал с «Nonexistent function '_on_component_add'».
func _on_component_add(entity_type: String, parent_id: String):
	var gm = _get_game_main()
	if gm == null or not gm.has_method("add_entity"):
		print("⚠️ GameMain not found for component creation")
		return
	if parent_id == "":
		print("⚠️ ", entity_type, " needs a parent object")
		return
	_push_undo("add " + entity_type)
	var e = gm.add_entity(entity_type, "", parent_id)
	if e.is_empty():
		_finish_undo()
		return
	_finish_undo()
	print("➕ ", entity_type, " added to ", parent_id, ": ", e.get("Id", ""))
	_refresh_entities_in_explorer()
	_on_entity_selected(str(e.get("Id", "")))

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
	# Модель/папку можно вложить в новую модель (Model into Model). В списке
	# она идёт с префиксом E:, блоки — обычным id.
	var add_entity = func(eid: String):
		if eid == "" or ids.has("E:" + eid):
			return
		var e: Dictionary = gm.get_entity(eid)
		if e.is_empty():
			return
		# Компоненты (Light/Sound/Weld/...) не группируем: это не объекты мира.
		if ["Light", "Sound", "TextLabel", "ClickDetector", "TouchDetector", "Decal",
				"PhysicsMove", "Weld", "Value", "Script"].has(str(e.get("Type", ""))):
			return
		ids.append("E:" + eid)
	var add_block = func(bid: String):
		if bid == "":
			return
		if not ids.has(bid):
			ids.append(bid)

	# 1) СНАЧАЛА СЫРОЙ ВЫБОР ДЕРЕВА.
	#
	# В нём модель — это "E:id", а дочерний блок модели — обычный id.
	# Раньше любой блок внутри модели сразу заменялся на саму модель,
	# поэтому собрать НОВУЮ модель из нескольких блоков ВНУТРИ старой было
	# невозможно: группировалась вся старая модель.
	var raw: Array = []
	if my_explorer != null and my_explorer.has_method("get_raw_selected_ids"):
		raw = my_explorer.get_raw_selected_ids()
	# 2) Если дерево ничего не дало (выбор во вьюпорте) — мультивыбор.
	if raw.is_empty() and conn.has_method("get_multi_selection"):
		raw = conn.get_multi_selection()
	# 3) Одиночный выбор.
	if raw.is_empty():
		var sel := str(conn.get_selected_id())
		if sel != "":
			raw = [sel]
	if raw.is_empty():
		return []

	var block_ids: Array = []
	var explicit_entities: Array = []
	for r in raw:
		var s := str(r)
		if s.begins_with("E:"):
			add_entity.call(s.substr(2))
			explicit_entities.append(s.substr(2))
		elif gm.has_method("get_entity") and not gm.get_entity(s).is_empty():
			add_entity.call(s)
			explicit_entities.append(s)
		else:
			block_ids.append(s)

	# ЦЕЛАЯ МОДЕЛЬ: если выбраны ВСЕ блоки модели (в т.ч. мультивыбором во
	# вьюпорте), группируем САМУ модель, а не её отдельные блоки. Так две
	# выбранные модели не рассыпаются на блоки: в новую модель переезжают
	# обе сущности, а старые оболочки не остаются пустыми.
	var selected_blocks: Dictionary = {}
	for bid in block_ids:
		selected_blocks[str(bid)] = true
	var covered_blocks: Dictionary = {}
	if gm.has_method("get_entity_member_ids"):
		for eid in explicit_entities:
			for member in gm.get_entity_member_ids(str(eid)):
				covered_blocks[str(member)] = true

	var candidates: Dictionary = {}
	if not block_ids.is_empty() and gm.has_method("get_nearest_entity_id"):
		for bid in block_ids:
			var eid := str(gm.get_nearest_entity_id(str(bid)))
			if eid != "":
				candidates[eid] = true
	var candidate_ids: Array = candidates.keys()
	if not candidate_ids.is_empty():
		var entity_depth := func(eid: String) -> int:
			var cur := str(eid)
			var depth := 0
			var guard := 0
			while cur != "" and guard < 1000:
				guard += 1
				depth += 1
				var e: Dictionary = gm.get_entity(cur)
				if e.is_empty():
					break
				cur = str(e.get("ParentId", ""))
			return depth
		candidate_ids.sort_custom(func(a, b): return entity_depth.call(str(a)) < entity_depth.call(str(b)))

	if gm.has_method("get_entity_member_ids"):
		for eid_raw in candidate_ids:
			var eid := str(eid_raw)
			var members: Array = gm.get_entity_member_ids(eid)
			if members.is_empty():
				continue
			var all_selected := true
			var already_covered := true
			for member_raw in members:
				var member := str(member_raw)
				if not selected_blocks.has(member):
					all_selected = false
					break
				if not covered_blocks.has(member):
					already_covered = false
			if not all_selected or already_covered:
				continue
			add_entity.call(eid)
			for member_raw in members:
				covered_blocks[str(member_raw)] = true

	for bid in block_ids:
		if not covered_blocks.has(str(bid)):
			add_block.call(str(bid))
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
		# В 3D выделяем блоки, но строки Explorer восстанавливаем в исходном
		# виде: при мультивыборе моделей в дереве должны остаться выделены
		# САМИ МОДЕЛИ, иначе Delete/Group видели только их блоки.
		conn.set_multi_selection(ids)
	var has_entity_rows := false
	for raw in raw_ids:
		if str(raw).begins_with("E:"):
			has_entity_rows = true
			break
	# Второй проход нужен ТОЛЬКО чтобы вернуть в дереве выделение строк
	# моделей (E:). Для обычного мультивыбора блоков он дублировал работу.
	if has_entity_rows and my_explorer != null and my_explorer.has_method("select_ids"):
		my_explorer.select_ids(raw_ids)
	if properties_panel and properties_panel.has_method("_set_multi_mode"):
		# Передаём сами id: панель решает, все ли они — геометрические фигуры.
		properties_panel._set_multi_mode(ids)

# Перетаскивание в Explorer: назначить родителя перетащенным элементам
func _on_reparent(ids: Array, parent_id: String):
	var gm = _get_game_main()
	if gm == null or not gm.has_method("set_parent"):
		return
	# Перетаскивание в Explorer (в т.ч. группировка блоков в модель) — это
	# изменение мира. Без шага истории Ctrl+Z откатывал предыдущее действие,
	# и модель выглядела «разгруппированной».
	_push_undo("reparent")
	for raw in ids:
		var sid := str(raw)
		if sid.begins_with("S:"):
			# Скрипт: перевешиваем через update_script(ParentId).
			if gm.has_method("update_script"):
				gm.update_script(sid.substr(2), {"ParentId": parent_id})
		elif sid.begins_with("E:"):
			gm.set_parent(sid.substr(2), parent_id, "entity")
		else:
			gm.set_parent(sid, parent_id, "block")
	_finish_undo()
	_refresh_entities_in_explorer()
	_update_explorer_blocks()


# Delete по выбранному в Explorer: скрипт/сущность/блок. Возвращает true,
# если что-то удалено — тогда EditorHotkeys не трогает обычное выделение.
func _delete_from_explorer() -> bool:
	if my_explorer == null or not my_explorer.has_method("selected_delete_targets"):
		return false
	var targets: Array = my_explorer.selected_delete_targets()
	if targets.is_empty():
		return false
	var gm = _get_game_main()
	var conn = _ensure_connector()
	_push_undo("delete")
	var removed := false
	for t in targets:
		var kind := str(t.get("type", ""))
		var oid := str(t.get("id", ""))
		if oid == "":
			continue
		if kind == "script":
			if gm != null and gm.has_method("remove_script"):
				removed = bool(gm.remove_script(oid)) or removed
		elif kind == "entity":
			if gm != null and gm.has_method("delete_entity"):
				removed = bool(gm.delete_entity(oid)) or removed
		elif kind == "block":
			if conn != null and conn.has_method("remove_block"):
				conn.remove_block(oid)
				removed = true
	_finish_undo()
	if removed:
		_refresh_entities_in_explorer()
		_update_explorer_blocks()
	return removed

# Режим выделения: вся модель целиком / по кусочкам (тулбар -> Whole Model).
# Включён по умолчанию.
var select_whole_model := true

# Выбор родителя кликом (Pick в панели свойств): id элемента-«ребёнка»
var _picking_parent_for := ""
var _picking_primary_for := ""   # модель, для которой выбираем PrimaryPart
var _picking_weld_for := ""      # сущность Weld, для которой выбираем C0/C1
var _picking_weld_field := ""    # "C0" или "C1"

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

# Выбор точки сварки: entity_id — сущность Weld, field — "C0" или "C1".
# Режим полностью повторяет выбор родителя/PrimaryPart: состояние живёт
# в EditorClipboardOps, поэтому Esc и клик в Explorer/3D работают одинаково.
func _start_weld_pick(entity_id: String, field: String) -> void:
	if clipboard_ops != null:
		clipboard_ops.start_weld_pick(entity_id, field)
		return
	_picking_parent_for = ""
	_picking_primary_for = ""
	_picking_weld_for = entity_id
	_picking_weld_field = field
	print("👆 Click a block to set Weld ", field, " (Esc — cancel)")

func _finish_weld_pick(picked_id: String) -> void:
	# Делегируем, только если состояние реально активно в clipboard_ops.
	# Иначе сработает локальный путь ниже и режим не «зависнет».
	if clipboard_ops != null and clipboard_ops.picking_weld_for != "":
		clipboard_ops.finish_weld_pick(picked_id)
		return
	if _picking_weld_for == "":
		return
	var gm = _get_game_main()
	var block_id := picked_id
	# Если кликнули по модели — сохраняем id МОДЕЛИ: Weld сваривает все её
	# блоки (см. WeldNode._resolve_blocks), а не только первый.
	if gm != null and gm.has_method("get_entity"):
		var ent: Dictionary = gm.get_entity(picked_id)
		if not ent.is_empty():
			var members: Array = gm.get_entity_member_ids(picked_id) if gm.has_method("get_entity_member_ids") else []
			if members.is_empty():
				print("⚠️ Weld: choose a block or a model that contains blocks")
				return
	var field := _picking_weld_field
	var weld_id := _picking_weld_for
	_picking_weld_for = ""
	_picking_weld_field = ""
	_push_undo("weld")
	if properties_panel and properties_panel.has_method("apply_weld_pick"):
		properties_panel.apply_weld_pick(field, block_id)
	elif gm != null and gm.has_method("update_weld_property"):
		gm.update_weld_property(weld_id, field, block_id)
	_finish_undo()

# Общий вход для клика в Explorer и в 3D-вьюпорте. Возвращает true, если
# клик был использован активным режимом Pick (объект не выделяется заново).
func _handle_pick_target(picked_id: String) -> bool:
	if _picking_weld_for != "":
		_finish_weld_pick(picked_id)
		return true
	if _picking_parent_for != "":
		_finish_parent_pick(picked_id)
		return true
	if _picking_primary_for != "":
		_finish_primary_pick(picked_id)
		return true
	return false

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
		_push_undo("delete script")
		gm.remove_script(script_id)
		_finish_undo()
	_refresh_scripts_in_explorer()
	if script_editor and script_editor.current_script_id == script_id:
		script_editor.clear()
		# Вкладка удалённого скрипта закрывается сама
		_close_script_tab()

func _on_script_copy(script_id: String) -> void:
	var gm = _get_game_main()
	if gm and gm.has_method("copy_script_to_clipboard"):
		gm.copy_script_to_clipboard(script_id)

func _on_script_cut(script_id: String) -> void:
	var gm = _get_game_main()
	if gm and gm.has_method("cut_script_to_clipboard"):
		_push_undo("cut script")
		gm.cut_script_to_clipboard(script_id)
		_finish_undo()
	_refresh_scripts_in_explorer()
	if script_editor and script_editor.current_script_id == script_id:
		script_editor.clear()
		_close_script_tab()

func _on_script_paste(parent_id: String) -> void:
	var gm = _get_game_main()
	if gm and gm.has_method("paste_script_from_clipboard"):
		_push_undo("paste script")
		var new_id: String = str(gm.paste_script_from_clipboard(parent_id))
		_finish_undo()
		_refresh_scripts_in_explorer()
		if new_id != "" and my_explorer and my_explorer.has_method("focus_object"):
			my_explorer.focus_object(new_id)

func _on_script_duplicate(script_id: String) -> void:
	var gm = _get_game_main()
	if gm and gm.has_method("duplicate_script"):
		_push_undo("duplicate script")
		var new_id: String = str(gm.duplicate_script(script_id))
		_finish_undo()
		_refresh_scripts_in_explorer()
		if new_id != "" and my_explorer and my_explorer.has_method("focus_object"):
			my_explorer.focus_object(new_id)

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
	var physicsmove_provider := Callable()
	if gm.has_method("get_physicsmove_entity_for_parent"):
		physicsmove_provider = func():
			return MisLuaAPI.create_physicsmove_target(gm, str(gm.get_physicsmove_entity_for_parent(parent_id)))
	var weld_provider := Callable()
	if gm.has_method("get_weld_entity_for_parent"):
		weld_provider = func():
			return MisLuaAPI.create_weld_target(gm, str(gm.get_weld_entity_for_parent(parent_id)))
	var value_provider := Callable()
	if gm.has_method("get_value_entity_for_parent"):
		value_provider = func():
			return MisLuaAPI.create_value_target(gm, str(gm.get_value_entity_for_parent(parent_id)))
	return MisLuaAPI.create_block_target(block, meta, on_changed,
			light_provider, sound_provider, text_provider, click_provider,
			physicsmove_provider, weld_provider, value_provider)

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

# AssetBox: каталог готовых объектов .mbmodel с сайта.
# Панель слева, зеркально Properties справа. Повторное нажатие кнопки
# на тулбаре скрывает её.
func _open_asset_box() -> void:
	var container = layout.get_meta("asset_box_container", null)
	if layout != null and layout.left_panel != null and layout.left_panel.visible and asset_box != null:
		_close_asset_box()
		return
	if asset_box == null or not is_instance_valid(asset_box):
		asset_box = AssetBoxUI.new()
		asset_box.builder = self
		if container != null:
			asset_box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			container.add_child(asset_box)
		else:
			add_child(asset_box)
	if layout != null and layout.has_method("set_asset_box_visible"):
		layout.set_asset_box_visible(true)
	asset_box.open_box()

func _close_asset_box() -> void:
	if layout != null and layout.has_method("set_asset_box_visible"):
		layout.set_asset_box_visible(false)

# Curve Maker: компактная панель поверх 3D-вьюпорта. Повторное нажатие
# кнопки на тулбаре скрывает её.
func _open_curve_maker() -> void:
	if curve_maker != null and is_instance_valid(curve_maker) and curve_maker.visible:
		_close_curve_maker()
		return
	_ensure_curve_maker()

func _ensure_curve_maker():
	if curve_maker == null or not is_instance_valid(curve_maker):
		curve_maker = CurveMakerUI.new()
		curve_maker.builder = self
		var host: Control = layout.viewport_panel_ref if layout != null else null
		if host != null:
			host.add_child(curve_maker)
		else:
			add_child(curve_maker)
	curve_maker.open_panel()
	return curve_maker

# Кнопка GapFill на тулбаре: сразу закрывает проём между двумя выделенными
# блоками. Панель открываем, чтобы был виден статус/превью.
func _gap_fill_selected() -> void:
	var cm = _ensure_curve_maker()
	if cm != null and cm.has_method("_on_gap_fill"):
		cm._on_gap_fill()

func _close_curve_maker() -> void:
	if curve_maker != null and is_instance_valid(curve_maker):
		curve_maker.close_panel()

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
	# 3D-звук в SubViewport выключен по умолчанию: AudioStreamPlayer3D
	# формально играет, но его не слышно, потому что слушатель (камера)
	# находится в этом вьюпорте. Включаем — иначе предпросмотр звука в
	# редакторе и звук при Play молчат.
	viewport_ref.audio_listener_enable_3d = true
	# Размером SubViewport управляет SubViewportContainer (stretch = true).
	# Задавать size_2d_override вручную нельзя: после изменения размера окна
	# он остаётся старым, и координаты мыши перестают совпадать с картинкой —
	# клики и драг «уезжают» от курсора (особенно на HiDPI/дробном масштабе).
	viewport_ref.size = panel.size
	viewport_ref.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	# Нужно, чтобы события мыши доходили до нод внутри SubViewport.
	viewport_ref.gui_disable_input = false
	# MSAA в редакторе выключен: 2x сглаживание заметно нагружало GPU,
	# а на ноутбуке редактор из-за этого грелся и подвисал. 3D-вид остаётся
	# рабочим, а выделение/ручки и так рисуются поверх.
	viewport_ref.msaa_3d = Viewport.MSAA_DISABLED
	viewport_ref.msaa_2d = Viewport.MSAA_DISABLED
	# Content viewport совпадает с окном — 3D без дополнительного скейла.
	viewport_ref.scaling_3d_scale = 1.0
	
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
	
	_load_world(viewport_ref, camera_ref)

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
	# Смена проекта (открытие файла, New Project, возврат из Play) разрушает
	# общий мир Team Create — сессию нужно корректно закрыть.
	if not is_play_restore and team_create != null and is_instance_valid(team_create) \
			and team_create.has_method("on_project_changed"):
		team_create.on_project_changed()
	var project_name = data.get("meta", {}).get("name", "Untitled")
	if not is_play_restore:
		DisplayServer.window_set_title("MisBlocks - " + project_name)
		print("UI: Project loaded - ", project_name)
		var presence = get_node_or_null("/root/DiscordPresence")
		if presence != null and presence.has_method("set_studio"):
			presence.set_studio(str(project_name))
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
	# ОБНОВЛЕНИЕ ДЕРЕВА ПОСЛЕ ЗАГРУЗКИ — ОДНИМ ПОРЦИОННЫМ ПРОХОДОМ.
	#
	# Раньше здесь планировались три перестройки подряд: Scripts, Entities
	# и ещё один Entities «на кадр позже», а Connector добавлял четвёртую.
	# Каждая синхронно пересобирала всё дерево (20-40 мс на большом
	# проекте) — открытие проекта заметно подвисало. Теперь один вызов
	# update_all_chunked: все списки обновляются сразу, дерево строится
	# порциями по кадрам, а запасной повтор остаётся внутри хелпера.
	call_deferred("_refresh_entities_later")
	# Если прошлая сессия завершилась аварийно, предложим восстановить
	# более свежий аварийный снимок мира.
	if not is_play_restore:
		call_deferred("_check_recovery_backup")


# ===================== ВОССТАНОВЛЕНИЕ ПОСЛЕ ЗАВИСАНИЯ =====================
#
# undo_backup.json пишется при действиях (не чаще раза в 20 с). Если он
# СВЕЖЕЕ сохранённого проекта, значит после последнего сохранения были
# изменения — предлагаем их восстановить вместо молчаливой потери работы.

func _check_recovery_backup() -> void:
	if _recovery_checked:
		return
	_recovery_checked = true
	if project_manager == null:
		return
	var proj := str(project_manager.get_project_path())
	if proj == "" or not FileAccess.file_exists(proj):
		return
	var rec := "user://undo_backup.json"
	if not FileAccess.file_exists(rec):
		return
	# Сравниваем время изменения (Unix, секунды). Небольшой допуск — файлы
	# могут быть записаны в одну секунду при штатном сохранении.
	var rec_t := FileAccess.get_modified_time(rec)
	var proj_t := FileAccess.get_modified_time(proj)
	if int(rec_t) <= int(proj_t) + 2:
		return
	var f := FileAccess.open(rec, FileAccess.READ)
	if f == null:
		return
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	# Если снимок явно помечен другим проектом — не предлагаем.
	if parsed.has("project_path"):
		var rec_proj := str(parsed.get("project_path", ""))
		if rec_proj != "" and rec_proj != proj:
			return
	var blocks_arr = parsed.get("blocks", [])
	if typeof(blocks_arr) != TYPE_ARRAY or (blocks_arr as Array).is_empty():
		return
	var dlg := ConfirmationDialog.new()
	dlg.title = "Recover unsaved changes"
	dlg.dialog_text = "A newer recovery snapshot was found (%d blocks).\nRestore it? The current saved project will stay as is." % (blocks_arr as Array).size()
	dlg.ok_button_text = "Restore"
	dlg.cancel_button_text = "Discard"
	dlg.add_theme_stylebox_override("panel", Stylesheet.popup_menu_style())
	add_child(dlg)
	dlg.confirmed.connect(func():
		_restore_recovery(parsed)
		dlg.queue_free())
	dlg.canceled.connect(func():
		# Больше не предлагать этот же старый снимок.
		DirAccess.remove_absolute(ProjectSettings.globalize_path(rec))
		dlg.queue_free())
	dlg.popup_centered(Vector2i(520, 200))


func _restore_recovery(data: Dictionary) -> void:
	var gm = _get_game_main()
	if gm == null or not gm.has_method("restore_world_snapshot"):
		return
	_push_undo("recover autosave")
	gm.restore_world_snapshot({
		"blocks": data.get("blocks", []),
		"entities": data.get("entities", []),
		"scripts": data.get("scripts", []),
	})
	_finish_undo()
	_refresh_after_world_change("", true)
	var conn = _ensure_connector()
	if conn and conn.has_method("clear_selection"):
		conn.clear_selection()
	print("♻️ Recovered world from autosave")


# Обновление дерева на следующем кадре — страховка от порядка сигналов.
# Все три списка обновляются одним порционным проходом; если GameMain ещё
# не заполнил сущности (сигнал пришёл раньше), даём ему ещё один кадр.
func _refresh_entities_later() -> void:
	await get_tree().process_frame
	var gm = _get_game_main()
	var ents: Array = gm.get_entities() if gm != null and gm.has_method("get_entities") else []
	if ents.is_empty():
		await get_tree().process_frame
	_refresh_after_world_change("", true)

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
	# Гость Team Create с правом View не редактирует мир. Камера живёт
	# отдельным узлом и продолжает работать, а хоткеи и мышь редактора — нет.
	if team_view_only:
		return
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
	if (event is InputEventMouseButton or event is InputEventMouseMotion) and get_viewport().is_input_handled():
		return
	if event is InputEventKey and get_viewport().is_input_handled():
		return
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
		var dragging := viewport_interaction != null \
				and viewport_interaction.has_method("is_dragging") \
				and viewport_interaction.is_dragging()
		if dragging and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
			_update_drag(event)
		elif (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0 and _is_marquee_active():
			# Состояние рамки живёт в EditorViewportInteraction: свой локальный
			# флаг _marquee_active здесь никогда не выставлялся, из-за чего
			# выделение мышью срабатывало только один раз.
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
	# Собираем исходные трансформы ДО открытия шага истории: если выделение
	# не содержит живых блоков, шаг нельзя оставлять открытым (иначе он
	# «съест» следующее действие — именно так один Ctrl+Z откатывал
	# несколько операций подряд).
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
	# ТОЧКА ОТМЕНЫ до поворота по хоткею
	_push_undo("rotate-key")
	# Снимок текущего состояния ДО поворота.
	#
	# ВАЖНО: from_rot хранит ЭЙЛЕРОВЫ УГЛЫ (Vector3), а не Basis.
	# GameMain.rotate_entity вызывает Basis.from_euler(from_rot[bid]) —
	# передача туда Basis давала ошибку «Trying to assign value of type
	# 'Basis' to a variable of type 'Vector3'».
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

# Активен ли Move/Resize/Rotate. EditorViewportInteraction должен знать это
# ДО рейкаста по блокам: иначе клик по стрелке/ручке проваливается в блок
# за ней — начинается и выделение, и прямой драг одновременно.
func _is_tool_active() -> bool:
	if transform_bar != null and transform_bar.has_method("is_tool_active"):
		return transform_bar.is_tool_active()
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

# Идёт ли drag-select: спрашиваем объект, который им управляет.
func _is_marquee_active() -> bool:
	if viewport_interaction != null and viewport_interaction.has_method("is_marquee_active"):
		return viewport_interaction.is_marquee_active()
	return false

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

func _start_potential_drag(collider: Node, hit_pos: Vector3 = Vector3.INF,
		window_pos: Vector2 = Vector2.INF) -> void:
	if viewport_interaction != null:
		viewport_interaction.start_potential_drag(collider, hit_pos, window_pos)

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
			# Выделена МОДЕЛЬ ЦЕЛИКОМ (Whole Model): показываем свойства
			# модели, а не «N blocks selected». Заодно не строим тяжёлый
			# мультирежим панели на сотни блоков.
			var sid := str(conn.get_selected_id()) if conn.has_method("get_selected_id") else ""
			var gm0 = _get_game_main()
			if conn.has_method("is_whole_model_selection") \
					and bool(conn.is_whole_model_selection(sid)) \
					and gm0 != null and gm0.has_method("get_root_entity_id"):
				var root := str(gm0.get_root_entity_id(sid))
				if root != "":
					var ent: Dictionary = gm0.get_entity(root) if gm0.has_method("get_entity") else {}
					var pname := ""
					var pid := str(ent.get("ParentId", ""))
					if pid != "" and gm0.has_method("get_object_name"):
						pname = gm0.get_object_name(pid)
					if properties_panel.has_method("show_entity_props"):
						properties_panel.show_entity_props(
							root, str(ent.get("Name", "Model")), pname)
					return
			if properties_panel.has_method("_set_multi_mode"):
				properties_panel._set_multi_mode(multi)
			return
	var gm = _get_game_main()
	var sid := str(conn.get_selected_id())
	if sid == "":
		# Дефокус: панель не должна продолжать показывать старый объект.
		if properties_panel and properties_panel.has_method("clear_selection_ui"):
			properties_panel.clear_selection_ui()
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
	# Если окно потеряло фокус во время drag-select/переноса, mouse-up может
	# не прийти. Сбрасываем состояние, иначе следующая рамка «залипает».
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT \
			or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		if viewport_interaction != null:
			if viewport_interaction.has_method("cancel_marquee"):
				viewport_interaction.cancel_marquee()
			if viewport_interaction.has_method("end_drag"):
				viewport_interaction.end_drag()
		return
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
		print("💤 Close: no blocks in scene — saving skipped (file untouched)")
		return
	print("💾 Close: saving project with ", n, " blocks")
	gm.save_project()
