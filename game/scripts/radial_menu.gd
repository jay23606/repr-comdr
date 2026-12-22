extends Control
## Round context menu (#99): actions sit in a ring around the point clicked.
## Left click on a segment runs it; a click in the middle, outside, the right
## button or Escape closes the menu. Preloaded, not class_name (see main.gd).

const INNER := 58.0
const OUTER := 150.0
const FONT := 13
const LABEL_W := 84.0  # px a line of a label may take
const EDGE := 26.0  # room under the ring for the hint line

signal choosing  # before the action runs
signal chosen(at: Vector2)  # after it

## {label, cost (-1 = none), hint, why ("" = usable, else why not), run}
var items: Array[Dictionary] = []
var title := ""
var center := Vector2.ZERO
var hover := -1


static func item(label: String, cost: int, hint: String, run: Callable, why := "") -> Dictionary:
	return {"label": label, "cost": cost, "hint": hint, "run": run, "why": why}


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


func open(at: Vector2, heading: String, list: Array[Dictionary]) -> void:
	items = list
	title = heading
	hover = -1
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)  # it takes every click
	var room := get_viewport_rect().size
	var r := OUTER + 8.0
	center = Vector2(clampf(at.x, r, maxf(r, room.x - r)), clampf(at.y, r, maxf(r, room.y - r - EDGE)))
	visible = true
	queue_redraw()


func close() -> void:
	visible = false


## The segment under a point, -1 = none.
func item_at(pos: Vector2) -> int:
	var v := pos - center
	if items.is_empty() or v.length() < INNER or v.length() > OUTER:
		return -1
	var step := TAU / items.size()
	return int(fposmod(v.angle() + PI / 2.0 + step / 2.0, TAU) / step) % items.size()


## The middle of a segment (the first one is at the top).
func item_pos(i: int) -> Vector2:
	return center + Vector2.from_angle(TAU * i / items.size() - PI / 2.0) * (INNER + OUTER) / 2.0


func choose(i: int) -> void:
	if i < 0 or i >= items.size() or items[i].why != "":
		return
	var it := items[i]
	close()  # first: the action may open another menu
	choosing.emit()
	it.run.call()
	chosen.emit(center)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var now := item_at(event.position)
		if now != hover:
			hover = now
			queue_redraw()
	elif event is InputEventMouseButton and event.pressed:
		accept_event()
		if event.button_index == MOUSE_BUTTON_LEFT and item_at(event.position) >= 0:
			choose(item_at(event.position))
		elif event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			close()


func _input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()


func _draw() -> void:
	var font := get_theme_default_font()
	var n := items.size()
	var step := TAU / n
	for i in n:
		var from := step * (i - 0.5) - PI / 2.0
		var ring := PackedVector2Array()
		var parts := maxi(4, ceili(step / 0.1))
		for k in parts + 1:
			ring.append(center + Vector2.from_angle(from + step * k / parts) * OUTER)
		for k in range(parts, -1, -1):
			ring.append(center + Vector2.from_angle(from + step * k / parts) * INNER)
		var usable: bool = items[i].why == ""
		var fill := Color(0.09, 0.09, 0.12, 0.93)
		if i == hover:
			fill = Color(0.55, 0.36, 0.1, 0.96) if usable else Color(0.2, 0.2, 0.22, 0.95)
		draw_colored_polygon(ring, fill)
		var edge := Vector2.from_angle(from)
		draw_line(center + edge * INNER, center + edge * OUTER, Color(0.45, 0.45, 0.5), 1.5, true)
	for i in n:  # over all the segments: a wide label may reach into the next one
		var usable: bool = items[i].why == ""
		var lines := _wrap(font, items[i].label)
		if items[i].cost >= 0:
			lines.append("·%d" % items[i].cost)
		_text(font, item_pos(i), lines, Color.WHITE if usable else Color(0.5, 0.5, 0.52))
	draw_circle(center, INNER, Color(0.05, 0.05, 0.07, 0.95))
	for r in [INNER, OUTER]:
		draw_arc(center, r, 0, TAU, 96, Color(0.45, 0.45, 0.5), 1.5, true)
	_text(font, center, Array(title.split("\n")), Color("e0a040"))
	if hover >= 0:
		var hint: String = items[hover].why if items[hover].why != "" else items[hover].hint
		var w := font.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT).x
		var at := Vector2(clampf(center.x - w / 2.0, 8.0, maxf(8.0, size.x - w - 8.0)), center.y + OUTER + 20.0)
		draw_rect(Rect2(at - Vector2(6, FONT + 3), Vector2(w + 12, FONT + 10)), Color(0.05, 0.05, 0.07, 0.93))
		draw_string(font, at, hint, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT)


static func _wrap(font: Font, text: String) -> Array:
	var lines: Array = []
	for word in text.split(" "):
		if not lines.is_empty() and font.get_string_size(lines[-1] + " " + word,
				HORIZONTAL_ALIGNMENT_LEFT, -1, FONT).x <= LABEL_W:
			lines[-1] += " " + word
		else:
			lines.append(word)
	return lines


func _text(font: Font, at: Vector2, lines: Array, color: Color) -> void:
	var h := FONT + 4.0
	for i in lines.size():
		var w := font.get_string_size(lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, FONT).x
		draw_string(font, at + Vector2(-w / 2.0, (i - lines.size() / 2.0) * h + FONT), lines[i],
			HORIZONTAL_ALIGNMENT_LEFT, -1, FONT, color)
