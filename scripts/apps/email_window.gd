extends VBoxContainer
class_name EmailWindow

signal configure_mail_requested

@onready var compose_button: Button = $Toolbar/ComposeButton
@onready var reply_button: Button = $Toolbar/ReplyButton
@onready var forward_button: Button = $Toolbar/ForwardButton
@onready var receive_button: Button = $Toolbar/ReceiveButton
@onready var delete_button: Button = $Toolbar/DeleteButton
@onready var configure_button: Button = $Toolbar/ConfigureButton
@onready var profile_label: Label = $ProfileLabel
@onready var compose_grid: GridContainer = $ComposeGrid
@onready var from_label: Label = $ComposeGrid/FromLabel
@onready var from_edit: LineEdit = $ComposeGrid/FromEdit
@onready var to_label: Label = $ComposeGrid/ToLabel
@onready var to_edit: LineEdit = $ComposeGrid/ToEdit
@onready var subject_label: Label = $ComposeGrid/SubjectLabel
@onready var subject_edit: LineEdit = $ComposeGrid/SubjectEdit
@onready var message_label: Label = $MessageLabel
@onready var body_edit: TextEdit = $BodyEdit
@onready var send_button: Button = $SendRow/SendButton
@onready var status_label: Label = $SendRow/StatusLabel
@onready var inbox_title: Label = $InboxTitle
@onready var inbox_panel: PanelContainer = $InboxPanel
@onready var inbox_list: ItemList = $InboxPanel/InboxMargin/InboxRow/InboxList
@onready var preview: RichTextLabel = $InboxPanel/InboxMargin/InboxRow/Preview

var device: Device = null
var _address := ""
var _inbox: Array[Dictionary] = []


func _ready() -> void:
	_apply_styles()
	send_button.pressed.connect(_on_send_pressed)
	receive_button.pressed.connect(_on_receive_pressed)
	delete_button.pressed.connect(_on_delete_pressed)
	compose_button.pressed.connect(_on_compose_pressed)
	reply_button.pressed.connect(_on_reply_pressed)
	forward_button.pressed.connect(_on_forward_pressed)
	configure_button.pressed.connect(_on_configure_pressed)
	inbox_list.item_selected.connect(_on_inbox_selected)
	status_label.visible = false


func setup(device_value: Device) -> void:
	if device != null and is_instance_valid(device) \
			and device.configuration_changed.is_connected(_on_device_configuration_changed):
		device.configuration_changed.disconnect(_on_device_configuration_changed)
	device = device_value
	if device != null and is_instance_valid(device):
		device.configuration_changed.connect(_on_device_configuration_changed)
	_update_profile_display()
	_refresh_inbox()
	to_edit.grab_focus()


func activate() -> void:
	_update_profile_display()
	_refresh_inbox()


func commit_pending() -> void:
	# Письмо отправляется только явной кнопкой Send, поэтому при закрытии
	# окна не отправляем незавершённый черновик автоматически.
	pass


func _exit_tree() -> void:
	if device != null and is_instance_valid(device) \
			and device.configuration_changed.is_connected(_on_device_configuration_changed):
		device.configuration_changed.disconnect(_on_device_configuration_changed)


func _apply_styles() -> void:
	for label in [from_label, to_label, subject_label, message_label, inbox_title]:
		ConfigStyles.apply_label(label)
	for button in [
		compose_button,
		reply_button,
		forward_button,
		receive_button,
		delete_button,
		configure_button,
		send_button,
	]:
		DesktopStyles.apply_action_button(button)
	ConfigStyles.apply_label(profile_label, 12, true)
	ConfigStyles.apply_line_edit(from_edit)
	ConfigStyles.apply_line_edit(to_edit)
	ConfigStyles.apply_line_edit(subject_edit)
	ConfigStyles.apply_text_edit(body_edit)
	ConfigStyles.apply_status_label(status_label)

	inbox_panel.add_theme_stylebox_override("panel", ConfigStyles.section_panel())
	inbox_list.add_theme_stylebox_override("panel", ConfigStyles.line_edit_style())
	inbox_list.add_theme_stylebox_override("focus", ConfigStyles.line_edit_focus_style())
	inbox_list.add_theme_color_override("font_color", ConfigStyles.TEXT_COLOR)
	inbox_list.add_theme_color_override("font_selected_color", Color(1, 1, 1))
	inbox_list.add_theme_color_override("guide_color", ConfigStyles.LIGHT_BORDER)
	inbox_list.add_theme_font_size_override("font_size", 12)
	preview.add_theme_stylebox_override("normal", ConfigStyles.line_edit_style())
	preview.add_theme_color_override("default_color", ConfigStyles.TEXT_COLOR)
	preview.add_theme_font_size_override("normal_font_size", 12)


func _on_device_configuration_changed() -> void:
	_update_profile_display()
	_refresh_inbox()


func _update_profile_display() -> void:
	_address = EmailStore.device_address(device)
	from_edit.text = _address
	ConfigStyles.set_line_edit_editable(from_edit, false)
	var configured := device != null and is_instance_valid(device) \
		and device.is_email_profile_configured()
	send_button.disabled = not configured
	receive_button.disabled = not configured
	if configured:
		profile_label.text = "Ящик: %s   |   SMTP: %s   |   POP3: %s" % [
			device.email_address,
			device.email_outgoing_server,
			device.email_incoming_server,
		]
	else:
		profile_label.text = "Профиль не настроен. Откройте Configure Mail и заполните поля."


func _on_send_pressed() -> void:
	var result := EmailStore.send_from_device(
		device,
		from_edit.text,
		to_edit.text,
		subject_edit.text,
		body_edit.text
	)
	if not bool(result.get("ok", false)):
		_show_status(str(result.get("reason", "Не удалось отправить письмо.")), true, false)
		return

	var server := result.get("server") as Device
	var server_name := server.device_name if server != null else "почтовый сервер"
	to_edit.clear()
	subject_edit.clear()
	body_edit.text = ""
	_show_status("Письмо отправлено по SMTP через %s." % server_name, false, true)
	to_edit.grab_focus()


func _on_receive_pressed() -> void:
	var result := EmailStore.receive_from_device(device)
	if not bool(result.get("ok", false)):
		_show_status(str(result.get("reason", "Не удалось получить почту.")), true, false)
		return
	var count := int(result.get("count", 0))
	_refresh_inbox()
	if count > 0:
		_show_status(
			"Получено писем по POP3: %d. Они удалены с сервера." % count,
			false,
			true
		)
	else:
		_show_status("Новых писем на POP3-сервере нет.", false, false)


func _on_delete_pressed() -> void:
	var selected := inbox_list.get_selected_items()
	if selected.is_empty():
		_show_status("Выберите письмо для удаления.", true, false)
		return
	var index := selected[0]
	if index < 0 or index >= _inbox.size():
		return
	var message: Dictionary = _inbox[index]
	var message_id := int(message.get("id", -1))
	if not EmailStore.delete_local_message(device, message_id):
		_show_status("Не удалось удалить письмо.", true, false)
		return
	_refresh_inbox()
	_show_status("Письмо удалено из локального ящика.", false, true)


func _on_compose_pressed() -> void:
	to_edit.clear()
	subject_edit.clear()
	body_edit.text = ""
	to_edit.grab_focus()


func _on_reply_pressed() -> void:
	if _inbox.is_empty():
		_show_status("Нет письма, на которое можно ответить.", true, false)
		return
	var selected := inbox_list.get_selected_items()
	var index := selected[0] if not selected.is_empty() else 0
	if index < 0 or index >= _inbox.size():
		index = 0
	var message: Dictionary = _inbox[index]
	to_edit.text = str(message.get("from", ""))
	var original_subject := str(message.get("subject", ""))
	subject_edit.text = original_subject if original_subject.begins_with("Re:") \
		else "Re: " + original_subject
	body_edit.text = _quoted_body(message)
	to_edit.grab_focus()


func _on_forward_pressed() -> void:
	if _inbox.is_empty():
		_show_status("Нет письма для пересылки.", true, false)
		return
	var selected := inbox_list.get_selected_items()
	var index := selected[0] if not selected.is_empty() else 0
	if index < 0 or index >= _inbox.size():
		index = 0
	var message: Dictionary = _inbox[index]
	to_edit.text = ""
	var original_subject := str(message.get("subject", ""))
	subject_edit.text = original_subject if original_subject.begins_with("Fwd:") \
		else "Fwd: " + original_subject
	body_edit.text = _quoted_body(message)
	to_edit.grab_focus()


func _on_configure_pressed() -> void:
	configure_mail_requested.emit()


func _quoted_body(message: Dictionary) -> String:
	var lines: Array[String] = []
	lines.append("")
	lines.append("---------- Пересылаемое письмо ----------")
	lines.append("From: " + str(message.get("from", "")))
	lines.append("To: " + str(message.get("to", "")))
	lines.append("Subject: " + str(message.get("subject", "")))
	lines.append("")
	for line in str(message.get("body", "")).split("\n"):
		lines.append("> " + line)
	return "\n".join(lines)


func _refresh_inbox() -> void:
	_inbox = EmailStore.get_inbox_for_device(device)
	inbox_list.clear()
	for message in _inbox:
		var subject := str(message.get("subject", ""))
		var sender := str(message.get("from", ""))
		inbox_list.add_item(sender + "  |  " + subject)

	if _inbox.is_empty():
		preview.text = (
			"Входящих писем нет.\n\n"
			+ "Нажмите Receive, чтобы забрать письма с POP3-сервера."
		)
		return

	inbox_list.select(0)
	_on_inbox_selected(0)


func _on_inbox_selected(index: int) -> void:
	if index < 0 or index >= _inbox.size():
		return
	var message := _inbox[index]
	preview.text = (
		"From: " + str(message.get("from", "")) + "\n"
		+ "To: " + str(message.get("to", "")) + "\n"
		+ "Subject: " + str(message.get("subject", "")) + "\n"
		+ "Date: " + str(message.get("created_at", "")) + "\n\n"
		+ str(message.get("body", ""))
	)


func _show_status(message: String, is_error: bool, success: bool) -> void:
	ConfigStyles.set_status(status_label, message, is_error, success)
