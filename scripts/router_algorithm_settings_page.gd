extends PanelContainer
class_name RouterAlgorithmSettingsPage

@onready var header_panel: PanelContainer = $Root/VBox/HeaderPanel
@onready var header_label: Label = $Root/VBox/HeaderPanel/HeaderLabel
@onready var status_label: Label = $Root/VBox/StatusLabel
@onready var update_edit: LineEdit = $Root/VBox/BodyScroll/Body/Fields/UpdateEdit
@onready var invalid_edit: LineEdit = $Root/VBox/BodyScroll/Body/Fields/InvalidEdit
@onready var holddown_edit: LineEdit = $Root/VBox/BodyScroll/Body/Fields/HolddownEdit
@onready var flush_edit: LineEdit = $Root/VBox/BodyScroll/Body/Fields/FlushEdit
@onready var apply_button: Button = $Root/VBox/BodyScroll/Body/ApplyButton
@onready var equivalent_panel: PanelContainer = $Root/VBox/EquivalentPanel
@onready var equivalent_header: Label = $Root/VBox/EquivalentPanel/EquivalentVBox/EquivalentHeader
@onready var ios_output: TextEdit = $Root/VBox/EquivalentPanel/EquivalentVBox/IOSOutput

var device: Device = null
var _updating := false


func _ready() -> void:
	_apply_styles()
	apply_button.pressed.connect(_on_apply_pressed)
	for edit in [update_edit, invalid_edit, holddown_edit, flush_edit]:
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
	update_edit.text = str(int(device.rip_timers.get("update", 30)))
	invalid_edit.text = str(int(device.rip_timers.get("invalid", 180)))
	holddown_edit.text = str(int(device.rip_timers.get("holddown", 180)))
	flush_edit.text = str(int(device.rip_timers.get("flush", 240)))
	_set_status("")
	_update_console()
	_updating = false


func commit_pending() -> void:
	_on_apply_pressed()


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
	_on_apply_pressed()


func _on_apply_pressed() -> void:
	if device == null:
		return
	var update := _parse_int(update_edit)
	var invalid := _parse_int(invalid_edit)
	var holddown := _parse_int(holddown_edit)
	var flush := _parse_int(flush_edit)
	if update < 0 or invalid < 0 or holddown < 0 or flush < 0:
		_set_status("Все таймеры должны быть целыми неотрицательными числами.", true)
		return
	if not device.set_rip_timers(update, invalid, holddown, flush):
		_set_status(
			"Нужно соблюсти порядок: update < invalid <= holddown < flush.",
			true
		)
		return
	refresh()
	_set_status("Таймеры RIP применены.", false, true)


func _parse_int(edit: LineEdit) -> int:
	var value := edit.text.strip_edges()
	if value.is_empty() or not value.is_valid_int():
		return -1
	return int(value)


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
	ConfigStyles.apply_bold_label($Root/VBox/BodyScroll/Body/Title, 13)
	ConfigStyles.apply_label($Root/VBox/BodyScroll/Body/HintLabel, 12, true)
	ConfigStyles.apply_label($Root/VBox/BodyScroll/Body/Fields/UpdateLabel)
	ConfigStyles.apply_label($Root/VBox/BodyScroll/Body/Fields/InvalidLabel)
	ConfigStyles.apply_label($Root/VBox/BodyScroll/Body/Fields/HolddownLabel)
	ConfigStyles.apply_label($Root/VBox/BodyScroll/Body/Fields/FlushLabel)
	ConfigStyles.apply_status_label(status_label)
	for edit in [update_edit, invalid_edit, holddown_edit, flush_edit]:
		ConfigStyles.apply_line_edit(edit)
	MenuStyles.apply_button(apply_button, "primary", 13, 12, 8)
	ConfigStyles.apply_text_edit(ios_output)
	ios_output.editable = false
	ios_output.wrap_mode = TextEdit.LINE_WRAPPING_NONE
