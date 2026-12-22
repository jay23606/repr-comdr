extends RefCounted
## The flat C64C case (issue #10) around the short board: a lower and an upper
## shell, drawn from code; outline after the real one's outer size, details
## estimated. Preloaded, not class_name (see main.gd). Metres; the origin is
## under the centre of the board on the table, z towards the player.

const X := 0.2025  # half the width
const BACK := -0.0735
const FRONT := 0.145
const SPLIT := 0.0205  # height where the shells meet
const TOP := 0.062
const LIP := 0.030  # height of the front edge
const KNEE := 0.008  # the top slopes down from here
const PORTS := 0.028  # the rear and right-hand ports show below this
const PORTS_TO := 0.052  # the right-hand ones reach this far forward
const WELL := Rect2(-0.1735, 0.0215, 0.347, 0.102)  # opening for the keys
const T := 0.002
const COLOR := Color(0.4, 0.375, 0.31)
const LED := Vector3(0.186, 0.0, 0.0145)


## Height of the outer surface at depth z.
static func surface(z: float) -> float:
	return TOP if z <= KNEE else TOP - (z - KNEE) * (TOP - LIP) / (FRONT - KNEE)


## Where the keyboard's place node sits in the case; `key_top` = height of the
## key tops in its frame.
static func keyboard_at(key_top: float) -> Transform3D:
	var tilt := atan2(TOP - LIP, FRONT - KNEE)
	var basis := Basis(Vector3.RIGHT, tilt)
	var z := WELL.get_center().y
	return Transform3D(basis, Vector3(0, surface(z), z) + basis.y * (0.006 - key_top))


static func lower() -> Node3D:
	var root := Node3D.new()
	var depth := FRONT - BACK
	var mid := (FRONT + BACK) / 2.0
	_box(root, Vector3(2.0 * X, 0.0016, depth), Vector3(0, 0.0009, mid))
	_box(root, Vector3(T, SPLIT, depth), Vector3(-X + T / 2.0, SPLIT / 2.0, mid))
	_box(root, Vector3(2.0 * X, SPLIT, T), Vector3(0, SPLIT / 2.0, FRONT - T / 2.0))
	_box(root, Vector3(2.0 * X, 0.005, T), Vector3(0, 0.0025, BACK + T / 2.0))
	_box(root, Vector3(T, SPLIT, FRONT - PORTS_TO), Vector3(X - T / 2.0, SPLIT / 2.0, (FRONT + PORTS_TO) / 2.0))
	_box(root, Vector3(T, 0.005, PORTS_TO - BACK), Vector3(X - T / 2.0, 0.0025, (PORTS_TO + BACK) / 2.0))
	_pick(root, Vector3(2.0 * X, 0.004, depth), Transform3D(Basis.IDENTITY, Vector3(0, 0.001, mid)))
	return root


static func upper() -> Node3D:
	var root := Node3D.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var w := WELL
	# The top around the keys, seen from above.
	for r in [Rect2(-X, BACK, 2.0 * X, KNEE - BACK), Rect2(-X, KNEE, 2.0 * X, w.position.y - KNEE),
			Rect2(-X, w.end.y, 2.0 * X, FRONT - w.end.y), Rect2(-X, w.position.y, w.position.x + X, w.size.y),
			Rect2(w.end.x, w.position.y, X - w.end.x, w.size.y)]:
		_quad(st, _on_top(r.position.x, r.position.y), _on_top(r.end.x, r.position.y),
			_on_top(r.end.x, r.end.y), _on_top(r.position.x, r.end.y))
	# The well's edges.
	var c := [w.position, Vector2(w.end.x, w.position.y), w.end, Vector2(w.position.x, w.end.y)]
	for i in 4:
		var a := _on_top(c[i].x, c[i].y)
		var b := _on_top(c[(i + 1) % 4].x, c[(i + 1) % 4].y)
		_quad(st, a, b, b - Vector3(0, 0.007, 0), a - Vector3(0, 0.007, 0))
	# Front, rear, left; the right side leaves the ports free.
	_quad(st, Vector3(-X, SPLIT, FRONT), Vector3(X, SPLIT, FRONT), _on_top(X, FRONT), _on_top(-X, FRONT))
	_quad(st, Vector3(-X, PORTS, BACK), Vector3(X, PORTS, BACK), _on_top(X, BACK), _on_top(-X, BACK))
	_side(st, -X, SPLIT)
	_side(st, X, PORTS)
	var shell := MeshInstance3D.new()
	shell.mesh = st.commit()
	shell.material_override = _mat(COLOR)
	root.add_child(shell)
	# Vents behind the keys, the badge, the window of the power light.
	for i in 24:
		_box(root, Vector3(0.0032, 0.0004, 0.034), Vector3(-0.092 + i * 0.008, TOP + 0.0001, -0.042), Color(0.03, 0.03, 0.03))
	var badge := Label3D.new()
	badge.text = "64"
	badge.font_size = 64
	badge.pixel_size = 0.00016
	badge.outline_size = 0
	badge.modulate = Color(0.1, 0.1, 0.12)
	badge.rotation.x = -PI / 2.0
	badge.position = Vector3(-0.18, TOP + 0.0003, -0.002)
	root.add_child(badge)
	_pick(root, Vector3(2.0 * X, TOP - SPLIT, w.position.y - BACK),
		Transform3D(Basis.IDENTITY, Vector3(0, (TOP + SPLIT) / 2.0, (w.position.y + BACK) / 2.0)))
	var slope := keyboard_at(0.0)
	_pick(root, Vector3(2.0 * X, 0.006, FRONT - w.position.y),
		Transform3D(slope.basis, slope.origin + slope.basis * Vector3(0, -0.018, 0.0115)))
	return root


## The three screws from the bottom, on the table.
static func screws() -> Node3D:
	var root := Node3D.new()
	for at in [Vector2(0, 0), Vector2(0.011, 0.006), Vector2(0.003, 0.014)]:
		var head := CylinderMesh.new()
		head.top_radius = 0.0032
		head.bottom_radius = 0.0032
		head.height = 0.0018
		_add(root, head, Vector3(at.x, 0.0009, at.y), Color(0.55, 0.55, 0.57))
		var thread := CylinderMesh.new()
		thread.top_radius = 0.0007
		thread.bottom_radius = 0.0014
		thread.height = 0.009
		_add(root, thread, Vector3(at.x, 0.0062, at.y), Color(0.5, 0.5, 0.52))
	_pick(root, Vector3(0.022, 0.011, 0.024), Transform3D(Basis.IDENTITY, Vector3(0.005, 0.0055, 0.007)), "screws")
	return root


static func _on_top(x: float, z: float) -> Vector3:
	return Vector3(x, surface(z), z)


## A side wall; behind PORTS_TO it starts at height `rear`.
static func _side(st: SurfaceTool, x: float, rear: float) -> void:
	_quad(st, Vector3(x, rear, BACK), Vector3(x, rear, KNEE), _on_top(x, KNEE), _on_top(x, BACK))
	_quad(st, Vector3(x, rear, KNEE), Vector3(x, rear, PORTS_TO), _on_top(x, PORTS_TO), _on_top(x, KNEE))
	_quad(st, Vector3(x, SPLIT, PORTS_TO), Vector3(x, SPLIT, FRONT), _on_top(x, FRONT), _on_top(x, PORTS_TO))


## Seen from both sides; the normal points up or away from the middle.
static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	var n := (b - a).cross(c - a).normalized()
	var out := (a + c) / 2.0 - Vector3(0, 0.03, 0.036)
	# Godot's front faces run clockwise; the light on back faces is mirrored.
	var order := [a, b, c, a, c, d]
	if n.dot(out) < 0.0:
		n = -n
	else:
		order.reverse()
	for p in order:
		st.set_normal(n)
		st.add_vertex(p)


static func _box(parent: Node3D, size: Vector3, at: Vector3, color := COLOR) -> void:
	var b := BoxMesh.new()
	b.size = size
	_add(parent, b, at, color)


static func _add(parent: Node3D, mesh: Mesh, at: Vector3, color: Color) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = at
	mi.material_override = _mat(color)
	parent.add_child(mi)


static func _pick(parent: Node3D, size: Vector3, at: Transform3D, name := "case") -> void:
	var body := StaticBody3D.new()
	body.set_meta("instrument", name)
	body.transform = at
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	shape.shape = bs
	body.add_child(shape)
	parent.add_child(body)


static func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.7
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m
