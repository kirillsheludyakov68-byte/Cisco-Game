extends RefCounted
class_name ContextHelp

# Небольшая кнопка «?» рядом с элементом интерфейса. Она открывает
# пособие на статье и разделе, соответствующих этому элементу.


static func open(context_id: String, device_type: String = "") -> void:
	if context_id.is_empty():
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	var handbook := tree.root.get_node_or_null("Handbook")
	if handbook == null:
		return
	if handbook.has_method("open_context"):
		handbook.open_context(context_id, device_type)
	elif handbook.has_method("open"):
		handbook.open()


static func make_button(
	context_id: String,
	device_type: String = "",
	tooltip: String = "Справка по этому элементу"
) -> Button:
	var button := Button.new()
	button.name = "ContextHelpButton"
	button.text = "?"
	button.tooltip_text = tooltip
	button.custom_minimum_size = Vector2(24, 24)
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.set_meta("help_context", context_id)
	button.set_meta("help_device_type", device_type)
	MenuStyles.apply_flat_help_button(button)
	button.pressed.connect(
		func() -> void:
			open(
				str(button.get_meta("help_context", "")),
				str(button.get_meta("help_device_type", ""))
			)
	)
	return button


static func update_button(button: Button, context_id: String, device_type: String = "") -> void:
	if button == null or not is_instance_valid(button):
		return
	button.set_meta("help_context", context_id)
	button.set_meta("help_device_type", device_type)
	button.visible = not context_id.is_empty()


# Добавляет кнопку в заголовок страницы. Если заголовок — PanelContainer
# с одним Label, содержимое оборачивается в HBox, чтобы кнопка встала справа.
static func attach_to_header(
	header: Control,
	context_id: String,
	device_type: String = "",
	tooltip: String = "Справка по странице",
	before: Control = null
) -> Button:
	if header == null or not is_instance_valid(header):
		return null

	var existing = header.get_meta("context_help_button") if header.has_meta("context_help_button") else null
	if existing is Button and is_instance_valid(existing):
		update_button(existing, context_id, device_type)
		existing.tooltip_text = tooltip
		return existing

	var host: Control = null
	if header is HBoxContainer:
		host = header
	elif header.get_child_count() == 1 and header.get_child(0) is HBoxContainer:
		host = header.get_child(0) as HBoxContainer
	else:
		var row := HBoxContainer.new()
		row.name = "HeaderRow"
		row.add_theme_constant_override("separation", 6)
		var children := header.get_children()
		for child in children:
			header.remove_child(child)
			row.add_child(child)
			if child is Control:
				(child as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
		header.add_child(row)
		host = row

	var button := make_button(context_id, device_type, tooltip)
	host.add_child(button)
	if before != null and is_instance_valid(before) and before.get_parent() == host:
		host.move_child(button, before.get_index())
	header.set_meta("context_help_button", button)
	return button


static func update_header(header: Control, context_id: String, device_type: String = "") -> void:
	if header == null or not is_instance_valid(header):
		return
	var button = header.get_meta("context_help_button") if header.has_meta("context_help_button") else null
	if button is Button and is_instance_valid(button):
		update_button(button, context_id, device_type)


static func attach_to_row(
	row: HBoxContainer,
	context_id: String,
	device_type: String = "",
	tooltip: String = "Справка по этому элементу",
	before: Control = null
) -> Button:
	return attach_to_header(row, context_id, device_type, tooltip, before)
