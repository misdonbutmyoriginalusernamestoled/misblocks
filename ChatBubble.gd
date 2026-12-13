extends Node3D
class_name ChatBubble

# Floating chat message above a player. Built from a rounded background sprite
# and a billboard Label3D so it stays readable from any camera angle.

const HOLD_SEC := 6.5
const FADE_SEC := 0.55
const PIXEL_SIZE := 0.006

var label: Label3D
var background: Sprite3D

var _time_left := 0.0
var _fading := false

func setup(top_height: float) -> void:
	position = Vector3(0, top_height, 0)
	visible = false

	background = Sprite3D.new()
	background.texture = _bubble_texture()
	background.pixel_size = PIXEL_SIZE
	background.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	background.no_depth_test = true
	background.modulate = Color(0.04, 0.05, 0.07, 0.9)
	background.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	background.render_priority = 0
	add_child(background)

	label = Label3D.new()
	label.font = load("res://fonts/Montserrat-SemiBold.ttf")
	label.font_size = 44
	label.pixel_size = PIXEL_SIZE
	label.width = 420
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.outline_size = 9
	label.outline_modulate = Color(0, 0, 0, 0.85)
	label.modulate = Color(1, 1, 1, 1)
	label.position = Vector3(0, 0, 0.05)
	label.render_priority = 2
	add_child(label)

func say(text: String) -> void:
	var clean := String(text).strip_edges()
	if clean.is_empty():
		return
	if label == null or background == null:
		setup(2.4)
	label.text = clean

	# Roughly size the bubble to the text: short lines stay compact, long chat
	# messages wrap and grow upwards while keeping the same anchor point.
	var length := float(clean.length())
	var width_world := clampf(0.9 + length * 0.045, 1.4, 2.9)
	var chars_per_line := maxf(6.0, width_world / 0.075)
	var lines := clampf(ceil(length / chars_per_line), 1.0, 5.0)
	var height_world := 0.30 + lines * 0.26

	label.width = int(round(width_world / PIXEL_SIZE))
	label.text = clean
	var texture_world := 256.0 * PIXEL_SIZE
	background.scale = Vector3(width_world / texture_world, height_world / texture_world, 1.0)
	# Anchor the bubble by its bottom edge so it grows upward from the head.
	background.position = Vector3(0, height_world * 0.5, 0)
	label.position = Vector3(0, height_world * 0.5, 0.05)

	_time_left = HOLD_SEC
	_fading = false
	visible = true
	label.modulate = Color(1, 1, 1, 1)
	background.modulate = Color(0.04, 0.05, 0.07, 0.9)

func _process(delta: float) -> void:
	if not visible:
		return
	if _fading:
		var alpha := maxf(0.0, (_time_left / FADE_SEC))
		label.modulate = Color(1, 1, 1, alpha)
		background.modulate = Color(0.04, 0.05, 0.07, 0.9 * alpha)
		_time_left -= delta
		if _time_left <= 0.0:
			visible = false
		return
	_time_left -= delta
	if _time_left <= 0.0:
		_time_left = FADE_SEC
		_fading = true

func _bubble_texture() -> ImageTexture:
	const SIZE := 256
	const RADIUS := 58.0
	var image := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var half := float(SIZE) * 0.5
	var inner := half - RADIUS
	for y in range(SIZE):
		for x in range(SIZE):
			var qx := absf(float(x) + 0.5 - half) - inner
			var qy := absf(float(y) + 0.5 - half) - inner
			var outside := Vector2(maxf(qx, 0.0), maxf(qy, 0.0)).length()
			var inside := minf(maxf(qx, qy), 0.0)
			var distance := outside + inside - RADIUS
			var alpha := clampf(0.5 - distance, 0.0, 1.0)
			if alpha > 0.0:
				image.set_pixel(x, y, Color(1, 1, 1, alpha))
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)
