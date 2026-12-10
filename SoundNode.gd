extends Node3D
class_name SoundNode

# ==================== SoundNode.gd ====================
# ЗВУКОВОЙ КОМПОНЕНТ объекта: проигрывает файл из папки проекта.
#
# Создаётся для каждой Sound-сущности (см. GameMain.sync_sound_node и
# GameRoot._sync_sound_node). Свой AudioStreamPlayer3D на канал, поэтому
# дальность и панорама считаются движком автоматически.
#
# НАСТРОЙКИ (совпадают с полями сущности):
#   Path       — относительный путь в проекте ("sounds/click.wav")
#   Volume     — 0..1, множитель громкости
#   Range      — дальность слышимости в метрах (0 = без затухания)
#   Enabled    — выключенный звук молчит
#   Looped     — повтор по кругу
#   Playing    — играть ли прямо сейчас

const ProjectSounds = preload("res://ProjectSounds.gd")
const AssetLoaderScript = preload("res://AssetLoader.gd")

# Контейнер звуков проекта — папка .mbproj, нужна для поиска файла.
var project_path := ""

# true — нода живёт в редакторе. В редакторе звук НЕ играет вообще:
# это не превью-плеер, а игровой компонент. Автозапуск и play() работают
# только в игре (GameRoot), где этот флаг остаётся false.
var editor_mode := false

var _player: AudioStreamPlayer3D = null
# Отдельный НЕ позиционный плеер для прослушивания в редакторе: слышно
# всегда, независимо от того, где камера и далеко ли объект.
var _preview_player: AudioStreamPlayer = null
var _path := ""
var _volume := 1.0
var _range := 30.0
var _enabled := true
var _looped := false
var _playing := false

# --- ассет из библиотеки MisCreate (astid:<число>) ---
# Если AssetId задан, он ГЛАВНЕЕ локального Path: файл скачивается с сайта
# и кэшируется, поэтому проект можно открыть на другой машине без sounds/.
var _asset_ref := ""
var _asset_stream: AudioStream = null
var _asset_loader: Node = null
var _asset_pending := ""
var _local_stream: AudioStream = null
# Пользователь нажал Play в редакторе до окончания загрузки ассета —
# запустим звук сразу, как только файл будет готов.
var _preview_requested := false


func _ready() -> void:
	# Свой плеер: имя "Player", чтобы не конфликтовать с другими детьми.
	# Создаём только если его ещё нет — apply() мог сделать это раньше, и
	# тогда второй add_child выбросил бы ошибку.
	if _player == null or not is_instance_valid(_player):
		_player = AudioStreamPlayer3D.new()
		_player.name = "Player"
		_player.autoplay = false
	if _player.get_parent() == null:
		add_child(_player)


# Применяет настройки из словаря сущности. Создаёт/пересоздаёт плеер
# только при реальном изменении параметров — иначе звук заикался бы при
# любом обновлении панели свойств.
func apply(entity: Dictionary) -> void:
	# ВАЖНО: нода может быть ещё не в дереве (GameRoot создаёт её и только
	# потом добавляет). Тогда add_child не сработает и плеер останется без
	# родителя — поэтому создаём его принудительно, а не через _ready().
	if _player == null or not is_instance_valid(_player):
		_player = AudioStreamPlayer3D.new()
		_player.name = "Player"
		_player.autoplay = false
	if _player.get_parent() == null:
		add_child(_player)
	var new_path := str(entity.get("Path", ""))
	var new_asset := str(entity.get("AssetId", "")).strip_edges()
	var new_vol := float(entity.get("Volume", 1.0))
	var new_range := float(entity.get("Range", 30.0))
	var new_enabled := bool(entity.get("Enabled", true))
	var new_looped := bool(entity.get("Looped", false))
	var new_playing := bool(entity.get("Playing", false))

	# АССЕТ: смена AssetId сбрасывает скачанный поток и запускает загрузку.
	# Пустой AssetId — обычный локальный файл Path (старое поведение).
	if new_asset != _asset_ref:
		_asset_ref = new_asset
		_asset_stream = null
		_asset_pending = ""
		if _asset_ref != "":
			_start_asset_load(_asset_ref)

	# ЛОКАЛЬНЫЙ ФАЙЛ: перезагружаем только если путь изменился.
	if new_path != _path or (_local_stream == null and _asset_ref == ""):
		_path = new_path
		_local_stream = ProjectSounds.load_stream(_path, project_path)
	_path = new_path
	_update_stream()

	_volume = new_vol
	_range = new_range
	_enabled = new_enabled
	_looped = new_looped
	_playing = new_playing

	_player.volume_db = linear_to_db(maxf(_volume, 0.0001))
	# Range = 0 означает «слышно везде». Раньше ставился только огромный
	# max_distance, но затухание всё равно работало: на большом расстоянии
	# звук уходил в ноль. Для режима «везде» отключаем затухание совсем.
	if _range <= 0.01:
		_player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
		_player.max_distance = 10000.0
		_player.unit_size = 10.0
	else:
		_player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		_player.max_distance = _range
		_player.unit_size = clampf(_range * 0.15, 0.5, 50.0)
	_player.autoplay = false

	_apply_loop()

	# ИГРАТЬ/СТОП. В игре звук стартует АВТОМАТИЧЕСКИ, если он включён:
	# отдельный флаг/кнопка Play не нужны. В редакторе не играем никогда.
	if editor_mode:
		# На случай, если звук успел запуститься до переключения режима.
		if _player.playing:
			_player.stop()
		return
	if _enabled and _player.stream != null:
		if not _player.playing:
			# Нода может быть ещё не в дереве: откладываем старт до готовности.
			if _player.is_inside_tree():
				_player.play()
			else:
				_play_when_ready()
	elif _player.playing:
		_player.stop()


# Какой поток сейчас активен: скачанный ассет главнее локального файла.
func _update_stream() -> void:
	if _player == null or not is_instance_valid(_player):
		return
	var desired: AudioStream = _asset_stream if _asset_ref != "" else _local_stream
	if _player.stream != desired:
		_player.stream = desired


# Loop в AudioStream — свойство ресурса, поэтому выставляем на самом потоке.
func _apply_loop() -> void:
	if _player == null or _player.stream == null:
		return
	var st := _player.stream
	if st is AudioStreamWAV:
		(st as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD if _looped else AudioStreamWAV.LOOP_DISABLED
	elif st is AudioStreamOggVorbis:
		(st as AudioStreamOggVorbis).loop = _looped
	elif st is AudioStreamMP3:
		(st as AudioStreamMP3).loop = _looped


# Скачивает звук по astid и подставляет его в плеер, когда файл готов.
func _start_asset_load(ref: String) -> void:
	if AssetLoaderScript.parse_id(ref) <= 0:
		print("⚠️ Sound: invalid AssetID '", ref, "'")
		return
	_asset_pending = ref
	if _asset_loader != null and is_instance_valid(_asset_loader):
		_asset_loader.queue_free()
	_asset_loader = AssetLoaderScript.new()
	_asset_loader.name = "SoundAssetLoader"
	add_child(_asset_loader)
	_asset_loader.resolved.connect(_on_asset_ready)
	_asset_loader.failed.connect(_on_asset_failed)
	_asset_loader.request(ref, "sound")


func _on_asset_ready(ref: String, path: String, kind: String) -> void:
	if ref != _asset_ref:
		return
	_asset_pending = ""
	if kind != "sound":
		print("⚠️ Sound: ", ref, " is not a sound asset")
		return
	_asset_stream = AssetLoaderScript.load_audio(path)
	if _asset_stream == null:
		print("⚠️ Sound: could not load audio for ", ref)
		return
	_update_stream()
	_apply_loop()
	# В редакторе автозапуска нет, но Preview в свойствах — явный запрос.
	if editor_mode:
		if _preview_requested:
			_preview_requested = false
			preview()
		return
	# В игре скачанный звук сразу включается (Enabled), без кнопки Play.
	if _enabled:
		if _player.is_inside_tree():
			_player.play()
		else:
			_play_when_ready()


func _on_asset_failed(_ref: String, _message: String) -> void:
	_asset_pending = ""


# Отложенный старт: играть можно только из дерева сцены, иначе Godot пишет
# «Playback can only happen when a node is inside the scene tree».
func _play_when_ready() -> void:
	if _player == null or _player.stream == null or not _enabled or editor_mode:
		return
	if _player.is_inside_tree():
		_player.play()
		return
	# await: продолжим сразу, как нода попадёт в дерево (обычно в тот же кадр).
	await tree_entered
	# Кадр может закончиться раньше, чем дерево сцены «освоит» узел, — тогда
	# play() пишет «Playback can only happen when a node is inside the scene
	# tree». Ждём один кадр процесса: к этому моменту узел точно готов.
	await get_tree().process_frame
	if _player != null and _player.stream != null and _enabled and not _player.playing:
		_player.play()


# Разовая проигрывание (для скриптов: sound.play()).
func play_once(allow_editor := false) -> void:
	if _player == null or not is_instance_valid(_player):
		return
	# В редакторе автозапуска/скриптов нет: только явный предпросмотр.
	if editor_mode and not allow_editor:
		return
	if not _enabled:
		print("🔇 sound_play: sound is disabled (Enabled = false): ", _path)
		return
	if _player.stream == null:
		# Ассет мог ещё скачиваться — запустим, когда он будет готов.
		if _asset_ref != "":
			_preview_requested = allow_editor
		print("🔇 sound_play: file failed to load — check Path/AssetId: ",
				_asset_ref if _asset_ref != "" else _path)
		return
	# Воспроизведение возможно только из дерева сцены (иначе Godot пишет
	# «Playback can only happen when a node is inside the scene tree»).
	if not _player.is_inside_tree():
		print("🔇 sound_play: sound node is not in the scene: ", _path)
		return
	_player.play()
	print("🔊 sound_play: ", _path, " (stream=", _player.stream.get_class(), ")")


# Предпросмотр звука из панели свойств (только редактор): можно слушать,
# не запуская игру. На игру не влияет — там звук стартует сам.
func preview() -> void:
	if _player == null or not is_instance_valid(_player):
		return
	if _player.stream == null:
		if _asset_ref != "":
			_preview_requested = true
		return
	if not _enabled:
		return
	# 2D-плеер без затухания: предпросмотр слышен даже если объект далеко
	# от камеры (3D-звук в такой ситуации был бы очень тихим).
	if _preview_player == null or not is_instance_valid(_preview_player):
		_preview_player = AudioStreamPlayer.new()
		_preview_player.name = "PreviewPlayer"
		add_child(_preview_player)
	_preview_player.stream = _player.stream
	_preview_player.volume_db = _player.volume_db
	_preview_player.play()


# Включить/выключить звук без потери настроек (кнопка Enabled в свойствах).
func set_enabled(on: bool) -> void:
	_enabled = on
	if _player == null or not is_instance_valid(_player):
		return
	if not on and _player.playing:
		_player.stop()


func stop() -> void:
	if _preview_player != null and is_instance_valid(_preview_player) and _preview_player.playing:
		_preview_player.stop()
	if _player != null and _player.playing:
		_player.stop()


func is_playing() -> bool:
	return _player != null and _player.playing
