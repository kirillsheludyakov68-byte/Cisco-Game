class_name MenuStyles
extends RefCounted

const BG := Color("#f7fbff")
const BLUE := Color("#1565c0")
const BLUE_HOVER := Color("#1a73c9")
const BLUE_PRESSED := Color("#0d4f9c")
const BLUE_DARK := Color("#0a3b73")
const YELLOW := Color("#f5c518")
const YELLOW_HOVER := Color("#ffd84a")
const YELLOW_PRESSED := Color("#d9a900")
const YELLOW_DARK := Color("#6b5200")
const RED := Color("#c62828")
const RED_HOVER := Color("#d63a38")
const RED_PRESSED := Color("#a91f1f")
const RED_DARK := Color("#6d1717")
const GRAY := Color("#c9d6e5")
const GRAY_HOVER := Color("#dce6f2")
const GRAY_PRESSED := Color("#b0c2d6")
const GRAY_DARK := Color("#5b7088")
const DANGER := Color("#b3261e")
const DANGER_HOVER := Color("#c7382f")
const DANGER_PRESSED := Color("#8f1d18")
const DANGER_DARK := Color("#6e130f")
const SECONDARY_BG := Color("#e8eef6")
const SECONDARY_HOVER := Color("#d8e6f4")
const SECONDARY_PRESSED := Color("#c4d8ea")
const SECONDARY_BORDER := Color("#4e6a85")
const SECONDARY_TEXT := Color("#142b42")
const DISABLED_BG := Color("#e6ebf0")
const DISABLED_BORDER := Color("#9aa8b7")
const DISABLED_TEXT := Color("#566577")
const TEXT_DARK := Color("#123a63")
const TEXT_MUTED := Color("#455a70")


static func panel_style(
	bg: Color,
	border: Color,
	radius: int = 18,
	border_width: int = 3
) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(border_width)
	style.set_corner_radius_all(radius)
	style.shadow_color = Color(0.0, 0.0, 0.0, 0.16)
	style.shadow_size = 6
	style.shadow_offset = Vector2(0.0, 3.0)
	return style


static func button_style(
	bg: Color,
	border: Color,
	radius: int = 16,
	padding: int = 24
) -> StyleBoxFlat:
	var style := panel_style(bg, border, radius)
	style.content_margin_left = padding
	style.content_margin_right = padding
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	return style


static func apply_panel(
	panel: PanelContainer,
	bg: Color,
	border: Color,
	radius: int = 18
) -> void:
	panel.add_theme_stylebox_override("panel", panel_style(bg, border, radius))


static func apply_button(
	button: Button,
	kind: String = "primary",
	font_size: int = 28,
	padding: int = 24,
	radius: int = 16
) -> void:
	var normal_bg := BLUE
	var hover_bg := BLUE_HOVER
	var pressed_bg := BLUE_PRESSED
	var border := BLUE_DARK
	var outline := Color("#06284d")
	var font_color := Color.WHITE
	var outline_size := maxi(2, int(font_size / 7.0))

	if kind == "secondary":
		normal_bg = SECONDARY_BG
		hover_bg = SECONDARY_HOVER
		pressed_bg = SECONDARY_PRESSED
		border = SECONDARY_BORDER
		font_color = SECONDARY_TEXT
		outline = Color.TRANSPARENT
		outline_size = 0
	elif kind == "danger":
		normal_bg = DANGER
		hover_bg = DANGER_HOVER
		pressed_bg = DANGER_PRESSED
		border = DANGER_DARK
		outline = Color("#4a0b08")

	button.add_theme_stylebox_override("normal", button_style(normal_bg, border, radius, padding))
	button.add_theme_stylebox_override("hover", button_style(hover_bg, border, radius, padding))
	button.add_theme_stylebox_override("pressed", button_style(pressed_bg, border, radius, padding))
	button.add_theme_stylebox_override(
		"disabled",
		button_style(DISABLED_BG, DISABLED_BORDER, radius, padding)
	)
	button.add_theme_color_override("font_color", font_color)
	button.add_theme_color_override("font_hover_color", font_color)
	button.add_theme_color_override("font_pressed_color", font_color)
	button.add_theme_color_override("font_focus_color", font_color)
	button.add_theme_color_override("font_disabled_color", DISABLED_TEXT)
	button.add_theme_color_override("font_outline_color", outline)
	button.add_theme_constant_override("outline_size", outline_size)
	button.add_theme_font_size_override("font_size", font_size)
	button.add_theme_constant_override("h_separation", 12)
	button.add_theme_constant_override("icon_max_width", maxi(20, font_size + 18))
	button.focus_mode = Control.FOCUS_NONE


static func apply_flat_help_button(button: Button) -> void:
	button.add_theme_stylebox_override(
		"normal",
		_flat_help_style(Color("#f8fbfe"), Color("#5b7088"))
	)
	button.add_theme_stylebox_override(
		"hover",
		_flat_help_style(Color("#e8f3ff"), Color("#1565c0"))
	)
	button.add_theme_stylebox_override(
		"pressed",
		_flat_help_style(Color("#d4e7fa"), Color("#0d4f9c"))
	)
	button.add_theme_stylebox_override(
		"focus",
		_flat_help_style(Color("#f8fbfe"), Color("#5b7088"))
	)
	button.add_theme_color_override("font_color", SECONDARY_TEXT)
	button.add_theme_color_override("font_hover_color", SECONDARY_TEXT)
	button.add_theme_color_override("font_pressed_color", SECONDARY_TEXT)
	button.add_theme_color_override("font_focus_color", SECONDARY_TEXT)
	button.add_theme_color_override("font_outline_color", Color.TRANSPARENT)
	button.add_theme_constant_override("outline_size", 0)
	button.add_theme_font_size_override("font_size", 17)
	button.focus_mode = Control.FOCUS_NONE


static func _flat_help_style(bg: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(2)
	style.set_corner_radius_all(5)
	style.content_margin_left = 5
	style.content_margin_right = 5
	style.content_margin_top = 2
	style.content_margin_bottom = 2
	style.shadow_color = Color.TRANSPARENT
	style.shadow_size = 0
	return style


static func apply_level_tile(
	button: Button,
	unlocked: bool,
	difficulty: String = "easy"
) -> void:
	var bg := BLUE
	var hover_bg := BLUE_HOVER
	var pressed_bg := BLUE_PRESSED
	var border := BLUE_DARK
	var font_color := Color.WHITE
	var outline := Color("#06284d")
	var outline_size := 6

	if not unlocked:
		bg = GRAY
		hover_bg = GRAY
		pressed_bg = GRAY_PRESSED
		border = GRAY_DARK
		font_color = Color("#1c2b3a")
		outline = Color.TRANSPARENT
		outline_size = 0
	elif difficulty == "medium":
		bg = YELLOW
		hover_bg = YELLOW_HOVER
		pressed_bg = YELLOW_PRESSED
		border = YELLOW_DARK
		font_color = Color("#3a2c00")
		outline = Color.TRANSPARENT
		outline_size = 0
	elif difficulty == "hard":
		bg = RED
		hover_bg = RED_HOVER
		pressed_bg = RED_PRESSED
		border = RED_DARK
		outline = Color("#4a0b08")

	var normal := panel_style(bg, border, 18, 4)
	normal.content_margin_left = 0
	normal.content_margin_right = 0
	normal.content_margin_top = 0
	normal.content_margin_bottom = 0
	var hover := panel_style(hover_bg, border, 18, 4)
	hover.content_margin_left = 0
	hover.content_margin_right = 0
	hover.content_margin_top = 0
	hover.content_margin_bottom = 0
	var pressed := panel_style(pressed_bg, border, 18, 4)
	pressed.content_margin_left = 0
	pressed.content_margin_right = 0
	pressed.content_margin_top = 0
	pressed.content_margin_bottom = 0
	var disabled := panel_style(GRAY, GRAY_DARK, 18, 4)
	disabled.content_margin_left = 0
	disabled.content_margin_right = 0
	disabled.content_margin_top = 0
	disabled.content_margin_bottom = 0
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", pressed)
	button.add_theme_stylebox_override("disabled", disabled)
	button.add_theme_color_override("font_color", font_color)
	button.add_theme_color_override("font_hover_color", font_color)
	button.add_theme_color_override("font_pressed_color", font_color)
	button.add_theme_color_override("font_disabled_color", font_color)
	button.add_theme_color_override("font_outline_color", outline)
	button.add_theme_constant_override("outline_size", outline_size)
	button.add_theme_font_size_override("font_size", 56)
	button.focus_mode = Control.FOCUS_NONE


static func apply_line_edit(line_edit: LineEdit) -> void:
	var normal := panel_style(Color.WHITE, Color("#7fb8e8"), 12, 2)
	normal.content_margin_left = 14
	normal.content_margin_right = 14
	normal.content_margin_top = 8
	normal.content_margin_bottom = 8

	var focus := panel_style(Color.WHITE, BLUE_DARK, 12, 3)
	focus.content_margin_left = 14
	focus.content_margin_right = 14
	focus.content_margin_top = 8
	focus.content_margin_bottom = 8

	line_edit.add_theme_stylebox_override("normal", normal)
	line_edit.add_theme_stylebox_override("focus", focus)
	line_edit.add_theme_font_size_override("font_size", 22)
	line_edit.add_theme_color_override("font_color", TEXT_DARK)
	line_edit.add_theme_color_override("font_placeholder_color", Color("#64748b"))
	line_edit.add_theme_color_override("caret_color", BLUE_DARK)


static func apply_title(
	label: Label,
	font_size: int,
	font_color: Color = BLUE_DARK,
	outline_size: int = 10,
	outline_color: Color = Color.WHITE
) -> void:
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", font_color)
	label.add_theme_color_override("font_outline_color", outline_color)
	label.add_theme_constant_override("outline_size", outline_size)


static func apply_text(label: Label, font_size: int, color: Color = TEXT_DARK) -> void:
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
