extends ScrollContainer
class_name ConfigureMailWindow

@onready var content: VBoxContainer = $Content

var device: Device = null
var _fields: Dictionary = {}
var _status_label: Label


func _ready() -> void:
	add_theme_stylebox_override("panel", ConfigStyles.content_panel())
	_build_ui()
	_refresh()


func setup(device_value: Device) -> void:
	device = device_value
	_refresh()


func activate() -> void:
	_refresh()


func commit_pending() -> void:
	pass


func _build_ui() -> void:
	for child in content.get_children():
		child.queue_free()

	var intro := Label.new()
	intro.text = "Настройте почтовый ящик этого устройства."
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ConfigStyles.apply_label(intro, 13)
	content.add_child(intro)

	var section := PanelContainer.new()
	section.add_theme_stylebox_override("panel", ConfigStyles.section_panel())
	content.add_child(section)
	var section_margin := MarginContainer.new()
	section_margin.add_theme_constant_override("margin_left", 12)
	section_margin.add_theme_constant_override("margin_top", 10)
	section_margin.add_theme_constant_override("margin_right", 12)
	section_margin.add_theme_constant_override("margin_bottom", 10)
	section.add_child(section_margin)
	var section_vbox := VBoxContainer.new()
	section_vbox.add_theme_constant_override("separation", 9)
	section_margin.add_child(section_vbox)

	var title := Label.new()
	title.text = "Mail Profile"
	ConfigStyles.apply_bold_label(title, 14)
	section_vbox.add_child(title)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 7)
	section_vbox.add_child(grid)

	_add_field(grid, "name", "Name", "PC0")
	_add_field(grid, "address", "Email Address", "user1@mail.server.ru")
	_add_field(grid, "incoming_server", "Incoming Mail Server", "mail.server.ru")
	_add_field(grid, "outgoing_server", "Outgoing Mail Server", "mail.server.ru")
	_add_field(grid, "login", "User Name", "user1")
	_add_field(grid, "password", "Password", "", true)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	section_vbox.add_child(buttons)
	for spec in [
		{"text": "Save", "method": "_on_save_pressed"},
		{"text": "Remove", "method": "_on_remove_pressed"},
		{"text": "Clear", "method": "_on_clear_pressed"},
		{"text": "Reset", "method": "_on_reset_pressed"},
	]:
		var button := Button.new()
		button.text = str(spec.get("text", ""))
		button.custom_minimum_size = Vector2(84, 0)
		DesktopStyles.apply_action_button(button)
		button.pressed.connect(Callable(self, str(spec.get("method", ""))))
		buttons.add_child(button)

	_status_label = Label.new()
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ConfigStyles.apply_status_label(_status_label)
	section_vbox.add_child(_status_label)

	var note := Label.new()
	note.text = "SMTP используется для отправки (порт 25), POP3 — для получения (порт 110)."
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ConfigStyles.apply_label(note, 12, true)
	content.add_child(note)


func _add_field(
	grid: GridContainer,
	key: String,
	label_text: String,
	placeholder: String,
	secret: bool = false
) -> void:
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size = Vector2(150, 0)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	ConfigStyles.apply_label(label, 13)
	grid.add_child(label)
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.secret = secret
	ConfigStyles.apply_line_edit(edit)
	grid.add_child(edit)
	_fields[key] = edit


func _refresh() -> void:
	if _status_label == null:
		return
	var enabled := device != null and is_instance_valid(device)
	for edit in _fields.values():
		(edit as LineEdit).editable = enabled
	if not enabled:
		_set_status("Устройство недоступно.", true, false)
		return
	var profile: Dictionary = device.get_email_client_profile()
	for key in _fields:
		var edit: LineEdit = _fields[key]
		edit.text = str(profile.get(key, ""))
	_set_status("", false, false)


func _on_save_pressed() -> void:
	if device == null or not is_instance_valid(device):
		return
	var saved := device.set_email_client_profile(
		_text("name"),
		_text("address"),
		_text("incoming_server"),
		_text("outgoing_server"),
		_text("login"),
		_text("password")
	)
	if saved:
		_set_status("Профиль почты сохранён.", false, true)
	else:
		_set_status(
			"Проверьте поля: адрес должен иметь вид user@domain, "
			+ "а имя пользователя — совпадать с частью до @.",
			true,
			false
		)


func _on_remove_pressed() -> void:
	if device == null or not is_instance_valid(device):
		return
	device.clear_email_client_profile()
	_refresh()
	_set_status("Профиль почты удалён.", false, true)


func _on_clear_pressed() -> void:
	for edit in _fields.values():
		(edit as LineEdit).text = ""
	_set_status("Поля очищены. Нажмите Save, чтобы сохранить профиль.", false, false)


func _on_reset_pressed() -> void:
	_refresh()


func _text(key: String) -> String:
	var edit: LineEdit = _fields.get(key)
	return edit.text if edit != null else ""


func _set_status(text: String, is_error: bool, success: bool) -> void:
	ConfigStyles.set_status(_status_label, text, is_error, success)
