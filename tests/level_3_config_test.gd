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
	_expect(
		NetworkSimulator.connections.size() == 15,
		"Level 3 must start with 15 pre-wired cables between wired devices."
	)

	var cable_panel = level.get_node_or_null("CablePanel")
	_expect(cable_panel != null, "Level 3 must expose the cable panel.")
	if cable_panel != null:
		var wireless_button: Button = cable_panel.get_cable_button(
			NetworkSimulator.CableType.WIRELESS
		)
		_expect(wireless_button != null, "Wireless cable data must stay registered.")
		if wireless_button != null:
			_expect(
				not wireless_button.visible,
				"Wireless cable must be hidden from the selection panel."
			)
		var straight_button: Button = cable_panel.get_cable_button(
			NetworkSimulator.CableType.STRAIGHT
		)
		_expect(
			straight_button != null and straight_button.visible,
			"Straight cable must stay visible in the cable panel."
		)
	for pair in [
		["router0", "sw0"],
		["sw0", "server0"],
		["sw0", "pc0"],
		["sw0", "ap0"],
		["router1", "sw1"],
		["sw1", "server1"],
		["sw1", "pc1"],
		["sw1", "ap1"],
		["router2", "sw2"],
		["sw2", "server2"],
		["sw2", "pc2"],
		["sw2", "printer0"],
		["router0", "router1"],
		["router1", "router2"],
		["router0", "router2"],
	]:
		_expect(
			NetworkSimulator.find_connection(
				level.devices_by_id[pair[0]], level.devices_by_id[pair[1]]
			) != null,
			"Level 3 must pre-connect %s and %s." % [pair[0], pair[1]]
		)
	_expect(
		NetworkSimulator.find_connection(
			level.devices_by_id["tablet0"], level.devices_by_id["ap0"]
		) == null,
		"Tablet0 must stay disconnected until the player creates the Wi-Fi link."
	)
	_expect(
		NetworkSimulator.find_connection(
			level.devices_by_id["laptop0"], level.devices_by_id["ap1"]
		) == null,
		"Laptop0 must stay disconnected until the player creates the Wi-Fi link."
	)

	for device_id in level.devices_by_id:
		var initial_device = level.devices_by_id[device_id]
		_expect(
			initial_device.is_powered_on,
			"Level 3 device %s must start powered on." % device_id
		)
		_expect(
			not initial_device.is_booting,
			"Level 3 device %s must start ready, without a boot delay." % device_id
		)

	for router_id in ["router0", "router1", "router2"]:
		var router = level.devices_by_id.get(router_id)
		_expect(router != null, "Missing router: " + router_id)
		if router == null:
			continue
		_expect(not router.config_locked, router_id + " must be configurable.")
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
		var switch0_modules: Array = switch0.get_installed_switch_modules().values()
		_expect(
			switch0_modules.count("PT-SWITCH-NM-1CFE") == 4,
			"Switch0 must start with four PT-SWITCH-NM-1CFE modules."
		)
		_expect(
			switch0.get_interface_names().size() == 4,
			"Switch0 must expose four ready Ethernet ports."
		)
	_expect(
		level.devices_by_id["pc0"].installed_module == "PT-HOST-NM-1CE",
		"PC0 must start with its Ethernet module installed."
	)
	_expect(
		level.devices_by_id["server0"].installed_server_modules.get(0, "") == "PT-HOST-NM-1CFE",
		"Server0 must start with its FastEthernet module installed."
	)
	_expect(
		level.devices_by_id["ap0"].installed_module == "PT-REPEATER-NM-1CFE",
		"AP0 must start with its repeater module installed."
	)
	_expect(
		level.devices_by_id["laptop0"].installed_module == "WPC300N",
		"Laptop0 must start with its Wi-Fi module installed."
	)
	_expect(
		level.devices_by_id["printer0"].installed_module == "PT-HOST-NM-1CFE",
		"Printer0 must start with its FastEthernet module installed."
	)
	for pc_id in ["pc1", "pc2"]:
		_expect(
			level.devices_by_id[pc_id].installed_module == "PT-HOST-NM-1CE",
			pc_id + " must start with its Ethernet module installed."
		)
	for server_id in ["server1", "server2"]:
		_expect(
			level.devices_by_id[server_id].installed_server_modules.get(0, "") == "PT-HOST-NM-1CFE",
			server_id + " must start with its FastEthernet module installed."
		)
	for ap_id in ["ap1"]:
		_expect(
			level.devices_by_id[ap_id].installed_module == "PT-REPEATER-NM-1CFE",
			ap_id + " must start with its repeater module installed."
		)
	for switch_id in ["sw1", "sw2"]:
		var switch_device = level.devices_by_id[switch_id]
		_expect(
			switch_device.get_installed_switch_modules().values().count("PT-SWITCH-NM-1CFE") == 4,
			switch_id + " must start with four PT-SWITCH-NM-1CFE modules."
		)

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
		var initial_power: bool = bool(icon_device.is_powered_on)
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
		icon_device.set_power(initial_power)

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
			_expect(
				str(objective.get("type", "")) not in ["module", "module_count", "power_all"],
				"Level 3 must not contain a redundant module or power objective."
			)

	router0.set_interface_ipv4_config(
		"FastEthernet0/0", "83.16.0.1", "255.255.255.0"
	)
	_expect(
		level.evaluate_objective(objectives["ip_router0_lan"]),
		"Router0 LAN address objective must complete."
	)

	var pc0 = level.devices_by_id["pc0"]
	_expect(
		NetworkSimulator._connection_interface_error(
			router0, switch0, NetworkSimulator.CableType.STRAIGHT
		).is_empty(),
		"Router-to-switch straight cable must be allowed with preinstalled modules."
	)

	var ap0 = level.devices_by_id["ap0"]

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

	# Кнопки On/Off для HTTP и HTTPS должны менять именно свой протокол:
	# HTTP On не должен выключать HTTPS, а HTTPS Off не должен включать HTTP.
	var services_page := ServerServicesPage.new()
	add_child(services_page)
	server0.set_http_service(false, false)
	server0.set_http_service(false, true)
	services_page.setup(server0)

	services_page._toggle_pairs["http"]["on"].button_pressed = true
	_expect(server0.http_service_enabled, "HTTP On must enable HTTP.")
	_expect(not server0.https_service_enabled, "HTTP On must not change HTTPS.")
	_expect(
		level.evaluate_objective(objectives["http_service"]),
		"HTTP objective must complete after HTTP On."
	)
	services_page._toggle_pairs["http"]["off"].button_pressed = true
	_expect(not server0.http_service_enabled, "HTTP Off must disable HTTP.")
	_expect(
		not level.evaluate_objective(objectives["http_service"]),
		"HTTP objective must be incomplete after HTTP Off."
	)

	services_page._toggle_pairs["https"]["on"].button_pressed = true
	_expect(server0.https_service_enabled, "HTTPS On must enable HTTPS.")
	_expect(not server0.http_service_enabled, "HTTPS On must not change HTTP.")
	_expect(
		level.evaluate_objective(objectives["https_service"]),
		"HTTPS objective must complete after HTTPS On."
	)
	services_page._toggle_pairs["https"]["off"].button_pressed = true
	_expect(not server0.https_service_enabled, "HTTPS Off must disable HTTPS.")
	_expect(
		not level.evaluate_objective(objectives["https_service"]),
		"HTTPS objective must be incomplete after HTTPS Off."
	)
	services_page.queue_free()

	server0.set_http_service(true, false)
	_expect(level.evaluate_objective(objectives["http_service"]), "Server0 HTTP objective must complete.")
	server0.set_http_file("index.html", "<h1>Корпоративный web-сервер!</h1>")
	_expect(level.evaluate_objective(objectives["http_page"]), "Server0 HTTP page objective must complete.")
	_expect(
		not level.evaluate_objective(objectives["web_cross_network"]),
		"Cross-network website objective must start incomplete."
	)

	var server2 = level.devices_by_id["server2"]
	server2.set_dns_service(true)
	server2.add_dns_record("www.server.ru", "83.16.0.2")
	_expect(level.evaluate_objective(objectives["dns_www"]), "DNS record objective must complete.")

	var server1 = level.devices_by_id["server1"]
	server1.set_email_config("mail.server.ru", true, true)
	server1.set_email_user("user1", "user1")
	server1.set_email_user("user2", "user2")
	_expect(level.evaluate_objective(objectives["email_config"]), "Email objective must complete.")

	# Межсетевая маршрутизация: транзитные адреса и RIP.
	router0.set_interface_ipv4_config("GigabitEthernet2/0", "10.0.0.1", "255.255.255.0")
	router1.set_interface_ipv4_config("GigabitEthernet2/0", "10.0.0.2", "255.255.255.0")
	router2.set_interface_ipv4_config("GigabitEthernet2/0", "10.0.0.3", "255.255.255.0")
	_expect(
		level.evaluate_objective(objectives["ip_router0_transit"]),
		"Router0 transit address objective must complete."
	)
	_expect(
		level.evaluate_objective(objectives["ip_router1_transit"]),
		"Router1 transit address objective must complete."
	)
	_expect(
		level.evaluate_objective(objectives["ip_router2_transit"]),
		"Router2 transit address objective must complete."
	)

	for router in [router0, router1, router2]:
		router.set_rip_enabled(true)
	router0.add_rip_network("83.16.0.0")
	router0.add_rip_network("10.0.0.0")
	router1.add_rip_network("195.16.13.0")
	router1.add_rip_network("10.0.0.0")
	router2.add_rip_network("12.163.1.0")
	router2.add_rip_network("10.0.0.0")
	_expect(level.evaluate_objective(objectives["rip_router0"]), "Router0 RIP objective must complete.")
	_expect(level.evaluate_objective(objectives["rip_router1"]), "Router1 RIP objective must complete.")
	_expect(level.evaluate_objective(objectives["rip_router2"]), "Router2 RIP objective must complete.")

	# Почтовые профили и проверка цели email_exchange.
	var laptop0 = level.devices_by_id["laptop0"]
	_expect(
		pc0.set_email_client_profile(
			"PC0",
			"user1@mail.server.ru",
			"mail.server.ru",
			"mail.server.ru",
			"user1",
			"user1"
		),
		"PC0 email profile must be accepted."
	)
	_expect(
		laptop0.set_email_client_profile(
			"Laptop0",
			"user2@mail.server.ru",
			"mail.server.ru",
			"mail.server.ru",
			"user2",
			"user2"
		),
		"Laptop0 email profile must be accepted."
	)
	_expect(
		level.evaluate_objective(objectives["email_profile_pc0"]),
		"PC0 email profile objective must complete."
	)
	_expect(
		level.evaluate_objective(objectives["email_profile_laptop0"]),
		"Laptop0 email profile objective must complete."
	)
	_expect(
		not level.evaluate_objective(objectives["email_exchange"]),
		"Email exchange objective must start incomplete."
	)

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
	_expect(
		pc0.network_settings.ipv4_mode == NetworkSettings.IPV4_DHCP,
		"DHCP selected on a port must also update the global IPv4 mode."
	)

	# Страница Config → Settings должна показывать ту же аренду и тот же
	# режим, что и страница порта, а переключатель DHCP/Static должен
	# менять режим выбранного интерфейса.
	var settings_page = load("res://scenes/GlobalSettingsPage.tscn").instantiate()
	add_child(settings_page)
	settings_page.setup(pc0)
	await get_tree().process_frame
	var settings_address: LineEdit = settings_page.get_node(
		"Root/VBox/BodyScroll/Body/Fields/IPv4AddressEdit"
	)
	_expect(
		settings_address.text == pc0_ip,
		"Global Settings must display the DHCP lease assigned to the port."
	)
	_expect(
		settings_page.ipv4_block.get_mode() == NetworkSettings.IPV4_DHCP,
		"Global Settings must show DHCP for the selected interface."
	)

	settings_page._on_ipv4_mode_selected(NetworkSettings.IPV4_STATIC)
	_expect(
		pc0.get_primary_interface().ipv4_mode == NetworkSettings.IPV4_STATIC,
		"Global Settings must switch the selected interface to Static."
	)
	_expect(
		pc0.network_settings.ipv4_mode == NetworkSettings.IPV4_STATIC,
		"Global Settings must update the device-wide IPv4 mode."
	)

	settings_page._on_ipv4_mode_selected(NetworkSettings.IPV4_DHCP)
	NetworkSimulator.refresh_dhcp_leases()
	_expect(
		pc0.get_primary_interface().ipv4_mode == NetworkSettings.IPV4_DHCP,
		"Global Settings must switch the selected interface back to DHCP."
	)
	_expect(
		settings_address.text == pc0_ip,
		"Global Settings must keep showing the DHCP lease after switching back."
	)
	settings_page.queue_free()
	await get_tree().process_frame

	_connect(level, router0, switch0, NetworkSimulator.CableType.STRAIGHT)
	_connect(level, router0, router1, NetworkSimulator.CableType.FIBER)
	_connect(level, router1, router2, NetworkSimulator.CableType.FIBER)
	_connect(level, router0, router2, NetworkSimulator.CableType.FIBER)
	_expect(
		not objectives.has("cable_r0_sw0")
			and not objectives.has("cable_r0_r1")
			and not objectives.has("cable_sw0_pc0"),
		"Wired cable objectives must be removed because those links start pre-connected."
	)

	# Полная межсетевая доставка: три маршрутизатора, DNS в сети C,
	# почтовый сервер в сети B, отправитель в сети A.
	var switch1 = level.devices_by_id["sw1"]
	var switch2 = level.devices_by_id["sw2"]
	var pc2 = level.devices_by_id["pc2"]
	var pc1 = level.devices_by_id["pc1"]
	_expect(not switch1.get_interface_names().is_empty(), "Switch1 must have ready ports.")
	_expect(not switch2.get_interface_names().is_empty(), "Switch2 must have ready ports.")
	await get_tree().process_frame

	router1.set_interface_ipv4_config("FastEthernet0/0", "195.16.13.1", "255.255.255.0")
	router2.set_interface_ipv4_config("FastEthernet0/0", "12.163.1.1", "255.255.255.0")

	var server1_interface: DeviceInterface = server1.get_primary_interface()
	var server2_interface: DeviceInterface = server2.get_primary_interface()
	_expect(server1_interface != null, "Server1 must have an Ethernet interface.")
	_expect(server2_interface != null, "Server2 must have an Ethernet interface.")
	if server1_interface != null:
		server1.set_interface_ipv4_config(
			server1_interface.interface_name, "195.16.13.2", "255.255.255.0"
		)
		server1.set_ipv4_gateway_dns("195.16.13.1", "12.163.1.2")
		server1.set_dhcp_config({
			"start_ip": "195.16.13.100",
			"subnet_mask": "255.255.255.0",
			"gateway": "195.16.13.1",
			"dns": "12.163.1.2",
			"max_users": 150,
		})
		server1.set_dhcp_service(true)
	if server2_interface != null:
		server2.set_interface_ipv4_config(
			server2_interface.interface_name, "12.163.1.2", "255.255.255.0"
		)
		server2.set_ipv4_gateway_dns("12.163.1.1", "12.163.1.2")
	server2.set_dns_service(true)
	server2.add_dns_record("mail.server.ru", "195.16.13.2")
	server2.add_dns_record("www.server.ru", "83.16.0.2")

	var pc2_interface: DeviceInterface = pc2.get_primary_interface()
	_expect(pc2_interface != null, "PC2 must have an Ethernet interface.")
	if pc2_interface != null:
		pc2.set_interface_ipv4_config(
			pc2_interface.interface_name, "12.163.1.10", "255.255.255.0"
		)
		pc2.set_ipv4_gateway_dns("12.163.1.1", "12.163.1.2")

	# Laptop0 подключён к AP1 по Wi-Fi, поэтому получает адрес через
	# беспроводной интерфейс, а не через отдельный Ethernet-модуль.
	var ap1 = level.devices_by_id["ap1"]
	var ap1_wireless: WirelessSettings = ap1.get_interface("Port 1").wireless
	ap1_wireless.ssid = "OfficeB"
	ap1_wireless.authentication_mode = WirelessSettings.AUTH_WPA2_PSK
	ap1_wireless.encryption_type = WirelessSettings.ENCRYPTION_AES
	ap1_wireless.psk_passphrase = "Cisco12345"
	_expect(level.evaluate_objective(objectives["wifi_ap1"]), "AP1 wireless objective must complete.")

	var laptop_wireless: WirelessSettings = laptop0.get_interface("Wireless0").wireless
	laptop_wireless.ssid = "OfficeB"
	laptop_wireless.authentication_mode = WirelessSettings.AUTH_WPA2_PSK
	laptop_wireless.encryption_type = WirelessSettings.ENCRYPTION_AES
	laptop_wireless.psk_passphrase = "Cisco12345"
	_expect(
		level.evaluate_objective(objectives["wifi_laptop0"]),
		"Laptop0 wireless objective must complete."
	)
	laptop0.configuration_changed.emit()
	ap1.configuration_changed.emit()
	await get_tree().process_frame
	NetworkSimulator.refresh_wireless_connections()
	await get_tree().process_frame
	var laptop_link = NetworkSimulator.find_connection(ap1, laptop0)
	_expect(laptop_link != null, "AP1 and Laptop0 must create a wireless link.")
	if laptop_link != null:
		laptop_link.setup(ap1, laptop0, NetworkSimulator.CableType.WIRELESS, 0.0)
	_expect(level.evaluate_objective(objectives["wifi_link_b"]), "Laptop0 Wi-Fi link objective must complete.")

	var laptop_interface: DeviceInterface = laptop0.get_primary_interface()
	_expect(laptop_interface != null, "Laptop0 must have a wireless interface.")
	if laptop_interface != null:
		_expect(
			laptop_interface.interface_kind == "wireless",
			"Laptop0 primary interface must be wireless."
		)
		laptop0.set_interface_ipv4_mode(laptop_interface.interface_name, NetworkSettings.IPV4_DHCP)
	pc1.set_interface_ipv4_mode("Ethernet0", NetworkSettings.IPV4_DHCP)
	NetworkSimulator.refresh_dhcp_leases()
	await get_tree().process_frame
	_expect(level.evaluate_objective(objectives["dhcp_leases_b"]), "DHCP leases for network B must complete.")
	if laptop_interface != null:
		_expect(
			laptop_interface.ipv4_address.begins_with("195.16.13."),
			"Laptop0 must receive an address from Server1 over Wi-Fi."
		)
	var pc1_interface: DeviceInterface = pc1.get_primary_interface()
	_expect(pc1_interface != null, "PC1 must have an Ethernet interface.")
	if pc1_interface != null:
		_expect(
			pc1_interface.ipv4_address.begins_with("195.16.13."),
			"PC1 must receive an address from Server1."
		)

	var cross_network_ping := NetworkSimulator.calculate_ping_route(pc0, "195.16.13.2")
	_expect(
		bool(cross_network_ping.get("success", false)),
		"PC0 must ping Server1 through three routers: "
			+ str(cross_network_ping.get("error_msg", ""))
	)
	level._on_ping_checked(pc0, "195.16.13.2", true)
	_expect(
		level.evaluate_objective(objectives["ping_pc0_server1"]),
		"Cross-network ping objective must complete."
	)

	# Сайт, размещённый на Server0 в сети A, должен открываться из сети C
	# по DNS-имени www.server.ru и по IP-адресу.
	var browser := SimWebRequestHandler.new()
	browser.device = pc2
	var page_by_name: Dictionary = browser.fetch("http://www.server.ru/index.html")
	_expect(
		bool(page_by_name.get("ok", false)),
		"PC2 must open www.server.ru across networks: " + str(page_by_name.get("text", ""))
	)
	_expect(
		str(page_by_name.get("text", "")).contains("Корпоративный web-сервер!"),
		"Cross-network browser must show the Server0 page content."
	)
	var page_by_ip: Dictionary = browser.fetch("http://83.16.0.2/index.html")
	_expect(
		bool(page_by_ip.get("ok", false)),
		"PC2 must open Server0 by IP across networks: " + str(page_by_ip.get("text", ""))
	)
	_expect(
		level.evaluate_objective(objectives["web_cross_network"]),
		"Cross-network website objective must complete after a successful browser request."
	)

	var sent := EmailStore.send_from_device(
		pc0,
		"user1@mail.server.ru",
		"user2@mail.server.ru",
		"Привет из сети A",
		"Проверка почты между сетями"
	)
	_expect(
		bool(sent.get("ok", false)),
		"SMTP send across three networks must succeed: " + str(sent.get("reason", ""))
	)
	var received := EmailStore.receive_from_device(laptop0)
	_expect(
		bool(received.get("ok", false)),
		"POP3 receive across three networks must succeed: " + str(received.get("reason", ""))
	)
	_expect(
		int(received.get("count", 0)) == 1,
		"POP3 must fetch one message on Laptop0."
	)
	_expect(
		level.evaluate_objective(objectives["email_exchange"]),
		"Email exchange objective must complete after real SMTP/POP3 delivery."
	)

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
