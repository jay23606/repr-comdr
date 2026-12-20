extends Node3D
## Repair bench: 3D tabletop with the board, a TV and the instruments panel.
## All hardware behaviour comes from the Rust core via RepairBench; this script
## only builds the scene and forwards player actions.
##
## Placeholder visuals: boxes and labels. Photo textures replace them later
## (see docs/architecture.md, "Assets").

const MM := 0.001  # board data is in millimetres, the scene in metres
const BOARD_TOP := 0.045  # table top (0.04) + standoffs

var bench: RepairBench
var selected := ""
var component_nodes := {}  # designator -> MeshInstance3D
var component_data := {}  # designator -> Dictionary from Rust

# Scene pieces
var camera: Camera3D
var cam_yaw := 0.0
var cam_pitch := -0.9
var cam_dist := 0.7
const CAM_TARGET_HOME := Vector3(0, BOARD_TOP + 0.05, -0.1)
var cam_target := CAM_TARGET_HOME
const PAN_KEY_SPEED := 0.6  # fraction of the camera distance per second
var tv_screen: MeshInstance3D
var tv_label: Label3D
var power_led: MeshInstance3D
var board_root: Node3D

# UI
var ui := {}

var _noise_t := 0.0
var _emu_t := 0.0
var tv_texture: ImageTexture
const TV_TEXT_AREA := 0.84  # share of the screen inside the border
const EMU_FRAME := 0.02  # one PAL frame, 50 Hz


func _ready() -> void:
	bench = RepairBench.new()
	_build_environment()
	_build_ui()
	var ids: PackedStringArray = RepairBench.case_ids()
	for id in ids:
		ui.case_select.add_item(id)
	if ids.size() > 0:
		_load_case(ids[0])


# ---------------------------------------------------------------- scene ----

func _build_environment() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.12, 0.12, 0.14)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.5, 0.5, 0.55)
	e.ambient_light_energy = 0.25
	env.environment = e
	add_child(env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-60, 30, 0)
	sun.shadow_enabled = true
	sun.light_energy = 0.7
	add_child(sun)

	var lamp := OmniLight3D.new()
	lamp.position = Vector3(-0.2, 0.6, 0.2)
	lamp.omni_range = 2.0
	lamp.light_energy = 0.8
	add_child(lamp)

	camera = Camera3D.new()
	camera.fov = 50
	add_child(camera)
	_update_camera()

	# Workbench table
	_box(self, Vector3(1.4, 0.04, 0.9), Vector3(0, 0.02, 0), Color(0.45, 0.32, 0.2))
	# ESD mat under the board
	_box(self, Vector3(0.5, 0.002, 0.34), Vector3(0, 0.041, 0), Color(0.15, 0.3, 0.45))

	_build_tv()

	board_root = Node3D.new()
	add_child(board_root)


func _build_tv() -> void:
	var tv := Node3D.new()
	tv.position = Vector3(0.0, 0.04, -0.38)
	add_child(tv)
	_box(tv, Vector3(0.36, 0.28, 0.25), Vector3(0, 0.14, 0), Color(0.2, 0.2, 0.2))
	tv_screen = MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(0.30, 0.22)
	tv_screen.mesh = q
	tv_screen.position = Vector3(0, 0.15, 0.126)
	tv_screen.material_override = _mat(Color.BLACK, true)
	tv.add_child(tv_screen)
	tv_label = Label3D.new()
	tv_label.position = Vector3(0, 0.15, 0.128)
	tv_label.pixel_size = 0.0006
	tv_label.font_size = 48
	tv_label.modulate = Color("7c70da")
	tv_label.outline_size = 0
	tv.add_child(tv_label)


func _build_board() -> void:
	for c in board_root.get_children():
		c.queue_free()
	component_nodes.clear()
	component_data.clear()

	var size_mm: Vector2 = bench.board_size_mm()
	var origin := Vector3(-size_mm.x * MM / 2.0, BOARD_TOP, -size_mm.y * MM / 2.0)
	_box(board_root, Vector3(size_mm.x * MM, 0.0016, size_mm.y * MM),
		Vector3(0, BOARD_TOP + 0.0008, 0), Color(0.1, 0.35, 0.18))

	for c in bench.components():
		var d: String = c.designator
		component_data[d] = c
		var pos: Vector2 = c.pos_mm
		var sz: Vector2 = c.size_mm
		var h := 0.004
		var col := Color(0.08, 0.08, 0.08)
		match d:
			"PSU":
				h = 0.05
				col = Color(0.35, 0.3, 0.25)
			"F1":
				h = 0.006
				col = Color(0.75, 0.75, 0.8)
		if d.begins_with("VR"):
			h = 0.012
		var center := origin + Vector3((pos.x + sz.x / 2.0) * MM, 0.0016 + h / 2.0,
			(pos.y + sz.y / 2.0) * MM)
		var mi := _box(board_root, Vector3(sz.x * MM, h, sz.y * MM), center, col)
		mi.set_meta("designator", d)
		component_nodes[d] = mi

		var body := StaticBody3D.new()
		body.set_meta("designator", d)
		var shape := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = Vector3(sz.x * MM, h, sz.y * MM)
		shape.shape = bs
		body.add_child(shape)
		mi.add_child(body)

		var label := Label3D.new()
		label.text = d
		label.pixel_size = 0.00025
		label.font_size = 48
		label.rotation_degrees = Vector3(-90, 0, 0)
		label.position = Vector3(0, h / 2.0 + 0.0005, 0)
		label.modulate = Color(0.9, 0.9, 0.9) if d != "F1" else Color(0.1, 0.1, 0.1)
		mi.add_child(label)

	# Power LED at the front right of the case area
	power_led = MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = 0.004
	s.height = 0.008
	power_led.mesh = s
	power_led.position = origin + Vector3(size_mm.x * MM - 0.02, 0.006, size_mm.y * MM + 0.01)
	board_root.add_child(power_led)


func _box(parent: Node, size: Vector3, pos: Vector3, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = _mat(color)
	parent.add_child(mi)
	return mi


func _mat(color: Color, unshaded := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.8
	if unshaded:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return m


func _update_camera() -> void:
	var dir := Vector3(0, 0, 1).rotated(Vector3.RIGHT, cam_pitch).rotated(Vector3.UP, cam_yaw)
	camera.position = cam_target + dir * cam_dist
	camera.look_at(cam_target, Vector3.UP)


# ------------------------------------------------------------------- UI ----
# Left panel, top to bottom in the order of a repair: the job (customer story
# and effort budget), the machine (power and visible symptoms), the selected
# part (documentation, replacement), the instruments, and the work log.

const PANEL_W := 400
const ACCENT := Color("e0a040")
const KIND_TAG := {
	"datasheet": "DATASHEET", "reference": "REF", "schematic": "SCHEMATIC",
	"manual": "MANUAL", "measurements": "SCOPE",
}

var costs := {}
var readings: Array[String] = []


func _build_ui() -> void:
	costs = RepairBench.action_costs()
	var layer := CanvasLayer.new()
	add_child(layer)
	var bg := PanelContainer.new()
	bg.anchor_bottom = 1.0
	bg.offset_right = PANEL_W + 16
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.08, 0.1, 0.92)
	sb.set_content_margin_all(8)
	bg.add_theme_stylebox_override("panel", sb)
	layer.add_child(bg)
	ui.panel = bg
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	bg.add_child(scroll)
	var v := VBoxContainer.new()
	v.custom_minimum_size = Vector2(PANEL_W, 0)
	v.add_theme_constant_override("separation", 8)
	scroll.add_child(v)

	# 1. Job
	var job := _section(v, "JOB")
	ui.case_select = OptionButton.new()
	ui.case_select.item_selected.connect(func(i): _load_case(ui.case_select.get_item_text(i)))
	job.add_child(ui.case_select)
	ui.title = _label(job, "", 20)
	ui.customer = _wrap(_label(job, ""))
	ui.customer.add_theme_color_override("font_color", Color(0.8, 0.8, 0.75))
	ui.effort_bar = ProgressBar.new()
	ui.effort_bar.show_percentage = false
	ui.effort_bar.custom_minimum_size = Vector2(0, 10)
	job.add_child(ui.effort_bar)
	ui.effort = _label(job, "")
	ui.effort.tooltip_text = ("Every action costs effort points (1 point = about a minute "
		+ "at the bench).\nThe budget is generous: about twice what a careful technician "
		+ "needs.\nGoing over budget never fails the job, it only lowers the rating:\n"
		+ "3 stars within 60 % of the budget, 2 within budget, 1 over budget.\n"
		+ "Reading documentation is free.")
	ui.effort.mouse_filter = Control.MOUSE_FILTER_STOP

	# 2. Machine
	var machine := _section(v, "MACHINE")
	ui.power = Button.new()
	ui.power.toggle_mode = true
	ui.power.text = "Power: OFF"
	ui.power.toggled.connect(_on_power)
	machine.add_child(ui.power)
	ui.cart = Button.new()
	ui.cart.toggle_mode = true
	ui.cart.text = "Diagnostic cartridge: out"
	ui.cart.tooltip_text = ("Our own diagnostic cartridge (like a Dead Test): it runs on the\n"
		+ "board's real CPU without KERNAL ROM and tests RAM, colour RAM and CIAs.\n"
		+ "Plug it in with the machine off. %d effort point(s)." % costs.get("cartridge", 0))
	ui.cart.toggled.connect(_on_cart)
	machine.add_child(ui.cart)
	var sym := GridContainer.new()
	sym.columns = 2
	machine.add_child(sym)
	_label(sym, "TV")
	ui.sym_tv = _label(sym, "")
	_label(sym, "Sound")
	ui.sym_audio = _label(sym, "")
	_label(sym, "Power LED")
	ui.sym_led = _label(sym, "")

	# 3. Selected part
	var part := _section(v, "PART")
	ui.selected = _wrap(_label(part, "Click a part on the board.", 18))
	ui.verified = _wrap(_label(part, ""))
	ui.docs_box = VBoxContainer.new()
	ui.docs_box.add_theme_constant_override("separation", 0)
	part.add_child(ui.docs_box)
	ui.replace = Button.new()
	ui.replace.text = "Replace part"
	ui.replace.pressed.connect(_on_replace)
	part.add_child(ui.replace)

	# 4. Instruments
	var meas := _section(v, "INSTRUMENTS")
	ui.pin_select = OptionButton.new()
	ui.pin_select.fit_to_longest_item = false
	meas.add_child(ui.pin_select)
	var tools := HBoxContainer.new()
	meas.add_child(tools)
	for t in [["DC V", "dc", "measure"], ["AC V", "ac", "measure"], ["Logic probe", "logic", "probe"]]:
		var b := Button.new()
		b.text = "%s  ·%d" % [t[0], costs.get(t[2], 0)]
		b.tooltip_text = "Costs %d effort point(s) per reading." % costs.get(t[2], 0)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(_measure.bind(t[1]))
		tools.add_child(b)
	ui.reading = _label(meas, "—", 22)
	ui.reading.add_theme_color_override("font_color", Color("9fe870"))
	ui.history = _wrap(_label(meas, ""))
	ui.history.add_theme_color_override("font_color", Color(0.6, 0.6, 0.6))

	# 5. Work log and hand-back
	var work := _section(v, "WORK LOG")
	var done := Button.new()
	done.text = "Return to customer"
	done.tooltip_text = ("If the machine is not fixed, the customer brings it back: "
		+ "%d points." % costs.get("return_unfixed", 0))
	done.pressed.connect(_on_evaluate)
	work.add_child(done)
	ui.log = _wrap(_label(work, ""))
	ui.log.add_theme_color_override("font_color", ACCENT)
	ui.worklog = _wrap(_label(work, ""))
	ui.worklog.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))

	# 6. Board documentation
	ui.board_docs = _section(v, "BOARD DOCUMENTATION")

	var help := _label(layer, ("Right drag: orbit   Middle drag / Shift+right drag / WASD: pan   "
		+ "Wheel: zoom   Home: reset view   Left click: select part"))
	help.anchor_top = 1.0
	help.anchor_bottom = 1.0
	help.offset_top = -28
	help.offset_left = PANEL_W + 32


## Titled block of the left panel; returns the box to put content in.
func _section(parent: Node, title: String) -> VBoxContainer:
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.14, 0.14, 0.17)
	sb.set_corner_radius_all(4)
	sb.set_content_margin_all(8)
	panel.add_theme_stylebox_override("panel", sb)
	parent.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	panel.add_child(box)
	var head := _label(box, title, 13)
	head.add_theme_color_override("font_color", ACCENT)
	return box


func _label(parent: Node, text: String, size := 0) -> Label:
	var l := Label.new()
	l.text = text
	if size > 0:
		l.add_theme_font_size_override("font_size", size)
	parent.add_child(l)
	return l


func _wrap(l: Label) -> Label:
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(PANEL_W - 24, 0)
	return l


## Clickable documentation links: opened in the system browser.
func _fill_links(box: Control, links: Array, keep_first := 0) -> void:
	var kids := box.get_children()
	for i in range(keep_first, kids.size()):
		kids[i].queue_free()
	for l in links:
		var b := Button.new()
		b.flat = true
		b.text = "↗ [%s] %s" % [KIND_TAG.get(l.kind, l.kind.to_upper()), l.title]
		b.tooltip_text = l.url
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.add_theme_color_override("font_color", Color("80b8ff"))
		b.add_theme_color_override("font_hover_color", Color("b0d4ff"))
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.pressed.connect(OS.shell_open.bind(l.url))
		b.custom_minimum_size = Vector2(PANEL_W - 24, 0)
		box.add_child(b)


func _load_case(id: String) -> void:
	if not bench.load_case(id):
		push_error("unknown case " + id)
		return
	var info: Dictionary = bench.case_info()
	ui.title.text = info.get("title", "")
	ui.customer.text = "\"%s\"" % info.get("customer", "")
	ui.power.set_pressed_no_signal(false)
	ui.power.text = "Power: OFF"
	ui.cart.set_pressed_no_signal(false)
	ui.cart.text = "Diagnostic cartridge: out"
	ui.reading.text = "—"
	readings.clear()
	ui.history.text = ""
	ui.log.text = ""
	selected = ""
	_fill_links(ui.board_docs, bench.board_docs(), 1)
	_build_board()
	_select("")
	_refresh()


func _select(d: String) -> void:
	if selected != "" and component_nodes.has(selected):
		component_nodes[selected].material_override.emission_enabled = false
	selected = d
	ui.pin_select.clear()
	if d == "":
		ui.selected.text = "Click a part on the board."
		ui.verified.text = ""
		ui.replace.disabled = true
		ui.replace.text = "Replace part"
		_fill_links(ui.docs_box, [])
		return
	var c: Dictionary = component_data[d]
	var m: StandardMaterial3D = component_nodes[d].material_override
	m.emission_enabled = true
	m.emission = Color(0.9, 0.6, 0.1)
	m.emission_energy_multiplier = 0.6
	ui.selected.text = "%s  %s" % [d, c.part]
	if c.verified:
		ui.verified.text = "✔ verified, %d sources" % c.sources.size()
		ui.verified.add_theme_color_override("font_color", Color("9fe870"))
	else:
		ui.verified.text = "⚠ not verified yet"
		ui.verified.add_theme_color_override("font_color", Color("e8c070"))
	ui.verified.tooltip_text = "\n".join(c.sources)
	ui.verified.mouse_filter = Control.MOUSE_FILTER_STOP
	_fill_links(ui.docs_box, bench.docs(d))
	ui.replace.disabled = false
	ui.replace.text = "Replace %s  ·%d" % [d, bench.replace_cost(d)]
	ui.replace.tooltip_text = "Desolder, clean, solder a known good part: %d effort points." % bench.replace_cost(d)
	for p in c.pins:
		var mark := "" if p.sourced else "  (unsourced)"
		ui.pin_select.add_item("pin %d  %s%s" % [p.number, p.name, mark], p.number)
	if c.pins.is_empty():
		ui.pin_select.add_item("(no pins modelled yet)", -1)


func _measure(tool: String) -> void:
	if selected == "" or ui.pin_select.item_count == 0:
		ui.reading.text = "Select a part and a pin first."
		return
	var pin: int = ui.pin_select.get_item_id(ui.pin_select.selected)
	if pin < 0:
		ui.reading.text = "No pins modelled for this part yet."
		return
	var r := ""
	match tool:
		"dc":
			r = "%s pin %d: %.2f V DC" % [selected, pin, bench.measure_dc(selected, pin)]
		"ac":
			r = "%s pin %d: %.2f V AC" % [selected, pin, bench.measure_ac(selected, pin)]
		"logic":
			r = "%s pin %d: %s" % [selected, pin, bench.probe_logic(selected, pin).to_upper()]
	ui.reading.text = r
	var state := "on" if bench.is_powered() else "off"
	readings.push_front("%s  (power %s)" % [r, state])
	readings.resize(mini(readings.size(), 6))
	ui.history.text = "\n".join(readings.slice(1))
	_refresh()


func _on_power(on: bool) -> void:
	bench.set_power(on)
	ui.power.text = "Power: ON" if on else "Power: OFF"
	_refresh()


func _on_cart(plug: bool) -> void:
	var err: String = bench.insert_diag_cart() if plug else bench.remove_cart()
	if err != "":
		ui.cart.set_pressed_no_signal(not plug)
		ui.log.text = err
	else:
		ui.log.text = "Diagnostic cartridge plugged in." if plug else "Cartridge removed."
	ui.cart.text = "Diagnostic cartridge: %s" % ("IN" if bench.has_cart() else "out")
	_refresh()


func _on_replace() -> void:
	if selected == "":
		ui.log.text = "Select a part to replace."
		return
	var err: String = bench.replace(selected)
	ui.log.text = err if err != "" else "%s replaced." % selected
	_refresh()


func _on_evaluate() -> void:
	var was_closed: bool = bench.effort().get("closed", false)
	var result: String = bench.hand_back()
	var e: Dictionary = bench.effort()
	match result:
		"fixed":
			var stars := "★".repeat(e.stars) + "☆".repeat(3 - e.stars)
			ui.log.text = "Case closed! The customer is happy.\n%s   %d of %d effort points" % [
				stars, e.spent, e.budget]
			if was_closed:
				ui.log.text += "\n(Already closed: pick another case.)"
		"partially_fixed":
			ui.log.text = "It boots, but the customer says something is still wrong. (+%d)" % costs.return_unfixed
		_:
			ui.log.text = "Customer: \"It still doesn't work.\" (+%d)" % costs.return_unfixed
	_refresh()


func _refresh() -> void:
	var screen: String = bench.screen()
	var audio: String = bench.audio()
	ui.sym_tv.text = screen.replace("_", " ")
	ui.sym_audio.text = audio
	ui.sym_led.text = "on" if bench.power_led() else "off"
	_refresh_effort()
	var led_mat := _mat(Color(0.25, 0.02, 0.02))
	if bench.power_led():
		led_mat.emission_enabled = true
		led_mat.emission = Color(1, 0.1, 0.05)
		led_mat.emission_energy_multiplier = 3.0
	if power_led:
		power_led.material_override = led_mat
	var m: StandardMaterial3D = tv_screen.material_override
	tv_label.text = ""
	m.albedo_texture = null
	match screen:
		"emulated":
			m.albedo_color = Color.WHITE
			_update_tv_picture()
			m.albedo_texture = tv_texture
		"off":
			m.albedo_color = Color(0.05, 0.06, 0.05)
		"black":
			m.albedo_color = Color.BLACK
		"ready":
			m.albedo_color = Color("3e31a2")
			tv_label.text = "    **** COMMODORE 64 BASIC V2 ****\n\n 64K RAM SYSTEM  38911 BASIC BYTES FREE\n\nREADY.\n█"
			tv_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			_fit_tv_label()
		"garbage":
			m.albedo_color = Color("3e31a2")
			tv_label.text = "@#%&*!?▒▓░@#%&\n*!?▒▓░@#%&*!?▒\n▓░@#%&*!?▒▓░@#"
			_fit_tv_label()
		"no_signal":
			m.albedo_color = Color(0.5, 0.5, 0.5)


## Scale the TV text so it fills the picture area inside the border, like the
## C64's 40x25 text window, without spilling over the screen edge.
func _fit_tv_label() -> void:
	var font: Font = tv_label.font if tv_label.font else ThemeDB.fallback_font
	var px := font.get_multiline_string_size(tv_label.text, tv_label.horizontal_alignment,
		-1, tv_label.font_size)
	var screen: Vector2 = (tv_screen.mesh as QuadMesh).size * TV_TEXT_AREA
	tv_label.pixel_size = minf(screen.x / px.x, screen.y / px.y)
	# Left-aligned text starts at the node; shift it so the block is centred
	# across and starts at the top of the text window, as on a real C64.
	var spare_y := screen.y / tv_label.pixel_size - px.y
	var left := tv_label.horizontal_alignment == HORIZONTAL_ALIGNMENT_LEFT
	tv_label.offset = Vector2(-px.x / 2 if left else 0.0, spare_y / 2)


## Size of the label in metres, for tests.
func tv_label_size() -> Vector2:
	var font: Font = tv_label.font if tv_label.font else ThemeDB.fallback_font
	return font.get_multiline_string_size(tv_label.text, tv_label.horizontal_alignment,
		-1, tv_label.font_size) * tv_label.pixel_size


func _refresh_effort() -> void:
	var e: Dictionary = bench.effort()
	if e.is_empty():
		return
	ui.effort_bar.max_value = e.budget
	ui.effort_bar.value = mini(e.spent, e.budget)
	var over: bool = e.remaining < 0
	var fill := StyleBoxFlat.new()
	var ratio := float(e.spent) / float(e.budget)
	fill.bg_color = Color("70c050") if ratio <= 0.6 else (Color("e0a040") if not over else Color("e05040"))
	ui.effort_bar.add_theme_stylebox_override("fill", fill)
	if over:
		ui.effort.text = "Effort: %d / %d points   (%d over budget)" % [e.spent, e.budget, -e.remaining]
	else:
		ui.effort.text = "Effort: %d / %d points   (%d left)" % [e.spent, e.budget, e.remaining]
	var lines: Array[String] = []
	var log: Array = bench.effort_log()
	for i in range(log.size() - 1, maxi(-1, log.size() - 9), -1):
		lines.append("%3d  %s" % [log[i].cost, log[i].action])
	ui.worklog.text = "\n".join(lines)


## Copy the emulated picture from the core onto the TV.
func _update_tv_picture() -> void:
	var size: Vector2i = RepairBench.frame_size()
	var data: PackedByteArray = bench.frame_rgba()
	if data.size() != size.x * size.y * 4:
		return
	var img := Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, data)
	if tv_texture == null or tv_texture.get_size() != Vector2(size):
		tv_texture = ImageTexture.create_from_image(img)
	else:
		tv_texture.update(img)


func _process(delta: float) -> void:
	_pan_keys(delta)
	if bench and bench.screen() == "emulated":
		# Run the 6510 in real time, at most a few frames per redraw.
		_emu_t += delta
		var n := 0
		while _emu_t >= EMU_FRAME and n < 4:
			bench.run_frame()
			_emu_t -= EMU_FRAME
			n += 1
		_emu_t = minf(_emu_t, EMU_FRAME)
		if n > 0:
			_update_tv_picture()
			tv_screen.material_override.albedo_texture = tv_texture
	if bench and bench.screen() == "no_signal":
		_noise_t += delta
		if _noise_t > 0.05:
			_noise_t = 0.0
			var g := randf_range(0.3, 0.7)
			tv_screen.material_override.albedo_color = Color(g, g, g)


# ---------------------------------------------------------------- input ----

func _unhandled_input(event: InputEvent) -> void:
	# The left panel lets wheel events through when it has nothing to scroll;
	# nothing over it may move the camera or pick parts behind it.
	if event is InputEventMouse and _over_panel(event.position):
		return
	if event is InputEventMouseMotion:
		var pan: bool = event.button_mask & MOUSE_BUTTON_MASK_MIDDLE or (
			event.button_mask & MOUSE_BUTTON_MASK_RIGHT and event.shift_pressed)
		if pan:
			_pan(Vector2(-event.relative.x, event.relative.y) * cam_dist * 0.0015)
		elif event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
			cam_yaw -= event.relative.x * 0.005
			cam_pitch = clampf(cam_pitch - event.relative.y * 0.005, -1.45, -0.2)
			_update_camera()
	elif event is InputEventMouseButton and event.pressed:
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				cam_dist = maxf(0.15, cam_dist * 0.9)
				_update_camera()
			MOUSE_BUTTON_WHEEL_DOWN:
				cam_dist = minf(1.5, cam_dist * 1.1)
				_update_camera()
			MOUSE_BUTTON_LEFT:
				_pick(event.position)
	elif event is InputEventKey and event.pressed and event.keycode == KEY_HOME:
		cam_target = CAM_TARGET_HOME
		_update_camera()


func _over_panel(pos: Vector2) -> bool:
	return ui.has("panel") and ui.panel.visible and ui.panel.get_global_rect().has_point(pos)


## Slide the camera over the table: x = to the right, y = away from the viewer
## (in screen terms), in metres.
func _pan(d: Vector2) -> void:
	var right := camera.global_basis.x
	right.y = 0
	var fwd := -camera.global_basis.z
	fwd.y = 0
	if fwd.length() < 0.01:
		fwd = -camera.global_basis.y  # looking straight down
		fwd.y = 0
	cam_target += right.normalized() * d.x - fwd.normalized() * d.y
	cam_target.x = clampf(cam_target.x, -0.6, 0.6)
	cam_target.z = clampf(cam_target.z, -0.6, 0.4)
	_update_camera()


## WASD panning, held keys; ignored while a text field has focus.
func _pan_keys(delta: float) -> void:
	if get_viewport().gui_get_focus_owner() is LineEdit:
		return
	var d := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_A): d.x -= 1
	if Input.is_physical_key_pressed(KEY_D): d.x += 1
	if Input.is_physical_key_pressed(KEY_W): d.y += 1
	if Input.is_physical_key_pressed(KEY_S): d.y -= 1
	if d != Vector2.ZERO:
		_pan(d.normalized() * cam_dist * PAN_KEY_SPEED * delta)


func _pick(screen_pos: Vector2) -> void:
	var from := camera.project_ray_origin(screen_pos)
	var to := from + camera.project_ray_normal(screen_pos) * 5.0
	var hit := get_world_3d().direct_space_state.intersect_ray(
		PhysicsRayQueryParameters3D.create(from, to))
	if hit and hit.collider.has_meta("designator"):
		_select(hit.collider.get_meta("designator"))
