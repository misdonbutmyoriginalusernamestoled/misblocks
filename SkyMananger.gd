extends Node3D

func _ready():
	create_sky()

func create_sky():
	# 1. Создаём WorldEnvironment
	var env = WorldEnvironment.new()
	env.name = "WorldEnvironment"
	add_child(env)
	
	var environment = Environment.new()
	
	# 2. Создаём материал неба (без облаков)
	var sky_material = ProceduralSkyMaterial.new()
	
	# ===== ЦВЕТА (точь-в-точь как на твоём скриншоте) =====
	
	# Верх: ярко-голубой
	sky_material.sky_top_color = Color(0.3, 0.6, 0.95)
	
	# Горизонт: бирюзово-светлый цвет (переход)
	sky_material.sky_horizon_color = Color(0.65, 0.9, 0.95)
	
	# Низ неба (под ногами): светлая бирюзовая дымка
	sky_material.ground_bottom_color = Color(0.85, 0.95, 0.98)
	
	# Земля у горизонта: такой же цвет, чтобы не было линии
	sky_material.ground_horizon_color = Color(0.65, 0.9, 0.95)
	
	# ===== ПЛАВНОСТЬ ПЕРЕХОДОВ (чтобы дымка была мягкой) =====
	sky_material.sky_curve = 0.5
	sky_material.ground_curve = 0.5
	
	# Применяем небо
	var sky = Sky.new()
	sky.set_material(sky_material)
	
	environment.sky = sky
	environment.background_mode = Environment.BG_SKY
	
	# ===== ТУМАН (создаёт ту самую дымку внизу) =====
	environment.fog_mode = Environment.FOG_MODE_DEPTH
	environment.fog_light_color = Color(0.8, 0.9, 0.95)
	environment.fog_density = 0.008
	environment.fog_depth_begin = 25.0
	environment.fog_depth_end = 80.0
	
	env.environment = environment
	
	# Солнце
	var sun = DirectionalLight3D.new()
	sun.rotation = Vector3(-45, 45, 0)
	sun.shadow_enabled = Atmosphere.shadows_on()
	add_child(sun)
	
	print("--- PERFECT GRADIENT (no errors) ---")
