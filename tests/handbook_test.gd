extends Node

# Headless-проверка интерактивного пособия: каталог, контекстные ссылки,
# схемы интерфейса и переходы по маркерам.
# Запуск:
#   godot --headless --path . res://tests/handbook_test.tscn

var _failures: Array[String] = []


func _ready() -> void:
	await get_tree().process_frame
	_test_catalog()
	_test_context_targets()
	_test_visuals()
	_test_related_links()
	_test_context_help_buttons()
	await _test_open_context()
	_finish()


func _test_catalog() -> void:
	_expect(Handbook.get_article_count() >= 70, "Handbook must contain at least 70 articles.")
	_expect(Handbook.get_context_count() >= 180, "Handbook must contain at least 180 context entries.")
	_expect(Handbook.get_visual_count() >= 35, "Handbook must contain at least 35 interface visuals.")
	var ids := Handbook.get_article_ids()
	_expect(ids.has("start_here"), "Handbook must contain the start article.")
	_expect(ids.has("settings_pc"), "Handbook must contain PC settings.")
	_expect(ids.has("settings_router"), "Handbook must contain router settings.")
	_expect(ids.has("services_http"), "Handbook must contain HTTP service docs.")
	_expect(ids.has("level_3"), "Handbook must contain the Level 3 walkthrough.")
	_expect(ids.has("level_4"), "Handbook must contain the Level 2 easy walkthrough.")
	_expect(ids.has("level_5"), "Handbook must contain the Level 3 easy walkthrough.")
	_expect(ids.has("modules_catalog"), "Handbook must contain the module catalog.")


func _test_context_targets() -> void:
	_expect_target("config.interface", "PC", "settings_pc", "Config → FastEthernet0")
	_expect_target("config.interface", "Router", "settings_router", "Интерфейсы")
	_expect_target("config.wireless", "Laptop", "settings_laptop", "Config → Wireless0")
	_expect_target("config.router.rip", "Router", "settings_router", "RIP")
	_expect_target("device.services", "Server", "settings_server", "Services")
	_expect_target("server.services.http", "Server", "services_http", "")
	_expect_target("app.command_prompt", "PC", "app_command_prompt", "")
	_expect_target("level.3.addressing", "", "level_3", "Адресация сетей")
	_expect_target("level.4.addressing", "", "level_4", "Адресация /25")
	_expect_target("level.5.crossover", "", "level_5", "Почему кроссовер")
	_expect_target("level.5.automdix", "", "level_5", "Auto-MDIX")
	_expect_target("level.task_panel", "", "task_panel", "")
	_expect_target("modules.catalog", "", "modules_catalog", "")
	_expect_target("level_select.difficulty", "", "level_select", "Три ряда сложности")

	for context_id in Handbook.get_context_ids():
		var target := Handbook.get_context_target(context_id)
		if target.is_empty():
			_failures.append("Context must resolve: " + context_id)
			continue
		var article_id := str(target.get("article", ""))
		_expect(not article_id.is_empty(), "Context must point to an article: " + context_id)
		var section := str(target.get("section", ""))
		if not section.is_empty():
			var headings := Handbook.get_section_headings(article_id)
			_expect(
				headings.has(section),
				"Context %s points to missing section '%s' in %s." % [context_id, section, article_id]
			)


func _test_visuals() -> void:
	for article_id in Handbook.get_article_ids():
		if not Handbook.has_visual(article_id):
			continue
		var visual := Handbook.get_visual_data(article_id)
		var hotspots: Array = visual.get("hotspots", [])
		_expect(not hotspots.is_empty(), "Visual must contain markers: " + article_id)
		var headings := Handbook.get_section_headings(article_id)
		for hotspot in hotspots:
			var section := str(hotspot.get("section", ""))
			_expect(
				headings.has(section),
				"Visual %s marker %s points to missing section '%s'." % [
					article_id,
					str(hotspot.get("number", "?")),
					section,
				]
			)
	_expect(Handbook.has_visual("settings_pc"), "PC settings must have a visual.")
	_expect(Handbook.has_visual("services_dhcp"), "DHCP service must have a visual.")
	_expect(Handbook.has_visual("level_3"), "Level 3 must have a topology visual.")
	_expect(Handbook.has_visual("app_command_prompt"), "Command Prompt must have a visual.")
	_expect(Handbook.has_visual("level_select"), "Level select must have a grid visual.")
	var level_select_visual := Handbook.get_visual_data("level_select")
	_expect(
		(level_select_visual.get("hotspots", []) as Array).size() == 5,
		"Level select visual must mark all three difficulty rows, profile and a locked tile."
	)


func _test_related_links() -> void:
	for article_id in Handbook.get_article_ids():
		var article := Handbook.get_article_data(article_id)
		for related in article.get("related", []):
			_expect(
				Handbook.get_article_data(str(related)).size() > 0,
				"Article %s references missing related article %s." % [article_id, str(related)]
			)


func _test_context_help_buttons() -> void:
	var header := PanelContainer.new()
	var label := Label.new()
	label.text = "Settings"
	header.add_child(label)
	add_child(header)

	var button := ContextHelp.attach_to_header(
		header,
		"config.settings",
		"PC",
		"Проверка справки"
	)
	_expect(button != null, "Context help must create a button for a page header.")
	if button != null:
		_expect(
			str(button.get_meta("help_context")) == "config.settings",
			"Context help button must keep the requested context."
		)
		_expect(
			str(button.get_meta("help_device_type")) == "PC",
			"Context help button must keep the device type."
		)
		ContextHelp.update_header(header, "config.interface", "Router")
		_expect(
			str(button.get_meta("help_context")) == "config.interface",
			"Updating a header must change the help context."
		)
		_expect(
			str(button.get_meta("help_device_type")) == "Router",
			"Updating a header must change the help device type."
		)
		ContextHelp.update_button(button, "", "")
		_expect(not button.visible, "A help button without a context must be hidden.")

	header.queue_free()


func _test_open_context() -> void:
	Handbook.open_context("config.interface", "PC")
	await _wait_frames(2)
	_expect(Handbook.get_current_article_id() == "settings_pc", "Opening PC interface context must show settings_pc.")
	_expect(
		Handbook.get_current_section() == "Config → FastEthernet0",
		"PC interface context must scroll to the FastEthernet0 section."
	)

	Handbook.open_context("server.services.dhcp", "Server")
	await _wait_frames(2)
	_expect(Handbook.get_current_article_id() == "services_dhcp", "DHCP context must show services_dhcp.")

	Handbook.open_context("level.3.routing")
	await _wait_frames(2)
	_expect(Handbook.get_current_article_id() == "level_3", "Level 3 context must show level_3.")
	_expect(Handbook.get_current_section() == "Маршрутизация RIP", "Level 3 context must scroll to RIP section.")

	Handbook.open_context("level.4.addressing")
	await _wait_frames(2)
	_expect(
		Handbook.get_current_article_id() == "level_4",
		"Level 2 easy context must show level_4."
	)
	_expect(
		Handbook.get_current_section() == "Адресация /25",
		"Level 2 easy context must scroll to the /25 section."
	)

	Handbook.open_context("level.5.automdix")
	await _wait_frames(2)
	_expect(
		Handbook.get_current_article_id() == "level_5",
		"Level 3 easy context must show level_5."
	)
	_expect(
		Handbook.get_current_section() == "Auto-MDIX",
		"Level 3 easy context must scroll to the Auto-MDIX section."
	)

	Handbook.open_context("level_select.difficulty")
	await _wait_frames(2)
	_expect(
		Handbook.get_current_article_id() == "level_select",
		"Difficulty context must show level_select."
	)
	_expect(
		Handbook.get_current_section() == "Три ряда сложности",
		"Difficulty context must scroll to the difficulty section."
	)
	Handbook.close()


func _expect_target(context_id: String, device_type: String, article_id: String, section: String) -> void:
	var target := Handbook.get_context_target(context_id, device_type)
	_expect(not target.is_empty(), "Context must resolve: %s (%s)." % [context_id, device_type])
	if target.is_empty():
		return
	_expect(
		str(target.get("article", "")) == article_id,
		"Context %s (%s) must open %s, got %s." % [
			context_id,
			device_type,
			article_id,
			str(target.get("article", "")),
		]
	)
	_expect(
		str(target.get("section", "")) == section,
		"Context %s (%s) must target section '%s', got '%s'." % [
			context_id,
			device_type,
			section,
			str(target.get("section", "")),
		]
	)


func _wait_frames(count: int) -> void:
	for _i in range(count):
		await get_tree().process_frame


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _finish() -> void:
	if _failures.is_empty():
		print("PASS: handbook catalog, contexts and visuals")
		get_tree().quit(0)
		return
	for failure in _failures:
		push_error("FAIL: " + failure)
	get_tree().quit(1)
