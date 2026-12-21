extends RefCounted
## 3D bodies of the board's connectors, the RF modulator, the power switch
## (issue #89) and the glass fuse (#91). Drawn from code: footprints come from the board data, heights
## and shapes are estimates after photos of the 250469. Everything is in the
## frame of the part's place node: origin = centre of its rectangle on the top
## face of the board, x right, z towards the player, so the ports face -z
## (rear) or +x (right side).
## Preloaded, not class_name (see main.gd).

const BLACK := Color(0.06, 0.06, 0.065)
const HOLE := Color(0.015, 0.015, 0.015)
const STEEL := Color(0.5, 0.51, 0.5)
const PIN := Color(0.8, 0.78, 0.7)
const GOLD := Color(0.83, 0.66, 0.28)

## Pin positions on the face of a DIN socket, degrees from straight up, on a
## 7 mm circle; an extra pin in the middle where `middle` says so.
const DIN := {
	"CN4": {"angles": [-120, -60, 0, 60, 120], "middle": true},
	"CN5": {"angles": [-129, -86, -43, 0, 43, 86, 129], "middle": true},
	"CN7": {"angles": [-135, -90, -45, 0, 45, 90, 135], "middle": false},
}


static func handles(d: String) -> bool:
	return d.begins_with("CN") or d == "M1" or d == "SW1" or d == "F1"


## The model of part d with footprint size sz (mm); pads = pad positions (mm)
## relative to the centre of the part. Returns {body, height, pick}: the body
## (a BoxMesh instance, details as children), the total height and the box a
## click hits (AABB), both in metres. The fuse adds {clips, loose_rest}: its
## holders, which stay on the board, and how high its axis lies on a table.
static func build(d: String, sz: Vector2, pads: Array, mm: float) -> Dictionary:
	match d:
		"CN1", "CN10":
			return _header(sz, pads, mm)
		"CN2", "CN3":
			return _edge(sz, mm)
		"CN4", "CN5":
			return _din(d, sz, mm, Vector3(0, 0, -1))
		"CN7":
			return _din(d, sz, mm, Vector3(1, 0, 0))
		"CN6":
			return _expansion(sz, pads, mm)
		"CN8", "CN9":
			return _dsub(sz, mm)
		"M1":
			return _modulator(sz, mm)
		"SW1":
			return _switch(sz, mm)
		"F1":
			return _fuse(sz, mm)
	return _result(_block(Vector3(sz.x, 8, sz.y), Vector3(0, 4, 0), BLACK, mm), 8, sz, mm)


static func _result(body: MeshInstance3D, height: float, sz: Vector2, mm: float) -> Dictionary:
	return {"body": body, "height": height * mm,
		"pick": AABB(Vector3(-sz.x / 2.0, 0, -sz.y / 2.0) * mm, Vector3(sz.x, height, sz.y) * mm)}


## Straight pins in a black strip, one per pad.
static func _header(sz: Vector2, pads: Array, mm: float) -> Dictionary:
	var body := _block(Vector3(minf(sz.x, sz.y) if sz.x < sz.y else sz.x, 2.5,
		sz.y if sz.x < sz.y else minf(sz.x, sz.y)), Vector3(0, 1.25, 0), BLACK, mm)
	for p in pads:
		_part(body, _box(Vector3(0.64, 8.5, 0.64)), Vector3(p.x, 4.25, p.y), PIN, mm, true)
	return _result(body, 8.5, sz, mm)


## Contacts on the board edge: the copper is part of the board, so the body is
## only a see-through box that lights up under the mouse and when selected.
static func _edge(sz: Vector2, mm: float) -> Dictionary:
	var body := _block(Vector3(sz.x, 0.2, sz.y), Vector3(0, 0.1, 0), Color(1, 1, 1, 0), mm)
	body.material_override.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	body.material_override.set_meta("ghost", true)
	return _result(body, 0.4, sz, mm)


## A DIN socket, opening towards `face`.
static func _din(d: String, sz: Vector2, mm: float, face: Vector3) -> Dictionary:
	var h := 19.0
	var body := _block(Vector3(sz.x, h, sz.y), Vector3(0, h / 2.0, 0), BLACK, mm)
	var depth := absf(face.x) * sz.x + absf(face.z) * sz.y
	var c := Vector3(0, h / 2.0, 0) + face * depth / 2.0
	var across := Vector3.UP.cross(face)
	_part(body, _disc(8.6, 1.0), c, STEEL, mm, true, face)
	_part(body, _disc(7.4, 1.1), c, BLACK, mm, false, face)
	var spots: Array[Vector3] = []
	for a in DIN[d].angles:
		spots.append(c + (across * sin(deg_to_rad(a)) + Vector3.UP * cos(deg_to_rad(a))) * 3.5)
	if DIN[d].middle:
		spots.append(c)
	for s in spots:
		_part(body, _disc(0.8, 1.2), s, STEEL, mm, true, face)
	# The key at the bottom of the opening.
	_part(body, _box(Vector3(2.4, 1.6, 2.4)), c - Vector3(0, 6.8, 0) - face * 0.55, STEEL, mm, true)
	if face.z != 0.0:
		# Shield spring over the front edge of the serial and A/V sockets.
		_part(body, _box(Vector3(sz.x - 2.0, 0.4, 5.0)), Vector3(0, h + 0.2, -depth / 2.0 + 2.5), STEEL, mm, true)
	return _result(body, h, sz, mm)


## Cartridge slot: the black edge connector on the board's rear edge, its two
## rows of legs bent down into the board, and the steel shield over it.
static func _expansion(sz: Vector2, pads: Array, mm: float) -> Dictionary:
	var h := 15.0
	var body := _block(Vector3(sz.x, h, sz.y), Vector3(0, h / 2.0, 0), BLACK, mm)
	var rear := -sz.y / 2.0
	var front := sz.y / 2.0
	_part(body, _box(Vector3(57.0, 3.0, 0.4)), Vector3(0, 8.0, rear), HOLE, mm)
	for i in 22:
		for y in [6.8, 9.2]:
			_part(body, _box(Vector3(1.2, 0.5, 0.5)), Vector3((i - 10.5) * 2.54, y, rear), GOLD, mm, true)
	var near := INF
	for p in pads:
		near = minf(near, p.y)
	for p in pads:
		# The row further from the slot leaves the connector higher up.
		var y := 4.0 if p.y < near + 1.0 else 8.0
		_part(body, _box(Vector3(0.6, 0.6, p.y - front)), Vector3(p.x, y, (p.y + front) / 2.0), PIN, mm, true)
		_part(body, _box(Vector3(0.6, y, 0.6)), Vector3(p.x, y / 2.0, p.y), PIN, mm, true)
	# Shield: 79 mm wide between the mounting tabs of the replica, open at the
	# rear for the cartridge and at the front below for the legs.
	var w := 79.0
	var top := 21.0
	var z0 := rear - 13.0
	var z1 := front + 0.8
	var zc := (z0 + z1) / 2.0
	_part(body, _box(Vector3(w, 0.6, z1 - z0)), Vector3(0, top, zc), STEEL, mm, true)
	for s in [-1.0, 1.0]:
		_part(body, _box(Vector3(0.6, top, z1 - z0)), Vector3(s * (w - 0.6) / 2.0, top / 2.0, zc), STEEL, mm, true)
	_part(body, _box(Vector3(w, 10.0, 0.6)), Vector3(0, top - 5.0, z1), STEEL, mm, true)
	return {"body": body, "height": (top + 0.3) * mm,
		"pick": AABB(Vector3(-w / 2.0, 0, z0) * mm, Vector3(w, top, z1 - z0) * mm)}


## Control port: 9-pin male D-sub in black plastic, facing right.
static func _dsub(sz: Vector2, mm: float) -> Dictionary:
	var h := 12.6
	var back := 4.5  # the legs leave the housing on this side
	var depth := sz.x - back
	var body := _block(Vector3(depth, h, sz.y - 10.0), Vector3(back / 2.0, h / 2.0, 0), BLACK, mm)
	var x := sz.x / 2.0
	_part(body, _box(Vector3(1.2, h, sz.y + 1.0)), Vector3(x, h / 2.0, 0), BLACK, mm)
	# The D: wider at the top, five pins above four.
	var shell: Array = [[8.6, 4.2], [7.6, -4.2]]
	for part in [[0.0, 6.0, BLACK.lightened(0.08)], [1.0, 6.1, HOLE]]:
		var inset: float = part[0]
		var poly := PackedVector2Array([
			Vector2(-shell[0][0] + inset, shell[0][1] - inset), Vector2(shell[0][0] - inset, shell[0][1] - inset),
			Vector2(shell[1][0] - inset, shell[1][1] + inset), Vector2(-shell[1][0] + inset, shell[1][1] + inset)])
		_part(body, _prism(poly, part[1]), Vector3(x + 0.6, h / 2.0, 0), part[2], mm)
	for i in 9:
		var upper := i < 5
		var z := (2 - i) * 2.77 if upper else (1.5 - (i - 5)) * 2.77
		_part(body, _disc(0.5, 7.5), Vector3(x + 3.6, h / 2.0 + (1.42 if upper else -1.42), z), PIN, mm, true, Vector3.RIGHT)
	for s in [-1.0, 1.0]:
		_part(body, _disc(1.8, 1.4), Vector3(x, h / 2.0, s * 12.5), STEEL, mm, true, Vector3.RIGHT)
	return _result(body, h, sz, mm)


## The steel can of the RF modulator with the TV socket at the rear.
static func _modulator(sz: Vector2, mm: float) -> Dictionary:
	var h := 19.0
	var body := _block(Vector3(sz.x, h, sz.y), Vector3(0, h / 2.0, 0), STEEL, mm)
	body.material_override.metallic = 0.55
	body.material_override.roughness = 0.5
	# The lid's folded rim.
	for s in [-1.0, 1.0]:
		_part(body, _box(Vector3(0.5, 5.0, sz.y - 4.0)), Vector3(s * sz.x / 2.0, h - 2.5, 0), STEEL.darkened(0.1), mm, true)
	_part(body, _box(Vector3(sz.x - 4.0, 5.0, 0.5)), Vector3(0, h - 2.5, sz.y / 2.0), STEEL.darkened(0.1), mm, true)
	# Trimmer openings in the lid.
	_part(body, _disc(1.8, 0.2), Vector3(-16.0, h, -5.0), HOLE, mm, false, Vector3.UP)
	_part(body, _box(Vector3(7.0, 0.2, 5.0)), Vector3(19.0, h, -10.0), HOLE, mm)
	var jack := Vector3(-13.0, h / 2.0, -sz.y / 2.0)
	_part(body, _disc(6.0, 1.0), jack, STEEL, mm, true, Vector3.FORWARD)
	_part(body, _disc(4.1, 9.0), jack + Vector3(0, 0, -4.5), STEEL, mm, true, Vector3.FORWARD)
	_part(body, _disc(3.2, 9.1), jack + Vector3(0, 0, -4.5), BLACK, mm, false, Vector3.FORWARD)
	_part(body, _disc(1.6, 9.2), jack + Vector3(0, 0, -4.5), STEEL, mm, true, Vector3.FORWARD)
	return _result(body, h, sz, mm)


## Rocker switch on the right edge, its legs bent down behind it.
static func _switch(sz: Vector2, mm: float) -> Dictionary:
	var h := 10.0
	var bw := 11.0
	var x := sz.x / 2.0 - 4.0 - bw / 2.0
	var body := _block(Vector3(bw, h, sz.y), Vector3(x, h / 2.0, 0), Color(0.08, 0.16, 0.5), mm)
	_part(body, _box(Vector3(4.0, h + 2.0, sz.y + 1.0)), Vector3(x + bw / 2.0 + 2.0, h / 2.0, 0), BLACK, mm)
	_part(body, _box(Vector3(3.0, h * 0.7, sz.y * 0.6)), Vector3(x + bw / 2.0 + 4.5, h / 2.0, 0), BLACK.lightened(0.12), mm)
	var from := x - bw / 2.0
	for z in [-2.6, 2.6]:
		for i in 3:
			var y := 2.5 + i * 2.5
			var to := from - 2.0 - i * 3.0
			_part(body, _box(Vector3(from - to, 0.6, 1.0)), Vector3((from + to) / 2.0, y, z), PIN, mm, true)
			_part(body, _box(Vector3(0.6, y, 1.0)), Vector3(to, y / 2.0, z), PIN, mm, true)
	return _result(body, h + 1.0, sz, mm)


## Glass fuse 6.3 x 32 mm along z, in two clips.
static func _fuse(sz: Vector2, mm: float) -> Dictionary:
	var axis := 5.2  # height of its axis over the board
	var turn := Basis(Quaternion(Vector3.UP, Vector3.BACK))
	var st := SurfaceTool.new()
	st.append_from(_disc(3.0 * mm, 31.0 * mm), 0, Transform3D(turn, Vector3.ZERO))
	var body := MeshInstance3D.new()
	body.mesh = st.commit()
	body.position = Vector3(0, axis, 0) * mm
	var glass := _material(Color(0.8, 0.92, 0.95, 0.28), false)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.cull_mode = BaseMaterial3D.CULL_BACK
	glass.roughness = 0.08
	body.material_override = glass
	for s in [-1.0, 1.0]:
		_part(body, _disc(3.2, 6.0), Vector3(0, axis, s * 13.0), STEEL, mm, true, Vector3.BACK)
		# What is left of a blown wire: a stub at each end.
		_part(body, _disc(0.16, 4.5), Vector3(0, axis - 0.2, s * 8.0), PIN, mm, true, Vector3(0, 0.25 * s, 1.0).normalized())
		body.get_child(-1).add_to_group("blown")
	_part(body, _disc(0.16, 20.0), Vector3(0, axis, 0), PIN, mm, true, Vector3.BACK)
	body.get_child(-1).add_to_group("whole")
	# Metal vapour on the inside of the glass.
	var soot: CylinderMesh = _disc(2.8, 9.0)
	soot.cap_top = false
	soot.cap_bottom = false
	_part(body, soot, Vector3(0, axis, 0), Color(0.05, 0.04, 0.03, 0.45), mm, false, Vector3.BACK)
	body.get_child(-1).material_override.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	body.get_child(-1).add_to_group("blown")
	show_blown(body, false)

	var clips := MeshInstance3D.new()
	for s in [-1.0, 1.0]:
		_part(clips, _box(Vector3(6.6, 0.5, 6.0)), Vector3(0, 1.4, s * 13.0), STEEL, mm, true)
		_part(clips, _box(Vector3(1.0, 1.4, 5.0)), Vector3(0, 0.7, s * 13.0), STEEL, mm, true)
		for x in [-1.0, 1.0]:
			_part(clips, _box(Vector3(0.4, 6.0, 5.0)), Vector3(x * 3.4, 4.4, s * 13.0), STEEL, mm, true)
	var r := _result(body, 8.5, sz, mm)
	r.clips = clips
	r.loose_rest = 3.2 * mm
	return r


## Show the wire of a fuse body whole or blown.
static func show_blown(body: Node, blown: bool) -> void:
	for c in body.get_children():
		if c.is_in_group("blown"):
			c.visible = blown
		elif c.is_in_group("whole"):
			c.visible = not blown


# ------------------------------------------------------------ helpers ----
# Sizes and positions in mm; mm scales them to the scene.

static func _box(size: Vector3) -> Mesh:
	var m := BoxMesh.new()
	m.size = size
	return m


static func _disc(radius: float, height: float) -> CylinderMesh:
	var m := CylinderMesh.new()
	m.top_radius = radius
	m.bottom_radius = radius
	m.height = height
	m.radial_segments = 24
	m.rings = 1
	return m


## A convex outline (z right, y up, clockwise from top left) pushed out along
## +x by depth.
static func _prism(poly: PackedVector2Array, depth: float) -> Mesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var at := func(i: int, x: float) -> Vector3: return Vector3(x, poly[i].y, poly[i].x)
	var n := poly.size()
	for i in range(1, n - 1):
		for k in [0, i, i + 1]:
			st.set_normal(Vector3.RIGHT)
			st.add_vertex(at.call(k, depth))
	for i in n:
		var j := (i + 1) % n
		var e := poly[j] - poly[i]
		var out := Vector3(0, e.x, -e.y).normalized()
		for v in [at.call(i, 0.0), at.call(j, 0.0), at.call(j, depth), at.call(i, 0.0), at.call(j, depth), at.call(i, depth)]:
			st.set_normal(out)
			st.add_vertex(v)
	return st.commit()


static func _material(color: Color, metal: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.4 if metal else 0.7
	m.metallic = 0.6 if metal else 0.0
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


## The main body: a real-size BoxMesh (the camera's focus reads its size).
static func _block(size: Vector3, pos: Vector3, color: Color, mm: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = _box(size * mm)
	mi.position = pos * mm
	mi.material_override = _material(color, false)
	return mi


## A detail on the body, placed in the frame of the part's place node; discs
## turn their axis to `axis`.
static func _part(body: MeshInstance3D, mesh: Mesh, pos: Vector3, color: Color, mm: float,
		metal := false, axis := Vector3.UP) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _material(color, metal)
	var turn := Basis.IDENTITY
	if absf(axis.y) < 0.5:
		turn = Basis(Quaternion(Vector3.UP, axis))
	mi.transform = Transform3D(turn.scaled(Vector3.ONE * mm), pos * mm - body.position)
	body.add_child(mi)
