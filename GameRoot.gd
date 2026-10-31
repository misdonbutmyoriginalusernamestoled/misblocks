extends Node3D

# Явный preload — не зависим от кэша глобальных классов
const Atmosphere = preload("res://Atmosphere.gd")

# ==================== GameRoot.gd ====================
# Корень игрового режима:
# - строит мир из данных редактора / JSON-файла / аргументов;
# - спавнит персонажа над поверхностью;
# - сеть (LAN): хост раздаёт мир (world_snapshot), принимает hello,
#   агрегирует player_state и рассылает player_state_bcast (~20 Гц);
#   клиент получает snapshot, строит мир, видит чужих (RemotePlayer),
#   шлёт своё состояние (~25 Гц);
# - HUD: Esc-меню (Resume / Load World / Host / Join / Back to Editor).

const WorldBuilder = preload("res://WorldBuilder.gd")
const PlayerScript = preload("res://Player.gd")
const RemotePlayerScript = preload("res://RemotePlayer.gd")
# Нужен для статического замера пропорций модели перед спавном игрока
const AvatarRigScript = preload("res://AvatarRig.gd")
# Форма SpawnBlock: поиск площадки появления в игровом мире
const SpawnBlockScript = preload("res://SpawnBlock.gd")
# Глобальные настройки: FPS-счётчик (включается в Settings редактора)
const SettingsScript = preload("res://Settings.gd")
# Плавный цикл дня и ночи: двигает время суток, свет применяется ниже
const DayCycleScript = preload("res://DayCycle.gd")
# Компоненты объектов: звук, объёмная подпись и детектор кликов/касаний
const SoundNodeScript = preload("res://SoundNode.gd")
const TextLabelNodeScript = preload("res://TextLabelNode.gd")
const ClickDetectorNodeScript = preload("res://ClickDetectorNode.gd")
const ClickDispatcherScript = preload("res://ClickDispatcher.gd")

@onready var world_root: Node3D = $World
@onready var hud = $HUD

var player: CharacterBody3D
# Счётчик кадров в плейтесте (включается в Settings редактора)
var fps_label: Label = null
var file_dialog: FileDialog

# ---- скрипты MisLua (Этап D) ----
var lua_rt: MisLuaRuntime
var active_scripts: Array = []    # последний список скриптов (для возврата в редактор)
var _world_blocks := {}           # id блока -> MeshInstance3D (для apperance)
# Сущности Model/Group/Light в игровом мире (копии из проекта редактора)
var _world_entities: Array = []
# Ноды реальных источников света в игре: entity_id -> Light3D
var _world_lights := {}
# Ноды компонентов объектов в игре: entity_id -> SoundNode/TextLabelNode/ClickDetectorNode
var _world_sounds := {}
var _world_texts := {}
var _world_clicks := {}
# Диспетчер кликов и касаний (ClickDetector -> OnClick/OnTouch/...)
var _click_dispatcher: Node = null
# Блоки для проверки касаний: block_id -> {"node": Node3D}
var _touch_blocks := {}
# Сопоставление блока касания с родителем детектора (для адресации событий)
var _touch_parent_map := {}
# Путь к проекту (.mbproj) — нужен для поиска звуков рядом с проектом
var _project_path := ""

# ---- сеть ----
var is_online := false
var my_net_id := 0
var net_players := {}      # peer_id -> {"nick": String, "node": Node} (у хоста)
var net_states := {}       # peer_id -> {"x","y","z","rot_y"} (хосту от клиентов)
var net_bcast_timer := 0.0
var net_bcast_interval := 0.05    # 20 Гц - рассылка позиций хоста
var net_send_timer := 0.0
var net_send_interval := 0.04     # 25 Гц - отправка позиции клиента
var _net_welcomed := false

func _ready():
	NetworkManager.message_received.connect(_on_net_message)
	NetworkManager.peer_connected.connect(_on_peer_connected)
	NetworkManager.peer_disconnected.connect(_on_peer_disconnected)
	NetworkManager.connected_to_server.connect(_on_connected_to_server)
	NetworkManager.connection_failed.connect(_on_connection_failed)
	NetworkManager.server_disconnected.connect(_on_server_disconnected)
	
	_build_environment()
	_load_world()
	# Компоненты объектов (Sound/TextLabel/ClickDetector) строятся после мира —
	# им нужны блоки и список сущностей.
	_build_components()
	# Спавн откладываем на следующий кадр: коллайдеры блоков регистрируются
	# в физическом пространстве только после первого physics-тика.
	call_deferred("_spawn_player")
	_setup_hud()
	# FPS-счётчик: та же настройка, что в редакторе (Settings -> General).
	# В плейтесте он тоже нужен — там как раз и важна производительность.
	_setup_fps_counter()
	
	if NetworkManager.is_host:
		is_online = true
		my_net_id = NetworkManager.my_id
		_register_local_net_player()
		print("🖥️ Game running as HOST (id ", my_net_id, ")")
		if hud:
			hud.set_net_status("Online (host)")

func _exit_tree():
	# Отключаем сигналы сети, чтобы не было двойных вызовов при повторном входе
	if NetworkManager:
		if NetworkManager.message_received.is_connected(_on_net_message):
			NetworkManager.message_received.disconnect(_on_net_message)
		if NetworkManager.peer_connected.is_connected(_on_peer_connected):
			NetworkManager.peer_connected.disconnect(_on_peer_connected)
		if NetworkManager.peer_disconnected.is_connected(_on_peer_disconnected):
			NetworkManager.peer_disconnected.disconnect(_on_peer_disconnected)
		if NetworkManager.connected_to_server.is_connected(_on_connected_to_server):
			NetworkManager.connected_to_server.disconnect(_on_connected_to_server)
		if NetworkManager.connection_failed.is_connected(_on_connection_failed):
			NetworkManager.connection_failed.disconnect(_on_connection_failed)
		if NetworkManager.server_disconnected.is_connected(_on_server_disconnected):
			NetworkManager.server_disconnected.disconnect(_on_server_disconnected)

func _process(delta):
	# Счётчик кадров обновляем ВСЕГДА, до всех ранних выходов: иначе при
	# офлайне (is_online == false) он застывал бы на первом значении.
	_update_fps_counter()
	# Тик рантайма скриптов MisLua (каждый кадр, не только в сети)
	if lua_rt and lua_rt.active_count() > 0:
		lua_rt.process_frame(delta)
	# КАСАНИЯ (OnTouch / PlayerTouch): все игроки — локальный + удалённые
	_update_touches()
	# Курсор «рука» над объектами с детектором кликов
	if _click_dispatcher != null and is_instance_valid(_click_dispatcher):
		_click_dispatcher.update_hover()
	if not is_online:
		return
	if NetworkManager.is_host:
		# Хост: агрегируем состояния всех игроков и рассылаем (20 Гц)
		net_bcast_timer += delta
		if net_bcast_timer >= net_bcast_interval:
			net_bcast_timer = 0.0
			_broadcast_player_states()
	else:
		# Клиент: шлём своё состояние на хост (25 Гц)
		net_send_timer += delta
		if net_send_timer >= net_send_interval and player and is_instance_valid(player):
			net_send_timer = 0.0
			NetworkManager.send_to(1, NetProtocol.MSG_PLAYER_STATE, {
				"x": player.position.x,
				"y": player.position.y,
				"z": player.position.z,
				"rot_y": player.rotation.y,
				"on_ground": player.is_on_floor()
			}, true)

# ---------------------------------------------------------------- мир

func _build_environment():
	# Небо/свет задаются не в сцене, а собираются из Atmosphere.gd — иначе
	# запечённое в Game.tscn окружение перекрывало бы атмосферу с облаками.
	var we := get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we == null:
		we = WorldEnvironment.new()
		we.name = "WorldEnvironment"
		add_child(we)
	we.environment = Atmosphere.build_environment()
	var sun := get_node_or_null("Sun") as DirectionalLight3D
	if sun != null:
		Atmosphere.configure_sun(sun)
	# ЦИКЛ ДНЯ: время суток, которое можно двигать из MisLua-скрипта.
	_ensure_day_cycle()
	# Страховочный пол под игроком (если мир пустой)
	_ensure_safety_ground()


# ==================== ВРЕМЯ СУТОК ====================
#
# Те же формулы, что в редакторе (Connector._apply_time_of_day_to_sun), но
# для игрового мира: солнце поворачивается, меняются энергия, тени и небо.
# Смысл: скрипт MisLua может менять время через daycycle.set_hour(...).
func set_time_of_day(hour_value: float) -> void:
	var sun := get_node_or_null("Sun") as DirectionalLight3D
	if sun == null:
		return
	var h := clampf(hour_value, 0.0, 24.0)
	# 6ч — восход (горизонт, восток), 12ч — зенит, 18ч — закат, 0/24 — полночь
	var elev_deg := sin(PI * (h - 6.0) / 12.0) * 90.0
	var azim_deg := -90.0 + (h / 12.0) * 180.0
	sun.rotation = Vector3(deg_to_rad(-elev_deg), deg_to_rad(azim_deg), 0)
	sun.light_energy = Atmosphere.sun_energy_for_hour(h)
	sun.shadow_enabled = elev_deg > -8.0
	# Небо и окружающий свет под это же время суток
	var we := get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we != null:
		var night_t := Atmosphere.night_blend(h)
		we.environment = Atmosphere.build_environment_blend(night_t)
		if we.environment != null and we.environment.sky != null:
			Atmosphere.apply_sun_to_sky(
				we.environment.sky.sky_material, sun, night_t)


# Создаёт ноду цикла дня (если её ещё нет) и возвращает её.
#
# ВСЕГДА возвращает валидный объект ИЛИ null. Если нода не создалась,
# Lua-объект daycycle получит null-хост, и его методы вернут false —
# скрипт не упадёт. Но безопаснее передать ЖИВУЮ ноду.
func _ensure_day_cycle():
	var existing := get_node_or_null("DayCycle")
	if existing != null:
		return existing
	var dc = DayCycleScript.new()
	if dc == null:
		print("⚠️ DayCycle: скрипт res://DayCycle.gd не загрузился — время суток недоступно")
		return null
	dc.name = "DayCycle"
	dc.day_length = SettingsScript.get_day_cycle_length()
	dc.paused = not SettingsScript.get_day_cycle()
	add_child(dc)
	dc.setup(self)
	print("🌅 [Game] DayCycle ready: paused=", dc.paused,
			", length=", dc.day_length, "s")
	return dc


# Страховочная земля: невидимый пол, чтобы игрок не падал в бесконечность
# при пустом мире (без видимого меша — «платформу убрали»).
func _ensure_safety_ground() -> void:
	if has_node("SafetyGround"):
		return
	var ground = StaticBody3D.new()
	ground.name = "SafetyGround"
	ground.collision_layer = 1
	var shape = CollisionShape3D.new()
	var box = BoxShape3D.new()
	box.size = Vector3(400, 1, 400)
	shape.shape = box
	shape.position = Vector3(0, -0.5, 0)
	ground.add_child(shape)
	add_child(ground)


func _load_world():
	# 1) Мир, переданный из редактора (кнопка Play)
	if not WorldBuilder.pending_world_blocks.is_empty():
		var data = WorldBuilder.pending_world_blocks
		WorldBuilder.pending_world_blocks = []
		var count = WorldBuilder.build_world_from_data(world_root, data).size()
		var scr = WorldBuilder.pending_world_scripts
		WorldBuilder.pending_world_scripts = []
		_world_entities = WorldBuilder.pending_world_entities
		WorldBuilder.pending_world_entities = []
		_build_lights()
		_start_scripts(scr)
		print("🎮 World loaded from editor: ", count, " blocks, ", scr.size(),
				" scripts, ", _world_entities.size(), " entities")
		return
	
	# 2) JSON-файл из аргументов командной строки
	for arg in OS.get_cmdline_args():
		if arg.ends_with(".json"):
			var parsed = _load_json(arg)
			if parsed.has("blocks"):
				var count = WorldBuilder.build_world_from_data(world_root, parsed["blocks"]).size()
				_world_entities = parsed.get("entities", [])
				if typeof(_world_entities) != TYPE_ARRAY:
					_world_entities = []
				_build_lights()
				_start_scripts(parsed.get("scripts", []))
				print("🎮 World loaded from file: ", arg, " (", count, " blocks)")
				return
	
	print("🎮 Empty world - loading default platform")
	_world_entities = []
	_build_lights()
	_build_default_world()

func _build_default_world():
	# Стартовая платформа из JSON (та же, что видна в пустом мире редактора).
	var blocks = WorldBuilder.read_blocks_from_json(WorldBuilder.DEFAULT_WORLD_PATH)
	if blocks.is_empty():
		print("🎮 No default world file found - empty world")
		return
	var count = WorldBuilder.build_world_from_data(world_root, blocks).size()
	print("🎮 Default platform built from JSON: ", count, " blocks")

func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var text = file.get_as_text()
	var parsed = JSON.parse_string(text)
	if typeof(parsed) == TYPE_DICTIONARY:
		return parsed
	return {}

func _spawn_player():
	# Точка опоры: как высоко центр аватара над поверхностью.
	#
	# ЦЕНТР АВАТАРА — ЭТО ЦЕНТР ТОРСА, а не ступни. Ступни находятся на
	# bottom_from_center ниже центра (у стандартной модели -0.7 м).
	# Раньше спавн ставил центр на +1.2 м от пола, и модель проваливалась
	# вниз при первом же шаге физики.
	var center_lift := _player_center_lift()

	# SPAWNBLOCK: если в мире есть площадка появления — игрок встаёт на неё.
	#
	# Берём ПЕРВЫЙ найденный SpawnBlock: порядок обхода совпадает с порядком
	# создания блоков. При двух площадках выбирается созданная раньше.
	var spawn_block := SpawnBlockScript.find_first_spawn(_world_block_nodes())
	var spawn = Vector3(0, 2.0, 0)
	if spawn_block != null:
		# Верх площадки: её мировая позиция плюс половина толщины,
		# умноженная на масштаб блока (коллайдер масштабируется вместе с ним).
		var top_y: float = spawn_block.global_position.y \
				+ SpawnBlockScript.THICKNESS * 0.5 * spawn_block.scale.y
		spawn = Vector3(spawn_block.global_position.x,
				top_y + center_lift,
				spawn_block.global_position.z)
		print("🎮 Spawning on SpawnBlock: ", spawn_block.name)
	else:
		# Площадки нет — ищем поверхность мира лучом вниз из высокой точки
		var space_state = get_world_3d().direct_space_state
		if space_state:
			var query = PhysicsRayQueryParameters3D.create(Vector3(0, 80, 0), Vector3(0, -2, 0))
			query.collision_mask = 1
			var res = space_state.intersect_ray(query)
			if res and res.has("position"):
				var hit: Vector3 = res["position"]
				spawn = Vector3(hit.x, hit.y + center_lift, hit.z)
	player = PlayerScript.new()
	player.position = spawn
	add_child(player)
	if hud and hud.has_method("set_player"):
		hud.set_player(player)
	# Диспетчеру кликов нужна камера для построения луча из курсора
	if _click_dispatcher != null and is_instance_valid(_click_dispatcher):
		_click_dispatcher.camera = player.camera
	print("🎮 Player spawned at: ", spawn, " (center lift ", center_lift, ")")


# Блоки игрового мира — ПРЯМЫМ обходом дерева.
#
# Словарь _world_blocks заполняется только для Lua-функции apperance и может
# быть пуст (например, у клиента до получения снапшота). Обход детей World
# даёт все блоки в порядке создания, что и нужно для выбора площадки.
func _world_block_nodes() -> Array:
	var out: Array = []
	for child in world_root.get_children():
		if child is MeshInstance3D:
			out.append(child)
	return out


# ==================== FPS-СЧЁТЧИК ====================

# Создаёт подпись счётчика кадров, если он включён в настройках редактора.
#
# Настройка общая: Settings -> General -> FPS counter. Значение читается из
# user://settings.cfg, поэтому выбор, сделанный в редакторе, действует и в
# плейтесте без отдельной галочки.
func _setup_fps_counter() -> void:
	if not SettingsScript.get_fps_counter():
		return
	fps_label = Label.new()
	fps_label.name = "FpsCounter"
	fps_label.add_theme_font_size_override("font_size", 12)
	fps_label.add_theme_color_override("font_color", Color(1, 1, 1))
	fps_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	fps_label.add_theme_constant_override("outline_size", 4)
	fps_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fps_label.set_anchors_preset(Control.PRESET_TOP_LEFT)
	fps_label.position = Vector2(8, 6)
	# Кладём ПОВЕРХ игрового HUD: CanvasLayer с большим layer рисуется выше
	# остальных, и счётчик не перекрывается надписями HUD.
	var layer := CanvasLayer.new()
	layer.name = "FpsLayer"
	layer.layer = 100
	add_child(layer)
	layer.add_child(fps_label)


# Обновляет цифры счётчика. Вызывается каждый кадр из _process.
func _update_fps_counter() -> void:
	if fps_label == null or not is_instance_valid(fps_label):
		return
	fps_label.text = "%d FPS" % Engine.get_frames_per_second()


# На какую высоту поднять ЦЕНТР аватара, чтобы ступни оказались на опоре.
# Расстояние от центра до ступней снимается с самой модели игрока через
# статический разбор (риг для этого создавать не нужно).
func _player_center_lift() -> float:
	var lift: float = AvatarRigScript.measure_foot_offset(PlayerScript.collect_player_model_blocks(self))
	if lift <= 0.0:
		lift = 0.75        # запасное значение для стандартной модели
	# +0.05: небольшой отступ, чтобы игрок не застрял в поверхности
	return lift + 0.05

func _respawn_player():
	if player != null and is_instance_valid(player):
		player.queue_free()
	call_deferred("_spawn_player")

# ---------------------------------------------------------------- HUD

func _setup_hud():
	if hud == null:
		return
	hud.setup(self)

func set_menu_open(open: bool):
	# Меню паузы (Esc): пока оно открыто, управление персонажем заблокировано
	if player and is_instance_valid(player) and player.has_method("set_input_enabled"):
		player.set_input_enabled(not open)
	# При открытии меню освобождаем мышь: иначе курсор остаётся захваченным
	# (в lock-режиме ПКМ могла быть зажата в момент нажатия Esc).
	if open and player and is_instance_valid(player) \
			and player.has_method("release_mouse"):
		player.release_mouse()

func open_world_dialog():
	if file_dialog != null:
		file_dialog.queue_free()
	file_dialog = FileDialog.new()
	file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	file_dialog.add_filter("*.mbproj,*.json", "Mis Blocks Projects (*.mbproj, *.json)")
	file_dialog.title = "Load World"
	file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	file_dialog.current_dir = ProjectSettings.globalize_path("res://")
	file_dialog.use_native_dialog = true
	add_child(file_dialog)
	file_dialog.file_selected.connect(_on_world_file_selected)
	file_dialog.popup_centered(Vector2i(700, 480))

func _on_world_file_selected(path: String):
	var parsed = _load_json(path)
	if parsed.has("blocks"):
		WorldBuilder.clear_world(world_root)
		var count = WorldBuilder.build_world_from_data(world_root, parsed["blocks"]).size()
		_start_scripts(parsed.get("scripts", []))
		_respawn_player()
		if is_online and NetworkManager.is_host:
			# Хост сменил мир — раздаём новый снапшот всем
			NetworkManager.broadcast(NetProtocol.MSG_WORLD_RELOAD, {
				"blocks": WorldBuilder.collect_blocks_from_nodes(world_root),
				"scripts": active_scripts,
				"keep_players": true
			})
		if hud:
			hud.show_notice("World loaded: " + path.get_file() + " (" + str(count) + " blocks)")
	else:
		if hud:
			hud.show_notice("No 'blocks' in file")

# ---------------------------------------------------------------- сеть: host/join

func host_game(port: int):
	if is_online:
		return
	var err = NetworkManager.host(port)
	if err != OK:
		if hud:
			hud.show_notice("Host failed (port " + str(port) + ")")
		return
	is_online = true
	my_net_id = NetworkManager.my_id
	_register_local_net_player()
	if hud:
		hud.show_notice("🖥️ Hosting on port " + str(port))
		hud.set_net_status("Online (host, port " + str(port) + ")")

func join_game(ip: String, port: int):
	if is_online:
		return
	var err = NetworkManager.join(ip, port)
	if err != OK:
		if hud:
			hud.show_notice("Join failed: " + str(err))
		return
	# Ждём connected_to_server -> _on_connected_to_server (там hello)
	if hud:
		hud.show_notice("🔌 Connecting to " + ip + ":" + str(port) + "...")
		hud.set_net_status("Connecting...")

func _register_local_net_player():
	# Локальный игрок хоста регистрируется как net-игрок (id = my_id)
	net_players[NetworkManager.my_id] = {"nick": NetworkManager.nick, "node": player}

# ---------------------------------------------------------------- сеть: события

func _on_peer_connected(peer_id: int):
	# Хост: клиент сам пришлёт hello после подключения
	print("🔗 [Game] peer connected: ", peer_id)

func _on_peer_disconnected(peer_id: int):
	if not NetworkManager.is_host:
		return
	print("🔌 [Game] peer disconnected: ", peer_id)
	net_states.erase(peer_id)
	net_players.erase(peer_id)
	_remove_remote_player(peer_id)
	NetworkManager.broadcast(NetProtocol.MSG_PLAYER_LEAVE, {"id": peer_id})

func _on_connected_to_server():
	# Клиент: подключились к хосту — представляемся
	is_online = true
	my_net_id = NetworkManager.my_id
	_net_welcomed = false
	NetworkManager.send_to(1, NetProtocol.MSG_HELLO, {"nick": NetworkManager.nick})
	if hud:
		hud.show_notice("✅ Connected, saying hello...")
		hud.set_net_status("Online")

func _on_connection_failed():
	is_online = false
	if hud:
		hud.show_notice("❌ Connection failed")
		hud.set_net_status("Offline")

func _on_server_disconnected():
	is_online = false
	if hud:
		hud.show_notice("🛑 Host disconnected")
		hud.set_net_status("Offline")

# ---------------------------------------------------------------- сеть: сообщения

func _on_net_message(sender: int, msg: String, data: Dictionary):
	match msg:
		NetProtocol.MSG_HELLO:
			_on_hello(sender, data)
		NetProtocol.MSG_WELCOME:
			my_net_id = int(data.get("id", my_net_id))
			_net_welcomed = true
			if hud:
				hud.show_notice("✅ Welcome, " + str(data.get("nickname", "")))
		NetProtocol.MSG_WORLD_SNAPSHOT:
			_on_world_snapshot(data)
		NetProtocol.MSG_WORLD_RELOAD:
			_on_world_reload(data)
		NetProtocol.MSG_PLAYER_JOIN:
			_on_player_join(data)
		NetProtocol.MSG_PLAYER_LEAVE:
			var leave_id = int(data.get("id", -1))
			_remove_remote_player(leave_id)
		NetProtocol.MSG_PLAYER_STATE:
			# Хост: сохраняем состояние клиента (рассылка - в _process)
			if NetworkManager.is_host:
				net_states[sender] = {
					"x": float(data.get("x", 0.0)),
					"y": float(data.get("y", 0.0)),
					"z": float(data.get("z", 0.0)),
					"rot_y": float(data.get("rot_y", 0.0)),
					# Флаг «на земле» нужен и при рассылке другим клиентам,
					# поэтому храним его вместе с позицией.
					"on_ground": bool(data.get("on_ground", true)),
					"sitting": bool(data.get("sitting", false)),
					"look_pitch": float(data.get("look_pitch", 0.0))
				}
				# Хост сразу двигает RemotePlayer клиента в реальном времени
				var host_remote = _get_remote_player(sender)
				if host_remote:
					host_remote.set_full_state(Vector3(
						float(data.get("x", 0.0)),
						float(data.get("y", 0.0)),
						float(data.get("z", 0.0))
					), float(data.get("rot_y", 0.0)),
					bool(data.get("on_ground", true)),
					bool(data.get("sitting", false)),
					float(data.get("look_pitch", 0.0)))
		NetProtocol.MSG_PLAYER_STATE_BCAST:
			# Клиент: обновляем цель чужого игрока (интерполяция в RemotePlayer)
			if not NetworkManager.is_host:
				var pid = int(data.get("id", -1))
				if pid == my_net_id or pid <= 0:
					return
				var remote = _get_remote_player(pid)
				if remote:
					remote.set_full_state(Vector3(
						float(data.get("x", 0.0)),
						float(data.get("y", 0.0)),
						float(data.get("z", 0.0))
					), float(data.get("rot_y", 0.0)),
					bool(data.get("on_ground", true)),
					bool(data.get("sitting", false)),
					float(data.get("look_pitch", 0.0)))

func _on_hello(sender: int, data: Dictionary):
	if not NetworkManager.is_host:
		return
	var nick_name = str(data.get("nick", "Player"))
	print("👋 Hello from peer ", sender, " (", nick_name, ")")
	net_players[sender] = {"nick": nick_name, "node": null}
	
	# 1) welcome — клиент узнаёт свой id
	NetworkManager.send_to(sender, NetProtocol.MSG_WELCOME, {
		"id": sender,
		"nickname": nick_name
	})
	# 2) snapshot мира (+ скрипты MisLua — клиент выполняет их локально)
	NetworkManager.send_to(sender, NetProtocol.MSG_WORLD_SNAPSHOT, {
		"blocks": WorldBuilder.collect_blocks_from_nodes(world_root),
		"scripts": active_scripts
	})
	# 3) player_join для ВСЕХ известных игроков (новому — включая себя)
	_broadcast_player_join_for_all(sender)
	
	# Хост также создаёт RemotePlayer для нового клиента (виден локально)
	_create_remote_player(sender, nick_name, Vector3(0, 2, 0))

func _broadcast_player_join_for_all(newcomer: int):
	# Рассылаем каждому: newcomer видит всех, остальные видят newcomer
	var all_ids = []
	for pid in net_players:
		all_ids.append(pid)
	if player and is_instance_valid(player):
		all_ids.append(NetworkManager.my_id)
	all_ids = _unique(all_ids)
	for pid in all_ids:
		var info = _get_player_info(pid)
		if info.is_empty():
			continue
		var pos = _get_player_pos(pid)
		# newcomer получает список всех; остальные — только newcomer
		var targets = [newcomer] if pid != newcomer else all_ids
		for t in targets:
			NetworkManager.send_to(t, NetProtocol.MSG_PLAYER_JOIN, {
				"id": pid,
				"nickname": info["nick"],
				"x": pos.x,
				"y": pos.y,
				"z": pos.z
			})

func _on_world_snapshot(data: Dictionary):
	if NetworkManager.is_host:
		return
	WorldBuilder.clear_world(world_root)
	var blocks = data.get("blocks", [])
	var count = WorldBuilder.build_world_from_data(world_root, blocks).size()
	_start_scripts(data.get("scripts", []))
	_build_components()
	print("🌍 World snapshot received: ", count, " blocks, ", active_scripts.size(), " scripts")
	_respawn_player()
	if hud:
		hud.show_notice("World loaded from host (" + str(count) + " blocks)")

func _on_world_reload(data: Dictionary):
	# Хост сменил мир: перестраиваем на месте
	var keep = data.get("keep_players", true)
	if not keep:
		_remove_all_remote_players()
	WorldBuilder.clear_world(world_root)
	var blocks = data.get("blocks", [])
	var count = WorldBuilder.build_world_from_data(world_root, blocks).size()
	_start_scripts(data.get("scripts", []))
	_build_components()
	_respawn_player()
	if hud:
		hud.show_notice("World reloaded (" + str(count) + " blocks)")

func _on_player_join(data: Dictionary):
	var pid = int(data.get("id", -1))
	var nick_name = str(data.get("nickname", "Player"))
	var pos = Vector3(
		float(data.get("x", 0.0)),
		float(data.get("y", 0.0)),
		float(data.get("z", 0.0))
	)
	if pid == my_net_id:
		# Это наш собственный игрок — локальный уже спавнится сам
		if hud:
			hud.show_notice("You are " + nick_name)
		return
	if NetworkManager.is_host:
		# Хост: тоже видим чужих (клиенты могут подключаться после нас)
		_create_remote_player(pid, nick_name, pos)
	else:
		_create_remote_player(pid, nick_name, pos)

func _broadcast_player_states():
	# Свой игрок
	if player and is_instance_valid(player):
		# СИДЕНИЕ И ВЗГЛЯД ОТПРАВЛЯЕМ ВМЕСТЕ С ПОЗИЦИЕЙ.
		#
		# Без этих полей чужая модель не знала, что хозяин сидит на
		# SeatBlock, и не могла повернуть голову: анимация сидения и
		# наклон взгляда в мультиплеере не отображались вовсе.
		var is_sitting := false
		if player.has_method("is_sitting"):
			is_sitting = bool(player.is_sitting())
		var pitch := 0.0
		if "look_pitch" in player:
			pitch = float(player.look_pitch)
		NetworkManager.broadcast(NetProtocol.MSG_PLAYER_STATE_BCAST, {
			"id": NetworkManager.my_id,
			"x": player.position.x,
			"y": player.position.y,
			"z": player.position.z,
			"rot_y": player.rotation.y,
			# Флаг «на земле» передаём явно: по нему удалённый игрок выбирает
			# позу (стойка/ходьба или полёт). Вычислять его из производной
			# позиции нельзя — интерполяция искажает скорость, и анимация
			# прыжка мигала, показывая падение.
			"on_ground": player.is_on_floor(),
			"sitting": is_sitting,
			"look_pitch": pitch
		}, true)
	# Клиенты (состояния пришли в MSG_PLAYER_STATE)
	for pid in net_states:
		var s = net_states[pid]
		NetworkManager.broadcast(NetProtocol.MSG_PLAYER_STATE_BCAST, {
			"id": pid,
			"x": float(s.get("x", 0.0)),
			"y": float(s.get("y", 0.0)),
			"z": float(s.get("z", 0.0)),
			"rot_y": float(s.get("rot_y", 0.0)),
			"on_ground": bool(s.get("on_ground", true)),
			"sitting": bool(s.get("sitting", false)),
			"look_pitch": float(s.get("look_pitch", 0.0))
		}, true)

# ---------------------------------------------------------------- helpers

func _get_player_info(peer_id: int) -> Dictionary:
	if net_players.has(peer_id):
		return net_players[peer_id]
	if peer_id == NetworkManager.my_id and NetworkManager.is_host:
		return {"nick": NetworkManager.nick, "node": player}
	return {}

func _get_player_pos(peer_id: int) -> Vector3:
	var info = _get_player_info(peer_id)
	if info.has("node") and info["node"] != null and is_instance_valid(info["node"]):
		return info["node"].position
	if net_states.has(peer_id):
		var s = net_states[peer_id]
		return Vector3(float(s.get("x", 0.0)), float(s.get("y", 0.0)), float(s.get("z", 0.0)))
	return Vector3(0, 2, 0)

func _unique(arr: Array) -> Array:
	var out = []
	for v in arr:
		if not out.has(v):
			out.append(v)
	return out

func _create_remote_player(peer_id: int, nickname: String, pos: Vector3):
	if _get_remote_player(peer_id) != null:
		return
	var remote = RemotePlayerScript.new()
	remote.setup(peer_id, nickname, pos)
	remote.set_body_color(_color_for_peer(peer_id))
	world_root.add_child(remote)

func _get_remote_player(peer_id: int):
	if world_root == null:
		return null
	return world_root.get_node_or_null("RemotePlayer_" + str(peer_id))

func _remove_remote_player(peer_id: int):
	var node = _get_remote_player(peer_id)
	if node:
		node.queue_free()

func _remove_all_remote_players():
	for child in world_root.get_children():
		if child is RemotePlayer:
			child.queue_free()

func _color_for_peer(peer_id: int) -> Color:
	var palette = [
		Color(0.35, 0.6, 1.0),
		Color(1.0, 0.55, 0.2),
		Color(0.35, 0.9, 0.45),
		Color(0.95, 0.3, 0.4),
		Color(0.85, 0.7, 0.2),
		Color(0.65, 0.4, 0.95)
	]
	return palette[abs(peer_id) % palette.size()]

# ---------------------------------------------------------------- переходы

func back_to_editor():
	# Останавливаем сеть (клиенты/хост отключаются)
	NetworkManager.stop()
	# Возвращаем текущий мир в редактор, чтобы файл/карта не «закрывались»
	WorldBuilder.pending_world_blocks = WorldBuilder.collect_blocks_from_nodes(world_root)
	WorldBuilder.pending_world_scripts = active_scripts
	WorldBuilder.pending_world_entities = _world_entities
	print("🎮 Returning ", WorldBuilder.pending_world_blocks.size(), " blocks, ",
			active_scripts.size(), " scripts, ", _world_entities.size(),
			" entities to editor")
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	# Сообщаем гарду, что смена сцены ШТАТНАЯ: иначе новая сцена прочитает
	# оставшуюся пометку "running" и покажет ложное окно краха.
	CrashGuardGDScript.begin_scene_switch()
	# Прячем игровой HUD ДО смены сцены: иначе он на кадр остаётся поверх
	# редактора и выглядит как «замороженный» плейтест.
	if hud != null and is_instance_valid(hud):
		hud.visible = false
	get_tree().change_scene_to_file("res://ui.tscn")

# ---------------------------------------------------------------- скрипты MisLua

# Останавливает предыдущие скрипты и запускает переданный список заново.
func _start_scripts(scripts_data: Array):
	active_scripts = []
	for s in scripts_data:
		if typeof(s) == TYPE_DICTIONARY:
			active_scripts.append((s as Dictionary).duplicate(true))
	if lua_rt == null:
		lua_rt = MisLuaRuntime.new()
	else:
		lua_rt.stop_all()
	lua_rt.on_log = Callable(self, "_on_script_log")
	lua_rt.on_error = Callable(self, "_on_script_error")
	# Карта id -> блок для привязки apperance
	_world_blocks.clear()
	for child in world_root.get_children():
		if child is MeshInstance3D and child.has_meta("id"):
			_world_blocks[str(child.get_meta("id"))] = child
	# Запуск всех включённых скриптов
	var started := 0
	for s in active_scripts:
		if not bool(s.get("Enabled", true)):
			continue
		var target = _script_target(str(s.get("ParentId", "")))
		var app := MisLuaAPI.create_appearance(target)
		var res := lua_rt.run_script(str(s.get("Id", "script")), str(s.get("Source", "")), {
			"apperance": app,
			"output": MisLuaAPI.create_output(Callable(self, "_on_script_log")),
			# Время суток и цикл дня из скрипта (daycycle.set_hour / .hour)
			"daycycle": MisLuaAPI.create_daycycle(_ensure_day_cycle()),
			# Roblox-стиль: script.Name / script.parent
			"script": {
				"id": str(s.get("Id", "script")),
				"name": str(s.get("Name", "script")),
				"parent_id": str(s.get("ParentId", "")),
				"parent_block": target
			}
		})
		if res.has("error"):
			_on_script_log("[" + str(s.get("Name", "?")) + "] error: " + str(res["error"]) +
					" (line " + str(res.get("line", 0)) + ")")
		else:
			started += 1
	if started > 0:
		print("🎮 MisLua: started ", started, " scripts")

func _script_target(parent_id: String):
	if parent_id == "" or not _world_blocks.has(parent_id):
		return null
	var block: MeshInstance3D = _world_blocks[parent_id]
	# Блок в игре не хранит мету — собираем данные на лету (Color/Transparency)
	# Провайдер света: script.parent.light работает и в игровом режиме.
	var light_provider := func():
		return MisLuaAPI.create_light_target(self, str(get_light_entity_for_parent(parent_id)))
	var sound_provider := func():
		return MisLuaAPI.create_sound_target(self, str(get_sound_entity_for_parent(parent_id)))
	var text_provider := func():
		return MisLuaAPI.create_text_target(self, str(get_text_entity_for_parent(parent_id)))
	var click_provider := func():
		return MisLuaAPI.create_click_target(self, str(get_click_entity_for_parent(parent_id)))
	var target = MisLuaAPI.create_block_target(block, WorldBuilder.block_to_data(block),
			Callable(), light_provider, sound_provider, text_provider, click_provider)
	MisLuaAPI.bind_hierarchy(target, self, parent_id)
	return target

# ---------------------------------------------------------------- MisLua: дерево
# Контракт MisLuaAPI.bind_hierarchy() для игрового мира: блоки/сущности/скрипты.

func mislua_get_instance(target_id: String) -> Dictionary:
	var block = _world_blocks.get(target_id, null)
	if block != null and is_instance_valid(block):
		var data: Dictionary = WorldBuilder.block_to_data(block)
		return {
			"Id": target_id,
			"Name": str(data.get("Name", data.get("name", block.get_meta("name", "Block")))),
			"Type": "Block",
			"ParentId": str(data.get("ParentId", data.get("parent_id", block.get_meta("parent_id", "")))),
		}
	for e in _world_entities:
		if str(e.get("Id", "")) == target_id:
			return (e as Dictionary).duplicate(true)
	for s in active_scripts:
		if str(s.get("Id", "")) == target_id:
			return {
				"Id": target_id,
				"Name": str(s.get("Name", "Script")),
				"Type": "Script",
				"ParentId": str(s.get("ParentId", "")),
			}
	return {}

func mislua_get_children(target_id: String) -> Array:
	var out: Array = []
	for bid in _world_blocks:
		var block = _world_blocks[bid]
		if block != null and is_instance_valid(block) \
				and str(block.get_meta("parent_id", "")) == target_id:
			out.append(str(bid))
	for e in _world_entities:
		if str(e.get("ParentId", "")) == target_id:
			out.append(str(e.get("Id", "")))
	for s in active_scripts:
		if str(s.get("ParentId", "")) == target_id:
			out.append(str(s.get("Id", "")))
	return out

func mislua_get_block_node(block_id: String):
	var block = _world_blocks.get(block_id, null)
	return block if block != null and is_instance_valid(block) else null

func mislua_get_block_meta(block_id: String) -> Dictionary:
	var block = mislua_get_block_node(block_id)
	return WorldBuilder.block_to_data(block) if block != null else {}

# ---------------------------------------------------------------- свет в игре

# Копия сущности (для MisLua: LightTarget читает свойства через get_entity)
func get_entity(entity_id: String) -> Dictionary:
	for e in _world_entities:
		if str(e.get("Id", "")) == entity_id:
			return (e as Dictionary).duplicate(true)
	return {}

# Изменение свойства Light в игровом режиме (через код)
func update_light_property(entity_id: String, prop: String, value) -> bool:
	for i in _world_entities.size():
		if str(_world_entities[i].get("Id", "")) == entity_id \
				and str(_world_entities[i].get("Type", "")) == "Light":
			_world_entities[i][prop] = value
			_sync_light_node(_world_entities[i])
			return true
	return false

# id Light-сущности, прикреплённой к объекту (блок/модель)
func get_light_entity_for_parent(parent_id: String) -> String:
	for e in _world_entities:
		if str(e.get("Type", "")) == "Light" and str(e.get("ParentId", "")) == parent_id:
			return str(e.get("Id", ""))
	return ""

# Пересоздаёт все световые ноды (при загрузке мира)
func _build_lights():
	# Карта id -> блок (блоки уже построены в world_root) — нужна, чтобы свет
	# стал ребёнком своего блока и поворачивался вместе с ним.
	_world_blocks.clear()
	for child in world_root.get_children():
		if child is MeshInstance3D and child.has_meta("id"):
			_world_blocks[str(child.get_meta("id"))] = child
	for eid in _world_lights:
		var n: Light3D = _world_lights[eid]
		if n != null and is_instance_valid(n):
			n.queue_free()
	_world_lights.clear()
	for e in _world_entities:
		if str(e.get("Type", "")) == "Light":
			_sync_light_node(e)

func _sync_light_node(entity: Dictionary):
	var eid := str(entity.get("Id", ""))
	var ltype := str(entity.get("LightType", "Point"))
	var existing: Light3D = _world_lights.get(eid)
	if existing != null and is_instance_valid(existing) \
			and str(existing.get_meta("light_type", "")) != ltype:
		existing.queue_free()
		_world_lights.erase(eid)
		existing = null
	if existing == null or not is_instance_valid(existing):
		match ltype:
			"Spot": existing = SpotLight3D.new()
			_: existing = OmniLight3D.new()
		existing.name = "Light_" + eid
		existing.set_meta("light_type", ltype)
		existing.shadow_enabled = false
		_world_lights[eid] = existing
		world_root.add_child(existing)
	# Единый парсер цвета (см. GameMain.sync_light_node): принимает "#rrggbb",
	# "rrggbb", имена и "r,g,b"; прямой Color(str()) давал чёрный на "r,g,b".
	existing.light_color = MisLuaAPI.parse_color(str(entity.get("Color", "#FFFFFF")))
	existing.light_energy = float(entity.get("Brightness", 2.0))
	var range := float(entity.get("Range", 10.0))
	if existing is OmniLight3D:
		(existing as OmniLight3D).omni_range = range
	elif existing is SpotLight3D:
		var spot := existing as SpotLight3D
		spot.spot_range = range
		# spot_angle в Godot — в ГРАДУСАХ, это ПОЛУ-угол конуса (дефолт 45.0).
		# Раньше сюда шёл deg_to_rad(...): движок читал 0.78 как «0.78°»,
		# конус сжимался в точку и Spot не светил.
		spot.spot_angle = clampf(float(entity.get("Angle", 89.0)), 1.0, 89.0) * 0.5
	# Видимой «лампочки» больше нет: свет даёт только нода Light3D.
	# Вызов нужен, чтобы убрать Bulb, оставшийся в сцене от прошлой версии.
	_update_light_bulb(existing, existing.light_color)
	# Свет-нода — ребёнок блока (автоматически поворачивается с ним) или мир
	var owner: Node3D = _world_blocks.get(str(entity.get("ParentId", "")))
	if owner != null and is_instance_valid(owner):
		if existing.get_parent() != owner:
			if existing.get_parent() != null:
				existing.get_parent().remove_child(existing)
			owner.add_child(existing)
		existing.position = Vector3.ZERO
	else:
		if existing.get_parent() != world_root:
			if existing.get_parent() != null:
				existing.get_parent().remove_child(existing)
			world_root.add_child(existing)
		existing.global_position = _light_anchor(entity)
	# Направление: Facing + свободный угол RotX/RotY (поверх базовой грани)
	var dir := _facing_local_dir(str(entity.get("Facing", "Top")))
	if owner == null or not is_instance_valid(owner):
		dir = _light_facing_dir(entity)
	var final_basis := Basis.IDENTITY
	if dir.length_squared() > 0.0001:
		final_basis = _basis_from_dir(dir.normalized())
		var rotx := deg_to_rad(clampf(float(entity.get("RotX", 0.0)), -90.0, 90.0))
		var roty := deg_to_rad(float(entity.get("RotY", 0.0)))
		final_basis = final_basis * Basis(Vector3.RIGHT, rotx) * Basis(Vector3.UP, roty)
		existing.basis = final_basis
	# Спот на блоке: источник на грани в сторону луча
	if existing is SpotLight3D and owner != null and is_instance_valid(owner):
		var beam_local := final_basis * Vector3(0, 0, -1)
		existing.position = _light_face_offset_local(owner, beam_local)
	print("[LIGHT:game] ", ltype, " ", eid, ": color=", entity.get("Color", "#FFFFFF"),
			" dir=", dir.normalized(), " facing=", entity.get("Facing", "Top"),
			" rot=(", entity.get("RotX", 0.0), ", ", entity.get("RotY", 0.0), ")",
			" pos=", existing.global_position)

# ==================== Компоненты Sound / TextLabel / ClickDetector ====================

# Собирает ноды компонентов после построения мира и готовит диспетчер кликов.
func _build_components() -> void:
	# Карта id -> блок (блоки уже построены в world_root)
	_world_blocks.clear()
	for child in world_root.get_children():
		if child is MeshInstance3D and child.has_meta("id"):
			_world_blocks[str(child.get_meta("id"))] = child
	_project_path = str(WorldBuilder.pending_project_path)
	# Освобождаем старые ноды (перезагрузка мира / повторный вход)
	for d in [_world_sounds, _world_texts, _world_clicks]:
		for eid in d:
			var n: Node = d[eid]
			if n != null and is_instance_valid(n):
				n.queue_free()
	_world_sounds.clear()
	_world_texts.clear()
	_world_clicks.clear()
	_touch_blocks.clear()
	_touch_parent_map.clear()
	# Диспетчер кликов: один на сцену, слушает мышь и считает касания
	if _click_dispatcher != null and is_instance_valid(_click_dispatcher):
		_click_dispatcher.queue_free()
	_click_dispatcher = ClickDispatcherScript.new()
	_click_dispatcher.name = "ClickDispatcher"
	add_child(_click_dispatcher)
	_click_dispatcher.touched.connect(_on_touch)
	_click_dispatcher.player_touched.connect(_on_player_touch)
	for e in _world_entities:
		match str(e.get("Type", "")):
			"Sound":
				_sync_sound_node(e)
			"TextLabel":
				_sync_text_node(e)
			"ClickDetector":
				_sync_click_node(e)

# Создаёт/обновляет ноду Sound в игровом мире.
func _sync_sound_node(entity: Dictionary) -> void:
	if str(entity.get("Type", "")) != "Sound":
		return
	var eid := str(entity.get("Id", ""))
	var existing: Node = _world_sounds.get(eid)
	if existing == null or not is_instance_valid(existing):
		existing = SoundNodeScript.new()
		existing.name = "Sound_" + eid
		_world_sounds[eid] = existing
	existing.project_path = _project_path
	_attach_world_component(existing, entity)
	existing.apply(entity)

# Создаёт/обновляет ноду TextLabel в игровом мире.
func _sync_text_node(entity: Dictionary) -> void:
	if str(entity.get("Type", "")) != "TextLabel":
		return
	var eid := str(entity.get("Id", ""))
	var existing: Node = _world_texts.get(eid)
	if existing == null or not is_instance_valid(existing):
		existing = TextLabelNodeScript.new()
		existing.name = "TextLabel_" + eid
		_world_texts[eid] = existing
	_attach_world_component(existing, entity)
	var owner: Node3D = _world_blocks.get(str(entity.get("ParentId", "")))
	if owner != null and is_instance_valid(owner) and owner is MeshInstance3D:
		var mi := owner as MeshInstance3D
		var aabb := mi.get_aabb()
		existing.set_parent_half(aabb.size * mi.scale * 0.5)
		if existing.has_method("set_block_size"):
			existing.set_block_size(aabb.size * mi.scale)
	existing.apply(entity)

# Создаёт/обновляет ноду ClickDetector и регистрирует её в диспетчере.
func _sync_click_node(entity: Dictionary) -> void:
	if str(entity.get("Type", "")) != "ClickDetector":
		return
	var eid := str(entity.get("Id", ""))
	var existing: Node = _world_clicks.get(eid)
	if existing == null or not is_instance_valid(existing):
		existing = ClickDetectorNodeScript.new()
		existing.name = "ClickDetector_" + eid
		_world_clicks[eid] = existing
	_attach_world_component(existing, entity)
	var ppid := str(entity.get("ParentId", ""))
	existing.parent_block_id = ppid
	existing.apply(entity)
	# События кликов -> функции скрипта (OnClick / OnRightClick / OnWheelClick)
	existing.clicked.connect(func(): _emit_component_event(ppid, "OnClick"))
	existing.right_clicked.connect(func(): _emit_component_event(ppid, "OnRightClick"))
	existing.wheel_clicked.connect(func(): _emit_component_event(ppid, "OnWheelClick"))
	# Регистрация: блок родителя (или все блоки модели)
	var registered := 0
	var reg_ids: Array = []
	if _world_blocks.has(ppid):
		reg_ids.append(ppid)
	else:
		reg_ids = _subtree_block_ids(ppid)
	for bid in reg_ids:
		_click_dispatcher.register(bid, existing)
		_touch_parent_map[bid] = ppid
		_touch_blocks[bid] = {"node": _world_blocks[bid], "detector": existing}
		registered += 1
	if registered == 0:
		_click_dispatcher.register(ppid, existing)
	# Детектор на модели: область покрывает габариты всех блоков-членов,
	# иначе клики по дальним блокам не попадали бы в единичную коробку.
	if reg_ids.size() > 1:
		_sync_click_shape_for_model(existing, reg_ids)

# Задаёт области клика габариты модели: объединённый AABB блоков-членов.
func _sync_click_shape_for_model(det: Node, reg_ids: Array) -> void:
	var have := false
	var mnv := Vector3.ZERO
	var mxv := Vector3.ZERO
	for bid in reg_ids:
		var blk: MeshInstance3D = _world_blocks.get(bid)
		if blk == null or not is_instance_valid(blk):
			continue
		var gt: Transform3D = blk.global_transform
		var aabb: AABB = blk.get_aabb()
		for i in range(8):
			var w: Vector3 = gt * aabb.get_endpoint(i)
			if not have:
				mnv = w
				mxv = w
				have = true
			else:
				mnv = mnv.min(w)
				mxv = mxv.max(w)
	if not have:
		return
	det.global_position = (mnv + mxv) * 0.5
	det.set_click_shape_size((mxv - mnv).abs() + Vector3(0.4, 0.4, 0.4))

# Привязка ноды компонента: к блоку-родителю или к корню мира.
func _attach_world_component(node: Node3D, entity: Dictionary) -> void:
	var owner: Node3D = _world_blocks.get(str(entity.get("ParentId", "")))
	if owner != null and is_instance_valid(owner):
		if node.get_parent() != owner:
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			owner.add_child(node)
		node.position = Vector3.ZERO
	else:
		if node.get_parent() != world_root:
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			world_root.add_child(node)
		node.global_position = _world_anchor_position(entity)

# Якорь для компонента без прямого блока-родителя (как свет).
func _world_anchor_position(entity: Dictionary) -> Vector3:
	var pid := str(entity.get("ParentId", ""))
	var b: Node3D = _world_blocks.get(pid)
	if b != null and is_instance_valid(b):
		return b.global_position
	# модель: центр её блоков
	var acc := Vector3.ZERO
	var n := 0
	for bid in _subtree_block_ids(pid):
		var mb: Node3D = _world_blocks.get(bid)
		if mb != null and is_instance_valid(mb):
			acc += mb.global_position
			n += 1
	if n > 0:
		return acc / n
	return Vector3(0, 3, 0)

# Все id блоков под сущностью (родитель == entity_id, в т.ч. вложенно).
func _subtree_block_ids(entity_id: String) -> Array:
	var out: Array = []
	var stack: Array = [entity_id]
	while not stack.is_empty():
		var cur := str(stack.pop_back())
		for bid in _world_blocks:
			if str(_world_blocks[bid].get_meta("parent_id", "")) == cur:
				out.append(bid)
				stack.append(bid)
	return out

# Доставка события функции скрипта: ищем скрипты, привязанные к parent_id.
func _emit_component_event(parent_id: String, handler: String, args: Array = []) -> void:
	if lua_rt == null:
		return
	lua_rt.emit_event(parent_id, handler, args)

# КАСАНИЯ (OnTouch / PlayerTouch): локальный игрок + удалённые (сеть).
func _update_touches() -> void:
	if _click_dispatcher == null or _touch_blocks.is_empty():
		return
	if player == null or not is_instance_valid(player):
		return
	var players: Array = []
	if player != null and is_instance_valid(player):
		players.append({"pos": player.position, "who": "client"})
	# Удалённые игроки из net_players (хост); иначе ищем ноды в дереве
	var seen := {}
	for pid in net_players:
		var info: Variant = net_players[pid]
		if info == null or typeof(info) != TYPE_DICTIONARY:
			continue
		var rnode: Variant = info.get("node")
		if rnode == null or not is_instance_valid(rnode):
			rnode = _get_remote_player(int(pid))
		if rnode == null or not is_instance_valid(rnode):
			continue
		seen[str(pid)] = true
		players.append({
			"pos": rnode.position,
			"who": str(info.get("nick", "remote" + str(pid)))
		})
	# Клиенты не держат net_players — собираем RemotePlayer прямо из мира
	for child in world_root.get_children():
		if not (child is RemotePlayer):
			continue
		if seen.has(str(child.name)):
			continue
		players.append({"pos": child.position, "who": str(child.name)})
	_click_dispatcher.set_block_nodes(_touch_blocks)
	_click_dispatcher.update_touches_all(players)

func _on_touch(block_id: String) -> void:
	var pid := str(_touch_parent_map.get(block_id, block_id))
	_emit_component_event(pid, "OnTouch")

func _on_player_touch(block_id: String, who: String) -> void:
	var pid := str(_touch_parent_map.get(block_id, block_id))
	_emit_component_event(pid, "PlayerTouch", [who])

# --- свойства компонентов из скриптов (script.parent.sound / .textlabel / .detect) ---

func update_sound_property(entity_id: String, prop: String, value) -> bool:
	for i in _world_entities.size():
		if str(_world_entities[i].get("Id", "")) == entity_id \
				and str(_world_entities[i].get("Type", "")) == "Sound":
			_world_entities[i][prop] = value
			_sync_sound_node(_world_entities[i])
			return true
	return false

func update_text_property(entity_id: String, prop: String, value) -> bool:
	for i in _world_entities.size():
		if str(_world_entities[i].get("Id", "")) == entity_id \
				and str(_world_entities[i].get("Type", "")) == "TextLabel":
			_world_entities[i][prop] = value
			_sync_text_node(_world_entities[i])
			return true
	return false

func update_click_property(entity_id: String, prop: String, value) -> bool:
	for i in _world_entities.size():
		if str(_world_entities[i].get("Id", "")) == entity_id \
				and str(_world_entities[i].get("Type", "")) == "ClickDetector":
			_world_entities[i][prop] = value
			_sync_click_node(_world_entities[i])
			return true
	return false

func get_sound_entity_for_parent(parent_id: String) -> String:
	for e in _world_entities:
		if str(e.get("Type", "")) == "Sound" and str(e.get("ParentId", "")) == parent_id:
			return str(e.get("Id", ""))
	return ""

func get_text_entity_for_parent(parent_id: String) -> String:
	for e in _world_entities:
		if str(e.get("Type", "")) == "TextLabel" and str(e.get("ParentId", "")) == parent_id:
			return str(e.get("Id", ""))
	return ""

func get_click_entity_for_parent(parent_id: String) -> String:
	for e in _world_entities:
		if str(e.get("Type", "")) == "ClickDetector" and str(e.get("ParentId", "")) == parent_id:
			return str(e.get("Id", ""))
	return ""

# Управление воспроизведением звука (script.parent.sound.play() / stop()).
func sound_play(entity_id: String) -> bool:
	if not _world_sounds.has(entity_id):
		return false
	var n: Node = _world_sounds[entity_id]
	if n == null or not is_instance_valid(n):
		return false
	n.play_once()
	return true

func sound_stop(entity_id: String) -> bool:
	if not _world_sounds.has(entity_id):
		return false
	var n: Node = _world_sounds[entity_id]
	if n == null or not is_instance_valid(n):
		return false
	n.stop()
	return true

func sound_is_playing(entity_id: String) -> bool:
	if not _world_sounds.has(entity_id):
		return false
	var n: Node = _world_sounds[entity_id]
	return n != null and is_instance_valid(n) and n.is_playing()

func _update_light_bulb(node: Node3D, col: Color):
	# ВИДИМАЯ «ЛАМПОЧКА» УБРАНА.
	#
	# Раньше у каждого источника света создавалась сфера-лампочка
	# (SphereMesh, UNSHADED + emission). Она никак не пряталась и выглядела
	# как «странный кружок», висящий в воздухе рядом с фонарём — при том
	# что сам свет светит правильно.
	#
	# Теперь видимый источник света отсутствует: свет даёт сама нода
	# Light3D, а «лампочку» пользователь делает сам — меткой неона на
	# модели фонаря (см. пример lua_examples/Lamp.lua).
	#
	# Если лампочка осталась в сцене от прошлой версии — удаляем.
	if node == null or not is_instance_valid(node):
		return
	var old := node.get_node_or_null("Bulb")
	if old != null:
		old.queue_free()

func _light_face_offset_local(block: Node3D, dir_local: Vector3) -> Vector3:
	# get_aabb() есть у VisualInstance3D (MeshInstance3D), а не у Node3D
	var vi := block as VisualInstance3D
	if vi == null:
		return Vector3.ZERO
	var half := vi.get_aabb().size * 0.5
	var off := Vector3.ZERO
	if absf(dir_local.x) > 0.0001:
		off.x = half.x * signf(dir_local.x)
	if absf(dir_local.y) > 0.0001:
		off.y = half.y * signf(dir_local.y)
	if absf(dir_local.z) > 0.0001:
		off.z = half.z * signf(dir_local.z)
	return off

func _light_anchor(entity: Dictionary) -> Vector3:
	var pid := str(entity.get("ParentId", ""))
	var b: Node3D = _world_blocks.get(pid)
	if b != null and is_instance_valid(b):
		return b.global_position
	return Vector3(0, 3, 0)

func _facing_local_dir(facing: String) -> Vector3:
	match facing:
		"Bottom": return Vector3.DOWN
		"Front": return Vector3.FORWARD
		"Back": return Vector3.BACK
		"Left": return Vector3.LEFT
		"Right": return Vector3.RIGHT
		_: return Vector3.UP

func _light_facing_dir(entity: Dictionary) -> Vector3:
	var pid := str(entity.get("ParentId", ""))
	var local := _facing_local_dir(str(entity.get("Facing", "Top")))
	var b: Node3D = _world_blocks.get(pid)
	if b != null and is_instance_valid(b):
		return b.global_basis * local
	return local


func _basis_from_dir(dir: Vector3) -> Basis:
	var d := dir.normalized()
	var up := Vector3.UP
	if absf(d.dot(Vector3.UP)) > 0.99:
		up = Vector3.FORWARD
	var z := -d
	var x := up.cross(z).normalized()
	var y := z.cross(x)
	return Basis(x, y, z)

func _on_script_log(text: String):
	print("[MisLua] ", text)

func _on_script_error(text: String):
	print("[MisLua:error] ", text)
	if hud:
		hud.show_notice(text)
