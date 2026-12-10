extends Node
class_name CameraController

var camera: Camera3D

# Блокировка WASD после обработки хоткеев Ctrl+клавиша (Ctrl+D и т.п.):
# клавиша D зажата физически, и без блокировки камера «уезжает» вправо.
var _wasd_lock := 0.0
const FOCUS_DURATION := 0.7

# Плавный полёт камеры к цели (клавиша F)
var _focusing := false
var _focus_t := 0.0
var _focus_from_pos := Vector3.ZERO
var _focus_to_pos := Vector3.ZERO
var _focus_from_basis := Basis()
var _focus_to_basis := Basis()

func init(cam: Camera3D):
	camera = cam

func _input(event):
	if camera == null:
		return
	# МЫШЬ НАД UI НЕ ДВИГАЕТ КАМЕРУ.
	#
	# _input получает события РАНЬШЕ любого Control, поэтому колесо над
	# Explorer'ом прокручивало список И ОДНОВРЕМЕННО сдвигало камеру —
	# скроллить дерево было невозможно: сцена уезжала. То же с
	# панорамированием средней кнопкой над панелями.
	#
	# Если указатель над элементом интерфейса (get_hovered_control), все
	# события мыши отдаём ему и камеру не трогаем.
	if _is_over_ui():
		return

	if event is InputEventMouseButton and event.pressed:
		# Колесо мыши: быстрое перемещение вперёд/назад по взгляду камеры
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			camera.position += -camera.global_transform.basis.z * 3.0
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			camera.position += camera.global_transform.basis.z * 3.0

	if event is InputEventMouseMotion:
		# Панорамирование средней кнопкой (как в Blender/редакторах):
		# камера едет параллельно экрану, против движения мыши.
		# Скорость пропорциональна дистанции до центра мира.
		if Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE):
			var right = camera.global_transform.basis.x
			var up = camera.global_transform.basis.y
			var dist = maxf(camera.global_position.length(), 1.0)
			# Вертикаль инвертирована: движение мыши вверх поднимает вид,
			# как в Blender/Roblox Studio, а не опускает его.
			camera.position += (-right * event.relative.x + up * event.relative.y) * dist * 0.002
			return
		# Вращение камеры (орбита) — правая кнопка
		if Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
			camera.rotate_y(-event.relative.x * 0.002)
			camera.rotate_object_local(Vector3.RIGHT, -event.relative.y * 0.002)

# После обработки горячей клавиши с Ctrl блокируем WASD на несколько
# кадров, чтобы зажатая буква не двигала камеру (например, Ctrl+D).
func lock_wasd(seconds: float = 0.35):
	_wasd_lock = maxf(_wasd_lock, seconds)


# Указатель ВНЕ 3D-вьюпорта?
#
# gui_get_hovered_control() возвращает Control под курсором (если у него
# mouse_filter не IGNORE). Это может быть и сам контейнер 3D-вида — над ним
# камера обязательно должна работать. Поэтому проверяем, лежит ли элемент
# ВНУТРИ вьюпорта сцены: если да — мышь над 3D, камеру не блокируем.
var viewport_control: Control = null


func _is_over_ui() -> bool:
	var vp := get_viewport()
	if vp == null:
		return false
	var hovered := vp.gui_get_hovered_control()
	if hovered == null:
		return false
	# Мышь над 3D-видом — это НЕ интерфейс.
	#
	# Проверяем ДВУМЯ способами, потому что ссылка viewport_control могла
	# не установиться (порядок инициализации), и тогда камера перестала
	# работать вовсе:
	#   1) по сохранённой ссылке на контейнер вьюпорта;
	#   2) по КЛАССУ узла — любой SubViewportContainer считается 3D-видом.
	if viewport_control != null and is_instance_valid(viewport_control):
		if hovered == viewport_control or viewport_control.is_ancestor_of(hovered):
			return false
	if hovered is SubViewportContainer:
		return false
	# Контейнер мог быть внутри другого Control — идём вверх по цепочке
	var node: Node = hovered
	while node != null:
		if node is SubViewportContainer:
			return false
		node = node.get_parent()
	return true

# Плавная фокусировка камеры на точке: камера летит вдоль своей текущей
# оси взгляда (направление сохраняется) на нужную дистанцию от цели и
# плавно доворачивается, чтобы смотреть на цель.
func focus_on_target(target: Vector3, distance: float = 6.0):
	if camera == null:
		return
	var dir = -camera.global_transform.basis.z
	if dir.length() < 0.001:
		dir = Vector3.BACK
	dir = dir.normalized()
	_focus_from_pos = camera.global_position
	_focus_to_pos = target - dir * distance
	_focus_from_basis = camera.global_transform.basis
	var delta_vec = target - _focus_to_pos
	if delta_vec.length() < 0.001:
		_focus_to_basis = _focus_from_basis
	else:
		_focus_to_basis = Basis.looking_at(delta_vec)
	_focus_t = 0.0
	_focusing = true

func _process(delta):
	if camera == null:
		return

	# Плавный полёт к цели (клавиша F)
	if _focusing:
		_focus_t += delta / FOCUS_DURATION
		if _focus_t >= 1.0:
			_focusing = false
			camera.global_position = _focus_to_pos
			camera.global_transform.basis = _focus_to_basis
		else:
			var e = smoothstep(0.0, 1.0, _focus_t)
			camera.global_position = _focus_from_pos.lerp(_focus_to_pos, e)
			camera.global_transform.basis = _focus_from_basis.slerp(_focus_to_basis, e)
		return

	# Пауза после хоткея Ctrl+клавиша — WASD не двигает камеру
	if _wasd_lock > 0.0:
		_wasd_lock -= delta
		return

	# ЗАЖАТЫЙ CTRL ПОЛНОСТЬЮ ОТКЛЮЧАЕТ WASD.
	#
	# Блокировка по таймеру (_wasd_lock) помогала не всегда: если
	# пользователь держит Ctrl и жмёт D несколько раз, между нажатиями
	# таймер успевал истечь, и камера ехала вправо. Пока Ctrl физически
	# зажат, WASD — это горячие клавиши редактора, а не движение камеры.
	if Input.is_key_pressed(KEY_CTRL):
		return

	var input_dir = Vector3.ZERO
	if Input.is_key_pressed(KEY_W):
		input_dir -= camera.global_transform.basis.z
	if Input.is_key_pressed(KEY_S):
		input_dir += camera.global_transform.basis.z
	if Input.is_key_pressed(KEY_A):
		input_dir -= camera.global_transform.basis.x
	if Input.is_key_pressed(KEY_D):
		input_dir += camera.global_transform.basis.x
	if Input.is_key_pressed(KEY_Q):
		input_dir += Vector3.DOWN
	if Input.is_key_pressed(KEY_E):
		input_dir += Vector3.UP
	
	# Замедление на Shift (Ctrl-спринт убран: Ctrl резервируется под хоткеи)
	var speed = 5.0
	if Input.is_key_pressed(KEY_SHIFT):
		speed *= 0.3
	if input_dir != Vector3.ZERO:
		camera.position += input_dir * speed * delta
