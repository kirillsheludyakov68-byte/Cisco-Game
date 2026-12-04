extends Node

# Headless-проверка приложений Configure Mail и Email на рабочем столе.
# Запуск:
#   godot --headless --path . res://tests/desktop_mail_ui_test.tscn

const DEVICE_SCENE := "res://scenes/Device.tscn"
const DESKTOP_SCENE := "res://scenes/DesktopPage.tscn"

var _failures: Array[String] = []


func _ready() -> void:
	await _test_mail_ui()
	_finish()


func _test_mail_ui() -> void:
	NetworkSimulator.clear()
	EmailStore.reset()

	_expect(
		not DesktopAppCatalog.get_app("configure_mail").is_empty(),
		"Configure Mail must be registered in the desktop app catalog."
	)
	_expect(
		DesktopAppCatalog.get_scene("configure_mail") != null,
		"Configure Mail scene must load."
	)

	var pc := load(DEVICE_SCENE).instantiate() as Device
	pc.device_name = "PC-UI"
	pc.device_type = "PC"
	add_child(pc)
	await get_tree().process_frame

	var desktop := load(DESKTOP_SCENE).instantiate() as DesktopPage
	add_child(desktop)
	await get_tree().process_frame
	desktop.setup(pc)
	await get_tree().process_frame

	_expect(
		DesktopAppCatalog.get_scene("command_prompt") != null,
		"Command Prompt scene must load."
	)
	desktop.open_app("command_prompt")
	await _wait_frames(2)
	var prompt := desktop.get_app_content("command_prompt")
	_expect(prompt is CommandPromptWindow, "Command Prompt window must open.")
	if prompt is CommandPromptWindow:
		prompt._print_help()
		await get_tree().process_frame
		_expect(
			prompt.output.get_parsed_text().contains("ICMP"),
			"Ping help must mention the ICMP simulation."
		)
		prompt._append_ping_report({
			"success": true,
			"count": 5,
			"received": 4,
			"lost": 1,
			"summary": ".!!!!",
			"forward_route": {"success": true},
			"reply_route": {"success": true},
			"ttl": 126,
			"rtt_ms": 12,
			"arp_miss": true,
			"error_msg": "",
		}, "10.0.0.2")
		var report: String = prompt.output.get_parsed_text()
		_expect(report.contains(".!!!!"), "Ping report must show the Cisco-style dots.")
		_expect(
			report.contains("Lost = 1 (20% loss)"),
			"Ping report must show packet loss statistics."
		)

	desktop.open_app("configure_mail")
	await _wait_frames(2)
	var configure := desktop.get_app_content("configure_mail")
	_expect(configure is ConfigureMailWindow, "Configure Mail window must open.")
	if configure is ConfigureMailWindow:
		configure._fields["name"].text = "PC-UI"
		configure._fields["address"].text = "user1@mail.server.ru"
		configure._fields["incoming_server"].text = "mail.server.ru"
		configure._fields["outgoing_server"].text = "mail.server.ru"
		configure._fields["login"].text = "user1"
		configure._fields["password"].text = "user1"
		configure._on_save_pressed()
		await get_tree().process_frame
		_expect(
			pc.email_address == "user1@mail.server.ru",
			"Configure Mail must save the device profile."
		)
		_expect(
			configure._status_label.text.contains("сохранён"),
			"Configure Mail must report a successful save."
		)

	desktop.open_app("email")
	await _wait_frames(2)
	var mail := desktop.get_app_content("email")
	_expect(mail is EmailWindow, "Email window must open.")
	if not (mail is EmailWindow):
		return

	_expect(
		mail.from_edit.text == "user1@mail.server.ru",
		"Email From field must use the device profile."
	)
	pc.email_local_messages.append({
		"id": 1,
		"from": "user2@mail.server.ru",
		"to": "user1@mail.server.ru",
		"subject": "Тестовое письмо",
		"body": "Проверка интерфейса",
		"created_at": "2026-01-01 12:00:00",
	})
	mail._refresh_inbox()
	await get_tree().process_frame
	_expect(mail.inbox_list.item_count == 1, "Email inbox must show local messages.")
	_expect(
		mail.inbox_list.get_item_text(0).contains("user2@mail.server.ru"),
		"Email inbox must show the sender address."
	)

	mail._on_reply_pressed()
	_expect(mail.to_edit.text == "user2@mail.server.ru", "Reply must address the sender.")
	_expect(mail.subject_edit.text.begins_with("Re:"), "Reply must add the Re prefix.")
	mail._on_forward_pressed()
	_expect(mail.subject_edit.text.begins_with("Fwd:"), "Forward must add the Fwd prefix.")

	mail._on_delete_pressed()
	await get_tree().process_frame
	_expect(mail.inbox_list.item_count == 0, "Delete must remove the selected local message.")
	_expect(pc.email_local_messages.is_empty(), "Delete must update the device inbox.")

	var configure_signal := [false]
	mail.configure_mail_requested.connect(func(): configure_signal[0] = true)
	mail.configure_button.pressed.emit()
	_expect(configure_signal[0], "Configure Mail button must emit its request signal.")

	if configure is ConfigureMailWindow:
		configure._fields["address"].text = "user9@mail.server.ru"
		configure._fields["login"].text = "user9"
		configure._on_save_pressed()
		await get_tree().process_frame
		_expect(
			pc.email_address == "user9@mail.server.ru",
			"Configure Mail must update an existing profile."
		)
		_expect(
			mail.from_edit.text == "user9@mail.server.ru",
			"Open Email window must react to profile changes."
		)

	desktop.queue_free()
	pc.queue_free()
	await _wait_frames(2)


func _wait_frames(count: int) -> void:
	for _i in range(count):
		await get_tree().process_frame


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _finish() -> void:
	if _failures.is_empty():
		print("PASS: desktop mail UI")
		get_tree().quit(0)
		return
	for failure in _failures:
		push_error("FAIL: " + failure)
	get_tree().quit(1)
