extends Node

# Headless-проверка уровня 3: топология, модули роутера, прокрутка заданий
# и новые типы целей.
# Запуск:
#   godot --headless --path . res://tests/level_3_config_test.tscn

const LEVEL_SCENE := "res://scenes/level_3.tscn"

var _failures: Array[String] = []


func _ready() -> void:
	await _test_level_3()
	_finish()


func _test_level_3() -> void:
	var packed := load(LEVEL_SCENE) as PackedScene
	_expect(packed != null, "Level 3 scene must load.")
	if packed == null:
		return

	var level = packed.instantiate()
	add_child(level)
	await get_tree().process_frame
	await get_tree().process_frame

	_expect(level.devices_by_id.size() == 17, "Level 3 must contain 17 devices.")
	_expect(NetworkSimulator.connections.is_empty(), "Level 3 must start without cables.")

	for router_id in ["router0", "router1", "router2"]:
		var router = level.devices_by_id.get(router_id)
		_expect(router != null, "Missing router: " + router_id)
		if router == null:
			continue
		_expect(not router.config_locked, router_id + " must be configurable.")
		_expect(not router.is_powered_on, router_id + " must start powered off.")
		_expect(
			router.get_interface_names() == [
				"FastEthernet0/0",
				"Ethernet1/0",
				"GigabitEthernet2/0",
				"Serial3/0",
			],
			router_id + " must expose the four installed module ports."
		)

	var switch0 = level.devices_by_id.get("sw0")
	_expect(switch0 != null, "Switch0 must exist.")
	if switch0 != null:
		_expect(switch0.get_interface_names().is_empty(), "Switch0 must start without modules.")
	_expect(level.devices_by_id["pc0"].get_interface_names().is_empty(), "PC0 must start without modules.")
	_expect(level.devices_by_id["server0"].get_interface_names().is_empty(), "Server0 must start without modules.")

	var router0 = level.devices_by_id["router0"]
	var router1 = level.devices_by_id["router1"]
	var router2 = level.devices_by_id["router2"]
	_expect(
		NetworkSimulator._connection_interface_error(
			router0, router1, NetworkSimulator.CableType.FIBER
		).is_empty(),
		"Router-to-router fiber must be allowed even while routers are off."
	)

	var server0 = level.devices_by_id["server0"]
	_expect(not server0.http_service_enabled, "Server0 HTTP must start disabled.")
	_expect(not server0.dhcp_service_enabled, "Server0 DHCP must start disabled.")
	_expect(not server0.dns_service_enabled, "Server0 DNS must start disabled.")

	for icon_id in ["server0", "server1", "server2", "printer0"]:
		var icon_device = level.devices_by_id.get(icon_id)
		_expect(icon_device != null, "Missing server/printer icon device: " + icon_id)
		if icon_device == null:
			continue
		var off_texture: Texture2D = (
			icon_device.texture_server_off
			if icon_device.device_type == "Server"
			else icon_device.texture_printer_off
		)
		_expect(
			off_texture != null and off_texture.get_size().x >= 100.0,
			icon_id + " must use the full-size SVG icon while powered off."
		)
		var off_width: float = icon_device.sprite.texture.get_size().x * icon_device.sprite.scale.x
		_expect(off_width >= 80.0, icon_id + " off icon must be scaled to the device size.")
		var off_modulate: Color = icon_device.sprite.modulate
		_expect(
			is_equal_approx(off_modulate.r, 1.0)
			and is_equal_approx(off_modulate.g, 1.0)
			and is_equal_approx(off_modulate.b, 1.0),
			icon_id + " must stay bright while powered off, like level 2."
		)

		icon_device.set_power(true)
		var on_width: float = icon_device.sprite.texture.get_size().x * icon_device.sprite.scale.x
		_expect(on_width >= 80.0, icon_id + " on icon must be scaled to the device size.")
		icon_device.set_power(false)

	var task_panel = level.get_node("TaskPanel")
	_expect(task_panel.steps_scroll != null, "TaskPanel must have a scroll container.")
	_expect(task_panel.steps_vbox.get_parent() == task_panel.steps_scroll, "Steps must be inside the scroll container.")
	for step_index in range(level.objectives.size()):
		task_panel._reveal_next_step()
	await get_tree().process_frame
	await get_tree().process_frame
	_expect(
		task_panel.steps_vbox.size.y > task_panel.steps_scroll.size.y,
		"All revealed steps must overflow the scroll container."
	)

	var objectives: Dictionary = {}
	for objective in level.objectives:
		if objective is Dictionary:
			objectives[str(objective.get("id", ""))] = objective

	_expect(not level.evaluate_objective(objectives["module_pc0"]), "PC0 module objective must start incomplete.")
	_expect(not level.evaluate_objective(objectives["power_all"]), "Power objective must start incomplete.")
	_expect(
		(objectives["power_all"].get("devices", []) as Array).has("router0"),
		"Power objective must include the configurable routers."
	)

	router0.set_interface_ipv4_config(
		"FastEthernet0/0", "83.16.0.1", "255.255.255.0"
	)
	_expect(
		level.evaluate_objective(objectives["ip_router0_lan"]),
		"Router0 LAN address objective must complete."
	)

	var pc0 = level.devices_by_id["pc0"]
	_expect(bool(pc0.install_module("PT-HOST-NM-1CE").get("ok", false)), "PC0 module install must succeed.")
	_expect(level.evaluate_objective(objectives["module_pc0"]), "PC0 module objective must complete.")

	for slot_index in range(4):
		switch0.install_module_in_slot("PT-SWITCH-NM-1CFE", slot_index)
	_expect(level.evaluate_objective(objectives["module_switch0"]), "Switch0 module count must complete.")
	_expect(
		NetworkSimulator._connection_interface_error(
			router0, switch0, NetworkSimulator.CableType.STRAIGHT
		).is_empty(),
		"Router-to-switch straight cable must be allowed after modules are installed."
	)

	_expect(
		bool(server0.install_module_in_slot("PT-HOST-NM-1CFE", 0).get("ok", false)),
		"Server0 module install must succeed."
	)
	_expect(level.evaluate_objective(objectives["module_server0"]), "Server0 module objective must complete.")

	var ap0 = level.devices_by_id["ap0"]
	_expect(
		bool(ap0.install_module("PT-REPEATER-NM-1CFE").get("ok", false)),
		"AP0 module install must succeed."
	)
	_expect(level.evaluate_objective(objectives["module_ap0"]), "AP0 module objective must complete.")

	server0.set_interface_ipv4_config("FastEthernet0", "83.16.0.2", "255.255.255.0")
	server0.set_ipv4_gateway_dns("83.16.0.1", "12.163.1.2")
	_expect(level.evaluate_objective(objectives["ip_server0"]), "Server0 static IP objective must complete.")

	server0.set_dhcp_config({
		"start_ip": "83.16.0.100",
		"subnet_mask": "255.255.255.0",
		"gateway": "83.16.0.1",
		"dns": "12.163.1.2",
		"max_users": 150,
	})
	server0.set_dhcp_service(true)
	_expect(level.evaluate_objective(objectives["dhcp_server0"]), "Server0 DHCP objective must complete.")

	server0.set_http_service(true, false)
	_expect(level.evaluate_objective(objectives["http_service"]), "Server0 HTTP objective must complete.")
	server0.set_http_file("index.html", "<h1>Корпоративный web-сервер!</h1>")
	_expect(level.evaluate_objective(objectives["http_page"]), "Server0 HTTP page objective must complete.")

	var server2 = level.devices_by_id["server2"]
	server2.set_dns_service(true)
	server2.add_dns_record("www.server.ru", "83.16.0.2")
	_expect(level.evaluate_objective(objectives["dns_www"]), "DNS record objective must complete.")

	var server1 = level.devices_by_id["server1"]
	server1.set_email_config("mail.server.ru", true, true)
	server1.set_email_user("user1", "user1")
	server1.set_email_user("user2", "user2")
	_expect(level.evaluate_objective(objectives["email_config"]), "Email objective must complete.")

	var ap_wireless: WirelessSettings = ap0.get_interface("Port 1").wireless
	ap_wireless.ssid = "OfficeA"
	ap_wireless.authentication_mode = WirelessSettings.AUTH_WPA2_PSK
	ap_wireless.encryption_type = WirelessSettings.ENCRYPTION_AES
	ap_wireless.psk_passphrase = "Cisco12345"
	_expect(level.evaluate_objective(objectives["wifi_ap0"]), "AP0 wireless objective must complete.")

	# Собираем сеть A целиком и проверяем, что DHCP выбирает локальный сервер,
	# а не сервер из другой подсети. Это также проверяет Wi-Fi-соединение.
	var tablet0 = level.devices_by_id["tablet0"]
	var tablet_wireless: WirelessSettings = tablet0.get_interface("Wireless0").wireless
	tablet_wireless.ssid = "OfficeA"
	tablet_wireless.authentication_mode = WirelessSettings.AUTH_WPA2_PSK
	tablet_wireless.encryption_type = WirelessSettings.ENCRYPTION_AES
	tablet_wireless.psk_passphrase = "Cisco12345"
	tablet0.configuration_changed.emit()
	ap0.configuration_changed.emit()

	for powered_device in [pc0, server0, ap0, tablet0]:
		powered_device.set_power(true)
	switch0.set_power(true)
	# Не ждём 10 секунд анимации загрузки в headless-тесте.
	switch0.is_booting = false

	_connect(level, pc0, switch0)
	_connect(level, server0, switch0)
	_connect(level, ap0, switch0)
	await get_tree().process_frame

	NetworkSimulator.refresh_wireless_connections()
	await get_tree().process_frame
	var wireless_connection = NetworkSimulator.find_connection(ap0, tablet0)
	_expect(wireless_connection != null, "AP0 and Tablet0 must create a wireless link.")
	if wireless_connection != null:
		wireless_connection.setup(
			ap0, tablet0, NetworkSimulator.CableType.WIRELESS, 0.0
		)

	pc0.set_interface_ipv4_mode("Ethernet0", NetworkSettings.IPV4_DHCP)
	NetworkSimulator.refresh_dhcp_leases()
	await get_tree().process_frame

	_expect(level.evaluate_objective(objectives["dhcp_leases_a"]), "DHCP leases for network A must complete.")
	var pc0_ip: String = pc0.get_primary_interface().ipv4_address
	var tablet_ip: String = tablet0.get_primary_interface().ipv4_address
	_expect(pc0_ip.begins_with("83.16.0."), "PC0 must receive an address from Server0.")
	_expect(tablet_ip.begins_with("83.16.0."), "Tablet0 must receive an address from Server0.")

	_connect(level, router0, switch0, NetworkSimulator.CableType.STRAIGHT)
	_connect(level, router0, router1, NetworkSimulator.CableType.FIBER)
	_connect(level, router1, router2, NetworkSimulator.CableType.FIBER)
	_connect(level, router0, router2, NetworkSimulator.CableType.FIBER)
	_expect(level.evaluate_objective(objectives["cable_r0_sw0"]), "Router0-Switch0 cable must complete.")
	_expect(level.evaluate_objective(objectives["cable_r0_r1"]), "Router0-Router1 fiber must complete.")
	_expect(level.evaluate_objective(objectives["cable_r1_r2"]), "Router1-Router2 fiber must complete.")
	_expect(level.evaluate_objective(objectives["cable_r0_r2"]), "Router0-Router2 fiber must complete.")

	level.queue_free()
	await get_tree().process_frame


func _connect(
	level: Node,
	a: Device,
	b: Device,
	cable_type: int = NetworkSimulator.CableType.STRAIGHT
) -> Connection:
	var existing = NetworkSimulator.find_connection(a, b)
	if existing != null:
		return existing
	var scene := load("res://scenes/Connection.tscn") as PackedScene
	var connection := scene.instantiate() as Connection
	level.add_child(connection)
	connection.setup(a, b, cable_type)
	NetworkSimulator.add_connection(connection)
	return connection


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _finish() -> void:
	if _failures.is_empty():
		print("PASS: level 3 scaffold")
		get_tree().quit(0)
		return
	for failure in _failures:
		push_error("FAIL: " + failure)
	get_tree().quit(1)
