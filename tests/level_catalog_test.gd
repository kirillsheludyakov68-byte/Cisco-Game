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
		LevelCatalog.get_scene_path(6) == "res://scenes/level_6.tscn",
		"Slot 6 must open the medium level."
	)
	_expect(
		LevelCatalog.get_scene_path(11) == "res://scenes/level_11.tscn",
		"Slot 11 must open the hard level."
	)
	for slot in [1, 6, 11]:
		_expect(LevelCatalog.has_level(slot), "Slot %d must be playable." % slot)
		_expect(
			ResourceLoader.exists(LevelCatalog.get_scene_path(slot)),
			"Slot %d scene must exist." % slot
		)
	for slot in [2, 3, 4, 5, 7, 8, 9, 10, 12, 13, 14, 15]:
		_expect(not LevelCatalog.has_level(slot), "Slot %d must stay locked." % slot)
	_expect(LevelCatalog.get_level_id(1) == "1", "Slot 1 must use progress id 1.")
	_expect(LevelCatalog.get_level_id(6) == "2", "Slot 6 must reuse progress id 2.")
	_expect(LevelCatalog.get_level_id(11) == "3", "Slot 11 must reuse progress id 3.")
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
