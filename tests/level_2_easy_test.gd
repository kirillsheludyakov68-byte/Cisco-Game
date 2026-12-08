extends Node

# Headless-проверка второго лёгкого уровня: четыре устройства, сеть /25,
# ошибка адреса PC2 и восстановление связи с PC1 и Printer0.
# Запуск:
#   godot --headless --path . res://tests/level_2_easy_test.tscn

const LEVEL_SCENE := "res://scenes/level_2_easy.tscn"
const OFFICE_MASK := "255.255.255.128"

var _failures: Array[String] = []


func _ready() -> void:
	await _test_level()
	_finish()


func _test_level() -> void:
	var packed := load(LEVEL_SCENE) as PackedScene
	_expect(packed != null, "Level 2 scene must load.")
	if packed == null:
		return

	var level = packed.instantiate()
	add_child(level)
	await get_tree().process_frame
	await get_tree().process_frame

	_expect(level.level_id == "4", "Level 2 must use progress id 4.")
	_expect(level.level_title == "В одной сети", "Level 2 must have the expected title.")
	_expect(level.devices_by_id.size() == 4, "Level 2 must contain four devices.")
	_expect(
		NetworkSimulator.connections.size() == 3,
		"Level 2 must start with three pre-wired cables."
	)
	_expect(level.hints_available == 3, "Level 2 must offer three hints.")

	for device_id in ["pc1", "pc2", "printer0", "sw1"]:
		var device = level.devices_by_id.get(device_id)
		_expect(device != null, "Missing level 2 device: " + device_id)
		if device == null:
			continue
		_expect(device.is_powered_on, device_id + " must start powered on.")
		_expect(not device.is_booting, device_id + " must start ready.")

	var pc1 = level.devices_by_id.get("pc1")
	var pc2 = level.devices_by_id.get("pc2")
	var printer0 = level.devices_by_id.get("printer0")
	var sw1 = level.devices_by_id.get("sw1")
	for device in [pc1, pc2, printer0, sw1]:
		if device == null:
			return

	_expect(
		pc1.get_primary_interface().ipv4_address == "192.168.10.10",
		"PC1 must have the correct office address."
	)
	_expect(
		pc1.get_primary_interface().subnet_mask == OFFICE_MASK,
		"PC1 must use the /25 mask."
	)
	_expect(
		pc2.get_primary_interface().ipv4_address == "192.168.10.150",
		"PC2 must start with the wrong address."
	)
	_expect(
		pc2.get_primary_interface().subnet_mask == OFFICE_MASK,
		"PC2 must start with the /25 mask."
	)
	_expect(
		printer0.get_primary_interface().ipv4_address == "192.168.10.30",
		"Printer0 must have the correct office address."
	)
	_expect(
		printer0.get_primary_interface().subnet_mask == OFFICE_MASK,
		"Printer0 must use the /25 mask."
	)
	_expect(
		pc2.installed_module == "PT-HOST-NM-1CE",
		"PC2 must start with its Ethernet module installed."
	)
	_expect(
		printer0.installed_module == "PT-HOST-NM-1CE",
		"Printer0 must start with its Ethernet module installed."
	)

	var objectives: Dictionary = {}
	for objective in level.objectives:
		if objective is Dictionary:
			objectives[str(objective.get("id", ""))] = objective
	_expect(objectives.size() == 3, "Level 2 must contain three objectives.")
	for objective_id in ["fix_pc2_ip", "ping_pc1", "ping_printer"]:
		_expect(objectives.has(objective_id), "Missing objective: " + objective_id)
	if objectives.size() != 3:
		return

	_expect(
		not level.evaluate_objective(objectives["fix_pc2_ip"]),
		"PC2 address objective must start incomplete."
	)
	var problem_text: String = level._static_ip_problem_text(
		objectives["fix_pc2_ip"],
		pc2,
		pc2.get_primary_interface()
	)
	_expect(
		problem_text.contains("255.255.255.128") and problem_text.contains("другая подсеть"),
		"PC2 hint must explain that the /25 mask puts the current address in another subnet."
	)
	var step_text: String = level.get_step_text(objectives["fix_pc2_ip"])
	_expect(
		step_text.contains("255.255.255.128") and step_text.contains("другая подсеть"),
		"PC2 step text must explain the /25 subnet mismatch."
	)
	var wrong_ping := NetworkSimulator.ping_host(pc2, "192.168.10.10")
	_expect(
		not bool(wrong_ping.get("ok", false)),
		"PC2 must not reach PC1 from the wrong /25 subnet."
	)

	pc2.set_interface_ipv4_config("Ethernet0", "192.168.10.20", OFFICE_MASK)
	_expect(
		level.evaluate_objective(objectives["fix_pc2_ip"]),
		"PC2 address objective must complete after fixing the address."
	)

	var ping_pc1 := NetworkSimulator.ping_host(pc2, "192.168.10.10")
	_expect(
		bool(ping_pc1.get("ok", false)),
		"PC2 must reach PC1 after moving into the same /25 subnet: "
			+ str(ping_pc1.get("error_msg", ""))
	)
	level._on_ping_checked(pc2, "192.168.10.10", true)
	_expect(
		level.evaluate_objective(objectives["ping_pc1"]),
		"PC1 ping objective must complete."
	)

	var ping_printer := NetworkSimulator.ping_host(pc2, "192.168.10.30")
	_expect(
		bool(ping_printer.get("ok", false)),
		"PC2 must reach Printer0 after repairing the address: "
			+ str(ping_printer.get("error_msg", ""))
	)
	level._on_ping_checked(pc2, "192.168.10.30", true)
	_expect(
		level.evaluate_objective(objectives["ping_printer"]),
		"Printer0 ping objective must complete."
	)

	level.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _finish() -> void:
	if _failures.is_empty():
		print("PASS: level 2 easy")
		get_tree().quit(0)
		return
	for failure in _failures:
		push_error("FAIL: " + failure)
	get_tree().quit(1)
