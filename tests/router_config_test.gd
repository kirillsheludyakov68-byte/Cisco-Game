extends Node

# Headless-проверка маршрутизатора: четыре модуля, интерфейсы IOS,
# загрузка, статические маршруты, RIP, NVRAM и окно Config.
# Запуск:
#   godot --headless --path . res://tests/router_config_test.tscn

var _failures: Array[String] = []


func _ready() -> void:
	await _test_router_model()
	await _test_router_boot()
	await _test_router_window()
	_finish()


func _test_router_model() -> void:
	var router := await _make_router("Router0")
	_expect(not router.config_locked, "Router must be configurable.")
	_expect(router.get_interface_names() == [
		"FastEthernet0/0",
		"Ethernet1/0",
		"GigabitEthernet2/0",
		"Serial3/0",
	], "Router must expose four module interfaces in IOS order.")
	_expect(router.get_installed_module(0) == ModuleCatalog.PT_ROUTER_NM_1CFE, "Slot 0 must contain 1CFE.")
	_expect(router.get_installed_module(1) == ModuleCatalog.PT_ROUTER_NM_1CE, "Slot 1 must contain 1CE.")
	_expect(router.get_installed_module(2) == ModuleCatalog.PT_ROUTER_NM_1FGE, "Slot 2 must contain 1FGE.")
	_expect(router.get_installed_module(3) == ModuleCatalog.PT_ROUTER_NM_1S, "Slot 3 must contain 1S.")
	_expect(router.get_interface("GigabitEthernet2/0").interface_kind == "fiber", "1FGE must expose fiber.")
	_expect(router.get_interface("Serial3/0").interface_kind == "serial", "1S must expose serial.")

	var removed := router.remove_module_from_slot(1)
	_expect(removed.get("ok", false), "Router module must be removable while off.")
	_expect(not router.get_interface_names().has("Ethernet1/0"), "Removing 1CE must remove Ethernet1/0.")
	var installed := router.install_module_in_slot(ModuleCatalog.PT_ROUTER_NM_1CE, 1)
	_expect(installed.get("ok", false), "Router module must be installable while off.")
	_expect(router.get_interface_names().has("Ethernet1/0"), "Reinstalling 1CE must restore Ethernet1/0.")

	_expect(
		router.set_interface_ipv4_config("FastEthernet0/0", "83.16.0.1", "255.255.255.0"),
		"Router LAN address must be accepted."
	)
	_expect(
		router.set_interface_tx_ring_limit("FastEthernet0/0", 1024),
		"Tx Ring Limit must be accepted."
	)
	_expect(
		router.set_interface_clock_rate("Serial3/0", 64000),
		"Clock Rate must be accepted."
	)
	router.set_interface_enabled("Ethernet1/0", false)
	_expect(not router.get_interface("Ethernet1/0").enabled, "Port Status must be disabled.")

	_expect(router.add_static_route("10.10.0.0", "255.255.0.0", "83.16.0.254"), "Static route must be added.")
	_expect(not router.add_static_route("10.10.0.0", "255.255.0.0", "83.16.0.254"), "Duplicate route must fail.")
	_expect(router.static_routes.size() == 1, "Static route table must contain one route.")
	_expect(router.remove_static_route(0), "Static route must be removed.")
	_expect(router.static_routes.is_empty(), "Static route table must be empty after removal.")

	router.set_rip_enabled(true)
	_expect(router.rip_enabled, "RIP must be enabled.")
	_expect(router.add_rip_network("83.16.0.0"), "RIP network must be added.")
	_expect(router.add_rip_network("195.16.13.0"), "Second RIP network must be added.")
	_expect(router.rip_networks.size() == 2, "RIP must contain two networks.")
	_expect(router.remove_rip_network("195.16.13.0"), "RIP network must be removed.")
	_expect(router.set_rip_timers(30, 180, 180, 240), "Default RIP timers must be accepted.")
	_expect(not router.set_rip_timers(30, 20, 180, 240), "Invalid RIP timer order must fail.")
	_expect(router.rip_timers["flush"] == 240, "RIP timers must keep the last valid value.")

	router.save_startup_config()
	_expect(not router.startup_config.is_empty(), "Startup configuration must be saved.")
	_expect(
		router.startup_config.contains("ip route 10.10.0.0") == false,
		"Removed static route must not appear in startup configuration."
	)
	router.erase_nvram()
	_expect(router.startup_config.is_empty(), "NVRAM erase must clear startup configuration.")
	router.queue_free()
	await get_tree().process_frame


func _test_router_boot() -> void:
	var router := await _make_router("BootRouter")
	router.set_power(true)
	await get_tree().create_timer(1.8).timeout
	var boot_text := router.get_console_text()
	_expect(boot_text.contains("System Bootstrap"), "Router boot must print the bootstrap banner.")
	_expect(boot_text.contains("PT1000"), "Router boot must identify the PT1000 processor.")
	router.set_power(false)
	await get_tree().process_frame
	router.queue_free()
	await get_tree().process_frame


func _test_router_window() -> void:
	var router := await _make_router("WindowRouter")
	router.set_power(true)
	router.is_booting = false
	router.set_interface_ipv4_config("FastEthernet0/0", "83.16.0.1", "255.255.255.0")
	await get_tree().process_frame

	var window: DeviceWindow = load("res://scenes/DeviceWindow.tscn").instantiate()
	add_child(window)
	window.open_for(router)
	window.popup_centered(Vector2i(1100, 760))
	await _wait_frames(2)

	_expect(window.router_overlay.visible, "Router physical overlay must be visible.")
	_expect(window.router_overlay.get_slot(0) != null, "Router overlay must provide slot 0.")
	_expect(window.router_overlay.get_slot(9) != null, "Router overlay must provide slot 9.")
	_expect(window.router_overlay.get_slot(0).get_installed_module() == ModuleCatalog.PT_ROUTER_NM_1CFE,
		"Router slot 0 must show the 1CFE module.")
	_expect(window.router_overlay.get_slot(3).get_installed_module() == ModuleCatalog.PT_ROUTER_NM_1S,
		"Router slot 3 must show the 1S module.")

	window._show_page("config")
	await _wait_frames(2)
	_expect(window.page_config.visible, "Router Config tab must open.")
	_expect(window.config_panel.router_algorithm_button.visible, "Algorithm Settings nav must be visible.")
	_expect(window.config_panel.router_static_button.visible, "Static nav must be visible.")
	_expect(window.config_panel.router_rip_button.visible, "RIP nav must be visible.")
	_expect(window.config_panel.router_global_page.visible, "Global Settings page must be visible by default.")

	window.config_panel.router_static_button.pressed.emit()
	await _wait_frames(1)
	_expect(window.config_panel.router_static_page.visible, "Static page must open from nav.")
	_expect(window.config_panel.current_section == ConfigPanel.SECTION_ROUTER_STATIC,
		"Config section must switch to Static.")
	var static_page: RouterStaticRoutesPage = window.config_panel.router_static_page
	static_page.network_edit.text = "10.20.0.0"
	static_page.mask_edit.text = "255.255.0.0"
	static_page.next_hop_edit.text = "83.16.0.254"
	static_page.add_button.pressed.emit()
	await _wait_frames(1)
	_expect(router.static_routes.size() == 1, "Static page must add a route.")
	_expect(static_page.routes_list.get_child_count() == 1, "Static page must render one route row.")
	static_page._on_remove_pressed(0)
	await _wait_frames(1)
	_expect(router.static_routes.is_empty(), "Static page must remove a route.")

	window.config_panel.router_rip_button.pressed.emit()
	await _wait_frames(1)
	_expect(window.config_panel.router_rip_page.visible, "RIP page must open from nav.")
	var rip_page: RouterRipPage = window.config_panel.router_rip_page
	rip_page.enabled_check.toggled.emit(true)
	await _wait_frames(1)
	_expect(router.rip_enabled, "RIP page must enable RIP.")
	rip_page.network_edit.text = "83.16.0.0"
	rip_page.add_button.pressed.emit()
	await _wait_frames(1)
	_expect(router.rip_networks.has("83.16.0.0"), "RIP page must add a network.")

	window.config_panel.router_algorithm_button.pressed.emit()
	await _wait_frames(1)
	_expect(window.config_panel.router_algorithm_page.visible, "Algorithm page must open from nav.")
	var algorithm_page: RouterAlgorithmSettingsPage = window.config_panel.router_algorithm_page
	algorithm_page.update_edit.text = "40"
	algorithm_page.invalid_edit.text = "200"
	algorithm_page.holddown_edit.text = "200"
	algorithm_page.flush_edit.text = "260"
	algorithm_page.apply_button.pressed.emit()
	await _wait_frames(1)
	_expect(router.rip_timers["update"] == 40, "Algorithm page must apply RIP timers.")

	window.config_panel._show_router_section(ConfigPanel.SECTION_ROUTER_ALGORITHM)
	window.config_panel._show_settings()
	await _wait_frames(1)
	_expect(window.config_panel.router_global_page.visible, "Global page must reopen from settings.")
	_expect(router.get_console_text().contains("ip address 83.16.0.1"),
		"Router console must contain the equivalent ip address command.")

	window.show_config_interface("FastEthernet0/0")
	await _wait_frames(2)
	var page = window.config_panel.get_interface_page()
	_expect(page is RouterInterfaceConfigPage, "Router interface must use the router config page.")
	if page is RouterInterfaceConfigPage:
		_expect(page.header_label.text == "FastEthernet0/0", "Interface page header must match.")
		_expect(page.ipv4_edit.text == "83.16.0.1", "Interface page must show the configured IPv4 address.")
		_expect(not page.mac_edit.editable, "MAC Address must be read-only.")

	window.queue_free()
	router.queue_free()
	await _wait_frames(2)


func _make_router(name: String) -> Device:
	var router = load("res://scenes/Device.tscn").instantiate()
	router.device_name = name
	router.device_type = "Router"
	add_child(router)
	await get_tree().process_frame
	router.set_initial_power(false)
	await get_tree().process_frame
	return router


func _wait_frames(count: int) -> void:
	for _i in range(count):
		await get_tree().process_frame


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _finish() -> void:
	if _failures.is_empty():
		print("PASS: router configuration")
		get_tree().quit(0)
		return
	for failure in _failures:
		push_error("FAIL: " + failure)
	get_tree().quit(1)
