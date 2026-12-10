extends Node
# НЕ ДОБАВЛЯЙ class_name!

signal project_loaded(project_data: Dictionary)
signal project_saved(project_data: Dictionary)

static var _instance: Node

# Диагностика --fps-log: храним САМЫЙ ДОЛГИЙ кадр за период. Средний FPS
# может быть высоким, а игра всё равно «лагает» из-за редких подвисаний —
# spike_ms как раз показывает такие рывки.
var _fps_logging := false
var _fps_max_delta := 0.0


func _ready():
	_instance = self
	# Диагностика производительности: --fps-log печатает стабильный FPS раз
	# в 2 секунды (в exported-сборке это единственный способ увидеть цифры
	# в логе, а не только на экране).
	if "--fps-log" in OS.get_cmdline_args() \
			or "--fps-log" in OS.get_cmdline_user_args():
		_fps_logging = true
		set_process(true)
		var timer := Timer.new()
		timer.wait_time = 2.0
		timer.autostart = true
		timer.timeout.connect(_log_fps)
		add_child(timer)
		_log_fps.call_deferred()


func _process(delta: float) -> void:
	if _fps_logging and delta > _fps_max_delta:
		_fps_max_delta = delta


func _log_fps() -> void:
	var win := get_window()
	if win == null:
		return
	print("📈 FPS=", Engine.get_frames_per_second(),
			" spike_ms=", snappedf(_fps_max_delta * 1000.0, 0.1),
			" proc_ms=", snappedf(
					Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0, 0.01),
			" phys_ms=", snappedf(
					Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0, 0.01),
			" draws=", Performance.get_monitor(
					Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			" objects=", Performance.get_monitor(
					Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
			" window=", win.size,
			" 2d_scale=", win.content_scale_factor,
			" 3d_scale=", win.scaling_3d_scale,
			" vsync=", DisplayServer.window_get_vsync_mode())
	_fps_max_delta = 0.0

static func get_instance() -> Node:
	return _instance
