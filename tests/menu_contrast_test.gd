extends Node

# Headless-проверка контрастности общих кнопок меню и плиток уровней.
# Запуск:
#   godot --headless --path . res://tests/menu_contrast_test.tscn

const MIN_TEXT_CONTRAST := 4.5

var _failures: Array[String] = []


func _ready() -> void:
	_test_buttons()
	_test_level_tiles()
	_test_help_button()
	_finish()


func _test_buttons() -> void:
	for kind in ["primary", "secondary", "danger"]:
		var button := Button.new()
		MenuStyles.apply_button(button, kind, 18, 16, 10)
		_expect_state_contrast(button, "normal", kind)
		_expect_state_contrast(button, "hover", kind)
		_expect_state_contrast(button, "pressed", kind)

		var normal := button.get_theme_stylebox("normal") as StyleBoxFlat
		_expect(normal != null, "Button %s must have a normal style." % kind)
		if normal != null:
			_expect(
				normal.border_width_left >= 2,
				"Button %s must have a visible border." % kind
			)
			_expect(
				normal.shadow_size >= 2,
				"Button %s must have a shadow for separation from the background." % kind
			)
		button.free()

	# Вторичная кнопка должна использовать тёмный текст на светлом фоне,
	# а не белый текст на светло-сером.
	var secondary := Button.new()
	MenuStyles.apply_button(secondary, "secondary", 18, 16, 10)
	var secondary_text := secondary.get_theme_color("font_color")
	var secondary_bg := (secondary.get_theme_stylebox("normal") as StyleBoxFlat).bg_color
	_expect(
		_luminance(secondary_text) < 0.5,
		"Secondary buttons must use dark text."
	)
	_expect(
		_luminance(secondary_bg) > 0.5,
		"Secondary buttons must keep a light background."
	)
	_expect_state_contrast(secondary, "disabled", "secondary", 4.0)
	secondary.free()


func _test_level_tiles() -> void:
	for difficulty in ["easy", "medium", "hard"]:
		var button := Button.new()
		MenuStyles.apply_level_tile(button, true, difficulty)
		_expect_tile_state(button, "normal", "level " + difficulty)
		_expect_tile_state(button, "hover", "level " + difficulty)
		_expect_tile_state(button, "pressed", "level " + difficulty)
		for color_name in ["font_color", "font_hover_color", "font_pressed_color"]:
			_expect(
				_luminance(button.get_theme_color(color_name)) > 0.8,
				"Level tile %s must use white digits in every state." % difficulty
			)
		var normal := button.get_theme_stylebox("normal") as StyleBoxFlat
		_expect(normal != null, "Level tile %s must have a style." % difficulty)
		if normal != null:
			_expect(
				normal.border_width_left >= 3,
				"Level tile %s must have a strong border." % difficulty
			)
		button.free()

	var locked := Button.new()
	MenuStyles.apply_level_tile(locked, false, "easy")
	_expect_tile_state(locked, "disabled", "locked level")
	locked.free()


func _test_help_button() -> void:
	var button := Button.new()
	MenuStyles.apply_flat_help_button(button)
	_expect_state_contrast(button, "normal", "help")
	_expect_state_contrast(button, "hover", "help")
	_expect_state_contrast(button, "pressed", "help")
	var normal := button.get_theme_stylebox("normal") as StyleBoxFlat
	_expect(normal != null, "Help button must have a normal style.")
	if normal != null:
		_expect(normal.border_width_left >= 2, "Help button must have a visible border.")
		_expect(
			normal.shadow_size == 0 and normal.shadow_color.a == 0.0,
			"Help button must remain flat without a shadow."
		)
	button.free()


func _expect_state_contrast(
	button: Button,
	state: String,
	label: String,
	minimum: float = MIN_TEXT_CONTRAST
) -> void:
	var font_color_name := "font_color"
	if state == "hover":
		font_color_name = "font_hover_color"
	elif state == "pressed":
		font_color_name = "font_pressed_color"
	elif state == "disabled":
		font_color_name = "font_disabled_color"
	var style := button.get_theme_stylebox(state) as StyleBoxFlat
	_expect(style != null, "Missing %s style for %s." % [state, label])
	if style == null:
		return
	var font_color := button.get_theme_color(font_color_name)
	var ratio := _contrast_ratio(font_color, style.bg_color)
	_expect(
		ratio >= minimum,
		"%s %s contrast is %.2f; expected at least %.2f." % [
			label, state, ratio, minimum
		]
	)


func _expect_tile_state(button: Button, state: String, label: String) -> void:
	var font_color_name := "font_color"
	if state == "hover":
		font_color_name = "font_hover_color"
	elif state == "pressed":
		font_color_name = "font_pressed_color"
	elif state == "disabled":
		font_color_name = "font_disabled_color"
	var style := button.get_theme_stylebox(state) as StyleBoxFlat
	_expect(style != null, "Missing %s style for %s." % [state, label])
	if style == null:
		return
	var font_color := button.get_theme_color(font_color_name)
	var fill_ratio := _contrast_ratio(font_color, style.bg_color)
	var outline_color := button.get_theme_color("font_outline_color")
	var outline_size := button.get_theme_constant("outline_size")
	var outline_ratio := _contrast_ratio(outline_color, style.bg_color)
	var readable := (
		fill_ratio >= MIN_TEXT_CONTRAST
		or (outline_size >= 2 and outline_ratio >= MIN_TEXT_CONTRAST)
	)
	_expect(
		readable,
		"%s %s is unreadable: fill contrast %.2f, outline contrast %.2f." % [
			label, state, fill_ratio, outline_ratio
		]
	)


func _luminance(color: Color) -> float:
	var r := _linear_channel(color.r)
	var g := _linear_channel(color.g)
	var b := _linear_channel(color.b)
	return 0.2126 * r + 0.7152 * g + 0.0722 * b


func _linear_channel(value: float) -> float:
	if value <= 0.04045:
		return value / 12.92
	return pow((value + 0.055) / 1.055, 2.4)


func _contrast_ratio(first: Color, second: Color) -> float:
	var first_lum := _luminance(first)
	var second_lum := _luminance(second)
	var lighter := maxf(first_lum, second_lum)
	var darker := minf(first_lum, second_lum)
	return (lighter + 0.05) / (darker + 0.05)


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _finish() -> void:
	if _failures.is_empty():
		print("PASS: menu contrast")
		get_tree().quit(0)
		return
	for failure in _failures:
		push_error("FAIL: " + failure)
	get_tree().quit(1)
