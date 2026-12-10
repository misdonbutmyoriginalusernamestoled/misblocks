extends Node3D
class_name DecalNode

# ==================== DecalNode.gd ====================
# ДЕКАЛЬ: картинка из библиотеки MisCreate, наклеенная на грань объекта.
#
# Файл задаётся ссылкой "astid:<число>" (см. AssetLoader.gd). Пока картинка
# не скачалась, на грани видна полупрозрачная заглушка — так в редакторе
# понятно, куда именно ляжет декаль.
#
# Свойства сущности:
#   AssetId      — "astid:900002" (главное поле)
#   Face         — Top/Bottom/Front/Back/Left/Right
#   Size         — доля грани (0.05..1.0)
#   Stretch      — растянуть на всю выбранную область без сохранения пропорций
#   Transparency — 0..1
#   Offset       — отступ от поверхности
#   Visible      — показывать ли

const AssetLoaderScript = preload("res://AssetLoader.gd")

const FACES := ["Top", "Bottom", "Front", "Back", "Left", "Right"]

var _mesh: MeshInstance3D = null
var _quad: QuadMesh = null
var _material: StandardMaterial3D = null
var _loader: Node = null
var _parent_half := Vector3(0.5, 0.5, 0.5)
var _block_size := Vector3.ONE

var _asset_ref := ""
var _texture_loaded := false
var _image_size := Vector2.ZERO
var _face := "Front"
var _size_frac := 1.0
var _stretch := true
var _transparency := 0.0
var _offset := 0.005
var _visible := true
var _pending_ref := ""

# --- редактор: клик по декали во вьюпорте --------------------------------
var _editor_mode := false
var _entity_id := ""
var _pick_body: StaticBody3D = null
var _pick_shape: BoxShape3D = null


func _ready() -> void:
	_ensure_mesh()


func _ensure_mesh() -> void:
	if _mesh != null and is_instance_valid(_mesh):
		return
	_quad = QuadMesh.new()
	_quad.size = Vector2.ONE
	_mesh = MeshInstance3D.new()
	_mesh.name = "DecalQuad"
	_mesh.mesh = _quad
	_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_material = StandardMaterial3D.new()
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_material.albedo_color = Color(1, 1, 1, 0.35)
	_mesh.material_override = _material
	add_child(_mesh)


func set_parent_half(half: Vector3) -> void:
	_parent_half = half
	_apply_layout()


func set_block_size(sz: Vector3) -> void:
	_block_size = sz
	_apply_layout()


func apply(entity: Dictionary) -> void:
	_ensure_mesh()
	_entity_id = str(entity.get("Id", ""))
	_face = str(entity.get("Face", "Front"))
	if not FACES.has(_face):
		_face = "Front"
	_size_frac = clampf(float(entity.get("Size", 1.0)), 0.05, 1.0)
	_stretch = bool(entity.get("Stretch", true))
	_transparency = clampf(float(entity.get("Transparency", 0.0)), 0.0, 1.0)
	_offset = float(entity.get("Offset", 0.005))
	_visible = bool(entity.get("Visible", true))

	var new_ref := str(entity.get("AssetId", "")).strip_edges()
	if new_ref != _asset_ref:
		_asset_ref = new_ref
		_texture_loaded = false
		_image_size = Vector2.ZERO
		if _material != null:
			_material.albedo_texture = null
	if _asset_ref != "" and not _texture_loaded and _pending_ref != _asset_ref:
		_start_load(_asset_ref)

	_apply_layout()


func _start_load(ref: String) -> void:
	if AssetLoaderScript.parse_id(ref) <= 0:
		print("⚠️ Decal: invalid AssetID '", ref, "'")
		return
	_pending_ref = ref
	if _loader != null and is_instance_valid(_loader):
		_loader.queue_free()
	_loader = AssetLoaderScript.new()
	_loader.name = "DecalAssetLoader"
	add_child(_loader)
	_loader.resolved.connect(_on_asset_ready)
	_loader.failed.connect(_on_asset_failed)
	_loader.request(ref, "image")


func _on_asset_ready(ref: String, path: String, kind: String) -> void:
	if ref != _asset_ref:
		return
	_pending_ref = ""
	if kind != "image":
		print("⚠️ Decal: ", ref, " is not an image")
		return
	var texture := AssetLoaderScript.load_texture(path)
	if texture == null:
		print("⚠️ Decal: could not load texture for ", ref)
		return
	_image_size = Vector2(texture.get_width(), texture.get_height())
	_texture_loaded = true
	if _material != null:
		_material.albedo_texture = texture
	_apply_layout()


func _on_asset_failed(_ref: String, _message: String) -> void:
	_pending_ref = ""


func _apply_layout() -> void:
	if _mesh == null or _material == null:
		return
	_mesh.visible = _visible
	var face_size := _get_face_size()
	var target := face_size * _size_frac
	var w := target.x
	var h := target.y
	if not _stretch:
		# Старое поведение: вписать картинку в target с сохранением пропорций.
		var aspect := 1.0
		if _image_size.y > 0.0:
			aspect = _image_size.x / _image_size.y
		if aspect >= 1.0:
			h = w / aspect
			if h > target.y:
				h = target.y
				w = h * aspect
		else:
			w = h * aspect
			if w > target.x:
				w = target.x
				h = w / aspect
	_quad.size = Vector2(maxf(0.001, w), maxf(0.001, h))
	_mesh.position = _face_position(_face, _offset)
	_mesh.basis = Basis.from_euler(_face_rotation(_face))
	# Компенсация масштаба родителя (как в TextLabelNode): _block_size уже
	# в МИРОВЫХ единицах, а нода — ребёнок блока и наследует его scale.
	# Без компенсации размер применялся бы дважды: блок 10 м давал бы
	# декаль 100 м («растянута на километр»).
	_mesh.scale = _parent_scale_compensation()
	_material.albedo_color = Color(1, 1, 1, clampf(1.0 - _transparency, 0.0, 1.0))
	_update_editor_pick()


# Обратный масштаб родительского блока по осям quad — глифы/картинка
# сохраняют форму и мировые пропорции. Тот же приём, что у TextLabel.
func _parent_scale_compensation() -> Vector3:
	var p := get_parent()
	if not (p is Node3D) or _mesh == null:
		return Vector3.ONE
	var parent_basis := (p as Node3D).global_transform.basis
	var comp := Vector3.ONE
	var fixed := _mesh.basis.orthonormalized()
	var cols: Array = [fixed.x, fixed.y, fixed.z]
	for i in 3:
		var axis_world: Vector3 = parent_basis * (cols[i] as Vector3)
		var len := axis_world.length()
		comp[i] = 1.0 / len if len > 0.000001 else 1.0
	return comp


func _get_face_size() -> Vector2:
	var sz := _block_size
	match _face:
		"Front", "Back":
			return Vector2(maxf(0.001, sz.x), maxf(0.001, sz.y))
		"Left", "Right":
			return Vector2(maxf(0.001, sz.z), maxf(0.001, sz.y))
		"Top", "Bottom":
			return Vector2(maxf(0.001, sz.x), maxf(0.001, sz.z))
		_:
			return Vector2(maxf(0.001, sz.x), maxf(0.001, sz.y))


func _face_position(face: String, extra: float) -> Vector3:
	var h := _parent_half
	match face:
		"Top":
			return Vector3(0, h.y + extra, 0)
		"Bottom":
			return Vector3(0, -h.y - extra, 0)
		"Front":
			return Vector3(0, 0, h.z + extra)
		"Back":
			return Vector3(0, 0, -h.z - extra)
		"Left":
			return Vector3(-h.x - extra, 0, 0)
		"Right":
			return Vector3(h.x + extra, 0, 0)
	return Vector3(0, 0, h.z + extra)


func _face_rotation(face: String) -> Vector3:
	match face:
		"Bottom":
			return Vector3(PI * 0.5, 0, 0)
		"Front":
			return Vector3.ZERO
		"Back":
			return Vector3(0, PI, 0)
		"Left":
			return Vector3(0, -PI * 0.5, 0)
		"Right":
			return Vector3(0, PI * 0.5, 0)
		_:
			return Vector3(-PI * 0.5, 0, 0)


# ---------------- редактор: выбор декали во вьюпорте ----------------

func set_editor_mode(on: bool) -> void:
	_editor_mode = on
	if on:
		_ensure_editor_pick()
	else:
		_remove_editor_pick()

func _ensure_editor_pick() -> void:
	if _pick_body != null and is_instance_valid(_pick_body):
		return
	_pick_body = StaticBody3D.new()
	_pick_body.name = "DecalPick"
	_pick_body.collision_layer = 16
	_pick_body.collision_mask = 0
	_pick_body.set_meta("is_component_pick", true)
	_pick_shape = BoxShape3D.new()
	_pick_shape.size = Vector3.ONE
	var cs := CollisionShape3D.new()
	cs.name = "PickShape"
	cs.shape = _pick_shape
	_pick_body.add_child(cs)
	add_child(_pick_body)
	_update_editor_pick()

func _remove_editor_pick() -> void:
	if _pick_body != null and is_instance_valid(_pick_body):
		_pick_body.queue_free()
	_pick_body = null
	_pick_shape = null

func _update_editor_pick() -> void:
	if not _editor_mode or _pick_body == null or not is_instance_valid(_pick_body):
		return
	if _mesh == null or _quad == null:
		return
	_pick_body.set_meta("entity_id", _entity_id)
	_pick_shape.size = Vector3(maxf(_quad.size.x, 0.05),
			maxf(_quad.size.y, 0.05), 0.04)
	_pick_body.transform = _mesh.transform

func get_editor_box() -> Dictionary:
	if _mesh == null or _quad == null:
		return {}
	var gt := _mesh.global_transform
	var size := Vector3(
		maxf(_quad.size.x * gt.basis.x.length(), 0.05),
		maxf(_quad.size.y * gt.basis.y.length(), 0.05),
		0.03)
	return {"transform": Transform3D(gt.basis.orthonormalized(), gt.origin), "size": size}
