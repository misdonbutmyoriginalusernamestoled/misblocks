extends Control

const Atmosphere = preload("res://Atmosphere.gd")

# Главный контейнер всего UI
var layout: Layout
var actions: Actions
var _is_initialized = false

func _ready():
	# Создаем UI только один раз
	if _is_initialized:
		return
	_is_initialized = true
	
	print("=== MainUI initializing ===")
	
	# Создаем лейаут
	layout = Layout.new()
	layout.anchor_right = 1.0
	layout.anchor_bottom = 1.0
	add_child(layout)
	
	# Ждем кадр чтобы лейаут отрисовался
	await get_tree().process_frame
	
	# Создаем все элементы UI
	_setup_ui()

func _setup_ui():
	_create_menus()
	_create_actions()
	_create_3d_viewport()

func _create_menus():
	# Очищаем топ-бар
	for child in layout.top_bar_container.get_children():
		child.queue_free()
	
	# Создаем меню
	var file_btn = MenuButton.new()
	file_btn.text = "File"
	var popup = file_btn.get_popup()
	popup.add_item("New Project")
	popup.add_item("Open Project")
	popup.add_separator()
	popup.add_item("Exit")
	
	var edit_btn = MenuButton.new()
	edit_btn.text = "Edit"
	popup = edit_btn.get_popup()
	popup.add_item("Undo")
	popup.add_item("Redo")
	popup.add_separator()
	popup.add_item("Edit Place")
	
	var test_btn = MenuButton.new()
	test_btn.text = "Test/Debug"
	popup = test_btn.get_popup()
	popup.add_item("Play Game")
	popup.add_item("Output")
	
	var move_btn = Button.new()
	move_btn.text = "Move"
	
	# Добавляем в топ-бар
	layout.top_bar_container.add_child(file_btn)
	layout.top_bar_container.add_child(edit_btn)
	layout.top_bar_container.add_child(test_btn)
	layout.top_bar_container.add_child(move_btn)
	
	# Сохраняем для подключения сигналов
	set_meta("file_btn", file_btn)
	set_meta("edit_btn", edit_btn)
	set_meta("test_btn", test_btn)
	set_meta("move_btn", move_btn)

func _create_actions():
	actions = Actions.new()
	actions.init(self, null)
	
	var file_btn = get_meta("file_btn")
	var edit_btn = get_meta("edit_btn")
	var test_btn = get_meta("test_btn")
	var move_btn = get_meta("move_btn")
	
	if file_btn:
		file_btn.get_popup().id_pressed.connect(actions.on_file_menu_pressed)
	if edit_btn:
		edit_btn.get_popup().id_pressed.connect(actions.on_edit_menu_pressed)
	if test_btn:
		test_btn.get_popup().id_pressed.connect(actions.on_test_menu_pressed)
	if move_btn:
		move_btn.pressed.connect(actions.on_move_pressed)

func _create_3d_viewport():
	var panel = layout.viewport_panel_ref
	if panel == null:
		print("ERROR: viewport_panel is null!")
		return
	
	# Проверяем, не создан ли уже вьюпорт
	for child in panel.get_children():
		if child is SubViewportContainer:
			print("Viewport already exists, skipping")
			return
	
	# Контейнер для вьюпорта
	var container = SubViewportContainer.new()
	container.anchor_left = 0.0
	container.anchor_top = 0.0
	container.anchor_right = 1.0
	container.anchor_bottom = 1.0
	container.stretch = true
	
	# Вьюпорт
	var viewport = SubViewport.new()
	viewport.transparent_bg = true
	# 3D-звук в SubViewport по умолчанию ВЫКЛЮЧЕН. Без этого флага
	# AudioStreamPlayer3D «играет» (playing = true), но в микшер ничего не
	# попадает: слушателем считается только корневой вьюпорт, а весь мир
	# живёт здесь. Именно поэтому звуки в игре молчали.
	viewport.audio_listener_enable_3d = true
	viewport.size = panel.size
	viewport.size_2d_override = panel.size
	
	# 3D мир
	var world_3d = World3D.new()
	viewport.world_3d = world_3d
	
	# Камера
	var camera = Camera3D.new()
	camera.current = true
	camera.position = Vector3(0, 5, 8)
	camera.rotation = Vector3(-0.3, 0, 0)
	viewport.add_child(camera)
	
	container.add_child(viewport)
	panel.add_child(container)
	
	print("=== 3D Viewport created ===")
	
	# Загружаем мир
	_load_world(viewport, camera)

func _load_world(viewport: SubViewport, camera: Camera3D):
	# Проверяем, не загружен ли уже мир
	for child in viewport.get_children():
		if child is Node3D and child.has_method("setup_camera"):
			print("World already loaded, skipping")
			return
	
	var world_path = "res://World.tscn"
	
	if not ResourceLoader.exists(world_path):
		print("World.tscn not found - creating default")
		_create_default_world(viewport, camera)
		return
	
	var world_scene = load(world_path)
	if world_scene == null:
		print("Failed to load World.tscn - creating default")
		_create_default_world(viewport, camera)
		return
	
	var world_instance = world_scene.instantiate()
	viewport.add_child(world_instance)
	
	if world_instance.has_method("setup_camera"):
		world_instance.setup_camera(camera)
	
	print("=== World loaded successfully ===")

func _create_default_world(viewport: SubViewport, camera: Camera3D):
	var world = Node3D.new()
	viewport.add_child(world)
	
	# Небо и свет — единая атмосфера 2018 (Atmosphere.gd), с облаками
	var env := Atmosphere.build_environment(Atmosphere.is_night(12.0))
	var world_env = WorldEnvironment.new()
	world_env.environment = env
	world.add_child(world_env)
	
	# Свет
	var sun = DirectionalLight3D.new()
	sun.rotation = Vector3(-45, 45, 0)
	Atmosphere.configure_sun(sun)
	world.add_child(sun)
	
	# Пол
	var ground = MeshInstance3D.new()
	ground.mesh = BoxMesh.new()
	ground.mesh.size = Vector3(20, 0.5, 20)
	ground.position = Vector3(0, -0.25, 0)
	world.add_child(ground)
	
	print("=== Default world created ===")
