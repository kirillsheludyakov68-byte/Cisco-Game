extends CanvasLayer
class_name TaskPanel

# Панель задания и отдельная подсказка-лампочка.
# Состояния шагов вычисляет level.gd; панель только отображает их.

@onready var task_card: PanelContainer = $TaskCard
@onready var header: HBoxContainer = $TaskCard/Margin/VBox/Header
@onready var title_label: Label = $TaskCard/Margin/VBox/Header/TitleLabel
@onready var score_label: Label = $TaskCard/Margin/VBox/Header/ScoreLabel
@onready var completion_badge: Label = $TaskCard/Margin/VBox/Header/CompletionBadge
@onready var guide_button: Button = $TaskCard/Margin/VBox/Header/GuideButton
@onready var help_button: Button = $TaskCard/Margin/VBox/Header/HelpButton
@onready var menu_button: Button = $TaskCard/Margin/VBox/Header/MenuButton
@onready var collapse_button: Button = $TaskCard/Margin/VBox/Header/CollapseButton
@onready var content: VBoxContainer = $TaskCard/Margin/VBox/Content
@onready var description_label: Label = $TaskCard/Margin/VBox/Content/DescriptionLabel
@onready var steps_title: Label = $TaskCard/Margin/VBox/Content/StepsTitle
@onready var steps_scroll: ScrollContainer = $TaskCard/Margin/VBox/Content/StepsScroll
@onready var steps_vbox: VBoxContainer = $TaskCard/Margin/VBox/Content/StepsScroll/StepsVBox
@onready var reveal_step_button: Button = $TaskCard/Margin/VBox/Content/RevealStepButton
@onready var completion_label: Label = $TaskCard/Margin/VBox/Content/CompletionLabel

@onready var arrow: HintArrow = $HintArrow
@onready var lamp_button: Button = $HintWidget/VBox/Header/LampButton
@onready var hint_count_label: Label = $HintWidget/VBox/Header/CountLabel
@onready var hint_panel: PanelContainer = $HintWidget/VBox/HintPanel
@onready var hint_label: RichTextLabel = $HintWidget/VBox/HintPanel/Margin/HintLabel

@onready var guide_overlay: Control = $GuideOverlay
@onready var guide_title: Label = $GuideOverlay/GuideCard/Margin/VBox/Header/GuideTitle
@onready var guide_close_button: Button = $GuideOverlay/GuideCard/Margin/VBox/Header/GuideCloseButton
@onready var guide_scroll: ScrollContainer = $GuideOverlay/GuideCard/Margin/VBox/GuideScroll
@onready var guide_text: RichTextLabel = $GuideOverlay/GuideCard/Margin/VBox/GuideScroll/GuideText

var level: Node = null
var objectives: Array = []
var guide: Dictionary = {}
var hints_available: int = -1
var hints_used: int = 0

var _rows: Array[RichTextLabel] = []
var _last_states: Array[bool] = []
var _revealed_steps := 0
var _completed := false
var _completion_message_visible := false
var _collapsed := false
var _dragging := false
var _drag_offset := Vector2.ZERO
var _user_moved := false


func _ready() -> void:
	header.gui_input.connect(_on_header_gui_input)
	collapse_button.pressed.connect(_toggle_collapsed)
	guide_button.pressed.connect(open_guide)
	guide_button.tooltip_text = "Краткое руководство по этому уровню"
	guide_button.visible = false
	MenuStyles.apply_button(guide_button, "secondary", 13, 8, 10)
	help_button.pressed.connect(_on_help_pressed)
	help_button.tooltip_text = "Пособие"
	MenuStyles.apply_button(help_button, "secondary", 14, 6, 8)
	menu_button.pressed.connect(_on_menu_pressed)
	MenuStyles.apply_button(menu_button, "secondary", 13, 10, 10)
	reveal_step_button.pressed.connect(_reveal_next_step)
	lamp_button.pressed.connect(_on_hint_pressed)
	var hint_header := $HintWidget/VBox/Header as HBoxContainer
	ContextHelp.attach_to_row(
		hint_header,
		"level.hint",
		"",
		"Справка по подсказкам и лампочке"
	)

	guide_close_button.pressed.connect(close_guide)
	MenuStyles.apply_button(guide_close_button, "primary", 14, 10, 14)
	guide_overlay.visible = false
	hint_panel.visible = false
	completion_label.visible = false
	completion_badge.visible = false
	arrow.hide_hint()
	_update_hint_button()
	if not ProgressManager.total_score_changed.is_connected(_on_total_score_changed):
		ProgressManager.total_score_changed.connect(_on_total_score_changed)
	_update_score_label()

	get_viewport().size_changed.connect(_on_viewport_resized)
	call_deferred("_center_task_card")


func setup(
	level_value: Node,
	title: String,
	description: String,
	objectives_value: Array,
	hints_value: int,
	guide_value: Dictionary = {}
) -> void:
	level = level_value
	title_label.text = title
	description_label.text = description
	objectives = objectives_value.duplicate(true)
	guide = guide_value.duplicate(true)
	hints_available = hints_value
	hints_used = 0
	_build_rows()
	_last_states.clear()
	_completed = false
	completion_badge.visible = false
	completion_label.visible = false
	hint_panel.visible = false
	_apply_guide()
	_update_hint_button()
	call_deferred("_center_task_card")


func set_states(states: Array) -> void:
	var changed := not _states_equal(states)
	_last_states.clear()
	for state in states:
		_last_states.append(bool(state))

	for index in _rows.size():
		var done := index < _last_states.size() and _last_states[index]
		_rows[index].text = _format_step(_get_step_text(index), done)

	_completed = not _last_states.is_empty()
	for state in _last_states:
		if not state:
			_completed = false
			break

	completion_badge.visible = _completed
	completion_label.visible = _completed
	if _completed:
		_show_hint_text("Все шаги выполнены. Задание завершено!")
		_completion_message_visible = true
	elif _completion_message_visible:
		# Задание откатилось (например, выключили коммутатор) —
		# убираем устаревшее сообщение о завершении.
		_completion_message_visible = false
		hint_label.text = ""
		hint_panel.visible = false
	_update_hint_button()

	# Если игрок что-то сделал, старая стрелка уже не актуальна.
	if changed:
		hide_hint_arrow()
		if level != null and level.has_method("hide_device_window_hint"):
			level.hide_device_window_hint()

	call_deferred("_clamp_task_card")


func _states_equal(states: Array) -> bool:
	if states.size() != _last_states.size():
		return false
	for index in states.size():
		if bool(states[index]) != _last_states[index]:
			return false
	return true


func _build_rows() -> void:
	for child in steps_vbox.get_children():
		child.queue_free()
	_rows.clear()
	_revealed_steps = 0

	for objective in objectives:
		var row := RichTextLabel.new()
		row.bbcode_enabled = true
		row.fit_content = true
		row.scroll_active = false
		row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_theme_font_size_override("normal_font_size", 13)
		row.visible = false
		steps_vbox.add_child(row)
		_rows.append(row)

	steps_title.visible = not objectives.is_empty()
	if steps_scroll != null:
		steps_scroll.scroll_vertical = 0
	_update_reveal_button()


func _format_step(text: String, done: bool) -> String:
	if done:
		return "[color=#2e7d32]✓[/color] [s][color=#5c5c5c]%s[/color][/s]" % text
	return "[color=#333333]○[/color] [color=#111111]%s[/color]" % text


func _get_step_text(index: int) -> String:
	if index < 0 or index >= objectives.size() or not objectives[index] is Dictionary:
		return ""
	var objective: Dictionary = objectives[index]
	if level != null and level.has_method("get_step_text"):
		return str(level.get_step_text(objective))
	return str(objective.get("text", ""))


func _apply_guide() -> void:
	guide_button.visible = not guide.is_empty()
	if guide.is_empty():
		close_guide()
		return
	guide_title.text = str(guide.get("title", "Руководство по уровню"))
	guide_text.text = _build_guide_text(guide)
	if bool(guide.get("auto_open", false)):
		call_deferred("open_guide")


func _build_guide_text(data: Dictionary) -> String:
	var lines: Array[String] = []
	var intro := str(data.get("intro", ""))
	if not intro.is_empty():
		lines.append("[b]Что это за уровень[/b]\n%s" % intro)
	var start := str(data.get("start", ""))
	if not start.is_empty():
		lines.append("[b]С чего начать[/b]\n%s" % start)

	var networks = data.get("networks", [])
	if networks is Array and not (networks as Array).is_empty():
		var network_lines: Array[String] = []
		for entry in networks:
			if not entry is Dictionary:
				continue
			var parts: Array[String] = []
			var router := str(entry.get("router", ""))
			var subnet := str(entry.get("subnet", ""))
			var gateway := str(entry.get("gateway", ""))
			var server := str(entry.get("server", ""))
			var dhcp := str(entry.get("dhcp", ""))
			var wifi := str(entry.get("wifi", ""))
			if not router.is_empty():
				parts.append("маршрутизатор %s" % router)
			if not subnet.is_empty():
				parts.append("подсеть %s" % subnet)
			if not gateway.is_empty():
				parts.append("шлюз %s" % gateway)
			if not server.is_empty():
				parts.append(server)
			if not dhcp.is_empty():
				parts.append("DHCP с %s" % dhcp)
			if not wifi.is_empty():
				parts.append("Wi-Fi: %s" % wifi)
			network_lines.append("• [b]%s[/b]: %s" % [
				str(entry.get("name", "")), ", ".join(parts)
			])
		lines.append("[b]Адресный план[/b]\n%s" % "\n".join(network_lines))

	var freedom := str(data.get("freedom", ""))
	if not freedom.is_empty():
		lines.append("[b]Свобода выбора[/b]\n%s" % freedom)

	var phases = data.get("phases", [])
	if phases is Array and not (phases as Array).is_empty():
		var phase_lines: Array[String] = []
		for phase in phases:
			if not phase is Dictionary:
				continue
			phase_lines.append("[b]%s[/b]\n%s" % [
				str(phase.get("title", "")), str(phase.get("text", ""))
			])
		lines.append("[b]Порядок действий[/b]\n%s" % "\n\n".join(phase_lines))

	var finish := str(data.get("finish", ""))
	if not finish.is_empty():
		lines.append("[b]Чем закончить[/b]\n%s" % finish)
	var troubleshooting := str(data.get("troubleshooting", ""))
	if not troubleshooting.is_empty():
		lines.append("[b]Если запутались[/b]\n%s" % troubleshooting)
	return "\n\n".join(lines)


func open_guide() -> void:
	if guide.is_empty():
		return
	guide_overlay.visible = true
	if guide_scroll != null:
		guide_scroll.scroll_vertical = 0


func close_guide() -> void:
	if guide_overlay != null:
		guide_overlay.visible = false


func _unhandled_input(event: InputEvent) -> void:
	if guide_overlay.visible and event.is_action_pressed("ui_cancel"):
		close_guide()
		get_viewport().set_input_as_handled()


func _reveal_next_step() -> void:
	if _revealed_steps >= _rows.size():
		return

	var index := _revealed_steps
	var done := index < _last_states.size() and _last_states[index]
	_rows[index].text = _format_step(_get_step_text(index), done)
	_rows[index].visible = true
	_revealed_steps += 1
	_update_reveal_button()
	call_deferred("_scroll_to_row", _rows[index])
	call_deferred("_clamp_task_card")


func _scroll_to_row(row: Control) -> void:
	if steps_scroll != null and is_instance_valid(row):
		steps_scroll.ensure_control_visible(row)


func _update_reveal_button() -> void:
	if _rows.is_empty() or _revealed_steps >= _rows.size():
		reveal_step_button.visible = false
		return
	reveal_step_button.visible = true
	reveal_step_button.text = "Подсказать следующий шаг"


func _input(event: InputEvent) -> void:
	# Отпускание кнопки мыши может произойти вне заголовка (например, над
	# содержимым карточки). Если не сбросить флаг здесь, следующее движение
	# курсора снова начнёт тащить карточку и кнопка сворачивания «уедет»
	# из-под курсора до клика.
	if event is InputEventMouseButton \
			and event.button_index == MOUSE_BUTTON_LEFT \
			and not event.pressed:
		_dragging = false


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_dragging = false


func _on_header_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_dragging = true
			_user_moved = true
			_drag_offset = get_viewport().get_mouse_position() - task_card.position
			header.accept_event()
		else:
			_dragging = false
			header.accept_event()
	elif event is InputEventMouseMotion and _dragging:
		task_card.position = get_viewport().get_mouse_position() - _drag_offset
		_clamp_task_card()
		header.accept_event()


func _toggle_collapsed() -> void:
	_collapsed = not _collapsed
	content.visible = not _collapsed
	collapse_button.text = "▸" if _collapsed else "▾"
	call_deferred("_clamp_task_card")


func _on_help_pressed() -> void:
	Handbook.open_context("level.task_panel")


func _on_menu_pressed() -> void:
	get_tree().change_scene_to_file("res://scenes/LevelSelect.tscn")


func _center_task_card() -> void:
	if task_card == null:
		return
	await get_tree().process_frame
	_fit_task_card()
	var viewport_size := get_viewport().get_visible_rect().size
	task_card.position = ((viewport_size - task_card.size) * 0.5).round()
	_user_moved = false


func _fit_task_card() -> void:
	if task_card == null:
		return
	var card_size := task_card.get_combined_minimum_size()
	var viewport_size := get_viewport().get_visible_rect().size
	var max_width := maxf(320.0, viewport_size.x - 24.0)
	card_size.x = clampf(maxf(card_size.x, 480.0), minf(480.0, max_width), max_width)
	card_size.y = minf(card_size.y, maxf(240.0, viewport_size.y - 24.0))
	task_card.size = card_size


func _clamp_task_card() -> void:
	if task_card == null:
		return
	_fit_task_card()
	var viewport_size := get_viewport().get_visible_rect().size
	var position := task_card.position
	position.x = clampf(position.x, 0.0, maxf(0.0, viewport_size.x - task_card.size.x))
	position.y = clampf(position.y, 0.0, maxf(0.0, viewport_size.y - task_card.size.y))
	task_card.position = position


func _on_viewport_resized() -> void:
	if _user_moved:
		_clamp_task_card()
	else:
		_center_task_card()


func _on_hint_pressed() -> void:
	if _completed:
		_show_hint_text("Все шаги выполнены. Задание завершено!")
		return
	if hints_available == 0:
		_show_hint_text("Подсказки закончились.")
		return

	hints_used += 1
	if hints_available > 0:
		hints_available -= 1
	_update_hint_button()

	if level == null or not level.has_method("request_hint"):
		_show_hint_text("Подсказки недоступны.")
		return

	var hint: Dictionary = level.request_hint()
	_show_hint_text(str(hint.get("text", "")))
	var target: Dictionary = hint.get("target", {})
	if level.has_method("show_hint_target"):
		level.show_hint_target(target)


func _show_hint_text(text: String) -> void:
	_completion_message_visible = false
	hint_label.text = text
	hint_panel.visible = not text.is_empty()


func _update_hint_button() -> void:
	if _completed:
		hint_count_label.text = "✓"
		hint_count_label.add_theme_color_override("font_color", Color(0.12, 0.48, 0.2, 1))
		lamp_button.disabled = true
		lamp_button.modulate = Color(1, 1, 1, 0.55)
		return

	if hints_available < 0:
		hint_count_label.text = "∞"
		hint_count_label.add_theme_color_override("font_color", Color(0, 0, 0, 1))
		lamp_button.disabled = false
		lamp_button.modulate = Color(1, 1, 1, 1)
	elif hints_available == 0:
		hint_count_label.text = "0"
		hint_count_label.add_theme_color_override("font_color", Color(0.35, 0.35, 0.35, 1))
		lamp_button.disabled = false
		lamp_button.modulate = Color(0.6, 0.6, 0.6, 1)
	else:
		hint_count_label.text = str(hints_available)
		hint_count_label.add_theme_color_override("font_color", Color(0, 0, 0, 1))
		lamp_button.disabled = false
		lamp_button.modulate = Color(1, 1, 1, 1)


func get_hints_used() -> int:
	return hints_used


func _on_total_score_changed(_total: int) -> void:
	_update_score_label()


func _update_score_label() -> void:
	if score_label != null:
		score_label.text = "Очки: %d" % ProgressManager.get_total_score()


func show_score_result(score: int, result: Dictionary) -> void:
	var total := int(result.get("total", 0))
	var best := int(result.get("best_score", score))
	var text := ""
	if bool(result.get("is_new_best", false)):
		text = "✅ Задание выполнено! +%d очков. Всего: %d. Новый рекорд!" % [score, total]
	else:
		text = "✅ Задание выполнено! Результат: %d очков. Лучший: %d. Всего: %d." % [
			score, best, total
		]
	completion_label.text = text
	completion_label.visible = true


func show_world_hint(device: Node2D) -> void:
	arrow.show_world_device(device)


func show_control_hint(control: Control) -> void:
	arrow.show_control(control)


func show_world_point(point: Vector2) -> void:
	arrow.show_world_point(point)


func hide_hint_arrow() -> void:
	arrow.hide_hint()
