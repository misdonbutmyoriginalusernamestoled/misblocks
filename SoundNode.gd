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

# Контейнер звуков проекта — папка .mbproj, нужна для поиска файла.
var project_path := ""

var _player: AudioStreamPlayer3D = null
var _path := ""
var _volume := 1.0
var _range := 30.0
var _enabled := true
var _looped := false


func _ready() -> void:
	# Свой плеер: имя "Player", чтобы не конфликтовать с другими детьми.
	if _player == null:
		_player = AudioStreamPlayer3D.new()
		_player.name = "Player"
		add_child(_player)


# Применяет настройки из словаря сущности. Создаёт/пересоздаёт плеер
# только при реальном изменении параметров — иначе звук заикался бы при
# любом обновлении панели свойств.
func apply(entity: Dictionary) -> void:
	if _player == null:
		_ready()
	var new_path := str(entity.get("Path", ""))
	var new_vol := float(entity.get("Volume", 1.0))
	var new_range := float(entity.get("Range", 30.0))
	var new_enabled := bool(entity.get("Enabled", true))
	var new_looped := bool(entity.get("Looped", false))
	var new_playing := bool(entity.get("Playing", false))

	# ФАЙЛ: перезагружаем только если путь изменился
	if new_path != _path:
		_path = new_path
		_player.stream = ProjectSounds.load_stream(_path, project_path)

	_volume = new_vol
	_range = new_range
	_enabled = new_enabled
	_looped = new_looped

	_player.volume_db = linear_to_db(maxf(_volume, 0.0001))
	# Range = 0 означает «слышно везде»: ставим максимум, движок затухания
	# на такой дистанции практически не слышно.
	_player.max_distance = _range if _range > 0.01 else 10000.0
	_player.unit_size = clampf(_range * 0.15, 0.5, 50.0)
	_player.autoplay = false

	if _player.stream != null:
		# Loop в AudioStream — свойство ресурса, поэтому выставляем на копии
		var st := _player.stream
		if st is AudioStreamWAV:
			(st as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD if _looped else AudioStreamWAV.LOOP_DISABLED
		elif st is AudioStreamOggVorbis:
			(st as AudioStreamOggVorbis).loop = _looped
		elif st is AudioStreamMP3:
			(st as AudioStreamMP3).loop = _looped

	# ИГРАТЬ/СТОП по флагу Playing и Enabled
	var should_play := new_playing and _enabled and _player.stream != null
	if should_play and not _player.playing:
		_player.play()
	elif not should_play and _player.playing:
		_player.stop()


# Разовая проигрывание (для скриптов: sound.play()).
func play_once() -> void:
	if _player == null or not _enabled or _player.stream == null:
		return
	_player.play()


func stop() -> void:
	if _player != null and _player.playing:
		_player.stop()


func is_playing() -> bool:
	return _player != null and _player.playing
