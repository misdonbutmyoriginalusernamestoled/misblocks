extends Object
class_name PopupFade

# ==================== PopupFade.gd ====================
# Плавное появление попапов.
#
# ДВА РАЗНЫХ МЕХАНИЗМА, потому что у окон разная природа:
#
#   1) fade_contents(panel) — для PopupPanel (палитра цвета).
#      PopupPanel наследуется от Window, но его СОДЕРЖИМОЕ (ColorPicker)
#      — обычные Control, и их modulate действует. Плавно проявляем детей.
#
#   2) popup_menu_fade(menu) — для PopupMenu (контекстные меню).
#      Пункты меню рисует сам движок, Control-детей у него нет, поэтому
#      прозрачность недоступна. Анимируем РАЗМЕР окна: меню раскрывается
#      из 88% высоты в полную. Читается как мягкий выезд.
#
# Если однажды понадобится полноценная прозрачность меню — его придётся
# заменить на PanelContainer с VBoxContainer внутри; тогда fade_contents
# заработает и для него.

const DURATION := 0.12

# Длительность для КОНТЕКСТНОГО МЕНЮ. Заметно медленнее палитры (0.12),
# потому что меню открывается по правому клику очень часто — резкая
# вспышка утомляет, а слишком долгая анимация мешает работе.
const MENU_DURATION := 0.20


# Плавно проявляет СОДЕРЖИМОЕ панели: все дети-контролы от alpha 0 к 1.
#
# Вызывать сразу после popup(): до показа движок применяет тему и может
# перезаписать выставленную прозрачность.
static func fade_contents(panel: Node) -> void:
	if panel == null or not is_instance_valid(panel):
		return
	var items: Array = []
	for child in panel.get_children():
		if child is CanvasItem:
			items.append(child)
	if items.is_empty():
		return
	var tree := (items[0] as CanvasItem).get_tree()
	if tree == null:
		return
	for it in items:
		(it as CanvasItem).modulate = Color(1, 1, 1, 0)
	var tw := tree.create_tween()
	# Кадр на то, чтобы окно успело показаться
	tw.tween_interval(0.016)
	for it in items:
		tw.parallel().tween_property(it, "modulate:a", 1.0, DURATION) \
			.set_trans(Tween.TRANS_SINE) \
			.set_ease(Tween.EASE_OUT)


# ПЛАВНОЕ ПОЯВЛЕНИЕ КОНТЕКСТНОГО МЕНЮ (PopupMenu).
#
# ВАЖНО, ЧТО РАБОТАЕТ, А ЧТО НЕТ.
# PopupMenu наследуется от Window, а Window — от Node, а НЕ от CanvasItem.
# Поэтому ни modulate, ни self_modulate у него нет: прозрачность содержимого
# меню не анимируется напрямую (меню рисует сам движок своими стилями).
#
# Работающий приём: меню «выезжает» из чуть смещённой точки. Размер
# окна трогать нельзя — движок пересчитывает его сам, а позицию не трогает.
#
# Если у PopupMenu нет детей-контролов (обычный случай), fade_contents
# ничего не сделает — здесь это ожидаемо и не является ошибкой.
static func popup_menu_fade(menu: Window) -> void:
	if menu == null or not is_instance_valid(menu):
		return
	# TWEEN БЕРЁМ У СЦЕНЫ, А НЕ У МЕНЮ.
	#
	# PopupMenu — это Window и НЕ дочерний узел дерева сцены: get_tree()
	# у него есть, но create_tween() создаёт твин, привязанный к самому
	# окну, и тот не тикает. Поэтому анимация молча не выполнялась.
	var tree := menu.get_tree()
	if tree == null:
		if Engine.get_main_loop() is SceneTree:
			tree = Engine.get_main_loop()
	if tree == null:
		return
	# Точку отсчёта запоминаем ДО анимации: popup() уже выставил размер
	# и позицию.
	var full_pos: Vector2i = menu.position
	# СДВИГ, А НЕ РАЗМЕР.
	#
	# Размер PopupMenu пересчитывается движком при каждом обновлении —
	# наша анимация размера мгновенно перебивалась, и визуально ничего
	# не происходило. ПОЗИЦИЮ движок не трогает, поэтому «выезд» от
	# смещённой точки читается надёжно.
	#
	# Меню появляется на 14 px ВЫШЕ и съезжает на место — мягкий «спуск»
	# сверху, как и у палитры цвета.
	var start_pos := Vector2i(full_pos.x, full_pos.y - 14)
	menu.position = start_pos
	# Дети-контролы (если есть) проявляем от нуля.
	var items: Array = []
	for child in menu.get_children():
		if child is CanvasItem:
			items.append(child)
			(child as CanvasItem).modulate = Color(1, 1, 1, 0)
	# Твин создаём ОТ КОРНЯ СЦЕНЫ — у окна собственный не тикает.
	var tw := tree.create_tween()
	tw.set_parallel(true)
	# tween_method, А НЕ tween_property: Window.position — это Vector2i
	# (целые), и tween_property по нему работает ненадёжно. Промежуточные
	# значения считаем и округляем сами.
	tw.tween_method(
		func(v: float) -> void:
			if menu == null or not is_instance_valid(menu):
				return
			menu.position = Vector2i(
				full_pos.x,
				int(round(lerpf(float(start_pos.y), float(full_pos.y), v)))),
		0.0, 1.0, MENU_DURATION) \
		.set_trans(Tween.TRANS_CUBIC) \
		.set_ease(Tween.EASE_OUT)
	for it in items:
		tw.tween_property(it, "modulate:a", 1.0, MENU_DURATION) \
			.set_trans(Tween.TRANS_SINE) \
			.set_ease(Tween.EASE_OUT)


# ==================== ПОДСКАЗКИ (tooltips) ====================

# Длительность появления подсказки. Чуть медленнее кнопок: подсказку
# читают, а не «ловят» — резкое появление отвлекает.
const TOOLTIP_DURATION := 0.16

# Плавное проявление подсказки (прозрачность).
#
# ВАЖНО: подсказка Godot — это PopupPanel (Window) с меткой TooltipLabel
# внутри. У самого окна modulate не действует (см. комментарий в шапке),
# но у МЕТКИ действует, поэтому анимируем именно её.
#
# Вызывать при показе: в Theme этого не сделать — там нет анимаций.
static func fade_tooltip(panel: Window) -> void:
	if panel == null or not is_instance_valid(panel):
		return
	var tree := panel.get_tree()
	if tree == null:
		return
	# Собираем Control-детей (обычно одна метка TooltipLabel)
	var items: Array = []
	for child in panel.get_children():
		if child is CanvasItem:
			items.append(child)
	if items.is_empty():
		return
	for it in items:
		(it as CanvasItem).modulate = Color(1, 1, 1, 0)
	var tw := tree.create_tween()
	# Кадр на то, чтобы окно успело показаться и применить тему
	tw.tween_interval(0.016)
	tw.set_parallel(true)
	for it in items:
		tw.tween_property(it, "modulate:a", 1.0, TOOLTIP_DURATION) \
			.set_trans(Tween.TRANS_SINE) \
			.set_ease(Tween.EASE_OUT)


# ==================== АНИМАЦИЯ КНОПОК ПРИ НАВЕДЕНИИ ====================

# Длительность осветления/затемнения кнопки. Короткая: реакция должна
# ощущаться мгновенной, но не «щёлкнуть» резко.
const HOVER_DURATION := 0.12

# Насколько ярче кнопка при наведении (умножение цвета).
#
# 1.15 было едва заметно на тёмном фоне панели (0.12): разница в 2-3 уровня
# яркости глаз не ловит. 1.35 даёт заметное «оживление» под курсором,
# оставаясь в пределах, где текст не выцветает.
const HOVER_BRIGHTEN := 1.35

# Плавно осветляет кнопку при наведении и возвращает к норме при уходе.
#
# Навешивается ОДИН раз на каждую кнопку (см. install_button_hover_anim),
# дальше reaction на mouse_entered/mouse_exited делает всё сама.
#
# ЧТО ИМЕННО МЕНЯЕТСЯ: modulate (умножение цвета всей кнопки). Стили
# (normal/hover) не трогаем — иначе пришлось бы пересобирать StyleBoxFlat
# на каждое движение мыши, а это дорого.
#
# button — Control, к которому применяется эффект.
# focused — true при наведении.
static func animate_button_hover(button: Control, focused: bool) -> void:
	if button == null or not is_instance_valid(button):
		return
	var tree := button.get_tree()
	if tree == null:
		return
	# target-цвет: заметно светлее при наведении, обычный при уходе
	var target := Color(HOVER_BRIGHTEN, HOVER_BRIGHTEN, HOVER_BRIGHTEN) \
		if focused else Color(1, 1, 1)
	var tw := tree.create_tween()
	tw.tween_property(button, "modulate", target, HOVER_DURATION) \
		.set_trans(Tween.TRANS_SINE) \
		.set_ease(Tween.EASE_OUT)


# Подписывает кнопку на анимацию осветления.
#
# Вызывать один раз после создания кнопки. Повторная подписка
# игнорируется (метка в мете), чтобы не наплодить обработчиков.
static func install_button_hover_anim(button: Control) -> void:
	if button == null or not is_instance_valid(button):
		return
	if button.get_meta("hover_anim_installed", false):
		return
	button.set_meta("hover_anim_installed", true)
	button.mouse_entered.connect(
		func() -> void: animate_button_hover(button, true))
	button.mouse_exited.connect(
		func() -> void: animate_button_hover(button, false))
