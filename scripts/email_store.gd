extends RefCounted
class_name EmailStore

# Учебная модель электронной почты. Клиент подключается к SMTP-серверу
# (порт 25) для отправки и к POP3-серверу (порт 110) для получения писем.
# Реальные сокеты не используются: доступность сервера проверяется по
# топологии и таблицам маршрутизации симулятора.

static var _archive: Array[Dictionary] = []
static var _next_id := 1


static func reset() -> void:
	_archive.clear()
	_next_id = 1


# Совместимый со старым кодом вызов без клиентского профиля.
static func send(sender: String, recipient: String, subject: String, body: String) -> Dictionary:
	var validation := _validate_message(sender, recipient, subject, body)
	if not bool(validation.get("ok", false)):
		return validation
	var message: Dictionary = validation.get("message", {})
	var domain := str(message.get("to", "")).get_slice("@", 1).to_lower()
	var server := find_server_for_domain(domain)
	if server == null:
		return {"ok": false, "reason": "Почтовый сервер для домена %s не найден." % domain}
	if not server.email_smtp_enabled:
		return {"ok": false, "reason": "SMTP выключен на сервере %s." % server.device_name}
	var recipient_user := str(message.get("to", "")).get_slice("@", 0).to_lower()
	if not server.email_users.is_empty() and not server.email_users.has(recipient_user):
		return {
			"ok": false,
			"reason": "Пользователь %s не зарегистрирован на сервере %s."
				% [recipient_user, server.device_name],
		}
	message["server"] = server.device_name
	server.email_messages.append(message.duplicate(true))
	_archive.append(message.duplicate(true))
	return {"ok": true, "reason": "", "message": message.duplicate(true), "server": server}


static func send_from_device(
	source: Device,
	sender: String,
	recipient: String,
	subject: String,
	body: String
) -> Dictionary:
	if source == null or not is_instance_valid(source):
		return {"ok": false, "reason": "Устройство отправителя недоступно."}
	if not source.is_operational():
		return {"ok": false, "reason": "Устройство отправителя выключено."}
	if not source.is_email_profile_configured():
		return {
			"ok": false,
			"reason": "Сначала настройте почтовый профиль в приложении Configure Mail.",
		}
	var from_text := sender.strip_edges()
	if from_text.to_lower() != source.email_address.to_lower():
		return {
			"ok": false,
			"reason": "Адрес отправителя должен совпадать с адресом в профиле устройства.",
		}

	var validation := _validate_message(from_text, recipient, subject, body)
	if not bool(validation.get("ok", false)):
		return validation
	var message: Dictionary = validation.get("message", {})
	var to_text := str(message.get("to", ""))
	var domain := to_text.get_slice("@", 1).to_lower()

	var resolved_outgoing := _resolve_server_for_client(
		source, source.email_outgoing_server, "SMTP"
	)
	if not bool(resolved_outgoing.get("ok", false)):
		return resolved_outgoing
	var outgoing_server: Device = resolved_outgoing.get("server")
	var outgoing_address := str(resolved_outgoing.get("address", ""))

	var recipient_server := find_server_for_domain(domain)
	if recipient_server == null:
		return {
			"ok": false,
			"reason": "DNS/почта: сервер для домена %s не найден." % domain,
		}
	if outgoing_server != recipient_server:
		return {
			"ok": false,
			"reason": "Сервер %s не обслуживает домен %s. Пересылка между серверами не настроена."
				% [outgoing_server.device_name, domain],
		}
	if not outgoing_server.email_smtp_enabled:
		return {
			"ok": false,
			"reason": "SMTP выключен на сервере %s." % outgoing_server.device_name,
		}

	var login := source.email_login.to_lower()
	if not outgoing_server.email_users.has(login):
		return {
			"ok": false,
			"reason": "На сервере %s нет учётной записи %s."
				% [outgoing_server.device_name, source.email_login],
		}
	if str(outgoing_server.email_users.get(login, "")) != source.email_password:
		return {
			"ok": false,
			"reason": "SMTP: неверный пароль для учётной записи %s." % source.email_login,
		}

	var recipient_user := to_text.get_slice("@", 0).to_lower()
	if not outgoing_server.email_users.is_empty() and not outgoing_server.email_users.has(recipient_user):
		return {
			"ok": false,
			"reason": "Пользователь %s не зарегистрирован на сервере %s."
				% [recipient_user, outgoing_server.device_name],
		}

	var route_error := _service_route_error(source, outgoing_server, outgoing_address)
	if not route_error.is_empty():
		return {
			"ok": false,
			"reason": "SMTP: сервер %s недоступен. %s"
				% [outgoing_server.device_name, route_error],
		}

	message["server"] = outgoing_server.device_name
	message["server_address"] = outgoing_address
	message["protocol"] = "SMTP"
	outgoing_server.email_messages.append(message.duplicate(true))
	_archive.append(message.duplicate(true))
	return {
		"ok": true,
		"reason": "",
		"message": message.duplicate(true),
		"server": outgoing_server,
	}


static func receive_from_device(device: Device) -> Dictionary:
	if device == null or not is_instance_valid(device):
		return {"ok": false, "reason": "Устройство недоступно."}
	if not device.is_operational():
		return {"ok": false, "reason": "Устройство выключено."}
	if not device.is_email_profile_configured():
		return {
			"ok": false,
			"reason": "Сначала настройте почтовый профиль в приложении Configure Mail.",
		}
	var local_part := device.email_address.get_slice("@", 0).to_lower()
	if local_part != device.email_login.to_lower():
		return {
			"ok": false,
			"reason": "Имя пользователя должно совпадать с частью адреса до @.",
		}

	var resolved := _resolve_server_for_client(
		device, device.email_incoming_server, "POP3"
	)
	if not bool(resolved.get("ok", false)):
		return resolved
	var server: Device = resolved.get("server")
	var server_address := str(resolved.get("address", ""))
	if not server.email_pop3_enabled:
		return {
			"ok": false,
			"reason": "POP3 выключен на сервере %s." % server.device_name,
		}
	var login := device.email_login.to_lower()
	if not server.email_users.has(login):
		return {
			"ok": false,
			"reason": "На сервере %s нет учётной записи %s."
				% [server.device_name, device.email_login],
		}
	if str(server.email_users.get(login, "")) != device.email_password:
		return {
			"ok": false,
			"reason": "POP3: неверный пароль для учётной записи %s." % device.email_login,
		}
	var route_error := _service_route_error(device, server, server_address)
	if not route_error.is_empty():
		return {
			"ok": false,
			"reason": "POP3: сервер %s недоступен. %s" % [server.device_name, route_error],
		}

	var address := device.email_address.to_lower()
	var received: Array[Dictionary] = []
	var remaining: Array[Dictionary] = []
	for message in server.email_messages:
		if str(message.get("to", "")).to_lower() == address:
			var copy := (message as Dictionary).duplicate(true)
			copy["received_at"] = Time.get_datetime_string_from_system(false, true)
			copy["protocol"] = "POP3"
			device.email_local_messages.append(copy)
			received.append(copy.duplicate(true))
		else:
			remaining.append((message as Dictionary).duplicate(true))
	if not received.is_empty():
		server.email_messages = remaining
	return {"ok": true, "reason": "", "count": received.size(), "messages": received}


static func _validate_message(
	sender: String,
	recipient: String,
	subject: String,
	body: String
) -> Dictionary:
	var from_text := sender.strip_edges()
	var to_text := recipient.strip_edges()
	var subject_text := subject.strip_edges()
	var body_text := body.strip_edges()
	if from_text.is_empty():
		return {"ok": false, "reason": "Поле From не должно быть пустым."}
	if not is_valid_address(from_text):
		return {"ok": false, "reason": "Некорректный адрес отправителя."}
	if to_text.is_empty():
		return {"ok": false, "reason": "Поле To не должно быть пустым."}
	if not is_valid_address(to_text):
		return {"ok": false, "reason": "Некорректный адрес получателя."}
	if subject_text.is_empty():
		return {"ok": false, "reason": "Поле Subject не должно быть пустым."}
	if body_text.is_empty():
		return {"ok": false, "reason": "Введите текст письма."}
	var message := {
		"id": _next_id,
		"from": from_text,
		"to": to_text,
		"subject": subject_text,
		"body": body_text,
		"created_at": Time.get_datetime_string_from_system(false, true),
	}
	_next_id += 1
	return {"ok": true, "message": message}


static func _resolve_server_for_client(
	source: Device,
	host: String,
	protocol: String
) -> Dictionary:
	var host_text := host.strip_edges()
	if host_text.is_empty():
		return {"ok": false, "reason": "%s: не задан адрес сервера в профиле." % protocol}
	var address := host_text
	var simulator = _get_simulator()
	if not NetworkValidation.is_valid_ipv4(host_text):
		if simulator == null:
			return {"ok": false, "reason": "%s: симулятор недоступен." % protocol}
		var resolved: Dictionary = simulator.resolve_hostname(source, host_text)
		if not bool(resolved.get("ok", false)):
			return {
				"ok": false,
				"reason": "%s/DNS: %s" % [protocol, str(resolved.get("error", "имя не разрешено."))],
			}
		address = str(resolved.get("address", ""))
	var server := _find_server_by_address(address)
	if server == null:
		return {
			"ok": false,
			"reason": "%s: сервер %s не найден или выключен." % [protocol, host_text],
		}
	return {"ok": true, "server": server, "address": address, "reason": ""}


static func _find_server_by_address(address: String) -> Device:
	var simulator = _get_simulator()
	if simulator == null:
		return null
	for candidate in simulator.devices:
		if candidate == null or not is_instance_valid(candidate):
			continue
		if str(candidate.device_type) != "Server" or not candidate.is_operational():
			continue
		for interface_name in candidate.get_interface_names():
			var network_interface: DeviceInterface = candidate.get_interface(interface_name)
			if network_interface != null and network_interface.enabled \
					and network_interface.ipv4_address == address:
				return candidate
	return null


static func _service_route_error(source: Device, server: Device, address: String) -> String:
	if source == server:
		return ""
	var simulator = _get_simulator()
	if simulator == null:
		return "Симулятор сети недоступен."
	var route: Dictionary = simulator.calculate_ping_route(source, address)
	if bool(route.get("success", false)):
		return ""
	return str(route.get("error_msg", "нет маршрута до сервера."))


static func get_inbox_for_device(device: Device) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if device == null or not is_instance_valid(device):
		return result
	for message in device.email_local_messages:
		result.append((message as Dictionary).duplicate(true))
	result.reverse()
	return result


static func delete_local_message(device: Device, message_id: int) -> bool:
	if device == null or not is_instance_valid(device):
		return false
	for index in range(device.email_local_messages.size()):
		if int(device.email_local_messages[index].get("id", -1)) == message_id:
			device.email_local_messages.remove_at(index)
			return true
	return false


static func has_delivery(
	from_address: String,
	to_address: String,
	subject: String = "",
	body_contains: String = ""
) -> bool:
	var from_text := from_address.strip_edges().to_lower()
	var to_text := to_address.strip_edges().to_lower()
	var subject_text := subject.strip_edges()
	var body_text := body_contains.strip_edges().to_lower()
	for message in _archive:
		if str(message.get("from", "")).to_lower() != from_text:
			continue
		if str(message.get("to", "")).to_lower() != to_text:
			continue
		if not subject_text.is_empty() and str(message.get("subject", "")) != subject_text:
			continue
		if not body_text.is_empty() \
				and not str(message.get("body", "")).to_lower().contains(body_text):
			continue
		return true
	return false


static func has_received(
	device: Device,
	from_address: String,
	to_address: String = "",
	subject: String = ""
) -> bool:
	if device == null or not is_instance_valid(device):
		return false
	var from_text := from_address.strip_edges().to_lower()
	var to_text := to_address.strip_edges().to_lower()
	if to_text.is_empty():
		to_text = device.email_address.to_lower()
	var subject_text := subject.strip_edges()
	for message in device.email_local_messages:
		if str(message.get("from", "")).to_lower() != from_text:
			continue
		if str(message.get("to", "")).to_lower() != to_text:
			continue
		if not subject_text.is_empty() and str(message.get("subject", "")) != subject_text:
			continue
		return true
	return false


static func get_message_count() -> int:
	return _archive.size()


static func find_server_for_domain(domain: String) -> Device:
	var simulator = _get_simulator()
	if simulator == null:
		return null
	var target := domain.strip_edges().to_lower()
	for candidate in simulator.devices:
		if candidate == null or not is_instance_valid(candidate):
			continue
		if str(candidate.device_type) != "Server" or not candidate.is_operational():
			continue
		if candidate.email_domain.to_lower() == target:
			return candidate
	return null


static func _get_simulator():
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		return (loop as SceneTree).root.get_node_or_null("NetworkSimulator")
	return null


static func device_address(device: Device) -> String:
	if device == null or not is_instance_valid(device):
		return ""
	return device.email_address


static func is_valid_address(value: String) -> bool:
	var text := value.strip_edges()
	if text.is_empty() or text.contains(" ") or text.contains("\n") or text.contains("\t"):
		return false
	if text.count("@") != 1:
		return false
	var at := text.find("@")
	if at <= 0 or at >= text.length() - 1:
		return false
	var local := text.substr(0, at)
	var domain := text.substr(at + 1)
	if local.is_empty() or domain.is_empty():
		return false
	if local.begins_with(".") or local.ends_with("."):
		return false
	if domain.begins_with(".") or domain.ends_with("."):
		return false
	return true
