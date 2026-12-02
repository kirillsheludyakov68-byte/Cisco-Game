extends Node

# Headless-проверка межсетевой маршрутизации, DNS, SMTP и POP3.
# Запуск:
#   godot --headless --path . res://tests/routing_email_test.tscn

const DEVICE_SCENE := "res://scenes/Device.tscn"
const CONNECTION_SCENE := "res://scenes/Connection.tscn"

var _failures: Array[String] = []


func _ready() -> void:
	await _test_routing_and_email()
	_finish()


func _test_routing_and_email() -> void:
	NetworkSimulator.clear()
	EmailStore.reset()

	var pc_a := await _make_host("PC-A", "PC")
	var switch_a := await _make_device("Switch-A", "Switch")
	var router_a := await _make_router("Router-A")
	var router_b := await _make_router("Router-B")
	var switch_b := await _make_device("Switch-B", "Switch")
	var pc_b := await _make_host("PC-B", "PC")
	var server := await _make_host("Mail-Server", "Server")

	_connect(pc_a, switch_a, NetworkSimulator.CableType.STRAIGHT)
	_connect(switch_a, router_a, NetworkSimulator.CableType.STRAIGHT)
	_connect(router_a, router_b, NetworkSimulator.CableType.FIBER)
	_connect(router_b, switch_b, NetworkSimulator.CableType.STRAIGHT)
	_connect(switch_b, pc_b, NetworkSimulator.CableType.STRAIGHT)
	_connect(switch_b, server, NetworkSimulator.CableType.STRAIGHT)
	await _wait_frames(2)

	# Сеть A: 10.1.0.0/24. Сеть B: 10.2.0.0/24.
	# Транзитная сеть между маршрутизаторами: 10.0.0.0/24.
	var pc_a_iface: DeviceInterface = pc_a.get_primary_interface()
	var pc_b_iface: DeviceInterface = pc_b.get_primary_interface()
	var server_iface: DeviceInterface = server.get_primary_interface()
	_expect(pc_a_iface != null, "PC-A must have an Ethernet interface.")
	_expect(pc_b_iface != null, "PC-B must have an Ethernet interface.")
	_expect(server_iface != null, "Mail server must have an Ethernet interface.")
	if pc_a_iface == null or pc_b_iface == null or server_iface == null:
		return

	pc_a.set_interface_ipv4_config(pc_a_iface.interface_name, "10.1.0.2", "255.255.255.0")
	pc_a.network_settings.gateway_ipv4 = "10.1.0.1"
	pc_a.network_settings.dns_ipv4 = "10.2.0.2"
	pc_b.set_interface_ipv4_config(pc_b_iface.interface_name, "10.2.0.3", "255.255.255.0")
	pc_b.network_settings.gateway_ipv4 = "10.2.0.1"
	pc_b.network_settings.dns_ipv4 = "10.2.0.2"
	var server_ip_set := server.set_interface_ipv4_config(
		server_iface.interface_name, "10.2.0.2", "255.255.255.0"
	)
	_expect(server_ip_set, "Mail server IPv4 address must be accepted.")
	server.network_settings.gateway_ipv4 = "10.2.0.1"
	server.network_settings.dns_ipv4 = "10.2.0.2"

	_expect(
		router_a.set_interface_ipv4_config("FastEthernet0/0", "10.1.0.1", "255.255.255.0"),
		"Router-A LAN address must be accepted."
	)
	_expect(
		router_a.set_interface_ipv4_config("GigabitEthernet2/0", "10.0.0.1", "255.255.255.0"),
		"Router-A transit address must be accepted."
	)
	_expect(
		router_b.set_interface_ipv4_config("FastEthernet0/0", "10.2.0.1", "255.255.255.0"),
		"Router-B LAN address must be accepted."
	)
	_expect(
		router_b.set_interface_ipv4_config("GigabitEthernet2/0", "10.0.0.2", "255.255.255.0"),
		"Router-B transit address must be accepted."
	)

	# Почтовый сервер и DNS находятся в сети B.
	server.reset_server_services()
	_expect(
		server.set_email_config("mail.test", true, true),
		"Mail server domain must be accepted."
	)
	_expect(server.set_email_user("user1", "user1"), "Mail user1 must be created.")
	_expect(server.set_email_user("user2", "user2"), "Mail user2 must be created.")
	server.set_dns_service(true)
	_expect(
		server.add_dns_record("mail.test", "10.2.0.2"),
		"DNS record for mail.test must be added."
	)

	# Без маршрутов межсетевой ping должен завершаться понятной ошибкой.
	var no_route := NetworkSimulator.calculate_ping_route(pc_a, "10.2.0.2")
	_expect(
		not bool(no_route.get("success", false)),
		"Cross-network ping must fail while routers have no routes."
	)
	_expect(
		str(no_route.get("error_msg", "")).contains("маршрута"),
		"No-route error must explain that the router has no route."
	)

	# Статические маршруты.
	_expect(
		router_a.add_static_route("10.2.0.0", "255.255.255.0", "10.0.0.2"),
		"Router-A static route must be added."
	)
	_expect(
		router_b.add_static_route("10.1.0.0", "255.255.255.0", "10.0.0.1"),
		"Router-B static route must be added."
	)
	var static_route := NetworkSimulator.calculate_ping_route(pc_a, "10.2.0.2")
	_expect(
		bool(static_route.get("success", false)),
		"Cross-network ping must work with static routes: "
			+ str(static_route.get("error_msg", ""))
	)
	_expect(
		(static_route.get("path", []) as Array).has(router_a)
			and (static_route.get("path", []) as Array).has(router_b),
		"Static route path must pass through both routers."
	)

	# DNS-имя почтового сервера разрешается через сервер в другой сети.
	var resolved := NetworkSimulator.resolve_hostname(pc_a, "mail.test")
	_expect(bool(resolved.get("ok", false)), "DNS name must resolve across networks.")
	_expect(
		str(resolved.get("address", "")) == "10.2.0.2",
		"DNS must return the mail server address."
	)

	_expect(
		pc_a.set_email_client_profile(
			"PC-A",
			"user1@mail.test",
			"mail.test",
			"mail.test",
			"user1",
			"user1"
		),
		"PC-A mail profile must be saved."
	)
	_expect(
		pc_b.set_email_client_profile(
			"PC-B",
			"user2@mail.test",
			"mail.test",
			"mail.test",
			"user2",
			"user2"
		),
		"PC-B mail profile must be saved."
	)

	var sent := EmailStore.send_from_device(
		pc_a,
		"user1@mail.test",
		"user2@mail.test",
		"Привет из сети A",
		"Проверка почты между сетями"
	)
	_expect(
		bool(sent.get("ok", false)),
		"SMTP send must work across networks: " + str(sent.get("reason", ""))
	)
	_expect(
		EmailStore.has_delivery(
			"user1@mail.test",
			"user2@mail.test",
			"Привет из сети A",
			"Проверка почты между сетями"
		),
		"Delivery archive must contain the sent message."
	)

	var received := EmailStore.receive_from_device(pc_b)
	_expect(
		bool(received.get("ok", false)),
		"POP3 receive must work across networks: " + str(received.get("reason", ""))
	)
	_expect(int(received.get("count", 0)) == 1, "POP3 must fetch exactly one message.")
	_expect(
		EmailStore.has_received(
			pc_b,
			"user1@mail.test",
			"user2@mail.test",
			"Привет из сети A"
		),
		"Received message must be stored in the local inbox."
	)
	_expect(
		server.email_messages.is_empty(),
		"POP3 receive must delete the message from the server mailbox."
	)

	# Проверяем динамическую маршрутизацию RIP: убираем static и включаем RIP.
	while not router_a.static_routes.is_empty():
		router_a.remove_static_route(0)
	while not router_b.static_routes.is_empty():
		router_b.remove_static_route(0)
	router_a.set_rip_enabled(true)
	router_a.add_rip_network("10.1.0.0")
	router_a.add_rip_network("10.0.0.0")
	router_b.set_rip_enabled(true)
	router_b.add_rip_network("10.2.0.0")
	router_b.add_rip_network("10.0.0.0")
	var rip_route := NetworkSimulator.calculate_ping_route(pc_a, "10.2.0.2")
	_expect(
		bool(rip_route.get("success", false)),
		"Cross-network ping must work with RIP: " + str(rip_route.get("error_msg", ""))
	)

	for device in [pc_a, switch_a, router_a, router_b, switch_b, pc_b, server]:
		if is_instance_valid(device):
			device.queue_free()
	NetworkSimulator.clear()
	await _wait_frames(2)


func _make_device(name: String, type: String) -> Device:
	var device = load(DEVICE_SCENE).instantiate()
	device.device_name = name
	device.device_type = type
	add_child(device)
	await get_tree().process_frame
	NetworkSimulator.register_device(device)
	return device


func _make_host(name: String, type: String) -> Device:
	var device := await _make_device(name, type)
	device.set_initial_power(false)
	if type == "Server":
		device.set_initial_server_module(ModuleCatalog.PT_HOST_NM_1CFE, 0)
	else:
		device.set_initial_module(ModuleCatalog.PT_HOST_NM_1CE)
	device.set_initial_power(true)
	await get_tree().process_frame
	return device


func _make_router(name: String) -> Device:
	var router := await _make_device(name, "Router")
	router.set_initial_power(false)
	router.set_power(true)
	router.is_booting = false
	await get_tree().process_frame
	return router


func _connect(a: Device, b: Device, cable_type: int) -> void:
	var connection = load(CONNECTION_SCENE).instantiate()
	add_child(connection)
	connection.setup(a, b, cable_type)
	NetworkSimulator.add_connection(connection)


func _wait_frames(count: int) -> void:
	for _i in range(count):
		await get_tree().process_frame


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _finish() -> void:
	if _failures.is_empty():
		print("PASS: routing and email")
		get_tree().quit(0)
		return
	for failure in _failures:
		push_error("FAIL: " + failure)
	get_tree().quit(1)
