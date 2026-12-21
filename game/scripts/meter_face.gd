extends Control
## The front of the multimeter (issue #79): display, rotary switch and the two
## jacks, drawn from code (own design). The same face is the view the player
## works with and the texture on the meter that lies on the table.

signal mode_picked(mode: String)
signal lead_picked(lead: String)

const FACE := Vector2(220, 390)
## [mode, label, angle of the switch in degrees clockwise from the top]
const MODES := [["off", "OFF", -90.0], ["dc", "DC V", -54.0], ["ac", "AC V", -18.0],
	["ohm", "Ω", 18.0], ["diode", "Diode", 54.0], ["amp", "A", 90.0]]
const DIAL := Vector2(110, 218)
const DIAL_R := 42.0
const JACK := {"black": Vector2(66, 332), "red": Vector2(154, 332)}
const LEAD_COLOR := {"red": Color(0.85, 0.1, 0.08), "black": Color(0.09, 0.09, 0.1)}
const LCD := Rect2(18, 20, 184, 84)
const INK := Color(0.1, 0.12, 0.09)
# Segments a..g as bits 0..6.
const SEGMENTS := {"0": 63, "1": 6, "2": 91, "3": 79, "4": 102, "5": 109, "6": 125, "7": 7,
	"8": 127, "9": 111, "-": 64, "O": 63, "L": 56}

var mode := "off"
var reading := ""  # digits, ".", "-", "O", "L"
var unit := ""
var held := ""  # the lead in the player's hand
var where := {"red": "", "black": "GND"}  # what each lead touches


func _init() -> void:
	custom_minimum_size = FACE
	size = FACE


## The mode whose label or sector of the dial is at this point, "" = none.
static func mode_at(p: Vector2) -> String:
	var v := p - DIAL
	if v.length() > DIAL_R + 38.0:
		return ""
	var deg := rad_to_deg(Vector2.UP.angle_to(v))
	for m in MODES:
		if absf(deg - m[2]) <= 18.0:
			return m[0]
	return ""


static func lead_at(p: Vector2) -> String:
	for lead in JACK:
		if Rect2(JACK[lead] - Vector2(40, 22), Vector2(80, 74)).has_point(p):
			return lead
	return ""


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var hot := mode_at(event.position) != "" or lead_at(event.position) != ""
		mouse_default_cursor_shape = CURSOR_POINTING_HAND if hot else CURSOR_ARROW
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		if mode_at(event.position) != "":
			mode_picked.emit(mode_at(event.position))
		elif lead_at(event.position) != "":
			lead_picked.emit(lead_at(event.position))


func _draw() -> void:
	var font := get_theme_default_font()
	_plate(Rect2(Vector2.ZERO, FACE), Color(0.86, 0.42, 0.08), 18)
	_plate(Rect2(8, 8, FACE.x - 16, FACE.y - 16), Color(0.17, 0.18, 0.2), 12)
	# Display
	_plate(LCD.grow(4), Color(0.06, 0.06, 0.07), 6)
	draw_rect(LCD, Color(0.62, 0.68, 0.56) if mode != "off" else Color(0.47, 0.51, 0.44))
	if mode != "off":
		_digits(reading, LCD.end.x - 12.0, LCD.position.y + 12.0)
		draw_string(font, LCD.position + Vector2(8, 76), unit, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, INK)
	# Rotary switch
	for m in MODES:
		var dir := Vector2.UP.rotated(deg_to_rad(m[2]))
		draw_line(DIAL + dir * (DIAL_R + 3), DIAL + dir * (DIAL_R + 9), Color.WHITE, 2.0, true)
		var at := DIAL + dir * (DIAL_R + (28 if m[0] == "off" else 24))
		draw_string(font, at + Vector2(-30, 5), m[1], HORIZONTAL_ALIGNMENT_CENTER, 60, 13,
			Color(1.0, 0.72, 0.3) if m[0] == mode else Color(0.88, 0.88, 0.88))
		if m[0] == mode:
			draw_circle(DIAL, DIAL_R, Color(0.08, 0.08, 0.09), true, -1.0, true)
			var side := dir.orthogonal() * 9.0
			draw_colored_polygon([DIAL - dir * 38 + side, DIAL + dir * 32 + side, DIAL + dir * 40,
				DIAL + dir * 32 - side, DIAL - dir * 38 - side], Color(0.27, 0.28, 0.31))
			draw_line(DIAL + dir * 16, DIAL + dir * 36, Color.WHITE, 3.0, true)
	# Jacks with the leads plugged in
	for lead in JACK:
		var c: Vector2 = JACK[lead]
		if held == lead:
			_plate(Rect2(c - Vector2(42, 24), Vector2(84, 78)), Color(0.9, 0.62, 0.2, 0.35), 8)
		draw_string(font, c + Vector2(-40, -28), "COM" if lead == "black" else "V Ω A",
			HORIZONTAL_ALIGNMENT_CENTER, 80, 11, Color(0.75, 0.75, 0.75))
		draw_circle(c, 17, Color(0.05, 0.05, 0.05), true, -1.0, true)
		draw_circle(c, 14, LEAD_COLOR[lead].lightened(0.12), true, -1.0, true)
		draw_circle(c, 7, LEAD_COLOR[lead].darkened(0.25), true, -1.0, true)
		var note: String = "in hand" if held == lead and where[lead] in ["", "GND"] else where[lead]
		draw_string(font, c + Vector2(-42, 36), note if note != "" else "take lead",
			HORIZONTAL_ALIGNMENT_CENTER, 84, 12, Color(0.95, 0.95, 0.95))


func _plate(r: Rect2, color: Color, radius: int) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(radius)
	draw_style_box(sb, r)


## Seven-segment text, right aligned at x.
func _digits(text: String, right: float, top: float) -> void:
	const W := 24.0
	const H := 46.0
	const PITCH := 37.0
	var x := right
	for i in range(text.length() - 1, -1, -1):
		var ch := text[i]
		if ch == ".":
			draw_circle(Vector2(x - 2.0, top + H), 3.0, INK)
			continue
		x -= PITCH
		var o := Vector2(x + 4.0, top)
		var lines := [[Vector2(0, 0), Vector2(W, 0)], [Vector2(W, 0), Vector2(W, H / 2)],
			[Vector2(W, H / 2), Vector2(W, H)], [Vector2(0, H), Vector2(W, H)],
			[Vector2(0, H / 2), Vector2(0, H)], [Vector2(0, 0), Vector2(0, H / 2)],
			[Vector2(0, H / 2), Vector2(W, H / 2)]]
		for s in 7:
			if SEGMENTS.get(ch, 0) & (1 << s):
				var d: Vector2 = (lines[s][1] - lines[s][0]).normalized() * 3.0
				draw_line(o + lines[s][0] + d, o + lines[s][1] - d, INK, 5.0)


## A value as four digits with its unit: ["5.04", "V DC"]. INF = "OL", NAN = "----".
static func format(m: String, v: float) -> Array:
	var u: String = {"dc": "V DC", "ac": "V AC", "ohm": "Ω", "diode": "V  diode", "amp": "A DC"}.get(m, "")
	if is_nan(v):
		return ["----", u]
	if is_inf(v):
		return ["OL", u]
	if m == "ohm":
		if v >= 1e6:
			v /= 1e6
			u = "MΩ"
		elif v >= 1e3:
			v /= 1e3
			u = "kΩ"
	var a := absf(v)
	var places := 3 if m in ["diode", "amp"] else (2 if a < 100.0 else 1)
	var text := "%.*f" % [places, v]
	return [text.trim_prefix("-") if text.to_float() == 0.0 else text, u]
