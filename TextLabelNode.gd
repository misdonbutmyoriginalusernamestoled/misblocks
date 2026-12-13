extends Node3D
class_name TextLabelNode

# ==================== TextLabelNode.gd ====================
# ОБЪЁМНАЯ ПОДПИСЬ на грани объекта (TextLabel в Roblox).
#
# Реализована через Label3D: рисуется в 3D-мире, текст ПРИКЛЕЕН к грани
# блока и ориентируется вместе с ним (как SurfaceGui), без billboard —
# иначе подпись «плавала» и не лежала на поверхности.

const MisLuaAPI = preload("res://mislua/MisLuaAPI.gd")

var _label: Label3D = null
var _parent_half := Vector3(0.5, 0.5, 0.5)
var _font_cache_key := ""

var _block_size := Vector3.ONE
var _stretch := false
var _autoscale := false
var _border_color := Color(0, 0, 0, 0.85)
var _border_enabled := true

var _face := "Top"
var _text_raw := ""
var _base_font_size := 48

# --- редактор: клик по подписи во вьюпорте -------------------------------
# В игре эти поля не используются. В редакторе создаётся невидимое тело
# на отдельном слое, чтобы луч мыши попадал в подпись раньше блока.
var _editor_mode := false
var _entity_id := ""
var _pick_body: StaticBody3D = null
var _pick_shape: BoxShape3D = null

func _ready() -> void:
	if _label == null:
		_label = Label3D.new()
		_label.name = "Label"
		_label.billboard = BaseMaterial3D.BILLBOARD_DISABLED
		_label.pixel_size = 0.001
		_label.shaded = false
		_label.no_depth_test = false
		_label.render_priority = 10
		_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		add_child(_label)


func set_parent_half(half: Vector3) -> void:
	_parent_half = half


func set_block_size(sz: Vector3) -> void:
	_block_size = sz
	if _label != null:
		_update_fit()


func apply(entity: Dictionary) -> void:
	if _label == null:
		_ready()

	_text_raw = str(entity.get("Text", "Text"))
	_label.text = _text_raw
	_entity_id = str(entity.get("Id", ""))

	var col := MisLuaAPI.parse_color(str(entity.get("Color", "#FFFFFF")))
	_label.modulate = col

	_base_font_size = maxi(8, int(entity.get("FontSize", 48)))
	_label.font_size = _base_font_size
	_label.visible = bool(entity.get("Visible", true))

	var fam := str(entity.get("Font", "default")).to_lower()
	var bold := bool(entity.get("Bold", false))
	_build_font(fam, bold)

	var align := str(entity.get("Align", "Center")).to_lower()
	match align:
		"left":
			_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		"right":
			_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_:
			_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	_stretch = bool(entity.get("Stretch", false))
	_autoscale = bool(entity.get("AutoScale", false))
	_border_enabled = bool(entity.get("BorderEnabled", true))

	var bc_str := str(entity.get("BorderColor", "#000000"))
	_border_color = MisLuaAPI.parse_color(bc_str)
	if not _border_enabled:
		_border_color.a = 0.0
	else:
		if _border_color.a <= 0.0:
			_border_color.a = 0.85

	_face = str(entity.get("Face", "Top"))
	_label.position = _face_position(_face, float(entity.get("Offset", 0.02)))
	# Rotation — поворот подписи ВОКРУГ НОРМАЛИ ГРАНИ (как Rotation у
	# TextLabel в Roblox). Сначала ставим подпись на грань, затем крутим
	# её вокруг собственной оси +Z: нормаль Label3D — это его локальная Z,
	# поэтому поворот добавляется СПРАВА (post-multiply), не сбивая Face.
	var spin := deg_to_rad(float(entity.get("Rotation", 0.0)))
	_label.basis = _face_basis(_face) * Basis(Vector3(0, 0, 1), spin)
	_label.scale = Vector3.ONE

	_apply_border()
	_update_fit()


func _apply_border() -> void:
	if _label == null:
		return
	if _border_enabled and _border_color.a > 0.0:
		_label.outline_size = 12 if _label.font_size >= 40 else 8
		_label.outline_modulate = _border_color
	else:
		_label.outline_size = 0
		_label.outline_modulate = Color(0, 0, 0, 0.0)


func _update_fit() -> void:
	if _label == null or _label.text.is_empty():
		return
	# Компонент — ребёнок блока, а блок масштабируется неодинаково по осям.
	# Без компенсации подпись наследует этот масштаб: на вытянутом парте
	# буквы растягиваются вместе с ним (x:y = 4:2 и т. п.). Считаем
	# обратный масштаб по осям самой подписи, чтобы глифы сохраняли форму.
	var comp := _parent_scale_compensation()
	_label.scale = comp
	if _autoscale:
		_do_autoscale(comp)
	if _stretch:
		_do_stretch(comp)
	_apply_border()
	_update_editor_pick()


# Компенсация неравномерного масштаба родительского блока. Для каждой
# локальной оси подписи берём длину её мирового направления и делим на неё:
# глифы перестают растягиваться вдоль осей блока.
func _parent_scale_compensation() -> Vector3:
	var p := get_parent()
	if not (p is Node3D) or _label == null:
		return Vector3.ONE
	var parent_basis := (p as Node3D).global_transform.basis
	var comp := Vector3.ONE
	# ВАЖНО: ортонормированный базис, без текущего scale подписи.
	# `_label.basis` включает scale, а сама компенсация этот scale и задаёт.
	# Если брать масштабированные оси, получается обратная связь:
	# comp -> 1/comp -> comp, и подпись «дышит» при каждом обновлении.
	var fixed := _label.basis.orthonormalized()
	var cols: Array = [fixed.x, fixed.y, fixed.z]
	for i in 3:
		var axis_world: Vector3 = parent_basis * (cols[i] as Vector3)
		var len := axis_world.length()
		comp[i] = 1.0 / len if len > 0.000001 else 1.0
	return comp


func _do_autoscale(comp: Vector3) -> void:
	if _label.font == null:
		return
	var face_size := _get_face_size()
	if face_size.x <= 0.001 or face_size.y <= 0.001:
		return

	var base_world := _text_px_size(_base_font_size) * _label.pixel_size
	if base_world.x <= 0.000001 or base_world.y <= 0.000001:
		return
	var fit := minf(face_size.x * 0.98 / base_world.x,
			face_size.y * 0.95 / base_world.y)
	var desired := clampf(float(_base_font_size) * fit, 4.0, 512.0)
	_label.font_size = int(roundf(desired))

	var actual := _text_px_size(_label.font_size) * _label.pixel_size
	var uniform := 1.0
	if actual.x > 0.000001 and actual.y > 0.000001:
		uniform = minf(face_size.x * 0.98 / actual.x,
				face_size.y * 0.95 / actual.y)
	uniform = clampf(uniform, 0.01, 100.0)
	_label.scale = comp * uniform


func _do_stretch(comp: Vector3) -> void:
	if _label.font == null:
		return
	var face_size := _get_face_size()
	if face_size.x <= 0.001:
		return

	var sz := _text_px_size(_label.font_size)
	var text_w := sz.x * _label.pixel_size
	if text_w <= 0.000001:
		return

	var scale_x := (face_size.x * 0.99) / text_w
	scale_x = clampf(scale_x, 0.001, 20.0)
	_label.scale = Vector3(comp.x * scale_x, _label.scale.y, _label.scale.z)


func _text_px_size(font_size: int) -> Vector2:
	return _label.font.get_string_size(_label.text,
			_label.horizontal_alignment, -1, font_size)


func _get_face_size() -> Vector2:
	var sz := _block_size
	match _face:
		"Front", "Back":
			return Vector2(max(0.001, sz.x), max(0.001, sz.y))
		"Left", "Right":
			return Vector2(max(0.001, sz.z), max(0.001, sz.y))
		"Top", "Bottom":
			return Vector2(max(0.001, sz.x), max(0.001, sz.z))
		_:
			return Vector2(max(0.001, sz.x), max(0.001, sz.y))


func _build_font(fam: String, bold: bool) -> void:
	var key := fam + "|" + str(bold)
	if key == _font_cache_key and _label.font != null:
		return
	_font_cache_key = key

	var base: Font = SystemFont.new()
	match fam:
		"mono":
			(base as SystemFont).font_names = PackedStringArray(["JetBrains Mono", "Consolas", "Courier New", "monospace"])
		"serif":
			(base as SystemFont).font_names = PackedStringArray(["Georgia", "Times New Roman", "serif"])
		"hand":
			(base as SystemFont).font_names = PackedStringArray(["Comic Sans MS", "Segoe Script", "cursive"])
		"arial", "ariel":
			(base as SystemFont).font_names = PackedStringArray(["Arial", "Helvetica", "Liberation Sans", "sans-serif"])
		_:
			var mont := load("res://fonts/Montserrat-SemiBold.ttf")
			if mont != null:
				base = mont
			else:
				(base as SystemFont).font_names = PackedStringArray(["Segoe UI", "Arial", "Helvetica", "sans-serif"])

	if bold:
		var fv := FontVariation.new()
		fv.base_font = base
		fv.variation_embolden = 0.9
		_label.font = fv
	else:
		_label.font = base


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
	return Vector3(0, h.y + extra, 0)


func _face_rotation(face: String) -> Vector3:
	match face:
		"Bottom":
			return Vector3(PI * 0.5, 0, 0)
		"Front":
			return Vector3.ZERO
		"Back":
			return Vector3(0, PI, 0)
		# Нормаль Label3D — локальная +Z. Для левой грани она должна
		# смотреть наружу (-X), для правой — наружу (+X). Раньше знаки были
		# перепутаны: грань показывала обратную сторону подписи, и текст
		# выглядел зеркальным/перевёрнутым, а Rotation вокруг нормали не мог
		# это исправить.
		"Left":
			return Vector3(0, -PI * 0.5, 0)
		"Right":
			return Vector3(0, PI * 0.5, 0)
		_:
			return Vector3(-PI * 0.5, 0, 0)


func _face_basis(face: String) -> Basis:
	return Basis.from_euler(_face_rotation(face))


func set_text(t: String) -> void:
	if _label != null:
		_text_raw = t
		_label.text = t
		_update_fit()


# ---------------- редактор: выбор подписи во вьюпорте ----------------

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
	_pick_body.name = "TextLabelPick"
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
	if _label == null or _label.font == null:
		return
	_pick_body.set_meta("entity_id", _entity_id)
	# Размер — натуральный размер глифов; масштаб подписи (autoscale/stretch
	# и компенсация блока) переносится через transform тела.
	var sz := _text_px_size(_label.font_size) * _label.pixel_size
	_pick_shape.size = Vector3(maxf(sz.x, 0.05), maxf(sz.y, 0.05), 0.04)
	_pick_body.transform = _label.transform

# Мировой габарит подписи для рамки выделения.
func get_editor_box() -> Dictionary:
	if _label == null:
		return {}
	if _label.font == null:
		return {}
	var base := _text_px_size(_label.font_size) * _label.pixel_size
	var gt := _label.global_transform
	var size := Vector3(
		maxf(base.x * gt.basis.x.length(), 0.05),
		maxf(base.y * gt.basis.y.length(), 0.05),
		0.03)
	return {"transform": Transform3D(gt.basis.orthonormalized(), gt.origin), "size": size}
