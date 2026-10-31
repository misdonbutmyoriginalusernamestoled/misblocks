extends Node
class_name EditorCamera

var camera: Camera3D
var viewport: SubViewport

func init(vp: SubViewport):
	viewport = vp
	_create_camera()

func _create_camera():
	camera = Camera3D.new()
	camera.current = true
	camera.position = Vector3(0, 5, 0)
	camera.rotation = Vector3(-0.4, 0, 0)
	if viewport:
		viewport.add_child(camera)

func _process(delta):
	if camera == null: return
	
	var input_dir = Vector3.ZERO
	if Input.is_key_pressed(KEY_W): input_dir -= camera.global_transform.basis.z
	if Input.is_key_pressed(KEY_S): input_dir += camera.global_transform.basis.z
	if Input.is_key_pressed(KEY_A): input_dir -= camera.global_transform.basis.x
	if Input.is_key_pressed(KEY_D): input_dir += camera.global_transform.basis.x
	if Input.is_key_pressed(KEY_Q): input_dir += Vector3.DOWN
	if Input.is_key_pressed(KEY_E): input_dir += Vector3.UP
	
	if input_dir != Vector3.ZERO:
		camera.position += input_dir * 5.0 * delta

func _input(event):
	if camera == null: return
	
	if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		camera.rotate_y(-event.relative.x * 0.002)
		camera.rotate_object_local(Vector3.RIGHT, -event.relative.y * 0.002)
