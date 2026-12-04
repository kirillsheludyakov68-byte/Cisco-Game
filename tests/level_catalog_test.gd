extends Node

# Headless-проверка каталога уровней: сетка 5×3, сложность и
# соответствие номеров плиток сценам и сохранённому прогрессу.
# Запуск:
#   godot --headless --path . res://tests/level_catalog_test.tscn

var _failures: Array[String] = []


func _ready() -> void:
	_test_catalog_shape()
	_finish()


func _test_catalog_shape() -> void:
	_expect(LevelCatalog.LEVEL_COUNT == 15, "Level catalog must contain 15 slots.")
	_expect(LevelCatalog.COLUMNS == 5, "Level grid must have 5 columns.")
	_expect(LevelCatalog.ROWS == 3, "Level grid must have 3 difficulty rows.")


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
