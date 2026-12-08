extends Node

# Headless-проверка уровня 11: встроенное руководство, свободный выбор
# SSID/пароля и адаптивные подсказки по адресному плану.
# Запуск:
#   godot --headless --path . res://tests/level_11_guide_test.tscn

const LEVEL_SCENE := "res://scenes/level_11.tscn"

var _failures: Array[String] = []


func _ready() -> void:
	await _test_level_11_guide()
	_finish()


func _test_level_11_guide() -> void:
	var packed := load(LEVEL_SCENE) as PackedScene
	_expect(packed != null, "Level 11 scene must load.")
	if packed == null:
		return

	var level = packed.instantiate()
	add_child(level)
	await get_tree().process_frame
	await get_tree().process_frame

	var task_panel = level.get_node_or_null("TaskPanel")
	_expect(task_panel != null, "Level 11 must contain a TaskPanel.")
	if task_panel == null:
		level.queue_free()
		return

	_expect(not level.level_guide.is_empty(), "Level 11 must load its guide from JSON.")
	_expect(task_panel.guide_button.visible, "The guide button must be visible on level 11.")
	_expect(task_panel.guide_overlay.visible, "The guide must open automatically at level start.")
	var guide_text: String = task_panel.guide_text.text
	_expect(guide_text.contains("Адресный план"), "The guide must contain the address plan.")
	_expect(guide_text.contains("83.16.0.0/24"), "The guide must show network A.")
	_expect(guide_text.contains("195.16.13.0/24"), "The guide must show network B.")
	_expect(guide_text.contains("12.163.1.0/24"), "The guide must show network C.")
	_expect(guide_text.contains("Свобода выбора"), "The guide must explain free SSID/password choice.")

	task_panel.guide_close_button.pressed.emit()
	_expect(not task_panel.guide_overlay.visible, "The guide must close by button.")
	task_panel.guide_button.pressed.emit()
	_expect(task_panel.guide_overlay.visible, "The guide must reopen while the level is running.")
	task_panel.guide_close_button.pressed.emit()

	# Панель задания: сворачивание и сброс перетаскивания.
	_expect(task_panel.content.visible, "The task card content must be visible initially.")
	task_panel.collapse_button.pressed.emit()
	_expect(
		task_panel._collapsed and not task_panel.content.visible,
		"The collapse button must hide the task card content."
	)
	_expect(
		task_panel.collapse_button.text == "▸",
		"The collapse button must switch to the expand icon."
	)
	task_panel.collapse_button.pressed.emit()
	_expect(
		not task_panel._collapsed and task_panel.content.visible,
		"The collapse button must show the task card content again."
	)
	task_panel._dragging = true
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	task_panel._input(release)
	_expect(
		not task_panel._dragging,
		"Releasing the mouse outside the header must stop task card dragging."
	)

	# Прозрачная область подсказки не должна перехватывать клики по карточке.
	for path in [
		"HintWidget/VBox",
		"HintWidget/VBox/Header",
		"HintWidget/VBox/HintPanel/Margin",
	]:
		var hint_node := task_panel.get_node_or_null(path)
		_expect(hint_node != null, "Missing hint widget node: " + path)
		if hint_node != null:
			_expect(
				hint_node.mouse_filter == Control.MOUSE_FILTER_IGNORE,
				"Hint widget spacer must ignore mouse input: " + path
			)

	# Клик по устройству под карточкой задания не должен открывать устройство.
	# В headless-режиме Godot не обновляет gui_get_hovered_control(), поэтому
	# подставляем тестовую обёртку с тем же обработчиком, но с имитацией
	# курсора над интерфейсом.
	var guard_device = load("res://scenes/Device.tscn").instantiate()
	guard_device.set_script(load("res://tests/device_gui_click_guard.gd"))
	add_child(guard_device)
	await get_tree().process_frame
	var guarded_clicks := [0]
	guard_device.device_clicked.connect(func(_device): guarded_clicks[0] += 1)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	guard_device._on_click_area_input_event(null, click, 0)
	_expect(
		guarded_clicks[0] == 0,
		"A device must not react to a click that landed on the interface."
	)
	guard_device.queue_free()

	var objectives: Dictionary = {}
	for objective in level.objectives:
		if objective is Dictionary:
			objectives[str(objective.get("id", ""))] = objective
	for required_id in [
		"wifi_ap0", "wifi_tablet0", "wifi_ap1", "wifi_laptop0",
		"ip_router0_lan", "dhcp_server0",
	]:
		_expect(objectives.has(required_id), "Missing level 11 objective: " + required_id)

	var ap0 = level.devices_by_id["ap0"]
	var tablet0 = level.devices_by_id["tablet0"]
	var ap1 = level.devices_by_id["ap1"]
	var laptop0 = level.devices_by_id["laptop0"]

	var tablet_step_before: String = level.get_step_text(objectives["wifi_tablet0"])
	_expect(
		tablet_step_before.contains("AP0"),
		"The Tablet0 step must first send the player to AP0."
	)

	ap0.set_interface_wireless_settings("Port 1", {
		"ssid": "MyHomeNet",
		"authentication_mode": WirelessSettings.AUTH_WPA2_PSK,
		"encryption_type": WirelessSettings.ENCRYPTION_AES,
		"psk_passphrase": "MySecret42",
	})
	_expect(
		level.evaluate_objective(objectives["wifi_ap0"]),
		"AP0 must accept a player-chosen SSID and password."
	)

	var tablet_step_after: String = level.get_step_text(objectives["wifi_tablet0"])
	_expect(
		tablet_step_after.contains("MyHomeNet") and tablet_step_after.contains("MySecret42"),
		"The Tablet0 step must show the SSID and password chosen on AP0."
	)

	tablet0.set_interface_wireless_settings("Wireless0", {
		"ssid": "WrongNet",
		"authentication_mode": WirelessSettings.AUTH_WPA2_PSK,
		"encryption_type": WirelessSettings.ENCRYPTION_AES,
		"psk_passphrase": "MySecret42",
	})
	_expect(
		not level.evaluate_objective(objectives["wifi_tablet0"]),
		"Tablet0 must not complete with a different SSID."
	)
	tablet0.set_interface_wireless_settings("Wireless0", {
		"ssid": "MyHomeNet",
		"authentication_mode": WirelessSettings.AUTH_WPA2_PSK,
		"encryption_type": WirelessSettings.ENCRYPTION_AES,
		"psk_passphrase": "MySecret42",
	})
	_expect(
		level.evaluate_objective(objectives["wifi_tablet0"]),
		"Tablet0 must complete with the same SSID and password as AP0."
	)

	ap1.set_interface_wireless_settings("Port 1", {
		"ssid": "MyHomeNet",
		"authentication_mode": WirelessSettings.AUTH_WPA2_PSK,
		"encryption_type": WirelessSettings.ENCRYPTION_AES,
		"psk_passphrase": "AnotherPass42",
	})
	_expect(
		not level.evaluate_objective(objectives["wifi_ap1"]),
		"Network B must reject the SSID already used in network A."
	)
	ap1.set_interface_wireless_settings("Port 1", {
		"ssid": "MyOtherNet",
		"authentication_mode": WirelessSettings.AUTH_WPA2_PSK,
		"encryption_type": WirelessSettings.ENCRYPTION_AES,
		"psk_passphrase": "AnotherPass42",
	})
	_expect(
		level.evaluate_objective(objectives["wifi_ap1"]),
		"Network B must accept a distinct player-chosen SSID."
	)
	laptop0.set_interface_wireless_settings("Wireless0", {
		"ssid": "MyOtherNet",
		"authentication_mode": WirelessSettings.AUTH_WPA2_PSK,
		"encryption_type": WirelessSettings.ENCRYPTION_AES,
		"psk_passphrase": "AnotherPass42",
	})
	_expect(
		level.evaluate_objective(objectives["wifi_laptop0"]),
		"Laptop0 must complete with the credentials chosen on AP1."
	)

	var router0 = level.devices_by_id["router0"]
	router0.set_interface_ipv4_config(
		"FastEthernet0/0", "195.16.13.1", "255.255.255.0"
	)
	_expect(
		not level.evaluate_objective(objectives["ip_router0_lan"]),
		"Router0 must stay incomplete with a network B address."
	)
	var router_step: String = level.get_step_text(objectives["ip_router0_lan"])
	_expect(
		router_step.contains("195.16.13.1") and router_step.contains("сеть B"),
		"The Router0 step must explain that the current address belongs to network B."
	)
	var router_hint: Dictionary = level._hint_for_static_ip(objectives["ip_router0_lan"])
	var router_hint_text := str(router_hint.get("text", ""))
	_expect(
		router_hint_text.contains("195.16.13.1")
			and router_hint_text.contains("сеть B")
			and router_hint_text.contains("83.16.0.1"),
		"The static IP hint must adapt to the wrongly assigned network."
	)

	var server0 = level.devices_by_id["server0"]
	server0.set_dhcp_config({
		"start_ip": "195.16.13.100",
		"subnet_mask": "255.255.255.0",
		"gateway": "83.16.0.1",
		"dns": "12.163.1.2",
		"max_users": 150,
	})
	server0.set_dhcp_service(true)
	var dhcp_hint: Dictionary = level._hint_for_dhcp_config(objectives["dhcp_server0"])
	var dhcp_hint_text := str(dhcp_hint.get("text", ""))
	_expect(
		dhcp_hint_text.contains("195.16.13.100")
			and dhcp_hint_text.contains("сеть B")
			and dhcp_hint_text.contains("83.16.0.100"),
		"The DHCP hint must adapt to a pool taken from another network."
	)

	var pc0 = level.devices_by_id["pc0"]
	pc0.set_interface_ipv4_config("Ethernet0", "195.16.13.10", "255.255.255.0")
	level._ping_results["pc0|83.16.0.2"] = false
	var ping_hint: Dictionary = level._hint_for_ping(objectives["ping_pc0_server0"])
	var ping_hint_text := str(ping_hint.get("text", ""))
	_expect(
		ping_hint_text.contains("195.16.13.10")
			and ping_hint_text.contains("сеть B")
			and ping_hint_text.contains("сеть A"),
		"The ping hint must compare the client address with its own network."
	)

	level.queue_free()
	await get_tree().process_frame


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _finish() -> void:
	if _failures.is_empty():
		print("PASS: level 11 guide and adaptive hints")
		get_tree().quit(0)
		return
	for failure in _failures:
		push_error("FAIL: " + failure)
	get_tree().quit(1)
