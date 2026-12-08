extends Node2D
class_name Device

# У AccessPoint.svg корпус находится ниже центра текстуры: антенны занимают
# верхнюю часть. Смещаем рисунок вверх, чтобы кабель на уровне сходился
# ровно в середине корпуса точки доступа.
const AP_CABLE_OFFSET := Vector2(0.0, -48.5)

@onready var sprite: Sprite2D = $Sprite
@onready var name_label: Label = $NameLabel
@onready var collision_shape: CollisionShape2D = $ClickArea/CollisionShape2D

var is_powered_on: bool = true:
	set(value):
		if is_powered_on == value:
			return
		is_powered_on = value
		if not value:
			reset_command_prompt_session()
		_refresh_active_module()
		_apply_texture_by_type()
		_fit_sprite_to_collision()
		if device_type in ["Switch", "Router"] and not _suppress_power_boot:
			if value:
				_start_device_boot()
			else:
				_cancel_device_boot()
		power_changed.emit(is_powered_on)

# Физически установленный в слот модуль ПК.
@export var installed_module: String = ""

# Физически установленные модули коммутатора: { slot_index: module_name }.
var installed_switch_modules: Dictionary = {}

# Физически установленные модули сервера: { slot_index: module_name }.
# Слот 0 — верхний, слот 1 — нижний.
var installed_server_modules: Dictionary = {}

# Модуль, который реально работает. Обновляется только при включении ПК.
var active_module: String = ""

# Отображаемое имя и отдельное сетевое имя устройства.
@export var hostname: String = "Switch":
	set(value):
		if hostname == value:
			return
		hostname = value
		hostname_changed.emit(hostname)

# Заглушка, пока настоящее серийное число не задано уровнем.
@export var serial_number: String = "Serial Number"

# Временная блокировка окна настроек. Кабель по-прежнему можно подключить:
# проверка выполняется в CablePanel, а не в обработчике клика устройства.
@export var config_locked: bool = false

# Журнал коммутатора общий для CLI и Equivalent IOS Commands.
var console: SwitchConsole = SwitchConsole.new()
var is_booting: bool = false

var _slot_defaults_initialized: bool = false
var _server_service_defaults_initialized: bool = false
var _boot_generation: int = 0
var _suppress_power_boot: bool = false

@export var device_name: String = "PC1":
	set(value):
		if device_name == value:
			return
		device_name = value
		if name_label:
			name_label.text = value
		device_name_changed.emit(value)

@export var device_type: String = "PC":
	set(value):
		var previous_type := device_type
		device_type = value
		if ModuleCatalog.is_slot_device(value):
			_ensure_slot_defaults()
		if value == "Router" and hostname == "Switch":
			hostname = "Router"
		if sprite:
			_apply_texture_by_type()
		if collision_shape:
			_fit_sprite_to_collision()
		if previous_type != value and is_inside_tree():
			_sync_interfaces_from_module()

var interfaces: Array[DeviceInterface] = []
var network_settings: NetworkSettings = NetworkSettings.new()

# --- Настройки маршрутизатора ---
# Статические маршруты: [{ "network": String, "mask": String, "next_hop": String }].
var static_routes: Array[Dictionary] = []
# Включён ли процесс RIP и какие сети в него добавлены.
var rip_enabled: bool = false
var rip_networks: Array[String] = []
# Таймеры RIP в секундах: update, invalid, holddown, flush.
var rip_timers: Dictionary = {
	"update": 30,
	"invalid": 180,
	"holddown": 180,
	"flush": 240,
}
# Содержимое NVRAM/стартовой конфигурации. Пока это текст для вкладки Config.
var startup_config: String = ""

# --- Службы сервера ---
# DNS: { "имя": "IPv4-адрес" }.
var dns_service_enabled: bool = false
var dns_records: Dictionary = {}
# Кэш последних успешных разрешений имён через этот сервер.
var dns_cache: Dictionary = {}

# DHCP-пул. Адреса выдаются математически, без имитации DHCP-пакетов.
var dhcp_service_enabled: bool = false
var dhcp_start_ip: String = ""
var dhcp_subnet_mask: String = "255.255.255.0"
var dhcp_gateway: String = ""
var dhcp_dns: String = ""
var dhcp_max_users: int = 0
var dhcp_pool_name: String = "serverPool"
var dhcp_interface: String = ""
var dhcp_tftp: String = ""
var dhcp_wlc: String = ""

# HTTP/HTTPS: файлы, которые сервер отдаёт браузеру.
var http_service_enabled: bool = false
var https_service_enabled: bool = false
var http_files: Dictionary = {}

# EMAIL: SMTP/POP3 и учётные записи. Письма хранятся в email_messages.
var email_smtp_enabled: bool = false
var email_pop3_enabled: bool = false
var email_domain: String = "local"
var email_users: Dictionary = {}
var email_messages: Array[Dictionary] = []

# EMAIL-клиент: отдельный профиль для каждого устройства. Поля пустые,
# пока игрок не настроит почту в приложении Configure Mail.
var email_profile_name: String = ""
var email_address: String = ""
var email_incoming_server: String = ""
var email_outgoing_server: String = ""
var email_login: String = ""
var email_password: String = ""
var email_local_messages: Array[Dictionary] = []

# Резервные значения для данных старого уровня, пока у устройства нет
# подходящего интерфейса (например, ПК без установленного модуля).
var _pending_ipv4: String = ""
var _pending_mask: String = "255.255.255.0"
var _pending_ipv6: String = ""
var _pending_ipv6_prefix: int = 64

# Состояние Command Prompt, которое переживает закрытие окна ПК.
# Сбрасывается только при выключении устройства.
var command_prompt_output: String = ""
var command_prompt_input: String = ""
var command_prompt_initialized: bool = false

# Совместимость со старыми данными уровня: ip/mask принадлежат первому интерфейсу.
var ip_address: String:
	get:
		var iface := get_primary_interface()
		return iface.ipv4_address if iface != null else _pending_ipv4
	set(value):
		var iface := get_primary_interface()
		if iface != null:
			iface.ipv4_address = value
			_pending_ipv4 = value
			configuration_changed.emit()
		else:
			_pending_ipv4 = value

var subnet_mask: String:
	get:
		var iface := get_primary_interface()
		return iface.subnet_mask if iface != null else _pending_mask
	set(value):
		var iface := get_primary_interface()
		if iface != null:
			iface.subnet_mask = value
			_pending_mask = value
			configuration_changed.emit()
		else:
			_pending_mask = value

@export var texture_pc: Texture2D
@export var texture_switch: Texture2D
@export var texture_router: Texture2D
@export var texture_ap: Texture2D
@export var texture_hub: Texture2D
@export var texture_server_on: Texture2D
@export var texture_server_off: Texture2D
@export var texture_printer_on: Texture2D
@export var texture_printer_off: Texture2D
@export var texture_laptop_on: Texture2D
@export var texture_tablet_on: Texture2D
@export var texture_tablet_off: Texture2D

signal device_clicked(device: Device)
signal power_changed(is_on: bool)
signal modules_applied(device: Device, module_name: String)
signal device_name_changed(new_name: String)
signal hostname_changed(new_hostname: String)
signal boot_started
signal boot_finished
signal boot_state_changed(is_booting: bool)
signal configuration_changed
signal interfaces_changed


func _ready() -> void:
	if device_type == "Router" and hostname == "Switch":
		hostname = "Router"
	# Планшет по умолчанию получает адреса автоматически: это соответствует
	# встроенному Wireless0 и странице Global Settings.
	if device_type == "Tablet":
		network_settings.ipv4_mode = NetworkSettings.IPV4_DHCP
		network_settings.ipv6_mode = NetworkSettings.IPV6_AUTOMATIC
	if ModuleCatalog.is_slot_device(device_type):
		_ensure_slot_defaults()
	if device_type == "Server":
		_ensure_server_service_defaults()
	_sync_interfaces_from_module()
	_ensure_mac_addresses()
	if name_label:
		name_label.text = device_name
	_apply_texture_by_type()
	_fit_sprite_to_collision()
	$ClickArea.input_event.connect(_on_click_area_input_event)
	$ClickArea.mouse_entered.connect(_on_mouse_entered)
	$ClickArea.mouse_exited.connect(_on_mouse_exited)


func _ensure_slot_defaults() -> void:
	if _slot_defaults_initialized:
		return
	_slot_defaults_initialized = true
	if installed_switch_modules.is_empty():
		installed_switch_modules = ModuleCatalog.get_default_slot_modules(device_type)

func _apply_texture_by_type() -> void:
	if not sprite:
		return
	# У SVG-иконок могут быть прозрачные поля. Смещение выравнивает
	# визуальный центр рисунка по точке подключения кабелей.
	sprite.offset = Vector2.ZERO
	match device_type:
		"PC":
			if texture_pc: sprite.texture = texture_pc
		"Switch":
			if texture_switch: sprite.texture = texture_switch
		"Router":
			if texture_router: sprite.texture = texture_router
		"AccessPoint":
			if texture_ap:
				sprite.texture = texture_ap
				sprite.offset = AP_CABLE_OFFSET
		"Hub":
			if texture_hub:
				sprite.texture = texture_hub
				sprite.offset = _get_texture_content_offset(texture_hub)
		"Server":
			var server_texture := texture_server_on if is_powered_on else texture_server_off
			if server_texture: sprite.texture = server_texture
		"Printer":
			var printer_texture := texture_printer_on if is_powered_on else texture_printer_off
			if printer_texture: sprite.texture = printer_texture
		"Laptop":
			# На главной панели уровня ноутбук всегда показан одной и той же
			# иконкой; состояние питания отображается только в окне устройства.
			if texture_laptop_on: sprite.texture = texture_laptop_on
		"Tablet":
			# На главной панели уровня планшет всегда показан одной и той же
			# иконкой; состояние питания отображается только в окне устройства.
			if texture_tablet_on: sprite.texture = texture_tablet_on


func _get_texture_content_offset(texture: Texture2D) -> Vector2:
	if texture == null:
		return Vector2.ZERO
	var image := texture.get_image()
	if image == null:
		return Vector2.ZERO
	var used := image.get_used_rect()
	if used.size == Vector2i.ZERO:
		return Vector2.ZERO
	var texture_center := Vector2(image.get_size()) / 2.0
	var content_center := Vector2(used.position) + Vector2(used.size) / 2.0
	return texture_center - content_center


func _fit_sprite_to_collision() -> void:
	if not sprite or not sprite.texture:
		return
	if not collision_shape or not collision_shape.shape is RectangleShape2D:
		return
	var target_size: Vector2 = collision_shape.shape.size
	var tex_size: Vector2 = sprite.texture.get_size()
	if tex_size.x <= 0.0 or tex_size.y <= 0.0:
		return
	var ratio_x := target_size.x / tex_size.x
	var ratio_y := target_size.y / tex_size.y
	var ratio := minf(ratio_x, ratio_y)
	sprite.scale = Vector2(ratio, ratio)

func _on_click_area_input_event(_viewport: Node, event: InputEvent, _shape_idx: int) -> void:
	if not (event is InputEventMouseButton):
		return
	if not event.pressed or event.button_index != MOUSE_BUTTON_LEFT:
		return
	# Physics picking не учитывает интерфейс автоматически: без этой проверки
	# клик по перетаскиваемой панели задания или другому окну может открыть
	# устройство, которое находится под ним.
	if _is_pointer_over_gui():
		return
	print("Клик по устройству: ", device_name)
	device_clicked.emit(self)


func _is_pointer_over_gui() -> bool:
	var viewport := get_viewport()
	if viewport == null:
		return false
	return viewport.gui_get_hovered_control() != null


func _on_mouse_entered() -> void:
	if sprite:
		sprite.modulate = Color(1.2, 1.2, 1.2)

func _on_mouse_exited() -> void:
	if sprite:
		sprite.modulate = Color(1, 1, 1)

func highlight(color: Color) -> void:
	if sprite:
		sprite.modulate = color

func reset_highlight() -> void:
	if sprite:
		sprite.modulate = Color(1, 1, 1)


# --- Сетевая конфигурация ---

func get_installed_module(slot_index: int = -1) -> String:
	if ModuleCatalog.is_slot_device(device_type):
		return str(installed_switch_modules.get(slot_index, ""))
	if device_type == "Server":
		return str(installed_server_modules.get(slot_index, ""))
	if slot_index <= 0:
		return installed_module
	return ""


func get_installed_switch_modules() -> Dictionary:
	return installed_switch_modules.duplicate(true)


func get_installed_server_modules() -> Dictionary:
	return installed_server_modules.duplicate(true)


func get_primary_interface() -> DeviceInterface:
	return interfaces[0] if not interfaces.is_empty() else null


func get_interface(interface_name: String) -> DeviceInterface:
	for iface in interfaces:
		if iface.interface_name == interface_name:
			return iface
	return null


func get_interface_names() -> Array[String]:
	var names: Array[String] = []
	for iface in interfaces:
		names.append(iface.interface_name)
	return names


func is_network_ready() -> bool:
	for iface in interfaces:
		if iface.enabled:
			return true
	return false


# Для проверки совместимости кабеля: нужен именно включённый интерфейс
# нужного типа, а не любой сетевой интерфейс.
func has_enabled_interface_kind(kind: String) -> bool:
	for iface in interfaces:
		if iface.enabled and iface.interface_kind == kind:
			return true
	return false


# Устройство может передавать трафик только когда оно включено.
# Коммутатор во время загрузки ещё не готов.
func is_operational() -> bool:
	if not is_powered_on:
		return false
	if device_type in ["Switch", "Router"] and is_booting:
		return false
	return true


func set_interface_enabled(interface_name: String, enabled: bool) -> void:
	var iface := get_interface(interface_name)
	if iface == null or iface.enabled == enabled:
		return
	iface.enabled = enabled
	if device_type == "Router":
		_log_console("no shutdown" if enabled else "shutdown")
	else:
		_log_console("%s is %s" % [interface_name, "up" if enabled else "down"])
	configuration_changed.emit()


func set_interface_addresses(interface_name: String, ipv4: String, mask: String, ipv6: String) -> void:
	var iface := get_interface(interface_name)
	if iface == null:
		return
	iface.ipv4_address = ipv4
	iface.subnet_mask = mask
	iface.ipv6_address = ipv6
	if iface == get_primary_interface():
		_pending_ipv4 = ipv4
		_pending_mask = mask
		_pending_ipv6 = ipv6
	configuration_changed.emit()


func set_interface_ipv4_config(interface_name: String, ipv4: String, mask: String) -> bool:
	if not ipv4.is_empty() and not NetworkValidation.is_valid_ipv4(ipv4):
		return false
	if not mask.is_empty() and not NetworkValidation.is_valid_subnet_mask(mask):
		return false

	var iface := get_interface(interface_name)
	if iface == null:
		return false
	var changed := iface.ipv4_address != ipv4 or iface.subnet_mask != mask
	iface.ipv4_address = ipv4
	iface.subnet_mask = mask
	if iface == get_primary_interface():
		_pending_ipv4 = ipv4
		_pending_mask = mask
	if changed:
		if ipv4.is_empty():
			_log_console("no ip address")
		else:
			_log_console("ip address %s %s" % [ipv4, mask])
		configuration_changed.emit()
	return true


func set_interface_ipv6_config(interface_name: String, ipv6: String, prefix: int = -1) -> bool:
	if not ipv6.is_empty() and not NetworkValidation.is_valid_ipv6(ipv6):
		return false
	if prefix < -1 or prefix > 128:
		return false

	var iface := get_interface(interface_name)
	if iface == null:
		return false
	iface.ipv6_address = ipv6
	if prefix >= 0:
		iface.ipv6_prefix = prefix
	if iface == get_primary_interface():
		_pending_ipv6 = ipv6
		if prefix >= 0:
			_pending_ipv6_prefix = prefix
	configuration_changed.emit()
	return true


func set_interface_ipv4_mode(interface_name: String, mode: String) -> void:
	if mode != NetworkSettings.IPV4_DHCP and mode != NetworkSettings.IPV4_STATIC:
		return
	var iface := get_interface(interface_name)
	if iface == null:
		return
	# В модели устройства есть и режим интерфейса, и общий IPv4-режим.
	# Раньше они менялись независимо: DHCP на порту не отражался в
	# Global Settings, а переключатель там продолжал показывать Static.
	# Держим оба значения синхронными, чтобы все страницы Config
	# отображали одно и то же состояние.
	var interface_changed := iface.ipv4_mode != mode
	var settings_changed := network_settings.ipv4_mode != mode
	if not interface_changed and not settings_changed:
		return
	iface.ipv4_mode = mode
	network_settings.ipv4_mode = mode
	configuration_changed.emit()


func set_interface_ipv6_mode(interface_name: String, mode: String) -> void:
	if mode != NetworkSettings.IPV6_AUTOMATIC and mode != NetworkSettings.IPV6_STATIC:
		return
	var iface := get_interface(interface_name)
	if iface == null or iface.ipv6_mode == mode:
		return
	iface.ipv6_mode = mode
	configuration_changed.emit()


func set_interface_bandwidth(interface_name: String, mode: String, mbps: int = 10) -> void:
	if mode != DeviceInterface.BANDWIDTH_10MBPS \
			and mode != DeviceInterface.BANDWIDTH_100MBPS \
			and mode != DeviceInterface.BANDWIDTH_1000MBPS \
			and mode != DeviceInterface.BANDWIDTH_AUTO:
		return
	var iface := get_interface(interface_name)
	if iface == null:
		return
	if iface.bandwidth_mode == mode and iface.bandwidth_mbps == mbps:
		return
	iface.bandwidth_mode = mode
	if mode != DeviceInterface.BANDWIDTH_AUTO:
		iface.bandwidth_mbps = maxi(mbps, 1)
	if device_type == "Router":
		if mode == DeviceInterface.BANDWIDTH_AUTO:
			_log_console("no bandwidth")
		else:
			_log_console("bandwidth %d" % (maxi(mbps, 1) * 1000))
	else:
		_log_console("%s bandwidth set to %s" % [interface_name, mode])
	configuration_changed.emit()


func set_interface_duplex(interface_name: String, mode: String) -> void:
	if mode != DeviceInterface.DUPLEX_HALF \
			and mode != DeviceInterface.DUPLEX_FULL \
			and mode != DeviceInterface.DUPLEX_AUTO:
		return
	var iface := get_interface(interface_name)
	if iface == null or iface.duplex_mode == mode:
		return
	iface.duplex_mode = mode
	if device_type == "Router":
		_log_console("duplex %s" % mode)
	else:
		_log_console("%s duplex set to %s" % [interface_name, mode])
	configuration_changed.emit()


func set_interface_tx_ring_limit(interface_name: String, limit: int) -> bool:
	if limit < 0 or limit > 65535:
		return false
	var iface := get_interface(interface_name)
	if iface == null:
		return false
	iface.tx_ring_limit = limit
	_log_console("tx-ring-limit %d" % limit)
	configuration_changed.emit()
	return true


func set_interface_clock_rate(interface_name: String, rate: int) -> bool:
	if rate < 0 or rate > 100000000:
		return false
	var iface := get_interface(interface_name)
	if iface == null:
		return false
	if iface.clock_rate == rate:
		return true
	iface.clock_rate = rate
	_log_console("clock rate %d" % rate)
	configuration_changed.emit()
	return true


func set_interface_provider_name(interface_name: String, value: String) -> bool:
	var trimmed := value.strip_edges()
	if trimmed.is_empty() or trimmed.length() > 64:
		return false
	var iface := get_interface(interface_name)
	if iface == null:
		return false
	if iface.provider_name == trimmed:
		return true
	iface.provider_name = trimmed
	configuration_changed.emit()
	return true


func set_interface_wireless_settings(interface_name: String, values: Dictionary) -> bool:
	# Wireless security is configuration state only; no encryption handshake is simulated.
	var iface := get_interface(interface_name)
	if iface == null:
		return false

	var ssid := str(values.get("ssid", iface.wireless.ssid)).strip_edges()
	if ssid.is_empty() or ssid.length() > 32:
		return false

	var auth_mode := str(values.get("authentication_mode", iface.wireless.authentication_mode))
	if not WirelessSettings.is_valid_auth_mode(auth_mode):
		return false

	var encryption_type := str(values.get("encryption_type", iface.wireless.encryption_type))
	if not WirelessSettings.is_valid_encryption_type(encryption_type):
		return false

	var eap_method := str(values.get("eap_method", iface.wireless.eap_method))
	if not WirelessSettings.is_valid_eap_method(eap_method):
		return false

	if values.has("channel_5ghz") \
			and not WirelessSettings.is_valid_5ghz_channel(int(values["channel_5ghz"])):
		return false
	if values.has("coverage_range_m"):
		var coverage_range := float(values["coverage_range_m"])
		if coverage_range < 0.0 or coverage_range > 10000.0:
			return false

	iface.wireless.ssid = ssid
	iface.wireless.authentication_mode = auth_mode
	iface.wireless.encryption_type = encryption_type
	iface.wireless.eap_method = eap_method
	if values.has("channel_5ghz"):
		iface.wireless.channel_5ghz = int(values["channel_5ghz"])
	if values.has("coverage_range_m"):
		iface.wireless.coverage_range_m = float(values["coverage_range_m"])
	if values.has("wep_key"):
		iface.wireless.wep_key = str(values["wep_key"])
	if values.has("psk_passphrase"):
		iface.wireless.psk_passphrase = str(values["psk_passphrase"])
	if values.has("user_id"):
		iface.wireless.user_id = str(values["user_id"])
	if values.has("password"):
		iface.wireless.password = str(values["password"])
	if values.has("eap_user_name"):
		iface.wireless.eap_user_name = str(values["eap_user_name"])
	if values.has("eap_password"):
		iface.wireless.eap_password = str(values["eap_password"])

	configuration_changed.emit()
	return true


func set_ipv4_mode(mode: String) -> void:
	if mode != NetworkSettings.IPV4_DHCP and mode != NetworkSettings.IPV4_STATIC:
		return
	if network_settings.ipv4_mode == mode:
		return
	network_settings.ipv4_mode = mode
	configuration_changed.emit()


func set_ipv4_gateway_dns(gateway: String, dns: String) -> void:
	network_settings.gateway_ipv4 = gateway
	network_settings.dns_ipv4 = dns
	configuration_changed.emit()


func set_ipv6_mode(mode: String) -> void:
	if mode != NetworkSettings.IPV6_AUTOMATIC and mode != NetworkSettings.IPV6_STATIC:
		return
	if network_settings.ipv6_mode == mode:
		return
	network_settings.ipv6_mode = mode
	configuration_changed.emit()


func set_ipv6_gateway_dns(gateway: String, dns: String) -> void:
	network_settings.gateway_ipv6 = gateway
	network_settings.dns_ipv6 = dns
	configuration_changed.emit()


func get_wireless_interface(require_enabled: bool = true) -> DeviceInterface:
	for iface in interfaces:
		if iface.interface_kind == "wireless" and (iface.enabled or not require_enabled):
			return iface
	return null


func get_primary_ipv4_address() -> String:
	for iface in interfaces:
		if not iface.ipv4_address.is_empty():
			return iface.ipv4_address
	return ""


func _ensure_server_service_defaults() -> void:
	if _server_service_defaults_initialized:
		return
	_server_service_defaults_initialized = true
	if http_files.is_empty():
		http_files = {
			"copyrights.html": (
				"<html><head><title>Copyrights</title></head><body>"
				+ "<h1>Copyrights</h1><p>Cisco Packet Tracer simulator.</p></body></html>"
			),
			"helloworld.html": (
				"<html><head><title>Hello World</title></head><body>"
				+ "<h1>Hello World</h1><p>It works!</p></body></html>"
			),
			"image.html": (
				"<html><head><title>Image</title></head><body>"
				+ "<h1>Image</h1><p>Image page.</p></body></html>"
			),
			"index.html": (
				"<html><head><title>Welcome</title></head><body>"
				+ "<h1>Welcome to Cisco Packet Tracer</h1>"
				+ "<p>This page is served by the simulator HTTP service.</p>"
				+ "</body></html>"
			),
			"cscoptlogo177x111.jpg": "Binary image placeholder.",
		}
	http_service_enabled = true
	https_service_enabled = false
	email_smtp_enabled = true
	email_pop3_enabled = true
	if email_domain.is_empty():
		email_domain = "local"


func set_http_service(enabled: bool, use_https: bool = false) -> void:
	if use_https:
		https_service_enabled = enabled
	else:
		http_service_enabled = enabled
	configuration_changed.emit()


func set_http_file(file_name: String, content: String) -> bool:
	var name := file_name.strip_edges()
	if name.is_empty() or name.length() > 128 or name.contains("/") or name.contains("\\"):
		return false
	http_files[name] = content
	configuration_changed.emit()
	return true


func remove_http_file(file_name: String) -> bool:
	if not http_files.has(file_name):
		return false
	http_files.erase(file_name)
	configuration_changed.emit()
	return true


func get_http_file(file_name: String) -> String:
	if http_files.has(file_name):
		return str(http_files[file_name])
	var target := file_name.to_lower()
	for key in http_files:
		if str(key).to_lower() == target:
			return str(http_files[key])
	return ""


func set_email_config(domain: String, smtp_enabled: bool, pop3_enabled: bool) -> bool:
	var value := domain.strip_edges().to_lower()
	if value.is_empty() or value.length() > 63 or value.contains(" "):
		return false
	email_domain = value
	email_smtp_enabled = smtp_enabled
	email_pop3_enabled = pop3_enabled
	configuration_changed.emit()
	return true


func set_email_user(user_name: String, password: String) -> bool:
	var user := user_name.strip_edges().to_lower()
	if user.is_empty() or user.length() > 64 or user.contains("@") or user.contains(" "):
		return false
	email_users[user] = password
	configuration_changed.emit()
	return true


func remove_email_user(user_name: String) -> bool:
	var user := user_name.strip_edges().to_lower()
	if not email_users.has(user):
		return false
	email_users.erase(user)
	configuration_changed.emit()
	return true


func set_dns_service(enabled: bool) -> void:
	if dns_service_enabled == enabled:
		return
	dns_service_enabled = enabled
	configuration_changed.emit()


func add_dns_record(record_name: String, address: String) -> bool:
	var key := record_name.strip_edges().to_lower()
	if key.is_empty() or key.length() > 63:
		return false
	if not NetworkValidation.is_valid_ipv4(address):
		return false
	dns_records[key] = address.strip_edges()
	configuration_changed.emit()
	return true


func remove_dns_record(record_name: String) -> bool:
	var key := record_name.strip_edges().to_lower()
	if not dns_records.has(key):
		return false
	dns_records.erase(key)
	configuration_changed.emit()
	return true


func set_dhcp_service(enabled: bool) -> void:
	if dhcp_service_enabled == enabled:
		return
	dhcp_service_enabled = enabled
	configuration_changed.emit()


func set_dhcp_config(values: Dictionary) -> bool:
	var start_ip := str(values.get("start_ip", dhcp_start_ip)).strip_edges()
	var mask := str(values.get("subnet_mask", dhcp_subnet_mask)).strip_edges()
	var gateway := str(values.get("gateway", dhcp_gateway)).strip_edges()
	var dns := str(values.get("dns", dhcp_dns)).strip_edges()
	var max_users := int(values.get("max_users", dhcp_max_users))
	var pool_name := str(values.get("pool_name", dhcp_pool_name)).strip_edges()
	var interface_name := str(values.get("interface", dhcp_interface)).strip_edges()
	var tftp := str(values.get("tftp", dhcp_tftp)).strip_edges()
	var wlc := str(values.get("wlc", dhcp_wlc)).strip_edges()

	if not NetworkValidation.is_valid_ipv4(start_ip):
		return false
	if not NetworkValidation.is_valid_subnet_mask(mask):
		return false
	if not gateway.is_empty() and not NetworkValidation.is_valid_ipv4(gateway):
		return false
	if not dns.is_empty() and not NetworkValidation.is_valid_ipv4(dns):
		return false
	if max_users < 1 or max_users > 254:
		return false
	if not tftp.is_empty() and not NetworkValidation.is_valid_ipv4(tftp):
		return false
	if not wlc.is_empty() and not NetworkValidation.is_valid_ipv4(wlc):
		return false

	dhcp_start_ip = start_ip
	dhcp_subnet_mask = mask
	dhcp_gateway = gateway
	dhcp_dns = dns
	dhcp_max_users = max_users
	dhcp_pool_name = pool_name if not pool_name.is_empty() else "serverPool"
	dhcp_interface = interface_name
	dhcp_tftp = tftp
	dhcp_wlc = wlc
	configuration_changed.emit()
	return true


func clear_dhcp_config() -> void:
	dhcp_service_enabled = false
	dhcp_start_ip = ""
	dhcp_gateway = ""
	dhcp_dns = ""
	dhcp_max_users = 0
	dhcp_pool_name = "serverPool"
	dhcp_interface = ""
	dhcp_tftp = ""
	dhcp_wlc = ""
	configuration_changed.emit()


func get_dhcp_pool() -> Array[String]:
	var pool: Array[String] = []
	if not NetworkValidation.is_valid_ipv4(dhcp_start_ip):
		return pool
	if not NetworkValidation.is_valid_subnet_mask(dhcp_subnet_mask):
		return pool
	if dhcp_max_users < 1:
		return pool

	var start_value := NetworkValidation.ipv4_to_int(dhcp_start_ip)
	var mask_value := NetworkValidation.ipv4_to_int(dhcp_subnet_mask)
	var network_value := start_value & mask_value
	var broadcast_value := network_value | ((~mask_value) & 0xFFFFFFFF)
	for offset in range(dhcp_max_users):
		var candidate := start_value + offset
		if candidate >= broadcast_value:
			break
		pool.append(NetworkValidation.ipv4_from_int(candidate))
	return pool


func _get_access_point_interfaces() -> Array[Dictionary]:
	var specs: Array[Dictionary] = []

	# Port 0 — съёмный модуль. Пока модуль не установлен, порта нет.
	if installed_module != "":
		var port0 := ModuleCatalog.get_access_point_port0_spec(installed_module)
		if not port0.is_empty():
			specs.append(port0)

	# Port 1 — постоянный встроенный беспроводной интерфейс точки доступа.
	specs.append({
		"name": "Port 1",
		"kind": "wireless",
		"source_module": "",
		"slot_index": -1,
		"bandwidth_mbps": 11,
		"ipv4_mode": NetworkSettings.IPV4_STATIC,
		"ipv6_mode": NetworkSettings.IPV6_STATIC,
	})
	return specs


func _get_server_interfaces() -> Array[Dictionary]:
	var specs: Array[Dictionary] = []
	var slots: Array = installed_server_modules.keys()
	slots.sort()
	for slot_value in slots:
		var slot_index := int(slot_value)
		var module_name := str(installed_server_modules[slot_value])
		var spec := ModuleCatalog.get_server_interface_spec(module_name, slot_index)
		if not spec.is_empty():
			specs.append(spec)
	return specs


func _sync_interfaces_from_module() -> void:
	var specs: Array[Dictionary] = []
	if device_type == "AccessPoint":
		specs = _get_access_point_interfaces()
	elif device_type == "Server":
		specs = _get_server_interfaces()
	elif ModuleCatalog.uses_host_modules(device_type):
		specs = ModuleCatalog.get_network_interfaces(installed_module)
		for spec in specs:
			spec["source_module"] = installed_module
			spec["slot_index"] = -1
	elif ModuleCatalog.is_slot_device(device_type):
		var slots: Array = installed_switch_modules.keys()
		slots.sort()
		for slot_value in slots:
			var slot_index := int(slot_value)
			var module_name := str(installed_switch_modules[slot_value])
			var spec := ModuleCatalog.get_slot_interface_spec(
				device_type, module_name, slot_index
			)
			if not spec.is_empty():
				specs.append(spec)
	else:
		specs = ModuleCatalog.get_builtin_interfaces(device_type)
		for spec in specs:
			spec["source_module"] = ""
			spec["slot_index"] = -1

	var new_signature: Array[String] = []
	for spec in specs:
		new_signature.append("%s|%s|%s|%d" % [
			str(spec.get("name", "")),
			str(spec.get("kind", "ethernet")),
			str(spec.get("source_module", "")),
			int(spec.get("slot_index", -1)),
		])

	var current_signature: Array[String] = []
	for iface in interfaces:
		current_signature.append("%s|%s|%s|%d" % [
			iface.interface_name,
			iface.interface_kind,
			iface.source_module,
			iface.slot_index,
		])

	if new_signature == current_signature:
		return

	var old_by_name: Dictionary = {}
	var old_primary: DeviceInterface = null
	for iface in interfaces:
		old_by_name[iface.interface_name] = iface
		if old_primary == null:
			old_primary = iface

	# Совместимость со старым поведением ПК: настройки первого интерфейса
	# переносятся на новый первый интерфейс при смене модуля.
	if old_primary != null:
		if not old_primary.ipv4_address.is_empty():
			_pending_ipv4 = old_primary.ipv4_address
		_pending_mask = old_primary.subnet_mask
		if not old_primary.ipv6_address.is_empty():
			_pending_ipv6 = old_primary.ipv6_address
		_pending_ipv6_prefix = old_primary.ipv6_prefix

	interfaces.clear()
	var index := 0
	for spec in specs:
		var interface_name := str(spec.get("name", "Interface%d" % index))
		var interface_kind := str(spec.get("kind", "ethernet"))
		var source_module := str(spec.get("source_module", ""))
		var slot_index := int(spec.get("slot_index", -1))
		var old_interface = old_by_name.get(interface_name)
		var mac_address := ""
		if old_interface != null:
			mac_address = old_interface.mac_address
		if mac_address.is_empty():
			mac_address = _generate_mac(slot_index if slot_index >= 0 else index)

		var network_interface := DeviceInterface.new(interface_name, mac_address)
		network_interface.interface_kind = interface_kind
		network_interface.source_module = source_module
		network_interface.slot_index = slot_index
		network_interface.provider_name = str(spec.get("provider_name", ""))
		network_interface.subnet_mask = str(spec.get("subnet_mask", network_interface.subnet_mask))
		network_interface.bandwidth_mbps = int(spec.get("bandwidth_mbps", 10))
		network_interface.bandwidth_kbps = int(spec.get("bandwidth_kbps", 0))
		var bandwidth_mode := str(spec.get("bandwidth_mode", DeviceInterface.BANDWIDTH_AUTO))
		if bandwidth_mode == DeviceInterface.BANDWIDTH_10MBPS \
				or bandwidth_mode == DeviceInterface.BANDWIDTH_100MBPS \
				or bandwidth_mode == DeviceInterface.BANDWIDTH_1000MBPS \
				or bandwidth_mode == DeviceInterface.BANDWIDTH_AUTO:
			network_interface.bandwidth_mode = bandwidth_mode
		var duplex_mode := str(spec.get("duplex_mode", DeviceInterface.DUPLEX_AUTO))
		if duplex_mode == DeviceInterface.DUPLEX_HALF \
				or duplex_mode == DeviceInterface.DUPLEX_FULL \
				or duplex_mode == DeviceInterface.DUPLEX_AUTO:
			network_interface.duplex_mode = duplex_mode
		var ipv6_prefix := int(spec.get("ipv6_prefix", 64))
		network_interface.ipv6_prefix = clampi(ipv6_prefix, 0, 128)
		var ipv4_mode := str(spec.get("ipv4_mode", NetworkSettings.IPV4_STATIC))
		if ipv4_mode == NetworkSettings.IPV4_DHCP or ipv4_mode == NetworkSettings.IPV4_STATIC:
			network_interface.ipv4_mode = ipv4_mode
		var ipv6_mode := str(spec.get("ipv6_mode", NetworkSettings.IPV6_STATIC))
		if ipv6_mode == NetworkSettings.IPV6_AUTOMATIC or ipv6_mode == NetworkSettings.IPV6_STATIC:
			network_interface.ipv6_mode = ipv6_mode

		if old_interface != null:
			_copy_interface_state(old_interface, network_interface)
			# У точки доступа Port 0 — это новый модуль в слоте. При его
			# замене скорость и дуплекс должны соответствовать модулю,
			# а не старому порту с тем же именем.
			if device_type == "AccessPoint" and interface_name == "Port 0":
				network_interface.bandwidth_mbps = int(
					spec.get("bandwidth_mbps", network_interface.bandwidth_mbps)
				)
				network_interface.bandwidth_mode = str(
					spec.get("bandwidth_mode", network_interface.bandwidth_mode)
				)
				network_interface.duplex_mode = str(
					spec.get("duplex_mode", network_interface.duplex_mode)
				)
		elif index == 0 and ModuleCatalog.uses_host_modules(device_type):
			# Host-устройство сохраняет IP первого интерфейса при смене модуля.
			network_interface.ipv4_address = _pending_ipv4
			network_interface.subnet_mask = _pending_mask
			network_interface.ipv6_address = _pending_ipv6
			network_interface.ipv6_prefix = _pending_ipv6_prefix

		interfaces.append(network_interface)
		index += 1

	_ensure_mac_addresses()
	interfaces_changed.emit()


func _copy_interface_state(source: DeviceInterface, target: DeviceInterface) -> void:
	target.enabled = source.enabled
	target.provider_name = source.provider_name
	target.bandwidth_mode = source.bandwidth_mode
	target.bandwidth_mbps = source.bandwidth_mbps
	target.bandwidth_kbps = source.bandwidth_kbps
	target.duplex_mode = source.duplex_mode
	target.ipv4_mode = source.ipv4_mode
	target.ipv4_address = source.ipv4_address
	target.subnet_mask = source.subnet_mask
	target.ipv6_mode = source.ipv6_mode
	target.ipv6_address = source.ipv6_address
	target.ipv6_prefix = source.ipv6_prefix
	target.wireless.ssid = source.wireless.ssid
	target.wireless.authentication_mode = source.wireless.authentication_mode
	target.wireless.wep_key = source.wireless.wep_key
	target.wireless.psk_passphrase = source.wireless.psk_passphrase
	target.wireless.user_id = source.wireless.user_id
	target.wireless.password = source.wireless.password
	target.wireless.eap_method = source.wireless.eap_method
	target.wireless.eap_user_name = source.wireless.eap_user_name
	target.wireless.eap_password = source.wireless.eap_password
	target.wireless.encryption_type = source.wireless.encryption_type
	target.wireless.channel_5ghz = source.wireless.channel_5ghz
	target.wireless.coverage_range_m = source.wireless.coverage_range_m


func _ensure_mac_addresses() -> void:
	for index in interfaces.size():
		var iface := interfaces[index]
		if iface.mac_address.is_empty():
			iface.mac_address = _generate_mac(index)
		iface.refresh_link_local()


func _generate_mac(index: int) -> String:
	# Локально администрируемый MAC, уникальный в пределах текущей сессии.
	var value: int = get_instance_id() + index * 7919
	return "02:1A:%02X:%02X:%02X:%02X" % [
		(value >> 24) & 0xFF,
		(value >> 16) & 0xFF,
		(value >> 8) & 0xFF,
		value & 0xFF,
	]


# --- Модули ---

func set_power(on: bool) -> void:
	is_powered_on = on


# Очищает сессию командной строки. Вызывается при выключении питания,
# чтобы после включения ПК консоль начиналась с чистого листа.
func reset_command_prompt_session() -> void:
	command_prompt_output = ""
	command_prompt_input = ""
	command_prompt_initialized = false


# Начальное состояние из уровня: без запуска загрузки и без записи
# «Power off.» в консоль. Так коммутатор может стартовать выключенным.
func set_initial_power(on: bool) -> void:
	if is_powered_on == on:
		return
	_suppress_power_boot = true
	is_powered_on = on
	_suppress_power_boot = false


func can_modify_modules() -> bool:
	return not is_powered_on


# Поставить модуль в единственный слот ПК.
# Возвращает {ok: bool, reason: String}.
func install_module(module_name: String) -> Dictionary:
	if is_powered_on:
		return {"ok": false, "reason": "power_on_add"}
	if installed_module != "":
		return {"ok": false, "reason": "occupied"}
	if not ModuleCatalog.has_module(module_name):
		return {"ok": false, "reason": "unknown"}

	installed_module = module_name
	_sync_interfaces_from_module()
	_refresh_active_module()
	return {"ok": true, "reason": ""}


# Извлечь модуль из единственного слота ПК.
func remove_module() -> Dictionary:
	if is_powered_on:
		return {"ok": false, "reason": "power_on_remove"}
	if installed_module == "":
		return {"ok": false, "reason": "empty"}

	installed_module = ""
	_sync_interfaces_from_module()
	_refresh_active_module()
	return {"ok": true, "reason": ""}


# Поставить модуль в конкретный слот коммутатора или сервера.
func install_module_in_slot(module_name: String, slot_index: int) -> Dictionary:
	if device_type == "Server":
		return _install_server_module_in_slot(module_name, slot_index)
	if not ModuleCatalog.is_slot_device(device_type):
		return install_module(module_name)
	if is_powered_on:
		return {"ok": false, "reason": "power_on_add"}
	if slot_index < 0 or slot_index >= ModuleCatalog.get_slot_count(device_type):
		return {"ok": false, "reason": "invalid_slot"}
	if str(installed_switch_modules.get(slot_index, "")) != "":
		return {"ok": false, "reason": "occupied"}
	if not ModuleCatalog.has_slot_module(device_type, module_name):
		return {"ok": false, "reason": "unknown"}

	installed_switch_modules[slot_index] = module_name
	_sync_interfaces_from_module()
	return {"ok": true, "reason": ""}


# Извлечь модуль из конкретного слота коммутатора или сервера.
func remove_module_from_slot(slot_index: int) -> Dictionary:
	if device_type == "Server":
		return _remove_server_module_from_slot(slot_index)
	if not ModuleCatalog.is_slot_device(device_type):
		return remove_module()
	if is_powered_on:
		return {"ok": false, "reason": "power_on_remove"}
	if slot_index < 0 or slot_index >= ModuleCatalog.get_slot_count(device_type):
		return {"ok": false, "reason": "invalid_slot"}
	if str(installed_switch_modules.get(slot_index, "")) == "":
		return {"ok": false, "reason": "empty"}

	installed_switch_modules.erase(slot_index)
	_sync_interfaces_from_module()
	return {"ok": true, "reason": ""}


func _install_server_module_in_slot(module_name: String, slot_index: int) -> Dictionary:
	if is_powered_on:
		return {"ok": false, "reason": "power_on_add"}
	if slot_index < 0 or slot_index >= ModuleCatalog.SERVER_SLOT_COUNT:
		return {"ok": false, "reason": "invalid_slot"}
	if str(installed_server_modules.get(slot_index, "")) != "":
		return {"ok": false, "reason": "occupied"}
	if not ModuleCatalog.is_server_module(module_name):
		return {"ok": false, "reason": "unknown"}

	installed_server_modules[slot_index] = module_name
	_sync_interfaces_from_module()
	return {"ok": true, "reason": ""}


func _remove_server_module_from_slot(slot_index: int) -> Dictionary:
	if is_powered_on:
		return {"ok": false, "reason": "power_on_remove"}
	if slot_index < 0 or slot_index >= ModuleCatalog.SERVER_SLOT_COUNT:
		return {"ok": false, "reason": "invalid_slot"}
	if str(installed_server_modules.get(slot_index, "")) == "":
		return {"ok": false, "reason": "empty"}

	installed_server_modules.erase(slot_index)
	_sync_interfaces_from_module()
	return {"ok": true, "reason": ""}


# Установка предустановленного модуля из JSON уровня (без проверок питания).
func set_initial_module(module_name: String) -> void:
	if device_type == "Server":
		set_initial_server_module(module_name, 0)
		return
	if not ModuleCatalog.has_module(module_name):
		push_warning("Неизвестный модуль в уровне: " + module_name)
		return
	installed_module = module_name
	_sync_interfaces_from_module()
	_refresh_active_module()


func set_initial_server_module(module_name: String, slot_index: int) -> void:
	if not ModuleCatalog.is_server_module(module_name):
		push_warning("Неизвестный модуль сервера в уровне: " + module_name)
		return
	if slot_index < 0 or slot_index >= ModuleCatalog.SERVER_SLOT_COUNT:
		push_warning("Некорректный слот модуля сервера: " + str(slot_index))
		return
	installed_server_modules[slot_index] = module_name
	_sync_interfaces_from_module()


func set_initial_switch_module(module_name: String, slot_index: int) -> void:
	if not ModuleCatalog.has_slot_module(device_type, module_name):
		push_warning("Неизвестный модуль в уровне: " + module_name)
		return
	if slot_index < 0 or slot_index >= ModuleCatalog.get_slot_count(device_type):
		push_warning("Некорректный слот модуля: " + str(slot_index))
		return
	installed_switch_modules[slot_index] = module_name
	_sync_interfaces_from_module()


# Уровень может начаться с полностью пустыми слотами. Коммутатор при
# создании получает заводские модули, поэтому их нужно явно убрать.
func clear_initial_modules() -> void:
	# У маршрутизатора заводские модули являются частью задания: именно они
	# дают порты FastEthernet0/0, Ethernet1/0, GigabitEthernet2/0 и Serial3/0.
	if device_type == "Router":
		return
	installed_module = ""
	installed_switch_modules.clear()
	installed_server_modules.clear()
	_slot_defaults_initialized = true
	_sync_interfaces_from_module()
	_refresh_active_module()


# Серверные службы по умолчанию включены. Для учебных уровней, где игрок
# должен настроить их сам, возвращаем чистое состояние, сохраняя файлы HTTP.
func reset_server_services() -> void:
	if device_type != "Server":
		return
	http_service_enabled = false
	https_service_enabled = false
	email_smtp_enabled = false
	email_pop3_enabled = false
	email_domain = "local"
	email_users.clear()
	email_messages.clear()
	dns_service_enabled = false
	dns_records.clear()
	dns_cache.clear()
	clear_dhcp_config()
	configuration_changed.emit()


# --- Почтовый клиент устройства ---

func is_email_profile_configured() -> bool:
	return (
		not email_address.is_empty()
		and not email_incoming_server.is_empty()
		and not email_outgoing_server.is_empty()
		and not email_login.is_empty()
		and not email_password.is_empty()
	)


func set_email_client_profile(
	profile_name: String,
	address: String,
	incoming_server: String,
	outgoing_server: String,
	login: String,
	password: String
) -> bool:
	if device_type not in ["PC", "Laptop", "Tablet", "Server"]:
		return false
	var name_value := profile_name.strip_edges()
	var address_value := address.strip_edges()
	var incoming_value := incoming_server.strip_edges()
	var outgoing_value := outgoing_server.strip_edges()
	var login_value := login.strip_edges()
	var password_value := password.strip_edges()
	if not _is_valid_email_address(address_value):
		return false
	if incoming_value.is_empty() or incoming_value.contains(" "):
		return false
	if outgoing_value.is_empty() or outgoing_value.contains(" "):
		return false
	if login_value.is_empty() or login_value.contains(" "):
		return false
	if login_value.to_lower() != address_value.get_slice("@", 0).to_lower():
		return false
	if password_value.is_empty() or password_value.contains(" "):
		return false

	var address_changed := email_address != address_value
	email_profile_name = name_value
	email_address = address_value
	email_incoming_server = incoming_value
	email_outgoing_server = outgoing_value
	email_login = login_value
	email_password = password_value
	if address_changed:
		email_local_messages.clear()
	configuration_changed.emit()
	return true


func clear_email_client_profile(clear_messages: bool = true) -> void:
	email_profile_name = ""
	email_address = ""
	email_incoming_server = ""
	email_outgoing_server = ""
	email_login = ""
	email_password = ""
	if clear_messages:
		email_local_messages.clear()
	configuration_changed.emit()


func get_email_client_profile() -> Dictionary:
	return {
		"name": email_profile_name,
		"address": email_address,
		"incoming_server": email_incoming_server,
		"outgoing_server": email_outgoing_server,
		"login": email_login,
		"password": email_password,
	}


func _is_valid_email_address(value: String) -> bool:
	var text := value.strip_edges()
	if text.is_empty() or text.contains(" ") or text.contains("\n") \
			or text.contains("\t") or text.count("@") != 1:
		return false
	var parts := text.split("@", true, 1)
	if parts.size() != 2:
		return false
	if parts[0].is_empty() or parts[1].is_empty():
		return false
	return true


# --- Статические маршруты, RIP и конфигурация маршрутизатора ---

func add_static_route(network: String, mask: String, next_hop: String) -> bool:
	if device_type != "Router":
		return false
	var network_value := network.strip_edges()
	var mask_value := mask.strip_edges()
	var next_hop_value := next_hop.strip_edges()
	if not NetworkValidation.is_valid_ipv4(network_value):
		return false
	if not NetworkValidation.is_valid_subnet_mask(mask_value):
		return false
	if not NetworkValidation.is_valid_ipv4(next_hop_value):
		return false
	for route in static_routes:
		if str(route.get("network", "")) == network_value \
				and str(route.get("mask", "")) == mask_value \
				and str(route.get("next_hop", "")) == next_hop_value:
			return false
	static_routes.append({
		"network": network_value,
		"mask": mask_value,
		"next_hop": next_hop_value,
	})
	_log_console("ip route %s %s %s" % [network_value, mask_value, next_hop_value])
	configuration_changed.emit()
	return true


func remove_static_route(index: int) -> bool:
	if index < 0 or index >= static_routes.size():
		return false
	var route: Dictionary = static_routes[index]
	static_routes.remove_at(index)
	_log_console("no ip route %s %s %s" % [
		str(route.get("network", "")),
		str(route.get("mask", "")),
		str(route.get("next_hop", "")),
	])
	configuration_changed.emit()
	return true


func get_static_routes() -> Array[Dictionary]:
	return static_routes.duplicate(true)


func set_rip_enabled(enabled: bool) -> void:
	if device_type != "Router" or rip_enabled == enabled:
		return
	rip_enabled = enabled
	if enabled:
		_log_console("router rip")
		_log_console("version 2")
	else:
		_log_console("no router rip")
	configuration_changed.emit()


func add_rip_network(network: String) -> bool:
	if device_type != "Router":
		return false
	var value := network.strip_edges()
	if not NetworkValidation.is_valid_ipv4(value):
		return false
	if rip_networks.has(value):
		return false
	rip_networks.append(value)
	_log_console("network %s" % value)
	configuration_changed.emit()
	return true


func remove_rip_network(network: String) -> bool:
	var value := network.strip_edges()
	if not rip_networks.has(value):
		return false
	rip_networks.erase(value)
	_log_console("no network %s" % value)
	configuration_changed.emit()
	return true


func set_rip_timers(update: int, invalid: int, holddown: int, flush: int) -> bool:
	if device_type != "Router":
		return false
	if update < 1 or invalid <= update or holddown < invalid or flush <= holddown:
		return false
	rip_timers = {
		"update": update,
		"invalid": invalid,
		"holddown": holddown,
		"flush": flush,
	}
	_log_console("timers basic %d %d %d %d" % [update, invalid, holddown, flush])
	configuration_changed.emit()
	return true


func get_running_config_text() -> String:
	var lines: Array[String] = [
		"hostname %s" % hostname,
		"!",
	]
	for iface in interfaces:
		lines.append("interface %s" % iface.interface_name)
		if not iface.ipv4_address.is_empty():
			lines.append(" ip address %s %s" % [iface.ipv4_address, iface.subnet_mask])
		if not iface.enabled:
			lines.append(" shutdown")
		lines.append("!")
	if rip_enabled:
		lines.append("router rip")
		lines.append(" version 2")
		for network in rip_networks:
			lines.append(" network %s" % network)
		lines.append("!")
	for route in static_routes:
		lines.append("ip route %s %s %s" % [
			str(route.get("network", "")),
			str(route.get("mask", "")),
			str(route.get("next_hop", "")),
		])
	lines.append("end")
	return "\n".join(lines)


func save_startup_config() -> void:
	if device_type != "Router":
		return
	startup_config = get_running_config_text()
	_log_console("copy running-config startup-config")
	configuration_changed.emit()


func erase_nvram() -> void:
	if device_type != "Router":
		return
	startup_config = ""
	_log_console("erase nvram:")
	configuration_changed.emit()


func load_startup_config() -> bool:
	if device_type != "Router" or startup_config.is_empty():
		return false
	_log_console("copy startup-config running-config")
	configuration_changed.emit()
	return true


func set_hostname(value: String) -> bool:
	var trimmed := value.strip_edges()
	if trimmed.is_empty() or trimmed.length() > 32:
		return false
	if hostname == trimmed:
		return true
	hostname = trimmed
	if device_type == "Router":
		_log_console("hostname %s" % hostname)
	else:
		_log_console("Hostname set to %s" % hostname)
	return true


func get_console_text() -> String:
	var text := console.get_text()
	if device_type in ["Switch", "Router"] and is_powered_on and not is_booting:
		var prompt := "%s>" % hostname
		if text.is_empty():
			return prompt
		return text + "\n" + prompt
	return text


func _log_console(line: String) -> void:
	if device_type in ["Switch", "Router"] and is_powered_on and not is_booting:
		console.append_line(line)


func _start_device_boot() -> void:
	if device_type not in ["Switch", "Router"] or not is_inside_tree():
		return

	_boot_generation += 1
	var generation := _boot_generation
	is_booting = true
	console.clear()
	boot_state_changed.emit(true)
	boot_started.emit()
	if device_type == "Router":
		_run_router_boot(generation)
	else:
		_run_switch_boot(generation)


func _run_switch_boot(generation: int) -> void:
	var started_at := Time.get_ticks_msec()
	console.append_line("Boot Sector Filesystem (bs:) installed, fsid: 3")
	console.append_line("Parameter Block Filesystem (pb:) installed, fsid: 4")
	console.append_line("")

	if not await _boot_wait(0.6, generation):
		return

	console.append_line('Loading "flash:/pt3000-i6q4l2-mz.121-22.EA4.bin"...')
	console.append_line("")

	# Полоса загрузки: символы # дописываются в одну строку.
	for _index in range(74):
		if not await _boot_wait(0.04, generation):
			return
		console.append_text("#")
	console.append_text(" [OK]")

	if not await _boot_wait(0.3, generation):
		return

	var rights_lines: Array[String] = [
		"              Restricted Rights Legend",
		"",
		"Use, duplication, or disclosure by the Government is",
		"subject to restrictions as set forth in subparagraph",
		"(c) of the Commercial Computer Software - Restricted",
		"Rights clause at FAR sec. 52.227-19 and subparagraph",
		"(c) (1) (ii) of the Rights in Technical Data and Computer",
		"Software clause at DFARS sec. 252.227-7013.",
		"",
		"           cisco Systems, Inc.",
		"           170 West Tasman Drive",
		"           San Jose, California 95134-1706",
		"",
		"",
	]
	for line in rights_lines:
		if not await _boot_wait(0.05, generation):
			return
		console.append_line(line)

	if not await _boot_wait(0.3, generation):
		return

	var ios_lines: Array[String] = [
		"Cisco Internetwork Operating System Software",
		"IOS (tm) PT3000 Software (PT3000-I6Q4L2-M), Version 12.1(22)EA4, RELEASE SOFTWARE (fc1)",
		"Copyright (c) 1986-2006 by cisco Systems, Inc.",
		"Compiled Fri 12-May-06 17:19 by pt_team",
		"",
	]
	for line in ios_lines:
		if not await _boot_wait(0.08, generation):
			return
		console.append_line(line)

	if not await _boot_wait(0.3, generation):
		return

	var base_mac := "00D0.58DD.11D7"
	var primary := get_primary_interface()
	if primary != null and not primary.get_mac_cisco().is_empty():
		base_mac = primary.get_mac_cisco()

	var hardware_lines: Array[String] = [
		"Cisco WS-CSwitch-PT (RC32300) processor (revision C0) with 21039K bytes of memory.",
		"Processor board ID FHK0610Z0WC",
		"Running Standard Image",
		"%d Ethernet/IEEE 802.3 interface(s)" % interfaces.size(),
		"",
		"63488K bytes of flash-simulated non-volatile configuration memory.",
		"Base ethernet MAC Address: %s" % base_mac,
		"Motherboard assembly number: 73-5781-09",
		"Power supply part number: 34-0965-01",
		"Motherboard serial number: FOC061004SZ",
		"Power supply serial number: DAB0609127D",
		"Model revision number: C0",
		"Motherboard revision number: A0",
		"Model number: WS-CSwitch-PT",
		"System serial number: %s" % serial_number,
		"",
	]
	for line in hardware_lines:
		if not await _boot_wait(0.05, generation):
			return
		console.append_line(line)

	if not await _boot_wait(0.3, generation):
		return

	console.append_line("Initializing switch modules...")
	var slots: Array = installed_switch_modules.keys()
	slots.sort()
	for slot_value in slots:
		if not await _boot_wait(0.1, generation):
			return
		var slot_index := int(slot_value)
		var module_name := str(installed_switch_modules[slot_value])
		console.append_line("Slot %d: %s ... OK" % [slot_index, module_name])
	if slots.is_empty():
		console.append_line("No switch modules installed.")

	if not await _boot_wait(0.3, generation):
		return

	console.append_line("Bringing up interfaces...")
	for iface in interfaces:
		if not await _boot_wait(0.1, generation):
			return
		if iface.enabled:
			console.append_line("%s ... up" % iface.interface_name)

	# Загрузка всегда занимает 10 секунд от момента включения.
	var elapsed := float(Time.get_ticks_msec() - started_at) / 1000.0
	var remaining := maxf(10.0 - elapsed, 0.0)
	if remaining > 0.0:
		if not await _boot_wait(remaining, generation):
			return

	console.append_line("")
	console.append_line("Press RETURN to get started!")
	is_booting = false
	boot_state_changed.emit(false)
	boot_finished.emit()


func _run_router_boot(generation: int) -> void:
	var started_at := Time.get_ticks_msec()
	var bootstrap_lines: Array[String] = [
		"System Bootstrap, Version 12.1(3r)T2, RELEASE SOFTWARE (fc1)",
		"Copyright (c) 2000 by cisco Systems, Inc.",
		"Initializing memory for ECC",
		"..",
		"PT1000 processor with 524288 Kbytes of main memory",
		"Main memory is configured to 64 bit mode with ECC enabled",
		"",
		"Readonly ROMMON initialized",
		"",
		"Self decompressing the image :",
	]
	for line in bootstrap_lines:
		if not await _boot_wait(0.06, generation):
			return
		console.append_line(line)

	# Полоса распаковки образа, как в реальном выводе IOS.
	for _index in range(74):
		if not await _boot_wait(0.035, generation):
			return
		console.append_text("#")
	console.append_text(" [OK]")

	if not await _boot_wait(0.3, generation):
		return

	var rights_lines: Array[String] = [
		"",
		"              Restricted Rights Legend",
		"",
		"Use, duplication, or disclosure by the Government is",
		"subject to restrictions as set forth in subparagraph",
		"(c) of the Commercial Computer Software - Restricted",
		"Rights clause at FAR sec. 52.227-19 and subparagraph",
		"(c) (1) (ii) of the Rights in Technical Data and Computer",
		"Software clause at DFARS sec. 252.227-7013.",
		"",
		"           cisco Systems, Inc.",
		"           170 West Tasman Drive",
		"           San Jose, California 95134-1706",
		"",
		"",
	]
	for line in rights_lines:
		if not await _boot_wait(0.04, generation):
			return
		console.append_line(line)

	if not await _boot_wait(0.25, generation):
		return

	var ios_lines: Array[String] = [
		"Cisco Internetwork Operating System Software",
		"IOS (tm) PT1000 Software (PT1000-I-M), Version 12.2(28), RELEASE SOFTWARE (fc5)",
		"Technical Support: http://www.cisco.com/techsupport",
		"Copyright (c) 1986-2005 by cisco Systems, Inc.",
		"Compiled Wed 27-Apr-04 19:01 by miwang",
		"",
		"PT 1001 (PTSC2005) processor (revision 0x200) with 60416K/5120K bytes of memory",
		"Processor board ID PT0123 (0123)",
		"PT2005 processor: part number 0, mask 01",
		"Bridging software.",
		"X.25 software, Version 3.0.0.",
	]
	for line in ios_lines:
		if not await _boot_wait(0.06, generation):
			return
		console.append_line(line)

	var ethernet_count := 0
	var fast_ethernet_count := 0
	var gigabit_count := 0
	var serial_count := 0
	for iface in interfaces:
		if iface.interface_name.begins_with("FastEthernet"):
			fast_ethernet_count += 1
		elif iface.interface_name.begins_with("GigabitEthernet"):
			gigabit_count += 1
		elif iface.interface_name.begins_with("Ethernet"):
			ethernet_count += 1
		elif iface.interface_name.begins_with("Serial"):
			serial_count += 1

	var hardware_lines: Array[String] = []
	if ethernet_count > 0:
		hardware_lines.append("%d Ethernet/IEEE 802.3 interface(s)" % ethernet_count)
	if fast_ethernet_count > 0:
		hardware_lines.append("%d FastEthernet/IEEE 802.3 interface(s)" % fast_ethernet_count)
	if gigabit_count > 0:
		hardware_lines.append("%d Gigabit Ethernet/IEEE 802.3 interface(s)" % gigabit_count)
	if serial_count > 0:
		hardware_lines.append("%d Low-speed serial(sync/async) network interface(s)" % serial_count)
	hardware_lines.append_array([
		"32K bytes of non-volatile configuration memory.",
		"63488K bytes of ATA CompactFlash (Read/Write)",
		"",
		"",
		"         --- System Configuration Dialog ---",
		"",
		"Would you like to enter the initial configuration dialog? [yes/no]: n",
		"",
		"",
		"Press RETURN to get started!",
		"",
	])
	for line in hardware_lines:
		if not await _boot_wait(0.06, generation):
			return
		console.append_line(line)

	# Загрузка маршрутизатора также занимает 10 секунд.
	var elapsed := float(Time.get_ticks_msec() - started_at) / 1000.0
	var remaining := maxf(10.0 - elapsed, 0.0)
	if remaining > 0.0:
		if not await _boot_wait(remaining, generation):
			return

	console.append_line("")
	is_booting = false
	boot_state_changed.emit(false)
	boot_finished.emit()


func _boot_wait(seconds: float, generation: int) -> bool:
	if not _boot_is_current(generation):
		return false
	await get_tree().create_timer(seconds).timeout
	return _boot_is_current(generation)


func _boot_is_current(generation: int) -> bool:
	return is_inside_tree() and is_powered_on and is_booting and generation == _boot_generation


func _cancel_device_boot() -> void:
	_boot_generation += 1
	if is_booting:
		is_booting = false
		boot_state_changed.emit(false)
	console.append_line("Power off.")


func _refresh_active_module() -> void:
	if ModuleCatalog.is_slot_device(device_type):
		active_module = ""
		return
	active_module = installed_module if is_powered_on else ""
	if is_powered_on and active_module != "":
		modules_applied.emit(self, active_module)
