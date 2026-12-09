class_name LevelCatalog
extends RefCounted

# Уровни расположены тремя рядами по пять плиток.
# Ряд задаёт сложность: лёгкие, средние и сложные сценарии.
# Сейчас реализованы плитки 1, 2, 3, 6 и 11; остальные остаются
# заблокированными до появления контента.

const LEVEL_COUNT := 15
const COLUMNS := 5
const ROWS := 3

const DIFFICULTY_EASY := "easy"
const DIFFICULTY_MEDIUM := "medium"
const DIFFICULTY_HARD := "hard"

const DIFFICULTY_TITLES := {
	DIFFICULTY_EASY: "Лёгкий",
	DIFFICULTY_MEDIUM: "Средний",
	DIFFICULTY_HARD: "Сложный",
}

# Номер плитки -> сложность. Номера 1..15 идут слева направо,
# сверху вниз, поэтому каждый ряд — отдельная ступень сложности.
const SLOT_DIFFICULTIES := {
	1: DIFFICULTY_EASY,
	2: DIFFICULTY_EASY,
	3: DIFFICULTY_EASY,
	4: DIFFICULTY_EASY,
	5: DIFFICULTY_EASY,
	6: DIFFICULTY_MEDIUM,
	7: DIFFICULTY_MEDIUM,
	8: DIFFICULTY_MEDIUM,
	9: DIFFICULTY_MEDIUM,
	10: DIFFICULTY_MEDIUM,
	11: DIFFICULTY_HARD,
	12: DIFFICULTY_HARD,
	13: DIFFICULTY_HARD,
	14: DIFFICULTY_HARD,
	15: DIFFICULTY_HARD,
}

# Плитка 1 — первый уровень, плитки 2 и 3 — следующие лёгкие сценарии,
# плитка 6 — средний, плитка 11 — сложный. Файлы сцен и JSON
# сохраняют прежние имена, чтобы уже сохранённый прогресс не потерялся.
const LEVEL_SCENES := {
	1: "res://scenes/level_1.tscn",
	2: "res://scenes/level_2_easy.tscn",
	3: "res://scenes/level_3_easy.tscn",
	6: "res://scenes/level_6.tscn",
	11: "res://scenes/level_11.tscn",
}

# Ключ прогресса — id из JSON уровня, а не номер плитки.
# Для новых лёгких уровней используем свободные id 4 и 5.
const LEVEL_IDS := {
	1: "1",
	2: "4",
	3: "5",
	6: "2",
	11: "3",
}

const LEVEL_TITLES := {
	1: "Первое соединение",
	2: "В одной сети",
	3: "Два компьютера напрямую",
	6: "Беспроводная сеть и службы",
	11: "Сети A, B и C",
}


static func get_difficulty(slot: int) -> String:
	return str(SLOT_DIFFICULTIES.get(slot, DIFFICULTY_EASY))


static func get_difficulty_title(slot: int) -> String:
	return str(DIFFICULTY_TITLES.get(get_difficulty(slot), ""))


static func get_scene_path(slot: int) -> String:
	return str(LEVEL_SCENES.get(slot, ""))


static func has_level(slot: int) -> bool:
	return not get_scene_path(slot).is_empty()


static func get_level_id(slot: int) -> String:
	if LEVEL_IDS.has(slot):
		return str(LEVEL_IDS[slot])
	return str(slot)


static func get_level_title(slot: int) -> String:
	return str(LEVEL_TITLES.get(slot, "Уровень %d" % slot))


static func get_slots_for_difficulty(difficulty: String) -> Array[int]:
	var slots: Array[int] = []
	for slot in range(1, LEVEL_COUNT + 1):
		if get_difficulty(slot) == difficulty:
			slots.append(slot)
	return slots


static func get_first_slot_for_difficulty(difficulty: String) -> int:
	var slots := get_slots_for_difficulty(difficulty)
	return slots[0] if not slots.is_empty() else 1
