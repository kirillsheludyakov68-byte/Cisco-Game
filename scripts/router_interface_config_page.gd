extends PanelContainer
class_name RouterInterfaceConfigPage

@onready var header_panel: PanelContainer = $Root/VBox/HeaderPanel
@onready var header_label: Label = $Root/VBox/HeaderPanel/HeaderLabel
@onready var status_label: Label = $Root/VBox/StatusLabel
@onready var port_status_check: CheckBox = $Root/VBox/BodyScroll/Body/Fields/PortStatusCheck
@onready var bandwidth_label: Label = $Root/VBox/BodyScroll/Body/Fields/BandwidthLabel
@onready var bandwidth_option: OptionButton = $Root/VBox/BodyScroll/Body/Fields/BandwidthOption
@onready var duplex_option: OptionButton = $Root/VBox/BodyScroll/Body/Fields/DuplexOption
@onready var mac_edit: LineEdit = $Root/VBox/BodyScroll/Body/Fields/MacEdit
@onready var ipv4_edit: LineEdit = $Root/VBox/BodyScroll/Body/Fields/Ipv4Edit
@onready var mask_edit: LineEdit = $Root/VBox/BodyScroll/Body/Fields/MaskEdit
@onready var tx_ring_edit: LineEdit = $Root/VBox/BodyScroll/Body/Fields/TxRingEdit
@onready var clock_label: Label = $Root/VBox/BodyScroll/Body/Fields/ClockLabel
@onready var clock_edit: LineEdit = $Root/VBox/BodyScroll/Body/Fields/ClockEdit
@onready var equivalent_panel: PanelContainer = $Root/VBox/EquivalentPanel
@onready var equivalent_header: Label = $Root/VBox/EquivalentPanel/EquivalentVBox/EquivalentHeader
@onready var ios_output: TextEdit = $Root/VBox/EquivalentPanel/EquivalentVBox/IOSOutput

const DUPLEX_VALUES: Array[String] = [
	DeviceInterface.DUPLEX_HALF,
	DeviceInterface.DUPLEX_FULL,
	DeviceInterface.DUPLEX_AUTO,
]

var device: Device = null
var network_interface: DeviceInterface = null
var _updating := false


func _ready() -> void:
	_apply_styles()
	port_status_check.toggled.connect(_on_port_status_toggled)
	bandwidth_option.item_selected.connect(_on_bandwidth_selected)
	duplex_option.item_selected.connect(_on_duplex_selected)
	ipv4_edit.text_submitted.connect(_on_field_submitted)
	ipv4_edit.focus_exited.connect(_on_field_focus_exited)
	mask_edit.text_submitted.connect(_on_field_submitted)
	mask_edit.focus_exited.connect(_on_field_focus_exited)
	tx_ring_edit.text_submitted.connect(_on_field_submitted)
	tx_ring_edit.focus_exited.connect(_on_field_focus_exited)
	clock_edit.text_submitted.connect(_on_field_submitted)
	clock_edit.focus_exited.connect(_on_field_focus_exited)
	_fill_duplex_options()


func setup(dev: Device, interface_data = null, _source_module: String = "") -> void:
	_disconnect_device()
	device = dev
	network_interface = null
	var interface_name := ""
	if interface_data is DeviceInterface:
		network_interface = interface_data
		interface_name = interface_data.interface_name
	elif interface_data is String:
		interface_name = interface_data
	elif interface_data != null:
		interface_name = str(interface_data)
	if device != null and network_interface == null and not interface_name.is_empty():
		network_interface = device.get_interface(interface_name)
	if device != null:
		device.console.line_added.connect(_on_console_line_added)
		device.console.cleared.connect(_on_console_cleared)
		device.boot_finished.connect(_on_console_cleared)
		device.boot_state_changed.connect(_on_boot_state_changed)
	refresh()


func set_selected_interface(interface_name: String) -> void:
	if device == null:
		return
	network_interface = device.get_interface(interface_name)
	refresh()


func refresh() -> void:
	if device == null or network_interface == null:
		return
	_updating = true
	header_label.text = network_interface.interface_name
	port_status_check.button_pressed = network_interface.enabled
	mac_edit.text = network_interface.mac_address
	ipv4_edit.text = network_interface.ipv4_address
	mask_edit.text = network_interface.subnet_mask
	tx_ring_edit.text = str(network_interface.tx_ring_limit)
	clock_edit.text = str(network_interface.clock_rate)
	var is_serial := network_interface.interface_kind == "serial"
	clock_label.visible = is_serial
	clock_edit.visible = is_serial
	_populate_bandwidth()
	_select_duplex()
	ConfigStyles.mark_line_edit_error(ipv4_edit, false)
	ConfigStyles.mark_line_edit_error(mask_edit, false)
	ConfigStyles.mark_line_edit_error(tx_ring_edit, false)
	ConfigStyles.mark_line_edit_error(clock_edit, false)
	_set_status("")
	_update_console()
	_updating = false


func commit_pending() -> void:
	_commit_ipv4()
	_commit_tx_ring()
	_commit_clock_rate()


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


func _fill_duplex_options() -> void:
	duplex_option.clear()
	var labels := ["Half", "Full", "Auto"]
	for index in range(DUPLEX_VALUES.size()):
		duplex_option.add_item(labels[index], index)


func _populate_bandwidth() -> void:
	bandwidth_option.clear()
	var options: Array[Dictionary] = []
	if network_interface != null:
		options = ModuleCatalog.get_slot_bandwidth_options(network_interface.source_module)
	bandwidth_option.visible = not options.is_empty()
	bandwidth_label.visible = not options.is_empty()
	for item in options:
		var mode := str(item.get("value", DeviceInterface.BANDWIDTH_AUTO))
		bandwidth_option.add_item(str(item.get("label", mode)))
		bandwidth_option.set_item_metadata(
			bandwidth_option.item_count - 1,
			mode
		)
	var selected_index := -1
	for index in range(bandwidth_option.item_count):
		if str(bandwidth_option.get_item_metadata(index)) == network_interface.bandwidth_mode:
			selected_index = index
			break
	if selected_index >= 0:
		bandwidth_option.select(selected_index)


func _select_duplex() -> void:
	var index := DUPLEX_VALUES.find(network_interface.duplex_mode)
	if index >= 0:
		duplex_option.select(index)


func _on_port_status_toggled(enabled: bool) -> void:
	if _updating or device == null or network_interface == null:
		return
	device.set_interface_enabled(network_interface.interface_name, enabled)
	_set_status("Порт включён." if enabled else "Порт выключен.", false, true)


func _on_bandwidth_selected(index: int) -> void:
	if _updating or device == null or network_interface == null:
		return
	var mode := str(bandwidth_option.get_item_metadata(index))
	var mbps := _bandwidth_to_mbps(mode)
	device.set_interface_bandwidth(network_interface.interface_name, mode, mbps)
	_set_status("Полоса пропускания изменена.", false, true)


func _on_duplex_selected(index: int) -> void:
	if _updating or device == null or network_interface == null:
		return
	if index < 0 or index >= DUPLEX_VALUES.size():
		return
	device.set_interface_duplex(network_interface.interface_name, DUPLEX_VALUES[index])
	_set_status("Режим Duplex изменён.", false, true)


func _on_field_submitted(_text: String) -> void:
	commit_pending()


func _on_field_focus_exited() -> void:
	commit_pending()


func _commit_ipv4() -> void:
	if device == null or network_interface == null:
		return
	var ipv4 := ipv4_edit.text.strip_edges()
	var mask := mask_edit.text.strip_edges()
	ConfigStyles.mark_line_edit_error(ipv4_edit, false)
	ConfigStyles.mark_line_edit_error(mask_edit, false)
	if not device.set_interface_ipv4_config(network_interface.interface_name, ipv4, mask):
		if not ipv4.is_empty() and not NetworkValidation.is_valid_ipv4(ipv4):
			ConfigStyles.mark_line_edit_error(ipv4_edit, true)
		if not mask.is_empty() and not NetworkValidation.is_valid_subnet_mask(mask):
			ConfigStyles.mark_line_edit_error(mask_edit, true)
		_set_status("Проверьте IPv4 Address и Subnet Mask.", true)
		return
	ipv4_edit.text = ipv4
	mask_edit.text = mask
	_set_status("IP-параметры интерфейса сохранены.", false, true)


func _commit_tx_ring() -> void:
	if device == null or network_interface == null:
		return
	var value := tx_ring_edit.text.strip_edges()
	if not value.is_valid_int():
		ConfigStyles.mark_line_edit_error(tx_ring_edit, true)
		_set_status("Tx Ring Limit должен быть целым числом.", true)
		return
	ConfigStyles.mark_line_edit_error(tx_ring_edit, false)
	if not device.set_interface_tx_ring_limit(network_interface.interface_name, int(value)):
		ConfigStyles.mark_line_edit_error(tx_ring_edit, true)
		_set_status("Tx Ring Limit должен быть от 0 до 65535.", true)
		return
	_set_status("Tx Ring Limit сохранён.", false, true)


func _commit_clock_rate() -> void:
	if device == null or network_interface == null:
		return
	if network_interface.interface_kind != "serial":
		return
	var value := clock_edit.text.strip_edges()
	if not value.is_valid_int():
		ConfigStyles.mark_line_edit_error(clock_edit, true)
		_set_status("Clock Rate должен быть целым числом.", true)
		return
	ConfigStyles.mark_line_edit_error(clock_edit, false)
	if not device.set_interface_clock_rate(network_interface.interface_name, int(value)):
		ConfigStyles.mark_line_edit_error(clock_edit, true)
		_set_status("Недопустимое значение Clock Rate.", true)
		return
	_set_status("Clock Rate сохранён.", false, true)


func _bandwidth_to_mbps(mode: String) -> int:
	match mode:
		DeviceInterface.BANDWIDTH_100MBPS:
			return 100
		DeviceInterface.BANDWIDTH_1000MBPS:
			return 1000
		DeviceInterface.BANDWIDTH_10MBPS:
			return 10
		_:
			return 0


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
	equivalent_panel.add_theme_stylebox_override("panel", ConfigStyles.section_panel())
	ConfigStyles.apply_bold_label(header_label, 16)
	ConfigStyles.apply_bold_label(equivalent_header, 13)
	for label_path in [
		"PortStatusLabel",
		"BandwidthLabel",
		"DuplexLabel",
		"MacLabel",
		"IpConfigurationLabel",
		"Ipv4Label",
		"MaskLabel",
		"TxRingLabel",
		"ClockLabel",
	]:
		ConfigStyles.apply_label($Root/VBox/BodyScroll/Body/Fields.get_node(label_path))
	ConfigStyles.apply_bold_label($Root/VBox/BodyScroll/Body/Fields/IpConfigurationLabel, 13)
	ConfigStyles.apply_status_label(status_label)
	ConfigStyles.apply_plain_checkbox(port_status_check)
	ConfigStyles.apply_option_button(bandwidth_option)
	ConfigStyles.apply_option_button(duplex_option)
	for edit in [mac_edit, ipv4_edit, mask_edit, tx_ring_edit, clock_edit]:
		ConfigStyles.apply_line_edit(edit)
	ConfigStyles.set_line_edit_editable(mac_edit, false)
	ConfigStyles.apply_text_edit(ios_output)
	ios_output.editable = false
	ios_output.wrap_mode = TextEdit.LINE_WRAPPING_NONE
