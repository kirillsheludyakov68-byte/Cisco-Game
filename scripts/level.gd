extends Node2D

signal level_completed(level_id: String, score: int, result: Dictionary)

const DEVICE_SCENE := preload("res://scenes/Device.tscn")
const CONNECTION_SCENE := preload("res://scenes/Connection.tscn")

@export_file("*.json") var level_path: String = "res://data/levels/level_1.json"

@onready var cable_panel = $CablePanel
@onready var task_panel: TaskPanel = $TaskPanel

var devices_by_id: Dictionary = {}
var level_title := "Задание"
var level_description := ""
var level_id := ""
var objectives: Array = []
var level_guide: Dictionary = {}
var hints_available := -1

# Пинг считается выполненным только после реальной команды в Command Prompt.
# Ключ — "id_источника|цель", цель может быть IPv4-адресом или именем.
var _ping_results: Dictionary = {}

var _level_started_msec := 0
var _completion_recorded := false
var _score_config: Dictionary = {}


func _ready() -> void:
	_level_started_msec = Time.get_ticks_msec()
	NetworkSimulator.clear()
	EmailStore.reset()
	_load_level(level_path)


func _load_level(path: String) -> void:
	if not FileAccess.file_exists(path):
		push_error("Файл уровня не найден: " + path)
		return

	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("Не удалось открыть файл уровня: " + path)
		return

	var json_text := file.get_as_text()
	file.close()

	var data = JSON.parse_string(json_text)
	if not data is Dictionary:
		push_error("Ошибка парсинга JSON: " + path)
		return

	level_title = str(data.get("title", "Задание"))
	level_description = str(data.get("description", ""))
	var raw_level_id = data.get("id", "")
	if raw_level_id is float and raw_level_id == floor(raw_level_id):
		level_id = str(int(raw_level_id))
	else:
		level_id = str(raw_level_id)
	hints_available = int(data.get("hints", -1))
	var score_data = data.get("score", {})
	if score_data is Dictionary:
		_score_config = score_data
	var guide_data = data.get("guide", {})
	if guide_data is Dictionary:
		level_guide = (guide_data as Dictionary).duplicate(true)
	var raw_objectives = data.get("objectives", [])
	if raw_objectives is Array:
		objectives = (raw_objectives as Array).duplicate(true)

	for dev_data in data.get("devices", []):
		_spawn_device(dev_data)

	# Уровень может стартовать без единого установленного модуля. Это важно
	# для задания, где игрок сам собирает порты; заводские модули коммутатора
	# при этом нужно убрать после создания устройства.
	if bool(data.get("empty_module_slots", false)):
		for dev in devices_by_id.values():
			if dev is Device:
				dev.clear_initial_modules()

	# Учебные уровни со службами сервера начинают с выключенными HTTP, Email,
	# DNS и DHCP, чтобы игрок включил их самостоятельно.
	if bool(data.get("reset_server_services", false)):
		for dev in devices_by_id.values():
			if dev is Device and dev.device_type == "Server":
				dev.reset_server_services()

	# Предустановленные модули: { "pc1": ["PT-HOST-NM-1CE"] }.
	# Для коммутатора и хаба массив заполняет слоты по порядку.
	var presets = data.get("module_presets", {})
	if presets is Dictionary:
		_apply_module_presets(presets)

	# Сеть применяем после модулей: интерфейсы уже должны существовать.
	_apply_network_configs(data.get("devices", []))

	for conn_data in data.get("connections", []):
		_spawn_connection(conn_data)

	_connect_level_signals()
	if task_panel != null:
		task_panel.setup(
			self,
			level_title,
			level_description,
			objectives,
			hints_available,
			level_guide
		)
	_refresh_objectives()


func _spawn_device(data: Dictionary) -> void:
	var device: Device = DEVICE_SCENE.instantiate()
	add_child(device)

	var pos: Array = data.get("position", [0, 0])
	device.position = Vector2(pos[0], pos[1])

	device.device_name = data.get("name", "Device")
	device.ip_address = data.get("ip", "")
	device.subnet_mask = data.get("mask", "255.255.255.0")
	device.config_locked = bool(data.get("config_locked", false))

	# ВАЖНО: сначала задаём текстуры, потом тип.
	# Сеттер device_type вызовет _apply_texture_by_type()
	# и применит нужную текстуру к спрайту.
	var device_type: String = data.get("type", "PC")
	_apply_textures(device, device_type)
	device.device_type = device_type
	if data.has("power"):
		device.set_initial_power(bool(data.get("power")))

	device.device_clicked.connect(_on_device_clicked)
	NetworkSimulator.register_device(device)
	device.reset_highlight()

	var id: String = data.get("id", "")
	devices_by_id[id] = device


func _apply_textures(device: Device, device_type: String) -> void:
	# Загружаем только текстуру нужного типа, чтобы не требовать
	# несуществующие ассеты для устройств, которых нет на уровне.
	match device_type:
		"PC":
			device.texture_pc = load("res://assets/PC.svg")
		"Switch":
			device.texture_switch = load("res://assets/Switch.svg")
		"Router":
			if ResourceLoader.exists("res://assets/fix levl2/Router.svg"):
				device.texture_router = load("res://assets/fix levl2/Router.svg")
		"AccessPoint":
			if ResourceLoader.exists("res://assets/fix levl2/AccessPoint.svg"):
				device.texture_ap = load("res://assets/fix levl2/AccessPoint.svg")
		"Hub":
			if ResourceLoader.exists("res://assets/fix levl2/Hub.svg"):
				device.texture_hub = load("res://assets/fix levl2/Hub.svg")
		"Server":
			device.texture_server_on = load("res://assets/fix levl2/Server.svg")
			device.texture_server_off = load("res://assets/fix levl2/Server.svg")
		"Printer":
			device.texture_printer_on = load("res://assets/fix levl2/Printer.svg")
			device.texture_printer_off = load("res://assets/fix levl2/Printer.svg")
		"Laptop":
			device.texture_laptop_on = load("res://assets/fix levl2/Laptop.svg")
		"Tablet":
			# На главной панели используется постоянная иконка планшета.
			device.texture_tablet_on = load("res://assets/fix levl2/Tablet PC-PT.svg")


func _apply_module_presets(presets: Dictionary) -> void:
	for device_id in presets:
		if not devices_by_id.has(device_id):
			push_warning("module_presets: устройство не найдено: " + str(device_id))
			continue

		var dev: Device = devices_by_id[device_id]
		var value = presets[device_id]

		if ModuleCatalog.is_slot_device(dev.device_type):
			_apply_slot_module_preset(dev, device_id, value)
			continue
		if dev.device_type == "Server":
			_apply_server_module_preset(dev, device_id, value)
			continue

		var module_name := ""
		if value is String:
			module_name = value
		elif value is Array and value.size() > 0:
			module_name = str(value[0])
			if value.size() > 1:
				push_warning("module_presets: у ПК только один слот, беру первый модуль для " + str(device_id))

		if module_name == "":
			continue

		dev.set_initial_module(module_name)


func _apply_slot_module_preset(dev: Device, device_id: String, value) -> void:
	if value is Dictionary:
		for slot_value in value:
			dev.set_initial_switch_module(str(value[slot_value]), int(slot_value))
		return

	if value is String:
		dev.set_initial_switch_module(value, 0)
		return

	if not (value is Array):
		push_warning("module_presets: некорректный список модулей для " + str(device_id))
		return

	for slot_index in range(value.size()):
		dev.set_initial_switch_module(str(value[slot_index]), slot_index)


# У сервера массив задаёт верхний, затем нижний слот. Словарь позволяет
# указать слот явно: { "0": "PT-HOST-NM-1CFE", "1": "WMP300N" }.
func _apply_server_module_preset(dev: Device, device_id: String, value) -> void:
	if value is Dictionary:
		for slot_value in value:
			dev.set_initial_server_module(str(value[slot_value]), int(slot_value))
		return

	if value is String:
		dev.set_initial_server_module(value, 0)
		return

	if not (value is Array):
		push_warning("module_presets: некорректный список модулей сервера для " + str(device_id))
		return

	for slot_index in range(mini(value.size(), ModuleCatalog.SERVER_SLOT_COUNT)):
		dev.set_initial_server_module(str(value[slot_index]), slot_index)


func _apply_network_configs(device_data: Array) -> void:
	for raw_data in device_data:
		if not raw_data is Dictionary:
			continue
		var data: Dictionary = raw_data
		var dev := _device(str(data.get("id", "")))
		if dev == null:
			continue
		var network_interface := dev.get_primary_interface()
		if network_interface == null:
			continue

		var ip_mode := str(data.get("ip_mode", ""))
		if ip_mode == "dhcp":
			dev.set_interface_ipv4_mode(network_interface.interface_name, NetworkSettings.IPV4_DHCP)
			dev.set_ipv4_mode(NetworkSettings.IPV4_DHCP)
			network_interface.ipv4_address = ""
		elif ip_mode == "static" or data.has("ip"):
			dev.set_interface_ipv4_mode(network_interface.interface_name, NetworkSettings.IPV4_STATIC)
			dev.set_ipv4_mode(NetworkSettings.IPV4_STATIC)
			var ip := str(data.get("ip", ""))
			var mask := str(data.get("mask", "255.255.255.0"))
			if not ip.is_empty():
				dev.set_interface_ipv4_config(network_interface.interface_name, ip, mask)

		var gateway := str(data.get("gateway", ""))
		var dns := str(data.get("dns", ""))
		if not gateway.is_empty() or not dns.is_empty():
			dev.set_ipv4_gateway_dns(gateway, dns)


# Формат связи:
# { "from": "pc1", "to": "ap1", "cable": "straight|crossover|wireless|fiber", "delay": 6.0 }
# delay используется только для wireless; по умолчанию 6 секунд.
func _spawn_connection(data: Dictionary) -> void:
	var from_id: String = data.get("from", "")
	var to_id: String = data.get("to", "")
	var cable_name: String = data.get("cable", "straight")

	if not devices_by_id.has(from_id) or not devices_by_id.has(to_id):
		push_warning("Не найдены устройства для связи: " + from_id + " → " + to_id)
		return

	var from_dev: Device = devices_by_id[from_id]
	var to_dev: Device = devices_by_id[to_id]

	var cable_type: int = NetworkSimulator.CableType.STRAIGHT
	match cable_name:
		"straight":  cable_type = NetworkSimulator.CableType.STRAIGHT
		"crossover": cable_type = NetworkSimulator.CableType.CROSSOVER
		"wireless":  cable_type = NetworkSimulator.CableType.WIRELESS
		"fiber":     cable_type = NetworkSimulator.CableType.FIBER

	var delay: float = float(data.get("delay", -1.0))
	var conn = CONNECTION_SCENE.instantiate()
	add_child(conn)
	conn.setup(from_dev, to_dev, cable_type, delay)
	NetworkSimulator.add_connection(conn)


func _on_device_clicked(device: Device) -> void:
	cable_panel.handle_device_click(device)


# --- Сигналы уровня ---

func _connect_level_signals() -> void:
	if not NetworkSimulator.connections_changed.is_connected(_on_level_state_changed):
		NetworkSimulator.connections_changed.connect(_on_level_state_changed)
	if not NetworkSimulator.connection_activated.is_connected(_on_connection_activated):
		NetworkSimulator.connection_activated.connect(_on_connection_activated)
	if not NetworkSimulator.ping_checked.is_connected(_on_ping_checked):
		NetworkSimulator.ping_checked.connect(_on_ping_checked)
	if not NetworkSimulator.website_accessed.is_connected(_on_website_accessed):
		NetworkSimulator.website_accessed.connect(_on_website_accessed)

	for device in devices_by_id.values():
		if device == null or not is_instance_valid(device):
			continue
		if not device.power_changed.is_connected(_on_device_power_changed):
			device.power_changed.connect(_on_device_power_changed)
		if not device.boot_state_changed.is_connected(_on_device_boot_state_changed):
			device.boot_state_changed.connect(_on_device_boot_state_changed)
		if not device.configuration_changed.is_connected(_on_level_state_changed):
			device.configuration_changed.connect(_on_level_state_changed)
		if not device.interfaces_changed.is_connected(_on_level_state_changed):
			device.interfaces_changed.connect(_on_level_state_changed)
		if not device.modules_applied.is_connected(_on_device_modules_applied):
			device.modules_applied.connect(_on_device_modules_applied)


func _on_level_state_changed() -> void:
	if not is_inside_tree() or task_panel == null:
		return
	_refresh_objectives()


func _on_device_power_changed(_is_on: bool) -> void:
	_on_level_state_changed()


func _on_device_boot_state_changed(_is_booting: bool) -> void:
	_on_level_state_changed()


func _on_device_modules_applied(_changed_device: Device, _module_name: String) -> void:
	_on_level_state_changed()


func _on_connection_activated(_connection) -> void:
	_on_level_state_changed()


func _on_ping_checked(source, target_address, ok) -> void:
	var source_id := _device_id(source)
	if source_id.is_empty():
		return
	_ping_results[_ping_key(source_id, str(target_address))] = bool(ok)
	_refresh_objectives()


func _on_website_accessed(_source, _target_device, _url) -> void:
	_refresh_objectives()


# --- Проверка шагов ---

func _refresh_objectives() -> void:
	if task_panel == null:
		return
	NetworkSimulator.refresh_dhcp_leases()
	var states: Array[bool] = []
	for objective in objectives:
		states.append(evaluate_objective(objective))
	task_panel.set_states(states)

	var all_done := not states.is_empty()
	for state in states:
		if not state:
			all_done = false
			break

	if all_done and not _completion_recorded:
		_completion_recorded = true
		_finish_level()


func _finish_level() -> void:
	var elapsed := float(Time.get_ticks_msec() - _level_started_msec) / 1000.0
	var hints_used := 0
	if task_panel != null and task_panel.has_method("get_hints_used"):
		hints_used = task_panel.get_hints_used()

	var score := _calculate_score(elapsed, hints_used)
	var result := ProgressManager.record_completion(
		level_id,
		score,
		{"time": elapsed, "hints_used": hints_used}
	)

	if task_panel != null and task_panel.has_method("show_score_result"):
		task_panel.show_score_result(score, result)
	level_completed.emit(level_id, score, result)


func _calculate_score(elapsed: float, hints_used: int) -> int:
	var base := int(_score_config.get("base", 100))
	var par_time := float(_score_config.get("par_time", 120.0))
	var max_time_bonus := int(_score_config.get("time_bonus", 50))
	var hint_penalty := int(_score_config.get("hint_penalty", 10))
	var min_score := int(_score_config.get("min", 25))

	var time_bonus := 0
	if par_time > 0.0:
		var ratio := clampf((par_time - elapsed) / par_time, 0.0, 1.0)
		time_bonus = int(round(ratio * float(max_time_bonus)))

	return maxi(min_score, base + time_bonus - hints_used * hint_penalty)


func evaluate_objective(objective: Dictionary) -> bool:
	match str(objective.get("type", "")):
		"module":
			var dev := _device(str(objective.get("device", "")))
			if dev == null:
				return false
			var required_module := str(objective.get("module", ""))
			var required_slot := int(objective.get("slot", -1))
			if dev.device_type == "Server":
				if required_slot >= 0:
					if str(dev.installed_server_modules.get(required_slot, "")) != required_module:
						return false
				elif not dev.installed_server_modules.values().has(required_module):
					return false
			elif ModuleCatalog.is_slot_device(dev.device_type):
				if required_slot >= 0:
					if str(dev.installed_switch_modules.get(required_slot, "")) != required_module:
						return false
				elif not dev.installed_switch_modules.values().has(required_module):
					return false
			else:
				if not required_module.is_empty() and dev.installed_module != required_module:
					return false
				if required_module.is_empty() and dev.installed_module.is_empty():
					return false
			var kind := str(objective.get("interface_kind", ""))
			if not kind.is_empty():
				return dev.has_enabled_interface_kind(kind)
			return true

		"module_count":
			var count_device := _device(str(objective.get("device", "")))
			if count_device == null:
				return false
			var count_module := str(objective.get("module", ""))
			var required_count := maxi(1, int(objective.get("count", 1)))
			var installed_count := 0
			if count_device.device_type == "Server":
				for module_name in count_device.installed_server_modules.values():
					if str(module_name) == count_module:
						installed_count += 1
			elif ModuleCatalog.is_slot_device(count_device.device_type):
				for module_name in count_device.installed_switch_modules.values():
					if str(module_name) == count_module:
						installed_count += 1
			elif count_device.installed_module == count_module:
				installed_count = 1
			if installed_count < required_count:
				return false
			var count_kind := str(objective.get("interface_kind", ""))
			if not count_kind.is_empty():
				return count_device.has_enabled_interface_kind(count_kind)
			return true

		"connection":
			var from_device := _device(str(objective.get("from", "")))
			var to_device := _device(str(objective.get("to", "")))
			if from_device == null or to_device == null:
				return false
			var connection = NetworkSimulator.find_connection(from_device, to_device)
			if connection == null:
				return false
			if connection.has_method("is_active") and not connection.is_active():
				return false
			var cable_name := str(objective.get("cable", "straight"))
			if not _connection_matches_cable(connection, cable_name):
				return false
			var required_kind := str(objective.get("interface_kind", "ethernet"))
			if not required_kind.is_empty():
				if not from_device.has_enabled_interface_kind(required_kind):
					return false
				if not to_device.has_enabled_interface_kind(required_kind):
					return false
			if cable_name == "wireless":
				if not NetworkSimulator.is_wireless_link_secure(from_device, to_device):
					return false
			return true

		"power":
			var power_device := _device(str(objective.get("device", "")))
			if power_device == null:
				return false
			var want_on := bool(objective.get("on", true))
			if power_device.is_powered_on != want_on:
				return false
			if want_on and bool(objective.get("booted", false)):
				if power_device.device_type == "Switch" and power_device.is_booting:
					return false
			return true

		"power_all":
			var power_ids = objective.get("devices", [])
			if not power_ids is Array or (power_ids as Array).is_empty():
				return false
			for device_id in power_ids:
				var all_device := _device(str(device_id))
				if all_device == null or not all_device.is_operational():
					return false
			return true

		"static_ip":
			var static_device := _device(str(objective.get("device", "")))
			if static_device == null:
				return false
			var interface_name := str(objective.get("interface", ""))
			var network_interface := (
				static_device.get_interface(interface_name)
				if not interface_name.is_empty()
				else static_device.get_primary_interface()
			)
			if network_interface == null:
				return false
			if network_interface.ipv4_mode != NetworkSettings.IPV4_STATIC:
				return false
			var required_ip := str(objective.get("ip", ""))
			var required_mask := str(objective.get("mask", "255.255.255.0"))
			if network_interface.ipv4_address != required_ip:
				return false
			if network_interface.subnet_mask != required_mask:
				return false
			var required_gateway := str(objective.get("gateway", ""))
			if not required_gateway.is_empty() \
					and static_device.network_settings.gateway_ipv4 != required_gateway:
				return false
			var required_dns := str(objective.get("dns", ""))
			if not required_dns.is_empty() \
					and static_device.network_settings.dns_ipv4 != required_dns:
				return false
			return true

		"service":
			var service_device := _device(str(objective.get("device", "")))
			if service_device == null:
				return false
			var service_name := str(objective.get("service", ""))
			var service_enabled := bool(objective.get("enabled", true))
			match service_name:
				"http":
					return service_device.http_service_enabled == service_enabled
				"https":
					return service_device.https_service_enabled == service_enabled
				"smtp":
					return service_device.email_smtp_enabled == service_enabled
				"pop3":
					return service_device.email_pop3_enabled == service_enabled
				"dns":
					return service_device.dns_service_enabled == service_enabled
				"dhcp":
					return service_device.dhcp_service_enabled == service_enabled
			return false

		"email_config":
			var email_device := _device(str(objective.get("device", "")))
			if email_device == null:
				return false
			var required_domain := str(objective.get("domain", email_device.email_domain)).to_lower()
			if email_device.email_domain != required_domain:
				return false
			if bool(objective.get("smtp", true)) != email_device.email_smtp_enabled:
				return false
			if bool(objective.get("pop3", true)) != email_device.email_pop3_enabled:
				return false
			var accounts = objective.get("accounts", [])
			if accounts is Array:
				for account in accounts:
					if not account is Dictionary:
						continue
					var user := str(account.get("user", "")).to_lower()
					var password := str(account.get("password", ""))
					if str(email_device.email_users.get(user, "")) != password:
						return false
			return true

		"rip_config":
			var rip_device := _device(str(objective.get("device", "")))
			if rip_device == null or not rip_device.rip_enabled:
				return false
			var required_networks = objective.get("networks", [])
			if required_networks is Array:
				for network in required_networks:
					if not rip_device.rip_networks.has(str(network)):
						return false
			return true

		"email_profile":
			var profile_device := _device(str(objective.get("device", "")))
			if profile_device == null:
				return false
			var required_address := str(objective.get("address", "")).strip_edges().to_lower()
			if profile_device.email_address.to_lower() != required_address:
				return false
			if objective.has("name") \
					and profile_device.email_profile_name != str(objective.get("name", "")):
				return false
			if objective.has("incoming") \
					and profile_device.email_incoming_server.to_lower() \
					!= str(objective.get("incoming", "")).strip_edges().to_lower():
				return false
			if objective.has("outgoing") \
					and profile_device.email_outgoing_server.to_lower() \
					!= str(objective.get("outgoing", "")).strip_edges().to_lower():
				return false
			if objective.has("login") \
					and profile_device.email_login.to_lower() \
					!= str(objective.get("login", "")).strip_edges().to_lower():
				return false
			if objective.has("password") \
					and profile_device.email_password != str(objective.get("password", "")):
				return false
			return true

		"email_exchange":
			var mail_source := _device(str(objective.get("from_device", "")))
			var mail_target := _device(str(objective.get("to_device", "")))
			if mail_source == null or mail_target == null:
				return false
			var from_address := mail_source.email_address.strip_edges()
			var to_address := mail_target.email_address.strip_edges()
			if from_address.is_empty() or to_address.is_empty():
				return false
			var required_subject := str(objective.get("subject", ""))
			var required_body := str(objective.get("body_contains", ""))
			if not EmailStore.has_delivery(
				from_address,
				to_address,
				required_subject,
				required_body
			):
				return false
			if bool(objective.get("received", true)):
				return EmailStore.has_received(
					mail_target,
					from_address,
					to_address,
					required_subject
				)
			return true

		"http_page":
			var http_device := _device(str(objective.get("device", "")))
			if http_device == null:
				return false
			var page_name := str(objective.get("file", "index.html"))
			var required_text := str(objective.get("contains", ""))
			return http_device.get_http_file(page_name).contains(required_text)

		"http_access":
			var access_source := _device(str(objective.get("from_device", "")))
			var access_server := _device(str(objective.get("server", objective.get("device", ""))))
			if access_source == null or access_server == null:
				return false
			var access_service := str(objective.get("service", "http")).to_lower()
			if access_service == "https":
				if not access_server.https_service_enabled:
					return false
			elif not access_server.http_service_enabled:
				return false
			var access_page := str(objective.get("file", "index.html"))
			var access_text := str(objective.get("contains", ""))
			if not access_server.get_http_file(access_page).contains(access_text):
				return false
			if not NetworkSimulator.has_website_access(
				access_source, access_server, access_page
			):
				return false
			if bool(objective.get("cross_network", false)):
				var server_address := access_server.get_primary_ipv4_address()
				if server_address.is_empty():
					return false
				var route := NetworkSimulator.calculate_ping_route(
					access_source, server_address
				)
				if not bool(route.get("success", false)):
					return false
				var has_router := false
				for node in route.get("path", []):
					if node is Device and str(node.device_type) == "Router":
						has_router = true
						break
				return has_router
			return true

		"wireless_config":
			var wireless_device := _device(str(objective.get("device", "")))
			if wireless_device == null:
				return false
			var wireless := _wireless_settings_for_objective(objective)
			if wireless == null:
				return false

			if bool(objective.get("player_choice", false)):
				if not _wireless_choice_error(wireless, objective).is_empty():
					return false
				var match_device_id := str(objective.get("match_device", ""))
				if not match_device_id.is_empty():
					var source_wireless := _wireless_settings_for_device(
						_device(match_device_id)
					)
					if not _wireless_configs_match(wireless, source_wireless):
						return false
				var distinct_device_id := str(
					objective.get("distinct_ssid_from", "")
				)
				if not distinct_device_id.is_empty():
					var distinct_wireless := _wireless_settings_for_device(
						_device(distinct_device_id)
					)
					if distinct_wireless != null \
							and distinct_wireless.ssid.strip_edges().to_lower() \
							== wireless.ssid.strip_edges().to_lower():
						return false
				return true

			if wireless.ssid.strip_edges() != str(objective.get("ssid", "")).strip_edges():
				return false
			if not objective.has("auth") \
					or wireless.authentication_mode != str(objective.get("auth")):
				return false
			if not objective.has("encryption") \
					or wireless.encryption_type != str(objective.get("encryption")):
				return false
			var required_password := str(objective.get("password", ""))
			if not required_password.is_empty() and wireless.psk_passphrase != required_password:
				return false
			return true

		"dns_record":
			var dns_device := _device(str(objective.get("device", "")))
			if dns_device == null or not dns_device.dns_service_enabled:
				return false
			var record_name := str(objective.get("name", "")).to_lower()
			var record_address := str(objective.get("address", ""))
			return str(dns_device.dns_records.get(record_name, "")) == record_address

		"dhcp_config":
			var dhcp_device := _device(str(objective.get("device", "")))
			if dhcp_device == null or not dhcp_device.dhcp_service_enabled:
				return false
			var required_start := str(objective.get("start_ip", dhcp_device.dhcp_start_ip))
			var required_mask := str(
				objective.get("mask", objective.get("subnet_mask", dhcp_device.dhcp_subnet_mask))
			)
			var required_gateway := str(objective.get("gateway", dhcp_device.dhcp_gateway))
			var required_dns := str(objective.get("dns", dhcp_device.dhcp_dns))
			if dhcp_device.dhcp_start_ip != required_start:
				return false
			if dhcp_device.dhcp_subnet_mask != required_mask:
				return false
			if dhcp_device.dhcp_gateway != required_gateway:
				return false
			if dhcp_device.dhcp_dns != required_dns:
				return false
			var required_users := int(objective.get("users", -1))
			if required_users >= 0 and dhcp_device.dhcp_max_users != required_users:
				return false
			return true

		"dhcp_lease":
			var lease_devices = objective.get("devices", [])
			if not lease_devices is Array or (lease_devices as Array).is_empty():
				return false
			for device_id in lease_devices:
				var lease_device := _device(str(device_id))
				if lease_device == null or not lease_device.is_operational():
					return false
				var lease_interface := lease_device.get_primary_interface()
				if lease_interface == null:
					return false
				if lease_interface.ipv4_mode != NetworkSettings.IPV4_DHCP:
					return false
				if not NetworkValidation.is_valid_ipv4(lease_interface.ipv4_address):
					return false
			return true

		"ping":
			var ping_source := _device(str(objective.get("from", "")))
			var target_address := str(objective.get("target", ""))
			if ping_source == null or target_address.is_empty():
				return false
			var key := _ping_key(_device_id(ping_source), target_address)
			if not bool(_ping_results.get(key, false)):
				return false
			var result: Dictionary = NetworkSimulator.ping_host(ping_source, target_address)
			return bool(result.get("ok", false))
	return false


func _connection_matches_cable(connection, cable_name: String) -> bool:
	var cable_type := _cable_type_from_name(cable_name)
	if cable_type < 0:
		return false
	return int(connection.cable_type) == cable_type


func _cable_type_from_name(cable_name: String) -> int:
	match cable_name:
		"straight":
			return NetworkSimulator.CableType.STRAIGHT
		"crossover":
			return NetworkSimulator.CableType.CROSSOVER
		"wireless":
			return NetworkSimulator.CableType.WIRELESS
		"fiber":
			return NetworkSimulator.CableType.FIBER
	return -1


func _device(device_id: String) -> Device:
	var value = devices_by_id.get(device_id)
	if value is Device and is_instance_valid(value):
		return value
	return null


func _device_id(device: Device) -> String:
	if device == null:
		return ""
	for device_id in devices_by_id:
		if devices_by_id[device_id] == device:
			return str(device_id)
	return ""


func _ping_key(source_id: String, target: String) -> String:
	return "%s|%s" % [source_id, target.strip_edges()]


# --- Текст шагов и адресный план ---

# Панель задания запрашивает текст у уровня, чтобы шаги могли учитывать
# реальные настройки игрока (выбранный SSID, ошибочно введённый IP и т.п.).
func get_step_text(objective: Dictionary) -> String:
	var text := str(objective.get("text", ""))
	match str(objective.get("type", "")):
		"static_ip":
			var network_interface := _objective_interface(objective)
			if network_interface == null:
				return text
			var expected_ip := str(objective.get("ip", ""))
			var current_ip := network_interface.ipv4_address.strip_edges()
			if current_ip.is_empty() or current_ip == expected_ip:
				return text
			var current_network := _guide_network_for_ip(current_ip)
			var expected_network := _guide_network_for_ip(expected_ip)
			var expected_mask := str(objective.get("mask", "255.255.255.0"))
			text += " Сейчас на %s указан %s" % [
				network_interface.interface_name, current_ip
			]
			if not current_network.is_empty() \
					and not expected_network.is_empty() \
					and str(current_network.get("name", "")) \
					!= str(expected_network.get("name", "")):
				text += " — это %s, а нужен адрес %s." % [
					_guide_network_label(current_network), expected_ip
				]
			elif not _ipv4_same_subnet(current_ip, expected_ip, expected_mask):
				text += " — с маской %s это другая подсеть; нужен %s." % [
					expected_mask, expected_ip
				]
			else:
				text += ", нужен %s." % expected_ip

		"dhcp_config":
			var dhcp_device := _device(str(objective.get("device", "")))
			if dhcp_device == null:
				return text
			var expected_start := str(objective.get("start_ip", ""))
			var current_start := dhcp_device.dhcp_start_ip.strip_edges()
			if not current_start.is_empty() and current_start != expected_start:
				text += " Сейчас Start IP: %s" % current_start
				var current_network := _guide_network_for_ip(current_start)
				var expected_network := _guide_network_for_ip(expected_start)
				if not current_network.is_empty() \
						and not expected_network.is_empty() \
						and str(current_network.get("name", "")) \
						!= str(expected_network.get("name", "")):
					text += " — это %s, а нужен %s." % [
						_guide_network_label(current_network), expected_start
					]
				else:
					text += ", нужен %s." % expected_start

		"wireless_config":
			if not bool(objective.get("player_choice", false)):
				return text
			var match_device_id := str(objective.get("match_device", ""))
			if not match_device_id.is_empty():
				var source_device := _device(match_device_id)
				var source_wireless := _wireless_settings_for_device(source_device)
				if source_wireless == null \
						or source_wireless.ssid.strip_edges().is_empty() \
						or source_wireless.psk_passphrase.is_empty():
					return "Сначала настройте %s: придумайте SSID, WPA2-PSK/AES и пароль." % (
						source_device.device_name if source_device != null else "точку доступа"
					)
				var target_device := _device(str(objective.get("device", "")))
				return "Настройте %s: SSID «%s» и пароль «%s» — те же, что на %s." % [
					target_device.device_name if target_device != null else "клиент",
					source_wireless.ssid.strip_edges(),
					source_wireless.psk_passphrase,
					source_device.device_name,
				]
			var own_wireless := _wireless_settings_for_objective(objective)
			if own_wireless != null \
					and not own_wireless.ssid.strip_edges().is_empty() \
					and not own_wireless.psk_passphrase.is_empty():
				text += " Сейчас задано: SSID «%s», пароль «%s»." % [
					own_wireless.ssid.strip_edges(), own_wireless.psk_passphrase
				]
	return text


func _objective_interface(objective: Dictionary) -> DeviceInterface:
	var dev := _device(str(objective.get("device", "")))
	if dev == null:
		return null
	var interface_name := str(objective.get("interface", ""))
	if interface_name.is_empty():
		return dev.get_primary_interface()
	return dev.get_interface(interface_name)


func _wireless_settings_for_device(dev: Device) -> WirelessSettings:
	if dev == null:
		return null
	var network_interface := dev.get_wireless_interface(false)
	if network_interface == null:
		return null
	return network_interface.wireless


func _wireless_settings_for_objective(objective: Dictionary) -> WirelessSettings:
	var dev := _device(str(objective.get("device", "")))
	if dev == null:
		return null
	var interface_name := str(objective.get("interface", ""))
	if interface_name.is_empty():
		return _wireless_settings_for_device(dev)
	var network_interface := dev.get_interface(interface_name)
	if network_interface == null:
		return null
	return network_interface.wireless


func _wireless_choice_error(wireless: WirelessSettings, objective: Dictionary) -> String:
	if wireless == null:
		return "Беспроводной интерфейс не найден."
	if wireless.ssid.strip_edges().is_empty():
		return "SSID не задан."
	if wireless.authentication_mode != str(
		objective.get("auth", WirelessSettings.AUTH_WPA2_PSK)
	):
		return "Нужна аутентификация WPA2-PSK."
	if wireless.encryption_type != str(
		objective.get("encryption", WirelessSettings.ENCRYPTION_AES)
	):
		return "Нужно шифрование AES."
	if wireless.psk_passphrase.is_empty():
		return "Пароль WPA2-PSK не задан."
	return ""


func _wireless_configs_match(a: WirelessSettings, b: WirelessSettings) -> bool:
	if a == null or b == null:
		return false
	return a.ssid.strip_edges() == b.ssid.strip_edges() \
		and a.authentication_mode == b.authentication_mode \
		and a.encryption_type == b.encryption_type \
		and a.psk_passphrase == b.psk_passphrase


func _ipv4_same_subnet(first: String, second: String, mask: String) -> bool:
	if not NetworkValidation.is_valid_ipv4(first) \
			or not NetworkValidation.is_valid_ipv4(second) \
			or not NetworkValidation.is_valid_subnet_mask(mask):
		return false
	var mask_value := NetworkValidation.ipv4_to_int(mask)
	return (
		NetworkValidation.ipv4_to_int(first) & mask_value
	) == (
		NetworkValidation.ipv4_to_int(second) & mask_value
	)


func _guide_network_prefix(value: String) -> String:
	var raw := value.strip_edges()
	if raw.contains("/"):
		raw = raw.split("/")[0]
	if not NetworkValidation.is_valid_ipv4(raw):
		return ""
	var parts := raw.split(".")
	if parts.size() != 4:
		return ""
	return "%s.%s.%s" % [parts[0], parts[1], parts[2]]


func _guide_network_for_ip(ip: String) -> Dictionary:
	var prefix := _guide_network_prefix(ip)
	if prefix.is_empty():
		return {}
	var networks = level_guide.get("networks", [])
	if not networks is Array:
		return {}
	for entry in networks:
		if not entry is Dictionary:
			continue
		if _guide_network_prefix(str(entry.get("subnet", ""))) == prefix:
			return entry
	return {}


func _guide_network_for_device(device_id: String) -> Dictionary:
	if device_id.is_empty():
		return {}
	var networks = level_guide.get("networks", [])
	if not networks is Array:
		return {}
	for entry in networks:
		if not entry is Dictionary:
			continue
		var device_ids = entry.get("devices", [])
		if device_ids is Array and (device_ids as Array).has(device_id):
			return entry
	return {}


func _guide_network_label(entry: Dictionary) -> String:
	var name := str(entry.get("name", ""))
	var subnet := str(entry.get("subnet", ""))
	if name.is_empty():
		return "сеть %s" % subnet
	if name == "Транзит":
		return "транзитная сеть (%s)" % subnet
	return "сеть %s (%s)" % [name, subnet]


func _guide_plan_short() -> String:
	var networks = level_guide.get("networks", [])
	if not networks is Array:
		return ""
	var parts: Array[String] = []
	for entry in networks:
		if not entry is Dictionary:
			continue
		var name := str(entry.get("name", ""))
		var subnet := str(entry.get("subnet", ""))
		if name.is_empty() or subnet.is_empty():
			continue
		parts.append("%s — %s" % [name, subnet])
	return "; ".join(parts)


# --- Подсказки ---

func request_hint() -> Dictionary:
	if objectives.is_empty():
		return {"text": "В этом уровне нет шагов.", "target": {}}

	# Если у игрока открыто окно устройства, сначала подсказываем по шагам
	# этого устройства. Так подсказка помогает текущей работе, а не всегда
	# возвращает к первому пункту списка.
	var current_device := _current_open_device()
	if current_device != null:
		var current_device_id := _device_id(current_device)
		for objective in objectives:
			if objective is Dictionary \
					and not evaluate_objective(objective) \
					and _objective_related_to_device(objective, current_device_id):
				return _hint_for_objective(objective)

	for objective in objectives:
		if objective is Dictionary and not evaluate_objective(objective):
			return _hint_for_objective(objective)
	return {"text": "Все шаги выполнены. Задание завершено!", "target": {}}


func _current_open_device() -> Device:
	if cable_panel == null:
		return null
	var window = cable_panel.current_device_window
	if window == null or not is_instance_valid(window):
		return null
	if window is DeviceWindow and window.device is Device:
		return window.device
	return null


func _objective_related_to_device(objective: Dictionary, device_id: String) -> bool:
	if device_id.is_empty():
		return false
	if str(objective.get("device", "")) == device_id:
		return true
	if str(objective.get("from", "")) == device_id:
		return true
	if str(objective.get("to", "")) == device_id:
		return true
	if str(objective.get("from_device", "")) == device_id:
		return true
	if str(objective.get("to_device", "")) == device_id:
		return true
	if str(objective.get("match_device", "")) == device_id:
		return true
	var related_devices = objective.get("devices", [])
	if related_devices is Array and (related_devices as Array).has(device_id):
		return true

	# Ping по IP тоже относится к устройству-цели.
	var target := str(objective.get("target", "")).strip_edges()
	if not target.is_empty():
		var target_device := _device(device_id)
		if target_device != null and _device_has_ip(target_device, target):
			return true
	return false


func _device_has_ip(device: Device, address: String) -> bool:
	if device == null:
		return false
	for network_interface in device.interfaces:
		if network_interface.ipv4_address == address:
			return true
	return false


func _hint_for_objective(objective: Dictionary) -> Dictionary:
	match str(objective.get("type", "")):
		"module":
			return _hint_for_module(objective)
		"module_count":
			return _hint_for_module_count(objective)
		"connection":
			return _hint_for_connection(objective)
		"power":
			return _hint_for_power(objective)
		"power_all":
			return _hint_for_power_all(objective)
		"static_ip":
			return _hint_for_static_ip(objective)
		"service":
			return _hint_for_service(objective)
		"email_config":
			return _hint_for_email_config(objective)
		"rip_config":
			return _hint_for_rip_config(objective)
		"email_profile":
			return _hint_for_email_profile(objective)
		"email_exchange":
			return _hint_for_email_exchange(objective)
		"http_page":
			return _hint_for_http_page(objective)
		"http_access":
			return _hint_for_http_access(objective)
		"wireless_config":
			return _hint_for_wireless_config(objective)
		"dns_record":
			return _hint_for_dns_record(objective)
		"dhcp_config":
			return _hint_for_dhcp_config(objective)
		"dhcp_lease":
			return _hint_for_dhcp_lease(objective)
		"ping":
			return _hint_for_ping(objective)
	return {"text": "Выполните следующий шаг задания.", "target": {}}


func _hint_for_module(objective: Dictionary) -> Dictionary:
	var dev := _device(str(objective.get("device", "")))
	if dev == null:
		return _hint("Устройство для этого шага не найдено.", {})

	var window = _open_window(dev)
	if window == null:
		if cable_panel != null and int(cable_panel.selected_cable) != -1:
			return _hint(
				"Сначала выключите режим прокладки кабеля: нажмите выбранную иконку ещё раз.",
				{"kind": "cable_button", "cable": int(cable_panel.selected_cable)}
			)
		return _hint(
			"Кликните по %s, чтобы открыть окно устройства." % dev.device_name,
			_world_target(dev)
		)

	if not window.page_physical.visible:
		return _hint("Перейдите на вкладку Physical.", _window_node_target(window, window.tab_physical))

	if dev.is_powered_on:
		return _hint(
			"Выключите %s: нажмите кнопку питания на изображении." % dev.device_name,
			_window_rect_target(window, window.get_power_hint_rect())
		)

	if not dev.has_enabled_interface_kind("ethernet"):
		var required_module := str(objective.get("module", ModuleCatalog.PT_HOST_NM_1CE))
		if not dev.installed_module.is_empty():
			return _hint(
				"В слоте установлен не тот модуль. Извлеките его и поставьте %s." % required_module,
				_window_node_target(window, window.module_slot)
			)
		if not window.modules_panel.is_list_visible():
			return _hint(
				"Разверните список модулей.",
				_window_node_target(window, window.modules_panel.header_button)
			)
		var module_button = window.modules_panel.get_module_button(required_module)
		if module_button != null:
			return _hint(
				"Перетащите %s в слот модуля." % required_module,
				_window_node_target(window, module_button)
			)
		return _hint(
			"Перетащите Ethernet-модуль в слот.",
			_window_node_target(window, window.module_slot)
		)

	return _hint("Ethernet-модуль уже установлен.", _world_target(dev))


func _hint_for_module_count(objective: Dictionary) -> Dictionary:
	var dev := _device(str(objective.get("device", "")))
	if dev == null:
		return _hint("Устройство для этого шага не найдено.", {})
	var required_module := str(objective.get("module", ""))
	var required_count := maxi(1, int(objective.get("count", 1)))

	var window = _open_window(dev)
	if window == null:
		return _hint(
			"Кликните по %s, чтобы открыть окно устройства." % dev.device_name,
			_world_target(dev)
		)
	if not window.page_physical.visible:
		return _hint("Перейдите на вкладку Physical.", _window_node_target(window, window.tab_physical))
	if dev.is_powered_on:
		return _hint(
			"Выключите %s: нажмите кнопку питания на изображении." % dev.device_name,
			_window_rect_target(window, window.get_power_hint_rect())
		)
	if not window.modules_panel.is_list_visible():
		return _hint(
			"Разверните список модулей.",
			_window_node_target(window, window.modules_panel.header_button)
		)
	var module_button = window.modules_panel.get_module_button(required_module)
	if module_button != null:
		return _hint(
			"Перетащите %s в свободные слоты: нужно %d шт." % [required_module, required_count],
			_window_node_target(window, module_button)
		)
	return _hint(
		"Установите %d модулей %s в свободные слоты." % [required_count, required_module],
		_window_node_target(window, window.modules_panel)
	)


func _hint_for_connection(objective: Dictionary) -> Dictionary:
	var from_device := _device(str(objective.get("from", "")))
	var to_device := _device(str(objective.get("to", "")))
	if from_device == null or to_device == null:
		return _hint("Устройства для этого шага не найдены.", {})

	var cable_name := str(objective.get("cable", "straight"))
	if cable_name == "wireless" \
			and not NetworkSimulator.is_wireless_link_secure(from_device, to_device):
		return _hint_for_wireless_security(objective, from_device, to_device)

	var existing = NetworkSimulator.find_connection(from_device, to_device)
	if existing != null:
		if existing.has_method("is_connecting") and existing.is_connecting():
			return _hint(
				"Дождитесь установления беспроводного соединения.",
				_world_target(to_device)
			)
		if not _connection_matches_cable(existing, cable_name):
			return _hint(
				"Удалите неверный кабель: кликните по линии между %s и %s." % [
					from_device.device_name, to_device.device_name
				],
				{"kind": "connection", "connection": existing}
			)
		if cable_name == "wireless" \
				and not NetworkSimulator.is_wireless_link_secure(from_device, to_device):
			return _hint_for_wireless_security(objective, from_device, to_device)
		return _hint(
			"Соединение уже установлено. Проверьте, что оба устройства включены.",
			_world_target(to_device)
		)

	# Для Wi-Fi ручной кабель больше не нужен: после совпадения настроек
	# соединение создаётся автоматически.
	if cable_name == "wireless":
		if not from_device.is_powered_on:
			return _hint(
				"Включите %s." % from_device.device_name,
				_world_target(from_device)
			)
		if not to_device.is_powered_on:
			return _hint(
				"Включите %s." % to_device.device_name,
				_world_target(to_device)
			)
		return _hint(
			"Wi-Fi настроен. Соединение с точкой доступа установится автоматически через несколько секунд.",
			_world_target(to_device)
		)

	var cable_type := _cable_type_from_name(cable_name)
	if cable_type < 0:
		cable_type = NetworkSimulator.CableType.STRAIGHT

	if cable_panel == null:
		return _hint("Панель кабелей недоступна.", {})

	if int(cable_panel.selected_cable) != cable_type:
		return _hint(
			"Выберите %s кабель на панели сверху." % NetworkSimulator.cable_type_label(cable_type),
			{"kind": "cable_button", "cable": cable_type}
		)

	if cable_panel.first_device == null:
		return _hint(
			"Кликните по %s, чтобы начать соединение." % from_device.device_name,
			_world_target(from_device)
		)
	if cable_panel.first_device == from_device:
		return _hint(
			"Теперь кликните по %s." % to_device.device_name,
			_world_target(to_device)
		)
	return _hint(
		"Начните соединение с %s: кликните по нему." % from_device.device_name,
		_world_target(from_device)
	)


func _hint_for_wireless_security(
	objective: Dictionary,
	from_device: Device,
	to_device: Device
) -> Dictionary:
	var ap: Device = from_device if from_device.device_type == "AccessPoint" else to_device
	if ap == null or ap.device_type != "AccessPoint":
		return _hint("Для беспроводного соединения нужна точка доступа.", {})
	var client: Device = to_device if ap == from_device else from_device
	if not ap.is_powered_on:
		return _hint("Включите точку доступа %s." % ap.device_name, _world_target(ap))

	var ap_wireless := _wireless_settings_for_device(ap)
	var client_wireless := _wireless_settings_for_device(client)
	var ap_error := _wireless_choice_error(ap_wireless, objective)

	var fix_device := _wireless_device_to_fix(ap, client)
	var window = _open_window(fix_device)
	if window == null:
		return _hint(
			"Кликните по %s, чтобы открыть окно устройства." % fix_device.device_name,
			_world_target(fix_device)
		)
	if not fix_device.is_powered_on:
		return _hint(
			"Включите %s." % fix_device.device_name,
			_window_rect_target(window, window.get_power_hint_rect())
		)
	if not window.page_config.visible:
		return _hint(
			"Перейдите на вкладку Config.",
			_window_node_target(window, window.tab_config)
		)

	var wireless_interface := fix_device.get_wireless_interface(false)
	var interface_name := (
		wireless_interface.interface_name if wireless_interface != null else "Wireless0"
	)
	window.show_config_interface(interface_name)
	var page = null
	if window.config_panel != null:
		page = window.config_panel.get_interface_page()
	var target := _window_node_target(window, page if page != null else window.config_panel)

	if not ap_error.is_empty() or ap_wireless == null:
		return _hint(
			"Сначала настройте %s: %s Придумайте SSID и пароль, включите WPA2-PSK и AES." % [
				ap.device_name,
				ap_error if not ap_error.is_empty() else "нет беспроводных настроек.",
			],
			target
		)

	var client_ssid := ""
	var client_password := ""
	if client_wireless != null:
		client_ssid = client_wireless.ssid.strip_edges()
		client_password = client_wireless.psk_passphrase
	var current_text := ""
	if not client_ssid.is_empty() or not client_password.is_empty():
		current_text = " Сейчас на %s: SSID «%s»%s." % [
			client.device_name,
			client_ssid if not client_ssid.is_empty() else "не задан",
			(", пароль «%s»" % client_password)
				if not client_password.is_empty() else "",
		]
	return _hint(
		"На %s: SSID «%s», пароль «%s», WPA2-PSK/AES. На %s укажите те же SSID и пароль.%s" % [
			ap.device_name,
			ap_wireless.ssid.strip_edges(),
			ap_wireless.psk_passphrase,
			client.device_name,
			current_text,
		],
		target
	)


func _wireless_device_to_fix(ap: Device, client: Device) -> Device:
	var ap_interface := ap.get_wireless_interface(false)
	if ap_interface == null:
		return ap
	var wireless := ap_interface.wireless
	if wireless.ssid.strip_edges().is_empty() \
			or wireless.authentication_mode != WirelessSettings.AUTH_WPA2_PSK \
			or wireless.encryption_type != WirelessSettings.ENCRYPTION_AES \
			or wireless.psk_passphrase.is_empty():
		return ap
	return client


func _hint_for_static_ip(objective: Dictionary) -> Dictionary:
	var dev := _device(str(objective.get("device", "")))
	if dev == null:
		return _hint("Устройство для этого шага не найдено.", {})
	var interface_name := str(objective.get("interface", ""))
	var network_interface := (
		dev.get_interface(interface_name) if not interface_name.is_empty() else dev.get_primary_interface()
	)
	if network_interface == null:
		return _hint("У устройства нет подходящего интерфейса.", _world_target(dev))

	var problem := _static_ip_problem_text(objective, dev, network_interface)
	var window = _open_window(dev)
	if window == null:
		var opening_text := "Кликните по %s, чтобы открыть окно устройства и вкладку Config." % dev.device_name
		if not problem.is_empty():
			opening_text += " " + problem
		return _hint(opening_text, _world_target(dev))
	if not dev.is_powered_on:
		return _hint(
			"Включите %s." % dev.device_name,
			_window_rect_target(window, window.get_power_hint_rect())
		)
	if not window.page_config.visible:
		return _hint("Перейдите на вкладку Config.", _window_node_target(window, window.tab_config))

	window.show_config_interface(network_interface.interface_name)
	var page = window.config_panel.get_interface_page()
	var target := _window_node_target(window, page if page != null else window.config_panel)

	if network_interface.ipv4_mode != NetworkSettings.IPV4_STATIC:
		return _hint(
			"На %s переключите IPv4 в режим Static." % dev.device_name,
			target
		)

	var required_mask := str(objective.get("mask", "255.255.255.0"))
	var required_gateway := str(objective.get("gateway", ""))
	var required_dns := str(objective.get("dns", ""))
	var current_mask := network_interface.subnet_mask.strip_edges()

	if not problem.is_empty():
		var plan := _guide_plan_short()
		if not plan.is_empty():
			problem += " План сетей: %s." % plan
		return _hint(problem, target)

	var issues: Array[String] = []
	if current_mask != required_mask:
		issues.append("маска сейчас %s, нужна %s" % [current_mask, required_mask])
	var current_gateway := dev.network_settings.gateway_ipv4.strip_edges()
	if not required_gateway.is_empty() and current_gateway != required_gateway:
		issues.append("шлюз сейчас %s, нужен %s" % [
			current_gateway if not current_gateway.is_empty() else "не задан",
			required_gateway,
		])
	var current_dns := dev.network_settings.dns_ipv4.strip_edges()
	if not required_dns.is_empty() and current_dns != required_dns:
		issues.append("DNS сейчас %s, нужен %s" % [
			current_dns if not current_dns.is_empty() else "не задан",
			required_dns,
		])
	if issues.is_empty():
		return _hint("Проверьте адрес, маску, шлюз и DNS на %s." % dev.device_name, target)
	return _hint(
		"На %s адрес верный, но %s." % [dev.device_name, "; ".join(issues)],
		target
	)


func _static_ip_problem_text(
	objective: Dictionary,
	dev: Device,
	network_interface: DeviceInterface
) -> String:
	var required_ip := str(objective.get("ip", ""))
	var required_mask := str(objective.get("mask", "255.255.255.0"))
	var current_ip := network_interface.ipv4_address.strip_edges()
	if current_ip == required_ip:
		return ""
	if current_ip.is_empty():
		return "Укажите на %s (%s) статический IPv4-адрес %s и маску %s." % [
			dev.device_name, network_interface.interface_name, required_ip, required_mask
		]
	var current_network := _guide_network_for_ip(current_ip)
	var expected_network := _guide_network_for_ip(required_ip)
	if not current_network.is_empty() \
			and not expected_network.is_empty() \
			and str(current_network.get("name", "")) \
			!= str(expected_network.get("name", "")):
		return "Сейчас на %s (%s) стоит %s — это %s. Для %s нужен адрес %s." % [
			dev.device_name,
			network_interface.interface_name,
			current_ip,
			_guide_network_label(current_network),
			_guide_network_label(expected_network),
			required_ip,
		]
	if not _ipv4_same_subnet(current_ip, required_ip, required_mask):
		return "Сейчас на %s (%s) стоит %s — с маской %s это другая подсеть. Нужен адрес %s." % [
			dev.device_name,
			network_interface.interface_name,
			current_ip,
			required_mask,
			required_ip,
		]
	return "Сейчас на %s (%s) стоит %s. Нужен адрес %s с маской %s." % [
		dev.device_name,
		network_interface.interface_name,
		current_ip,
		required_ip,
		required_mask,
	]


func _hint_for_service(objective: Dictionary) -> Dictionary:
	var dev := _device(str(objective.get("device", "")))
	if dev == null:
		return _hint("Сервер для этого шага не найден.", {})
	var window = _open_window(dev)
	if window == null:
		return _hint(
			"Кликните по %s, чтобы открыть окно сервера." % dev.device_name,
			_world_target(dev)
		)
	if not dev.is_powered_on:
		return _hint(
			"Включите %s." % dev.device_name,
			_window_rect_target(window, window.get_power_hint_rect())
		)
	var service_name := str(objective.get("service", ""))
	var page_name := "email" if service_name in ["smtp", "pop3"] else service_name
	if service_name == "https":
		page_name = "http"
	if window.services_page != null:
		window.services_page.show_service_page(page_name)
	if not window.page_services.visible:
		return _hint(
			"Перейдите на вкладку Services.",
			_window_node_target(window, window.tab_services)
		)
	return _hint(
		"Включите службу %s на %s." % [service_name.to_upper(), dev.device_name],
		_window_node_target(window, window.services_page)
	)


func _hint_for_email_config(objective: Dictionary) -> Dictionary:
	var dev := _device(str(objective.get("device", "")))
	if dev == null:
		return _hint("Сервер для этого шага не найден.", {})
	var window = _open_window(dev)
	if window == null:
		return _hint(
			"Кликните по %s, чтобы открыть окно сервера." % dev.device_name,
			_world_target(dev)
		)
	if not dev.is_powered_on:
		return _hint(
			"Включите %s." % dev.device_name,
			_window_rect_target(window, window.get_power_hint_rect())
		)
	if window.services_page != null:
		window.services_page.show_service_page("email")
	if not window.page_services.visible:
		return _hint(
			"Перейдите на вкладку Services.",
			_window_node_target(window, window.tab_services)
		)
	return _hint(
		"Включите SMTP/POP3, задайте домен %s и учётные записи." % str(objective.get("domain", "")),
		_window_node_target(window, window.services_page)
	)


func _hint_for_rip_config(objective: Dictionary) -> Dictionary:
	var dev := _device(str(objective.get("device", "")))
	if dev == null:
		return _hint("Маршрутизатор для этого шага не найден.", {})
	var window = _open_window(dev)
	if window == null:
		return _hint(
			"Кликните по %s, чтобы открыть окно маршрутизатора." % dev.device_name,
			_world_target(dev)
		)
	if not dev.is_powered_on:
		return _hint(
			"Включите %s." % dev.device_name,
			_window_rect_target(window, window.get_power_hint_rect())
		)
	if not window.page_config.visible:
		return _hint(
			"Перейдите на вкладку Config.",
			_window_node_target(window, window.tab_config)
		)
	var network_texts: Array[String] = []
	for network in objective.get("networks", []):
		network_texts.append(str(network))
	return _hint(
		"Откройте RIP и добавьте сети: %s." % ", ".join(network_texts),
		_window_node_target(window, window.config_panel.router_rip_button)
	)


func _hint_for_email_profile(objective: Dictionary) -> Dictionary:
	var dev := _device(str(objective.get("device", "")))
	if dev == null:
		return _hint("Устройство для почтового профиля не найдено.", {})
	return _hint_for_desktop_app(
		dev,
		"configure_mail",
		"Откройте Configure Mail и задайте адрес %s, серверы %s и учётную запись %s."
			% [
				str(objective.get("address", "")),
				str(objective.get("incoming", "")),
				str(objective.get("login", "")),
			]
	)


func _hint_for_email_exchange(objective: Dictionary) -> Dictionary:
	var dev := _device(str(objective.get("from_device", "")))
	if dev == null:
		return _hint("Устройство-отправитель не найдено.", {})
	return _hint_for_desktop_app(
		dev,
		"email",
		"Откройте Email, укажите получателя %s, тему «%s» и отправьте письмо."
			% [
				str(objective.get("target_address", "")),
				str(objective.get("subject", "")),
			]
	)


func _hint_for_desktop_app(dev: Device, app_id: String, text: String) -> Dictionary:
	var window = _open_window(dev)
	if window == null:
		return _hint(
			"Кликните по %s, чтобы открыть окно устройства." % dev.device_name,
			_world_target(dev)
		)
	if not dev.is_powered_on:
		return _hint(
			"Включите %s." % dev.device_name,
			_window_rect_target(window, window.get_power_hint_rect())
		)
	if not window.page_desktop.visible:
		return _hint(
			"Перейдите на вкладку Desktop.",
			_window_node_target(window, window.tab_desktop)
		)
	if window.desktop_page != null:
		var tile: Control = window.desktop_page.get_tile_control(app_id)
		if tile != null:
			return _hint(text, _window_node_target(window, tile))
	return _hint(text, _window_node_target(window, window.desktop_page))


func _hint_for_http_page(objective: Dictionary) -> Dictionary:
	var dev := _device(str(objective.get("device", "")))
	if dev == null:
		return _hint("Сервер для этого шага не найден.", {})
	var window = _open_window(dev)
	if window == null:
		return _hint(
			"Кликните по %s, чтобы открыть окно сервера." % dev.device_name,
			_world_target(dev)
		)
	if not dev.is_powered_on:
		return _hint(
			"Включите %s." % dev.device_name,
			_window_rect_target(window, window.get_power_hint_rect())
		)
	if window.services_page != null:
		window.services_page.show_service_page("http")
	if not window.page_services.visible:
		return _hint(
			"Перейдите на вкладку Services.",
			_window_node_target(window, window.tab_services)
		)
	return _hint(
		"Откройте %s и добавьте текст «%s»." % [
			str(objective.get("file", "index.html")),
			str(objective.get("contains", "")),
		],
		_window_node_target(window, window.services_page)
	)


func _hint_for_http_access(objective: Dictionary) -> Dictionary:
	var dev := _device(str(objective.get("from_device", "")))
	if dev == null:
		return _hint("Устройство, с которого нужно открыть сайт, не найдено.", {})
	var url := str(objective.get("url", "http://www.server.ru/index.html"))
	return _hint_for_desktop_app(
		dev,
		"web_browser",
		"Откройте Web Browser и введите адрес %s. Сайт должен открыться через маршрутизаторы." % url
	)


func _hint_for_wireless_config(objective: Dictionary) -> Dictionary:
	var dev := _device(str(objective.get("device", "")))
	if dev == null:
		return _hint("Устройство для этого шага не найдено.", {})
	var window = _open_window(dev)
	if window == null:
		return _hint(
			"Кликните по %s, чтобы открыть окно устройства." % dev.device_name,
			_world_target(dev)
		)
	if not dev.is_powered_on:
		return _hint(
			"Включите %s." % dev.device_name,
			_window_rect_target(window, window.get_power_hint_rect())
		)
	if not window.page_config.visible:
		return _hint(
			"Перейдите на вкладку Config.",
			_window_node_target(window, window.tab_config)
		)
	var interface_name := str(objective.get("interface", ""))
	if interface_name.is_empty():
		var wireless_interface := dev.get_wireless_interface(false)
		interface_name = wireless_interface.interface_name if wireless_interface != null else ""
	if not interface_name.is_empty():
		window.show_config_interface(interface_name)
	var page = window.config_panel.get_interface_page()
	var target := _window_node_target(window, page if page != null else window.config_panel)
	var wireless := _wireless_settings_for_objective(objective)
	if not bool(objective.get("player_choice", false)):
		return _hint(
			"Задайте SSID %s, WPA2-PSK и AES с паролем %s." % [
				str(objective.get("ssid", "")),
				str(objective.get("password", "")),
			],
			target
		)

	var match_device_id := str(objective.get("match_device", ""))
	if not match_device_id.is_empty():
		var source_device := _device(match_device_id)
		var source_wireless := _wireless_settings_for_device(source_device)
		var source_name := source_device.device_name if source_device != null else "точке доступа"
		if source_wireless == null \
				or not _wireless_choice_error(source_wireless, objective).is_empty():
			return _hint(
				"Сначала настройте %s. Придумайте SSID и пароль, включите WPA2-PSK/AES." % source_name,
				_world_target(source_device) if source_device != null else {}
			)
		var current_text := ""
		if wireless != null and not wireless.ssid.strip_edges().is_empty():
			current_text = " Сейчас на %s: SSID «%s»%s." % [
				dev.device_name,
				wireless.ssid.strip_edges(),
				(", пароль «%s»" % wireless.psk_passphrase)
					if not wireless.psk_passphrase.is_empty() else "",
			]
		return _hint(
			"На %s выбраны SSID «%s» и пароль «%s». На %s укажите те же значения и WPA2-PSK/AES.%s" % [
				source_name,
				source_wireless.ssid.strip_edges(),
				source_wireless.psk_passphrase,
				dev.device_name,
				current_text,
			],
			target
		)

	var choice_error := _wireless_choice_error(wireless, objective)
	var distinct_device_id := str(objective.get("distinct_ssid_from", ""))
	if not distinct_device_id.is_empty() and wireless != null:
		var distinct_wireless := _wireless_settings_for_device(_device(distinct_device_id))
		var distinct_name := _device(distinct_device_id).device_name \
			if _device(distinct_device_id) != null else "другой точкой доступа"
		if distinct_wireless != null \
				and distinct_wireless.ssid.strip_edges().to_lower() \
				== wireless.ssid.strip_edges().to_lower():
			choice_error = "SSID совпадает с %s. Для сети B придумайте другое имя." % distinct_name
	if not choice_error.is_empty():
		return _hint(
			"На %s пока не хватает настроек: %s Придумайте SSID (например, OfficeA) и пароль, включите WPA2-PSK и AES." % [
				dev.device_name, choice_error
			],
			target
		)
	return _hint(
		"Настройки %s выглядят корректно. Проверьте, что на клиенте указаны тот же SSID и пароль." % dev.device_name,
		target
	)


func _hint_for_dns_record(objective: Dictionary) -> Dictionary:
	var dev := _device(str(objective.get("device", "")))
	if dev == null:
		return _hint("Сервер для этого шага не найден.", {})
	var window = _open_window(dev)
	if window == null:
		return _hint(
			"Кликните по %s, чтобы открыть окно сервера." % dev.device_name,
			_world_target(dev)
		)
	if not dev.is_powered_on:
		return _hint(
			"Включите %s." % dev.device_name,
			_window_rect_target(window, window.get_power_hint_rect())
		)
	if window.services_page != null:
		window.services_page.show_service_page("dns")
	if not window.page_services.visible:
		return _hint(
			"Перейдите на вкладку Services.",
			_window_node_target(window, window.tab_services)
		)
	var target_node: Control = (
		window.services_page.dns_name_edit if window.services_page != null else window.services_page
	)
	return _hint(
		"Включите DNS и добавьте запись %s → %s." % [
			str(objective.get("name", "")), str(objective.get("address", ""))
		],
		_window_node_target(window, target_node)
	)


func _hint_for_dhcp_config(objective: Dictionary) -> Dictionary:
	var dev := _device(str(objective.get("device", "")))
	if dev == null:
		return _hint("Сервер для этого шага не найден.", {})
	var window = _open_window(dev)
	if window == null:
		var opening_text := "Кликните по %s, чтобы открыть окно сервера и вкладку Services." % dev.device_name
		var expected_start := str(objective.get("start_ip", ""))
		var current_start := dev.dhcp_start_ip.strip_edges()
		if current_start != expected_start and not current_start.is_empty():
			var current_network := _guide_network_for_ip(current_start)
			var expected_network := _guide_network_for_ip(expected_start)
			if not current_network.is_empty() \
					and not expected_network.is_empty() \
					and str(current_network.get("name", "")) \
					!= str(expected_network.get("name", "")):
				opening_text += " Сейчас Start IP %s — это %s, а для %s нужен %s." % [
					current_start,
					_guide_network_label(current_network),
					_guide_network_label(expected_network),
					expected_start,
				]
			else:
				opening_text += " Сейчас Start IP %s, а нужен %s." % [
					current_start, expected_start
				]
		return _hint(opening_text, _world_target(dev))
	if not dev.is_powered_on:
		return _hint(
			"Включите %s." % dev.device_name,
			_window_rect_target(window, window.get_power_hint_rect())
		)
	if window.services_page != null:
		window.services_page.show_service_page("dhcp")
	if not window.page_services.visible:
		return _hint(
			"Перейдите на вкладку Services.",
			_window_node_target(window, window.tab_services)
		)
	var target_node: Control = (
		window.services_page.dhcp_start_edit if window.services_page != null else window.services_page
	)
	var target := _window_node_target(window, target_node)
	var required_start := str(objective.get("start_ip", ""))
	var required_mask := str(objective.get("mask", "255.255.255.0"))
	var required_gateway := str(objective.get("gateway", ""))
	var required_dns := str(objective.get("dns", ""))
	var required_users := int(objective.get("users", -1))
	var issues: Array[String] = []
	if not dev.dhcp_service_enabled:
		issues.append("служба DHCP выключена")
	var current_start := dev.dhcp_start_ip.strip_edges()
	if current_start != required_start:
		if not current_start.is_empty():
			var current_network := _guide_network_for_ip(current_start)
			var expected_network := _guide_network_for_ip(required_start)
			if not current_network.is_empty() \
					and not expected_network.is_empty() \
					and str(current_network.get("name", "")) \
					!= str(expected_network.get("name", "")):
				issues.append(
					"Start IP %s — это %s, а для %s нужен %s" % [
						current_start,
						_guide_network_label(current_network),
						_guide_network_label(expected_network),
						required_start,
					]
				)
			else:
				issues.append("Start IP сейчас %s, нужен %s" % [current_start, required_start])
		else:
			issues.append("Start IP не задан, нужен %s" % required_start)
	if dev.dhcp_subnet_mask != required_mask:
		issues.append("маска сейчас %s, нужна %s" % [
			dev.dhcp_subnet_mask, required_mask
		])
	if dev.dhcp_gateway != required_gateway:
		issues.append("шлюз сейчас %s, нужен %s" % [
			dev.dhcp_gateway if not dev.dhcp_gateway.is_empty() else "не задан",
			required_gateway,
		])
	if dev.dhcp_dns != required_dns:
		issues.append("DNS сейчас %s, нужен %s" % [
			dev.dhcp_dns if not dev.dhcp_dns.is_empty() else "не задан",
			required_dns,
		])
	if required_users >= 0 and dev.dhcp_max_users != required_users:
		issues.append("Maximum Users сейчас %d, нужно %d" % [
			dev.dhcp_max_users, required_users
		])
	if issues.is_empty():
		return _hint("Проверьте, что DHCP включён и пул адресов сохранён.", target)
	return _hint(
		"На %s проверьте DHCP: %s." % [dev.device_name, "; ".join(issues)],
		target
	)


func _hint_for_dhcp_lease(objective: Dictionary) -> Dictionary:
	var lease_devices = objective.get("devices", [])
	var first_failed: Device = null
	if lease_devices is Array:
		for device_id in lease_devices:
			var candidate := _device(str(device_id))
			if candidate == null:
				continue
			var candidate_interface := candidate.get_primary_interface()
			if not candidate.is_operational() \
					or candidate_interface == null \
					or candidate_interface.ipv4_mode != NetworkSettings.IPV4_DHCP \
					or not NetworkValidation.is_valid_ipv4(candidate_interface.ipv4_address):
				first_failed = candidate
				break
	if first_failed == null:
		return _hint("Все клиенты уже получили адреса по DHCP.", {})

	var expected_network := _guide_network_for_device(_device_id(first_failed))
	var server := NetworkSimulator.find_local_dhcp_server(first_failed, true)
	if server == null:
		server = NetworkSimulator.find_local_dhcp_server(first_failed, false)
	if server == null:
		server = _find_configured_dhcp_server()
	if server != null and not server.is_operational():
		var power_window = _open_window(server)
		if power_window == null:
			return _hint(
				"Кликните по %s, чтобы открыть окно сервера." % server.device_name,
				_world_target(server)
			)
		return _hint(
			"Включите %s." % server.device_name,
			_window_rect_target(power_window, power_window.get_power_hint_rect())
		)
	if server == null or server.get_dhcp_pool().is_empty():
		if server == null:
			for candidate in devices_by_id.values():
				if candidate is Device and candidate.device_type == "Server":
					server = candidate
					break
		if server != null:
			var config_window = _open_window(server)
			if config_window == null:
				return _hint(
					"Кликните по %s, чтобы открыть окно сервера." % server.device_name,
					_world_target(server)
				)
			if config_window.services_page != null:
				config_window.services_page.show_service_page("dhcp")
			if not config_window.page_services.visible:
				return _hint(
					"Перейдите на вкладку Services.",
					_window_node_target(config_window, config_window.tab_services)
				)
			var server_target: Control = (
				config_window.services_page.dhcp_start_edit
				if config_window.services_page != null
				else config_window.services_page
			)
			return _hint(
				"Включите DHCP и настройте пул адресов.",
				_window_node_target(config_window, server_target)
			)

	var window = _open_window(first_failed)
	if window == null:
		var opening_text := "Кликните по %s, чтобы открыть окно устройства." % first_failed.device_name
		if not expected_network.is_empty():
			opening_text += " %s должен получить адрес из %s." % [
				first_failed.device_name, _guide_network_label(expected_network)
			]
		return _hint(opening_text, _world_target(first_failed))
	if not first_failed.is_powered_on:
		return _hint(
			"Включите %s." % first_failed.device_name,
			_window_rect_target(window, window.get_power_hint_rect())
		)
	if not window.page_config.visible:
		return _hint("Перейдите на вкладку Config.", _window_node_target(window, window.tab_config))

	var failed_interface := first_failed.get_primary_interface()
	var failed_text := "Проверьте, что интерфейс в режиме DHCP и что есть рабочий путь до DHCP-сервера."
	if not expected_network.is_empty():
		failed_text = "На %s включите DHCP: устройство должно получить адрес из %s." % [
			first_failed.device_name, _guide_network_label(expected_network)
		]
	if failed_interface != null:
		window.show_config_interface(failed_interface.interface_name)
		var current_ip := failed_interface.ipv4_address.strip_edges()
		var current_network := _guide_network_for_ip(current_ip)
		if not current_network.is_empty() \
				and not expected_network.is_empty() \
				and str(current_network.get("name", "")) \
				!= str(expected_network.get("name", "")):
			failed_text += " Сейчас указан %s — это %s." % [
				current_ip, _guide_network_label(current_network)
			]
	var page = window.config_panel.get_interface_page()
	return _hint(
		failed_text,
		_window_node_target(window, page if page != null else window.config_panel)
	)


func _find_configured_dhcp_server() -> Device:
	for candidate in devices_by_id.values():
		if candidate is Device \
				and candidate.device_type == "Server" \
				and candidate.dhcp_service_enabled \
				and candidate.is_operational():
			return candidate
	return null


func _hint_for_power(objective: Dictionary) -> Dictionary:
	var dev := _device(str(objective.get("device", "")))
	if dev == null:
		return _hint("Устройство для этого шага не найдено.", {})

	var window = _open_window(dev)
	var want_on := bool(objective.get("on", true))

	if dev.is_powered_on != want_on:
		if window == null:
			return _hint(
				"Кликните по %s, чтобы открыть окно, и нажмите кнопку питания." % dev.device_name,
				_world_target(dev)
			)
		return _hint(
			"Нажмите кнопку питания на изображении %s." % dev.device_name,
			_window_rect_target(window, window.get_power_hint_rect())
		)

	if want_on and dev.device_type == "Switch" and dev.is_booting:
		# Во время загрузки подсказка только текстовая: стрелка и
		# кольцо здесь отвлекают и не помогают игроку.
		return _hint(
			"%s загружается. Подождите около 10 секунд." % dev.device_name,
			{}
		)

	return _hint("Состояние питания уже верное.", _world_target(dev))


func _hint_for_power_all(objective: Dictionary) -> Dictionary:
	var power_ids = objective.get("devices", [])
	if power_ids is Array:
		for device_id in power_ids:
			var dev := _device(str(device_id))
			if dev != null and not dev.is_operational():
				return _hint_for_power({"device": str(device_id), "on": true, "booted": true})
	return _hint("Все устройства уже включены и готовы.", {})


func _hint_for_ping(objective: Dictionary) -> Dictionary:
	var dev := _device(str(objective.get("from", "")))
	var target_address := str(objective.get("target", ""))
	if dev == null:
		return _hint("Устройство для ping не найдено.", {})

	var key := _ping_key(_device_id(dev), target_address)
	var attempted := _ping_results.has(key)
	if attempted and not bool(_ping_results.get(key, false)):
		if not NetworkValidation.is_valid_ipv4(target_address):
			var resolved := NetworkSimulator.resolve_hostname(dev, target_address)
			if not bool(resolved.get("ok", false)):
				return _hint_for_dns_failure(dev, target_address)
		var failed_text := "Пакет не прошёл. Проверьте питание, кабели и адреса, затем повторите ping %s." % target_address
		var source_interface := dev.get_primary_interface()
		var expected_network := _guide_network_for_device(_device_id(dev))
		if source_interface != null:
			var source_ip := source_interface.ipv4_address.strip_edges()
			if not source_ip.is_empty():
				var source_network := _guide_network_for_ip(source_ip)
				if not expected_network.is_empty():
					failed_text += " Сейчас у %s адрес %s" % [dev.device_name, source_ip]
					if not source_network.is_empty() \
							and str(source_network.get("name", "")) \
							!= str(expected_network.get("name", "")):
						failed_text += " — это %s, а нужен адрес из %s." % [
							_guide_network_label(source_network),
							_guide_network_label(expected_network),
						]
					else:
						failed_text += ", нужен адрес из %s." % _guide_network_label(expected_network)
			elif not expected_network.is_empty():
				failed_text += " У %s должен быть адрес из %s." % [
					dev.device_name, _guide_network_label(expected_network)
				]
		var target_network := _guide_network_for_ip(target_address)
		if not target_network.is_empty():
			failed_text += " Цель %s находится в %s." % [
				target_address, _guide_network_label(target_network)
			]
		return _hint(failed_text, _world_target(dev))

	var window = _open_window(dev)
	if window == null:
		return _hint(
			"Кликните по %s, откройте Desktop и Command Prompt." % dev.device_name,
			_world_target(dev)
		)

	if not window.page_desktop.visible:
		return _hint("Перейдите на вкладку Desktop.", _window_node_target(window, window.tab_desktop))

	var command_prompt = window.desktop_page.get_app_content("command_prompt")
	if command_prompt == null:
		var tile = window.desktop_page.get_tile_control("command_prompt")
		if tile != null:
			return _hint(
				"Откройте Command Prompt двойным кликом по иконке.",
				_window_node_target(window, tile)
			)
		return _hint(
			"Откройте Command Prompt на рабочем столе.",
			_window_node_target(window, window.desktop_page)
		)

	var input = command_prompt.get_node_or_null(
		"TerminalPanel/TerminalMargin/TerminalVBox/PromptRow/Input"
	)
	if input is Control:
		return _hint(
			"Введите ping %s и нажмите Enter." % target_address,
			_window_node_target(window, input)
		)
	return _hint(
		"Введите ping %s в Command Prompt." % target_address,
		_window_node_target(window, command_prompt)
	)


func _hint_for_dns_failure(dev: Device, target: String) -> Dictionary:
	var server := _find_configured_dns_server()
	if server == null:
		for candidate in devices_by_id.values():
			if candidate is Device and candidate.device_type == "Server":
				server = candidate
				break
	if server == null:
		return _hint(
			"Настройте DNS-сервер, DNS-записи и DNS-сервер в DHCP, затем повторите ping %s." % target,
			_world_target(dev)
		)

	var window = _open_window(server)
	if window == null:
		return _hint(
			"Кликните по %s, чтобы открыть окно сервера." % server.device_name,
			_world_target(server)
		)
	if not server.is_powered_on:
		return _hint(
			"Включите %s." % server.device_name,
			_window_rect_target(window, window.get_power_hint_rect())
		)
	if window.services_page != null:
		window.services_page.show_service_page("dns")
	if not window.page_services.visible:
		return _hint(
			"Перейдите на вкладку Services.",
			_window_node_target(window, window.tab_services)
		)
	var target_node: Control = (
		window.services_page.dns_name_edit if window.services_page != null else window.services_page
	)
	return _hint(
		"Проверьте службу DNS, запись %s и DNS-сервер, выдаваемый DHCP." % target,
		_window_node_target(window, target_node)
	)


func _find_configured_dns_server() -> Device:
	for candidate in devices_by_id.values():
		if candidate is Device \
				and candidate.device_type == "Server" \
				and candidate.dns_service_enabled \
				and candidate.is_operational():
			return candidate
	return null


func _hint(text: String, target: Dictionary) -> Dictionary:
	return {"text": text, "target": target}


func _world_target(device: Device) -> Dictionary:
	return {"kind": "world", "device": device}


func _window_node_target(window: DeviceWindow, node: Control) -> Dictionary:
	return {"kind": "window", "window": window, "node": node}


func _window_rect_target(window: DeviceWindow, rect: Rect2) -> Dictionary:
	return {"kind": "window_rect", "window": window, "rect": rect}


func _open_window(device: Device) -> DeviceWindow:
	if cable_panel == null:
		return null
	var window = cable_panel.current_device_window
	if window == null or not is_instance_valid(window):
		return null
	if not window is DeviceWindow:
		return null
	if window.device != device:
		return null
	return window


func show_hint_target(target: Dictionary) -> void:
	if task_panel == null:
		return
	task_panel.hide_hint_arrow()
	hide_device_window_hint()
	if target.is_empty():
		return

	match str(target.get("kind", "")):
		"world":
			var device = target.get("device")
			if device is Node2D and is_instance_valid(device):
				_focus_main_window()
				task_panel.show_world_hint(device)
		"cable_button":
			if cable_panel != null:
				var button = cable_panel.get_cable_button(int(target.get("cable", -1)))
				if button != null:
					_focus_main_window()
					task_panel.show_control_hint(button)
		"connection":
			var connection = target.get("connection")
			if connection != null and is_instance_valid(connection):
				var from_device = connection.from_device
				var to_device = connection.to_device
				if from_device != null and to_device != null:
					var point: Vector2 = (
						from_device.global_position + to_device.global_position
					) * 0.5
					_focus_main_window()
					task_panel.show_world_point(point)
		"window":
			var window = target.get("window")
			var node = target.get("node")
			if window != null and is_instance_valid(window) and node is Control:
				_focus_hint_window(window)
				window.show_hint_node(node)
		"window_rect":
			var window = target.get("window")
			var rect: Rect2 = target.get("rect", Rect2())
			if window != null and is_instance_valid(window):
				_focus_hint_window(window)
				window.show_hint_rect(rect)


func _focus_main_window() -> void:
	var main_window := get_window()
	if main_window != null and is_instance_valid(main_window):
		main_window.grab_focus()


# Окно с подсказкой должно оказаться поверх остальных окон устройства.
func _focus_hint_window(window: Window) -> void:
	if window == null or not is_instance_valid(window):
		return
	# grab_focus() одновременно поднимает окно поверх остальных.
	window.grab_focus()


func hide_device_window_hint() -> void:
	if cable_panel == null:
		return
	var window = cable_panel.current_device_window
	if window != null and is_instance_valid(window) and window.has_method("hide_hint"):
		window.hide_hint()
