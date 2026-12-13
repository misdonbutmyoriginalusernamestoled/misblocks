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
const DecalNodeScript = preload("res://DecalNode.gd")
const ClickDetectorNodeScript = preload("res://ClickDetectorNode.gd")
const PhysicsMoveNodeScript = preload("res://PhysicsMoveNode.gd")
const WeldNodeScript = preload("res://WeldNode.gd")
const ClickDispatcherScript = preload("res://ClickDispatcher.gd")
const TermsGateScript = preload("res://TermsGate.gd")
# Чат и список игроков: только для игрового клиента (не для плейтеста из
# редактора), поэтому создаётся здесь, а не лежит в Game.tscn.
const ChatServiceScript = preload("res://client/ClientChatService.gd")
const UIScaleUtil = preload("res://UIScale.gd")

@onready var world_root: Node3D = $World
@onready var hud = $HUD

var player: CharacterBody3D
# Счётчик кадров в плейтесте (включается в Settings редактора)
var fps_label: Label = null
var _gpu_name := ""
# Не показываем цифры первые 1.5 с: на старте Engine выдаёт мусорные 1–50 FPS.
var _fps_start_ms := 0
var file_dialog: FileDialog

# ---- скрипты MisLua (Этап D) ----
var lua_rt: MisLuaRuntime
var active_scripts: Array = []    # последний список скриптов (для возврата в редактор)
var _world_blocks := {}           # id блока -> MeshInstance3D (для apperance)
# Сущности Model/Group/Light в игровом мире (копии из проекта редактора)
var _world_entities: Array = []
var _world_lighting: Dictionary = {}
# Ноды реальных источников света в игре: entity_id -> Light3D
var _world_lights := {}
# Ноды компонентов объектов в игре: entity_id -> SoundNode/TextLabelNode/ClickDetectorNode
var _world_sounds := {}
var _world_texts := {}
var _world_clicks := {}
var _world_decals := {}
var _world_physicsmoves := {}
var _world_welds := {}
# Диспетчер кликов и касаний (ClickDetector -> OnClick/OnTouch/...)
var _click_dispatcher: Node = null
# Блоки для проверки касаний: block_id -> {"node": Node3D}
var _touch_blocks := {}
# Сопоставление блока касания с родителем детектора (для адресации событий)
var _touch_parent_map := {}
# Дополнительные получатели касания (скрипты на блоках/моделях без
# ClickDetector): block_id -> Array[parent_id]
var _touch_extra_parents := {}
# Тела с PhysicsMove для события Touched: pm entity id -> описание.
# Собирается один раз после старта скриптов (active_scripts уже известны).
var _mover_descriptors := {}
var _movers_built := false
# Путь к проекту (.mbproj) — нужен для поиска звуков рядом с проектом
var _project_path := ""

# ---- сеть ----
var is_online := false
# Mobile adaptive 3D resolution: starts at 0.8 and adjusts to hold the FPS.
var _mobile_perf_time := 0.0
var _mobile_perf_frames := 0
var _mobile_perf_ready := false
var my_net_id := 0
var net_players := {}      # peer_id -> {"nick": String, "node": Node} (у хоста)
var net_states := {}       # peer_id -> {"x","y","z","rot_y"} (хосту от клиентов)
var net_bcast_timer := 0.0
var net_bcast_interval := 0.05    # 20 Гц - рассылка позиций хоста
var net_send_timer := 0.0
var net_send_interval := 0.04     # 25 Гц - отправка позиции клиента
# Синхронизация движущихся блоков (поезда, платформы, серверные скрипты).
# Хост сравнивает трансформы с прошлым тиком и рассылает только изменения;
# гости плавно подтягивают блоки к последней присланной позе.
const NET_BLOCK_INTERVAL := 0.033
const BLOCK_INTERP_DELAY_MS := 120
var net_block_timer := 0.0
const NET_ENTITY_INTERVAL := 0.4
var _net_entity_timer := 0.0
const NET_PROPS_INTERVAL := 0.12
var _net_props_timer := 0.0
var _net_props_cache: Dictionary = {}
var _net_block_cache: Dictionary = {}
var _net_block_targets: Dictionary = {}
# Host and guest clocks start at different moments. We estimate the offset from
# the fastest packet (lowest latency) and render the guest a little in the past
# using host timestamps. This keeps snapshot bursts from changing playback speed.
var _net_clock_offset := 0.0
var _net_clock_ready := false
var _net_block_host_id := 0
var _was_network_host := false
var _net_welcomed := false
# Ожидание подключения при Join. ENet на недоступный адрес может «молчать»
# десятки секунд, а игрок всё это время видит пустой мир и думает, что
# карта не загрузилась. По таймауту честно сообщаем, что связи нет.
var _join_timer: Timer = null
const JOIN_TIMEOUT_SEC := 12.0
# Прямой адрес пробуем быстро; если не вышло — relay.
const DIRECT_JOIN_TIMEOUT_SEC := 4.0
var _join_fallback_host := ""
var _join_fallback_port := 0
var _join_fallback_tried := false
# После TCP-подключения хост присылает снапшот мира сразу. Если его нет
# дольше этого времени, игрок видит пустую карту без объяснения причин —
# лучше честно сказать, что мир не пришёл.
const SNAPSHOT_TIMEOUT_SEC := 15.0
const SNAPSHOT_CHUNK_CHARS := 12000
var _awaiting_snapshot := false
# Host migration: after the host leaves, the lowest remaining peer takes the
# session over on the site and through the same relay; others reconnect.
var _migration_running := false
var _migration_code := ""
var _migration_relay_host := ""
var _migration_relay_port := 0
# Куски снапшота: новый протокол режет большой JSON на пакеты, иначе
# многотысячный мир мог не дойти одним RPC и игрок оставался в пустоте.
var _snapshot_chunks: Array = []
var _snapshot_chunk_id := ""
var _snapshot_chunk_total := 0

# ---- игровой клиент (приложение без редактора) ----
# true, когда мир запущен из client/Client.tscn: HUD показывает чат,
# а возврат ведёт в меню клиента, а не в редактор.
var client_mode := false
var _chat_service = null
# Обновление статуса Discord: опрос состава, чтобы карточка не врала о
# числе игроков, но не чаще, чем раз в несколько секунд.
var _presence_timer: Timer = null
# Облик своего персонажа из аккаунта: {"skin", "shirt", "face"}. Уходит в
# hello, чтобы другие игроки видели те же цвета и лицо.
var _local_appearance: Dictionary = {}
# Окно обязательного согласия с Terms of Service (только первый запуск).
var _terms_gate: Node = null

func _ready():
	client_mode = _detect_client_mode()
	# Облик из аккаунта читаем ДО спавна игрока: _spawn_player отложен, но
	# применяет облик сразу, чтобы персонаж не мигал цветами по умолчанию.
	if client_mode:
		var _session = get_node_or_null("/root/ClientSession")
		if _session != null:
			_local_appearance = _session.appearance()
			# Ник ставим ДО создания чата: локальный состав публикуется в
			# _setup_client_chat, и с ником по умолчанию в списке игроков
			# навсегда оставался «Player», даже когда аккаунт вошёл.
			NetworkManager.nick = str(_session.net_nick())
			# Handshake приходит уже после спавна: без сигнала персонаж
			# оставался в цветах из старого client.cfg и без аксессуаров.
			if not _session.appearance_changed.is_connected(refresh_local_appearance):
				_session.appearance_changed.connect(refresh_local_appearance)
	NetworkManager.message_received.connect(_on_net_message)
	NetworkManager.peer_connected.connect(_on_peer_connected)
	NetworkManager.peer_disconnected.connect(_on_peer_disconnected)
	NetworkManager.connected_to_server.connect(_on_connected_to_server)
	NetworkManager.connection_failed.connect(_on_connection_failed)
	NetworkManager.server_disconnected.connect(_on_server_disconnected)
	
	_build_environment()
	var _perf_world := Time.get_ticks_msec()
	_load_world()
	print("[PERF] GameRoot._load_world: ms=", Time.get_ticks_msec() - _perf_world)
	# Компоненты объектов (Sound/TextLabel/ClickDetector) строятся после мира —
	# им нужны блоки и список сущностей.
	var _perf_comp := Time.get_ticks_msec()
	_build_components()
	print("[PERF] GameRoot._build_components: ms=", Time.get_ticks_msec() - _perf_comp)
	# Спавн откладываем на следующий кадр: коллайдеры блоков регистрируются
	# в физическом пространстве только после первого physics-тика.
	call_deferred("_spawn_player")
	_setup_hud()
	# Чат монтируется после HUD: он добавляет свои панели в тот же CanvasLayer.
	_setup_client_chat()
	# Discord: только в игровом клиенте, не в плейтесте редактора.
	_setup_presence()
	# Масштаб интерфейса (только Control, 3D не трогаем).
	_apply_ui_scale_to_ui.call_deferred()
	# FPS-счётчик: та же настройка, что в редакторе (Settings -> General).
	# В плейтесте он тоже нужен — там как раз и важна производительность.
	_setup_fps_counter()
	# Первый запуск игры: обязательное согласие с Terms of Service.
	if not SettingsScript.has_accepted_terms():
		_show_terms_gate()
	
	if NetworkManager.is_host:
		is_online = true
		my_net_id = NetworkManager.my_id
		_register_local_net_player()
		print("🖥️ Game running as HOST (id ", my_net_id, ")")
		if hud:
			hud.set_net_status("Online (host)")

	# Клиент поднимает сеть сам, уже внутри игровой сцены. Порядок важен:
	# _spawn_player отложен раньше, поэтому к моменту _apply_client_session
	# локальный персонаж существует (хост регистрирует его в net_players).
	if client_mode:
		call_deferred("_apply_client_session")


func _apply_ui_scale_to_ui() -> void:
	UIScaleUtil.apply(get_tree().root, SettingsScript.get_ui_content_scale())


func _exit_tree():
	_cancel_join_timeout()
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

func _update_mobile_resolution(delta: float) -> void:
	if not (OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios")):
		return
	var vp := get_viewport()
	if vp == null:
		return
	if not _mobile_perf_ready:
		vp.scaling_3d_scale = 0.8
		_mobile_perf_ready = true
	_mobile_perf_time += delta
	_mobile_perf_frames += 1
	if _mobile_perf_time < 2.0:
		return
	var fps := float(_mobile_perf_frames) / maxf(_mobile_perf_time, 0.001)
	var scale := vp.scaling_3d_scale
	if fps < 45.0 and scale > 0.6:
		scale = maxf(0.6, scale - 0.1)
	elif fps > 58.0 and scale < 1.0:
		scale = minf(1.0, scale + 0.05)
	vp.scaling_3d_scale = scale
	_mobile_perf_time = 0.0
	_mobile_perf_frames = 0


func _process(delta):
	# Счётчик кадров обновляем ВСЕГДА, до всех ранних выходов: иначе при
	# офлайне (is_online == false) он застывал бы на первом значении.
	_update_mobile_resolution(delta)
	_update_fps_counter()
	# Тик рантайма скриптов MisLua (каждый кадр, не только в сети)
	if lua_rt and lua_rt.active_count() > 0:
		lua_rt.process_frame(delta)
	# КАСАНИЯ (OnTouch / PlayerTouch): все игроки — локальный + удалённые.
	# Важно проверять каждый кадр: у быстрого поезда тонкий StationDetector
	# (0.2 м) иначе проскакивает между тиками, и состав не начинает торможение.
	_update_touches()
	# Курсор «рука» над объектами с детектором кликов
	if _click_dispatcher != null and is_instance_valid(_click_dispatcher):
		_click_dispatcher.update_hover()
	if not is_online:
		return
	if NetworkManager.is_host and not _was_network_host:
		_unfreeze_networked_bodies()
	_was_network_host = NetworkManager.is_host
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
			var is_sitting := false
			if player.has_method("is_sitting"):
				is_sitting = bool(player.is_sitting())
			var pitch := 0.0
			if "look_pitch" in player:
				pitch = float(player.look_pitch)
			var speed01 := 0.0
			if player.has_method("get_anim_speed01"):
				speed01 = float(player.get_anim_speed01())
			var seat_id := ""
			var seat_local := Vector3.ZERO
			if player.has_method("get_seat_id"):
				seat_id = str(player.get_seat_id())
			if player.has_method("get_seat_local"):
				seat_local = player.get_seat_local()
			NetworkManager.send_to(1, NetProtocol.MSG_PLAYER_STATE, {
				"x": player.position.x,
				"y": player.position.y,
				"z": player.position.z,
				"rot_y": player.rotation.y,
				"on_ground": player.is_on_floor(),
				"sitting": is_sitting,
				"seat": seat_id,
				"seat_local": [seat_local.x, seat_local.y, seat_local.z],
				"look_pitch": pitch,
				"speed": speed01
			}, true)
	if NetworkManager.is_host:
		_broadcast_block_state(delta)
		_broadcast_block_props(delta)
		_broadcast_entity_state(delta)
	else:
		_apply_block_state(delta)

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
	sun.shadow_enabled = Atmosphere.shadows_on() and elev_deg > -8.0
	# Небо и окружающий свет под это же время суток.
	#
	# Environment НЕ пересобираем: цикл дня зовёт этот метод 20 раз в секунду,
	# а build_environment_blend() каждый раз создавал новые Environment, Sky,
	# Shader и ShaderMaterial — шейдер неба компилировался заново, и игра
	# подвисала (особенно в экспортированной сборке). Обновляем параметры
	# уже готового окружения.
	var we := get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we != null:
		var night_t := Atmosphere.night_blend(h)
		if we.environment == null:
			we.environment = Atmosphere.build_environment_blend(night_t)
		else:
			Atmosphere.apply_environment_blend(we.environment, night_t)
		if we.environment != null and we.environment.sky != null:
			Atmosphere.apply_sun_to_sky(
				we.environment.sky.sky_material, sun, night_t)

# Применяет освещение, пришедшее из проекта/плейтеста.
#
# ВАЖНО: днём GameRoot создаёт DayCycle, который сразу ставит своё стартовое
# время (8ч). Если просто вызвать set_time_of_day(project_time), следующий
# тик DayCycle перезапишет его обратно на 8ч — из-за этого «время в
# плейтесте не работает». Поэтому синхронизируем и саму ноду DayCycle.
func _apply_world_lighting(data: Dictionary) -> void:
	if typeof(data) != TYPE_DICTIONARY or data.is_empty():
		return
	if not data.has("time"):
		return
	_world_lighting = data.duplicate(true)
	var h := clampf(float(data.get("time", 12.0)), 0.0, 24.0)
	var dc = get_node_or_null("DayCycle")
	if dc != null and dc.has_method("set_hour"):
		# set_hour выставит dc.hour И применит свет через GameRoot.
		dc.set_hour(h)
	else:
		set_time_of_day(h)
	print("🌗 World lighting applied: ", h, "h")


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
		print("⚠️ DayCycle: res://DayCycle.gd failed to load — time of day is unavailable")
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
	box.size = Vector3(400, 40, 400)
	shape.shape = box
	shape.position = Vector3(0, -20, 0)
	ground.add_child(shape)
	add_child(ground)


func _load_world():
	# 0) Мир, выбранный в меню игрового клиента («Play» или «Host»).
	if client_mode:
		var session = get_node_or_null("/root/ClientSession")
		if session != null:
			var world_path := str(session.world_path)
			if not world_path.is_empty():
				session.world_path = ""
				var parsed = _load_json(world_path)
				if parsed.has("blocks"):
					var count = WorldBuilder.build_world_from_data(
							world_root, parsed["blocks"]).size()
					_world_entities = parsed.get("entities", [])
					if typeof(_world_entities) != TYPE_ARRAY:
						_world_entities = []
					_build_lights()
					_apply_world_lighting(parsed.get("lighting", {}))
					_start_scripts(parsed.get("scripts", []))
					print("🎮 Client: world loaded from ", world_path, " (", count, " blocks)")
					return
				push_warning("Client: no 'blocks' in " + world_path)
				# Сюда можно попасть со старым битым кэшем, скачанным до
				# появления проверки в ClientApi. Не делаем вид, что всё
				# хорошо: игрок должен понимать, почему мир пустой.
				if hud != null and is_instance_valid(hud) and hud.has_method("show_notice"):
					hud.show_notice("⚠️ This game's world file is broken — showing an empty world.")
			if str(session.mode) == "join":
				# Клиент: свой мир не строим — он придёт снапшотом от хоста.
				# Иначе на секунду показывалась бы пустая платформа.
				print("🎮 Client: waiting for the host's world snapshot")
				_world_entities = []
				_build_lights()
				return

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
		_apply_world_lighting(WorldBuilder.pending_world_lighting)
		WorldBuilder.pending_world_lighting = {}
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
				_apply_world_lighting(parsed.get("lighting", {}))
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
	var _perf_t0 := Time.get_ticks_msec()
	var text = file.get_as_text()
	var parsed = JSON.parse_string(text)
	print("[PERF] GameRoot._load_json: bytes=", text.length(), " parse_ms=", Time.get_ticks_msec() - _perf_t0)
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
	# Свой облик из аккаунта: цвета кожи/рубашки и лицо. В плейтесте из
	# редактора облика нет — персонаж остаётся таким, как в Player.mbproj.
	if not _local_appearance.is_empty() and player.has_method("apply_appearance"):
		player.apply_appearance(_local_appearance)
	# Смерть/респавн: HUD показывает меню с кнопкой Respawn.
	if player.has_signal("died"):
		player.died.connect(_on_player_died)
	if player.has_signal("respawned"):
		player.respawned.connect(_on_player_respawned)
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
	# В клиенте FPS/GPU — отладочный лейбл, а не часть игры.
	if client_mode:
		return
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
	_fps_start_ms = Time.get_ticks_msec()
	_gpu_name = RenderingServer.get_video_adapter_name()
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
	if Time.get_ticks_msec() - _fps_start_ms < 1500:
		fps_label.text = ""
		return
	fps_label.text = "%d FPS\n%s" % [Engine.get_frames_per_second(), _gpu_name]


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

func _on_player_died() -> void:
	if hud and hud.has_method("on_player_died"):
		hud.on_player_died()

func _on_player_respawned() -> void:
	if hud and hud.has_method("on_player_respawned"):
		hud.on_player_respawned()

func set_menu_open(open: bool):
	# Меню паузы (Esc): пока оно открыто, управление персонажем заблокировано
	if player and is_instance_valid(player) and player.has_method("set_input_enabled"):
		player.set_input_enabled(not open)
	# При открытии меню освобождаем мышь: иначе курсор остаётся захваченным
	# (в lock-режиме ПКМ могла быть зажата в момент нажатия Esc).
	if open and player and is_instance_valid(player) \
			and player.has_method("release_mouse"):
		player.release_mouse()

# ------------------------------------------------- terms of service gate ---

func _show_terms_gate() -> void:
	if _terms_gate != null and is_instance_valid(_terms_gate):
		return
	_terms_gate = TermsGateScript.new()
	_terms_gate.accepted.connect(_on_terms_accepted)
	add_child(_terms_gate)
	# Игрок появляется отложенно — блокируем управление на следующем кадре.
	_lock_player_for_terms.call_deferred()

func _lock_player_for_terms() -> void:
	if _terms_gate == null or not is_instance_valid(_terms_gate):
		return
	if player != null and is_instance_valid(player):
		if player.has_method("release_mouse"):
			player.release_mouse()
		if player.has_method("set_input_enabled"):
			player.set_input_enabled(false)

func _on_terms_accepted() -> void:
	_terms_gate = null
	if player != null and is_instance_valid(player) \
			and player.has_method("set_input_enabled"):
		player.set_input_enabled(true)

# ---------------------------------------------------------------- клиент

# Запущен ли мир из игрового клиента (а не кнопкой Play в редакторе).
func _detect_client_mode() -> bool:
	var session = get_node_or_null("/root/ClientSession")
	if session == null:
		return false
	return bool(session.client_mode)

func is_client_mode() -> bool:
	return client_mode

# Текущий состав сервера (для меню: жалоба на игрока, список игроков).
func roster() -> Array:
	if _chat_service != null:
		return _chat_service.players
	return []

# Перечитать облик из сессии и применить к уже существующему персонажу.
# Нужно после входа в аккаунт прямо в игре (меню по Esc): до этого игрок
# мог ходить гостем в цветах по умолчанию.
func refresh_local_appearance() -> void:
	var session = get_node_or_null("/root/ClientSession")
	if session == null:
		return
	_local_appearance = session.appearance()
	NetworkManager.nick = str(session.net_nick())
	if player != null and is_instance_valid(player) and player.has_method("apply_appearance"):
		player.apply_appearance(_local_appearance)
	if is_online and NetworkManager.is_host:
		# Обновляем свою запись: новым игрокам уйдёт уже актуальный облик.
		_register_local_net_player()

# Отключиться от сети и вернуться в офлайн-мир (меню → Disconnect).
func disconnect_to_offline() -> void:
	NetworkManager.stop()
	var live = get_node_or_null("/root/ClientSession")
	if live != null and live.has_method("stop_session"):
		live.stop_session(true)
	is_online = false
	_remove_all_remote_players()
	var session = get_node_or_null("/root/ClientSession")
	if session != null:
		session.mode = "offline"
		session.world_path = ""
		session.save_config()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	CrashGuardGDScript.begin_scene_switch()
	if hud != null and is_instance_valid(hud):
		hud.visible = false
	get_tree().change_scene_to_file("res://Game.tscn")

func _setup_client_chat() -> void:
	if not client_mode:
		return
	_chat_service = ChatServiceScript.new()
	_chat_service.name = "ClientChat"
	add_child(_chat_service)
	_chat_service.setup(self)
	if not _chat_service.line_added.is_connected(_on_chat_line):
		_chat_service.line_added.connect(_on_chat_line)
	if hud != null and hud.has_method("attach_chat"):
		hud.attach_chat(_chat_service)


func _on_chat_line(from: String, text: String, kind: String) -> void:
	if kind != "public":
		return
	var actor := _find_chat_actor(from)
	if actor != null and actor.has_method("show_chat"):
		actor.show_chat(text)


func _find_chat_actor(nick: String) -> Node:
	var wanted := nick.strip_edges().to_lower()
	if wanted.is_empty():
		return null
	if player != null and is_instance_valid(player) \
			and wanted == NetworkManager.nick.strip_edges().to_lower():
		return player
	if world_root == null:
		return null
	for child in world_root.get_children():
		if child is RemotePlayer:
			var remote := child as RemotePlayer
			if remote.get_nickname().strip_edges().to_lower() == wanted:
				return remote
	return null

# ---------------------------------------------------------------- Discord

func _setup_presence() -> void:
	if not client_mode:
		return
	var presence = get_node_or_null("/root/DiscordPresence")
	if presence == null or not presence.has_method("set_playing"):
		return
	_refresh_presence()
	if _presence_timer == null:
		_presence_timer = Timer.new()
		_presence_timer.one_shot = false
		_presence_timer.wait_time = 5.0
		_presence_timer.autostart = true
		_presence_timer.timeout.connect(_refresh_presence)
		add_child(_presence_timer)


# Собирает текущее состояние мира в одну карточку. Одинаковые состояния
# отсекает DiscordPresence: в Discord уходит пакет только при изменении.
func _refresh_presence() -> void:
	if not client_mode:
		return
	var presence = get_node_or_null("/root/DiscordPresence")
	if presence == null or not presence.has_method("set_playing"):
		return
	var session = get_node_or_null("/root/ClientSession")
	var mode := "offline"
	if NetworkManager.is_host and is_online:
		mode = "host"
	elif is_online:
		mode = "join"
	elif session != null and str(session.mode) == "join":
		# Подключение ещё идёт: для игрока это уже онлайн-сессия.
		mode = "join"
	var players := -1
	if is_online:
		players = maxi(1, roster().size())
	var title := ""
	if session != null:
		title = str(session.current_game_name)
	presence.set_playing(title, mode, players)

# Поднимает сеть по тому, что выбрано в меню клиента. Вызывается отложенно,
# когда персонаж уже создан: хост сразу регистрирует себя в net_players.
func _apply_client_session() -> void:
	var session = get_node_or_null("/root/ClientSession")
	if session == null:
		return
	NetworkManager.nick = str(session.net_nick())
	match str(session.mode):
		"host":
			host_game(int(session.port))
			if _chat_service != null:
				if is_online:
					_chat_service.on_host_started(int(session.port))
				else:
					_chat_service.say("Server", "Could not start the server on port " +
							str(session.port) + ".", "system")
		"join":
			join_game(str(session.host_ip), int(session.port))
			if _chat_service != null:
				_chat_service.on_join_started(str(session.host_ip), int(session.port))
		_:
			if _chat_service != null:
				_chat_service.on_offline_started()

# Выход в главное меню клиента (кнопка «Leave Server» в меню паузы).
func leave_to_menu(clear_pending: bool = true) -> void:
	NetworkManager.stop()
	var live = get_node_or_null("/root/ClientSession")
	if live != null and live.has_method("stop_session"):
		live.stop_session(true)
	WorldBuilder.pending_world_blocks = []
	WorldBuilder.pending_world_scripts = []
	WorldBuilder.pending_world_entities = []
	WorldBuilder.pending_editor_snapshot = {}
	WorldBuilder.pending_project_path = ""
	var session = get_node_or_null("/root/ClientSession")
	if session != null:
		session.mode = "offline"
		session.world_path = ""
		# Выход из мира не должен автоматически запускать другой мир: чистим
		# всё, что осталось от Play!/join, — иначе клиент на старте снова
		# откроет ту же или дефолтную игру. При переходе по новой ссылке из
		# IPC (clear_pending=false) ожидание, наоборот, надо сохранить.
		if clear_pending:
			session.pending_game_id = ""
			session.pending_code = ""
			session.pending_join_code = ""
		session.save_config()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	# Смена сцены штатная: CrashGuard не должен показывать окно краха.
	CrashGuardGDScript.begin_scene_switch()
	if hud != null and is_instance_valid(hud):
		hud.visible = false
	get_tree().change_scene_to_file("res://client/Client.tscn")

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
		# Компоненты (звук/подписи/детекторы) берём из того же файла и
		# пересобираем: раньше после Load World они оставались от старого
		# мира или отсутствовали.
		var entities = parsed.get("entities", [])
		if typeof(entities) != TYPE_ARRAY:
			entities = []
		_world_entities = entities
		_start_scripts(parsed.get("scripts", []))
		_build_components()
		_respawn_player()
		if is_online and NetworkManager.is_host:
			# Хост сменил мир — раздаём новый снапшот всем
			NetworkManager.broadcast(NetProtocol.MSG_WORLD_RELOAD, {
				"blocks": WorldBuilder.collect_blocks_from_nodes(world_root),
				"scripts": active_scripts,
				"entities": _world_entities,
				"lighting": _world_lighting,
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
	_refresh_presence()
	if hud:
		hud.show_notice("🖥️ Hosting on port " + str(port))
		hud.set_net_status("Online (host, port " + str(port) + ")")
	# Игровой клиент дополнительно публикует сессию на сайте: другие игроки
	# увидят её в списке и смогут зайти по коду.
	var session = get_node_or_null("/root/ClientSession")
	if client_mode and session != null and session.has_method("announce_session"):
		if not session.session_ready.is_connected(_on_session_ready):
			session.session_ready.connect(_on_session_ready)
		if not session.session_failed.is_connected(_on_session_failed):
			session.session_failed.connect(_on_session_failed)
		session.announce_session(port)

func _on_session_ready(code: String) -> void:
	# id игры уже ушёл в /api/sessions. Дальше он не нужен: иначе ручной
	# Host из меню после Play! приклеил бы старую игру к новой сессии.
	var live = get_node_or_null("/root/ClientSession")
	if live != null:
		live.pending_game_id = ""
		live.save_config()
	if hud:
		hud.show_notice("🌐 Session listed on misblocks.ru — code " + code)
		hud.set_net_status("Online (host, code " + code + ")")
	if _chat_service != null:
		_chat_service.say("Server", "Session code: " + code + ". Friends can join from misblocks.ru.",
				"system")
		if live != null and bool(live.relay_active):
			_chat_service.say("Server",
					"Relay is active — friends can join by code without port forwarding.", "system")
		elif live != null and not bool(live.upnp_open) and not str(live.upnp_message).is_empty():
			_chat_service.say("Server", str(live.upnp_message), "system")

func _on_session_failed(message: String) -> void:
	var live = get_node_or_null("/root/ClientSession")
	if live != null:
		live.pending_game_id = ""
		live.save_config()
	if hud:
		hud.show_notice("Session is LAN-only: " + message)

func join_game(ip: String, port: int):
	if is_online:
		return
	var live := get_node_or_null("/root/ClientSession")
	if live != null and not _join_fallback_tried and int(live.join_fallback_port) > 0 \
			and not str(live.join_fallback_host).is_empty() \
			and str(live.join_fallback_host) != ip:
		_join_fallback_host = str(live.join_fallback_host)
		_join_fallback_port = int(live.join_fallback_port)
	else:
		_join_fallback_host = ""
		_join_fallback_port = 0
	_awaiting_snapshot = false
	var err = NetworkManager.join(ip, port)
	if err != OK:
		if hud:
			hud.show_notice("Join failed: " + str(err))
		return
	# Ждём connected_to_server -> _on_connected_to_server (там hello)
	if hud:
		hud.show_notice("🔌 Connecting to " + ip + ":" + str(port) + "...")
		hud.set_net_status("Connecting...")
	if client_mode:
		var session = get_node_or_null("/root/ClientSession")
		if session != null and session.has_method("write_log"):
			session.write_log("Join: connecting to %s:%d\n" % [ip, port])
	_refresh_presence()
	var timeout := DIRECT_JOIN_TIMEOUT_SEC if not _join_fallback_host.is_empty() \
			and not _join_fallback_tried else JOIN_TIMEOUT_SEC
	_start_join_timeout(timeout)

func _start_join_timeout(duration: float = JOIN_TIMEOUT_SEC):
	if _join_timer == null:
		_join_timer = Timer.new()
		_join_timer.one_shot = true
		_join_timer.timeout.connect(_on_join_timeout)
		add_child(_join_timer)
	_join_timer.wait_time = duration
	_join_timer.start()

func _cancel_join_timeout():
	if _join_timer != null:
		_join_timer.stop()

func _on_join_timeout():
	# Прямой адрес мог быть недоступен: пробуем relay, не показывая ошибку.
	if _try_join_fallback():
		return
	# Случай 1: подключились, но мир так и не пришёл. Чаще всего хост — не
	# игра, а другой процесс/старая версия, либо снапшот потерялся. Молча
	# оставлять игрока в пустом мире нельзя.
	if is_online and _awaiting_snapshot:
		_awaiting_snapshot = false
		_snapshot_chunks = []
		_snapshot_chunk_id = ""
		is_online = false
		if client_mode:
			var session = get_node_or_null("/root/ClientSession")
			if session != null and session.has_method("write_log"):
				session.write_log("Join: connected, but no world snapshot arrived\n")
		# stop() помечает выход намеренным, поэтому «Host left» не появится;
		# своё сообщение показываем сами.
		NetworkManager.stop()
		if hud:
			hud.show_notice("❌ Connected, but the host did not send the world.")
			hud.set_net_status("Offline")
		if _chat_service != null:
			_chat_service.say("Server",
					"Connected to the host, but the world did not arrive. " +
					"Check that the host uses the same client version and is still in the game.",
					"system")
		return
	if is_online:
		return
	# Случай 2: соединения вообще не было.
	NetworkManager.stop()
	if hud:
		hud.show_notice("❌ Could not reach the host. Check the address, the port and that the host is running.")
		hud.set_net_status("Offline")
	if _chat_service != null:
		_chat_service.say("Server",
				"Could not reach the host. Check the address, the port and that the host is running.",
				"system")

func _register_local_net_player():
	# Локальный игрок хоста регистрируется как net-игрок (id = my_id)
	net_players[NetworkManager.my_id] = {
		"nick": NetworkManager.nick,
		"node": player,
		"appearance": _local_appearance,
	}

# ---------------------------------------------------------------- сеть: события

func _on_peer_connected(peer_id: int):
	# Хост: клиент сам пришлёт hello после подключения
	print("🔗 [Game] peer connected: ", peer_id)
	_refresh_presence()

func _on_peer_disconnected(peer_id: int):
	if not NetworkManager.is_host:
		return
	print("🔌 [Game] peer disconnected: ", peer_id)
	# Чат узнаёт об уходе ДО erase: иначе ник уже не восстановить.
	if _chat_service != null:
		_chat_service.notify_leave(peer_id)
	net_states.erase(peer_id)
	net_players.erase(peer_id)
	_remove_remote_player(peer_id)
	NetworkManager.broadcast(NetProtocol.MSG_PLAYER_LEAVE, {"id": peer_id})
	_refresh_presence()

func _on_connected_to_server():
	# Клиент: подключились к хосту — представляемся.
	# Таймер НЕ отменяем, а перезапускаем: соединение есть, но мир может
	# так и не прийти. Тогда через SNAPSHOT_TIMEOUT_SEC покажем ошибку,
	# а не оставим игрока в пустой карте.
	_awaiting_snapshot = true
	_start_join_timeout(SNAPSHOT_TIMEOUT_SEC)
	is_online = true
	my_net_id = NetworkManager.my_id
	_net_welcomed = false
	_refresh_presence()
	if client_mode:
		var session = get_node_or_null("/root/ClientSession")
		if session != null and session.has_method("write_log"):
			session.write_log("Join: connected, id=%d, waiting for snapshot\n" % my_net_id)
	var hello := {"nick": NetworkManager.nick}
	# Версия и протокол: хост сможет отличить старый/несовместимый клиент
	# и сказать причину вместо пустого мира.
	hello["version"] = _local_client_build()
	hello["protocol"] = int(NetProtocol.NET_PROTOCOL_VERSION)
	# Облик едет вместе с ником: по нему хост раскрасит нашу модель у себя и
	# передаст остальным в player_join.
	if not _local_appearance.is_empty():
		hello["appearance"] = _local_appearance
	NetworkManager.send_to(1, NetProtocol.MSG_HELLO, hello)
	if hud:
		hud.show_notice("✅ Connected, saying hello...")
		hud.set_net_status("Online")

func _on_connection_failed():
	_cancel_join_timeout()
	_awaiting_snapshot = false
	_snapshot_chunks = []
	_snapshot_chunk_id = ""
	is_online = false
	_refresh_presence()
	var live := get_node_or_null("/root/ClientSession")
	if live != null and live.has_method("clear_joined_session"):
		live.clear_joined_session()
	if NetworkManager.intentional_stop:
		return
	if _try_join_fallback():
		return
	if hud:
		hud.show_notice("❌ Connection failed")
		hud.set_net_status("Offline")

func _try_join_fallback() -> bool:
	if _join_fallback_tried or _join_fallback_host.is_empty() or _join_fallback_port <= 0:
		return false
	_join_fallback_tried = true
	var host := _join_fallback_host
	var port := _join_fallback_port
	_join_fallback_host = ""
	_join_fallback_port = 0
	NetworkManager.stop()
	NetworkManager.intentional_stop = false
	if hud:
		hud.show_notice("Switching to the relay…")
	join_game(host, port)
	return true

func _on_server_disconnected():
	_cancel_join_timeout()
	_awaiting_snapshot = false
	_snapshot_chunks = []
	_snapshot_chunk_id = ""
	is_online = false
	_refresh_presence()
	var live := get_node_or_null("/root/ClientSession")
	var old_code := ""
	var relay_host := ""
	var relay_port := 0
	if live != null:
		old_code = str(live.joined_session_code)
		relay_host = str(live.relay_host)
		relay_port = int(live.relay_port)
		if live.has_method("clear_joined_session"):
			live.clear_joined_session()
	# Игрок сам нажал Leave/Disconnect/Quit: это не «хост вышел».
	if NetworkManager.intentional_stop:
		return
	# Через relay можно передать хост: сессия и порт уже известны всем.
	if not old_code.is_empty() and relay_port > 0 and not relay_host.is_empty():
		_migration_code = old_code
		_migration_relay_host = relay_host
		_migration_relay_port = relay_port
		_begin_host_migration()
		return
	if hud:
		hud.show_notice("🛑 Host disconnected")
		hud.set_net_status("Offline")
	# Мир у нас остался целиком: любой игрок может продолжить его как хост.
	# Автоматическую передачу хоста без координатора (кто новый хост, по
	# какому адресу к нему подключаться) сделать нельзя — клиенты не знают
	# адресов друг друга, поэтому продолжаем вручную.
	if _chat_service != null:
		_chat_service.say("Server",
				"Host left. Esc → Host a world to continue with your copy, " +
				"or Quit game.", "system")

func _migration_candidate_id() -> int:
	var ids: Array = []
	for pid in net_players.keys():
		var n := int(pid)
		if n > 1 and not ids.has(n):
			ids.append(n)
	if my_net_id > 1 and not ids.has(my_net_id):
		ids.append(my_net_id)
	if ids.is_empty():
		return my_net_id
	ids.sort()
	return int(ids[0])

func _begin_host_migration() -> void:
	if _migration_running:
		return
	_migration_running = true
	var candidate := _migration_candidate_id()
	if hud:
		hud.show_notice("Host left. Choosing a new host…")
		hud.set_net_status("Reconnecting…")
	if candidate == my_net_id:
		if _chat_service != null:
			_chat_service.say("Server", "Host left. Taking over this session…", "system")
		await get_tree().create_timer(2.0).timeout
		if not is_online and _migration_running:
			_takeover_host()
		return
	# Не избранный: пробуем подключиться к тому же relay, пока новый хост
	# не поднимет ENet-сервер. 8 попыток по ~4 секунды.
	for i in 8:
		if not _migration_running or is_online:
			return
		if live_join_migration():
			await get_tree().create_timer(6.0).timeout
			if is_online:
				_migration_running = false
				if _chat_service != null:
					_chat_service.say("Server", "Reconnected to the new host.", "system")
				return
		await get_tree().create_timer(2.0).timeout
	_migration_running = false
	if hud:
		hud.show_notice("Could not find the new host. Host a world from the menu.")
		hud.set_net_status("Offline")

func live_join_migration() -> bool:
	if _migration_relay_host.is_empty() or _migration_relay_port <= 0:
		return false
	NetworkManager.stop()
	NetworkManager.intentional_stop = false
	var err := NetworkManager.join(_migration_relay_host, _migration_relay_port)
	if err != OK:
		return false
	_start_join_timeout(6.0)
	var live := get_node_or_null("/root/ClientSession")
	if live != null:
		live.joined_session_code = _migration_code
		live.mode = "join"
	return true

func _takeover_host() -> void:
	var live := get_node_or_null("/root/ClientSession")
	if live == null:
		_fail_host_migration("Client session is not available.")
		return
	var preferred := int(live.port)
	if preferred <= 0:
		preferred = 4242
	var port := preferred
	var err := NetworkManager.host(port)
	if err != OK:
		# Порт мог быть занят старым клиентом/другим приложением.
		for p in range(4242, 4260):
			err = NetworkManager.host(p)
			if err == OK:
				port = p
				break
	if err != OK:
		_fail_host_migration("Could not start a new host on this device.")
		return
	is_online = true
	my_net_id = NetworkManager.my_id
	NetworkManager.nick = str(live.net_nick()) if live.has_method("net_nick") else NetworkManager.nick
	_register_local_net_player()
	if hud:
		hud.set_net_status("Online (new host)")
	if not live.takeover_ready.is_connected(_on_takeover_ready):
		live.takeover_ready.connect(_on_takeover_ready, CONNECT_ONE_SHOT)
	if not live.takeover_failed.is_connected(_on_takeover_failed):
		live.takeover_failed.connect(_on_takeover_failed, CONNECT_ONE_SHOT)
	live.takeover_session(_migration_code, port)

func _on_takeover_ready(code: String) -> void:
	_migration_running = false
	var live := get_node_or_null("/root/ClientSession")
	if live != null:
		live.mode = "host"
		live.save_config()
	if hud:
		hud.show_notice("You are the host now.")
		hud.set_net_status("Online (host, session " + code + ")")
	if _chat_service != null:
		_chat_service.say("Server", "You are the host now. Waiting for players…", "system")

func _on_takeover_failed(message: String) -> void:
	_fail_host_migration(message)

func _fail_host_migration(message: String) -> void:
	_migration_running = false
	NetworkManager.stop()
	is_online = false
	if hud:
		hud.show_notice("Could not take over the session: " + message)
		hud.set_net_status("Offline")
	if _chat_service != null:
		_chat_service.say("Server", "Host migration failed: " + message, "system")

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
		NetProtocol.MSG_WORLD_CHUNK:
			_on_world_chunk(data)
		NetProtocol.MSG_KICK:
			_on_kick(data)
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
					"seat": str(data.get("seat", "")),
					"seat_local": data.get("seat_local", [0, 0, 0]),
					"look_pitch": float(data.get("look_pitch", 0.0)),
					"speed": float(data.get("speed", -1.0))
				}
				# Хост сразу двигает RemotePlayer клиента в реальном времени
				var host_remote = _get_remote_player(sender)
				if host_remote:
					var seat_id := str(data.get("seat", ""))
					var seat_local := _vec3_from_array(data.get("seat_local", []))
					host_remote.set_full_state(Vector3(
						float(data.get("x", 0.0)),
						float(data.get("y", 0.0)),
						float(data.get("z", 0.0))
					), float(data.get("rot_y", 0.0)),
					bool(data.get("on_ground", true)),
					bool(data.get("sitting", false)),
					float(data.get("look_pitch", 0.0)),
					float(data.get("speed", -1.0)),
					seat_id, seat_local)
					host_remote.set_seat_node(_world_blocks.get(seat_id, null))
		NetProtocol.MSG_PLAYER_STATE_BCAST:
			# Клиент: обновляем цель чужого игрока (интерполяция в RemotePlayer)
			if not NetworkManager.is_host:
				var pid = int(data.get("id", -1))
				if pid == my_net_id or pid <= 0:
					return
				var remote = _get_remote_player(pid)
				if remote:
					var seat_id := str(data.get("seat", ""))
					var seat_local := _vec3_from_array(data.get("seat_local", []))
					remote.set_full_state(Vector3(
						float(data.get("x", 0.0)),
						float(data.get("y", 0.0)),
						float(data.get("z", 0.0))
					), float(data.get("rot_y", 0.0)),
					bool(data.get("on_ground", true)),
					bool(data.get("sitting", false)),
					float(data.get("look_pitch", 0.0)),
					float(data.get("speed", -1.0)),
					seat_id, seat_local)
					remote.set_seat_node(_world_blocks.get(seat_id, null))
		NetProtocol.MSG_BLOCK_STATE:
			if not NetworkManager.is_host:
				_on_block_state(data)
		NetProtocol.MSG_ENTITY_STATE:
			if not NetworkManager.is_host:
				_apply_entity_state(data)
		NetProtocol.MSG_BLOCK_PROPS:
			if not NetworkManager.is_host:
				_apply_block_props(data)
		NetProtocol.MSG_SCRIPT_EVENT:
			if NetworkManager.is_host:
				var parent_id := str(data.get("parentId", ""))
				var script_event := str(data.get("event", ""))
				if not parent_id.is_empty() and script_event in ["OnClick", "OnRightClick", "OnWheelClick"]:
					_emit_component_event(parent_id, script_event)
		NetProtocol.MSG_SOUND:
			var sound_id := str(data.get("id", ""))
			var sound_action := str(data.get("action", ""))
			if sound_action == "play":
				_sound_play_local(sound_id)
			elif sound_action == "stop":
				_sound_stop_local(sound_id)
			if NetworkManager.is_host:
				NetworkManager.broadcast(NetProtocol.MSG_SOUND, {
					"id": sound_id,
					"action": sound_action,
				})

func _on_hello(sender: int, data: Dictionary):
	if not NetworkManager.is_host:
		return
	if _banned_peers.has(sender):
		NetworkManager.send_to(sender, NetProtocol.MSG_KICK, {"reason": "You are banned from this session."})
		if multiplayer.multiplayer_peer != null:
			multiplayer.multiplayer_peer.disconnect_peer(sender)
		return
	var nick_name = str(data.get("nick", "Player"))
	var protocol = int(data.get("protocol", 0))
	if protocol > 0 and protocol != int(NetProtocol.NET_PROTOCOL_VERSION):
		NetworkManager.send_to(sender, NetProtocol.MSG_KICK, {
			"reason": "Client protocol mismatch. Update the MisBlocks client and try again."
		})
		return
	var looks = data.get("appearance", {})
	if not (looks is Dictionary):
		looks = {}
	if _is_nick_banned(nick_name):
		NetworkManager.send_to(sender, NetProtocol.MSG_KICK, {"reason": "You are banned from this session."})
		if multiplayer.multiplayer_peer != null:
			multiplayer.multiplayer_peer.disconnect_peer(sender)
		return
	print("👋 Hello from peer ", sender, " (", nick_name, ")")
	net_players[sender] = {"nick": nick_name, "node": null, "appearance": looks}
	if _chat_service != null:
		_chat_service.notify_join(sender, nick_name)
	
	# 1) welcome — клиент узнаёт свой id
	NetworkManager.send_to(sender, NetProtocol.MSG_WELCOME, {
		"id": sender,
		"nickname": nick_name
	})
	# 2) snapshot мира (+ скрипты MisLua — клиент выполняет их локально)
	# ENTITIES ОБЯЗАТЕЛЬНЫ: Sound/TextLabel/ClickDetector/Decal построены
	# поверх блоков. Раньше в снапшот уходили только blocks/scripts, и у
	# присоединившихся игроков компонентов не было вовсе — звук, подписи и
	# кнопки «исчезали» при игре по сети.
	var snapshot := {
		"blocks": WorldBuilder.collect_blocks_from_nodes(world_root),
		"scripts": active_scripts,
		"entities": _world_entities,
		"lighting": _world_lighting
	}
	if protocol >= 2:
		_send_world_chunks(sender, snapshot)
	else:
		NetworkManager.send_to(sender, NetProtocol.MSG_WORLD_SNAPSHOT, snapshot)
	# 3) player_join для ВСЕХ известных игроков (новому — включая себя)
	_broadcast_player_join_for_all(sender)
	
	# Хост также создаёт RemotePlayer для нового клиента (виден локально)
	_create_remote_player(sender, nick_name, Vector3(0, 2, 0), looks)

# Снапшот мира одним RPC мог не дойти на больших мирах: JSON целиком
# упирался в лимит пакета, клиент оставался в пустоте. Режем на куски
# примерно по 12 000 символов и собираем на клиенте.
func _send_world_chunks(peer: int, snapshot: Dictionary) -> void:
	var json := JSON.stringify(snapshot)
	var total := maxi(1, int(ceil(float(json.length()) / float(SNAPSHOT_CHUNK_CHARS))))
	var chunk_id := str(Time.get_ticks_usec()) + "_" + str(peer)
	for i in range(total):
		NetworkManager.send_to(peer, NetProtocol.MSG_WORLD_CHUNK, {
			"id": chunk_id,
			"index": i,
			"total": total,
			"data": json.substr(i * SNAPSHOT_CHUNK_CHARS, SNAPSHOT_CHUNK_CHARS)
		})
	print("🌍 World snapshot: ", json.length(), " chars in ", total, " chunk(s)")

func _local_client_build() -> String:
	var session = get_node_or_null("/root/ClientSession")
	return str(session.CLIENT_BUILD) if session != null else ""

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
		# newcomer получает список всех; остальные — только newcomer.
		# Себе не отправляем: rpc_id(свой id) ENet запрещает («RPC on yourself»),
		# а свой игрок у хоста уже есть локально.
		var targets = [newcomer] if pid != newcomer else all_ids
		for t in targets:
			if t == NetworkManager.my_id:
				continue
			NetworkManager.send_to(t, NetProtocol.MSG_PLAYER_JOIN, {
				"id": pid,
				"nickname": info["nick"],
				"x": pos.x,
				"y": pos.y,
				"z": pos.z,
				"appearance": info.get("appearance", {}),
			})

func _on_world_chunk(data: Dictionary) -> void:
	if NetworkManager.is_host:
		return
	var chunk_id := str(data.get("id", ""))
	var total := int(data.get("total", 0))
	var index := int(data.get("index", -1))
	if total <= 0 or index < 0 or index >= total:
		return
	if chunk_id != _snapshot_chunk_id or _snapshot_chunks.size() != total:
		_snapshot_chunk_id = chunk_id
		_snapshot_chunk_total = total
		_snapshot_chunks = []
		_snapshot_chunks.resize(total)
		_snapshot_chunks.fill(null)
	_snapshot_chunks[index] = str(data.get("data", ""))
	for chunk in _snapshot_chunks:
		if chunk == null:
			return
	var json := ""
	for chunk in _snapshot_chunks:
		json += str(chunk)
	_snapshot_chunks = []
	_snapshot_chunk_id = ""
	var parsed = JSON.parse_string(json)
	if typeof(parsed) != TYPE_DICTIONARY:
		if hud:
			hud.show_notice("❌ The host's world snapshot is corrupted.")
		return
	_on_world_snapshot(parsed)

func _on_kick(data: Dictionary) -> void:
	var reason := str(data.get("reason", "The host closed the connection."))
	_cancel_join_timeout()
	_awaiting_snapshot = false
	is_online = false
	_snapshot_chunks = []
	_snapshot_chunk_id = ""
	NetworkManager.stop()
	if hud:
		hud.show_notice("❌ " + reason)
		hud.set_net_status("Offline")
	if _chat_service != null:
		_chat_service.say("Server", reason, "system")

func _on_world_snapshot(data: Dictionary):
	if NetworkManager.is_host:
		return
	_snapshot_chunks = []
	_snapshot_chunk_id = ""
	_cancel_join_timeout()
	_awaiting_snapshot = false
	WorldBuilder.clear_world(world_root)
	var blocks = data.get("blocks", [])
	var entities = data.get("entities", [])
	if typeof(entities) != TYPE_ARRAY:
		entities = []
	var count = WorldBuilder.build_world_from_data(world_root, blocks).size()
	# Сущности — ДО запуска скриптов и сборки компонентов: иначе
	# script.parent.sound/textlabel/detect не находят компонент, а
	# SoundNode/TextLabelNode вообще не создаются.
	_world_entities = entities
	_start_scripts(data.get("scripts", []))
	_apply_world_lighting(data.get("lighting", {}))
	_build_components()
	print("🌍 World snapshot received: ", count, " blocks, ", active_scripts.size(), " scripts")
	if client_mode:
		var session = get_node_or_null("/root/ClientSession")
		if session != null and session.has_method("write_log"):
			session.write_log("Join: world snapshot received (%d blocks)\n" % count)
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
	var entities = data.get("entities", [])
	if typeof(entities) != TYPE_ARRAY:
		entities = []
	var count = WorldBuilder.build_world_from_data(world_root, blocks).size()
	_world_entities = entities
	_start_scripts(data.get("scripts", []))
	_apply_world_lighting(data.get("lighting", {}))
	_build_components()
	_respawn_player()
	if hud:
		hud.show_notice("World reloaded (" + str(count) + " blocks)")

func _on_player_join(data: Dictionary):
	var pid = int(data.get("id", -1))
	var nick_name = str(data.get("nickname", "Player"))
	var looks = data.get("appearance", {})
	if not (looks is Dictionary):
		looks = {}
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
		_create_remote_player(pid, nick_name, pos, looks)
	else:
		_create_remote_player(pid, nick_name, pos, looks)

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
		var speed01 := 0.0
		if player.has_method("get_anim_speed01"):
			speed01 = float(player.get_anim_speed01())
		var seat_id := ""
		var seat_local := Vector3.ZERO
		if player.has_method("get_seat_id"):
			seat_id = str(player.get_seat_id())
		if player.has_method("get_seat_local"):
			seat_local = player.get_seat_local()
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
			"seat": seat_id,
			"seat_local": [seat_local.x, seat_local.y, seat_local.z],
			"look_pitch": pitch,
			"speed": speed01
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
			"seat": str(s.get("seat", "")),
			"seat_local": s.get("seat_local", [0, 0, 0]),
			"look_pitch": float(s.get("look_pitch", 0.0)),
			"speed": float(s.get("speed", -1.0))
		}, true)

# ---------------------------------------------------------------- block sync ---
# Серверные скрипты и PhysicsMove двигают блоки только у хоста. Гости получают
# изменения трансформов и плавно догоняют их; для RigidBody также передаётся
# скорость, чтобы игрок на сиденье ехал вместе с поездом.

func _unfreeze_networked_bodies() -> void:
	var seen := {}
	for raw in _world_blocks.values():
		if not (raw is Node3D) or not is_instance_valid(raw):
			continue
		if not raw.has_meta("physics_body"):
			continue
		var body = raw.get_meta("physics_body")
		if not (body is RigidBody3D) or not is_instance_valid(body):
			continue
		var body_id := int((body as Object).get_instance_id())
		if seen.has(body_id):
			continue
		seen[body_id] = true
		(body as RigidBody3D).freeze = false
		(body as RigidBody3D).sleeping = false


func _freeze_guest_bodies() -> void:
	var seen := {}
	for raw in _world_blocks.values():
		if not (raw is Node3D) or not is_instance_valid(raw):
			continue
		if not raw.has_meta("physics_body"):
			continue
		var body = raw.get_meta("physics_body")
		if not (body is RigidBody3D) or not is_instance_valid(body):
			continue
		var body_id := int((body as Object).get_instance_id())
		if seen.has(body_id):
			continue
		seen[body_id] = true
		(body as RigidBody3D).freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		(body as RigidBody3D).freeze = true


func _transform_to_array(xf: Transform3D) -> Array:
	var b := xf.basis
	return [
		b.x.x, b.x.y, b.x.z,
		b.y.x, b.y.y, b.y.z,
		b.z.x, b.z.y, b.z.z,
		xf.origin.x, xf.origin.y, xf.origin.z,
	]

func _transform_from_array(values) -> Transform3D:
	if not (values is Array) or values.size() < 12:
		return Transform3D.IDENTITY
	var b := Basis(
		Vector3(float(values[0]), float(values[1]), float(values[2])),
		Vector3(float(values[3]), float(values[4]), float(values[5])),
		Vector3(float(values[6]), float(values[7]), float(values[8])))
	return Transform3D(b, Vector3(float(values[9]), float(values[10]), float(values[11])))


func _vec3_from_array(values) -> Vector3:
	if not (values is Array) or values.size() < 3:
		return Vector3.ZERO
	return Vector3(float(values[0]), float(values[1]), float(values[2]))

func _broadcast_block_state(delta: float) -> void:
	net_block_timer += delta
	if net_block_timer < NET_BLOCK_INTERVAL:
		return
	net_block_timer = 0.0
	if _world_blocks.is_empty():
		return
	# Первый тик только запоминает исходные позы: снапшот мира уже прислал их.
	if _net_block_cache.is_empty():
		var seen0 := {}
		for raw_id in _world_blocks:
			var block0 = _world_blocks[raw_id]
			if not (block0 is Node3D) or not is_instance_valid(block0):
				continue
			var entry0 := _body_state(block0)
			var key0 := str(entry0.get("key", ""))
			if key0.is_empty() or seen0.has(key0):
				continue
			seen0[key0] = true
			_net_block_cache[key0] = {"t": entry0.get("t"), "v": entry0.get("v"), "sent": 0, "changed": 0}
		return
	var items: Array = []
	var seen := {}
	var now_ms := Time.get_ticks_msec()
	for raw_id in _world_blocks:
		var block = _world_blocks[raw_id]
		if not (block is Node3D) or not is_instance_valid(block):
			continue
		var entry := _body_state(block)
		var key := str(entry.get("key", ""))
		if key.is_empty() or seen.has(key):
			continue
		seen[key] = true
		var xf: Transform3D = entry.get("t")
		var old = _net_block_cache.get(key, null)
		var unchanged := false
		if old is Dictionary:
			var old_xf: Transform3D = old.get("t", xf)
			unchanged = old_xf.is_equal_approx(xf)
		if unchanged:
			# After a vehicle stops it stops changing, so keep sending a few
			# heartbeats with zero velocity; otherwise the guest keeps
			# extrapolating the last speed and then jumps.
			var is_body := str(entry.get("kind", "block")) == "body"
			var changed_at := int((old as Dictionary).get("changed", 0))
			var sent_at := int((old as Dictionary).get("sent", 0))
			if not is_body or changed_at <= 0 or now_ms - changed_at > 1500 or now_ms - sent_at < 250:
				continue
		var velocity: Vector3 = entry.get("v", Vector3.ZERO)
		_net_block_cache[key] = {
			"t": xf, "v": velocity, "sent": now_ms,
			"changed": now_ms if not unchanged else int((old as Dictionary).get("changed", now_ms)),
		}
		items.append({
			"id": str(raw_id),
			"k": str(entry.get("kind", "block")),
			"t": _transform_to_array(xf),
			"v": [velocity.x, velocity.y, velocity.z],
		})
		# Один пакет не должен разрастаться бесконечно; остальное уйдёт
		# следующим тиком, потому что кэш для этих блоков ещё старый.
		if items.size() >= 100:
			break
	if not items.is_empty():
		NetworkManager.broadcast(NetProtocol.MSG_BLOCK_STATE,
				{"items": items, "ts": now_ms, "h": NetworkManager.my_id}, true)

# Сварная сборка (поезд) имеет ОДНО RigidBody3D на много блоков. Шлём позу
# тела один раз, а не по пакету на каждый блок; гости двигают тело, и все
# дочерние меши едут вместе с ним.
func _broadcast_block_props(delta: float) -> void:
	_net_props_timer += delta
	if _net_props_timer < NET_PROPS_INTERVAL:
		return
	_net_props_timer = 0.0
	if _world_blocks.is_empty():
		return
	if _net_props_cache.is_empty():
		for raw_id in _world_blocks:
			var block0 = _world_blocks[raw_id]
			if block0 is Node3D and is_instance_valid(block0):
				_net_props_cache[str(raw_id)] = JSON.stringify(_block_props_view(block0))
		return
	var items: Array = []
	for raw_id in _world_blocks:
		var block = _world_blocks[raw_id]
		if not (block is Node3D) or not is_instance_valid(block):
			continue
		var props := _block_props_view(block)
		var key := JSON.stringify(props)
		if str(_net_props_cache.get(str(raw_id), "")) == key:
			continue
		_net_props_cache[str(raw_id)] = key
		items.append({"id": str(raw_id), "p": props})
	if not items.is_empty():
		NetworkManager.broadcast(NetProtocol.MSG_BLOCK_PROPS, {"items": items}, true)


func _block_props_view(block: Node) -> Dictionary:
	return {
		"tr": clampf(float(block.get_meta("transparency", 0.0)), 0.0, 1.0),
		"cc": bool(block.get_meta("can_collide", true)),
		"col": str(block.get_meta("color", "#FFFFFF")),
		"mat": str(block.get_meta("material", "Plastic")),
	}


func _apply_block_props(data: Dictionary) -> void:
	var items = data.get("items", [])
	if not (items is Array):
		return
	for raw in items:
		if not (raw is Dictionary):
			continue
		var item: Dictionary = raw
		var block = _world_blocks.get(str(item.get("id", "")), null)
		if not (block is MeshInstance3D) or not is_instance_valid(block):
			continue
		var props = item.get("p", {})
		if not (props is Dictionary):
			continue
		var transparency := clampf(float((props as Dictionary).get("tr", block.get_meta("transparency", 0.0))), 0.0, 1.0)
		var can_collide := bool((props as Dictionary).get("cc", block.get_meta("can_collide", true)))
		var color := str((props as Dictionary).get("col", block.get_meta("color", "#FFFFFF")))
		var material_name := str((props as Dictionary).get("mat", block.get_meta("material", "Plastic")))
		block.set_meta("transparency", transparency)
		block.set_meta("can_collide", can_collide)
		block.set_meta("color", color)
		block.set_meta("material", material_name)
		var shape := str(block.get_meta("type", "Cube"))
		if shape != "Sculpture":
			WorldBuilder.apply_material(block, color, transparency, shape, material_name)
		BlockPhysics.apply_can_collide(block)


func _broadcast_entity_state(delta: float) -> void:
	_net_entity_timer += delta
	if _net_entity_timer < NET_ENTITY_INTERVAL:
		return
	_net_entity_timer = 0.0
	var items: Array = []
	for e in _world_entities:
		if typeof(e) != TYPE_DICTIONARY:
			continue
		var etype := str(e.get("Type", ""))
		if etype == "Light":
			items.append({
				"id": str(e.get("Id", "")),
				"p": {
					"LightType": str(e.get("LightType", "Point")),
					"Color": str(e.get("Color", "#FFFFFF")),
					"Brightness": float(e.get("Brightness", 1.0)),
					"Range": float(e.get("Range", 10.0)),
					"Angle": float(e.get("Angle", 89.0)),
					"Facing": str(e.get("Facing", "Top")),
					"RotX": float(e.get("RotX", 0.0)),
					"RotY": float(e.get("RotY", 0.0)),
				},
			})
		elif etype == "Value":
			items.append({
				"id": str(e.get("Id", "")),
				"p": {"Value": str(e.get("Value", ""))},
			})
	if not items.is_empty():
		NetworkManager.broadcast(NetProtocol.MSG_ENTITY_STATE, {"items": items}, true)


func _apply_entity_state(data: Dictionary) -> void:
	var items = data.get("items", [])
	if not (items is Array):
		return
	for raw in items:
		if not (raw is Dictionary):
			continue
		var item: Dictionary = raw
		var eid := str(item.get("id", ""))
		var props = item.get("p", {})
		if eid.is_empty() or not (props is Dictionary):
			continue
		for i in _world_entities.size():
			var entity = _world_entities[i]
			if typeof(entity) != TYPE_DICTIONARY or str(entity.get("Id", "")) != eid:
				continue
			for key in (props as Dictionary).keys():
				entity[key] = (props as Dictionary)[key]
			if str(entity.get("Type", "")) == "Light":
				_sync_light_node(entity)
			break


func _body_state(block: Node) -> Dictionary:
	if block.has_meta("physics_body"):
		var body = block.get_meta("physics_body")
		if body is RigidBody3D and is_instance_valid(body):
			return {
				"key": "b" + str((body as Node).get_instance_id()),
				"kind": "body",
				"t": (body as Node3D).global_transform,
				"v": (body as RigidBody3D).linear_velocity,
			}
	return {
		"key": "k" + str((block as Node).get_instance_id()),
		"kind": "block",
		"t": (block as Node3D).global_transform,
		"v": Vector3.ZERO,
	}

func _on_block_state(data: Dictionary) -> void:
	var items = data.get("items", [])
	if not (items is Array):
		return
	var now := Time.get_ticks_msec()
	var host_id := int(data.get("h", 0))
	if host_id > 0 and host_id != _net_block_host_id:
		# New host (join or migration) means a different process clock.
		_net_block_host_id = host_id
		_net_clock_ready = false
	var host_ts := int(data.get("ts", 0))
	if host_ts > 0:
		var sample := float(now - host_ts)
		if not _net_clock_ready:
			_net_clock_offset = sample
			_net_clock_ready = true
		else:
			# Fastest observed packet is the best clock estimate; creep upward
			# slowly so a single lucky packet cannot yank the train forward.
			_net_clock_offset = minf(sample, _net_clock_offset + 0.05)
	for raw in items:
		if not (raw is Dictionary):
			continue
		var item: Dictionary = raw
		var key := str(item.get("id", ""))
		if key.is_empty() or not _world_blocks.has(key):
			continue
		var xf := _transform_from_array(item.get("t", []))
		var values = item.get("v", [])
		var velocity := Vector3.ZERO
		if values is Array and values.size() >= 3:
			velocity = Vector3(float(values[0]), float(values[1]), float(values[2]))
		var prev = _net_block_targets.get(key, {})
		var hist: Array = []
		if prev is Dictionary and prev.get("hist") is Array:
			hist = (prev.get("hist") as Array).duplicate()
		hist.append({"t": xf, "at": now, "ht": host_ts})
		while hist.size() > 8:
			hist.pop_front()
		_net_block_targets[key] = {
			"t": xf,
			"v": velocity,
			"body": str(item.get("k", "block")) == "body",
			"at": now,
			"ht": host_ts,
			"hist": hist,
		}

func _apply_block_state(delta: float) -> void:
	if _net_block_targets.is_empty():
		return
	var now := Time.get_ticks_msec()
	# Render moving objects a little in the past and interpolate through a
	# short snapshot history. Host timestamps (not arrival times) drive the
	# playback, so packets that arrive in bursts do not change the speed.
	var render_local := float(now - BLOCK_INTERP_DELAY_MS)
	var render_host := float(now) - _net_clock_offset - float(BLOCK_INTERP_DELAY_MS)
	var finished: Array = []
	for key in _net_block_targets.keys():
		var block = _world_blocks.get(key, null)
		if not (block is Node3D) or not is_instance_valid(block):
			finished.append(key)
			continue
		var info: Dictionary = _net_block_targets[key]
		var latest: Transform3D = info.get("t", (block as Node3D).global_transform)
		var at := int(info.get("at", now))
		var use_host := _net_clock_ready and int(info.get("ht", 0)) > 0
		var time_key := "ht" if use_host else "at"
		var render_time := render_host if use_host else render_local
		var target := latest
		var hist = info.get("hist", [])
		if hist is Array and hist.size() >= 2:
			var h: Array = hist
			var first: Dictionary = h[0]
			var last: Dictionary = h[h.size() - 1]
			if render_time <= float(first.get(time_key, 0)):
				target = first.get("t", latest)
			else:
				for i in range(1, h.size()):
					var a: Dictionary = h[i - 1]
					var b: Dictionary = h[i]
					var at_a := float(a.get(time_key, 0))
					var at_b := float(b.get(time_key, at_a + 1.0))
					if render_time <= at_b:
						var alpha := clampf((render_time - at_a) / maxf(0.001, at_b - at_a), 0.0, 1.0)
						target = (a.get("t", latest) as Transform3D).interpolate_with(
								b.get("t", latest) as Transform3D, alpha)
						break
				var last_time := float(last.get(time_key, 0))
				if render_time > last_time:
					var velocity := Vector3.ZERO
					var vraw = info.get("v", [])
					if vraw is Array and vraw.size() >= 3:
						velocity = Vector3(float(vraw[0]), float(vraw[1]), float(vraw[2]))
					var late := clampf((render_time - last_time) / 1000.0, 0.0, 0.12)
					if velocity.length_squared() > 0.0001:
						target.origin += velocity * late
		var is_body := bool(info.get("body", false))
		var body = null
		if block.has_meta("physics_body"):
			body = block.get_meta("physics_body")
			if not (body is RigidBody3D) or not is_instance_valid(body):
				body = null
		# Guests never own PhysicsMove or network-driven bodies. Freezing them
		# kinematically stops local gravity/collisions from fighting host data.
		if body is RigidBody3D and not NetworkManager.is_host:
			if not (body as RigidBody3D).freeze:
				(body as RigidBody3D).freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
				(body as RigidBody3D).freeze = true
		if now - at > 1500:
			if body is RigidBody3D:
				(body as Node3D).global_transform = latest
				(body as RigidBody3D).linear_velocity = Vector3.ZERO
			finished.append(key)
			continue
		if is_body and body is RigidBody3D:
			(body as Node3D).global_transform = target
			(body as RigidBody3D).linear_velocity = info.get("v", Vector3.ZERO)
			(body as RigidBody3D).sleeping = false
		else:
			(block as Node3D).global_transform = target
	for key in finished:
		_net_block_targets.erase(key)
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

func _create_remote_player(peer_id: int, nickname: String, pos: Vector3,
		looks: Dictionary = {}):
	if _get_remote_player(peer_id) != null:
		return
	var remote = RemotePlayerScript.new()
	remote.setup(peer_id, nickname, pos, looks)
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
	# ВОЗВРАТ В РЕДАКТОР — СНИМОК ДО PLAY, А НЕ ЖИВОЙ МИР.
	#
	# Раньше сюда уходил collect_blocks_from_nodes(world_root): блоки,
	# которые за время плейтеста упали, оставались лежать на новом месте,
	# а Anchor, снятый физикой/скриптом, терялся. Теперь редактор получает
	# ровно то состояние, которое было в момент нажатия Play.
	var snapshot: Dictionary = WorldBuilder.pending_editor_snapshot
	if not snapshot.is_empty():
		WorldBuilder.pending_world_blocks = []
		WorldBuilder.pending_world_scripts = []
		WorldBuilder.pending_world_entities = []
		var snap_blocks = snapshot.get("blocks", [])
		if typeof(snap_blocks) == TYPE_ARRAY:
			WorldBuilder.pending_world_blocks = (snap_blocks as Array).duplicate(true)
		var snap_scripts = snapshot.get("scripts", [])
		if typeof(snap_scripts) == TYPE_ARRAY:
			WorldBuilder.pending_world_scripts = (snap_scripts as Array).duplicate(true)
		var snap_entities = snapshot.get("entities", [])
		if typeof(snap_entities) == TYPE_ARRAY:
			WorldBuilder.pending_world_entities = (snap_entities as Array).duplicate(true)
		WorldBuilder.pending_editor_snapshot = {}
		print("🎮 Returning pre-play snapshot: ",
				WorldBuilder.pending_world_blocks.size(), " blocks")
	else:
		# Не плейтест из редактора (например, открытый игровой мир) —
		# возвращаем текущее состояние.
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
	# Скрипты перезапускаются — пересобрать адресатов события Touched.
	_mover_descriptors.clear()
	_movers_built = false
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
	_net_block_cache.clear()
	_net_block_targets.clear()
	_net_props_cache.clear()
	for child in world_root.get_children():
		if child is MeshInstance3D and child.has_meta("id"):
			_world_blocks[str(child.get_meta("id"))] = child
	# Запуск всех включённых скриптов
	var started := 0
	for s in active_scripts:
		if not bool(s.get("Enabled", true)):
			continue
		# Scripts marked "Server" run only on the host. Local scripts run on
		# every client, including the host. Offline worlds run both.
		if bool(s.get("Server", false)) and is_online and multiplayer.has_multiplayer_peer() \
				and not multiplayer.is_server():
			continue
		var target = _script_target(str(s.get("ParentId", "")))
		var app := MisLuaAPI.create_appearance(target)
		var res := lua_rt.run_script(str(s.get("Id", "script")), str(s.get("Source", "")), {
			"apperance": app,
			"output": MisLuaAPI.create_output(Callable(self, "_on_script_log")),
			# Время суток и цикл дня из скрипта (daycycle.set_hour / .hour)
			"daycycle": MisLuaAPI.create_daycycle(_ensure_day_cycle()),
			# Игрок: player.hurt(20) / .heal(10) / .kill() / .health
			# и players.hurt(who, 20) для PlayerTouch(who).
			"player": MisLuaAPI.create_player_target(self),
			"players": MisLuaAPI.create_players_target(self),
			# Корень мира для world/workspace/game.
			"host": self,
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
	if parent_id == "":
		return null
	# Скрипт на модели/группе/сущности, а не на блоке: отдаём обычный объект
	# дерева. Раньше здесь возвращался null, и `script.parent` ломался
	# (например, TrainController на модели поезда: controller.parent -> nil).
	if not _world_blocks.has(parent_id):
		return MisLuaAPI.create_instance_for_host(self, parent_id)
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
	var physicsmove_provider := func():
		return MisLuaAPI.create_physicsmove_target(self, str(get_physicsmove_entity_for_parent(parent_id)))
	var weld_provider := func():
		return MisLuaAPI.create_weld_target(self, str(get_weld_entity_for_parent(parent_id)))
	var value_provider := func():
		return MisLuaAPI.create_value_target(self, str(get_value_entity_for_parent(parent_id)))
	var target = MisLuaAPI.create_block_target(block, WorldBuilder.block_to_data(block),
			Callable(), light_provider, sound_provider, text_provider, click_provider,
			physicsmove_provider, weld_provider, value_provider)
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


func mislua_block_changed(block_id: String) -> Callable:
	# MisLua changes transparency/color on a copied property dictionary and
	# repaints the material. Write the new values back onto the node so the
	# block properties sync can send them to guests.
	var block = mislua_get_block_node(block_id)
	if block == null or not is_instance_valid(block):
		return Callable()
	return Callable(self, "_refresh_game_block_material_meta").bind(block)


func _refresh_game_block_material_meta(block) -> void:
	if not (block is MeshInstance3D) or not is_instance_valid(block):
		return
	var mat = block.get_surface_override_material(0)
	if mat is BaseMaterial3D:
		var color := (mat as BaseMaterial3D).albedo_color
		block.set_meta("color", "#" + color.to_html(false))
		block.set_meta("transparency", clampf(1.0 - color.a, 0.0, 1.0))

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
	_net_block_cache.clear()
	_net_block_targets.clear()
	_net_props_cache.clear()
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
	# МЯГКИЙ СВЕТ КАК В ROBLOX: без зеркального блика и с плавным затуханием.
	# specular = 0 убирает яркие ровные круги от ламп на потолке.
	existing.light_specular = 0.0
	var range := float(entity.get("Range", 10.0))
	if existing is OmniLight3D:
		var omni := existing as OmniLight3D
		omni.omni_range = range
		omni.omni_attenuation = 0.5
	elif existing is SpotLight3D:
		var spot := existing as SpotLight3D
		spot.spot_range = range
		spot.spot_attenuation = 0.5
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
	_net_block_cache.clear()
	_net_block_targets.clear()
	_net_props_cache.clear()
	for child in world_root.get_children():
		if child is MeshInstance3D and child.has_meta("id"):
			_world_blocks[str(child.get_meta("id"))] = child
	_project_path = str(WorldBuilder.pending_project_path)
	# Освобождаем старые ноды (перезагрузка мира / повторный вход)
	for d in [_world_sounds, _world_texts, _world_clicks, _world_decals, _world_physicsmoves, _world_welds]:
		for eid in d:
			var n: Node = d[eid]
			if n != null and is_instance_valid(n):
				n.queue_free()
	_world_sounds.clear()
	_world_texts.clear()
	_world_clicks.clear()
	_world_decals.clear()
	_world_physicsmoves.clear()
	_world_welds.clear()
	_touch_blocks.clear()
	_touch_parent_map.clear()
	_touch_extra_parents.clear()
	_mover_descriptors.clear()
	_movers_built = false
	# Диспетчер кликов: один на сцену, слушает мышь и считает касания
	if _click_dispatcher != null and is_instance_valid(_click_dispatcher):
		_click_dispatcher.queue_free()
	_click_dispatcher = ClickDispatcherScript.new()
	_click_dispatcher.name = "ClickDispatcher"
	add_child(_click_dispatcher)
	_click_dispatcher.touched.connect(_on_touch)
	_click_dispatcher.player_touched.connect(_on_player_touch)
	_click_dispatcher.body_touched.connect(_on_body_touched)
	for e in _world_entities:
		match str(e.get("Type", "")):
			"Sound":
				_sync_sound_node(e)
			"TextLabel":
				_sync_text_node(e)
			"ClickDetector":
				_sync_click_node(e)
			"TouchDetector":
				_register_touch_detector(e)
			"Decal":
				_sync_decal_node(e)
			"PhysicsMove":
				_sync_physicsmove_node(e)
			"Weld":
				_sync_weld_node(e)
	# СКРИПТАМ НЕ НУЖЕН CLICKDETECTOR ДЛЯ КАСАНИЙ.
	#
	# PlayerTouch(who) должен работать на любом блоке/модели, к которым
	# привязан скрипт (лава, аптечка и т.п.). Раньше _touch_blocks
	# заполнялся только в _sync_click_node, поэтому без ClickDetector
	# события касания не приходили вовсе.
	_register_script_touch_blocks()
	# Guests do not own physics: wait for the host's block_state and keep every
	# body kinematic until then, otherwise gravity and collisions can pull the
	# train or a door away from the host's authoritative transform.
	if is_online and not NetworkManager.is_host:
		_freeze_guest_bodies()


# Компонент TouchDetector: помечает блок/модель (и все её блоки) зоной
# касания для Touched(target) / OnTouch, не перехватывая клики мышью.
func _register_touch_detector(entity: Dictionary) -> void:
	if not bool(entity.get("Enabled", true)):
		return
	var ppid := str(entity.get("ParentId", ""))
	if ppid == "":
		return
	var ids: Array = []
	if _world_blocks.has(ppid):
		ids.append(ppid)
	else:
		ids = _subtree_block_ids(ppid)
	for raw in ids:
		var bid := str(raw)
		if bid == "" or not _world_blocks.has(bid):
			continue
		if not _touch_blocks.has(bid):
			_touch_blocks[bid] = {"node": _world_blocks[bid]}
		_touch_parent_map[bid] = ppid

# Регистрирует блоки-родители активных скриптов как зоны касания.
# Если скрипт привязан к модели — берём все блоки её поддерева.
func _register_script_touch_blocks() -> void:
	if _click_dispatcher == null:
		return
	var seen := {}
	for s in active_scripts:
		if typeof(s) != TYPE_DICTIONARY:
			continue
		if not bool(s.get("Enabled", true)):
			continue
		var pid := str(s.get("ParentId", ""))
		if pid == "":
			continue
		var ids: Array = []
		if _world_blocks.has(pid):
			ids.append(pid)
		else:
			ids = _subtree_block_ids(pid)
		for raw in ids:
			var bid := str(raw)
			if bid == "" or not _world_blocks.has(bid):
				continue
			if not _touch_blocks.has(bid):
				_touch_blocks[bid] = {"node": _world_blocks[bid]}
			# Не перетираем карту детектора: у блока могут быть оба
			# источника событий. Дополнительные родители шлются отдельно.
			if seen.has(bid + "|" + pid):
				continue
			seen[bid + "|" + pid] = true
			var extras: Array = _touch_extra_parents.get(bid, [])
			if not extras.has(pid):
				extras.append(pid)
				_touch_extra_parents[bid] = extras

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
	# В игре компонент звучит (автозапуск при Enabled).
	existing.editor_mode = false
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
		# Локальный габарит: scale блока уже наследуется дочерней нодой.
		var aabb := mi.get_aabb()
		existing.set_parent_half(aabb.size * 0.5)
		if existing.has_method("set_block_size"):
			# AutoScale/Stretch считают размер грани в МИРОВЫХ единицах:
			# нода — ребёнок блока и наследует его scale, поэтому локальный
			# AABB нужно домножить на масштаб блока. Иначе подпись на тонкой
			# табличке (0.02 × 0.16) растягивается до 1 × 1 и выглядит
			# огромной («Test» над крышей поезда).
			existing.set_block_size(aabb.size * mi.scale.abs())
	existing.apply(entity)

# Создаёт/обновляет ноду Decal в игровом мире.
func _sync_decal_node(entity: Dictionary) -> void:
	if str(entity.get("Type", "")) != "Decal":
		return
	var eid := str(entity.get("Id", ""))
	var existing: Node = _world_decals.get(eid)
	if existing == null or not is_instance_valid(existing):
		existing = DecalNodeScript.new()
		existing.name = "Decal_" + eid
		_world_decals[eid] = existing
	_attach_world_component(existing, entity)
	var owner: Node3D = _world_blocks.get(str(entity.get("ParentId", "")))
	if owner != null and is_instance_valid(owner) and owner is MeshInstance3D:
		var mi := owner as MeshInstance3D
		# Локальный габарит: scale блока уже наследуется дочерней нодой.
		var aabb := mi.get_aabb()
		existing.set_parent_half(aabb.size * 0.5)
		if existing.has_method("set_block_size"):
			existing.set_block_size(aabb.size * mi.scale.abs())
	existing.apply(entity)

# Создаёт/обновляет ноду PhysicsMove в игровом мире.
func _sync_physicsmove_node(entity: Dictionary) -> void:
	if str(entity.get("Type", "")) != "PhysicsMove":
		return
	var eid := str(entity.get("Id", ""))
	var existing: Node = _world_physicsmoves.get(eid)
	if existing == null or not is_instance_valid(existing):
		existing = PhysicsMoveNodeScript.new()
		existing.name = "PhysicsMove_" + eid
		_world_physicsmoves[eid] = existing
		add_child(existing)
	existing.setup(self, entity)

# Текущая скорость PhysicsMove вдоль направления (для script.parent.physicsmove.speed).
func get_physicsmove_velocity(entity_id: String) -> float:
	var node = _world_physicsmoves.get(entity_id, null)
	if node != null and is_instance_valid(node) and node.has_method("current_speed"):
		return float(node.current_speed())
	return 0.0

# Текущее направление «носа» состава в мировых координатах (для Lua:
# `pm.forward_direction`). Не путать с LookVector — это ЗАДАННАЯ тяга,
# а forward_direction — куда тело реально повёрнуто сейчас.
func get_physicsmove_forward(entity_id: String) -> Vector3:
	var node = _world_physicsmoves.get(entity_id, null)
	if node != null and is_instance_valid(node) and node.has_method("get_forward_direction"):
		return node.get_forward_direction()
	return Vector3(0, 0, -1)

# Мировая локальная ось X тела (правая сторона состава).
func get_physicsmove_right(entity_id: String) -> Vector3:
	var node = _world_physicsmoves.get(entity_id, null)
	if node != null and is_instance_valid(node) and node.has_method("get_right_direction"):
		return node.get_right_direction()
	return Vector3(1, 0, 0)

# Создаёт/обновляет ноду Weld в игровом мире.
func _sync_weld_node(entity: Dictionary) -> void:
	if str(entity.get("Type", "")) != "Weld":
		return
	var eid := str(entity.get("Id", ""))
	var existing: Node = _world_welds.get(eid)
	if existing == null or not is_instance_valid(existing):
		existing = WeldNodeScript.new()
		existing.name = "Weld_" + eid
		_world_welds[eid] = existing
		add_child(existing)
	existing.setup(self, entity)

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
	existing.clicked.connect(func(): _on_world_click(ppid, "OnClick"))
	existing.right_clicked.connect(func(): _on_world_click(ppid, "OnRightClick"))
	existing.wheel_clicked.connect(func(): _on_world_click(ppid, "OnWheelClick"))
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
func get_block_by_id(block_id: String):
	if _world_blocks.has(block_id):
		return _world_blocks[block_id]
	return null

# Все id блоков под сущностью (модель/папка/блок). Тот же контракт, что у
# GameMain.get_entity_member_ids: Weld и PhysicsMove в плейтесте используют
# его, чтобы работать не с одним блоком, а со всей моделью.
func get_entity_member_ids(entity_id: String) -> Array:
	if entity_id == "":
		return []
	return _subtree_block_ids(entity_id)

func _subtree_block_ids(entity_id: String) -> Array:
	var out: Array = []
	var stack: Array = [entity_id]
	while not stack.is_empty():
		var cur := str(stack.pop_back())
		# Вложенные СУЩНОСТИ (модель в модели, папки, компоненты): обходим
		# их тоже, иначе блоки вложенной модели не регистрировались как
		# зона касания — OnTouch/PlayerTouch срабатывал только на одной
		# части модели.
		for e in _world_entities:
			if typeof(e) != TYPE_DICTIONARY:
				continue
			if str((e as Dictionary).get("ParentId", "")) == cur:
				var eid := str((e as Dictionary).get("Id", ""))
				if eid != "" and not stack.has(eid):
					stack.append(eid)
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

# Клики по объектам — через хоста. Иначе локальный скрипт двери срабатывал
# только у нажавшего, а остальные видели закрытую дверь. Хост выполняет
# OnClick, после чего block_state рассылает движение двери всем.
func _on_world_click(parent_id: String, handler: String) -> void:
	if parent_id.is_empty():
		return
	if is_online and NetworkManager.is_networked() and not NetworkManager.is_host:
		NetworkManager.send_to(1, NetProtocol.MSG_SCRIPT_EVENT, {
			"parentId": parent_id,
			"event": handler,
		})
		return
	_emit_component_event(parent_id, handler)

# КАСАНИЯ (OnTouch / PlayerTouch): локальный игрок + удалённые (сеть).
# Отсутствие игрока не отключает касания телами (Touched): поезд должен
# работать и в мире без игрока (наблюдение, тесты).
func _update_touches() -> void:
	if _click_dispatcher == null or _touch_blocks.is_empty():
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
	# Тела с PhysicsMove добавляются в проверку касаний после старта
	# скриптов: получатели события Touched — это их скрипты.
	if not _movers_built and not active_scripts.is_empty():
		_movers_built = true
		_refresh_movers()
	_click_dispatcher.update_touches_all(players, _collect_movers())

func _on_touch(block_id: String) -> void:
	for pid in _touch_recipients(block_id):
		_emit_component_event(pid, "OnTouch")

func _on_player_touch(block_id: String, who: String) -> void:
	for pid in _touch_recipients(block_id):
		_emit_component_event(pid, "PlayerTouch", [who])


# Тело (поезд/машина с PhysicsMove) въехало в блок-зону. Скрипты тела
# получают Touched(target), где target — объект блока, которого коснулись.
# Так скрипт узнаёт ИМЕННО то, что задел, и может прочитать его Name,
# pos/size и дочерние Value (Dest, Direction, DoorLeft и т.п.).
func _on_body_touched(block_id: String, mover_id: String) -> void:
	var d: Dictionary = _mover_descriptors.get(mover_id, {})
	if d.is_empty():
		return
	var target = MisLuaAPI.create_instance_for_host(self, block_id)
	if target == null:
		return
	for raw in d.get("recipients", []):
		var pid := str(raw)
		if pid != "":
			_emit_component_event(pid, "Touched", [target])


# --- тела с PhysicsMove (событие Touched) ---

# Собирает описания движущихся тел: чем проверять касание, какие блоки
# пропускать (само тело) и каким скриптам слать Touched.
func _refresh_movers() -> void:
	_mover_descriptors.clear()
	for e in _world_entities:
		if typeof(e) != TYPE_DICTIONARY:
			continue
		if str(e.get("Type", "")) != "PhysicsMove":
			continue
		if not bool(e.get("Enabled", true)):
			continue
		var pm_id := str(e.get("Id", ""))
		var parent_id := str(e.get("ParentId", ""))
		if pm_id == "" or parent_id == "":
			continue
		# Ближайший контейнер (модель), в котором есть скрипт: для поезда
		# это модель с Engine и TrainController. Script на самой модели
		# тоже подходит.
		var info := _nearest_script_container(parent_id)
		if info.is_empty():
			continue
		# Отдельный блок-датчик (StationDetector) точнее, чем всё тело:
		# длинный Engine задевает платформу несколько метров, и Touched
		# приходит десятки раз подряд, хотя поезд уже стоит у станции.
		var nodes: Array = _mover_detector_nodes(info.get("blocks", []))
		# Датчики точны, но если на корме отдельного датчика нет, поезд
		# «не замечал» платформу при движении назад. Добавляем ещё точки по
		# всему representative-блоку: нос и корма тогда работают одинаково,
		# а повторные срабатывания гасит BODY_REARM_MS в ClickDispatcher.
		var representative := _mover_representative(parent_id)
		if representative != null and not nodes.has(representative):
			nodes.append(representative)
		if nodes.is_empty():
			continue
		var skip := {}
		for bid in info.get("blocks", []):
			skip[str(bid)] = true
		_mover_descriptors[pm_id] = {
			"nodes": nodes,
			"recipients": info.get("recipients", []),
			"skip": skip,
		}


# Необязательные блок-датчики в составе тела. Раньше брался только ПЕРВЫЙ
# блок с именем StationDetector, поэтому поезд, идущий назад, «не видел»
# платформу задним концом. Теперь собираются ВСЕ датчики: носовой и кормовой
# (StationDetector, StationDetectorBack, RearStationDetector и т.п.).
func _mover_detector_nodes(ids: Array) -> Array:
	var out: Array = []
	for raw in ids:
		var blk = _world_blocks.get(str(raw))
		if blk == null or not is_instance_valid(blk):
			continue
		var bname := str(blk.get_meta("name", ""))
		if bname == "" and blk is Node:
			bname = str((blk as Node).name)
		var lower := bname.to_lower()
		var is_detector := lower.begins_with("stationdetector") \
				or lower == "rearstationdetector" \
				or lower == "backstationdetector"
		if is_detector and not out.has(blk):
			out.append(blk)
	return out


# Блок-представитель тела: сам родитель PhysicsMove (Engine), иначе самый
# крупный блок его поддерева.
func _mover_representative(id: String) -> Node3D:
	var direct = _world_blocks.get(id)
	if direct != null and is_instance_valid(direct):
		return direct
	var best: Node3D = null
	var best_vol := -1.0
	for bid in _subtree_ids(id):
		var b = _world_blocks.get(str(bid))
		if b == null or not is_instance_valid(b):
			continue
		var mi := b as MeshInstance3D
		if mi == null:
			continue
		var s: Vector3 = mi.get_aabb().size * mi.scale.abs()
		var v := s.x * s.y * s.z
		if v > best_vol:
			best_vol = v
			best = b
	return best


# Поднимается от блока PhysicsMove вверх, пока не найдёт модель/блок,
# в поддереве которой есть хотя бы один скрипт. Возвращает адресатов
# (ParentId скриптов) и все id поддерева (их пропускаем как «свои»).
func _nearest_script_container(start_id: String) -> Dictionary:
	var cur := start_id
	var guard := 0
	while cur != "" and guard < 64:
		var ids := _subtree_ids(cur)
		var recipients: Array = []
		for s in active_scripts:
			if typeof(s) != TYPE_DICTIONARY:
				continue
			if not bool(s.get("Enabled", true)):
				continue
			var sp := str(s.get("ParentId", ""))
			if sp != "" and ids.has(sp) and not recipients.has(sp):
				recipients.append(sp)
		if not recipients.is_empty():
			return {"recipients": recipients, "blocks": ids}
		cur = _parent_of_id(cur)
		guard += 1
	return {}


# Все id (блоки + сущности) в поддереве, включая сам корень.
func _subtree_ids(root_id: String) -> Array:
	var out: Array = []
	if root_id == "":
		return out
	out.append(root_id)
	var stack: Array = [root_id]
	while not stack.is_empty():
		var cur := str(stack.pop_back())
		for e in _world_entities:
			if typeof(e) != TYPE_DICTIONARY:
				continue
			if str(e.get("ParentId", "")) == cur:
				var eid := str(e.get("Id", ""))
				if eid != "" and not out.has(eid):
					out.append(eid)
					stack.append(eid)
		for bid in _world_blocks:
			var blk = _world_blocks[bid]
			if blk == null or not is_instance_valid(blk):
				continue
			if str(blk.get_meta("parent_id", "")) == cur and not out.has(bid):
				out.append(str(bid))
				stack.append(str(bid))
	return out


func _parent_of_id(id: String) -> String:
	var b = _world_blocks.get(id)
	if b != null and is_instance_valid(b):
		return str(b.get_meta("parent_id", ""))
	for e in _world_entities:
		if typeof(e) == TYPE_DICTIONARY and str(e.get("Id", "")) == id:
			return str(e.get("ParentId", ""))
	return ""


# Мировые точки вдоль корпуса тела с шагом BODY_SAMPLE_STEP. Для поезда
# это линия по длине Engine — поворот блока учитывается global_transform.
func _mover_world_samples(node: Node3D) -> Array:
	var out: Array = []
	var mi := node as MeshInstance3D
	if mi == null:
		return out
	# get_aabb().size — размер МЕША (обычно 1×1×1), реальный размер задаёт
	# scale. Шаг считаем по мировому размеру, координаты — локальные.
	var mesh_size: Vector3 = mi.get_aabb().size
	var scl: Vector3 = mi.scale.abs()
	var gt: Transform3D = mi.global_transform
	var axis := Vector3(0, 0, 1)
	var local_len := mesh_size.z
	var world_len := local_len * scl.z
	if mesh_size.x * scl.x > world_len:
		axis = Vector3(1, 0, 0)
		local_len = mesh_size.x
		world_len = local_len * scl.x
	var count := clampi(int(ceil(world_len / 0.8)), 1, 33)
	if count <= 1:
		out.append(gt * Vector3.ZERO)
		return out
	var half := local_len * 0.5
	for i in range(count):
		var t := -half + (local_len * float(i) / float(count - 1))
		out.append(gt * (axis * t))
	return out


func _collect_movers() -> Array:
	var out: Array = []
	for pm_id in _mover_descriptors:
		var d: Dictionary = _mover_descriptors[pm_id]
		var samples: Array = []
		for node in d.get("nodes", []):
			if node == null or not is_instance_valid(node):
				continue
			samples.append_array(_mover_world_samples(node))
		if samples.is_empty():
			continue
		out.append({
			"id": str(pm_id),
			"samples": samples,
			"skip": d.get("skip", {}),
		})
	return out


# Все адресаты события касания для блока: родитель детектора (если есть)
# + родители скриптов, привязанных к блоку/модели.
func _touch_recipients(block_id: String) -> Array:
	var out: Array = []
	var primary := str(_touch_parent_map.get(block_id, block_id))
	if primary != "":
		out.append(primary)
	for raw in _touch_extra_parents.get(block_id, []):
		var pid := str(raw)
		if pid != "" and not out.has(pid):
			out.append(pid)
	return out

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

func update_physicsmove_property(entity_id: String, prop: String, value) -> bool:
	for i in _world_entities.size():
		if str(_world_entities[i].get("Id", "")) == entity_id \
				and str(_world_entities[i].get("Type", "")) == "PhysicsMove":
			_world_entities[i][prop] = value
			_sync_physicsmove_node(_world_entities[i])
			return true
	return false

func update_weld_property(entity_id: String, prop: String, value) -> bool:
	for i in _world_entities.size():
		if str(_world_entities[i].get("Id", "")) == entity_id \
				and str(_world_entities[i].get("Type", "")) == "Weld":
			_world_entities[i][prop] = value
			_sync_weld_node(_world_entities[i])
			return true
	return false

# Value: тип и значение. В игре ноды нет — данные живут в _world_entities
# и читаются/пишутся скриптами через script.parent.value.
func update_value_property(entity_id: String, prop: String, value) -> bool:
	for i in _world_entities.size():
		if str(_world_entities[i].get("Id", "")) == entity_id \
				and str(_world_entities[i].get("Type", "")) == "Value":
			if prop == "ValueType":
				var t := _normalize_value_type(str(value))
				_world_entities[i]["ValueType"] = t
				_world_entities[i]["Value"] = _coerce_value(t, _world_entities[i].get("Value"))
			elif prop == "Value":
				var t2 := _normalize_value_type(str(_world_entities[i].get("ValueType", "Bool")))
				_world_entities[i]["Value"] = _coerce_value(t2, value)
			else:
				_world_entities[i][prop] = value
			return true
	return false

static func _normalize_value_type(t: String) -> String:
	var s := t.strip_edges().capitalize()
	if s == "Int" or s == "Integer" or s == "Number":
		return "Int"
	if s == "String" or s == "Text":
		return "String"
	return "Bool"

static func _coerce_value(t: String, value):
	match t:
		"Int":
			if typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT:
				return int(value)
			if typeof(value) == TYPE_BOOL:
				return 1 if value else 0
			var s := str(value).strip_edges()
			return int(s) if s.is_valid_int() else 0
		"String":
			if typeof(value) == TYPE_BOOL:
				return "true" if value else "false"
			return str(value)
		_:
			if typeof(value) == TYPE_BOOL:
				return value
			if typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT:
				return float(value) != 0.0
			var ls := str(value).strip_edges().to_lower()
			return ls in ["true", "1", "yes", "on"]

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

func get_physicsmove_entity_for_parent(parent_id: String) -> String:
	for e in _world_entities:
		if str(e.get("Type", "")) == "PhysicsMove" and str(e.get("ParentId", "")) == parent_id:
			return str(e.get("Id", ""))
	return ""

func get_weld_entity_for_parent(parent_id: String) -> String:
	for e in _world_entities:
		if str(e.get("Type", "")) == "Weld" and str(e.get("ParentId", "")) == parent_id:
			return str(e.get("Id", ""))
	return ""

func get_value_entity_for_parent(parent_id: String) -> String:
	for e in _world_entities:
		if str(e.get("Type", "")) == "Value" and str(e.get("ParentId", "")) == parent_id:
			return str(e.get("Id", ""))
	return ""

# Управление воспроизведением звука (script.parent.sound.play() / stop()).
# Хост — источник истины: он играет звук и рассылает событие остальным.
# Клиентский вызов уходит хосту, чтобы звук услышали все, а не только автор.
func sound_play(entity_id: String) -> bool:
	if is_online and NetworkManager.is_networked():
		if not NetworkManager.is_host:
			NetworkManager.send_to(1, NetProtocol.MSG_SOUND, {"id": entity_id, "action": "play"})
			return true
		var ok := _sound_play_local(entity_id)
		NetworkManager.broadcast(NetProtocol.MSG_SOUND, {"id": entity_id, "action": "play"})
		return ok
	return _sound_play_local(entity_id)

func _sound_play_local(entity_id: String) -> bool:
	if not _world_sounds.has(entity_id):
		return false
	var n: Node = _world_sounds[entity_id]
	if n == null or not is_instance_valid(n):
		return false
	n.play_once()
	return true

func sound_stop(entity_id: String) -> bool:
	if is_online and NetworkManager.is_networked():
		if not NetworkManager.is_host:
			NetworkManager.send_to(1, NetProtocol.MSG_SOUND, {"id": entity_id, "action": "stop"})
			return true
		var ok := _sound_stop_local(entity_id)
		NetworkManager.broadcast(NetProtocol.MSG_SOUND, {"id": entity_id, "action": "stop"})
		return ok
	return _sound_stop_local(entity_id)

func _sound_stop_local(entity_id: String) -> bool:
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
	# Удаляем ЛЮБЫЕ визуальные меши-маркеры, оставшиеся от старых версий.
	# Раньше шар назывался "Bulb", но в промежуточных сборках имя могло
	# отличаться ("LightBulb", "BulbMesh"). Внутри ноды света пользовательских
	# блоков нет — там живут только служебные маркеры, поэтому чистим все
	# MeshInstance3D-дети, а не только узел с конкретным именем.
	for child in node.get_children():
		if child is MeshInstance3D:
			child.queue_free()
		elif child is Node3D and (child.name == "Bulb" or child.name == "LightBulb"):
			child.queue_free()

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
	var line := str(text)
	print("[MisLua] ", line)
	_dev_console_log(line, Color(0.86, 0.93, 0.88))

func _on_script_error(text: String):
	var line := str(text)
	print("[MisLua:error] ", line)
	_dev_console_log("[script] " + line, Color(1.0, 0.55, 0.5))
	if hud:
		hud.show_notice(text)

func _dev_console_log(text: String, color: Color = Color(0.88, 0.92, 0.88)) -> void:
	if hud == null:
		return
	var dc = hud.get("dev_console")
	if dc != null and is_instance_valid(dc) and dc.has_method("_log_line"):
		dc._log_line(text, color)

func register_dev_console(dc) -> void:
	if dc == null or not is_instance_valid(dc):
		return
	if lua_rt != null:
		lua_rt.on_log = Callable(self, "_on_script_log")
		lua_rt.on_error = Callable(self, "_on_script_error")

func kick_player(peer_id: int, reason: String = "Kicked by admin") -> bool:
	if not NetworkManager.is_host:
		if hud: hud.show_notice("Only host can kick.")
		return false
	if peer_id <= 1:
		return false
	NetworkManager.send_to(peer_id, NetProtocol.MSG_KICK, {"reason": reason})
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.disconnect_peer(peer_id)
	if hud: hud.show_notice("Kicked " + str(peer_id))
	return true

var _banned_peers := {}
var _banned_nicks := {}

func _is_nick_banned(nick: String) -> bool:
	return _banned_nicks.has(str(nick).strip_edges().to_lower())

func ban_player(peer_id: int, reason: String = "Banned by admin") -> bool:
	if not NetworkManager.is_host:
		if hud: hud.show_notice("Only host can ban.")
		return false
	var nick := ""
	if net_players.has(peer_id):
		nick = str(net_players[peer_id].get("nick", "")).strip_edges().to_lower()
	_banned_peers[peer_id] = {"reason": reason, "at": Time.get_unix_time_from_system()}
	if nick != "":
		_banned_nicks[nick] = true
	return kick_player(peer_id, reason)
