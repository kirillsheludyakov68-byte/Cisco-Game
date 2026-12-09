extends Node

# Headless-проверка каталога уровней: сетка 5×3, сложность и
# соответствие номеров плиток сценам и сохранённому прогрессу.
# Запуск:
#   godot --headless --path . res://tests/level_catalog_test.tscn

var _failures: Array[String] = []


func _ready() -> void:
	_test_catalog_shape()
	_test_slot_mapping()
	_test_difficulty_rows()
	_test_tile_styles()
	await _test_level_select_grid()
	_finish()


func _test_catalog_shape() -> void:
	_expect(LevelCatalog.LEVEL_COUNT == 15, "Level catalog must contain 15 slots.")
	_expect(LevelCatalog.COLUMNS == 5, "Level grid must have 5 columns.")
	_expect(LevelCatalog.ROWS == 3, "Level grid must have 3 difficulty rows.")


func _test_slot_mapping() -> void:
	_expect(
		LevelCatalog.get_scene_path(1) == "res://scenes/level_1.tscn",
		"Slot 1 must open the first level."
	)
	_expect(
		LevelCatalog.get_scene_path(2) == "res://scenes/level_2_easy.tscn",
		"Slot 2 must open the second easy level."
	)
	_expect(
		LevelCatalog.get_scene_path(3) == "res://scenes/level_3_easy.tscn",
		"Slot 3 must open the third easy level."
	)
	_expect(
		LevelCatalog.get_scene_path(6) == "res://scenes/level_6.tscn",
		"Slot 6 must open the medium level."
	)
	_expect(
		LevelCatalog.get_scene_path(11) == "res://scenes/level_11.tscn",
		"Slot 11 must open the hard level."
	)
	for slot in [1, 2, 3, 6, 11]:
		_expect(LevelCatalog.has_level(slot), "Slot %d must be playable." % slot)
		_expect(
			ResourceLoader.exists(LevelCatalog.get_scene_path(slot)),
			"Slot %d scene must exist." % slot
		)
	for slot in [4, 5, 7, 8, 9, 10, 12, 13, 14, 15]:
		_expect(not LevelCatalog.has_level(slot), "Slot %d must stay locked." % slot)
	_expect(LevelCatalog.get_level_id(1) == "1", "Slot 1 must use progress id 1.")
	_expect(LevelCatalog.get_level_id(2) == "4", "Slot 2 must use progress id 4.")
	_expect(LevelCatalog.get_level_id(3) == "5", "Slot 3 must use progress id 5.")
	_expect(LevelCatalog.get_level_id(6) == "2", "Slot 6 must reuse progress id 2.")
	_expect(LevelCatalog.get_level_id(11) == "3", "Slot 11 must reuse progress id 3.")
	_expect(
		LevelCatalog.get_level_title(2).contains("сети"),
		"Slot 2 must describe the single-subnet scenario."
	)
	_expect(
		LevelCatalog.get_level_title(3).contains("компьютера"),
		"Slot 3 must describe the direct PC-to-PC scenario."
	)
	_expect(
		LevelCatalog.get_level_title(6).contains("Беспровод"),
		"Slot 6 must describe the wireless scenario."
	)
	_expect(
		LevelCatalog.get_level_title(11).contains("Сети"),
		"Slot 11 must describe the multi-network scenario."
	)


func _test_difficulty_rows() -> void:
	_expect(
		LevelCatalog.get_slots_for_difficulty(LevelCatalog.DIFFICULTY_EASY)
			== [1, 2, 3, 4, 5],
		"Easy difficulty must occupy the first row."
	)
	_expect(
		LevelCatalog.get_slots_for_difficulty(LevelCatalog.DIFFICULTY_MEDIUM)
			== [6, 7, 8, 9, 10],
		"Medium difficulty must occupy the second row."
	)
	_expect(
		LevelCatalog.get_slots_for_difficulty(LevelCatalog.DIFFICULTY_HARD)
			== [11, 12, 13, 14, 15],
		"Hard difficulty must occupy the third row."
	)
	_expect(
		LevelCatalog.get_first_slot_for_difficulty(LevelCatalog.DIFFICULTY_EASY) == 1,
		"Easy row must start at slot 1."
	)
	_expect(
		LevelCatalog.get_first_slot_for_difficulty(LevelCatalog.DIFFICULTY_MEDIUM) == 6,
		"Medium row must start at slot 6."
	)
	_expect(
		LevelCatalog.get_first_slot_for_difficulty(LevelCatalog.DIFFICULTY_HARD) == 11,
		"Hard row must start at slot 11."
	)
	for slot in range(1, 6):
		_expect(
			LevelCatalog.get_difficulty(slot) == LevelCatalog.DIFFICULTY_EASY,
			"Slot %d must be easy." % slot
		)
	for slot in range(6, 11):
		_expect(
			LevelCatalog.get_difficulty(slot) == LevelCatalog.DIFFICULTY_MEDIUM,
			"Slot %d must be medium." % slot
		)
	for slot in range(11, 16):
		_expect(
			LevelCatalog.get_difficulty(slot) == LevelCatalog.DIFFICULTY_HARD,
			"Slot %d must be hard." % slot
		)
	_expect(
		LevelCatalog.get_difficulty_title(6) == "Средний",
		"Medium difficulty must have a Russian title."
	)
	_expect(
		LevelCatalog.get_difficulty_title(11) == "Сложный",
		"Hard difficulty must have a Russian title."
	)


func _test_tile_styles() -> void:
	_expect_tile_color("easy", true, MenuStyles.BLUE)
	_expect_tile_color("medium", true, MenuStyles.YELLOW)
	_expect_tile_color("hard", true, MenuStyles.RED)
	_expect_tile_color("easy", false, MenuStyles.GRAY)
	_expect_tile_color("medium", false, MenuStyles.GRAY)
	_expect_tile_color("hard", false, MenuStyles.GRAY)


func _expect_tile_color(difficulty: String, unlocked: bool, color: Color) -> void:
	var button := Button.new()
	MenuStyles.apply_level_tile(button, unlocked, difficulty)
	var style := button.get_theme_stylebox("normal")
	_expect(
		style is StyleBoxFlat and (style as StyleBoxFlat).bg_color == color,
		"Level tile %s (unlocked=%s) must use color %s." % [
			difficulty,
			str(unlocked),
			color.to_html(),
		]
	)
	button.free()


func _test_level_select_grid() -> void:
	var profile_name := "lt%d" % Time.get_ticks_usec()
	var created := ProgressManager.create_profile(profile_name)
	_expect(bool(created.get("ok", false)), "Level select test needs a profile.")
	if not bool(created.get("ok", false)):
		return

	var profile_id := str(created.get("id", ""))
	var packed := load("res://scenes/LevelSelect.tscn") as PackedScene
	_expect(packed != null, "Level select scene must load.")
	if packed == null:
		ProgressManager.delete_profile(profile_id)
		return
	var scene: Control = packed.instantiate()
	add_child(scene)
	await get_tree().process_frame
	await get_tree().process_frame

	var grid := scene.find_child("LevelGrid", true, false) as GridContainer
	_expect(grid != null, "Level select must expose the level grid.")
	if grid != null:
		_expect(grid.columns == LevelCatalog.COLUMNS, "Level grid must use five columns.")
		_expect(grid.get_child_count() == 15, "Level grid must contain fifteen tiles.")
		var tile1 := grid.get_child(0) as Button
		var tile2 := grid.get_child(1) as Button
		var tile3 := grid.get_child(2) as Button
		var tile6 := grid.get_child(5) as Button
		var tile11 := grid.get_child(10) as Button
		_expect(tile1.text == "1", "First tile must be level 1.")
		_expect(tile2.text == "2", "Second tile must be level 2.")
		_expect(tile3.text == "3", "Third tile must be level 3.")
		_expect(tile6.text == "6", "Second row must start with level 6.")
		_expect(tile11.text == "11", "Third row must start with level 11.")
		_expect(str(tile2.get_meta("level_id")) == "4", "Slot 2 must use level 4 progress.")
		_expect(str(tile3.get_meta("level_id")) == "5", "Slot 3 must use level 5 progress.")
		_expect(str(tile6.get_meta("level_id")) == "2", "Slot 6 must keep level 2 progress.")
		_expect(str(tile11.get_meta("level_id")) == "3", "Slot 11 must keep level 3 progress.")
		_expect(not tile2.disabled, "Second easy slot must be playable.")
		_expect(not tile3.disabled, "Third easy slot must be playable.")
		_expect(
			(tile2.get_theme_stylebox("normal") as StyleBoxFlat).bg_color == MenuStyles.BLUE,
			"Slot 2 must be blue."
		)
		_expect(
			(tile3.get_theme_stylebox("normal") as StyleBoxFlat).bg_color == MenuStyles.BLUE,
			"Slot 3 must be blue."
		)
		_expect(
			(tile6.get_theme_stylebox("normal") as StyleBoxFlat).bg_color == MenuStyles.YELLOW,
			"Slot 6 must be yellow."
		)
		_expect(
			(tile11.get_theme_stylebox("normal") as StyleBoxFlat).bg_color == MenuStyles.RED,
			"Slot 11 must be red."
		)

	scene.queue_free()
	ProgressManager.delete_profile(profile_id)
	await get_tree().process_frame
	await get_tree().process_frame


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _finish() -> void:
	if _failures.is_empty():
		print("PASS: level catalog shape")
		get_tree().quit(0)
		return
	for failure in _failures:
		push_error("FAIL: " + failure)
	get_tree().quit(1)
