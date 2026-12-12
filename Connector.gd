extends Node3D

const MoveTool = preload("res://MoveTool.gd")
const ResizeTool = preload("res://ResizeTool.gd")
const RotateTool = preload("res://RotateTool.gd")
const Selection = preload("res://Selection.gd")
const GameMain = preload("res://GameMain.gd")
const FileInteractions = preload("res://FileInteractions.gd")
# Явный preload, а не только class_name: не зависит от кэша глобальных
# классов (.godot/global_script_class_cache.cfg), который может отставать.
const Atmosphere = preload("res://Atmosphere.gd")
# Материалы: пересчёт масштаба текстуры при изменении размера блока
const Materials = preload("res://Materials.gd")
# История изменений мира: инструменты (Move/Resize/Rotate) зовут
# parent._push_undo(), а parent — это КОННЕКТОР, не EditorUI.
const UndoHistory = preload("res://UndoHistory.gd")

var json_path = ""
var highlight_path = ""
var blocks = []
var outline_mesh = null
var selected_id = ""
# Режим выделения: true = клик по блоку внутри Model/Group выделяет всю модель.
# Включён по умолчанию (тулбар -> галочка Whole Model).
var select_whole_model := true
# Множественный выбор из Explorer (id блоков; двигаются вместе)
var multi_selected_ids: Array = []
# Внутренний буфер скопированных блоков (ПКМ Copy / Ctrl+C). Список словарей
# мет — поддерживает копирование ГРУППЫ (мультивыбор). НЕ системный буфер —
# иначе он конфликтует с буфером модели (GameMain.entity_clipboard)
# и «вставляется другой объект».
var block_clipboard: Array = []
# Смещение «гусенички» при повторных вставках, чтобы копии не накладывались
var _paste_offset := 1

var move_tool: MoveTool
var resize_tool: ResizeTool
var rotate_tool: RotateTool
var selection: Selection
var game_main: GameMain
var file_io: FileInteractions
var _camera: Camera3D
var project_manager: ProjectManager
var explorer_ref = null
# Время суток (часы 0-24): положение солнца и яркость дневного света.
# 15:00 — послеполуденное солнце: тени длиннее и картинка «теплее», чем
# в полдень (12:00), а небо не выцветает в белёсый зенит.
var time_of_day := 15.0
# Текущий режим окружения — доля ночи 0..1, чтобы не пересобирать
# Environment на каждом обновлении солнца, а только при заметной смене.
var _env_night_t := -1.0

# Есть ли в проекте СОБСТВЕННЫЕ цвета неба. Дефолтное небо из ProjectManager
# (DEFAULT_SKY) «своим» НЕ считается: оно лишь заготовка, и если применять
# его буквально, атмосфера 2018 с облаками никогда не показывается.
func _sky_data_is_custom() -> bool:
	if project_manager == null or not project_manager.has_method("get_project_data"):
		return false
	var pd = project_manager.get_project_data()
	if typeof(pd) != TYPE_DICTIONARY:
		return false
	var sd = pd.get("sky", {})
	if typeof(sd) != TYPE_DICTIONARY or sd.is_empty():
		return false
	# Дефолтное небо — не пользовательское
	if _is_default_sky(sd):
		return false
	return sd.has("top_color")

func _ready():
	print("=== World scene initialized ===")
	
	ProjectSignals.project_loaded.connect(_on_project_loaded)
	ProjectSignals.project_saved.connect(_on_project_saved)
	
	project_manager = _find_project_manager()
	
	if project_manager:
		print("Found ProjectManager, connecting signals...")
		if not project_manager.project_loaded.is_connected(_on_project_loaded):
			project_manager.project_loaded.connect(_on_project_loaded)
			print("Connected to project_loaded signal")
		if not project_manager.project_saved.is_connected(_on_project_saved):
			project_manager.project_saved.connect(_on_project_saved)
			print("Connected to project_saved signal")
		
		if not project_manager.current_project_data.is_empty():
			print("Project data already loaded, applying now...")
			_on_project_loaded(project_manager.current_project_data)
	else:
		print("ProjectManager not found!")
	
	var args = OS.get_cmdline_args()
	for arg in args:
		if arg.ends_with(".json") or arg.ends_with(".mbproj") or arg.ends_with(".mproj"):
			json_path = arg
			highlight_path = FileInteractions.project_highlight_path(arg)
	
	file_io = FileInteractions.new()
	add_child(file_io)
	file_io.init(json_path, highlight_path)
	
	_create_world_if_missing()
	_load_sky()
	
	# Время суток применяем ПОСЛЕ создания Sun.
	# Раньше _on_project_loaded() (строка ~84) вызывал _apply_time_of_day_to_sun()
	# ЕЩЁ ДО того, как _create_world_if_missing() создавал ноду Sun. Внутри
	# _apply_time_of_day_to_sun стоит `if sun == null: return` — тихий выход,
	# и солнце оставалось с дефолтной ориентацией, а смена времени суток до
	# первого касания ползунка не действовала вовсе.
	_apply_time_of_day_to_sun()
	
	_init_modules()
	
	if blocks.is_empty():
		call_deferred("_load_blocks")

func _find_project_manager():
	# Надёжный поиск ProjectManager ПО КЛАССУ по всему дереву (не зависит
	# от имени узла - оно могло отличаться, из-за чего сохранение падало).
	if get_tree() == null:
		return null
	var stack = []
	stack.append_array(get_tree().root.get_children())
	while not stack.is_empty():
		var node = stack.pop_back()
		if node is ProjectManager:
			print("Found ProjectManager: ", node.get_path())
			return node
		stack.append_array(node.get_children())
	print("ProjectManager not found!")
	return null

func _on_project_loaded(data: Dictionary):
	print("=== Project loaded in Connector! ===")
	print("Data keys: ", data.keys())
	
	# Синхронизируем путь файла с ProjectManager, чтобы highlight и загрузка
	# работали даже при открытии через диалог (а не только из аргументов).
	if project_manager and file_io:
		var pm_path = project_manager.get_project_path()
		if pm_path != "":
			# Вычисляем highlight ОДИН раз и правильно для ЛЮБОГО расширения.
			# Старый replace(".json", …) на .mbproj ничего не менял, из-за чего
			# sidecar совпадал с проектом и затирал его строкой CLEAR.
			file_io.json_path = pm_path
			highlight_path = FileInteractions.project_highlight_path(pm_path)
			file_io.highlight_path = highlight_path
	
	if game_main == null:
		print("GameMain is null, waiting...")
		set_meta("pending_project_data", data)
		return
	
	game_main.load_blocks_from_data(data)
	game_main.load_scripts_from_data(data)
	# СУЩНОСТИ: их уже загружает load_blocks_from_data (см. GameMain).
	# Отдельный вызов нужен только на случай, если тот путь изменится —
	# повторная загрузка безопасна (entities просто перезаписываются), но
	# _rebuild_light_nodes пересоздал бы источники, поэтому проверяем.
	if game_main.get_entities().is_empty():
		game_main.load_entities_from_data(data)
	# Помечаем данные: GameMain увидит флаг и не станет грузить мир ВТОРОЙ
	# раз (это уничтожило бы только что созданные источники света).
	data["_loaded_by_connector"] = true
	blocks = game_main.blocks
	print("Blocks loaded: ", blocks.size(), ", scripts loaded: ", game_main.get_scripts().size(),
			", entities loaded: ", game_main.get_entities().size())

	_update_explorer()
	
	# Все инструменты переставляют ручки через единую функцию: она сама
	# выбирает центр модели или отдельный блок.
	_refresh_tool_handles(selected_id)
	
	if data.has("sky"):
		var sky_data = data.get("sky", {})
		# Не применяем дефолтное голубое небо из файла - оставляем то, что
		# настроено в сцене (иначе мир всегда становится «слишком голубым»).
		if not _is_default_sky(sky_data):
			_apply_sky(sky_data)
	
	# Время суток из раздела Lighting проекта (положение солнца)
	if data.has("lighting"):
		var lighting_data = data.get("lighting", {})
		if typeof(lighting_data) == TYPE_DICTIONARY and lighting_data.has("time"):
			time_of_day = clampf(float(lighting_data.get("time", 12.0)), 0.0, 24.0)
			_apply_time_of_day_to_sun()
	
	if selection:
		selection._update_blocks()
		print("Selection blocks updated")

func _is_default_sky(sky: Dictionary) -> bool:
	# Проверка, является ли небо из файла дефолтным (DEFAULT_SKY из
	# ProjectManager) - такое небо не перетираем, чтобы мир не синел.
	var top = str(sky.get("top_color", ""))
	var horizon = str(sky.get("horizon_color", ""))
	return top == "#4A90D9" and horizon == "#87CEEB"

func _on_project_saved(data: Dictionary):
	print("Project saved in Connector")

func set_explorer(explorer_node):
	explorer_ref = explorer_node
	print("✅ Explorer reference saved in Connector")
	if not blocks.is_empty():
		explorer_ref.update_blocks(blocks)
		print("✅ Explorer updated with existing blocks")

func setup_camera(camera: Camera3D):
	_camera = camera
	print("Camera set up")
	
	if move_tool:
		move_tool.camera = camera
	if resize_tool:
		resize_tool.camera = camera
	if rotate_tool:
		rotate_tool.camera = camera
	if selection:
		selection.camera = camera
	if game_main:
		game_main.camera = camera

func _create_world_if_missing():
	if not has_node("Ground"):
		# Невидимый страховочный пол: сама платформа теперь обычный блок
		# из default_world.json (видимый и сохраняемый в файл проекта).
		var body = StaticBody3D.new()
		body.name = "Ground"
		var shape = CollisionShape3D.new()
		shape.shape = BoxShape3D.new()
		shape.shape.size = Vector3(20, 0.5, 20)
		body.add_child(shape)
		body.position = Vector3(0, -0.25, 0)
		add_child(body)
		print("Ground collider created (invisible)")
	
	if not has_node("Sun"):
		var sun = DirectionalLight3D.new()
		sun.name = "Sun"
		sun.rotation = Vector3(-45, 30, 0)
		# Единая настройка света в духе Roblox ~2018 (Atmosphere.gd)
		Atmosphere.configure_sun(sun)
		add_child(sun)
		print("☀️ Sun created")
	
	# --- Атмосфера: ВСЕГДА перезаписываем окружение ---
	# Раньше здесь стояло `if not has_node("WorldEnvironment")`, и это было
	# ошибкой: нода WorldEnvironment уже ЗАПЕЧЕНА в Game.tscn со своим
	# старым небом, поэтому условие не выполнялось НИКОГДА и атмосфера
	# 2018 (с облаками) не применялась вовсе.
	var world_env: WorldEnvironment = null
	for n in get_children():
		if n is WorldEnvironment:
			world_env = n
			break
	if world_env == null:
		world_env = WorldEnvironment.new()
		world_env.name = "WorldEnvironment"
		add_child(world_env)
	# Атмосфера ставится здесь ЕДИНОЖДЫ. Раньше дополнительно вызывался
	# _apply_sky() прямо из _ready, а он пересобирал окружение и мог
	# затереть облака. Теперь источник истины один: небо из проекта
	# учитывается в _load_sky(), который умеет отличить дефолт от своего.
	world_env.environment = Atmosphere.build_environment(Atmosphere.is_night(time_of_day))
	print("🌤️ Atmosphere applied (2018, clouds)")
	
	# Солнце встаёт в позицию текущего времени суток
	_apply_time_of_day_to_sun()

func _load_sky():
	var world_env_node = find_child("WorldEnvironment", true, false)
	if world_env_node:
		var sky_env = file_io.load_sky_from_json()
		if sky_env:
			world_env_node.environment = sky_env
			print("Sky loaded")
	# ВАЖНО: _load_sky() выполняется ПОСЛЕ применения атмосферы и способен
	# её перезаписать окружением без облаков. Если в проекте небо дефолтное
	# (или отсутствует), возвращаем атмосферу 2018 — иначе облака пропадают.
	if not _sky_data_is_custom():
		world_env_node.environment = Atmosphere.build_environment(Atmosphere.is_night(time_of_day))
		print("🌤️ Atmosphere restored after sky load (clouds)")

# Применяет данные неба из проекта. Базовая атмосфера — из Atmosphere.gd;
# из проекта берём только ЦВЕТА неба, остальное (облака, дымка, туман, тон)
# остаётся согласованным с общим стилем.
func _apply_sky(sky_data: Dictionary):
	var world_env_node = find_child("WorldEnvironment", true, false)
	if world_env_node == null:
		return

	# Дефолтное небо проекта (DEFAULT_SKY) — не пользовательское: ставим
	# атмосферу как есть, вместе с облаками.
	if _is_default_sky(sky_data):
		world_env_node.environment = Atmosphere.build_environment(Atmosphere.is_night(time_of_day))
		print("Sky: default from project -> atmosphere (clouds)")
		return

	var env := Atmosphere.build_environment(Atmosphere.is_night(time_of_day))
	# ВАЖНО: небо теперь ShaderMaterial, а НЕ ProceduralSkyMaterial.
	# Приведение к ProceduralSkyMaterial давало null, и цвета из проекта
	# молча не применялись (остаток старого кода).
	var mat := env.sky.sky_material
	if mat is ShaderMaterial:
		var sm := mat as ShaderMaterial
		if sky_data.has("top_color"):
			sm.set_shader_parameter("sky_top", Color(sky_data["top_color"]))
		if sky_data.has("horizon_color"):
			sm.set_shader_parameter("sky_horizon", Color(sky_data["horizon_color"]))
		var gb := ""
		if sky_data.has("ground_bottom_color"):
			gb = str(sky_data["ground_bottom_color"])
		elif sky_data.has("ground_color"):
			gb = str(sky_data["ground_color"])
		if gb != "":
			# Снизу тот же градиент, что и сверху: ground_bottom получает
			# ВЕРХНИЙ цвет, а ground_horizon — цвет горизонта.
			sm.set_shader_parameter("ground_bottom",
				Color(str(sky_data.get("top_color", gb))))
		if sky_data.has("ground_horizon_color"):
			sm.set_shader_parameter("ground_horizon",
				Color(sky_data["ground_horizon_color"]))
		elif sky_data.has("horizon_color"):
			sm.set_shader_parameter("ground_horizon",
				Color(sky_data["horizon_color"]))

	world_env_node.environment = env
	print("Sky applied from project data")

# ==================== Время суток (раздел Lighting) ====================

# Изменение времени суток: положение солнца, яркость, тени + сохранение в проект.
func set_time_of_day(hour: float):
	time_of_day = clampf(hour, 0.0, 24.0)
	_apply_time_of_day_to_sun()
	if project_manager and project_manager.has_method("update_lighting"):
		project_manager.update_lighting({"time": time_of_day})
	print("🌗 Time of day: ", time_of_day, "h")

func get_time_of_day() -> float:
	return time_of_day


# ТИХОЕ применение времени суток — для цикла дня/ночи.
#
# Отличается от set_time_of_day() тем, что НЕ пишет в проект и НЕ печатает
# лог. Цикл дня зовёт это по 20 раз в секунду: обычный set_time_of_day
# забил бы консоль строками «🌗 Time of day» и постоянно писал файл
# проекта. Сохранение времени — отдельно, в save_project.
func apply_time_silent(hour_value: float) -> void:
	time_of_day = clampf(hour_value, 0.0, 24.0)
	_apply_time_of_day_to_sun()

# Ставит солнце (нода "Sun") по текущему времени суток.
# 6ч — восход (горизонт, восток), 12ч — зенит, 18ч — закат (горизонт, запад),
# 0/24ч — полночь (солнце под горизонтом, почти нет света и теней).
func _apply_time_of_day_to_sun():
	var sun = get_node_or_null("Sun")
	if sun == null:
		# НЕ тихий выход: отсутствие Sun означает, что свет не создан, и
		# время суток ни на что не влияет. Раньше здесь стоял просто return,
		# из-за чего баг с порядком инициализации был невидим.
		push_warning("_apply_time_of_day_to_sun: Sun node not found — lighting is not configured")
		return
	var elev_deg := sin(PI * (time_of_day - 6.0) / 12.0) * 90.0
	var azim_deg := -90.0 + (time_of_day / 12.0) * 180.0
	sun.rotation = Vector3(deg_to_rad(-elev_deg), deg_to_rad(azim_deg), 0)
	# Энергия и «ночность» — из единого модуля атмосферы
	sun.light_energy = Atmosphere.sun_energy_for_hour(time_of_day)
	sun.shadow_enabled = Atmosphere.shadows_on() and elev_deg > -8.0
	# Ночью меняем и небо с туманом, иначе ночь выглядит как день с тусклым
	# солнцем — в 2018 небо тоже уходило в тёмно-синий.
	_refresh_environment_for_time()

# Пересобирает окружение под текущее время суток: день/ночь различаются не
# только энергией солнца, но и небом, туманом и ambient (см. Atmosphere.gd).
# Переход ПЛАВНЫЙ: вместо булева «день/ночь» считаем долю ночи 0..1, иначе
# на границе рассвета небо менялось скачком.
func _refresh_environment_for_time():
	var world_env_node = find_child("WorldEnvironment", true, false)
	if world_env_node == null:
		return
	var night_t := Atmosphere.night_blend(time_of_day)
	var sun_node := get_node_or_null("Sun") as DirectionalLight3D

	# ДИСК СОЛНЦА нужно обновлять ВСЕГДА, даже если окружение не пересобирается.
	#
	# Раньше этот вызов стоял ПОСЛЕ раннего выхода ниже, и при повторном
	# обращении с тем же временем суток (night_t не изменился) функция
	# выходила, не передав направление солнца в шейдер. Диск солнца так и
	# не появлялся — хотя свет и тени работали.
	if sun_node != null and world_env_node.environment != null \
			and world_env_node.environment.sky != null:
		Atmosphere.apply_sun_to_sky(
			world_env_node.environment.sky.sky_material, sun_node, night_t)

	# Пересборка окружения — только при заметной смене дня/ночи.
	if absf(_env_night_t - night_t) < 0.01 and world_env_node.environment != null:
		return
	_env_night_t = night_t
	world_env_node.environment = Atmosphere.build_environment_blend(night_t)
	# После пересборки небо новое — направление солнца нужно задать заново
	if sun_node != null and world_env_node.environment.sky != null:
		Atmosphere.apply_sun_to_sky(
			world_env_node.environment.sky.sky_material, sun_node, night_t)
	# Пользовательские цвета неба из проекта имеют приоритет
	if project_manager and project_manager.has_method("get_project_data"):
		var pd = project_manager.get_project_data()
		if typeof(pd) == TYPE_DICTIONARY and pd.has("sky"):
			var sky_data = pd.get("sky", {})
			if typeof(sky_data) == TYPE_DICTIONARY and not sky_data.is_empty():
				_apply_sky(sky_data)

var _explorer_update_queued := false

func _update_explorer():
	print("=== UPDATING EXPLORER ===")
	if explorer_ref:
		# ОДНА перестройка дерева на все три списка.
		var ents: Array = game_main.get_entities() if game_main != null and game_main.has_method("get_entities") else []
		var scrs: Array = game_main.get_scripts() if game_main != null and game_main.has_method("get_scripts") else []
		if explorer_ref.has_method("update_all_chunked"):
			# Порционная перестройка: не держим кадр на большом проекте.
			explorer_ref.update_all_chunked(ents, scrs, blocks)
		elif explorer_ref.has_method("update_all"):
			explorer_ref.update_all(ents, scrs, blocks)
		else:
			if explorer_ref.has_method("update_entities"):
				explorer_ref.update_entities(ents)
			if explorer_ref.has_method("update_scripts"):
				explorer_ref.update_scripts(scrs)
			explorer_ref.update_blocks(blocks)
		print("Explorer updated: ", ents.size(), " entities, ",
				scrs.size(), " scripts, ", blocks.size(), " blocks")
	else:
		print("❌ No explorer reference!")

func _update_explorer_deferred() -> void:
	if _explorer_update_queued:
		return
	_explorer_update_queued = true
	call_deferred("_flush_explorer_update")

func _flush_explorer_update() -> void:
	_explorer_update_queued = false
	_update_explorer()

func _init_modules():
	if move_tool:
		return
	
	# Страховка: если ProjectManager не был найден в _ready (например, из-за
	# порядка инициализации), ищем ещё раз - иначе сохранение не работает.
	if project_manager == null:
		project_manager = _find_project_manager()
		if project_manager:
			print("✅ Connector: ProjectManager re-found in _init_modules")
	
	move_tool = MoveTool.new()
	add_child(move_tool)
	move_tool.init(self, _camera)
	
	resize_tool = ResizeTool.new()
	add_child(resize_tool)
	resize_tool.init(self, _camera)
	
	rotate_tool = RotateTool.new()
	add_child(rotate_tool)
	rotate_tool.init(self, _camera)
	
	selection = Selection.new()
	add_child(selection)
	selection.init(self, _camera, highlight_path, file_io)
	
	game_main = GameMain.new()
	add_child(game_main)
	game_main.init(self, _camera, project_manager, file_io)
	
	if has_meta("pending_project_data"):
		var data = get_meta("pending_project_data")
		print("Loading pending project data...")
		_on_project_loaded(data)
		remove_meta("pending_project_data")

func _load_blocks():
	if game_main == null:
		print("ERROR: GameMain is null!")
		return
	
	# Если блоки уже загружены (например, проект открыт до отложенного
	# вызова) - не пересоздаём сцену заново.
	if not blocks.is_empty():
		print("Blocks already loaded: ", blocks.size(), " - skipping _load_blocks")
		return
	
	if project_manager and not project_manager.current_project_data.is_empty():
		print("Loading blocks from ProjectManager")
		game_main.load_blocks_from_data(project_manager.current_project_data)
		# СУЩНОСТИ ГРУЗИМ ЗДЕСЬ ЖЕ.
		#
		# Это ОТЛОЖЕННЫЙ путь загрузки (call_deferred из _ready), и раньше
		# здесь восстанавливались ТОЛЬКО блоки. Модели и свет при этом
		# оставались пустыми: _update_explorer() ниже строил дерево без
		# них, а сами блоки получались без родителя, потому что модель,
		# к которой они относятся, не существовала. Отсюда «модель есть,
		# но детей в ней нет».
		game_main.load_entities_from_data(project_manager.current_project_data)
	else:
		print("Loading blocks from JSON file")
		game_main.load_blocks_from_json()
	
	blocks = game_main.blocks
	print("Total blocks loaded: ", blocks.size())
	
	# Пустой мир: подкладываем стартовую платформу из JSON, чтобы в любом
	# пустом мире редактора была платформа (она же попадает в save-файл).
	if blocks.is_empty():
		_load_default_world()
	
	_update_explorer()

const DEFAULT_WORLD_PATH = "res://default_world.json"

func _load_default_world():
	if not ResourceLoader.exists(DEFAULT_WORLD_PATH):
		print("🟫 Default world file not found: ", DEFAULT_WORLD_PATH)
		return
	var file = FileAccess.open(DEFAULT_WORLD_PATH, FileAccess.READ)
	if file == null:
		return
	var parsed = JSON.parse_string(file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY or not parsed.has("blocks"):
		return
	game_main.load_blocks_from_data(parsed)
	blocks = game_main.blocks
	print("🟫 Default platform loaded: ", blocks.size(), " blocks")

func get_blocks():
	return blocks

# Обновляет список блоков ПОСЛЕ восстановления мира (Undo/Redo).
#
# GameMain пересоздаёт все ноды, поэтому прежний массив указывает в
# удалённые объекты. Здесь подставляем свежий и сбрасываем выделение с
# ручками — они относятся к старым нодам.
func set_blocks(new_blocks: Array) -> void:
	blocks = new_blocks

# Точка экрана, где был клик ПКМ (для создания блока по лучу из меню).
# Vector2.INF — «не задана», тогда берётся текущая позиция курсора.
var _spawn_screen_point := Vector2.INF

# Последняя позиция курсора НАД 3D-видом (в координатах SubViewport).
# Нужна для вставки модели из AssetBox: кнопка "Add" находится на панели,
# и к моменту импорта живой курсор уже не над сценой. Запоминаем последнюю
# точку, где курсор реально был над вьюпортом, как это делается для меню ПКМ.
var _last_viewport_mouse := Vector2.INF
var _last_hover_window_pos := Vector2.INF
var _viewport_container_cache: SubViewportContainer = null

func _process(_delta: float) -> void:
	if _camera == null:
		return
	var tree := get_tree()
	if tree == null or tree.root == null:
		return
	var win_pos := tree.root.get_mouse_position()
	if win_pos == _last_hover_window_pos:
		return
	_last_hover_window_pos = win_pos
	var point := _viewport_point_from_window(win_pos)
	if point == Vector2.INF:
		return
	_last_viewport_mouse = point

# Точка курсора в координатах вьюпорта, только если он реально над ним.
func _viewport_point_from_window(win_pos: Vector2) -> Vector2:
	var vp := _camera.get_viewport() if _camera != null else null
	if vp == null:
		return Vector2.INF
	var container := _find_viewport_container()
	if container == null:
		return Vector2.INF
	var rect := container.get_global_rect()
	if not rect.has_point(win_pos):
		return Vector2.INF
	var vp_size := vp.get_visible_rect().size
	var local := win_pos - rect.position
	if rect.size.x > 0.0 and rect.size.y > 0.0:
		local = local * Vector2(vp_size.x / rect.size.x, vp_size.y / rect.size.y)
	return local

# Контейнер 3D-вьюпорта (SubViewportContainer с нашей камерой). Кэшируется,
# чтобы _process не обходил всё дерево каждый кадр.
func _find_viewport_container() -> SubViewportContainer:
	if _viewport_container_cache != null and is_instance_valid(_viewport_container_cache):
		return _viewport_container_cache
	var vp := _camera.get_viewport() if _camera != null else null
	if vp == null:
		return null
	var tree := get_tree()
	if tree == null or tree.root == null:
		return null
	var stack: Array[Node] = [tree.root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is SubViewportContainer:
			var svc := node as SubViewportContainer
			for ch in svc.get_children():
				if ch == vp:
					_viewport_container_cache = svc
					return svc
		for c in node.get_children():
			stack.append(c)
	return null

# Позиция для вставки модели из AssetBox: как у фигур — по лучу из камеры
# через последнюю точку курсора над 3D-видом. bottom_offset — расстояние от
# точки вставки (pivot модели) до её низа; по нему модель ставится НА
# поверхность, а не наполовину внутрь неё.
func get_model_spawn_position(bottom_offset: float) -> Vector3:
	var saved := _spawn_screen_point
	if _last_viewport_mouse != Vector2.INF:
		_spawn_screen_point = _last_viewport_mouse
	var pos := _get_spawn_position("Model", maxf(bottom_offset, 0.0))
	_spawn_screen_point = saved
	return pos

# Сохраняет точку клика ПЕРЕД открытием контекстного меню.
# Нужна, потому что меню закрывает обзор: к моменту выбора пункта курсор
# стоит над меню, и луч уходит не туда, куда щёлкали (см. _get_spawn_position).
func set_spawn_screen_point(point: Vector2) -> void:
	_spawn_screen_point = point


# Сбрасывает сохранённую точку клика после создания блока.
func clear_spawn_screen_point() -> void:
	_spawn_screen_point = Vector2.INF

func set_outline_mesh(mesh):
	outline_mesh = mesh

# Блок для ручек инструмента: сам выбранный, либо первый член сущности
# (Model/Group). Нужен, чтобы Move/Resize/Rotate работали и на модели.
func _tool_block_for(id: String):
	if id == "":
		return null
	for block in blocks:
		if is_instance_valid(block) and block.has_meta("id") and str(block.get_meta("id")) == id:
			return block
	var member_ids: Array = []
	if game_main and game_main.has_method("get_entity_member_ids"):
		member_ids = game_main.get_entity_member_ids(id)
	for block in blocks:
		if is_instance_valid(block) and block.has_meta("id") and member_ids.has(str(block.get_meta("id"))):
			return block
	return null

func _selection_frame_ref_for_ids(ids: Array) -> Node3D:
	if game_main == null or ids.is_empty():
		return null
	var first := str(ids[0])
	var root := ""
	if game_main.has_method("get_root_entity_id"):
		root = str(game_main.get_root_entity_id(first))
	if root == "" and game_main.has_method("_is_entity_id") and game_main._is_entity_id(first):
		root = first
	if root == "" or not game_main.has_method("get_primary_part") \
			or not game_main.has_method("get_block_by_id"):
		return null
	var ppid := str(game_main.get_primary_part(root))
	if ppid == "":
		return null
	var ref = game_main.get_block_by_id(ppid)
	if ref != null and is_instance_valid(ref):
		return ref
	return null

# Ставит ручки ВСЕХ активных инструментов в правильное место.
#
# Единая точка входа: раньше мув ставил стрелки по центру модели, а ресайз
# и поворот — по ПЕРВОМУ блоку (им передавался _tool_block_for, то есть один
# блок). Поэтому их ручки висели на блоке, а не по центру, и на моделях
# выглядели сбитыми.
#
# Теперь все три инструмента используют общий центр (общий AABB членов):
#   * один блок  -> центр и полуразмер этого блока;
#   * модель     -> get_entity_center + габариты всех членов.
func _refresh_tool_handles(selected_id: String) -> void:
	if selected_id == "":
		return

	var center := Vector3.ZERO
	var half := Vector3.ONE
	var anchor = _tool_block_for(selected_id)
	var have := false
	var single_block := false

	# 1) Модель или группа: центр и габариты по ВСЕМ её блокам.
	#
	# ВАЖНО: selected_id может быть id САМОЙ модели (её выбирают в Explorer),
	# и тогда _tool_block_for вернёт null — раньше из-за этого функция
	# выходила, не поставив ручки вообще.
	var root := ""
	if game_main != null and game_main.has_method("get_root_entity_id"):
		root = str(game_main.get_root_entity_id(selected_id))
	if root == "" and game_main != null and game_main.has_method("_is_entity_id"):
		if game_main._is_entity_id(selected_id):
			root = selected_id
	if root != "" and game_main != null and game_main.has_method("get_entity_member_ids") \
			and is_whole_model_selection(selected_id):
		var members: Array = game_main.get_entity_member_ids(root)
		if members.size() >= 1:
			var list := []
			for bid in members:
				for block in blocks:
					if is_instance_valid(block) and block.has_meta("id") \
							and str(block.get_meta("id")) == str(bid):
						list.append(block)
						break
			if not list.is_empty():
				center = _group_center(list)
				half = _group_half(list)
				anchor = list[0]
				have = true

	# 2) Обычный одиночный блок
	if not have and anchor != null and is_instance_valid(anchor):
		center = anchor.position
		# ПОЛУРАЗМЕР = РЕАЛЬНЫЙ РАЗМЕР БЛОКА, а не просто масштаб.
		#
		# Раньше стояло anchor.scale / 2.0. Для куба (меш 1x1x1) это верно,
		# но у SeatBlock меш толщиной 0.12, у SpawnBlock — 0.1, и при
		# scale = 1.0 «полуразмер» получался 0.5 м. Ручка ресайза по Y
		# вставала на полметра выше блока — «улетала в стратосферу».
		#
		# Теперь берём AABB меша и умножаем на масштаб: это фактический
		# габарит блока в мире.
		var mi := anchor as MeshInstance3D
		if mi != null and mi.mesh != null:
			half = mi.get_aabb().size * anchor.scale / 2.0
		else:
			half = anchor.scale / 2.0
		have = true
		single_block = true

	if not have:
		return

	if move_tool and move_tool.move_active:
		move_tool.create_move_arrows_for_center(center, half, anchor)
	if resize_tool and resize_tool.resize_active:
		resize_tool._create_resize_handles_for_center(center, half, anchor,
				single_block)
	if rotate_tool and rotate_tool.rotate_active:
		rotate_tool._create_rotate_rings_for_center(center, half, anchor)

func _explorer_selection_ids_for_blocks(ids: Array) -> Array:
	# Whole Model is off: keep the exact block rows the user selected. The
	# old code collapsed any selection covering a whole model into "E:<model>"
	# and Explorer then highlighted the model instead of the two chosen parts.
	if not select_whole_model:
		return ids.duplicate()
	var roots: Array = []
	var plain: Array = []
	if game_main == null:
		return ids.duplicate()
	var parent_by_id := {}
	var children_by_parent := {}
	var entity_ids := {}
	for block in game_main.blocks:
		if not is_instance_valid(block) or not block.has_meta("id"):
			continue
		var bid := str(block.get_meta("id"))
		var pid := str(block.get_meta("parent_id", ""))
		parent_by_id[bid] = pid
		if not children_by_parent.has(pid):
			children_by_parent[pid] = []
		(children_by_parent[pid] as Array).append(bid)
	for ent in game_main.entities:
		var eid := str(ent.get("Id", ""))
		if eid == "":
			continue
		var pid := str(ent.get("ParentId", ""))
		parent_by_id[eid] = pid
		entity_ids[eid] = true
		if not children_by_parent.has(pid):
			children_by_parent[pid] = []
		(children_by_parent[pid] as Array).append(eid)
	var selected := {}
	for raw in ids:
		selected[str(raw)] = true
	var root_cache := {}
	var members_cache := {}
	for raw in ids:
		var sid := str(raw)
		if sid.begins_with("E:"):
			if not roots.has(sid):
				roots.append(sid)
			continue
		if not root_cache.has(sid):
			root_cache[sid] = _root_from_parent_index(sid, parent_by_id, entity_ids)
		var root := str(root_cache[sid])
		if root == "":
			if not plain.has(sid):
				plain.append(sid)
			continue
		if not members_cache.has(root):
			members_cache[root] = _members_from_children_index(root, children_by_parent)
		var members: Array = members_cache[root]
		var all := not members.is_empty()
		for m in members:
			if not selected.has(str(m)):
				all = false
				break
		if all:
			var eid := "E:" + root
			if not roots.has(eid):
				roots.append(eid)
		elif not plain.has(sid):
			plain.append(sid)
	for pid in plain:
		roots.append(pid)
	return roots

func _root_from_parent_index(id: String, parent_by_id: Dictionary, entity_ids: Dictionary) -> String:
	var cur := id
	var seen := {}
	while cur != "" and not seen.has(cur) and parent_by_id.has(cur):
		seen[cur] = true
		var p := str(parent_by_id.get(cur, ""))
		if p == "":
			return cur if entity_ids.has(cur) else ""
		cur = p
	return ""

func _members_from_children_index(root: String, children_by_parent: Dictionary) -> Array:
	var out: Array = []
	var stack: Array = [root]
	while not stack.is_empty():
		var cur := str(stack.pop_back())
		for child in children_by_parent.get(cur, []):
			var cid := str(child)
			out.append(cid)
			stack.append(cid)
	return out

# Выделить несколько блоков сразу (модель/группа целиком): ставим обводки
# всем членам и помечаем выбранное (для инструментов).
func select_block_ids(ids: Array, sync_explorer: bool = true):
	var t0 := Time.get_ticks_msec()
	# ОДИН индекс id -> блок. Раньше для каждого id перебирались ВСЕ блоки
	# (O(N×M)) — выделение сложной модели из сотен блоков подвисало.
	var by_id: Dictionary = {}
	for block in blocks:
		if is_instance_valid(block) and block.has_meta("id"):
			by_id[str(block.get_meta("id"))] = block
	var list := []
	for bid in ids:
		var key := str(bid)
		if by_id.has(key):
			list.append(by_id[key])
	if not list.is_empty():
		selected_id = str(ids[0]) if not ids.is_empty() else ""
		# Ключ для MoveTool: по этому списку двигаются ВСЕ блоки модели,
		# а не только первый (см. MoveTool._start_drag -> get_multi_selection).
		multi_selected_ids = ids.duplicate()
		# Центр/полуразмер считаем ОДИН раз на все инструменты и обводку.
		var t_bounds := Time.get_ticks_msec()
		var bounds := _group_bounds(list)
		var center: Vector3 = bounds.get("center", Vector3.ZERO)
		var half: Vector3 = bounds.get("half", Vector3.ONE)
		print("[PERF] Connector.select_block_ids: bounds_ms=", Time.get_ticks_msec() - t_bounds)
		var t_sel := Time.get_ticks_msec()
		if selection:
			var frame := {"xf": Transform3D(Basis.IDENTITY, center), "size": half * 2.0}
			selection.select_blocks_unified(list, _selection_frame_ref_for_ids(ids), frame)
		print("[PERF] Connector.select_block_ids: selection_ms=", Time.get_ticks_msec() - t_sel)
		var anchor = list[0] if not list.is_empty() else null
		var t_tools := Time.get_ticks_msec()
		if move_tool and move_tool.move_active:
			move_tool.create_move_arrows_for_center(center, half, anchor)
		if resize_tool and resize_tool.resize_active:
			resize_tool._create_resize_handles_for_center(center, half, anchor)
		if rotate_tool and rotate_tool.rotate_active:
			rotate_tool._create_rotate_rings_for_center(center, half, anchor)
		print("[PERF] Connector.select_block_ids: tools_ms=", Time.get_ticks_msec() - t_tools)
		# Подсветка в Explorer.
		#
		# Для ВЫДЕЛЕНИЯ МОДЕЛИ ЦЕЛИКОМ подсвечиваем ОДНУ строку модели
		# (E:<id>), а не сотни строк её дочерних блоков. Раньше дерево
		# пыталось выделить каждый блок модели — это и выглядело как
		# «выделяется всё внутри», и сильно тормозило.
		var t_ex := Time.get_ticks_msec()
		if sync_explorer and explorer_ref:
			var explorer_ids: Array = _explorer_selection_ids_for_blocks(ids)
			if explorer_ref.has_method("select_ids"):
				explorer_ref.select_ids(explorer_ids)
			else:
				# Запасной путь для старого API: хотя бы первый элемент
				var first := str(ids[0]) if not ids.is_empty() else ""
				var is_entity := false
				if game_main and game_main.has_method("_is_entity_id"):
					is_entity = game_main._is_entity_id(first)
				if is_entity and explorer_ref.has_method("select_entity"):
					explorer_ref.select_entity(first)
				elif explorer_ref.has_method("select_block"):
					explorer_ref.select_block(first)
		print("[PERF] Connector.select_block_ids: explorer_ms=", Time.get_ticks_msec() - t_ex, " ids=", ids.size(), " total_ms=", Time.get_ticks_msec() - t0)
	else:
		_clear_selection()

func _group_bounds(list: Array) -> Dictionary:
	var min_p := Vector3.ZERO
	var max_p := Vector3.ZERO
	var started := false
	for b in list:
		if not is_instance_valid(b):
			continue
		var mi := b as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var aabb: AABB = mi.get_aabb()
		var gt := mi.global_transform
		for i in range(8):
			var p: Vector3 = gt * aabb.get_endpoint(i)
			if not started:
				min_p = p
				max_p = p
				started = true
			else:
				min_p = min_p.min(p)
				max_p = max_p.max(p)
	if not started:
		return {"center": Vector3.ZERO, "half": Vector3.ONE}
	return {"center": (min_p + max_p) * 0.5, "half": (max_p - min_p) * 0.5}

# Центр общего AABB списка блоков (мировые координаты)
func _group_center(list: Array) -> Vector3:
	return _group_bounds(list).get("center", Vector3.ZERO)

# Половина размера общего AABB (для отступа ручек-стрелок)
func _group_half(list: Array) -> Vector3:
	return _group_bounds(list).get("half", Vector3.ONE)

func save_block_to_json(block: MeshInstance3D):
	if game_main:
		game_main.save_block_to_json(block)

# Живой пересчёт подписей/декалей после изменения размера блока. Без этого
# AutoScale и Stretch запоминали габарит на момент загрузки: блок тянули,
# а текст оставался прежнего размера до перезапуска/пересохранения.
func refresh_components_for_block(block: MeshInstance3D):
	if game_main == null or block == null or not is_instance_valid(block):
		return
	game_main.refresh_component_fit_for_block(str(block.get_meta("id", "")))

# true, если текущее выделение — МОДЕЛЬ/ГРУППА ЦЕЛИКОМ, а не её дочерний
# блок. Нужно инструментам (Resize): ресайз дочернего блока не должен
# растягивать всю модель.
#
# Возможные случаи «модель целиком»:
#   * в Explorer выделена строка самой сущности (selected_entity_id);
#   * в 3D включён Whole Model и выделены ВСЕ члены модели;
#   * программно выделен id самой сущности.
# Одиночный клик по дочернему блоку (Explorer или вьюпорт с выключенным
# Whole Model) сюда НЕ попадает: selected_entity_id пуст, а мультивыбор
# содержит только этот блок.
func is_whole_model_selection(id: String = "") -> bool:
	var sel: String = selected_id if id == "" else id
	if sel == "" or game_main == null:
		return false
	var gm = game_main
	var root := ""
	if gm.has_method("_is_entity_id") and bool(gm._is_entity_id(sel)):
		root = sel
	elif gm.has_method("get_root_entity_id"):
		root = str(gm.get_root_entity_id(sel))
	if root == "":
		return false
	# 1) Строка сущности выбрана в Explorer.
	if explorer_ref != null and is_instance_valid(explorer_ref):
		var ex_eid := str(explorer_ref.get("selected_entity_id"))
		if ex_eid == root:
			return true
	# 2) Выделены все члены модели (клик во вьюпорте в режиме Whole Model
	#    или программный select_block_ids).
	if gm.has_method("get_entity_member_ids"):
		var members: Array = gm.get_entity_member_ids(root)
		if members.size() > 1 and multi_selected_ids.size() > 1 				and multi_selected_ids.size() == members.size():
			var all_members := true
			for mid in multi_selected_ids:
				if not members.has(str(mid)):
					all_members = false
					break
			if all_members:
				return true
	return false

func get_selected_id() -> String:
	return selected_id

func set_selected_id(id: String):
	selected_id = id

func set_select_mode(whole_model: bool):
	select_whole_model = whole_model

# ==================== UNDO: запись шага истории ====================
#
# Инструменты (Move/Resize/Rotate) зовут parent._push_undo(...), где parent —
# ЭТОТ Коннектор, а не EditorUI. Раньше методы _push_undo были только в
# редакторе, проверка has_method давала false, и история НЕ ЗАПИСЫВАЛАСЬ:
# в логе не появлялось ни одной строки «Undo point», а Ctrl+Z отвечал
# «Nothing to undo».
#
# Теперь это НАЧАЛО шага: состояние мира запоминается как «до». Конец шага
# (_commit_undo) вызывается при отпускании мыши — тогда же фиксируется
# «после» и шаг попадает в историю.
func _push_undo(label: String = "") -> bool:
	if game_main == null or not game_main.has_method("get_world_snapshot"):
		return false
	var snap: Dictionary = game_main.get_world_snapshot()
	# begin() сам закроет висящий шаг, если он остался от прерванного
	# действия, поэтому новая серия не «склеится» со старой.
	UndoHistory.begin(label, snap)
	print("↩️ Undo begin: ", label)
	return UndoHistory.has_pending()


# Конец шага истории: фиксируем состояние «после».
func _commit_undo() -> void:
	if game_main == null or not game_main.has_method("get_world_snapshot"):
		return
	UndoHistory.end(game_main.get_world_snapshot())

# Множественный выбор: подсветить все блоки списком.
#
# ВАЖНО: здесь же обновляем подсветку в Explorer — раньше этого не было,
# и после Ctrl+клика во вьюпорте в дереве оставалась выделенной ОДНА
# строка (её ставил select_block из предыдущего одиночного выбора).
func set_multi_selection(ids: Array):
	if ids.is_empty():
		_clear_selection()
		return
	multi_selected_ids = ids.duplicate()
	var list := []
	# ОДИН проход по блокам вместо O(N×M). При выделении сотен объектов
	# вложенный цикл «каждый id × каждый блок» давал заметный лаг.
	var by_id: Dictionary = {}
	for block in blocks:
		if is_instance_valid(block) and block.has_meta("id"):
			by_id[str(block.get_meta("id"))] = block
	for bid in ids:
		var key := str(bid)
		if by_id.has(key):
			list.append(by_id[key])
	if list.is_empty():
		_clear_selection()
		return
	selected_id = str(ids[0])
	if selection:
		# Для нескольких объектов — одна обводка по общему AABB, как у
		# модели целиком. Отдельные рамки на каждый блок визуально
		# сливались и не показывали границы группы.
		if list.size() > 1:
			selection.select_blocks_unified(list, _selection_frame_ref_for_ids(ids))
		else:
			selection.select_blocks(list)
	# Ручки активного инструмента — по ЦЕНТРУ группы. Раньше
	# set_multi_selection их вообще не обновлял: после Ctrl+клика стрелки
	# оставались на старом блоке (или исчезали), и двигать группу было
	# нечем, хотя сам список выбранных блоков был верным.
	var bounds := _group_bounds(list)
	var center: Vector3 = bounds.get("center", Vector3.ZERO)
	var half: Vector3 = bounds.get("half", Vector3.ONE)
	var anchor: Node3D = list[0]
	if move_tool and move_tool.move_active:
		move_tool.create_move_arrows_for_center(center, half, anchor)
	if resize_tool and resize_tool.resize_active:
		resize_tool._create_resize_handles_for_center(center, half, anchor)
	if rotate_tool and rotate_tool.rotate_active:
		rotate_tool._create_rotate_rings_for_center(center, half, anchor)
	# Подсветка ВСЕХ строк в Explorer (см. SceneExplorer.select_ids)
	if explorer_ref and explorer_ref.has_method("select_ids"):
		explorer_ref.select_ids(_explorer_selection_ids_for_blocks(ids))

func get_multi_selection() -> Array:
	return multi_selected_ids

func select_block(block_id: String, keep_multi: bool = true):
	print("🔍 Connector.select_block() CALLED with id: ", block_id)
	# ФОКУС В EXPLORER — ЗДЕСЬ, а не в отдельных обработчиках.
	#
	# Через эту функцию проходит ЛЮБОЙ выбор блока: клик во вьюпорте,
	# клик в дереве, добавление, дублирование, выбор из скрипта. Раньше
	# фокус пытались вешать в EditorUIBuilder._handle_viewport_press, но
	# клики в 3D идут другим путём (см. «🎯 3D click block» в логе) и до
	# него не доходили — прокрутка не срабатывала вовсе.
	#
	# Выделение из САМОГО дерева не трогаем: там пользователь уже смотрит
	# на нужную строку, а принудительная прокрутка мешала бы свёртывать
	# модели (клик по стрелке тоже даёт выбор).
	if explorer_ref != null and is_instance_valid(explorer_ref) \
			and explorer_ref.has_method("focus_object"):
		var from_tree := false
		if explorer_ref.has_method("came_from_explorer_click"):
			from_tree = bool(explorer_ref.came_from_explorer_click())
		if not from_tree:
			explorer_ref.focus_object(block_id)
	# Одиночный выбор СНИМАЕТ мультивыбор — но НЕ если этот блок уже в нём.
	#
	# Ctrl+клик во вьюпорте идёт цепочкой: сначала set_multi_selection(),
	# затем (через Explorer) одиночный select_block для того же блока.
	# Безусловный clear() обнулял список, и дальше перемещался один объект.
	if keep_multi and multi_selected_ids.has(block_id):
		selected_id = block_id
		return
	# Обычный клик (не Ctrl/Shift) по одному из выделенных блоков должен
	# свернуть мультивыбор до этого блока. keep_multi остаётся true для
	# программной цепочки «Explorer выбрал тот же блок после Ctrl+клика».
	multi_selected_ids.clear()
	selected_id = block_id
	
	# Подстраховка: если локальный список устарел, перечитываем из мира
	if blocks.is_empty() and has_method("get_blocks"):
		blocks = get_blocks()
	if blocks.is_empty():
		print("🔍 Blocks is EMPTY!")
		return
	
	var target_block = null
	for block in blocks:
		if is_instance_valid(block) and block.has_meta("id"):
			# str(): id может прийти как int/float/StringName — сравниваем строкой
			if str(block.get_meta("id")) == block_id:
				target_block = block
				print("🔍 ✅ BLOCK FOUND!")
				break
	
	# Обводку строит Selection (у него свой актуальный список blocks).
	# target_block здесь нужен только для ручек инструментов ниже.
	if selection:
		selection.on_selection_changed(block_id)
		print("🔍 ✅ Selection called")
		if explorer_ref and explorer_ref.has_method("select_block"):
			explorer_ref.select_block(block_id)
		
		if target_block:
			if move_tool and move_tool.move_active:
				move_tool.create_move_arrows(target_block)
			if resize_tool and resize_tool.resize_active:
				resize_tool._create_resize_handles(target_block)
			if rotate_tool and rotate_tool.rotate_active:
				rotate_tool._create_rotate_rings(target_block)
		else:
			print("🔍 ❌ Block NOT found for id: ", block_id)
			# Если и Selection не нашёл блок — снимаем выделение
			if selection.get_outline_count() == 0:
				_clear_selection()
	else:
		print("🔍 ❌ Selection is NULL!")

# Прямая подсветка списком без побочных эффектов (для Explorer/UI):
# строит обводки напрямую через Selection.select_blocks — не зависит от
# поиска target_block в Connector.select_block.
func highlight_blocks(ids: Array):
	var want := str(ids[0]) if not ids.is_empty() else ""
	# Отложенный вызов может устареть: не перебиваем более новый выбор.
	if want != "" and selected_id != "" and want != selected_id and not multi_selected_ids.has(want):
		print("🔍 highlight_blocks: stale, skip (want=", want, " cur=", selected_id, ")")
		return
	var by_id: Dictionary = {}
	for block in blocks:
		if is_instance_valid(block) and block.has_meta("id"):
			by_id[str(block.get_meta("id"))] = block
	var list := []
	for bid in ids:
		var key := str(bid)
		if by_id.has(key):
			list.append(by_id[key])
	if not list.is_empty() and selection:
		selected_id = want
		# Для нескольких блоков — ОДНА общая рамка, а не 12 рёбер на
		# каждый блок (иначе на большой модели создаются тысячи нод).
		if list.size() > 1:
			selection.select_blocks_unified(list, _selection_frame_ref_for_ids(ids))
		else:
			selection.select_blocks(list)
		print("🔍 highlight_blocks: ", list.size(), " outline(s)")
	else:
		print("🔍 highlight_blocks: no blocks found")
		# Устаревший отложенный вызов не должен снимать текущее выделение.
		if selected_id == "" or want == selected_id or ids.is_empty():
			_clear_selection()

func _clear_selection():
	selected_id = ""
	multi_selected_ids.clear()
	if selection:
		selection.clear_selection()
	if explorer_ref and explorer_ref.has_method("select_block"):
		explorer_ref.select_block("")
	
	if move_tool:
		move_tool._remove_move_arrows()
	
	if resize_tool:
		resize_tool._remove_resize_handles()
	
	if rotate_tool:
		rotate_tool._remove_rotate_rings()

func clear_selection():
	# Публичная обёртка для снятия выделения (дефокуса) из UI
	_clear_selection()

func get_selected_block() -> MeshInstance3D:
	if selected_id == "":
		return null
	for block in blocks:
		if is_instance_valid(block) and block.has_meta("id"):
			if str(block.get_meta("id")) == selected_id:
				return block
	return null

func update_block_property(prop: String, value):
	if game_main == null:
		return

	# МУЛЬТИВЫБОР: свойства нескольких ГЕОМЕТРИЧЕСКИХ ФИГУР.
	#
	# Позиция применяется как смещение относительно «главного» блока —
	# иначе все фигуры схлопнулись бы в одну точку. Размер, поворот,
	# цвет, прозрачность и материал ставятся абсолютно всем.
	if multi_selected_ids.size() > 1:
		var targets := _multi_block_nodes()
		if targets.size() == multi_selected_ids.size():
			var primary := get_selected_block()
			var delta_axis := -1
			if prop == "x":
				delta_axis = 0
			elif prop == "y":
				delta_axis = 1
			elif prop == "z":
				delta_axis = 2
			# Смещение считаем ОДИН РАЗ до цикла: после первого обновления
			# позиция «главного» блока уже новая, и повторный расчёт давал
			# нулевое смещение для остальных фигур.
			var delta := 0.0
			if delta_axis >= 0 and primary != null and is_instance_valid(primary):
				delta = float(value) - primary.position[delta_axis]
			for b in targets:
				if not is_instance_valid(b):
					continue
				var v = value
				if delta_axis >= 0:
					v = b.position[delta_axis] + delta
				if game_main.has_method("update_block_property"):
					game_main.update_block_property(b, prop, v)
				if prop.begins_with("size_"):
					_refresh_block_uv(b)
			return
		# Смешанный выбор — не трогаем ни один объект.
		return

	var block = get_selected_block()
	if block == null:
		return
	if game_main.has_method("update_block_property"):
		game_main.update_block_property(block, prop, value)
	# ИЗМЕНЕНИЕ РАЗМЕРА -> пересчёт масштаба текстуры.
	#
	# uv1_scale задаётся при создании материала и сам по себе не меняется.
	# При правке Size в панели свойств блок менял масштаб, а текстура
	# оставалась «рассчитанной» на старый размер и растягивалась.
	if prop.begins_with("size_"):
		_refresh_block_uv(block)


# Блоки текущего мультивыбора. Если среди id есть сущность/свет/текст —
# возвращаем пустой список: массово править разрешено только фигуры.
func _multi_block_nodes() -> Array:
	var out: Array = []
	# Один индекс id -> блок, без повторного прохода по всем блокам.
	var by_id: Dictionary = {}
	for block in blocks:
		if is_instance_valid(block) and block.has_meta("id"):
			by_id[str(block.get_meta("id"))] = block
	for bid in multi_selected_ids:
		var sid := str(bid)
		if sid == "" or sid.begins_with("E:"):
			return []
		if game_main != null and game_main.has_method("get_entity") \
				and not game_main.get_entity(sid).is_empty():
			return []
		if not by_id.has(sid):
			return []
		out.append(by_id[sid])
	return out


func _refresh_block_uv(block) -> void:
	if block == null or not is_instance_valid(block):
		return
	var mat: Material = block.get_surface_override_material(0)
	if mat == null:
		mat = block.get_active_material(0)
	if mat != null:
		Materials.refresh_uv_scale(mat, block.scale)

# Изменение свойства компонента Light (Range/Brightness/Color/Angle/LightType)
func update_light_property(entity_id: String, prop: String, value) -> bool:
	if game_main and game_main.has_method("update_light_property"):
		return game_main.update_light_property(entity_id, prop, value)
	return false

# Изменение свойства компонента Sound (Path/Volume/Range/Enabled/Looped)
func update_sound_property(entity_id: String, prop: String, value) -> bool:
	if game_main and game_main.has_method("update_sound_property"):
		return game_main.update_sound_property(entity_id, prop, value)
	return false

# Изменение свойства компонента TextLabel (Text/Face/Color/FontSize/...)
func update_text_property(entity_id: String, prop: String, value) -> bool:
	if game_main and game_main.has_method("update_text_property"):
		return game_main.update_text_property(entity_id, prop, value)
	return false

# Изменение свойства компонента ClickDetector (LeftClick/RightClick/...)
func update_click_property(entity_id: String, prop: String, value) -> bool:
	if game_main and game_main.has_method("update_click_property"):
		return game_main.update_click_property(entity_id, prop, value)
	return false

func update_decal_property(entity_id: String, prop: String, value) -> bool:
	if game_main and game_main.has_method("update_decal_property"):
		return game_main.update_decal_property(entity_id, prop, value)
	return false

func update_physicsmove_property(entity_id: String, prop: String, value) -> bool:
	if game_main and game_main.has_method("update_physicsmove_property"):
		return game_main.update_physicsmove_property(entity_id, prop, value)
	return false

func update_weld_property(entity_id: String, prop: String, value) -> bool:
	if game_main and game_main.has_method("update_weld_property"):
		return game_main.update_weld_property(entity_id, prop, value)
	return false

func update_value_property(entity_id: String, prop: String, value) -> bool:
	if game_main and game_main.has_method("update_value_property"):
		return game_main.update_value_property(entity_id, prop, value)
	return false

# Проиграть/остановить звуковой компонент (панель свойств)
func sound_play(entity_id: String) -> bool:
	if game_main and game_main.has_method("sound_play"):
		return game_main.sound_play(entity_id)
	return false

func sound_preview(entity_id: String) -> bool:
	if game_main and game_main.has_method("sound_preview"):
		return game_main.sound_preview(entity_id)
	return false

func sound_stop(entity_id: String) -> bool:
	if game_main and game_main.has_method("sound_stop"):
		return game_main.sound_stop(entity_id)
	return false

# Убирает ручки активных инструментов (для драга мышью напрямую из вьюпорта),
# НЕ трогая выделение и обводки Selection — ручки не «повисают» на старом месте.
func remove_tool_handles():
	if move_tool:
		move_tool._remove_move_arrows()
	if resize_tool:
		resize_tool._remove_resize_handles()
	if rotate_tool:
		rotate_tool._remove_rotate_rings()

# Пересоздаёт ручки активных инструментов на текущем выделении
# (после paste/duplicate, чтобы гизмо не оставались на старом месте).
func refresh_tool_handles():
	var list := _selected_block_nodes()
	if list.is_empty():
		return
	if move_tool and move_tool.move_active:
		move_tool._remove_move_arrows()
		move_tool.create_move_arrows_for_center(
			_group_bounds(list).get("center", Vector3.ZERO), _group_bounds(list).get("half", Vector3.ONE), list[0])
	if resize_tool and resize_tool.resize_active:
		resize_tool._remove_resize_handles()
		resize_tool._create_resize_handles(list[0])
	if rotate_tool and rotate_tool.rotate_active:
		rotate_tool._remove_rotate_rings()
		rotate_tool._create_rotate_rings(list[0])

# Ноды блоков текущего выделения (мультивыбор или одиночный)
func _selected_block_nodes() -> Array:
	var list: Array = []
	var ids: Array = multi_selected_ids
	if ids.is_empty() and selected_id != "":
		ids = [selected_id]
	for bid in ids:
		for block in blocks:
			if is_instance_valid(block) and block.has_meta("id") \
					and str(block.get_meta("id")) == str(bid):
				list.append(block)
				break
	return list

# Одиночный блок — обёртка над групповым копированием
func copy_block_params(block_id: String):
	copy_blocks_params([block_id])

# Копирует группу блоков (по id) во внутренний буфер
func copy_blocks_params(ids: Array):
	if game_main == null:
		return
	var list: Array = []
	for bid in ids:
		var b = game_main.get_block_by_id(str(bid))
		if b != null:
			list.append(game_main.get_block_metadata(b).duplicate(true))
	block_clipboard = list
	_paste_offset = 1
	print("📋 Copied blocks: ", list.size())

func has_block_clipboard() -> bool:
	return not block_clipboard.is_empty()

func cut_block(block_id: String):
	cut_blocks([block_id])

# Вырезать группу блоков: копировать в буфер и удалить все
func cut_blocks(ids: Array):
	copy_blocks_params(ids)
	for bid in ids:
		remove_block(str(bid))

func remove_block(block_id: String):
	if game_main == null:
		return
	var block = game_main.get_block_by_id(block_id)
	if block == null:
		return
	if str(block_id) == selected_id:
		_clear_selection()
	game_main.remove_block(block)
	blocks = game_main.blocks
	_update_explorer()
	print("🗑️ Block removed: ", block_id)

func duplicate_block(block_id: String, at_original: bool = false, offset := Vector3(1, 0, 1), select_new: bool = true, refresh_explorer: bool = true) -> MeshInstance3D:
	if game_main == null:
		return null
	var block = game_main.get_block_by_id(block_id)
	if block == null:
		return null
	var new_block = game_main.duplicate_block(block, at_original, offset)
	if new_block:
		blocks = game_main.blocks
		if refresh_explorer:
			_update_explorer_deferred()
		if select_new and new_block.has_meta("id"):
			select_block(str(new_block.get_meta("id")), false)
		print("🧬 Block duplicated")
	return new_block

func rename_block(block_id: String, new_name: String):
	if game_main == null:
		return
	var block = game_main.get_block_by_id(block_id)
	if block == null:
		return
	game_main.rename_block(block, new_name)
	_update_explorer()
	print("✏️ Block renamed: ", new_name)

# target != Vector3.INF — вставка в точку прицела камеры (центр копии на
# эту точку, низ группы на поверхность). target == INF — старая «гусеничка».
func paste_block_from_clipboard(target: Vector3 = Vector3.INF) -> MeshInstance3D:
	if game_main == null or block_clipboard.is_empty():
		print("📋 Clipboard has no block params")
		return null
	var use_target := target != Vector3.INF
	var delta := _clipboard_target_delta(target) if use_target else Vector3.ZERO
	var created: Array = []
	if game_main.has_method("begin_bulk_sync"):
		game_main.begin_bulk_sync()
	for meta in block_clipboard:
		var m = meta.duplicate(true)
		if use_target:
			m["x"] = float(m.get("x", 0.0)) + delta.x
			m["y"] = float(m.get("y", 0.0)) + delta.y
			m["z"] = float(m.get("z", 0.0)) + delta.z
		else:
			# «Гусеничка»: каждая следующая вставка смещается дальше
			var off = 1.0 * _paste_offset
			m["x"] = float(m.get("x", 0.0)) + off
			m["z"] = float(m.get("z", 0.0)) + off
		var b = game_main.add_block_from_metadata(m)
		if b:
			created.append(b)
	if game_main.has_method("end_bulk_sync"):
		game_main.end_bulk_sync()
	_paste_offset += 1
	blocks = game_main.blocks
	_update_explorer()
	var first: MeshInstance3D = created[0] if not created.is_empty() else null
	if not created.is_empty():
		var new_ids: Array = []
		for b in created:
			if b.has_meta("id"):
				new_ids.append(str(b.get_meta("id")))
		set_multi_selection(new_ids)
		refresh_tool_handles()
	print("📋 Pasted blocks: ", created.size())
	return first

# Дельта смещения: центр XZ копии -> target.x/z, низ группы -> target.y
func _clipboard_target_delta(target: Vector3) -> Vector3:
	var cx := 0.0
	var cz := 0.0
	var bottom := INF
	var n := 0
	for meta in block_clipboard:
		if typeof(meta) != TYPE_DICTIONARY:
			continue
		cx += float(meta.get("x", 0.0))
		cz += float(meta.get("z", 0.0))
		var y := float(meta.get("y", 0.0))
		var sy := float(meta.get("size_y", 1.0))
		bottom = minf(bottom, y - sy * 0.5)
		n += 1
	if n == 0:
		return Vector3.ZERO
	cx /= n
	cz /= n
	if bottom == INF:
		bottom = 0.0
	return Vector3(target.x - cx, target.y - bottom, target.z - cz)

func add_block(shape_name: String = "Cube", parent_id: String = ""):
	print("🧊 Adding block: ", shape_name, " parent=", parent_id)
	if game_main == null:
		print("GameMain not initialized!")
		return
	if blocks.is_empty() and game_main.blocks.is_empty():
		# Страховка: синхронизируем список блоков из GameMain
		blocks = game_main.blocks
	
	# Позиция по ЛУЧУ на ближайшую поверхность (см. _get_spawn_position)
	var spawn_pos = _get_spawn_position(shape_name)
	# Точка клика ПКМ использована — сбрасываем, чтобы следующее создание
	# (например, из панели «Add Cube») снова брало живой курсор.
	clear_spawn_screen_point()
	var block = game_main.add_block(shape_name, spawn_pos)
	if block == null:
		print("❌ Failed to create block!")
		return
	# Блок создан внутри Model/Group — сразу назначаем родителя
	if parent_id != "" and block.has_meta("id") and game_main.has_method("set_parent"):
		game_main.set_parent(str(block.get_meta("id")), parent_id, "block")
	
	blocks = game_main.blocks
	_update_explorer()
	
	# Файл на диск НЕ пишем при добавлении - только Ctrl+S сохраняет проект.
	# Иначе каждое действие перезаписывало бы файл, и «открыть проект»
	# возвращало бы текущее состояние вместо последней сохранённой версии.
	
	if block.has_meta("id"):
		select_block(str(block.get_meta("id")))

# Позиция для НОВОГО блока: луч из камеры через КУРСОР до ближайшей поверхности.
#
# Раньше блок ставился в фиксированную точку: камера + 4 м вперёд, всегда
# на полу (y = 0.5). Из-за этого он появлялся в воздухе перед камерой и не
# попадал туда, куда показывает курсор.
#
# Теперь, как в Roblox Studio:
#   * луч идёт из камеры в точку под курсором;
#   * первая преграда (блок или пол) — это поверхность, на которую ставим;
#   * блок центрируется по попавшей точке и поднимается на ПОЛОВИНУ своей
#     высоты, то есть встаёт НА поверхность, а не наполовину внутрь неё.
#
# Чистая пустота под курсором (луча не во что) — блок ставится на пол перед
# камерой, как раньше, чтобы он не появлялся «в никуда».
func _get_spawn_position(shape_name: String = "Cube", half_h_override: float = -1.0) -> Vector3:
	# Полувысота блока: на столько поднимаем центр над поверхностью.
	# Для модели half_h_override — расстояние от её pivot до низа.
	var half_h := 0.5
	if half_h_override >= 0.0:
		half_h = half_h_override
	elif game_main != null and game_main.has_method("get_shape_half_height"):
		half_h = float(game_main.get_shape_half_height(shape_name))

	if _camera == null:
		return Vector3(0, half_h, 0)

	var world_3d = _camera.get_world_3d()
	if world_3d == null:
		return Vector3(0, half_h, 0)
	var space = world_3d.direct_space_state
	if space == null:
		return Vector3(0, half_h, 0)

	# ЭКРАННАЯ ТОЧКА ДЛЯ ЛУЧА — ВСЕГДА ПО КУРСОРУ В ОКНЕ.
	#
	# vp.get_mouse_position() у SubViewport даёт координаты ВНУТРИ него и
	# вне вьюпорта бывает невалидным. Поэтому берём позицию курсора в
	# ОКНЕ и переводим в систему SubViewport вручную: вычитаем позицию
	# контейнера и учитываем масштаб (stretch).
	#
	# Раньше при курсоре вне вьюпорта (например, над тулбаром при нажатии
	# «Add Element») брался ЦЕНТР экрана — блок появлялся в середине вида.
	var screen := _window_mouse_to_viewport()
	var vp := _camera.get_viewport()
	var vp_size := vp.get_visible_rect().size
	screen.x = clampf(screen.x, -vp_size.x, vp_size.x * 2.0)
	screen.y = clampf(screen.y, -vp_size.y, vp_size.y * 2.0)

	var origin := _camera.project_ray_origin(screen)
	var dir := _camera.project_ray_normal(screen)
	if dir.length() < 0.0001:
		dir = -_camera.global_transform.basis.z
	dir = dir.normalized()
	# ────────────────────────────────────────────────────────────────────
	# СОХРАНЁННАЯ ТОЧКА ЛУЧА ПРИОРИТЕТНЕЕ КУРСОРА.
	#
	# Меню ПКМ вызывается ПОСЛЕ отпускания кнопки, и в момент выбора пункта
	# курсор уже стоит над МЕНЮ, а не над поверхностью в 3D. Поэтому
	# get_mouse_position() даёт точку на меню, и все фигуры создавались под
	# ним (визуально — «в блоке внизу»), а не там, куда щёлкали.
	#
	# EditorUI сохраняет позицию БЕЗ имён и параметров при открытии меню
	# (см. _show_viewport_context_menu → set_spawn_screen_point) и сбрасывает
	# её после создания блока.
	if _spawn_screen_point != Vector2.INF:
		screen = _spawn_screen_point
		origin = _camera.project_ray_origin(screen)
		dir = _camera.project_ray_normal(screen)
		if dir.length() < 0.0001:
			dir = -_camera.global_transform.basis.z
		dir = dir.normalized()

	var q := PhysicsRayQueryParameters3D.new()
	q.from = origin
	q.to = origin + dir * 100000.0
	q.collision_mask = 1
	q.collide_with_areas = false
	q.collide_with_bodies = true
	# ИСКЛЮЧАЕМ БЛОКИ СУЩНОСТЕЙ, если они уже созданы? Нет: луч должен
	# попадать в ЛЮБУЮ поверхность, включая блоки моделей.
	var res = space.intersect_ray(q)

	if res.is_empty():
		# ПУСТОТА ПОД КУРСОРОМ — ставим на пол перед камерой.
		#
		# ВАЖНО: раньше здесь было flat.y = half_h, то есть блок ставился
		# центром на высоту собственной полувысоты — «в воздухе» над полом
		# или внутри него. Для форм с большой полувысотой (куб/сфера 0.5)
		# это случайно совпадало с полом, а для тора/площадок нет —
		# отсюда «нормально только куб и сфера».
		#
		# Теперь ищем пол ЛУЧОМ ВНИЗ из точки перед камерой: центр ставится
		# на найденную поверхность плюс half_h.
		var fwd := -_camera.global_transform.basis.z
		fwd.y = 0.0
		if fwd.length() < 0.001:
			fwd = Vector3.FORWARD
		fwd = fwd.normalized()
		var flat := _camera.global_position + fwd * 4.0
		flat.x = snapped(flat.x, 0.5)
		flat.z = snapped(flat.z, 0.5)
		# Луч вниз из точки над головой камеры
		var down_from := Vector3(flat.x, _camera.global_position.y + 10.0, flat.z)
		var down_q := PhysicsRayQueryParameters3D.new()
		down_q.from = down_from
		down_q.to = down_from + Vector3.DOWN * 2000.0
		down_q.collision_mask = 1
		down_q.collide_with_areas = false
		down_q.collide_with_bodies = true
		var floor_hit = space.intersect_ray(down_q)
		var floor_y := 0.0
		if not floor_hit.is_empty():
			floor_y = float((floor_hit["position"] as Vector3).y)
		flat.y = floor_y + half_h
		print("🎯 spawn ", shape_name, " (no hit under cursor): floor_y=",
				floor_y, " half_h=", half_h, " -> pos=", flat)
		return flat

	# Центр блока — на ПОВЕРХНОСТИ под курсором (сетка 0.5 по XZ).
	#
	# ТА ЖЕ ФОРМУЛА, ЧТО У КУБА — она работает для всех форм, если
	# полувысота (half_h) взята из get_shape_half_height.
	#
	# Луч приходит СВЕРХУ (камера смотрит на пол сверху), поэтому hit.y —
	# это ВЕРХ поверхности. Прибавляем half_h, получаем центр блока, и он
	# стоит ровно на грани.
	var hit: Vector3 = res["position"]
	var out := Vector3(
		snapped(hit.x, 0.5),
		hit.y + half_h,
		snapped(hit.z, 0.5))
	# ДИАГНОСТИКА: видно точку попадания, полувысоту и итог. Без неё
	# «сфера работает, тор нет» невозможно отличить ошибку half_h от
	# ошибки луча или от неверной точки экрана.
	var collider_name := "?"
	if res.has("collider") and res["collider"] is Node:
		collider_name = str((res["collider"] as Node).get_parent().name)
	print("🎯 spawn ", shape_name, ": half_h=", half_h,
			" hit=", hit, " used_screen=", (_spawn_screen_point != Vector2.INF),
			" collider=", collider_name, " -> pos=", out)
	return out

# RID коллайдеров, которые не должны перехватывать луч при создании блока.
# Пока пусто: новый блок ещё не существует, а ручки инструментов — Area3D
# и в collision_mask = 1 не попадают.
func _spawn_excluded_rids() -> Array:
	return []


# Позиция курсора в системе SubViewport 3D-вида.
#
# Курсор берём из ОКНА (DisplayServer), потому что SubViewport
# возвращает координаты только пока курсор внутри него. Затем переводим:
#   * вычитаем глобальную позицию контейнера вьюпорта;
#   * делим на коэффициент растяжения (SubViewportContainer.stretch).
#
# Если контейнер не найден — возвращаем центр вьюпорта.
func _window_mouse_to_viewport() -> Vector2:
	var vp := _camera.get_viewport() if _camera != null else null
	var vp_size := vp.get_visible_rect().size if vp != null else Vector2(800, 600)
	# Мышь в координатах ОКНА
	var win_pos := Vector2.ZERO
	var tree := get_tree()
	if tree != null and tree.root != null:
		win_pos = tree.root.get_mouse_position()
	var container := _find_viewport_container()
	if container == null:
		return vp_size * 0.5
	var local := win_pos - container.get_global_rect().position
	# Учитываем растяжение: при stretch=true размер контейнера и вьюпорта
	# различаются, и координаты нужно масштабировать.
	if container.size.x > 0.0 and container.size.y > 0.0:
		local = local * Vector2(
			vp_size.x / container.size.x,
			vp_size.y / container.size.y)
	return local

func set_move_active(active: bool):
	print("🔧 Move tool active: ", active)
	if move_tool:
		move_tool.set_move_active(active)
	else:
		print("MoveTool not initialized!")

func set_resize_active(active: bool):
	print("📐 Resize tool active: ", active)
	if resize_tool:
		resize_tool.set_resize_active(active)
	else:
		print("ResizeTool not initialized!")

func set_rotate_active(active: bool):
	print("🔄 Rotate tool active: ", active)
	if rotate_tool:
		rotate_tool.set_rotate_active(active)
	else:
		print("RotateTool not initialized!")

func activate_only_tool(tool_name: String):
	print("🔄 Activating only tool: ", tool_name)
	
	# Отключаем ВСЕ инструменты
	if move_tool:
		move_tool.set_move_active(false)
		move_tool._remove_move_arrows()
	if resize_tool:
		resize_tool.set_resize_active(false)
		resize_tool._remove_resize_handles()
	if rotate_tool:
		rotate_tool.set_rotate_active(false)
		rotate_tool._remove_rotate_rings()
	
	# Включаем нужный ("select"/"none" — ничего: это режим выделения + драг)
	#
	# ВАЖНО: ручки ставит ЕДИНАЯ _refresh_tool_handles() — она сама решает,
	# по центру модели их рисовать или по блоку.
	#
	# Раньше здесь стоял _tool_block_for(), который возвращает ОДИН блок, —
	# поэтому ручки ресайза и поворота висели на первом блоке, а не по
	# центру модели. Мув при этом работал, потому что у него есть отдельная
	# функция центра.
	match tool_name:
		"select":
			# SELECT — РЕЖИМ ВЫДЕЛЕНИЯ БЕЗ РУЧЕК.
			#
			# Раньше в этом режиме ничего не включалось, и «ручек нет» —
			# ПРАВИЛЬНОЕ поведение: ручки ресайза нужны ТОЛЬКО в режиме
			# Resize, иначе они перекрывают блок и ломают выделение
			# первым кликом (EditorUIBuilder считает инструмент активным
			# и ищет ручки раньше блоков).
			#
			# Ручки ставятся при переключении на Resize/Move/Rotate —
			# ветки ниже через _refresh_tool_handles.
			print("🖱️ Select mode: plain selection + drag")
		"none":
			pass
		"move":
			if move_tool:
				move_tool.set_move_active(true)
				_refresh_tool_handles(selected_id)
				print("MoveTool: arrows for ", selected_id)
		"resize":
			if resize_tool:
				resize_tool.set_resize_active(true)
				_refresh_tool_handles(selected_id)
				print("ResizeTool: handles for ", selected_id)
		"rotate":
			if rotate_tool:
				rotate_tool.set_rotate_active(true)
				_refresh_tool_handles(selected_id)
				print("RotateTool: rings for ", selected_id)

func set_grid_snap(enabled: bool, cm: float):
	# Устаревшая обёртка: принимает САНТИМЕТРЫ (как было раньше).
	# Основной путь — set_grid_snap_meters, потому что единица измерения
	# теперь настраивается в Settings.
	set_grid_snap_meters(enabled, cm / 100.0)

# Шаг привязки к сетке в МЕТРАХ — основная точка входа для Move/Resize.
# Значение уже переведено из выбранных единиц (см/м/мм/футы) вызывающей
# стороной, поэтому здесь только раскладка по инструментам.
func set_grid_snap_meters(enabled: bool, meters: float) -> void:
	if move_tool:
		move_tool.grid_snap_enabled = enabled
		move_tool.grid_snap = meters
	if resize_tool:
		resize_tool.grid_snap_enabled = enabled
		resize_tool.grid_snap = meters
	# У Rotate СВОЯ галочка (set_rotate_snap) — вкл/выкл углового снапа не
	# зависит от Snap перемещения: можно двигать блоками по сетке, а
	# поворачивать свободно, и наоборот.
	print("📏 Grid snap: ", enabled, ", step: ", meters, " m")

# Шаг углового снапа для колец Rotate (в градусах) и его вкл/выкл.
func set_rotate_snap(degrees: float, enabled: bool = true) -> void:
	if rotate_tool:
		rotate_tool.grid_snap = maxf(degrees, 1.0)
		rotate_tool.grid_snap_enabled = enabled
	print("📐 Rotate snap: ", degrees, "° enabled=", enabled)

func collect_sky_data() -> Dictionary:
	# Собирает ТЕКУЩИЕ параметры неба из живой сцены, чтобы при сохранении
	# в JSON попадали именно видимые цвета, а не дефолтные значения.
	var env_node = find_child("WorldEnvironment", true, false)
	if env_node == null or env_node.environment == null:
		return {}
	var sky: Sky = env_node.environment.sky
	if sky == null or not (sky.sky_material is ProceduralSkyMaterial):
		return {}
	var mat: ProceduralSkyMaterial = sky.sky_material
	return {
		"top_color": mat.sky_top_color.to_html(false),
		"horizon_color": mat.sky_horizon_color.to_html(false),
		"ground_bottom_color": mat.ground_bottom_color.to_html(false),
		"ground_horizon_color": mat.ground_horizon_color.to_html(false)
	}

func collect_blocks_from_scene() -> Array:
	# Последний рубеж для сохранения: собирает данные напрямую из дочерних
	# MeshInstance3D сцены (блоки добавляются как дети Connector), даже если
	# GameMain.blocks по какой-то причине оказался пуст.
	var result = []
	for child in get_children():
		if child is MeshInstance3D and child.has_meta("id"):
			result.append(_block_node_to_dict(child))
	return result

func _block_node_to_dict(b) -> Dictionary:
	var color_str = "#FFFFFF"
	var transparency = 0.0
	if b.mesh and b.mesh.get_surface_count() > 0:
		var mat = b.mesh.surface_get_material(0)
		if mat and mat is StandardMaterial3D:
			color_str = mat.albedo_color.to_html(false)
			transparency = 1.0 - mat.albedo_color.a
	return {
		"Id": str(b.get_meta("id", "")),
		"Name": str(b.get_meta("name", "Brick")),
		"Type": str(b.get_meta("name", "Cube")),
		"Color": color_str,
		"Transparency": transparency,
		"X": b.position.x,
		"Y": b.position.y,
		"Z": b.position.z,
		"SizeX": b.scale.x,
		"SizeY": b.scale.y,
		"SizeZ": b.scale.z,
		"RotX": b.rotation.x,
		"RotY": b.rotation.y,
		"RotZ": b.rotation.z
	}

func get_game_main() -> GameMain:
	return game_main

func get_move_tool() -> MoveTool:
	return move_tool

func get_resize_tool() -> ResizeTool:
	return resize_tool

func get_rotate_tool() -> RotateTool:
	return rotate_tool

func get_selection() -> Selection:
	return selection

# Рамка вокруг КОМПОНЕНТА (TextLabel/Decal/Light/Sound/…).
# Компонент не является блоком, поэтому обычное выделение его не находило:
# не было ни рамки, ни ручек, а горячие клавиши работали только через
# строку Explorer. Здесь строится статичная обводка по мировому габариту
# ноды, а выделение блока снимается, чтобы Delete/Ctrl+C/Ctrl+D однозначно
# относились к компоненту.
func select_entity_outline(entity_id: String) -> bool:
	if game_main == null or not game_main.has_method("get_entity_node"):
		return false
	# Сразу снимаем выделение БЛОКА: иначе при неудаче компонент показан в
	# панели свойств, а Delete/Ctrl+C всё ещё относятся к старому блоку.
	selected_id = ""
	multi_selected_ids.clear()
	if move_tool:
		move_tool._remove_move_arrows()
	if resize_tool:
		resize_tool._remove_resize_handles()
	if rotate_tool:
		rotate_tool._remove_rotate_rings()
	var node = game_main.get_entity_node(entity_id)
	var e: Dictionary = game_main.get_entity(entity_id) if game_main.has_method("get_entity") else {}
	var box: Dictionary = {}
	if node != null and is_instance_valid(node) and node.has_method("get_editor_box"):
		box = node.get_editor_box()
	var ref_node: Node3D = node if (node != null and is_instance_valid(node)) else null
	if box.is_empty():
		# Запасной путь: рамка по родительскому блоку. Нужен для
		# компонентов без собственной геометрии (PhysicsMove/Weld/Value),
		# а также пока нода ещё не создана.
		var pb = _tool_block_for(str(e.get("ParentId", "")))
		if pb == null:
			if selection:
				selection.clear_selection()
			return false
		var f: Dictionary = {}
		if selection != null:
			f = selection.frame_from_blocks([pb], pb)
		if not f.is_empty():
			box = {
				"transform": f["xf"],
				"size": f["size"]
			}
		else:
			box = {
				"transform": Transform3D(pb.global_transform.basis.orthonormalized(),
						pb.global_position),
				"size": pb.get_aabb().size * pb.scale
			}
		ref_node = pb
	if selection:
		selection.select_entity_box(
			box.get("transform", Transform3D.IDENTITY),
			box.get("size", Vector3.ONE), ref_node)
	return true

func select_block_by_collider(collider: Node):
	if collider == null:
		return
	
	# 🛑 ИГНОРИРУЕМ РУЧКИ ИЗМЕНЕНИЯ РАЗМЕРА
	if collider.has_meta("is_handle"):
		return
	
	var block = _find_block_in_parent(collider)
	
	if block:
		if block.has_meta("id"):
			var block_id = str(block.get_meta("id"))
			print("🎯 3D click block: ", block_id)
			# Режим «вся модель»: клик по блоку внутри Model/Group выделяет её целиком
			if select_whole_model and game_main and game_main.has_method("get_root_entity_id"):
				var root_eid = game_main.get_root_entity_id(block_id)
				if root_eid != "":
					var member_ids: Array = game_main.get_entity_member_ids(root_eid)
					print("🎯 Whole model selected (", root_eid, "), members: ", member_ids.size())
					# Обводки — по всем блокам, но строка в Explorer остаётся
					# строкой МОДЕЛИ: иначе Delete/Ctrl+D работали бы с
					# блоками, а не с самой моделью.
					select_block_ids(member_ids, false)
					if explorer_ref and explorer_ref.has_method("focus_object"):
						explorer_ref.focus_object(root_eid, false)
					return
			select_block(block_id)
		else:
			_clear_selection()
	else:
		_clear_selection()

func _find_block_in_parent(node: Node) -> MeshInstance3D:
	var current = node
	var depth = 0
	while current and depth < 20:
		if current is MeshInstance3D and current.has_meta("id"):
			return current
		current = current.get_parent()
		depth += 1
	return null

func _input(event):
	if _camera == null:
		return
	
	# Передаём события в инструменты.
	# ВАЖНО: события также приходят в инструменты автоматически (SubViewport
	# получает ввод от SubViewportContainer). Дублирующая передача здесь
	# безопасна - инструменты защищены флагом is_dragging.
	if resize_tool and resize_tool.resize_active:
		resize_tool._input(event)
		return
	
	if move_tool and move_tool.move_active:
		move_tool._input(event)
		return
	
	if rotate_tool and rotate_tool.rotate_active:
		rotate_tool._input(event)
		return
	
	# Вращение камеры обрабатывает CameraController (он в главном viewport),
	# здесь дублировать не нужно - иначе камера вращается в 2 раза быстрее.

func update_collision_outline(block: MeshInstance3D):
	if game_main:
		game_main.update_collision_outline(block)
