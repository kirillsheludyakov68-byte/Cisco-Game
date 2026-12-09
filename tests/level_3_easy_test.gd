extends Node

# Headless-проверка третьего лёгкого уровня: два старых компьютера,
# прямое соединение кроссоверным кабелем, Auto-MDIX отключён.
# Запуск:
#   godot --headless --path . res://tests/level_3_easy_test.tscn

const LEVEL_SCENE := "res://scenes/level_3_easy.tscn"

var _failures: Array[String] = []


func _ready() -> void:
	await _test_level()
	_finish()


func _test_level() -> void:
	var packed := load(LEVEL_SCENE) as PackedScene
	_expect(packed != null, "Level 3 scene must load.")
	if packed == null:
		return

	var level = packed.instantiate()
	add_child(level)
	await get_tree().process_frame
	await get_tree().process_frame

	_expect(level.level_id == "5", "Level 3 must use progress id 5.")
	_expect(level.level_title == "Два ПК напрямую", "Level 3 must have the expected short title.")
	_expect(level.devices_by_id.size() == 2, "Level 3 must contain two devices.")
	_expect(
		NetworkSimulator.connections.size() == 0,
		"Level 3 must start without any cable between the PCs."
	)
	_expect(level.hints_available == 3, "Level 3 must offer three hints.")

	var pc1 = level.devices_by_id.get("pc1")
	var pc2 = level.devices_by_id.get("pc2")
	_expect(pc1 != null, "Level 3 must contain pc1.")
	_expect(pc2 != null, "Level 3 must contain pc2.")
	if pc1 == null or pc2 == null:
		return

	_expect(
		pc1.device_name.contains("Старый") and pc2.device_name.contains("Старый"),
		"Level 3 device names must mark both computers as old."
	)
	for device in [pc1, pc2]:
		_expect(device.is_powered_on, device.device_name + " must start powered on.")
		_expect(not device.is_booting, device.device_name + " must start ready.")
		_expect(
			device.installed_module == "PT-HOST-NM-1CE",
			device.device_name + " must start with an Ethernet module."
		)
		_expect(
			device.get_primary_interface().subnet_mask == "255.255.255.0",
			device.device_name + " must use the /24 mask."
		)

	_expect(
		pc1.get_primary_interface().ipv4_address == "192.168.40.10",
		"Old PC1 must have the expected address."
	)
	_expect(
		pc2.get_primary_interface().ipv4_address == "192.168.40.20",
		"Old PC2 must have the expected address."
	)

	var guide: Dictionary = level.level_guide
	_expect(not guide.is_empty(), "Level 3 must expose an optional guide.")
	_expect(
		str(guide.get("intro", "")).contains("Auto-MDIX"),
		"The guide must explain the disabled Auto-MDIX."
	)
	_expect(
		not bool(guide.get("auto_open", true)),
		"The guide must not open automatically."
	)
	var task_panel = level.get_node_or_null("TaskPanel")
	_expect(task_panel != null, "Level 3 must expose the task panel.")
	if task_panel != null:
		_expect(task_panel.guide_button.visible, "Level 3 must show the guide button.")
		_expect(not task_panel.guide_overlay.visible, "The guide must start closed.")

	var auto_mdix_label := level.get_node_or_null("AutoMdixLabel") as Label
	_expect(auto_mdix_label != null, "Level 3 must show the Auto-MDIX status label.")
	if auto_mdix_label != null:
		_expect(
			auto_mdix_label.offset_left >= 600.0 and auto_mdix_label.offset_right <= 900.0,
			"The Auto-MDIX label must stay left of the hint widget."
		)

	var objectives: Dictionary = {}
	for objective in level.objectives:
		if objective is Dictionary:
			objectives[str(objective.get("id", ""))] = objective
	_expect(objectives.size() == 2, "Level 3 must contain two objectives.")
	for objective_id in ["cable_crossover", "ping_pc2"]:
		_expect(objectives.has(objective_id), "Missing objective: " + objective_id)
	if objectives.size() != 2:
		return

	_expect(
		not level.evaluate_objective(objectives["cable_crossover"]),
		"Cable objective must start incomplete."
	)
	var straight_check: Dictionary = NetworkSimulator.can_connect(
		pc1, pc2, NetworkSimulator.CableType.STRAIGHT
	)
	_expect(
		not bool(straight_check.get("ok", false)),
		"A straight cable must be rejected for PC-to-PC connection."
	)
	_expect(
		str(straight_check.get("reason", "")).contains("Неверный кабель"),
		"Straight cable rejection must explain the wrong cable type."
	)
	var crossover_check: Dictionary = NetworkSimulator.can_connect(
		pc1, pc2, NetworkSimulator.CableType.CROSSOVER
	)
	_expect(
		bool(crossover_check.get("ok", false)),
		"A crossover cable must be allowed for PC-to-PC connection."
	)

	var hint: Dictionary = level.request_hint()
	_expect(
		str(hint.get("text", "")).contains("кроссоверный"),
		"The first hint must ask for the crossover cable."
	)

	var ping_before := NetworkSimulator.ping_host(pc1, "192.168.40.20")
	_expect(
		not bool(ping_before.get("ok", false)),
		"PC1 must not reach PC2 before the cable is connected."
	)

	var connection_scene := load("res://scenes/Connection.tscn") as PackedScene
	_expect(connection_scene != null, "Connection scene must load.")
	if connection_scene == null:
		return
	var connection := connection_scene.instantiate() as Connection
	level.add_child(connection)
	connection.setup(pc1, pc2, NetworkSimulator.CableType.CROSSOVER)
	NetworkSimulator.add_connection(connection)
	await get_tree().process_frame

	_expect(
		NetworkSimulator.find_connection(pc1, pc2) == connection,
		"The crossover cable must connect both old PCs."
	)
	_expect(
		connection.cable_type == NetworkSimulator.CableType.CROSSOVER,
		"The link must use a crossover cable."
	)
	_expect(
		level.evaluate_objective(objectives["cable_crossover"]),
		"Cable objective must complete after the crossover link."
	)

	var ping_after := NetworkSimulator.ping_host(pc1, "192.168.40.20")
	_expect(
		bool(ping_after.get("ok", false)),
		"Old PC1 must reach Old PC2 through the crossover cable: "
			+ str(ping_after.get("error_msg", ""))
	)
	level._on_ping_checked(pc1, "192.168.40.20", true)
	_expect(
		level.evaluate_objective(objectives["ping_pc2"]),
		"Ping objective must complete after a successful reply."
	)

	level.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _finish() -> void:
	if _failures.is_empty():
		print("PASS: level 3 easy")
		get_tree().quit(0)
		return
	for failure in _failures:
		push_error("FAIL: " + failure)
	get_tree().quit(1)
