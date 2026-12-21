extends PanelContainer
## Settings (issue #104): the player picks their own ROM images, like in other
## C64 emulators. The game ships none of Commodore's. Only the paths are kept.
## Preloaded, not class_name (see main.gd).

signal changed

const SLOTS := [
	["basic", "BASIC", "8 KB, or the 16 KB BASIC+KERNAL ROM of the C64C (251913)"],
	["kernal", "KERNAL", "8 KB, or the same 16 KB file"],
	["chargen", "Characters", "4 KB"],
	["dos1541", "1541 DOS", "16 KB; kept for later, the drive is not in the game yet"],
	["cart", "Cartridge", ".crt, or an 8 or 16 KB dump, without bank switching"],
]
const GOOD := Color("9fe870")
const BAD := Color("e05040")
const DIM := Color(0.6, 0.6, 0.6)
const MAX_FILE := 1 << 20

var data := {}  # slot -> PackedByteArray, empty = not chosen
var paths := {}
var _file := ""
var _notes := {}
var _names := {}
var _result: Label
var _dialog: FileDialog
var _picking := ""


func _init() -> void:
	visible = false
	set_anchors_and_offsets_preset(PRESET_CENTER)
	grow_horizontal = GROW_DIRECTION_BOTH
	grow_vertical = GROW_DIRECTION_BOTH
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.08, 0.1, 0.98)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(16)
	add_theme_stylebox_override("panel", sb)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	add_child(box)
	var head := HBoxContainer.new()
	box.add_child(head)
	var title := _text(head, "SETTINGS: ROM IMAGES", Color("e0a040"))
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(head, "✕", func() -> void: visible = false)
	var intro := _text(box, "The C64's ROMs belong to their owners, so the game does not include them. "
		+ "Choose the images dumped from your own machine; without them the board runs our small KERNAL without BASIC.", DIM)
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.custom_minimum_size.x = 640
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 8)
	box.add_child(grid)
	for s in SLOTS:
		data[s[0]] = PackedByteArray()
		paths[s[0]] = ""
		_text(grid, s[1], Color.WHITE)
		var column := VBoxContainer.new()
		column.add_theme_constant_override("separation", 0)
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(column)
		_names[s[0]] = _text(column, "not chosen", DIM)
		_names[s[0]].clip_text = true
		_names[s[0]].mouse_filter = Control.MOUSE_FILTER_STOP  # for the tooltip
		_notes[s[0]] = _text(column, s[2], DIM, 12)
		_button(grid, "Choose…", _choose.bind(s[0]))
		_button(grid, "Clear", func() -> void: set_path(s[0], ""))
	_result = _text(box, "", DIM)
	_result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART


## Take the paths of the last run and read the files.
func load_from(file: String) -> void:
	_file = file
	var cfg := ConfigFile.new()
	if cfg.load(file) == OK:
		for s in SLOTS:
			_read(s[0], cfg.get_value("roms", s[0], ""))
	changed.emit()


## Choose a file for a slot ("" = none), remember it and tell the bench.
func set_path(slot: String, path: String) -> void:
	_read(slot, path)
	var cfg := ConfigFile.new()
	cfg.load(_file)  # keep what others wrote there
	for s in SLOTS:
		cfg.set_value("roms", s[0], paths[s[0]])
	cfg.save(_file)
	changed.emit()


## What the bench said to the images.
func show_result(roms: String, cart: String, basic: bool, powered: bool) -> void:
	var bad: Array[String] = []
	for problem in [roms, cart]:
		if problem != "":
			bad.append(problem)
	for s in SLOTS:
		if paths[s[0]] != "" and data[s[0]].is_empty():
			bad.append("%s: cannot read %s" % [s[1], paths[s[0]].get_file()])
	if not data.dos1541.is_empty() and data.dos1541.size() != 0x4000:
		bad.append("1541 DOS: %d bytes, expected 16384" % data.dos1541.size())
	if not bad.is_empty():
		_result.text = "\n".join(bad)
		_result.add_theme_color_override("font_color", BAD)
		return
	_result.add_theme_color_override("font_color", GOOD if basic else DIM)
	_result.text = "Your KERNAL and BASIC are in the board." if basic else "The board runs our own KERNAL, without BASIC."
	if powered:
		_result.text += " Changes take effect at the next power on."


func result_text() -> String:
	return _result.text


func _read(slot: String, path: String) -> void:
	paths[slot] = path
	data[slot] = PackedByteArray()
	if path != "":
		var f := FileAccess.open(path, FileAccess.READ)
		if f != null and f.get_length() <= MAX_FILE:
			data[slot] = f.get_buffer(f.get_length())
	_names[slot].text = path.get_file() if path != "" else "not chosen"
	_names[slot].tooltip_text = path
	_names[slot].add_theme_color_override("font_color", Color.WHITE if path != "" else DIM)


func _choose(slot: String) -> void:
	if _dialog == null:
		_dialog = FileDialog.new()
		_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_dialog.use_native_dialog = true
		_dialog.file_selected.connect(func(path: String) -> void: set_path(_picking, path))
		add_child(_dialog)
	_picking = slot
	_dialog.title = "Choose the image: " + slot
	for s in SLOTS:
		if paths[s[0]] != "":
			_dialog.current_dir = paths[s[0]].get_base_dir()
	_dialog.popup_centered(Vector2i(900, 600))


func _text(parent: Node, text: String, color: Color, size := 0) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", color)
	if size > 0:
		l.add_theme_font_size_override("font_size", size)
	parent.add_child(l)
	return l


func _button(parent: Node, text: String, run: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.pressed.connect(run)
	parent.add_child(b)
