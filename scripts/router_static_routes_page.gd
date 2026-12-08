extends PanelContainer
class_name RouterStaticRoutesPage

@onready var header_panel: PanelContainer = $Root/VBox/HeaderPanel
@onready var header_label: Label = $Root/VBox/HeaderPanel/HeaderLabel
@onready var status_label: Label = $Root/VBox/StatusLabel
@onready var network_edit: LineEdit = $Root/VBox/BodyScroll/Body/Fields/NetworkEdit
@onready var mask_edit: LineEdit = $Root/VBox/BodyScroll/Body/Fields/MaskEdit
@onready var next_hop_edit: LineEdit = $Root/VBox/BodyScroll/Body/Fields/NextHopEdit
@onready var add_button: Button = $Root/VBox/BodyScroll/Body/AddButton
@onready var routes_list: VBoxContainer = $Root/VBox/BodyScroll/Body/RoutesPanel/RoutesVBox/RoutesList
@onready var empty_label: Label = $Root/VBox/BodyScroll/Body/RoutesPanel/RoutesVBox/EmptyLabel
@onready var equivalent_panel: PanelContainer = $Root/VBox/EquivalentPanel
@onready var equivalent_header: Label = $Root/VBox/EquivalentPanel/EquivalentVBox/EquivalentHeader
@onready var ios_output: TextEdit = $Root/VBox/EquivalentPanel/EquivalentVBox/IOSOutput

var device: Device = null
var _updating := false


func _ready() -> void:
	_apply_styles()
	add_button.pressed.connect(_on_add_pressed)
	for edit in [network_edit, mask_edit, next_hop_edit]:
		edit.text_submitted.connect(_on_field_submitted)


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
	var routes := device.get_static_routes()
	for child in routes_list.get_children():
		routes_list.remove_child(child)
		child.queue_free()
	empty_label.visible = routes.is_empty()
	for index in range(routes.size()):
		_add_route_row(routes[index], index)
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


func _on_field_submitted(_text: String) -> void:
	_on_add_pressed()


func _on_add_pressed() -> void:
	if device == null:
		return
	var network := network_edit.text.strip_edges()
	var mask := mask_edit.text.strip_edges()
	var next_hop := next_hop_edit.text.strip_edges()
	if not NetworkValidation.is_valid_ipv4(network):
		ConfigStyles.mark_line_edit_error(network_edit, true)
		_set_status("Введите корректный адрес сети.", true)
		return
	if not NetworkValidation.is_valid_subnet_mask(mask):
		ConfigStyles.mark_line_edit_error(mask_edit, true)
		_set_status("Введите корректную маску подсети.", true)
		return
	if not NetworkValidation.is_valid_ipv4(next_hop):
		ConfigStyles.mark_line_edit_error(next_hop_edit, true)
		_set_status("Введите корректный адрес следующего узла.", true)
		return
	ConfigStyles.mark_line_edit_error(network_edit, false)
	ConfigStyles.mark_line_edit_error(mask_edit, false)
	ConfigStyles.mark_line_edit_error(next_hop_edit, false)
	if not device.add_static_route(network, mask, next_hop):
		_set_status("Маршрут уже существует или не может быть добавлен.", true)
		return
	network_edit.text = ""
	next_hop_edit.text = ""
	refresh()
	_set_status("Статический маршрут добавлен.", false, true)


func _on_remove_pressed(index: int) -> void:
	if device == null:
		return
	if device.remove_static_route(index):
		refresh()
		_set_status("Статический маршрут удалён.", false, true)


func _add_route_row(route: Dictionary, index: int) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var network_label := Label.new()
	network_label.text = str(route.get("network", ""))
	network_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ConfigStyles.apply_label(network_label)
	row.add_child(network_label)
	var mask_label := Label.new()
	mask_label.text = str(route.get("mask", ""))
	mask_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ConfigStyles.apply_label(mask_label)
	row.add_child(mask_label)
	var next_hop_label := Label.new()
	next_hop_label.text = str(route.get("next_hop", ""))
	next_hop_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ConfigStyles.apply_label(next_hop_label)
	row.add_child(next_hop_label)
	var remove_button := Button.new()
	remove_button.text = "Удалить"
	remove_button.custom_minimum_size = Vector2(78, 24)
	MenuStyles.apply_button(remove_button, "danger", 12, 8, 6)
	remove_button.pressed.connect(_on_remove_pressed.bind(index))
	row.add_child(remove_button)
	routes_list.add_child(row)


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
	$Root/VBox/BodyScroll/Body/RoutesPanel.add_theme_stylebox_override(
		"panel", ConfigStyles.section_panel()
	)
	equivalent_panel.add_theme_stylebox_override("panel", ConfigStyles.section_panel())
	ConfigStyles.apply_bold_label(header_label, 16)
	ConfigStyles.apply_bold_label(equivalent_header, 13)
	ConfigStyles.apply_bold_label($Root/VBox/BodyScroll/Body/RoutesPanel/RoutesVBox/Title, 13)
	for header_path in ["NetworkHeader", "MaskHeader", "NextHopHeader", "ActionHeader"]:
		ConfigStyles.apply_label(
			$Root/VBox/BodyScroll/Body/RoutesPanel/RoutesVBox/HeaderRow.get_node(header_path),
			12,
			true
		)
	ConfigStyles.apply_label($Root/VBox/BodyScroll/Body/Fields/NetworkLabel)
	ConfigStyles.apply_label($Root/VBox/BodyScroll/Body/Fields/MaskLabel)
	ConfigStyles.apply_label($Root/VBox/BodyScroll/Body/Fields/NextHopLabel)
	ConfigStyles.apply_label(empty_label, 12, true)
	ConfigStyles.apply_status_label(status_label)
	for edit in [network_edit, mask_edit, next_hop_edit]:
		ConfigStyles.apply_line_edit(edit)
	MenuStyles.apply_button(add_button, "primary", 13, 10, 8)
	ConfigStyles.apply_text_edit(ios_output)
	ios_output.editable = false
	ios_output.wrap_mode = TextEdit.LINE_WRAPPING_NONE
