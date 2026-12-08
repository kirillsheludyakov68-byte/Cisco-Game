extends PanelContainer
class_name RouterRipPage

@onready var header_panel: PanelContainer = $Root/VBox/HeaderPanel
@onready var header_label: Label = $Root/VBox/HeaderPanel/HeaderLabel
@onready var status_label: Label = $Root/VBox/StatusLabel
@onready var enabled_check: CheckBox = $Root/VBox/BodyScroll/Body/RipEnabledCheck
@onready var network_edit: LineEdit = $Root/VBox/BodyScroll/Body/NetworkRow/NetworkEdit
@onready var add_button: Button = $Root/VBox/BodyScroll/Body/NetworkRow/AddButton
@onready var networks_list: VBoxContainer = $Root/VBox/BodyScroll/Body/NetworksPanel/NetworksVBox/NetworksList
@onready var empty_label: Label = $Root/VBox/BodyScroll/Body/NetworksPanel/NetworksVBox/EmptyLabel
@onready var equivalent_panel: PanelContainer = $Root/VBox/EquivalentPanel
@onready var equivalent_header: Label = $Root/VBox/EquivalentPanel/EquivalentVBox/EquivalentHeader
@onready var ios_output: TextEdit = $Root/VBox/EquivalentPanel/EquivalentVBox/IOSOutput

var device: Device = null
var _updating := false


func _ready() -> void:
	_apply_styles()
	enabled_check.toggled.connect(_on_enabled_toggled)
	add_button.pressed.connect(_on_add_pressed)
	network_edit.text_submitted.connect(_on_field_submitted)


func setup(dev: Device, _interface_name: String = "") -> void:
	_disconnect_device()
	device = dev
	if device != null:
		device.console.line_added.connect(_on_console_line_added)
		device.console.cleared.connect(_on_console_cleared)
		device.boot_finished.connect(_on_console_cleared)
		device.boot_state_changed.connect(_on_boot_state_changed)
	refresh()


func set_selected_interface(_interface_name: String) -> void:
	pass


func refresh() -> void:
	if device == null:
		return
	_updating = true
	enabled_check.button_pressed = device.rip_enabled
	network_edit.editable = device.rip_enabled
	add_button.disabled = not device.rip_enabled
	for child in networks_list.get_children():
		networks_list.remove_child(child)
		child.queue_free()
	empty_label.visible = device.rip_networks.is_empty()
	for network in device.rip_networks:
		_add_network_row(network)
	_update_console()
	_updating = false


func commit_pending() -> void:
	pass


func _disconnect_device() -> void:
	if device == null:
		return
	if device.console.line_added.is_connected(_on_console_line_added):
		device.console.line_added.disconnect(_on_console_line_added)
	if device.console.cleared.is_connected(_on_console_cleared):
		device.console.cleared.disconnect(_on_console_cleared)
	if device.boot_finished.is_connected(_on_console_cleared):
		device.boot_finished.disconnect(_on_console_cleared)
	if device.boot_state_changed.is_connected(_on_boot_state_changed):
		device.boot_state_changed.disconnect(_on_boot_state_changed)


func _on_enabled_toggled(enabled: bool) -> void:
	if _updating or device == null:
		return
	device.set_rip_enabled(enabled)
	refresh()
	_set_status("RIP включён." if enabled else "RIP выключен.", false, true)


func _on_field_submitted(_text: String) -> void:
	_on_add_pressed()


func _on_add_pressed() -> void:
	if device == null or not device.rip_enabled:
		return
	var network := network_edit.text.strip_edges()
	if not NetworkValidation.is_valid_ipv4(network):
		ConfigStyles.mark_line_edit_error(network_edit, true)
		_set_status("Введите корректный адрес сети.", true)
		return
	ConfigStyles.mark_line_edit_error(network_edit, false)
	if not device.add_rip_network(network):
		_set_status("Сеть уже добавлена в RIP или адрес некорректен.", true)
		return
	network_edit.text = ""
	refresh()
	_set_status("Сеть добавлена в RIP.", false, true)


func _on_remove_pressed(network: String) -> void:
	if device == null:
		return
	if device.remove_rip_network(network):
		refresh()
		_set_status("Сеть удалена из RIP.", false, true)


func _add_network_row(network: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var label := Label.new()
	label.text = network
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ConfigStyles.apply_label(label)
	row.add_child(label)
	var remove_button := Button.new()
	remove_button.text = "Удалить"
	remove_button.custom_minimum_size = Vector2(78, 24)
	MenuStyles.apply_button(remove_button, "danger", 12, 8, 6)
	remove_button.pressed.connect(_on_remove_pressed.bind(network))
	row.add_child(remove_button)
	networks_list.add_child(row)


func _on_console_line_added(_line: String) -> void:
	_update_console()


func _on_console_cleared() -> void:
	_update_console()


func _on_boot_state_changed(_is_booting: bool) -> void:
	_update_console()


func _update_console() -> void:
	if device == null or ios_output == null:
		return
	ios_output.text = device.get_console_text()
	await get_tree().process_frame
	if is_instance_valid(ios_output):
		ios_output.scroll_vertical = ios_output.get_line_count()


func _set_status(text: String, is_error: bool = false, success: bool = false) -> void:
	ConfigStyles.set_status(status_label, text, is_error, success)


func _apply_styles() -> void:
	add_theme_stylebox_override("panel", ConfigStyles.content_panel())
	header_panel.add_theme_stylebox_override("panel", ConfigStyles.header_panel())
	$Root/VBox/BodyScroll/Body/NetworksPanel.add_theme_stylebox_override(
		"panel", ConfigStyles.section_panel()
	)
	equivalent_panel.add_theme_stylebox_override("panel", ConfigStyles.section_panel())
	ConfigStyles.apply_bold_label(header_label, 16)
	ConfigStyles.apply_bold_label(equivalent_header, 13)
	ConfigStyles.apply_bold_label($Root/VBox/BodyScroll/Body/NetworksPanel/NetworksVBox/Title, 13)
	ConfigStyles.apply_label($Root/VBox/BodyScroll/Body/HintLabel, 12, true)
	ConfigStyles.apply_label(empty_label, 12, true)
	ConfigStyles.apply_status_label(status_label)
	ConfigStyles.apply_plain_checkbox(enabled_check)
	ConfigStyles.apply_line_edit(network_edit)
	MenuStyles.apply_button(add_button, "primary", 13, 10, 8)
	ConfigStyles.apply_text_edit(ios_output)
	ios_output.editable = false
	ios_output.wrap_mode = TextEdit.LINE_WRAPPING_NONE
