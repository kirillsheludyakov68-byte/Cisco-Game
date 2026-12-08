extends PanelContainer
class_name RouterGlobalSettingsPage

@onready var header_panel: PanelContainer = $Root/VBox/HeaderPanel
@onready var header_label: Label = $Root/VBox/HeaderPanel/HeaderLabel
@onready var status_label: Label = $Root/VBox/StatusLabel
@onready var display_name_edit: LineEdit = $Root/VBox/BodyScroll/Body/Fields/DisplayNameEdit
@onready var hostname_edit: LineEdit = $Root/VBox/BodyScroll/Body/Fields/HostnameEdit
@onready var nvram_panel: PanelContainer = $Root/VBox/BodyScroll/Body/NVRAMPanel
@onready var startup_panel: PanelContainer = $Root/VBox/BodyScroll/Body/StartupPanel
@onready var running_panel: PanelContainer = $Root/VBox/BodyScroll/Body/RunningPanel
@onready var equivalent_panel: PanelContainer = $Root/VBox/EquivalentPanel
@onready var equivalent_header: Label = $Root/VBox/EquivalentPanel/EquivalentVBox/EquivalentHeader
@onready var ios_output: TextEdit = $Root/VBox/EquivalentPanel/EquivalentVBox/IOSOutput

var device: Device = null
var _updating := false


func _ready() -> void:
	_apply_styles()
	display_name_edit.text_submitted.connect(_on_field_submitted)
	display_name_edit.focus_exited.connect(_on_field_focus_exited)
	hostname_edit.text_submitted.connect(_on_field_submitted)
	hostname_edit.focus_exited.connect(_on_field_focus_exited)
	$Root/VBox/BodyScroll/Body/NVRAMPanel/NVRAMVBox/Buttons/EraseButton.pressed.connect(_on_erase_pressed)
	$Root/VBox/BodyScroll/Body/NVRAMPanel/NVRAMVBox/Buttons/SaveButton.pressed.connect(_on_save_pressed)
	$Root/VBox/BodyScroll/Body/StartupPanel/StartupVBox/Buttons/LoadButton.pressed.connect(_on_load_pressed)
	$Root/VBox/BodyScroll/Body/StartupPanel/StartupVBox/Buttons/ExportButton.pressed.connect(_on_export_startup_pressed)
	$Root/VBox/BodyScroll/Body/RunningPanel/RunningVBox/Buttons/ExportButton.pressed.connect(_on_export_running_pressed)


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
	display_name_edit.text = device.device_name
	hostname_edit.text = device.hostname
	ConfigStyles.mark_line_edit_error(display_name_edit, false)
	ConfigStyles.mark_line_edit_error(hostname_edit, false)
	_update_console()
	_set_status("")
	_updating = false


func commit_pending() -> void:
	_commit_display_name()
	_commit_hostname()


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
	commit_pending()


func _on_field_focus_exited() -> void:
	commit_pending()


func _commit_display_name() -> void:
	if device == null:
		return
	var value := display_name_edit.text.strip_edges()
	if value.is_empty():
		ConfigStyles.mark_line_edit_error(display_name_edit, true)
		_set_status("Display Name не может быть пустым.", true)
		return
	ConfigStyles.mark_line_edit_error(display_name_edit, false)
	display_name_edit.text = value
	if value != device.device_name:
		device.device_name = value
		_set_status("Display Name изменён.", false, true)


func _commit_hostname() -> void:
	if device == null:
		return
	var value := hostname_edit.text.strip_edges()
	if value.is_empty() or value.length() > 32:
		ConfigStyles.mark_line_edit_error(hostname_edit, true)
		_set_status("Hostname должен содержать от 1 до 32 символов.", true)
		return
	ConfigStyles.mark_line_edit_error(hostname_edit, false)
	if not device.set_hostname(value):
		ConfigStyles.mark_line_edit_error(hostname_edit, true)
		_set_status("Не удалось изменить Hostname.", true)
		return
	hostname_edit.text = value
	_set_status("Hostname изменён.", false, true)


func _on_erase_pressed() -> void:
	if device == null:
		return
	commit_pending()
	device.erase_nvram()
	_set_status("NVRAM очищена.", false, true)


func _on_save_pressed() -> void:
	if device == null:
		return
	commit_pending()
	device.save_startup_config()
	_set_status("Текущая конфигурация сохранена в NVRAM.", false, true)


func _on_load_pressed() -> void:
	if device == null:
		return
	if device.load_startup_config():
		_set_status("Стартовая конфигурация загружена.", false, true)
	else:
		_set_status("В NVRAM нет сохранённой конфигурации.", true)


func _on_export_startup_pressed() -> void:
	if device == null:
		return
	if device.startup_config.is_empty():
		_set_status("Нет стартовой конфигурации для экспорта.", true)
		return
	var path := _export_config("startup", device.startup_config)
	_set_status("Стартовая конфигурация экспортирована: %s" % path, false, true)


func _on_export_running_pressed() -> void:
	if device == null:
		return
	var path := _export_config("running", device.get_running_config_text())
	_set_status("Текущая конфигурация экспортирована: %s" % path, false, true)


func _export_config(kind: String, text: String) -> String:
	var safe_hostname := device.hostname.strip_edges().to_lower()
	for ch in ["\\", "/", ":", "*", "?", "\"", "<", ">", "|", " "]:
		safe_hostname = safe_hostname.replace(ch, "_")
	if safe_hostname.is_empty():
		safe_hostname = "router"
	var path := "user://exports/%s_%s-config.txt" % [safe_hostname, kind]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://exports"))
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()
	return path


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
	_scroll_console_to_end()


func _scroll_console_to_end() -> void:
	if ios_output == null or not is_inside_tree():
		return
	ios_output.scroll_vertical = ios_output.get_line_count()
	await get_tree().process_frame
	if is_instance_valid(ios_output):
		ios_output.scroll_vertical = ios_output.get_line_count()


func _set_status(text: String, is_error: bool = false, success: bool = false) -> void:
	ConfigStyles.set_status(status_label, text, is_error, success)


func _apply_styles() -> void:
	add_theme_stylebox_override("panel", ConfigStyles.content_panel())
	header_panel.add_theme_stylebox_override("panel", ConfigStyles.header_panel())
	nvram_panel.add_theme_stylebox_override("panel", ConfigStyles.section_panel())
	startup_panel.add_theme_stylebox_override("panel", ConfigStyles.section_panel())
	running_panel.add_theme_stylebox_override("panel", ConfigStyles.section_panel())
	equivalent_panel.add_theme_stylebox_override("panel", ConfigStyles.section_panel())
	ConfigStyles.apply_bold_label(header_label, 16)
	ConfigStyles.apply_bold_label(equivalent_header, 13)
	ConfigStyles.apply_bold_label($Root/VBox/BodyScroll/Body/NVRAMPanel/NVRAMVBox/Title, 13)
	ConfigStyles.apply_bold_label($Root/VBox/BodyScroll/Body/StartupPanel/StartupVBox/Title, 13)
	ConfigStyles.apply_bold_label($Root/VBox/BodyScroll/Body/RunningPanel/RunningVBox/Title, 13)
	ConfigStyles.apply_label($Root/VBox/BodyScroll/Body/Fields/DisplayNameLabel)
	ConfigStyles.apply_label($Root/VBox/BodyScroll/Body/Fields/HostnameLabel)
	ConfigStyles.apply_label($Root/VBox/BodyScroll/Body/NVRAMPanel/NVRAMVBox/HintLabel, 12, true)
	ConfigStyles.apply_status_label(status_label)
	ConfigStyles.apply_line_edit(display_name_edit)
	ConfigStyles.apply_line_edit(hostname_edit)
	MenuStyles.apply_button(
		$Root/VBox/BodyScroll/Body/NVRAMPanel/NVRAMVBox/Buttons/EraseButton,
		"danger", 13, 10, 8
	)
	MenuStyles.apply_button(
		$Root/VBox/BodyScroll/Body/NVRAMPanel/NVRAMVBox/Buttons/SaveButton,
		"primary", 13, 10, 8
	)
	MenuStyles.apply_button(
		$Root/VBox/BodyScroll/Body/StartupPanel/StartupVBox/Buttons/LoadButton,
		"secondary", 13, 10, 8
	)
	MenuStyles.apply_button(
		$Root/VBox/BodyScroll/Body/StartupPanel/StartupVBox/Buttons/ExportButton,
		"secondary", 13, 10, 8
	)
	MenuStyles.apply_button(
		$Root/VBox/BodyScroll/Body/RunningPanel/RunningVBox/Buttons/ExportButton,
		"secondary", 13, 10, 8
	)
	ConfigStyles.apply_text_edit(ios_output)
	ios_output.editable = false
	ios_output.wrap_mode = TextEdit.LINE_WRAPPING_NONE
