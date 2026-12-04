extends Control
class_name HandbookVisual

# Схематичное представление интерфейса для пособия.
# Данные приходят из data/help/visuals.json: блоки рисуют макет окна,
# а маркеры-кружки ведут к соответствующим разделам статьи.

signal marker_pressed(section: String, number: int)

const DEFAULT_WIDTH := 720.0
const DEFAULT_HEIGHT := 360.0
const MARKER_RADIUS := 11.0

var _data: Dictionary = {}
var _markers: Array[Dictionary] = []
var _design_size := Vector2(DEFAULT_WIDTH, DEFAULT_HEIGHT)
var _draw_scale := 1.0
var _draw_offset := Vector2.ZERO


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	resized.connect(queue_redraw)


func setup(visual_data: Dictionary) -> void:
	_data = visual_data.duplicate(true)
	_markers.clear()
	for marker_data in _data.get("hotspots", []):
		if marker_data is Dictionary:
			_markers.append(marker_data)
	_design_size = Vector2(
		maxf(240.0, float(_data.get("width", DEFAULT_WIDTH))),
		maxf(140.0, float(_data.get("height", DEFAULT_HEIGHT)))
	)
	custom_minimum_size = Vector2(0.0, _design_size.y)
	queue_redraw()


func get_marker_count() -> int:
	return _markers.size()


func get_marker_section(number: int) -> String:
	for marker in _markers:
		if int(marker.get("number", 0)) == number:
			return str(marker.get("section", ""))
	return ""


func _draw() -> void:
	if _data.is_empty():
		return

	var available := size
	if available.x <= 1.0 or available.y <= 1.0:
		return

	_draw_scale = minf(available.x / _design_size.x, available.y / _design_size.y)
	_draw_offset = (available - _design_size * _draw_scale) * 0.5

	draw_rect(Rect2(_draw_offset, _design_size * _draw_scale), Color("#f7fbff"))

	for block in _data.get("blocks", []):
		if block is Dictionary:
			_draw_block(block)

	for marker in _markers:
		_draw_marker(marker)


func _draw_block(block: Dictionary) -> void:
	var kind := str(block.get("kind", "panel"))
	var rect := _scaled_rect(block.get("rect", [0, 0, 10, 10]))
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return

	var fill := _color(block.get("fill", ""), Color.TRANSPARENT)
	var border := _color(block.get("border", ""), Color.TRANSPARENT)
	var text := str(block.get("text", ""))
	var text_color := _color(block.get("text_color", ""), Color("#123a63"))
	var font_size := maxi(7, int(round(float(block.get("font_size", 12)) * _draw_scale)))

	match kind:
		"window":
			_draw_box(rect, fill if fill.a > 0.0 else Color.WHITE, border if border.a > 0.0 else Color("#9fc3e3"), 1.0)
		"titlebar":
			_draw_box(rect, fill if fill.a > 0.0 else Color("#1565c0"), border, 1.0)
			_draw_text_centered(text, rect, font_size, Color.WHITE)
		"tabbar":
			_draw_box(rect, fill if fill.a > 0.0 else Color("#eef4fa"), border if border.a > 0.0 else Color("#b9d5ee"), 1.0)
			_draw_tabs(block, rect, font_size)
		"sidebar":
			_draw_box(rect, fill if fill.a > 0.0 else Color("#eef6fd"), border if border.a > 0.0 else Color("#b9d5ee"), 1.0)
			if not text.is_empty():
				_draw_text_centered(text, rect, font_size, text_color)
		"panel", "section":
			_draw_box(rect, fill if fill.a > 0.0 else Color.WHITE, border if border.a > 0.0 else Color("#b9d5ee"), 1.0)
			if not text.is_empty():
				_draw_text_centered(text, rect, font_size, text_color)
		"header":
			_draw_box(rect, fill if fill.a > 0.0 else Color("#dceeff"), border if border.a > 0.0 else Color("#8fb9dd"), 1.0)
			_draw_text_centered(text, rect, font_size, text_color)
		"navitem":
			var active := bool(block.get("active", false))
			_draw_box(
				rect,
				fill if fill.a > 0.0 else (Color("#dceeff") if active else Color("#f7fbff")),
				border if border.a > 0.0 else Color("#b9d5ee"),
				1.0
			)
			_draw_text_left(text, rect, font_size, text_color)
		"label":
			_draw_text_left(text, rect, font_size, text_color)
		"note":
			_draw_text_left(text, rect, font_size, text_color if text_color.a > 0.0 else Color("#5b7088"))
		"status":
			_draw_text_left(text, rect, font_size, text_color if text_color.a > 0.0 else Color("#2e7d32"))
		"field":
			_draw_field(block, rect, font_size, text_color)
		"input":
			_draw_box(rect, fill if fill.a > 0.0 else Color.WHITE, border if border.a > 0.0 else Color("#7fb8e8"), 1.0)
			_draw_text_left(text, rect, font_size, text_color)
		"button":
			_draw_box(rect, fill if fill.a > 0.0 else Color("#3fa9f5"), border if border.a > 0.0 else Color("#1565c0"), 1.0)
			_draw_text_centered(text, rect, font_size, Color.WHITE)
		"check":
			_draw_check(block, rect, font_size, text_color)
		"line":
			draw_line(rect.position, rect.end, border if border.a > 0.0 else Color("#b9d5ee"), maxf(1.0, 1.0 * _draw_scale))
		"device":
			_draw_device(rect, block)
		"badge":
			_draw_box(rect, fill if fill.a > 0.0 else Color("#e85d5d"), border if border.a > 0.0 else Color("#a83232"), 1.0)
			_draw_text_centered(text, rect, font_size, Color.WHITE)
		_:
			_draw_box(rect, fill if fill.a > 0.0 else Color.WHITE, border if border.a > 0.0 else Color("#b9d5ee"), 1.0)
			if not text.is_empty():
				_draw_text_centered(text, rect, font_size, text_color)


func _draw_tabs(block: Dictionary, rect: Rect2, font_size: int) -> void:
	var tabs: Array = block.get("tabs", [])
	if tabs.is_empty():
		return
	var active := int(block.get("active", 0))
	var tab_width := rect.size.x / float(tabs.size())
	for index in range(tabs.size()):
		var tab_rect := Rect2(
			rect.position + Vector2(tab_width * index, 0.0),
			Vector2(tab_width, rect.size.y)
		)
		if index == active:
			_draw_box(tab_rect, Color.WHITE, Color("#8fb9dd"), 1.0)
		_draw_text_centered(str(tabs[index]), tab_rect, font_size, Color("#123a63"))


func _draw_field(block: Dictionary, rect: Rect2, font_size: int, text_color: Color) -> void:
	var label := str(block.get("label", block.get("text", "")))
	var value := str(block.get("value", ""))
	var label_width := rect.size.x * 0.42
	var label_rect := Rect2(rect.position, Vector2(label_width, rect.size.y))
	var input_rect := Rect2(
		rect.position + Vector2(label_width + 6.0 * _draw_scale, 0.0),
		Vector2(maxf(20.0, rect.size.x - label_width - 6.0 * _draw_scale), rect.size.y)
	)
	_draw_text_left(label, label_rect, font_size, text_color)
	_draw_box(input_rect, Color.WHITE, Color("#7fb8e8"), 1.0)
	_draw_text_left(value, input_rect, font_size, text_color)


func _draw_check(block: Dictionary, rect: Rect2, font_size: int, text_color: Color) -> void:
	var box_size := minf(rect.size.y, 14.0 * _draw_scale)
	var box_rect := Rect2(
		rect.position + Vector2(0.0, (rect.size.y - box_size) * 0.5),
		Vector2(box_size, box_size)
	)
	_draw_box(box_rect, Color.WHITE, Color("#7fb8e8"), 1.0)
	if bool(block.get("checked", false)):
		draw_line(
			box_rect.position + box_rect.size * Vector2(0.2, 0.55),
			box_rect.position + box_rect.size * Vector2(0.45, 0.8),
			Color("#1565c0"),
			maxf(1.5, 2.0 * _draw_scale)
		)
		draw_line(
			box_rect.position + box_rect.size * Vector2(0.45, 0.8),
			box_rect.position + box_rect.size * Vector2(0.85, 0.2),
			Color("#1565c0"),
			maxf(1.5, 2.0 * _draw_scale)
		)
	var label_rect := Rect2(
		rect.position + Vector2(box_size + 5.0 * _draw_scale, 0.0),
		Vector2(maxf(10.0, rect.size.x - box_size - 5.0 * _draw_scale), rect.size.y)
	)
	_draw_text_left(str(block.get("text", "")), label_rect, font_size, text_color)


func _draw_device(rect: Rect2, block: Dictionary) -> void:
	var fill := _color(block.get("fill", ""), Color("#dceeff"))
	var border := _color(block.get("border", ""), Color("#6f94b4"))
	_draw_box(rect, fill, border, 1.0)
	var screen := Rect2(
		rect.position + rect.size * Vector2(0.12, 0.1),
		rect.size * Vector2(0.76, 0.55)
	)
	_draw_box(screen, Color("#ffffff"), border, 1.0)
	var stand := Rect2(
		rect.position + rect.size * Vector2(0.42, 0.65),
		rect.size * Vector2(0.16, 0.22)
	)
	_draw_box(stand, fill, border, 1.0)
	var base := Rect2(
		rect.position + rect.size * Vector2(0.28, 0.87),
		rect.size * Vector2(0.44, 0.07)
	)
	_draw_box(base, fill, border, 1.0)
	var text := str(block.get("text", ""))
	if not text.is_empty():
		_draw_text_centered(text, screen, maxi(7, int(round(12.0 * _draw_scale))), Color("#123a63"))


func _draw_marker(marker: Dictionary) -> void:
	var rect := _scaled_rect(marker.get("rect", [0, 0, 1, 1]))
	var center := rect.position + Vector2(MARKER_RADIUS * _draw_scale, MARKER_RADIUS * _draw_scale)
	var radius := MARKER_RADIUS * _draw_scale
	draw_circle(center, radius + 2.0 * _draw_scale, Color(1, 1, 1, 0.95))
	draw_circle(center, radius, Color("#e85d5d"))
	var number := str(marker.get("number", ""))
	var font_size := maxi(8, int(round(13.0 * _draw_scale)))
	var font := ThemeDB.fallback_font
	var text_size := font.get_string_size(number, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	draw_string(
		font,
		center - Vector2(text_size.x * 0.5, -text_size.y * 0.35),
		number,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		font_size,
		Color.WHITE
	)


func _draw_box(rect: Rect2, fill: Color, border: Color, width: float) -> void:
	draw_rect(rect, fill, true)
	if border.a > 0.0:
		draw_rect(rect, border, false, maxf(1.0, width * _draw_scale))


func _draw_text_left(text: String, rect: Rect2, font_size: int, color: Color) -> void:
	if text.is_empty():
		return
	var font := ThemeDB.fallback_font
	var baseline := rect.position.y + (rect.size.y + font_size * 0.72) * 0.5
	draw_string(
		font,
		Vector2(rect.position.x + 3.0 * _draw_scale, baseline),
		text,
		HORIZONTAL_ALIGNMENT_LEFT,
		maxf(10.0, rect.size.x - 6.0 * _draw_scale),
		font_size,
		color
	)


func _draw_text_centered(text: String, rect: Rect2, font_size: int, color: Color) -> void:
	if text.is_empty():
		return
	var font := ThemeDB.fallback_font
	var baseline := rect.position.y + (rect.size.y + font_size * 0.72) * 0.5
	draw_string(
		font,
		Vector2(rect.position.x, baseline),
		text,
		HORIZONTAL_ALIGNMENT_CENTER,
		rect.size.x,
		font_size,
		color
	)


func _scaled_rect(values: Variant) -> Rect2:
	if not values is Array or values.size() < 4:
		return Rect2()
	var array := values as Array
	var base := Rect2(
		float(array[0]),
		float(array[1]),
		float(array[2]),
		float(array[3])
	)
	return Rect2(
		_draw_offset + base.position * _draw_scale,
		base.size * _draw_scale
	)


func _color(value: Variant, fallback: Color) -> Color:
	if value is Color:
		return value as Color
	var text := str(value)
	if text.is_empty():
		return fallback
	if text.begins_with("#"):
		return Color(text)
	return fallback


func _gui_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton:
		return
	var mouse_event := event as InputEventMouseButton
	if mouse_event.button_index != MOUSE_BUTTON_LEFT or not mouse_event.pressed:
		return
	if _draw_scale <= 0.0:
		return
	var design_position := (mouse_event.position - _draw_offset) / _draw_scale
	for marker in _markers:
		var rect := _rect_from_array(marker.get("rect", []))
		var center := rect.position + Vector2(MARKER_RADIUS, MARKER_RADIUS)
		if design_position.distance_to(center) <= MARKER_RADIUS + 3.0:
			marker_pressed.emit(
				str(marker.get("section", "")),
				int(marker.get("number", 0))
			)
			accept_event()
			return


func _get_tooltip(at_position: Vector2) -> String:
	if _draw_scale <= 0.0:
		return ""
	var design_position := (at_position - _draw_offset) / _draw_scale
	for marker in _markers:
		var rect := _rect_from_array(marker.get("rect", []))
		var center := rect.position + Vector2(MARKER_RADIUS, MARKER_RADIUS)
		if design_position.distance_to(center) <= MARKER_RADIUS + 3.0:
			return str(marker.get("label", "Показать раздел"))
	return str(_data.get("caption", "Нажмите на маркер, чтобы перейти к разделу"))


func _rect_from_array(values: Variant) -> Rect2:
	if not values is Array or values.size() < 4:
		return Rect2()
	var array := values as Array
	return Rect2(
		float(array[0]),
		float(array[1]),
		float(array[2]),
		float(array[3])
	)
