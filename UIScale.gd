extends Object
class_name UIScale

const SettingsScript = preload("res://Settings.gd")

# ==================== UIScale.gd ====================
# Основной интерфейс масштабирует САМ ДВИЖОК через content_scale_factor
# (см. Settings.apply_window_scale). Поэтому обходить все Control и вручную
# менять им шрифты/отступы больше не нужно: это давало двойной масштаб и
# рассинхрон (меню мелкое, Explorer крупный, размытые шрифты).
#
# Здесь остаются только случаи, где движок не помогает:
#   1. PopupMenu / PopupPanel — отдельные нативные окна, они не наследуют
#      масштаб главного окна;
#   2. дочерние Window (Settings, Output, диалоги) — им ставится свой
#      content_scale_factor и размер окна, чтобы содержимое оставалось
#      в дизайнерских координатах и перерисовывалось чётко.

const BASE_FONT_SIZE := 16.0


static func apply(root: Node, scale: float) -> void:
	if root == null or _embedded_subwindows():
		return
	scale = clampf(scale, 0.5, 2.5)
	var main := _main_window()
	if root is Window and root != main \
			and not root is PopupMenu and not root is PopupPanel:
		_scale_window(root as Window, scale)
	_walk_windows(root, scale, main)


static func apply_windows(root: Node, scale: float) -> void:
	if root == null or _embedded_subwindows():
		return
	_walk_windows(root, clampf(scale, 0.5, 2.5), _main_window())


static func apply_single_window(win: Window, scale: float) -> void:
	if win == null or not is_instance_valid(win) or _embedded_subwindows():
		return
	scale = clampf(scale, 0.5, 2.5)
	if win is PopupMenu:
		_apply_popup(win as PopupMenu, scale)
	elif win is PopupPanel:
		_walk_controls(win, scale)
	elif win != _main_window():
		_scale_window(win, scale)


# При встроенных подокнах (project setting embed_subwindows) масштаб им
# назначать нельзя: они уже рисуются внутри главного окна и наследуют его
# content_scale_factor. Ручной обход давал 4x вместо 2x.
static func _embedded_subwindows() -> bool:
	return SettingsScript.uses_embedded_subwindows()


static func _main_window() -> Window:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		return tree.root
	return null


static func _walk_windows(node: Node, scale: float, main_root: Node) -> void:
	if node is PopupMenu:
		_apply_popup(node as PopupMenu, scale)
		for child in node.get_children(true):
			_walk_windows(child, scale, main_root)
		return
	if node is PopupPanel:
		# Палитра цвета и подсказки: размер задаёт вызывающий код,
		# здесь масштабируем только содержимое.
		_walk_controls(node, scale)
		return
	if node is Window and node != main_root:
		_scale_window(node as Window, scale)
	for child in node.get_children(true):
		_walk_windows(child, scale, main_root)


# Дочернее окно: собственный множитель контента + размер окна.
# Контент остаётся в дизайнерских координатах (460x420 у Settings и т.п.),
# поэтому шрифты внутри окна рисуются движком в физическом разрешении.
static func _scale_window(win: Window, scale: float) -> void:
	if not win.has_meta("_ui_base_size"):
		win.set_meta("_ui_base_size", win.size)
		win.set_meta("_ui_base_min", win.min_size)
	var base: Vector2i = win.get_meta("_ui_base_size")
	var base_min: Vector2i = win.get_meta("_ui_base_min")
	win.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	win.content_scale_size = Vector2i.ZERO
	win.content_scale_factor = clampf(
			scale / SettingsScript.get_display_scale(), 0.5, 3.0)
	win.size = SettingsScript.window_size_for(base, scale)
	win.min_size = SettingsScript.window_size_for(base_min, scale)
	win.set_meta("_ui_scale", scale)


# Масштабирование содержимого попапов вручную: у нативных PopupPanel
# content_scale_factor не пересчитывает автораскладку окна.
static func _walk_controls(node: Node, scale: float) -> void:
	if node is Control:
		_apply_control(node as Control, scale)
	for child in node.get_children(true):
		_walk_controls(child, scale)


static func _apply_control(c: Control, scale: float) -> void:
	var old := float(c.get_meta("_ui_scale", 1.0))
	var factor := scale / maxf(old, 0.001)
	if is_equal_approx(factor, 1.0):
		return

	var ms := c.custom_minimum_size
	if ms != Vector2.ZERO:
		c.custom_minimum_size = ms * factor

	var default_size := maxi(1, int(round(BASE_FONT_SIZE * scale)))
	for key in ["font_size", "normal_font_size", "bold_font_size",
			"italics_font_size", "mono_font_size"]:
		if c.has_theme_font_size_override(key):
			var cur := c.get_theme_font_size(key)
			if cur > 0:
				c.add_theme_font_size_override(key, maxi(1, int(round(cur * factor))))
		else:
			c.add_theme_font_size_override(key, default_size)

	for key in ["separation", "h_separation", "v_separation",
			"margin_left", "margin_right", "margin_top", "margin_bottom",
			"outline_size"]:
		if c.has_theme_constant_override(key):
			var cur := c.get_theme_constant(key)
			if cur != 0:
				c.add_theme_constant_override(key, int(round(cur * factor)))

	if c is SplitContainer:
		c.split_offset = int(round(c.split_offset * factor))

	c.set_meta("_ui_scale", scale)


# PopupMenu: пункты рисует движок, автораскладка окна не учитывает
# content_scale_factor — поэтому размеры задаются темами явно.
static func _apply_popup(pm: PopupMenu, scale: float) -> void:
	scale = clampf(scale, 0.5, 2.5)
	pm.add_theme_font_size_override("font_size",
			maxi(1, int(round(BASE_FONT_SIZE * scale))))
	var consts := {
		"v_separation": 4,
		"h_separation": 4,
		"item_start_padding": 2,
		"item_end_padding": 2,
		"indent": 10,
		# Иконки в PopupMenu по умолчанию не масштабируются и держат
		# высоту пункта 26 px даже при мелком шрифте.
		"icon_max_width": 26,
	}
	for key in consts:
		pm.add_theme_constant_override(key, maxi(0, int(round(float(consts[key]) * scale))))
	pm.set_meta("_ui_scale", scale)
