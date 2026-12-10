extends Object
class_name Atmosphere

const Settings = preload("res://Settings.gd")

# ==================== Atmosphere.gd ====================
# Единый источник настроек ОКРУЖЕНИЯ в духе Roblox ~2018.
#
# Почему отдельный модуль: раньше небо задавалось в СЕМИ местах
# (Game.tscn, Connector.gd, EditorUIBuilder.gd, MainUI.gd,
# FileInteractions.gd x2, SkyMananger.gd) с разными цветами. Что победит,
# зависело от порядка инициализации, поэтому картинка «прыгала».
# Теперь цвета и параметры живут только здесь.
#
# Структура неба:
#   * ProceduralSkyMaterial — градиент неба и «земли» (без облаков);
#   * слой облаков — ПЛОСКАЯ текстура в отдельном ShaderMaterial, положенная
#     на купол. Панорама (PanoramaSkyMaterial) для этого не годится:
#     в эквиректангулярной проекции верх и низ текстуры стягиваются в
#     точку, и облака «закручиваются в конус» у зенита.

# ------------------------------------------------------------------ НЕБО
# КРАСОЧНОСТЬ. Насыщенность S = (max-min)/max, поэтому поднимать её надо
# ОПУСКАЯ минимальный канал, а НЕ поднимая яркость: горизонт и так близок
# к 1.0, и рост яркости выбил бы небо в белый (эту проблему уже проходили).
#
# Значения подобрана с запасом до белого:
#   SKY_TOP       S=0.78  V=0.92
#   SKY_HORIZON   S=0.37  V=0.98   (горизонт с дымкой даёт макс 0.958 — ОК)
#
# R опущен сильнее прочих: так небо уходит в ГОЛУБОЙ, а не в сине-фиолетовый.
const SKY_TOP := Color(0.20, 0.55, 0.92)      # сочный голубой зенит
const SKY_HORIZON := Color(0.62, 0.84, 0.98)  # яркий светлый горизонт
const GROUND_HORIZON := Color(0.50, 0.76, 0.94)
const GROUND_BOTTOM := Color(0.20, 0.55, 0.92)   # снизу — то же, что сверху

# Кривизна градиента: меньше значение — шире светлая полоса у горизонта.
const SKY_CURVE := 0.15
const GROUND_CURVE := 0.15

# ==================== ОТЛАДКА ====================
# Переключатели, чтобы ВЫКЛЮЧАТЬ эффекты по одному и точно находить источник
# артефактов. Порядок поиска проблемы «коробки» вокруг сцены:
#   1) DEBUG_DISABLE_FOG = true    -> если коробка ушла, виноват объёмный туман
#   2) DEBUG_DISABLE_HAZE = true   -> если ушла, виновата дымка в шейдере неба
#   3) DEBUG_DISABLE_CLOUDS = true -> если ушла, виноваты облака
#   4) все три = true              -> остаётся чистое небо: если коробка ЕСТЬ,
#      значит дело не в атмосфере вообще (сцена/камера/другое окружение).
const DEBUG_DISABLE_FOG := true
# Дымка неба (та самая белая полоса по центру) — ОСТАВЛЕНА по просьбе.
const DEBUG_DISABLE_HAZE := false
# Облака ВКЛЮЧЕНЫ обратно: причина пропажи солнца найдена (энергия света),
# она была НЕ в облаках. Если вылет вернётся — отключим снова для проверки.
const DEBUG_DISABLE_CLOUDS := false

# ------------------------------------------------------------------ ДЫМКА
# Полоса дымки ПО ЦЕНТРУ скайбокса (на линии горизонта) — имитация тумана,
# как в тех картах: дальние объекты сливаются с воздухом у горизонта.
const HAZE_ENABLED := true
# Дымка — ЛЕГКАЯ подсветка у горизонта, не заливка.
# Раньше цвет (0.90, 0.96, 1.0) при strength 0.55 в смеси с небом давал
# сплошной белый горизонт. Теперь цвет сдвинут в голубой (а не в белый),
# поэтому дымка не «выцветает» насыщенное небо.
const HAZE_COLOR := Color(0.60, 0.78, 0.93)
# Насколько плотно дымка закрывает горизонт (0..1)
const HAZE_STRENGTH := 0.22
# Полувысота полосы дымки в градусах от горизонта
const HAZE_HEIGHT := 9.0

# ------------------------------------------------------------------ СВЕТ
# Энергия солнца. Яркость подобрана так, чтобы солнце ЗАМЕТНО превосходило
# ambient: иначе свет просто не читается и кажется, что его нет.
const SUN_COLOR := Color(1.0, 0.96, 0.88)
# Яркость снижена: 1.75 + ambient 0.72 заливали сцену светом, и белые
# поверхности уходили в пересвет. 1.45 сохраняет читаемое солнце.
const SUN_ENERGY_DAY := 1.45
const SUN_ENERGY_NIGHT := 0.05
# Ambient ОТ НЕБА: голубоватый, чтобы тени не были чёрными.
#
# Подбор энергии — тонкий момент:
#   0.35 -> сцена слишком тёмная, солнце «теряется» в черноте;
#   0.80 -> ambient ЗАЛИВАЕТ сцену ровным светом, разница с солнцем всего
#           ~1.4x, и directional-свет визуально не читается (казалось, что
#           солнца нет вообще);
#   0.50 -> контраст ~3:1: тени видны, при этом темнота не давит.
# Ровный свет как в классическом Roblox: небо и потолок не должны
# проваливаться в тень, а блики от ламп — пересвечивать стены.
const AMBIENT_COLOR := Color(0.66, 0.72, 0.84)
# 0.50 — задокументированный баланс ~3:1 с солнцем. Прежние 0.72
# заливали сцену ровным светом и делали её «пересвеченной».
const AMBIENT_ENERGY := 0.50
const SHADOW_OPACITY := 0.55

# ------------------------------------------------------------------ ТУМАН
# ОТКЛЮЧЁН ПОЛНОСТЬЮ. Был слишком плотный и давал «коробку» вокруг сцены.
# Оставлен только как возможность: чтобы вернуть, поставь FOG_DENSITY > 0
# и DEBUG_DISABLE_FOG = false в блоке ОТЛАДКА выше.
const FOG_COLOR := Color(0.72, 0.88, 0.99)
const FOG_DENSITY := 0.0
const FOG_BEGIN := 22.0
const FOG_END := 130.0

# ------------------------------------------------------------------ ТОН
# tonemap ВЫКЛЮЧЕН (TONE_MAPPER_LINEAR + экспозиция 1.0 + white 1.0):
# любая ненулевая экспозиция или малый tonemap_white переводит светлые
# участки неба в БЕЛЫЙ. Небо и так нарисовано шейдером в нужных цветах —
# дополнительная тональная коррекция ему только вредит.
const TONEMAP_EXPOSURE := 1.0
const TONEMAP_WHITE := 1.0
const GLOW_ENABLED := false

# --------------------------------------------------------------- ОБЛАКА
const CLOUD_ENABLED := true
# Плотность: ясный день — облака как акцент, а не сплошной слой (0..1)
const CLOUD_AMOUNT := 0.30
# Цвет облака: верх подсвечен солнцем, низ в тени — даёт объём
const CLOUD_TOP_COLOR := Color(1.0, 0.99, 0.97)
const CLOUD_BOTTOM_COLOR := Color(0.76, 0.81, 0.90)
# Ночью облака темнеют вместе с небом, но остаются видимыми
const CLOUD_COLOR_NIGHT := Color(0.22, 0.26, 0.38)
# Дрейф облаков ОТКЛЮЧЁН: при движении они «стекали» вниз у границы обзора.
# 0 = облака неподвижны.
# ПРИЧИНА артефакта при движении: uv.x += TIME * drift сдвигает ВСЮ
# проекцию целиком, включая область у горизонта, где деление на d.y даёт
# максимальное растяжение. Сдвиг «тянет» эту зону, и облака визуально
# стекают по краю. Чтобы вернуть движение без артефакта, сдвигать надо
# только ту часть uv, что относится к плоскости слоя (а не к горизонту).
const CLOUD_DRIFT := 0.0

# ---------------------------------------------------------------- ЗВЁЗДЫ
# Ночью небо темнеет, появляются звёзды; облака остаются, но тоже темнеют.
const STARS_ENABLED := true


# Собирает Environment со всей атмосферой.
# night: true — ночной режим (солнце под горизонтом), иначе дневной.
# Можно передать ПЛАВНУЮ величину: t ночи 0..1 (см. build_environment_blend).
static func build_environment(night: bool = false) -> Environment:
	return build_environment_blend(1.0 if night else 0.0)


# Собирает Environment с ПЛАВНЫМ переходом день<->ночь.
# t: 0 = день, 1 = ночь. Промежуточные значения дают закат/рассвет —
# без резкого скачка, который получался при булевом переключении.
static func build_environment_blend(t: float) -> Environment:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = build_sky_blend(t)
	env.fog_enabled = not DEBUG_DISABLE_FOG
	# FOG_MODE_EXPONENTIAL вместо DEPTH: у DEPTH есть ЖЁСТКАЯ граница на
	# fog_depth_end, за которой туман обрывается — вместе с ней появлялась
	# видимая «коробка» вокруг сцены. Экспоненциальный туман затухает
	# плавно и границы не имеет.
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	# Оставлены для совместимости: в экспоненциальном режиме не используются
	env.fog_depth_begin = FOG_BEGIN
	env.fog_depth_end = FOG_END
	# ВАЖНО: fog_sky_affect = 0.
	#
	# Объёмный туман красит ГЕОМЕТРИЮ. Отдельно в шейдере неба нарисована
	# дымка (haze) вокруг горизонта. Если fog_sky_affect > 0, объёмный туман
	# начинает красить ЕЩЁ И НЕБО — две дымки накладываются, и небо
	# «облезает» на дальние стены/блоки (видно как коробка).
	# При 0 туман работает только по геометрии, небо — целиком на шейдере.
	env.fog_sky_affect = 0.0

	# ACES вместо LINEAR: линейный тонмаппинг обрезал яркость в чистый белый,
	# из-за чего вокруг ламп на потолке появлялись резкие белые круги.
	# ACES мягко сжимает яркие участки — свет ложится плавным пятном,
	# как в Roblox.
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = TONEMAP_EXPOSURE
	env.tonemap_white = TONEMAP_WHITE
	env.glow_enabled = GLOW_ENABLED

	apply_environment_blend(env, t)
	return env


# Обновляет УЖЕ СОЗДАННОЕ окружение под новое время суток.
#
# Зачем: цикл дня раньше каждые 50 мс вызывал build_environment_blend().
# Тот создавал новые Environment, Sky, Shader и ShaderMaterial — то есть
# заново компилировал шейдер неба по 20 раз в секунду. В экспортированной
# сборке это давало постоянные подвисания. Здесь меняются только параметры
# готовых ресурсов, без создания объектов и без перекомпиляции шейдера.
static func apply_environment_blend(env: Environment, t: float) -> void:
	if env == null:
		return
	var k := clampf(t, 0.0, 1.0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = AMBIENT_COLOR.lerp(Color(0.22, 0.28, 0.42), k)
	env.ambient_light_energy = lerpf(AMBIENT_ENERGY, 0.18, k)
	env.fog_light_color = FOG_COLOR.lerp(Color(0.16, 0.20, 0.34), k)
	env.fog_density = FOG_DENSITY * 1.4
	apply_sky_blend(env.sky, k)


# Обновляет материал существующего неба (без пересоздания Sky).
static func apply_sky_blend(sky: Sky, t: float) -> void:
	if sky == null:
		return
	var k := clampf(t, 0.0, 1.0)
	var mat := sky.sky_material
	if mat is ShaderMaterial:
		_apply_sky_shader_blend(mat as ShaderMaterial, k)
	elif mat is ProceduralSkyMaterial:
		_apply_procedural_blend(mat as ProceduralSkyMaterial, k)


# Небо с плавным переходом: k = 0 день, k = 1 ночь.
static func build_sky(night: bool) -> Sky:
	return build_sky_blend(1.0 if night else 0.0)


static func build_sky_blend(k: float) -> Sky:
	var sky := Sky.new()
	sky.set_material(_build_sky_material_blend(clampf(k, 0.0, 1.0)))
	# ВАЖНО ПРО ПРОИЗВОДИТЕЛЬНОСТЬ. Небо — это ShaderMaterial, и при
	# PROCESS_MODE_AUTOMATIC движок выбирает для него REALTIME: каждый кадр
	# шейдер неба рисуется ещё и в кубическую карту освещения (6 граней).
	# На 4K это заметная часть кадра, хотя небо меняется только 20 раз в
	# секунду и в отражениях не используется (ambient берётся из цвета).
	# QUALITY считает карту один раз при старте; видимый фон всё равно
	# рисуется живым материалом и обновляется через apply_sky_blend().
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	return sky


# Материал неба. Если облака/дымка включены — используем ShaderMaterial на
# процедурном градиенте: он даёт ПЛОСКИЕ облака без конуса в зените.
static func _build_sky_material(night: bool) -> Material:
	return _build_sky_material_blend(1.0 if night else 0.0)


# k: 0 = день, 1 = ночь. ВСЕ параметры интерполируются — переход плавный.
static func _build_sky_material_blend(k: float) -> Material:
	if not (CLOUD_ENABLED or HAZE_ENABLED):
		return _build_procedural(k > 0.5)
	# Отладочное отключение обоих эффектов: чистый градиент без шейдера
	if DEBUG_DISABLE_CLOUDS and DEBUG_DISABLE_HAZE:
		return _build_procedural(k > 0.5)

	var sh := Shader.new()
	sh.code = SKY_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = sh
	_apply_sky_shader_blend(mat, k)
	return mat


# Параметры шейдера неба под долю ночи k. Вынесено отдельно: тот же код
# обновляет уже существующий материал, не создавая Shader заново.
static func _apply_sky_shader_blend(mat: ShaderMaterial, k: float) -> void:
	var top := SKY_TOP.lerp(Color(0.05, 0.07, 0.16), k)
	var horizon := SKY_HORIZON.lerp(Color(0.16, 0.20, 0.34), k)
	var g_horizon := GROUND_HORIZON.lerp(Color(0.12, 0.15, 0.26), k)
	var g_bottom := GROUND_BOTTOM.lerp(Color(0.06, 0.08, 0.15), k)

	mat.set_shader_parameter("sky_top", top)
	mat.set_shader_parameter("sky_horizon", horizon)
	mat.set_shader_parameter("ground_horizon", g_horizon)
	mat.set_shader_parameter("ground_bottom", g_bottom)
	mat.set_shader_parameter("sky_curve", SKY_CURVE)
	mat.set_shader_parameter("ground_curve", GROUND_CURVE)

	# Облака ночью НЕ выключаются — они темнеют вместе с небом.
	mat.set_shader_parameter("clouds_on", CLOUD_ENABLED and not DEBUG_DISABLE_CLOUDS)
	mat.set_shader_parameter("cloud_amount", CLOUD_AMOUNT)
	mat.set_shader_parameter("cloud_top", CLOUD_TOP_COLOR.lerp(CLOUD_COLOR_NIGHT, k))
	mat.set_shader_parameter("cloud_bottom",
		CLOUD_BOTTOM_COLOR.lerp(CLOUD_COLOR_NIGHT * 0.72, k))
	mat.set_shader_parameter("cloud_drift", CLOUD_DRIFT)

	mat.set_shader_parameter("haze_on", HAZE_ENABLED and not DEBUG_DISABLE_HAZE)
	# Дымка тоже темнеет: иначе у горизонта оставалась светлая полоса ночью.
	mat.set_shader_parameter("haze_color", HAZE_COLOR.lerp(Color(0.10, 0.13, 0.22), k))
	mat.set_shader_parameter("haze_strength", lerpf(HAZE_STRENGTH, HAZE_STRENGTH * 0.55, k))
	mat.set_shader_parameter("haze_height", HAZE_HEIGHT)
	# Звёзды проявляются постепенно: на закате их ещё нет
	mat.set_shader_parameter("stars_on", STARS_ENABLED)
	mat.set_shader_parameter("stars_amount", smoothstep(0.35, 0.85, k))


# Процедурное небо без облаков (запасной путь).
static func _build_procedural(night: bool) -> ProceduralSkyMaterial:
	var mat := ProceduralSkyMaterial.new()
	_apply_procedural_blend(mat, 1.0 if night else 0.0)
	return mat


static func _apply_procedural_blend(mat: ProceduralSkyMaterial, k: float) -> void:
	mat.sky_top_color = SKY_TOP.lerp(Color(0.05, 0.07, 0.16), k)
	mat.sky_horizon_color = SKY_HORIZON.lerp(Color(0.16, 0.20, 0.34), k)
	mat.ground_horizon_color = GROUND_HORIZON.lerp(Color(0.12, 0.15, 0.26), k)
	mat.ground_bottom_color = GROUND_BOTTOM.lerp(Color(0.06, 0.08, 0.15), k)
	mat.sky_curve = SKY_CURVE
	mat.ground_curve = GROUND_CURVE
	mat.sun_angle_max = 20.0
	mat.sun_curve = 0.08


# Шейдер неба.
#
# Ключевой момент — облака считаются по НАПРАВЛЕНИЮ луча (EYEDIR), а не по
# UV панорамы. Поэтому они ложатся ровным слоем на высоте cloud_altitude и
# НЕ сходятся в конус у зенита (в эквиректангулярной проекции панорамы
# верх текстуры стягивался в точку — отсюда была «воронка»).
#
# Дымка — полоса вокруг горизонта (EYEDIR.y около 0): имитация тумана
# по центру скайбокса, как в картах той эпохи.
const SKY_SHADER := """
shader_type sky;

uniform vec3 sky_top : source_color = vec3(0.20, 0.55, 0.92);
uniform vec3 sky_horizon : source_color = vec3(0.62, 0.84, 0.98);
uniform vec3 ground_horizon : source_color = vec3(0.50, 0.76, 0.94);
uniform vec3 ground_bottom : source_color = vec3(0.20, 0.55, 0.92);
uniform float sky_curve = 0.15;
uniform float ground_curve = 0.15;

uniform bool clouds_on = true;
uniform float cloud_amount : hint_range(0.0, 1.0) = 0.42;
uniform vec3 cloud_top : source_color = vec3(1.0);
uniform vec3 cloud_bottom : source_color = vec3(0.82, 0.86, 0.94);
uniform float cloud_altitude = 14.0;
uniform float cloud_drift = 0.0016;

uniform bool haze_on = true;
uniform vec3 haze_color : source_color = vec3(0.60, 0.78, 0.93);
uniform float haze_strength : hint_range(0.0, 1.0) = 0.22;
uniform float haze_height = 9.0;

uniform bool stars_on = false;
uniform float stars_amount : hint_range(0.0, 1.0) = 1.0;

// Солнце: без этих параметров на небе нет самого ДИСКА (хотя свет и тени
// от DirectionalLight3D работают). Направление задаётся из скрипта.
uniform bool sun_on = true;
uniform vec3 sun_dir = vec3(0.0, 0.7, 0.7);
uniform vec3 sun_color : source_color = vec3(1.0, 0.96, 0.88);
// sun_size — косинус углового РАДИУСА диска (0.9976 ~ 4 градуса),
// sun_edge — чуть меньше: задаёт ширину мягкого края (~1 градус).
uniform float sun_size : hint_range(0.9, 0.9999) = 0.9976;
uniform float sun_edge : hint_range(0.9, 0.9999) = 0.9945;
// Затухание ореола: 220 ~ ореол шириной 5 градусов (узкий, не заливает небо)
uniform float sun_glow_falloff : hint_range(1.0, 400.0) = 220.0;

// Луна. Работает тем же механизмом, что и солнце, но:
//  * направление СВОЁ (обычно противоположно солнцу — так луна «встаёт»
//    ночью, когда солнце уходит за горизонт);
//  * диск ХОЛОДНЫЙ и не пересвеченный — луна не должна слепить;
//  * по диску идёт лёгкая пятнистость (кратеры), чтобы он не был плоским
//    кружком;
//  * ореол шире и мягче солнечного — вокруг луны в ясную ночь есть гало.
uniform bool moon_on = false;
uniform vec3 moon_dir = vec3(0.0, -0.7, -0.7);
uniform vec3 moon_color : source_color = vec3(0.92, 0.94, 1.0);
uniform float moon_size : hint_range(0.9, 0.9999) = 0.9988;
uniform float moon_edge : hint_range(0.9, 0.9999) = 0.9970;
uniform float moon_glow_falloff : hint_range(1.0, 400.0) = 120.0;
uniform float moon_phase : hint_range(0.0, 1.0) = 0.0;

// ------------------------------------------------------------------ шум
// Хеш без sin(): fract(sin(x)*N) на больших координатах теряет точность и
// даёт КОРРЕЛЯЦИИ — регулярные полосы и сетку («кружево» на облаках).
// Здесь целочисленное перемешивание: стабильно при любых координатах.
float hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// 3D-хеш: нужен для звёзд — раскладываем их по НАПРАВЛЕНИЮ луча.
// Это единственный вариант, равномерный по сфере и без выделенных
// направлений (ни колец вокруг зенита, ни граней декартовой сетки).
float hash3(vec3 p) {
	vec3 p3 = fract(p * 0.1031);
	p3 += dot(p3, p3.zyx + 31.32);
	return fract((p3.x + p3.y) * p3.z);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	// Квинтическая интерполяция: глаже кубической, меньше «грани» на стыках
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float a = hash(i);
	float b = hash(i + vec2(1.0, 0.0));
	float c = hash(i + vec2(0.0, 1.0));
	float d = hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 5; i++) {
		v += amp * value_noise(p);
		// Матрица поворота+масштаб и СДВИГ между октавами.
		// Без сдвига все октавы ложатся в одну сетку с общим началом
		// координат, и узоры складываются в регулярный орнамент.
		p = mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80)) * p * 2.03;
		p += vec2(17.31, 9.77);
		amp *= 0.5;
	}
	return v;
}

void sky() {
	vec3 d = normalize(EYEDIR);

	// ================= ЕДИНЫЙ ГРАДИЕНТ НЕБА =================
	//
	// Раньше здесь было ВЕТВЛЕНИЕ по полусферам:
	//     if (d.y < 0.0) { ...грунт... } else { ...небо... }
	// На линии горизонта верхний и нижний расчёт давали РАЗНЫЕ цвета
	// (sky_horizon 0.70/0.86/0.96 против ground_horizon 0.58/0.78/0.92),
	// поэтому на горизонте была видна СТУПЕНЬКА — резкий переход.
	//
	// Теперь градиент ОДИН и непрерывный: параметр t идёт от 0 (зенит)
	// через 0.5 (горизонт) к 1 (надир), без разрыва на границе.
	// Верх и низ совпадают по цвету (sky_top == ground_bottom), поэтому
	// картинка сверху и снизу симметрична, а переход — плавный.
	//
	// Направление берём по модулю: |d.y| одинаково для симметричных
	// направлений, что и даёт зеркальность.
	float h = abs(d.y);                       // 1 в зените/надире, 0 у горизонта

	// Кривизна: pow() с показателем < 1 растягивает светлую полосу
	// у горизонта. Показатель общий для верха и низа — иначе симметрия
	// нарушится и на горизонте снова появится ступенька.
	float curve = mix(sky_curve, ground_curve, step(d.y, 0.0));
	float t = pow(1.0 - h, max(0.05, 1.0 - curve));

	// Верхний цвет — у зенита И у надира (симметрия), светлый — у горизонта
	vec3 top_c = mix(sky_top, ground_bottom, step(d.y, 0.0));
	vec3 col = mix(top_c, sky_horizon, t);
	// Максимально светлая точка — ровно на горизонте: там t = 1
	col = mix(col, mix(sky_horizon, ground_horizon, 0.5), smoothstep(0.85, 1.0, t) * 0.5);

	// --- дымка полосой по центру (у горизонта) ---
	if (haze_on) {
		float band = 1.0 - smoothstep(0.0, haze_height, abs(d.y) * 57.29578);
		col = mix(col, haze_color, band * haze_strength);
	}

	// ================= ДИСК СОЛНЦА =================
	// sun_dir — направление НА солнце (см. Atmosphere.sun_direction_of:
	// берётся +basis.z, потому что basis.z смотрит ОТ источника света).
	//
	// Проверки высоты здесь НЕТ намеренно: диск просто уходит за горизонт
	// естественным образом, а `low` гасит его у самой кромки.
	if (sun_on) {
		float cos_a = dot(d, sun_dir);
		// ЯДРО ДИСКА.
		//
		// ВАЖНО: smoothstep(edge0, edge1, x) ОПРЕДЕЛЁН только при edge0 < edge1.
		// Раньше стояло smoothstep(sun_size, sun_edge, cos_a) с sun_size=0.9976
		// и sun_edge=0.9945 — то есть edge0 > edge1. Это неопределённое
		// поведение: драйвер возвращал мусор, и на небе появлялся круг
		// ЦВЕТА НЕБА вместо яркого диска.
		// Теперь края в правильном порядке: внутри диска (cos_a >= sun_size)
		// значение 1, снаружи (cos_a <= sun_edge) — 0.
		float core = smoothstep(sun_edge, sun_size, cos_a);
		// Ореол: узкий (220 -> ~5 градусов), чтобы не заливать небо
		float glow = pow(max(cos_a, 0.0), sun_glow_falloff);
		// У горизонта солнце слабеет
		float low = smoothstep(-0.12, 0.20, sun_dir.y);
		col += vec3(1.0, 0.98, 0.92) * core * 1.4 * low;
		col += sun_color * glow * 0.18 * low;
	}

	// ================= ЛУНА =================
	// Тот же принцип, что у солнца (порядок краёв smoothstep — edge0 < edge1),
	// но диск холодный и НЕ пересвеченный: луна светит, а не слепит.
	if (moon_on) {
		float mc = dot(d, moon_dir);
		float mcore = smoothstep(moon_edge, moon_size, mc);
		float mglow = pow(max(mc, 0.0), moon_glow_falloff);

		// -------- РЕЛЬЕФ ЛУНЫ --------
		//
		// Раньше здесь был hash3(floor(d * N)) — это РЕШЁТКА кубиков, каждый
		// давал одну резкую точку. Получалась «сыпь» из пиксельных пятен.
		//
		// Теперь строим рельеф как у настоящей луны:
		//  1) КРУПНЫЕ тёмные «моря» — большие мягкие пятна, их немного;
		//  2) мелкие КРАТЕРЫ — точки с кольцевой каймой (светлый вал,
		//     тёмная середина), разбросанные по диску.
		//
		// Всё считается в 2D-координатах ВНУТРИ диска: так пятна получаются
		// КРУГЛЫМИ и не зависят от того, куда смотрит камера.
		float relief = 0.0;
		// Координаты точки на диске (-1..1). Нужны и для рельефа, и для
		// фазы, поэтому объявлены ДО блока расчёта рельефа.
		vec2 disk_uv = vec2(0.0);
		if (mcore > 0.001) {
			// Базис на плоскости диска: right и up, перпендикулярные к
			// направлению на луну. Нужны, чтобы считать КРУГЛЫЕ пятна в
			// координатах самого диска, а не в мировых осях.
			vec3 mup = vec3(0.0, 1.0, 0.0);
			if (abs(moon_dir.y) > 0.95) {
				mup = vec3(1.0, 0.0, 0.0);
			}
			vec3 mright = normalize(cross(mup, moon_dir));
			vec3 mup2 = cross(moon_dir, mright);

			// Радиус диска в единицах dot(d, right): это СИНУС углового
			// радиуса. Из косинуса moon_size получаем синус.
			float cos_r = moon_size;
			float sin_r = sqrt(max(1.0 - cos_r * cos_r, 0.0001));
			// Координаты точки внутри диска, -1..1
			vec2 disk_uv_tmp = vec2(dot(d, mright) / sin_r, dot(d, mup2) / sin_r);
			disk_uv = disk_uv_tmp;

			// --- 1) крупные тёмные моря (мягкие большие пятна) ---
			float seas = fbm(disk_uv * 1.7 + 31.4);
			seas = smoothstep(0.42, 0.62, seas);
			relief -= seas * 0.16;

			// --- 2) мелкие кратеры с кольцевой каймой ---
			// Сетка ячеек по диску; в части ячеек ставим кратер.
			float scale = 9.0;
			vec2 cell = floor(disk_uv * scale);
			vec2 f = fract(disk_uv * scale);
			float h = hash(cell);
			if (h > 0.62) {
				// Центр кратера внутри ячейки
				vec2 center = vec2(hash(cell + 3.1), hash(cell + 7.7));
				float r = length(f - center);
				float size = mix(0.14, 0.30, hash(cell + 11.3));
				// Тёмная середина
				float bowl = 1.0 - smoothstep(size * 0.55, size, r);
				// Светлый вал по краю
				float rim = smoothstep(size * 0.80, size, r)
					* (1.0 - smoothstep(size, size * 1.25, r));
				relief -= bowl * 0.20;
				relief += rim * 0.14;
			}
		}
		// Рельеф применяем ТОЛЬКО по диску (mcore гасит его на краях).
		// Делаем его нейтрально-серым, а не цветным: кратеры меняют
		// ЯРКОСТЬ, а не оттенок.
		vec3 craters = vec3(relief * mcore);

		// Фаза луны: 0 = полная, 0.5 = половина, 1 = новолуние.
		// Терминатор — граница света и тени — идёт по диску. Считаем его в
		// ТЕХ ЖЕ координатах диска (disk_uv.x), иначе граница не совпадёт
		// с диском. Раньше здесь был отдельный базис и множитель 62.0 —
		// терминатор получался в произвольном месте.
		float lit = 1.0;
		if (moon_phase > 0.001) {
			// phase 0 -> граница у левого края (диск полный),
			// phase 0.5 -> по центру (половина), 1 -> у правого (новолуние)
			float terminator = mix(-1.15, 1.15, moon_phase);
			lit = smoothstep(terminator - 0.06, terminator + 0.06, disk_uv.x);
		}

		float moon_low = smoothstep(-0.12, 0.20, moon_dir.y);
		vec3 moon_disc = moon_color + craters;
		col += moon_disc * mcore * lit * 0.85 * moon_low;
		// Мягкое гало вокруг луны
		col += moon_color * mglow * 0.10 * moon_low;
	}

	// --- звёзды (ночь) ---
	// Используем 3D-хеш по НАПРАВЛЕНИЮ луча.
	//
	// Отвергнутые варианты: floor(d * N) по декартовым осям давал плоские
	// грани (видны как кольца); asin/atan давали кольца вокруг зенита.
	// 3D-хеш от направления равномерен по сфере и не имеет выделенных
	// направлений вообще.
	if (stars_on && stars_amount > 0.01 && d.y > 0.0) {
		// Мелкая сетка по направлению: чем больше множитель, тем мельче звёзды
		vec3 sd = d * 190.0;
		vec3 cell = floor(sd);
		float h = hash3(cell);
		// Порог отсекает большинство клеток — звёзд немного
		float star = step(0.9970, h);
		if (star > 0.0) {
			// Смещение звезды внутри клетки, чтобы не было видно решётки
			vec3 jitter = vec3(hash3(cell + 1.7), hash3(cell + 5.3), hash3(cell + 9.1));
			vec3 center = cell + jitter;
			float dist = length(sd - center);
			float mag = hash3(cell + 13.7);
			float glow = 1.0 - smoothstep(0.0, 0.55, dist);
			// Гасим у горизонта, чтобы звёзды не «сыпались» в дымку
			float fade = smoothstep(0.0, 0.18, d.y);
			col += vec3(1.0, 1.0, 0.97) * glow * mix(0.35, 1.0, mag) * fade * stars_amount;
		}
	}

	// --- облака: плоский слой над горизонтом ---
	//
	// Математика: луч (EYEDIR) пересекает горизонтальную плоскость на высоте
	// cloud_h. Точка пересечения: p = d * (cloud_h / d.y), её горизонтальная
	// часть = d.xz * (cloud_h / d.y). Множитель cloud_h — КОНСТАНТА, поэтому
	// на форму uv он не влияет, и делить на него не нужно. Итог: uv = d.xz/d.y.
	//
	// Отвергнутые варианты и почему:
	//   * asin(d.y)/atan(d.x,d.z) — линии постоянной высоты это КОЛЬЦА вокруг
	//     зенита: облака сходились в КОНУС/воронку;
	//   * max(d.y, eps) — жёсткий излом на пороге, видны ЩЕЛИ/разрывы.
	//
	// Решение: делим на d.y, но у самого горизонта (d.y -> 0) растяжение
	// гасим, ПЛАВНО подмешивая ограниченный знаменатель. Тогда:
	//   * облака лежат плоским слоем (нет конуса);
	//   * нет излома (нет разрывов);
	//   * uv не уходит в бесконечность.
	if (clouds_on && d.y > 0.002) {
		// Ограниченный знаменатель: используется только у горизонта
		float soft_min = 0.16;
		float safe_y = max(d.y, soft_min);
		// near = 1 у горизонта, 0 начиная с d.y = 0.30
		float near = 1.0 - smoothstep(soft_min, 0.30, d.y);
		// Плавно переходим от честного d.y к ограниченному
		float denom = mix(d.y, safe_y, near);

		vec2 uv = d.xz / denom;
		// Дрейф: облака уезжают в одну сторону, немного и по «глубине»
		uv.x += TIME * cloud_drift;
		uv.y += TIME * cloud_drift * 0.35;

		// Две октавы разного масштаба дают кучевой вид: крупные массы +
		// мелкая детализация по краям
		float n = fbm(uv * 0.85) * 0.75 + fbm(uv * 2.6) * 0.25;

		// Порог: чем выше cloud_amount, тем больше неба закрыто
		float threshold = mix(0.72, 0.34, cloud_amount);
		float mask = smoothstep(threshold, threshold + 0.26, n);

		// Плавное появление у горизонта и затухание к зениту.
		//
		// horizon_fade теперь ЖЁСТЧЕ и начинается ВЫШЕ: облака не должны
		// доходить до линии горизонта, иначе они «опираются» на край мира
		// (платформу) и выглядят стекающими по её границе.
		// Было smoothstep(0.0, 0.16) — облака начинались прямо от горизонта.
		float horizon_fade = smoothstep(0.14, 0.34, d.y);
		float zenith_fade = 1.0 - smoothstep(0.82, 1.0, d.y) * 0.30;
		mask *= horizon_fade * zenith_fade;

		// Объём: чем плотнее (дальше от порога), тем светлее верх
		float shade = clamp((n - threshold) * 2.4, 0.0, 1.0);
		vec3 cloud_col = mix(cloud_bottom, cloud_top, shade);
		col = mix(col, cloud_col, mask);
	}

	COLOR = col;
}
"""


# Включены ли тени по настройке игрока.
static func shadows_on() -> bool:
	return Settings.get_shadows()


# Настраивает directional-свет (солнце).
static func configure_sun(sun: DirectionalLight3D) -> void:
	sun.light_color = SUN_COLOR
	sun.light_energy = SUN_ENERGY_DAY
	sun.light_indirect_energy = 1.0
	# Мягкие тени как в классическом Roblox: они дают объём, но не делают
	# потолок чёрным — ambient остаётся достаточно ярким. Игрок может
	# выключить их чекбоксом Shadows в Settings.
	sun.shadow_enabled = Settings.get_shadows()
	sun.shadow_opacity = SHADOW_OPACITY
	sun.shadow_bias = 0.1
	sun.shadow_normal_bias = 0.05
	sun.shadow_blur = 0.6
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 90.0


# Направление НА солнце в мировых осях — то, что нужно шейдеру неба, чтобы
# нарисовать диск ровно там, где источник света.
#
# ВНИМАНИЕ: у DirectionalLight3D свет идёт вдоль -Z его базиса, то есть
# basis.z смотрит ОТ солнца. Простой -basis.z даёт направление ЛУЧА (вниз),
# а не направление НА солнце. Для шейдера нужен вектор НА солнце, поэтому
# берём +basis.z (или инвертируем результат).
static func sun_direction_of(sun: DirectionalLight3D) -> Vector3:
	return sun.global_transform.basis.z.normalized()


# Прописывает в материал неба направление солнца, его цвет и признак ночи.
static func apply_sun_to_sky(sky_mat: Material, sun: DirectionalLight3D, night_t: float) -> void:
	if not (sky_mat is ShaderMaterial) or sun == null:
		return
	var sm := sky_mat as ShaderMaterial
	var dir := sun_direction_of(sun)
	sm.set_shader_parameter("sun_dir", dir)
	sm.set_shader_parameter("sun_color", sun.light_color)
	# Диск рисуем, пока солнце над горизонтом и не глубокая ночь.
	# dir — направление НА солнце, поэтому над горизонтом это dir.y > 0.
	sm.set_shader_parameter("sun_on", dir.y > -0.02 and night_t < 0.9)

	# --- ЛУНА ---
	# Ставим её ПРОТИВОПОЛОЖНО солнцу: когда солнце уходит под горизонт,
	# луна как раз поднимается. Это и есть естественное поведение ночного
	# светила и не требует отдельного расчёта эфемерид.
	var moon_dir := -dir
	sm.set_shader_parameter("moon_dir", moon_dir)
	# Луна видна, когда она над горизонтом и уже достаточно темно
	sm.set_shader_parameter("moon_on", moon_dir.y > 0.0 and night_t > 0.35)


static func sun_energy_for_hour(hour: float) -> float:
	var day_factor := clampf(sin(PI * (hour - 6.0) / 12.0), 0.0, 1.0)
	return SUN_ENERGY_NIGHT + day_factor * (SUN_ENERGY_DAY - SUN_ENERGY_NIGHT)


static func is_night(hour: float) -> bool:
	return sin(PI * (hour - 6.0) / 12.0) < 0.0


# Доля ночи 0..1 по времени суток — для ПЛАВНОГО перехода.
# 0 = полный день (солнце высоко), 1 = глубокая ночь.
# Переходы размазаны: сумерки начинаются, когда солнце ниже ~12 градусов.
static func night_blend(hour: float) -> float:
	# Высота солнца: -1 (полночь) .. 1 (полдень)
	var elev := sin(PI * (hour - 6.0) / 12.0)
	# 0 -> день, 1 -> ночь, с широкой полосой сумерек
	return clampf(inverse_lerp(0.20, -0.18, elev), 0.0, 1.0)
