extends RefCounted
## PC keyboard -> C64 keyboard matrix. Characters go by what the PC key types
## (any national layout), the rest by its place. Preloaded, not class_name.

const SHIFT := [1, 7]
## MATRIX[column][row] is the character on the C64 key there, "_" = see SPECIAL.
const MATRIX := ["________", "3WA4ZSE_", "5RD6CFTX", "7YG8BHUV",
	"9IJ0MKON", "+PL-.:@,", "£*;__=^/", "1←_2 _Q_"]
## Characters on SHIFT and a key.
const SHIFTED := {"!": "1", "\"": "2", "#": "3", "$": "4", "%": "5", "&": "6", "'": "7",
	"(": "8", ")": "9", "<": ",", ">": ".", "?": "/", "[": ":", "]": ";"}
const SPECIAL := {
	KEY_BACKSPACE: [[0, 0]], KEY_ENTER: [[0, 1]], KEY_KP_ENTER: [[0, 1]],
	KEY_RIGHT: [[0, 2]], KEY_LEFT: [[0, 2], SHIFT], KEY_DOWN: [[0, 7]], KEY_UP: [[0, 7], SHIFT],
	KEY_INSERT: [[0, 0], SHIFT], KEY_HOME: [[6, 3]], KEY_END: [[6, 3], SHIFT],
	KEY_TAB: [[7, 7]], KEY_CTRL: [[7, 2]], KEY_ALT: [[7, 5]],
	# The C64 has four function keys, the even ones are on SHIFT. The game itself
	# uses only F9 and up (#114).
	KEY_F1: [[0, 4]], KEY_F3: [[0, 5]], KEY_F5: [[0, 6]], KEY_F7: [[0, 3]],
	KEY_F2: [[0, 4], SHIFT], KEY_F4: [[0, 5], SHIFT], KEY_F6: [[0, 6], SHIFT], KEY_F8: [[0, 3], SHIFT],
}


## The matrix positions [column, row] a PC key presses, [] if none.
static func positions(event: InputEventKey) -> Array:
	var code: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
	if SPECIAL.has(code):
		return SPECIAL[code]
	if event.unicode > 32:
		var ch := char(event.unicode)
		var upper := ch.to_upper()
		if ch == "_":
			ch = "←"
		if SHIFTED.has(ch):
			return [_find(SHIFTED[ch]), SHIFT]
		var at := _find(upper if ch != "←" else ch)
		if not at.is_empty():
			# SHIFT and a letter is a graphic (or a capital), like on the C64.
			return [at, SHIFT] if event.shift_pressed and upper >= "A" and upper <= "Z" else [at]
	# Letters with accents and the like: the key by its place.
	if code >= 32 and code < 127:
		var at := _find(char(code))
		if not at.is_empty():
			return [at]
	return []


static func _find(ch: String) -> Array:
	if ch == "_":
		return []
	for c in 8:
		var r: int = MATRIX[c].find(ch)
		if r >= 0:
			return [c, r]
	return []
