extends Node

# Типы кабелей
enum CableType {
	STRAIGHT,   # прямой (PC↔Switch, Switch↔Router)
	CROSSOVER,  # кроссовер (PC↔PC, Switch↔Switch, Router↔Router)
	WIRELESS,   # беспроводной (к Wi-Fi точке)
	FIBER       # оптоволокно
}

# Устройства, которые подключаются к сети как оконечные узлы.
const END_DEVICE_TYPES: Array[String] = ["PC", "Laptop", "Tablet", "Printer", "Server"]

# Клиенты, которые могут автоматически подключаться к точке доступа.
const WIRELESS_CLIENT_TYPES: Array[String] = ["PC", "Laptop", "Tablet"]

# Параметры учебной модели ping.
const PING_DEFAULT_COUNT := 5
const PING_MAX_COUNT := 10
const PING_TTL_START := 128

# Метка на связи, созданной автоматически по Wi-Fi.
const AUTO_WIRELESS_META := "auto_wireless"

# Таблица совместимости: тип устройства + тип устройства -> допустимые кабели.
# Ключ пары строится по алфавиту, поэтому порядок кликов не важен.
# Значения: straight, crossover, wireless, fiber.
const CABLE_RULES := {
	"PC|PC": {
		"straight": false,
		"crossover": true,
		"wireless": false,
		"fiber": false,
	},
	"PC|Switch": {
		"straight": true,
		"crossover": false,
		"wireless": false,
		"fiber": false,
	},
	"PC|Router": {
		"straight": false,
		"crossover": true,
		"wireless": false,
		"fiber": false,
	},
	"Switch|Switch": {
		"straight": false,
		"crossover": true,
		"wireless": false,
		"fiber": false,
	},
	"Router|Switch": {
		"straight": true,
		"crossover": false,
		"wireless": false,
		"fiber": true,
	},
	"Router|Router": {
		"straight": false,
		"crossover": true,
		"wireless": false,
		"fiber": true,
	},
	"AccessPoint|PC": {
		"straight": false,
		"crossover": false,
		"wireless": true,
		"fiber": false,
	},
	"AccessPoint|Switch": {
		"straight": true,
		"crossover": false,
		"wireless": false,
		"fiber": false,
	},
	"AccessPoint|Router": {
		"straight": true,
		"crossover": false,
		"wireless": false,
		"fiber": false,
	},
	"AccessPoint|AccessPoint": {
		"straight": false,
		"crossover": true,
		"wireless": false,
		"fiber": false,
	},
}

# Список всех устройств уровня
var devices: Array = []

# Список всех связей уровня
var connections: Array = []

# Выданные DHCP-адреса: { instance_id клиента: IPv4 }.
var _dhcp_leases: Dictionary = {}

# ARP-кэш: { "instance_id|интерфейс|source_ip|next_hop": true }.
# Первый ICMP-запрос при холодном ARP теряется, как в Cisco: к моменту
# следующего запроса нужный MAC-адрес уже известен.
var _arp_cache: Dictionary = {}

# Автоматическое подключение Wi-Fi выполняется один раз за кадр.
var _wireless_refresh_queued := false
var _wireless_refreshing := false

# Сигналы
signal devices_changed
signal connections_changed
signal connection_activated(connection)
# Испускается только Command Prompt после команды ping.
# Уровень использует его для галочки в задании; служебные проверки пути
# вызывают ping_ipv4() напрямую и сигнал не создают.
signal ping_checked(source, target_address, ok)
# Успешная загрузка HTTP/HTTPS-страницы через Web Browser.
# Уровень использует событие для задания «откройте сайт из другой сети».
signal website_accessed(source, target_device, url)

# Command Prompt сообщает уровню о реальной команде ping через этот метод.
# Сигнал остаётся публичным для других слушателей.
func notify_ping_checked(source, target_address: String, ok: bool) -> void:
	ping_checked.emit(source, target_address, ok)


# Успешные запросы Web Browser. Храним только факт доступа, а не содержимое:
# актуальность страницы уровень проверяет по самому HTTP-серверу.
var website_accesses: Array[Dictionary] = []


func record_website_access(
	source: Device,
	target_device: Device,
	path: String,
	url: String
) -> void:
	if source == null or target_device == null:
		return
	var normalized_path := path.strip_edges().trim_prefix("/")
	if normalized_path.is_empty():
		normalized_path = "index.html"
	website_accesses.append({
		"source": source,
		"target": target_device,
		"path": normalized_path,
		"url": url,
	})
	website_accessed.emit(source, target_device, url)


func has_website_access(source: Device, target_device: Device, path: String) -> bool:
	if source == null or target_device == null:
		return false
	var normalized_path := path.strip_edges().trim_prefix("/")
	if normalized_path.is_empty():
		normalized_path = "index.html"
	for entry in website_accesses:
		if not (entry is Dictionary):
			continue
		if entry.get("source") != source or entry.get("target") != target_device:
			continue
		if str(entry.get("path", "")) == normalized_path:
			return true
	return false


func register_device(device) -> void:
	if device == null or not is_instance_valid(device):
		return
	if device in devices:
		return
	devices.append(device)
	_connect_device_signals(device)
	devices_changed.emit()
	_queue_wireless_refresh()

func unregister_device(device) -> void:
	_disconnect_device_signals(device)
	devices.erase(device)
	_arp_cache.clear()
	devices_changed.emit()
	_queue_wireless_refresh()


# --- Автоматическое подключение Wi-Fi -------------------------------------

func _connect_device_signals(device) -> void:
	if device == null or not is_instance_valid(device):
		return
	if device.has_signal("configuration_changed") \
			and not device.configuration_changed.is_connected(_on_device_wireless_state_changed):
		device.configuration_changed.connect(_on_device_wireless_state_changed)
	if device.has_signal("interfaces_changed") \
			and not device.interfaces_changed.is_connected(_on_device_wireless_state_changed):
		device.interfaces_changed.connect(_on_device_wireless_state_changed)
	if device.has_signal("power_changed") \
			and not device.power_changed.is_connected(_on_device_power_changed):
		device.power_changed.connect(_on_device_power_changed)


func _disconnect_device_signals(device) -> void:
	if device == null or not is_instance_valid(device):
		return
	if device.has_signal("configuration_changed") \
			and device.configuration_changed.is_connected(_on_device_wireless_state_changed):
		device.configuration_changed.disconnect(_on_device_wireless_state_changed)
	if device.has_signal("interfaces_changed") \
			and device.interfaces_changed.is_connected(_on_device_wireless_state_changed):
		device.interfaces_changed.disconnect(_on_device_wireless_state_changed)
	if device.has_signal("power_changed") \
			and device.power_changed.is_connected(_on_device_power_changed):
		device.power_changed.disconnect(_on_device_power_changed)


func _on_device_wireless_state_changed() -> void:
	_queue_wireless_refresh()


func _on_device_power_changed(_is_on: bool) -> void:
	_queue_wireless_refresh()


func _queue_wireless_refresh() -> void:
	if _wireless_refresh_queued:
		return
	_wireless_refresh_queued = true
	call_deferred("refresh_wireless_connections")


# Настроенные и включённые Wi-Fi клиенты подключаются к точке доступа сами.
# Ручной беспроводной кабель остаётся доступен как запасной вариант.
func refresh_wireless_connections() -> void:
	_wireless_refresh_queued = false
	if _wireless_refreshing:
		return
	_wireless_refreshing = true

	var access_points: Array = []
	var clients: Array = []
	for candidate in devices:
		if candidate == null or not is_instance_valid(candidate):
			continue
		var type_name := str(candidate.device_type)
		if type_name == "AccessPoint":
			access_points.append(candidate)
		elif WIRELESS_CLIENT_TYPES.has(type_name):
			clients.append(candidate)

	# Сначала убираем автосвязи, которые перестали быть корректными:
	# выключили устройство, изменили SSID/пароль или убрали Wi-Fi модуль.
	for connection in connections.duplicate():
		if connection == null or not is_instance_valid(connection):
			continue
		if not bool(connection.get_meta(AUTO_WIRELESS_META, false)):
			continue
		if _is_auto_wireless_connection_valid(
				connection.from_device, connection.to_device
		):
			continue
		remove_connection(connection)
		connection.queue_free()

	# Затем создаём недостающие связи. Уже существующую ручную связь не трогаем.
	for ap in access_points:
		for client in clients:
			if not _should_auto_connect_wireless(ap, client):
				continue
			if find_connection(ap, client) != null:
				continue
			_create_auto_wireless_connection(ap, client)

	_wireless_refreshing = false


func _should_auto_connect_wireless(ap, client) -> bool:
	return _is_wireless_pair_ready(ap, client)


func _is_auto_wireless_connection_valid(a, b) -> bool:
	if a == null or b == null or not is_instance_valid(a) or not is_instance_valid(b):
		return false
	var ap = a if str(a.device_type) == "AccessPoint" else b
	var client = b if ap == a else a
	return _is_wireless_pair_ready(ap, client)


func _is_wireless_pair_ready(ap, client) -> bool:
	if ap == null or client == null or not is_instance_valid(ap) or not is_instance_valid(client):
		return false
	if str(ap.device_type) != "AccessPoint":
		return false
	if not WIRELESS_CLIENT_TYPES.has(str(client.device_type)):
		return false
	if not _is_operational(ap) or not _is_operational(client):
		return false
	var pair_rules: Dictionary = _get_pair_rules(ap, client)
	if not bool(pair_rules.get("wireless", false)):
		return false
	if not _is_wireless_capable(ap) or not _is_wireless_capable(client):
		return false
	return is_wireless_link_secure(ap, client)


func _create_auto_wireless_connection(ap, client) -> void:
	var scene := load("res://scenes/Connection.tscn")
	if scene == null:
		return
	var parent = ap.get_parent()
	if parent == null:
		parent = get_tree().current_scene
	if parent == null:
		return

	var connection = scene.instantiate()
	connection.set_meta(AUTO_WIRELESS_META, true)
	parent.add_child(connection)
	connection.setup(ap, client, CableType.WIRELESS)
	add_connection(connection)


func add_connection(connection) -> void:
	if connection not in connections:
		connections.append(connection)
		if connection.has_signal("connection_activated"):
			connection.connection_activated.connect(_on_connection_activated.bind(connection))
		_arp_cache.clear()
		connections_changed.emit()

func _on_connection_activated(connection) -> void:
	connection_activated.emit(connection)

func remove_connection(connection) -> void:
	connections.erase(connection)
	_arp_cache.clear()
	connections_changed.emit()

# Очистить всё (при загрузке нового уровня)
func clear() -> void:
	for device in devices:
		_disconnect_device_signals(device)
	devices.clear()
	connections.clear()
	_dhcp_leases.clear()
	_arp_cache.clear()
	website_accesses.clear()
	_wireless_refresh_queued = false
	_wireless_refreshing = false
	devices_changed.emit()
	connections_changed.emit()


# Сбросить ARP-кэш, например после изменения IP/MAC или перед тестом
# холодного старта. Следующий ping снова потеряет первый запрос.
func clear_arp_cache() -> void:
	_arp_cache.clear()


# Выдать DHCP-адреса всем клиентам, которые находятся в режиме DHCP
# и имеют рабочий путь до включённого DHCP-сервера.
func refresh_dhcp_leases() -> void:
	var servers: Array = []
	for candidate in devices:
		if candidate == null or not is_instance_valid(candidate):
			continue
		if str(candidate.device_type) != "Server":
			continue
		if not candidate.dhcp_service_enabled or not _is_operational(candidate):
			continue
		servers.append(candidate)

	for client in devices:
		if client == null or not is_instance_valid(client):
			continue
		for interface_name in client.get_interface_names():
			var network_interface: DeviceInterface = client.get_interface(interface_name)
			if network_interface == null or network_interface.ipv4_mode != NetworkSettings.IPV4_DHCP:
				continue
			# Локальный DHCP-сервер обслуживает только Ethernet и Wi-Fi.
			# Сотовый модем получает адрес у провайдера, а Bluetooth не является
			# IP-интерфейсом для DHCP; иначе планшет занимал бы несколько аренд.
			if network_interface.interface_kind != "ethernet" \
					and network_interface.interface_kind != "wireless":
				continue
			if not _is_operational(client):
				network_interface.ipv4_address = ""
				continue

			var server = _find_dhcp_server(client, servers)
			if server == null:
				network_interface.ipv4_address = ""
				continue

			var lease := _get_or_assign_dhcp_lease(client, network_interface, server)
			if lease.is_empty():
				network_interface.ipv4_address = ""
				continue
			network_interface.ipv4_address = lease
			network_interface.subnet_mask = server.dhcp_subnet_mask
			client.network_settings.gateway_ipv4 = server.dhcp_gateway
			client.network_settings.dns_ipv4 = server.dhcp_dns


func _find_dhcp_server(client, servers: Array):
	for server in servers:
		# DHCP не проходит через маршрутизатор: сервер обслуживает только
		# свой широковещательный домен. _find_l2_path не пропускает пакеты
		# сквозь маршрутизаторы, поэтому один сервер из сети A не выдаёт
		# адреса клиентам B и C.
		var path := _find_l2_path(client, server, true)
		if path.is_empty():
			continue
		return server
	return null


func _path_contains_router(path: Array) -> bool:
	for node in path:
		if node is Device and node.device_type == "Router":
			return true
	return false


# Подсказка должна вести к серверу из той же сети, а не к первому
# настроенному серверу уровня. require_configured=false ищет любой сервер
# в локальном сегменте, даже если он ещё выключен или не настроен.
func find_local_dhcp_server(client: Device, require_configured: bool = true) -> Device:
	if client == null or not is_instance_valid(client):
		return null
	for server in devices:
		if server == null or not is_instance_valid(server):
			continue
		if not (server is Device) or str(server.device_type) != "Server":
			continue
		if require_configured \
				and (not server.dhcp_service_enabled or not _is_operational(server)):
			continue
		var path := _find_l2_path(client, server, false)
		if path.is_empty():
			continue
		return server
	return null


func _get_or_assign_dhcp_lease(
	client: Device,
	own_interface: DeviceInterface,
	server: Device
) -> String:
	var pool: Array[String] = server.get_dhcp_pool()
	if pool.is_empty():
		return ""

	var client_id: int = client.get_instance_id()
	var existing := str(_dhcp_leases.get(client_id, ""))
	var used := _collect_used_ipv4(client, own_interface)
	if not existing.is_empty() and pool.has(existing) and not used.has(existing):
		return existing

	for candidate in pool:
		if used.has(candidate):
			continue
		_dhcp_leases[client_id] = candidate
		return candidate
	return ""


func _collect_used_ipv4(client, own_interface: DeviceInterface) -> Dictionary:
	var used: Dictionary = {}
	for candidate in devices:
		if candidate == null or not is_instance_valid(candidate):
			continue
		for interface_name in candidate.get_interface_names():
			var network_interface: DeviceInterface = candidate.get_interface(interface_name)
			if network_interface == null or network_interface == own_interface:
				continue
			if not network_interface.ipv4_address.is_empty():
				used[network_interface.ipv4_address] = true
	return used


# Разрешение имени через включённый DNS-сервер. Это математическая
# проверка записей и доступности сервера, а не имитация DNS-пакетов.
func resolve_hostname(source: Device, target: String) -> Dictionary:
	var text := target.strip_edges()
	if NetworkValidation.is_valid_ipv4(text):
		return {"ok": true, "address": text}
	if source == null or not is_instance_valid(source):
		return {"ok": false, "error": "Устройство недоступно."}
	if text.is_empty():
		return {"ok": false, "error": "Не задано имя хоста."}

	refresh_dhcp_leases()
	var source_dns := source.network_settings.dns_ipv4.strip_edges()
	if source_dns.is_empty():
		return {"ok": false, "error": "У устройства не задан DNS-сервер."}

	var dns_server_found := false
	for candidate in devices:
		if candidate == null or not is_instance_valid(candidate):
			continue
		if str(candidate.device_type) != "Server":
			continue
		if not candidate.dns_service_enabled or not _is_operational(candidate):
			continue
		var server_ip: String = candidate.get_primary_ipv4_address()
		if server_ip != source_dns:
			continue
		dns_server_found = true
		var key := text.to_lower()
		if not candidate.dns_records.has(key):
			continue
		if source != candidate:
			var dns_route := calculate_ping_route(source, server_ip)
			if not bool(dns_route.get("success", false)):
				return {
					"ok": false,
					"error": "DNS-сервер %s недоступен. %s" % [
						candidate.device_name,
						str(dns_route.get("error_msg", "")),
					],
				}
		candidate.dns_cache[key] = str(candidate.dns_records[key])
		return {
			"ok": true,
			"address": str(candidate.dns_records[key]),
			"server": candidate,
		}

	if not dns_server_found:
		return {
			"ok": false,
			"error": "DNS-сервер %s не найден или выключен." % source_dns,
		}
	return {
		"ok": false,
		"error": "Не удалось разрешить имя %s. Проверьте DNS-записи." % text,
	}


func ping_host(source: Device, target: String) -> Dictionary:
	var resolved := resolve_hostname(source, target)
	if not bool(resolved.get("ok", false)):
		return {
			"ok": false,
			"reason": str(resolved.get("error", "Не удалось разрешить имя.")),
			"address": "",
			"target": target,
			"path": [source] if source != null else [],
			"error_device": source,
		}
	var address := str(resolved.get("address", ""))
	var result := ping_ipv4(source, address)
	result["address"] = address
	result["target"] = target
	return result


# Найти связь между двумя устройствами (если есть)
func find_connection(a, b):
	for c in connections:
		if not is_instance_valid(c):
			continue
		if (c.from_device == a and c.to_device == b) or \
		   (c.from_device == b and c.to_device == a):
			return c
	return null

# Найти уже активную связь (беспроводная связь появляется не сразу)
func find_active_connection(a, b):
	var c = find_connection(a, b)
	if c == null:
		return null
	if c.has_method("is_active") and not c.is_active():
		return null
	return c

func cable_type_name(cable_type: int) -> String:
	match cable_type:
		CableType.STRAIGHT:
			return "straight"
		CableType.CROSSOVER:
			return "crossover"
		CableType.WIRELESS:
			return "wireless"
		CableType.FIBER:
			return "fiber"
	return ""


func cable_type_label(cable_type: int) -> String:
	match cable_type:
		CableType.STRAIGHT:
			return "прямой"
		CableType.CROSSOVER:
			return "кроссоверный"
		CableType.WIRELESS:
			return "беспроводной"
		CableType.FIBER:
			return "оптоволоконный"
	return "неизвестный"


func cable_type_instrumental(cable_type: int) -> String:
	match cable_type:
		CableType.STRAIGHT:
			return "прямым"
		CableType.CROSSOVER:
			return "кроссоверным"
		CableType.WIRELESS:
			return "беспроводным"
		CableType.FIBER:
			return "оптоволоконным"
	return "неизвестным"


func _pair_key(a, b) -> String:
	var types: Array[String] = [str(a.device_type), str(b.device_type)]
	types.sort()
	return "%s|%s" % [types[0], types[1]]


func _get_pair_rules(a, b) -> Dictionary:
	var key := _pair_key(a, b)
	if CABLE_RULES.has(key):
		return CABLE_RULES[key]
	return _default_pair_rules(str(a.device_type), str(b.device_type))


# Правила для новых типов устройств. Явные записи CABLE_RULES имеют приоритет.
func _default_pair_rules(type_a: String, type_b: String) -> Dictionary:
	var rules := {
		"straight": false,
		"crossover": false,
		"wireless": false,
		"fiber": false,
	}
	var has_hub := type_a == "Hub" or type_b == "Hub"
	var has_ap := type_a == "AccessPoint" or type_b == "AccessPoint"
	var has_switch := type_a == "Switch" or type_b == "Switch"
	var has_router := type_a == "Router" or type_b == "Router"
	var a_end := END_DEVICE_TYPES.has(type_a)
	var b_end := END_DEVICE_TYPES.has(type_b)

	if has_hub:
		# Для учебной топологии разрешаем и прямой, и кроссовер между хабами:
		# современные порты Auto-MDI/X работают в обоих случаях.
		rules["straight"] = true
		rules["crossover"] = type_a == "Hub" and type_b == "Hub"
		return rules

	if has_ap:
		var other := type_b if type_a == "AccessPoint" else type_a
		if other in ["PC", "Laptop", "Tablet"]:
			rules["wireless"] = true
		elif other == "AccessPoint":
			rules["crossover"] = true
		else:
			rules["straight"] = true
		return rules

	if has_switch:
		var other := type_b if type_a == "Switch" else type_a
		if END_DEVICE_TYPES.has(other):
			rules["straight"] = true
		elif other == "Router":
			rules["straight"] = true
			rules["fiber"] = true
		elif other == "Switch":
			rules["crossover"] = true
		return rules

	if has_router:
		var other := type_b if type_a == "Router" else type_a
		if END_DEVICE_TYPES.has(other) or other == "Router":
			rules["crossover"] = true
		return rules

	if a_end and b_end:
		rules["crossover"] = true
		return rules

	return {}


# Проверить: можно ли соединить эти два устройства выбранным кабелем?
# Возвращает Dictionary: {ok: bool, reason: String}.
# Проверка двухуровневая:
# 1) таблица типов устройств;
# 2) наличие подходящего физического интерфейса у обоих устройств.
func can_connect(a, b, cable_type: int = CableType.STRAIGHT) -> Dictionary:
	if a == null or b == null or not is_instance_valid(a) or not is_instance_valid(b):
		return {"ok": false, "reason": "Устройство недоступно"}
	if a == b:
		return {"ok": false, "reason": "Нельзя соединить устройство с самим собой"}
	var existing = find_connection(a, b)
	if existing != null:
		if existing.has_method("is_connecting") and existing.is_connecting():
			return {"ok": false, "reason": "Соединение уже устанавливается"}
		return {"ok": false, "reason": "Уже соединены"}

	var cable_name := cable_type_name(cable_type)
	if cable_name.is_empty():
		return {"ok": false, "reason": "Неизвестный тип кабеля"}

	var pair_rules: Dictionary = _get_pair_rules(a, b)
	if pair_rules.is_empty():
		return {
			"ok": false,
			"reason": "Неверный кабель: для пары %s ↔ %s нет подходящего правила." % [
				a.device_name, b.device_name
			],
		}
	if not bool(pair_rules.get(cable_name, false)):
		return {
			"ok": false,
			"reason": "Неверный кабель: %s ↔ %s нельзя соединять %s кабелем." % [
				a.device_name, b.device_name, cable_type_instrumental(cable_type)
			],
		}

	var interface_error := _validate_cable_interfaces(a, b, cable_type)
	if not interface_error.is_empty():
		return {"ok": false, "reason": interface_error}
	return {"ok": true, "reason": ""}


func _validate_cable_interfaces(a, b, cable_type: int) -> String:
	match cable_type:
		CableType.STRAIGHT, CableType.CROSSOVER:
			if not _has_enabled_interface_kind(a, "ethernet"):
				return "Неверный кабель: у %s нет Ethernet-порта. Установите Ethernet-модуль." % a.device_name
			if not _has_enabled_interface_kind(b, "ethernet"):
				return "Неверный кабель: у %s нет Ethernet-порта. Установите Ethernet-модуль." % b.device_name
		CableType.FIBER:
			if not _has_enabled_interface_kind(a, "fiber"):
				return "Неверный кабель: у %s нет Fiber-порта." % a.device_name
			if not _has_enabled_interface_kind(b, "fiber"):
				return "Неверный кабель: у %s нет Fiber-порта." % b.device_name
		CableType.WIRELESS:
			if not _is_wireless_capable(a):
				return "Неверный кабель: у %s нет беспроводного интерфейса." % a.device_name
			if not _is_wireless_capable(b):
				return "Неверный кабель: у %s нет беспроводного интерфейса." % b.device_name
	return ""


func _has_enabled_interface_kind(device, kind: String) -> bool:
	if device == null or not is_instance_valid(device):
		return false
	if device.has_method("has_enabled_interface_kind"):
		return device.has_enabled_interface_kind(kind)
	return false


func _is_wireless_capable(device) -> bool:
	if device == null or not is_instance_valid(device):
		return false
	if str(device.device_type) == "AccessPoint":
		return true
	return _has_enabled_interface_kind(device, "wireless")


func _is_operational(device) -> bool:
	if device == null or not is_instance_valid(device):
		return false
	if device.has_method("is_operational"):
		return device.is_operational()
	return bool(device.is_powered_on)


func wireless_link_error(a, b) -> String:
	return _wireless_security_error(a, b)


func is_wireless_link_secure(a, b) -> bool:
	return _wireless_security_error(a, b).is_empty()


func _wireless_security_error(a, b) -> String:
	var ap = null
	var client = null
	if a != null and str(a.device_type) == "AccessPoint":
		ap = a
		client = b
	elif b != null and str(b.device_type) == "AccessPoint":
		ap = b
		client = a
	if ap == null or client == null:
		return "Беспроводное соединение должно идти через точку доступа."

	var ap_interface := _get_wireless_interface(ap)
	var client_interface := _get_wireless_interface(client)
	if ap_interface == null:
		return "На точке доступа %s нет включённого беспроводного интерфейса." % ap.device_name
	if client_interface == null:
		return "У %s нет включённого беспроводного интерфейса." % client.device_name

	var ap_wireless: WirelessSettings = ap_interface.wireless
	var client_wireless: WirelessSettings = client_interface.wireless
	var ap_ssid := ap_wireless.ssid.strip_edges()
	var client_ssid := client_wireless.ssid.strip_edges()
	if ap_ssid.is_empty() or client_ssid.is_empty():
		return "Не задан SSID беспроводной сети."
	if ap_ssid != client_ssid:
		return "SSID точки доступа и клиента не совпадают."
	if ap_wireless.authentication_mode != WirelessSettings.AUTH_WPA2_PSK \
			or client_wireless.authentication_mode != WirelessSettings.AUTH_WPA2_PSK:
		return "Для беспроводной сети нужна аутентификация WPA2-PSK."
	if ap_wireless.encryption_type != WirelessSettings.ENCRYPTION_AES \
			or client_wireless.encryption_type != WirelessSettings.ENCRYPTION_AES:
		return "Для WPA2-PSK нужно шифрование AES."
	if ap_wireless.psk_passphrase.is_empty() or client_wireless.psk_passphrase.is_empty():
		return "Не задан пароль WPA2-PSK."
	if ap_wireless.psk_passphrase != client_wireless.psk_passphrase:
		return "Пароли WPA2-PSK точки доступа и клиента не совпадают."
	return ""


func _get_wireless_interface(device) -> DeviceInterface:
	if device == null or not is_instance_valid(device):
		return null
	if device.has_method("get_wireless_interface"):
		return device.get_wireless_interface(true)
	return null


# Рассчитать маршрут ping для Command Prompt и анимации пакета.
# Возвращает { success, path, error_msg, ... }. В path лежат устройства
# от источника до цели. При ошибке path обрезается до проблемного
# устройства, чтобы пакет мог долететь именно до него и взорваться.
func calculate_ping_route(source: Device, target_address: String) -> Dictionary:
	return calculate_ping_route_from_interface(source, target_address, null)


# source_interface_override нужен для обратного ICMP-ответа: он должен
# отправляться с того интерфейса, на который пришёл запрос, а не с первого
# включённого интерфейса устройства.
func calculate_ping_route_from_interface(
	source: Device,
	target_address: String,
	source_interface_override: DeviceInterface = null
) -> Dictionary:
	var path: Array = []
	if source == null or not is_instance_valid(source):
		return _route_result(false, path, "Устройство недоступно.")
	path = [source]

	# Перед проверкой адреса обновляем DHCP-аренды: клиент мог только что
	# включить DHCP или сервер мог изменить пул.
	refresh_dhcp_leases()

	if not NetworkValidation.is_valid_ipv4(target_address):
		return _route_result(false, path, "Некорректный IPv4-адрес.")
	if not _is_operational(source):
		return _route_result(false, path, "Устройство выключено или ещё загружается.")

	var source_interface: DeviceInterface = source_interface_override
	if source_interface == null:
		source_interface = _find_source_ipv4_interface(source)
	if source_interface == null:
		return _route_result(false, path, "У текущего устройства нет включённого IPv4-интерфейса.")
	if source.get_interface(source_interface.interface_name) != source_interface:
		return _route_result(false, path, "Интерфейс источника не принадлежит устройству.")
	if not source_interface.enabled:
		return _route_result(false, path, "Исходный интерфейс выключен.")
	if not NetworkValidation.is_valid_ipv4(source_interface.ipv4_address):
		return _route_result(false, path, "У исходного интерфейса некорректный IPv4-адрес.")
	if not NetworkValidation.is_valid_subnet_mask(source_interface.subnet_mask):
		return _route_result(false, path, "У исходного интерфейса не задана корректная маска подсети.")

	var target_info := _find_target_interface(target_address)
	if target_info.is_empty():
		return _route_result(false, path, "Хост с таким IPv4-адресом не найден.")

	var target_device: Device = target_info.get("device") as Device
	var target_interface: DeviceInterface = target_info.get("interface") as DeviceInterface
	var extra := {
		"source_interface": source_interface,
		"target_device": target_device,
		"target_interface": target_interface,
	}
	if target_device == source:
		return _route_result(
			false,
			path,
			"Адрес принадлежит самому устройству; проверка loopback не реализована.",
			extra
		)

	# Одна подсеть: пакет идёт напрямую через коммутаторы и точки доступа.
	if _ipv4_in_network(
		target_address,
		source_interface.ipv4_address,
		source_interface.subnet_mask
	):
		var valid_path := _find_l2_path(source, target_device, true)
		if not valid_path.is_empty():
			return _finalize_ping_result(
				_route_result(true, valid_path, "", extra),
				target_device,
				target_interface
			)
		var physical_path := _find_l2_path(source, target_device, false)
		if physical_path.is_empty():
			return _route_result(
				false,
				path,
				"Нет доступного пути до %s в локальной сети." % target_device.device_name,
				extra
			)
		return _l2_failure_result(physical_path, extra)

	# Разные подсети. Узел передаёт пакет шлюзу, а маршрутизаторы
	# выбирают маршрут по connected/static/RIP-таблицам.
	if str(source.device_type) == "Router":
		var router_result := _route_from_router(
			source,
			target_address,
			target_device,
			target_interface,
			path.duplicate(),
			extra
		)
		return _finalize_ping_result(router_result, target_device, target_interface)

	var gateway_ip := source.network_settings.gateway_ipv4.strip_edges()
	if gateway_ip.is_empty():
		return _route_result(
			false,
			path,
			"Не задан шлюз по умолчанию для сети %s." % source_interface.ipv4_address,
			extra
		)
	if not NetworkValidation.is_valid_ipv4(gateway_ip):
		return _route_result(false, path, "Шлюз по умолчанию задан некорректно.", extra)
	if not _ipv4_in_network(
		gateway_ip,
		source_interface.ipv4_address,
		source_interface.subnet_mask
	):
		return _route_result(
			false,
			path,
			"Шлюз %s не входит в подсеть источника." % gateway_ip,
			extra
		)
	var gateway_router := _find_router_by_interface_ip(gateway_ip)
	if gateway_router == null:
		return _route_result(
			false,
			path,
			"Маршрутизатор со шлюзом %s не найден или выключен." % gateway_ip,
			extra
		)

	var gateway_path := _find_l2_path(source, gateway_router, true)
	if gateway_path.is_empty():
		var physical_gateway_path := _find_l2_path(source, gateway_router, false)
		if physical_gateway_path.is_empty():
			return _route_result(
				false,
				path,
				"Шлюз %s недоступен: нет кабельного пути до %s."
					% [gateway_ip, gateway_router.device_name],
				extra
			)
		return _l2_failure_result(physical_gateway_path, extra)

	var routed_path: Array = gateway_path.duplicate()
	var gateway_result := _route_from_router(
		gateway_router,
		target_address,
		target_device,
		target_interface,
		routed_path,
		extra
	)
	return _finalize_ping_result(gateway_result, target_device, target_interface)


# Полная модель одной команды ping: пять ICMP Echo Request, независимый
# обратный маршрут для Echo Reply и холодный ARP. Если MAC следующего узла
# ещё не изучен, первый запрос теряется, а остальные четыре проходят.
func simulate_ping(
	source: Device,
	target_address: String,
	count: int = PING_DEFAULT_COUNT
) -> Dictionary:
	var attempt_count := clampi(count, 1, PING_MAX_COUNT)
	var attempts: Array[Dictionary] = []
	var forward := calculate_ping_route(source, target_address)
	var result := {
		"success": false,
		"target_address": target_address,
		# ICMP Echo Request (Type 8, Code 0) и Echo Reply (Type 0, Code 0).
		"request_type": 8,
		"request_code": 0,
		"reply_type": 0,
		"reply_code": 0,
		"count": attempt_count,
		"attempts": attempts,
		"forward_route": forward,
		"reply_route": {},
		"summary": ".".repeat(attempt_count),
		"received": 0,
		"lost": attempt_count,
		"source_address": "",
		"ttl": 0,
		"rtt_ms": 0,
		"arp_miss": false,
		"error_msg": "",
	}

	if not bool(forward.get("success", false)):
		result["error_msg"] = str(forward.get("error_msg", ""))
		for _index in range(attempt_count):
			attempts.append(_ping_attempt(false, forward, {}, "", 0, 0, result["error_msg"], false))
		return result

	var source_interface: DeviceInterface = forward.get("source_interface") as DeviceInterface
	var target_device: Device = forward.get("target_device") as Device
	var target_interface: DeviceInterface = forward.get("target_interface") as DeviceInterface
	if source_interface == null or target_device == null or target_interface == null:
		result["error_msg"] = "Не удалось определить интерфейсы источника и цели."
		for _index in range(attempt_count):
			attempts.append(_ping_attempt(false, forward, {}, "", 0, 0, result["error_msg"], false))
		return result

	var source_address := source_interface.ipv4_address
	result["source_address"] = source_address

	# Ответ строится отдельно и может пойти другим путём: маршрутизаторы
	# на обратном направлении заново выбирают маршрут до инициатора.
	var reply := calculate_ping_route_from_interface(
		target_device,
		source_address,
		target_interface
	)
	result["reply_route"] = reply
	if not bool(reply.get("success", false)):
		result["error_msg"] = "Обратный маршрут: " + str(reply.get("error_msg", ""))
		for _index in range(attempt_count):
			attempts.append(_ping_attempt(false, forward, reply, source_address, 0, 0, result["error_msg"], false))
		return result

	var forward_path: Array = forward.get("path", [])
	var reply_path: Array = reply.get("path", [])
	var next_hop := _next_hop_for_arp(
		source,
		source_interface,
		target_address,
		target_device,
		forward_path
	)
	var arp_was_known := true
	if not next_hop.is_empty():
		var arp_key := _arp_key(source, source_interface, next_hop)
		arp_was_known = _arp_cache.has(arp_key)
		if not arp_was_known:
			_arp_cache[arp_key] = true

	var ttl := _reply_ttl(reply_path)
	var rtt := _ping_rtt(forward_path, reply_path)
	var received := 0
	for index in range(attempt_count):
		var arp_loss := index == 0 and not arp_was_known
		var ok := not arp_loss
		if ok:
			received += 1
		attempts.append(_ping_attempt(
			ok,
			forward,
			reply,
			source_address,
			ttl,
			rtt,
			"" if ok else "Первый запрос потерян при разрешении ARP.",
			arp_loss
		))

	result["received"] = received
	result["lost"] = attempt_count - received
	result["success"] = received > 0
	result["ttl"] = ttl
	result["rtt_ms"] = rtt
	result["arp_miss"] = not arp_was_known
	result["summary"] = _ping_summary(attempts)
	if received == 0:
		result["error_msg"] = "Нет ответа на ICMP Echo Request."
	return result


func _ping_attempt(
	ok: bool,
	forward: Dictionary,
	reply: Dictionary,
	source_address: String,
	ttl: int,
	rtt_ms: int,
	error_msg: String,
	arp_loss: bool
) -> Dictionary:
	return {
		"success": ok,
		"arp_loss": arp_loss,
		"error_msg": error_msg,
		"forward_route": forward,
		"reply_route": reply,
		"source_address": source_address,
		"ttl": ttl,
		"rtt_ms": rtt_ms,
	}


func _ping_summary(attempts: Array[Dictionary]) -> String:
	var summary := ""
	for attempt in attempts:
		summary += "!" if bool(attempt.get("success", false)) else "."
	return summary


# TTL в Echo Reply уменьшается каждым маршрутизатором на обратном пути.
func _reply_ttl(reply_path: Array) -> int:
	var routers := 0
	# Первый узел — сама цель: она создаёт Echo Reply с начальным TTL,
	# а уменьшают его только транзитные маршрутизаторы.
	for index in range(1, reply_path.size()):
		var node = reply_path[index]
		if node is Device and str(node.device_type) == "Router":
			routers += 1
	return maxi(PING_TTL_START - routers, 1)


# Условная задержка: один миллисекунд на каждый сегмент прямого и обратного
# пути, чтобы разные маршруты давали разное время отклика.
func _ping_rtt(forward_path: Array, reply_path: Array) -> int:
	return maxi(1, forward_path.size() + reply_path.size())


# Для ARP важен MAC следующего L3-узла: цели в той же подсети или шлюза
# при маршрутизации через роутер. Для команды на самом роутере берём
# первый роутер/цель после него в уже построенном пути.
func _next_hop_for_arp(
	source: Device,
	source_interface: DeviceInterface,
	target_address: String,
	target_device: Device,
	path: Array
) -> String:
	if source_interface == null:
		return ""
	if _ipv4_in_network(
		target_address,
		source_interface.ipv4_address,
		source_interface.subnet_mask
	):
		return target_address
	if str(source.device_type) != "Router":
		return source.network_settings.gateway_ipv4.strip_edges()

	for index in range(1, path.size()):
		var candidate = path[index]
		if candidate == null or not is_instance_valid(candidate):
			continue
		if str(candidate.device_type) == "Switch":
			continue
		if candidate == target_device:
			return target_address
		var candidate_ip := _shared_interface_ip(source_interface, candidate)
		if not candidate_ip.is_empty():
			return candidate_ip
		break
	return ""


func _shared_interface_ip(own_interface: DeviceInterface, other: Device) -> String:
	for entry in _valid_ipv4_interfaces(other):
		if _ipv4_in_network(
			str(entry.get("ip", "")),
			own_interface.ipv4_address,
			own_interface.subnet_mask
		):
			return str(entry.get("ip", ""))
	return ""


func _arp_key(source: Device, source_interface: DeviceInterface, next_hop: String) -> String:
	return "%d|%s|%s|%s" % [
		source.get_instance_id(),
		source_interface.interface_name,
		source_interface.ipv4_address,
		next_hop,
	]


func _finalize_ping_result(
	result: Dictionary,
	target_device: Device,
	target_interface: DeviceInterface
) -> Dictionary:
	if not bool(result.get("success", false)):
		return result
	if not _is_operational(target_device):
		var failed := result.duplicate(true)
		failed["success"] = false
		failed["error_msg"] = _device_operational_error(target_device)
		failed["error_device"] = target_device
		return failed
	if target_interface == null or not target_interface.enabled:
		var failed := result.duplicate(true)
		failed["success"] = false
		failed["error_msg"] = "Интерфейс %s на %s выключен." % [
			target_interface.interface_name if target_interface != null else "IPv4",
			target_device.device_name,
		]
		failed["error_device"] = target_device
		return failed
	return result


func _l2_failure_result(physical_path: Array, extra: Dictionary) -> Dictionary:
	var validation := _validate_route_path(physical_path)
	if not bool(validation.get("ok", false)):
		var error_index := int(validation.get("index", 0))
		var error_path := physical_path.slice(0, error_index + 1)
		var error_extra := extra.duplicate()
		if not error_path.is_empty():
			error_extra["error_device"] = error_path.back()
		return _route_result(
			false,
			error_path,
			str(validation.get("message", "Маршрут недоступен.")),
			error_extra
		)
	return _route_result(false, physical_path, "Не удалось построить рабочий маршрут.", extra)


func _route_from_router(
	start_router: Device,
	target_address: String,
	target_device: Device,
	target_interface: DeviceInterface,
	path: Array,
	extra: Dictionary
) -> Dictionary:
	var current: Device = start_router
	var visited: Dictionary = {current: true}
	for _hop in range(32):
		if current == target_device:
			return _route_result(true, path, "", extra)
		var route := _find_router_route(current, target_address)
		if route.is_empty():
			var network_text := target_address
			if target_interface != null:
				network_text = NetworkValidation.ipv4_from_int(
					NetworkValidation.ipv4_to_int(target_address)
					& NetworkValidation.ipv4_to_int(target_interface.subnet_mask)
				)
			return _route_result(
				false,
				path,
				"На %s нет маршрута к сети %s." % [current.device_name, network_text],
				extra
			)

		var route_type := str(route.get("type", ""))
		if route_type == "connected":
			var l2_path := _find_l2_path(current, target_device, true)
			if not l2_path.is_empty():
				_append_path(path, l2_path)
				return _route_result(true, path, "", extra)
			var physical_path := _find_l2_path(current, target_device, false)
			if physical_path.is_empty():
				return _route_result(
					false,
					path,
					"Сеть %s подключена к %s, но до %s нет доступного пути."
						% [target_address, current.device_name, target_device.device_name],
					extra
				)
			var physical_result := _l2_failure_result(physical_path, extra)
			return physical_result

		var next_hop := str(route.get("next_hop", ""))
		var next_router := _find_router_by_interface_ip(next_hop)
		if next_router == null:
			return _route_result(
				false,
				path,
				"Следующий узел %s не найден или выключен." % next_hop,
				extra
			)
		if visited.has(next_router):
			return _route_result(
				false,
				path,
				"Петля маршрутизации через %s." % next_router.device_name,
				extra
			)
		var router_link := _find_l2_path(current, next_router, true)
		if router_link.is_empty():
			return _route_result(
				false,
				path,
				"Нет доступного канала от %s к следующему узлу %s."
					% [current.device_name, next_router.device_name],
				extra
			)
		_append_path(path, router_link)
		visited[next_router] = true
		current = next_router
	return _route_result(false, path, "Превышено число переходов маршрутизации.", extra)


func _append_path(path: Array, suffix: Array) -> void:
	if suffix.size() <= 1:
		return
	for index in range(1, suffix.size()):
		path.append(suffix[index])


# Упрощённая проверка IPv4-доступности для служебных вызовов.
# Для Command Prompt используйте simulate_ping(): он дополнительно
# моделирует ICMP Echo Request/Reply, ARP и обратный маршрут.
func ping_ipv4(source: Device, target_address: String) -> Dictionary:
	var route := calculate_ping_route(source, target_address)
	return {
		"ok": bool(route.get("success", false)),
		"reason": str(route.get("error_msg", "")),
		"source_interface": route.get("source_interface"),
		"target_device": route.get("target_device"),
		"target_interface": route.get("target_interface"),
		"path": route.get("path", []),
		"error_device": route.get("error_device"),
	}


func _find_target_interface(target_address: String) -> Dictionary:
	var fallback: Dictionary = {}
	for candidate in devices:
		if candidate == null or not is_instance_valid(candidate):
			continue
		if not candidate.has_method("get_interface_names"):
			continue
		for interface_name in candidate.get_interface_names():
			var candidate_interface: DeviceInterface = candidate.get_interface(interface_name)
			if candidate_interface == null or candidate_interface.ipv4_address != target_address:
				continue
			var entry := {"device": candidate, "interface": candidate_interface}
			# Включённый интерфейс рабочего устройства важнее выключенного:
			# так мы находим реальную цель, даже если тот же адрес сохранён
			# на другом, уже отключённом интерфейсе.
			if candidate_interface.enabled and _is_operational(candidate):
				return entry
			if fallback.is_empty():
				fallback = entry
	return fallback


# BFS по топологии. only_valid=true учитывает питание, активность кабеля,
# совместимость кабеля и наличие нужных интерфейсов. only_valid=false нужен,
# чтобы найти физический путь и показать, где именно он ломается.
func _find_route_path(start: Device, goal: Device, only_valid: bool) -> Array:
	if start == null or goal == null or not is_instance_valid(start) or not is_instance_valid(goal):
		return []
	if start == goal:
		return [start]

	var queue: Array = [start]
	var parents: Dictionary = {start: null}
	while not queue.is_empty():
		var current = queue.pop_front()
		if current == goal:
			break
		for connection in connections:
			if connection == null or not is_instance_valid(connection):
				continue
			var next = null
			if connection.from_device == current:
				next = connection.to_device
			elif connection.to_device == current:
				next = connection.from_device
			if next == null or not is_instance_valid(next) or parents.has(next):
				continue
			if only_valid:
				if not _is_operational(next):
					continue
				if connection.has_method("is_active") and not connection.is_active():
					continue
				if not _connection_interface_error(current, next, int(connection.cable_type)).is_empty():
					continue
			parents[next] = current
			queue.append(next)

	if not parents.has(goal):
		return []
	var path: Array = []
	var node = goal
	while node != null:
		path.push_front(node)
		node = parents.get(node, null)
	return path


func _validate_route_path(path: Array) -> Dictionary:
	if path.size() < 2:
		return {"ok": true}

	for index in range(path.size() - 1):
		var a: Device = path[index]
		var b: Device = path[index + 1]
		if not _is_operational(b):
			return {
				"ok": false,
				"index": index + 1,
				"message": _device_operational_error(b),
			}
		var connection = find_connection(a, b)
		if connection == null:
			return {
				"ok": false,
				"index": index,
				"message": "Нет кабеля между %s и %s." % [a.device_name, b.device_name],
			}
		if connection.has_method("is_active") and not connection.is_active():
			return {
				"ok": false,
				"index": index,
				"message": "Соединение %s ↔ %s ещё устанавливается." % [a.device_name, b.device_name],
			}
		var interface_error := _connection_interface_error(a, b, int(connection.cable_type))
		if not interface_error.is_empty():
			return {
				"ok": false,
				"index": index,
				"message": interface_error,
			}
	return {"ok": true}


func _connection_interface_error(a: Device, b: Device, cable_type: int) -> String:
	var cable_name := cable_type_name(cable_type)
	if cable_name.is_empty():
		return "Неизвестный тип кабеля."
	var pair_rules: Dictionary = _get_pair_rules(a, b)
	if pair_rules.is_empty() or not bool(pair_rules.get(cable_name, false)):
		return "Неверный кабель между %s и %s." % [a.device_name, b.device_name]

	var kind := ""
	match cable_type:
		CableType.STRAIGHT, CableType.CROSSOVER:
			kind = "ethernet"
		CableType.FIBER:
			kind = "fiber"
		CableType.WIRELESS:
			kind = "wireless"
	if kind.is_empty():
		return "Неизвестный тип кабеля."
	if not _has_enabled_interface_kind(a, kind):
		return _missing_port_message(a, kind)
	if not _has_enabled_interface_kind(b, kind):
		return _missing_port_message(b, kind)
	if cable_type == CableType.WIRELESS:
		var security_error := _wireless_security_error(a, b)
		if not security_error.is_empty():
			return security_error
	return ""


func _missing_port_message(device: Device, kind: String) -> String:
	if kind == "wireless":
		return "Беспроводной интерфейс на %s выключен или отсутствует." % device.device_name
	var port_name := "Fiber" if kind == "fiber" else "Ethernet"
	if device.device_type == "Switch":
		return "Порт %s на коммутаторе %s выключен или отсутствует." % [port_name, device.device_name]
	return "Порт %s на %s выключен или отсутствует." % [port_name, device.device_name]


func _device_operational_error(device: Device) -> String:
	if device.device_type == "Switch" and device.is_booting:
		return "Коммутатор %s загружается." % device.device_name
	return "Устройство %s выключено." % device.device_name


func _route_result(
	success: bool,
	path: Array,
	error_msg: String,
	extra: Dictionary = {}
) -> Dictionary:
	var result := {
		"success": success,
		"path": path,
		"error_msg": error_msg,
	}
	for key in extra.keys():
		result[key] = extra[key]
	if not success and not result.has("error_device") and not path.is_empty():
		result["error_device"] = path.back()
	return result


func are_devices_connected(a: Device, b: Device) -> bool:
	if a == null or b == null or a == b:
		return a == b
	# Выключенное устройство или коммутатор во время загрузки не может
	# быть частью рабочего пути, даже если кабели физически подключены.
	if not _is_operational(a) or not _is_operational(b):
		return false
	var queue: Array = [a]
	var visited: Dictionary = {a: true}
	while not queue.is_empty():
		var current = queue.pop_front()
		if current == b:
			return true
		if not _is_operational(current):
			continue
		for connection in connections:
			if connection == null or not is_instance_valid(connection):
				continue
			# Связь, которая ещё устанавливается (wireless), пока не считается путём.
			if connection.has_method("is_active") and not connection.is_active():
				continue
			var next = null
			if connection.from_device == current:
				next = connection.to_device
			elif connection.to_device == current:
				next = connection.from_device
			if next == null or visited.has(next):
				continue
			if not _is_operational(next):
				continue
			visited[next] = true
			queue.append(next)
	return false


func _find_source_ipv4_interface(source: Device) -> DeviceInterface:
	var primary: DeviceInterface = source.get_primary_interface()
	if primary != null and primary.enabled and not primary.ipv4_address.is_empty():
		return primary
	for interface_name in source.get_interface_names():
		var network_interface: DeviceInterface = source.get_interface(interface_name)
		if network_interface != null and network_interface.enabled and not network_interface.ipv4_address.is_empty():
			return network_interface
	return null


# --- Маршрутизация IPv4 -----------------------------------------------------

# Путь на канальном уровне. Маршрутизаторы являются границей L2-домена:
# сквозь них BFS не проходит, иначе PC из сети A «увидел» бы сервер из B
# без правильной настройки шлюза и маршрутов.
func _find_l2_path(start: Device, goal: Device, only_valid: bool) -> Array:
	if start == null or goal == null \
			or not is_instance_valid(start) or not is_instance_valid(goal):
		return []
	if start == goal:
		return [start]

	var queue: Array = [start]
	var parents: Dictionary = {start: null}
	while not queue.is_empty():
		var current = queue.pop_front()
		if current == goal:
			break
		if current != start and str(current.device_type) == "Router":
			continue
		for connection in connections:
			if connection == null or not is_instance_valid(connection):
				continue
			var next = null
			if connection.from_device == current:
				next = connection.to_device
			elif connection.to_device == current:
				next = connection.from_device
			if next == null or not is_instance_valid(next) or parents.has(next):
				continue
			if next != goal and str(next.device_type) == "Router":
				continue
			if next != goal and str(next.device_type) in END_DEVICE_TYPES:
				continue
			if only_valid:
				if not _is_operational(next):
					continue
				if connection.has_method("is_active") and not connection.is_active():
					continue
				if not _connection_interface_error(
					current, next, int(connection.cable_type)
				).is_empty():
					continue
			parents[next] = current
			queue.append(next)

	if not parents.has(goal):
		return []
	var path: Array = []
	var node = goal
	while node != null:
		path.push_front(node)
		node = parents.get(node, null)
	return path


func _valid_ipv4_interfaces(device: Device) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	if device == null or not is_instance_valid(device):
		return entries
	for interface_name in device.get_interface_names():
		var network_interface: DeviceInterface = device.get_interface(interface_name)
		if network_interface == null or not network_interface.enabled:
			continue
		if not NetworkValidation.is_valid_ipv4(network_interface.ipv4_address):
			continue
		if not NetworkValidation.is_valid_subnet_mask(network_interface.subnet_mask):
			continue
		var ip_value := NetworkValidation.ipv4_to_int(network_interface.ipv4_address)
		var mask_value := NetworkValidation.ipv4_to_int(network_interface.subnet_mask)
		entries.append({
			"name": network_interface.interface_name,
			"interface": network_interface,
			"ip": network_interface.ipv4_address,
			"mask": network_interface.subnet_mask,
			"network": NetworkValidation.ipv4_from_int(ip_value & mask_value),
			"prefix": _mask_prefix_length(network_interface.subnet_mask),
		})
	return entries


func _mask_prefix_length(mask: String) -> int:
	if not NetworkValidation.is_valid_subnet_mask(mask):
		return -1
	var value := NetworkValidation.ipv4_to_int(mask)
	var prefix := 0
	for bit in range(31, -1, -1):
		if (value & (1 << bit)) == 0:
			break
		prefix += 1
	return prefix


func _ipv4_in_network(address: String, network_address: String, mask: String) -> bool:
	if not NetworkValidation.is_valid_ipv4(address):
		return false
	if not NetworkValidation.is_valid_ipv4(network_address):
		return false
	if not NetworkValidation.is_valid_subnet_mask(mask):
		return false
	var mask_value := NetworkValidation.ipv4_to_int(mask)
	return (
		NetworkValidation.ipv4_to_int(address) & mask_value
	) == (
		NetworkValidation.ipv4_to_int(network_address) & mask_value
	)


func _find_router_by_interface_ip(address: String) -> Device:
	for candidate in devices:
		if candidate == null or not is_instance_valid(candidate):
			continue
		if str(candidate.device_type) != "Router" or not _is_operational(candidate):
			continue
		for entry in _valid_ipv4_interfaces(candidate):
			if str(entry.get("ip", "")) == address:
				return candidate
	return null


func _find_connected_interface_for_ip(router: Device, address: String) -> Dictionary:
	for entry in _valid_ipv4_interfaces(router):
		if _ipv4_in_network(
			address,
			str(entry.get("ip", "")),
			str(entry.get("mask", ""))
		):
			return entry
	return {}


func _router_connected_route(router: Device, target_address: String) -> Dictionary:
	for entry in _valid_ipv4_interfaces(router):
		if _ipv4_in_network(
			target_address,
			str(entry.get("ip", "")),
			str(entry.get("mask", ""))
		):
			return {
				"type": "connected",
				"network": str(entry.get("network", "")),
				"prefix": int(entry.get("prefix", -1)),
				"interface": entry,
				"next_hop": "",
			}
	return {}


func _router_has_own_ip(router: Device, address: String) -> bool:
	for entry in _valid_ipv4_interfaces(router):
		if str(entry.get("ip", "")) == address:
			return true
	return false


func _find_router_route(router: Device, target_address: String) -> Dictionary:
	var connected := _router_connected_route(router, target_address)
	if not connected.is_empty():
		return connected

	var best: Dictionary = {}
	var best_prefix := -1
	for route in router.static_routes:
		if not (route is Dictionary):
			continue
		var network_value := str(route.get("network", "")).strip_edges()
		var mask_value := str(route.get("mask", "")).strip_edges()
		var next_hop := str(route.get("next_hop", "")).strip_edges()
		if not NetworkValidation.is_valid_ipv4(network_value):
			continue
		if not NetworkValidation.is_valid_subnet_mask(mask_value):
			continue
		if not NetworkValidation.is_valid_ipv4(next_hop):
			continue
		if not _ipv4_in_network(target_address, network_value, mask_value):
			continue
		if _router_has_own_ip(router, next_hop):
			continue
		var exit_interface := _find_connected_interface_for_ip(router, next_hop)
		if exit_interface.is_empty():
			continue
		var prefix := _mask_prefix_length(mask_value)
		if prefix > best_prefix:
			best_prefix = prefix
			best = {
				"type": "static",
				"network": network_value,
				"mask": mask_value,
				"prefix": prefix,
				"next_hop": next_hop,
				"interface": exit_interface,
			}
	if not best.is_empty():
		return best
	return _find_rip_route(router, target_address)


func _router_advertises_network(router: Device, network: String) -> bool:
	if router == null or not is_instance_valid(router) or not router.rip_enabled:
		return false
	return router.rip_networks.has(network)


func _shared_router_subnet(a: Device, b: Device) -> Dictionary:
	for a_entry in _valid_ipv4_interfaces(a):
		for b_entry in _valid_ipv4_interfaces(b):
			if str(a_entry.get("network", "")) != str(b_entry.get("network", "")):
				continue
			if str(a_entry.get("ip", "")) == str(b_entry.get("ip", "")):
				continue
			return {
				"network": str(a_entry.get("network", "")),
				"next_hop": str(b_entry.get("ip", "")),
				"interface": a_entry,
			}
	return {}


func _rip_neighbors(router: Device) -> Array[Dictionary]:
	var neighbors: Array[Dictionary] = []
	if router == null or not is_instance_valid(router) or not router.rip_enabled:
		return neighbors
	for candidate in devices:
		if candidate == null or not is_instance_valid(candidate) or candidate == router:
			continue
		if str(candidate.device_type) != "Router" or not candidate.rip_enabled:
			continue
		if not _is_operational(candidate):
			continue
		var shared := _shared_router_subnet(router, candidate)
		if shared.is_empty():
			continue
		var network := str(shared.get("network", ""))
		if not _router_advertises_network(router, network):
			continue
		if not _router_advertises_network(candidate, network):
			continue
		if _find_l2_path(router, candidate, true).is_empty():
			continue
		neighbors.append({
			"router": candidate,
			"next_hop": str(shared.get("next_hop", "")),
			"interface": shared.get("interface", {}),
		})
	return neighbors


# Учебный RIP: маршрут появляется у RIP-роутера, если удалённый RIP-роутер
# рекламирует directly connected сеть, а между ними есть L2-канал.
func _find_rip_route(router: Device, target_address: String) -> Dictionary:
	if router == null or not is_instance_valid(router) or not router.rip_enabled:
		return {}
	var queue: Array = [router]
	var visited: Dictionary = {router: true}
	var first_hop: Dictionary = {}
	while not queue.is_empty():
		var current: Device = queue.pop_front()
		if current != router:
			var connected := _router_connected_route(current, target_address)
			if not connected.is_empty() \
					and _router_advertises_network(current, str(connected.get("network", ""))):
				var hop: Dictionary = first_hop.get(current, {})
				if not hop.is_empty():
					return {
						"type": "rip",
						"network": str(connected.get("network", "")),
						"next_hop": str(hop.get("next_hop", "")),
						"interface": hop.get("interface", {}),
					}
		for neighbor_info in _rip_neighbors(current):
			var neighbor: Device = neighbor_info.get("router") as Device
			if neighbor == null or visited.has(neighbor):
				continue
			visited[neighbor] = true
			if current == router:
				first_hop[neighbor] = {
					"next_hop": str(neighbor_info.get("next_hop", "")),
					"interface": neighbor_info.get("interface", {}),
				}
			else:
				first_hop[neighbor] = first_hop.get(current, {})
			queue.append(neighbor)
	return {}
