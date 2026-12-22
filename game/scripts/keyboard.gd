extends RefCounted
## The C64C's keyboard in 3D (issue #10), drawn from code: a frame and 66 keys
## that go down one by one. Every key has a collider with the metas
## "designator" and "key" ([column, row] in the matrix, RESTORE = [-1, -1]).
## Preloaded, not class_name (see main.gd). Sizes in metres; the frame of the
## part's place node: centre of the keyboard, x right, z towards the player.

const C64Keys = preload("res://scripts/c64_keys.gd")
const Probes = preload("res://scripts/probes.gd")
const PITCH := 0.019
const TRAVEL := 0.0035
const KEY_TOP := 0.0215  # top of a key over the table
const CAP := Color(0.5, 0.485, 0.43)
const CAP_F := Color(0.34, 0.335, 0.31)
const FRAME := Color(0.05, 0.05, 0.05)
const RESTORE := [-1, -1]
const SHIFT_L := [1, 7]
## Rows from the back: [legend, width in keys, matrix position (null = by the
## character)]; a leading number is a gap.
const LAYOUT := [
	[["←", 1, [7, 1]], ["1"], ["2"], ["3"], ["4"], ["5"], ["6"], ["7"], ["8"], ["9"], ["0"], ["+"], ["-"], ["£"],
		["CLR\nHOME", 1, [6, 3]], ["INST\nDEL", 1, [0, 0]]],
	[["CTRL", 1.5, [7, 2]], ["Q"], ["W"], ["E"], ["R"], ["T"], ["Y"], ["U"], ["I"], ["O"], ["P"], ["@"], ["*"],
		["↑", 1, [6, 6]], ["RESTORE", 1.5, RESTORE]],
	[["RUN\nSTOP", 1, [7, 7]], ["SHIFT\nLOCK", 1, SHIFT_L], ["A"], ["S"], ["D"], ["F"], ["G"], ["H"], ["J"], ["K"], ["L"],
		[":"], [";"], ["="], ["RETURN", 2, [0, 1]]],
	[["C=", 1, [7, 5]], ["SHIFT", 1.5, SHIFT_L], ["Z"], ["X"], ["C"], ["V"], ["B"], ["N"], ["M"], [","], ["."], ["/"],
		["SHIFT", 1.5, [6, 4]], ["CRSR\n↑↓", 1, [0, 7]], ["CRSR\n←→", 1, [0, 2]]],
	[[3.0], ["", 9, [7, 4]]],
]
const F_KEYS := [["f1", [0, 4]], ["f3", [0, 5]], ["f5", [0, 6]], ["f7", [0, 3]]]
const F_LEFT := 16.6  # in keys from the left edge
const F_WIDTH := 1.5
## Under SHIFT on the same key.
const SHIFTED := {"1": "!", "2": "\"", "3": "#", "4": "$", "5": "%", "6": "&", "7": "'", "8": "(", "9": ")",
	",": "<", ".": ">", "/": "?", ":": "[", ";": "]", "↑": "π"}
## Keys that stay down on a click until the next key.
const HOLD := [SHIFT_L, [6, 4], [7, 2], [7, 5]]


## {body, height, pick} like connectors.gd, and keys: "column,row" -> the
## nodes that go down together (SHIFT and SHIFT LOCK).
static func build(designator: String, size: Vector2, drop: float) -> Dictionary:
	var body := MeshInstance3D.new()
	var frame := BoxMesh.new()
	frame.size = Vector3(size.x, 0.009, size.y)
	body.mesh = frame
	body.position.y = 0.0055 - drop
	body.material_override = _mat(FRAME)
	var keys := {}
	var wide := (F_LEFT + F_WIDTH) * PITCH
	var left := -wide / 2.0
	var back := -2.0 * PITCH
	for r in LAYOUT.size():
		var x := 0.0
		for k in LAYOUT[r]:
			if k[0] is float:
				x += k[0]
				continue
			var w: float = k[1] if k.size() > 1 else 1.0
			var at: Array = k[2] if k.size() > 2 else C64Keys._find(k[0])
			_key(body, keys, designator, k[0], w, at, Vector3(left + (x + w / 2.0) * PITCH, 0, back + r * PITCH), CAP)
			x += w
	for i in F_KEYS.size():
		_key(body, keys, designator, F_KEYS[i][0], F_WIDTH, F_KEYS[i][1],
			Vector3(left + (F_LEFT + F_WIDTH / 2.0) * PITCH, 0, back + i * PITCH), CAP_F)
	var h := 0.01
	return {"body": body, "height": h, "keys": keys,
		"pick": AABB(Vector3(-size.x / 2.0, -drop, -size.y / 2.0), Vector3(size.x, h, size.y))}


static func press(keys: Dictionary, column: int, row: int, down: bool) -> void:
	for key: Node3D in keys.get("%d,%d" % [column, row], []):
		key.position.y = key.get_meta("rest") - (TRAVEL if down else 0.0)


## The 20-wire cable from the back of the keyboard to the plug on CN1, both in
## world coordinates; `across` = direction of the row of pins.
static func cable(from: Vector3, plug: Vector3, across: Vector3) -> Node3D:
	var root := Node3D.new()
	var colors := [Color(0.25, 0.12, 0.05), Color(0.5, 0.03, 0.02), Color(0.6, 0.22, 0.02), Color(0.6, 0.5, 0.03),
		Color(0.05, 0.3, 0.08), Color(0.03, 0.1, 0.45), Color(0.25, 0.05, 0.35), Color(0.3, 0.3, 0.3)]
	for i in 16:
		var s := (i - 7.5)
		var a := from + Vector3(s * 0.0016, 0, 0)
		var d := plug + across * s * 0.0029
		var wire := MeshInstance3D.new()
		wire.mesh = Probes.tube(a, a + Vector3(0, 0.05, -0.03), d + Vector3(0, 0.085, 0.01), d, 0.0007)
		wire.material_override = _mat(colors[i % 8])
		root.add_child(wire)
	var strip := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = Vector3(0.0062, 0.011, 0.0505)
	strip.mesh = b
	strip.position = plug - Vector3(0, 0.003, 0)
	strip.material_override = _mat(Color(0.45, 0.43, 0.38))
	root.add_child(strip)
	return root


static func _key(body: Node3D, keys: Dictionary, designator: String, legend: String, w: float, at: Array,
		pos: Vector3, color: Color) -> void:
	var key := StaticBody3D.new()
	key.set_meta("designator", designator)
	key.set_meta("key", at)
	key.set_meta("lock", legend.ends_with("LOCK"))
	var top := KEY_TOP - 0.0055  # in the frame of the body
	key.position = Vector3(pos.x, top, pos.z)
	key.set_meta("rest", key.position.y)
	var size := Vector2(w * PITCH - 0.0008, PITCH - 0.0008)
	var cap := MeshInstance3D.new()
	cap.mesh = _cap(size, 0.0105)
	cap.material_override = _mat(color)
	key.add_child(cap)
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(size.x, 0.0105, size.y)
	shape.shape = bs
	shape.position.y = -0.00525
	key.add_child(shape)
	if legend != "":
		var small := legend.length() > 2
		_legend(key, legend, 0.00006 if small else 0.0001,
			Vector3(0, 0.0002, 0.0016 if SHIFTED.has(legend) else 0.0))
		if SHIFTED.has(legend):
			_legend(key, SHIFTED[legend], 0.00007, Vector3(0, 0.0002, -0.0036))
	body.add_child(key)
	var id := "%d,%d" % [at[0], at[1]]
	if not keys.has(id):
		keys[id] = []
	keys[id].append(key)


static func _legend(key: Node3D, text: String, pixel: float, at: Vector3) -> void:
	var l := Label3D.new()
	l.text = text
	l.font_size = 64
	l.pixel_size = pixel
	l.outline_size = 0
	l.line_spacing = -14.0
	l.modulate = Color(0.06, 0.055, 0.05)
	l.rotation.x = -PI / 2.0
	l.position = at
	key.add_child(l)


## A key cap: narrower at the top, its top at y = 0.
static func _cap(size: Vector2, h: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var b := size / 2.0
	var t := b - Vector2(0.0024, 0.0022)
	var low := [Vector3(-b.x, -h, -b.y), Vector3(b.x, -h, -b.y), Vector3(b.x, -h, b.y), Vector3(-b.x, -h, b.y)]
	var top := [Vector3(-t.x, 0, -t.y), Vector3(t.x, 0, -t.y), Vector3(t.x, 0, t.y), Vector3(-t.x, 0, t.y)]
	var faces := [top]
	for i in 4:
		faces.append([low[i], low[(i + 1) % 4], top[(i + 1) % 4], top[i]])
	for f in faces:
		var n: Vector3 = (f[1] - f[0]).cross(f[2] - f[0]).normalized()
		var order := [0, 1, 2, 0, 2, 3]
		if n.dot(f[0] + f[2] + Vector3(0, h * 1.5, 0)) < 0.0:
			n = -n
		else:
			order.reverse()  # front faces run clockwise
		for i in order:
			st.set_normal(n)
			st.add_vertex(f[i])
	return st.commit()


static func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.6
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m
