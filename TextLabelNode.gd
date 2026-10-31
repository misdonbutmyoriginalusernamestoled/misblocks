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

	var col := MisLuaAPI.parse_color(str(entity.get("Color", "#FFFFFF")))
	_label.modulate = col

	_base_font_size = clampi(int(entity.get("FontSize", 48)), 8, 512)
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
	_label.basis = _face_basis(_face)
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
	_label.scale = Vector3.ONE
	if _autoscale:
		_do_autoscale()
	if _stretch:
		_do_stretch()
	_apply_border()


func _do_autoscale() -> void:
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
	_label.scale = Vector3.ONE * uniform


func _do_stretch() -> void:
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
	_label.scale = Vector3(scale_x, _label.scale.y, _label.scale.z)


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

	var base := SystemFont.new()
	match fam:
		"mono":
			base.font_names = PackedStringArray(["JetBrains Mono", "Consolas", "Courier New", "monospace"])
		"serif":
			base.font_names = PackedStringArray(["Georgia", "Times New Roman", "serif"])
		"hand":
			base.font_names = PackedStringArray(["Comic Sans MS", "Segoe Script", "cursive"])
		"arial", "ariel":
			base.font_names = PackedStringArray(["Arial", "Helvetica", "Liberation Sans", "sans-serif"])
		_:
			base.font_names = PackedStringArray(["Segoe UI", "Arial", "Helvetica", "sans-serif"])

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
		"Left":
			return Vector3(0, PI * 0.5, 0)
		"Right":
			return Vector3(0, -PI * 0.5, 0)
		_:
			return Vector3(-PI * 0.5, 0, 0)


func _face_basis(face: String) -> Basis:
	return Basis.from_euler(_face_rotation(face))


func set_text(t: String) -> void:
	if _label != null:
		_text_raw = t
		_label.text = t
		_update_fit()
