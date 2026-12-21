extends RefCounted
## The Commodore 1541-II disk drive on the bench (issue #106), built from
## code after its outer dimensions (183 x 77 x 254 mm): case, slot with the
## turning lever, both lights and the serial cable. Preloaded, not class_name
## (see main.gd). Metres; the origin is on the table, the front looks to +Z.

const Probes = preload("res://scripts/probes.gd")
const SIZE := Vector3(0.183, 0.077, 0.254)
const FEET := 0.004
const CASE := Color(0.4, 0.375, 0.31)
const DARK := Color(0.045, 0.045, 0.05)
const GREEN := Color(0.1, 0.9, 0.2)
const RED := Color(1.0, 0.1, 0.05)
const PLUG_R := 0.0085


static func build() -> Node3D:
	var root := Node3D.new()
	var s := SIZE
	var low := 0.042  # the lower half of the case; the upper one overlaps it
	_box(root, Vector3(s.x - 0.002, low, s.z - 0.004), Vector3(0, FEET + low / 2.0, 0), CASE.darkened(0.06))
	_case_top(root, FEET + low, s.y - low)
	for x in [-0.07, 0.07]:
		for z in [-0.1, 0.1]:
			_box(root, Vector3(0.014, FEET, 0.014), Vector3(x, FEET / 2.0, z), DARK)
	# Vents over the rear half.
	for i in 11:
		_box(root, Vector3(0.12, 0.0006, 0.0022), Vector3(0, FEET + s.y + 0.0001, -0.105 + i * 0.0065), DARK)
	# Front: the mechanism's black bezel with the slot, a disk in it, the lever.
	var front := s.z / 2.0
	_box(root, Vector3(0.15, 0.044, 0.003), Vector3(0, 0.048, front), DARK)
	_box(root, Vector3(0.136, 0.0035, 0.0012), Vector3(0, 0.05, front + 0.0016), Color(0.005, 0.005, 0.005))
	_box(root, Vector3(0.1335, 0.0016, 0.004), Vector3(0, 0.0498, front + 0.001), Color(0.02, 0.02, 0.022))
	_cylinder(root, 0.0095, 0.006, Vector3(0, 0.05, front + 0.0045), DARK.lightened(0.05))
	var lever := _box(root, Vector3(0.0085, 0.031, 0.008), Vector3(0, 0.05, front + 0.011), DARK.lightened(0.09))
	lever.name = "Lever"
	# Lights and the badge along the bottom edge.
	_light(root, "Power", Vector3(-0.072, 0.0165, front))
	_light(root, "Light", Vector3(-0.058, 0.0165, front))
	var badge := Label3D.new()
	badge.text = "1541-II"
	badge.font_size = 48
	badge.pixel_size = 0.00016
	badge.outline_size = 0
	badge.modulate = Color(0.12, 0.12, 0.14)
	badge.position = Vector3(0.066, 0.0165, front + 0.0002)
	root.add_child(badge)
	_pick(root, "drive", Vector3(s.x, s.y + FEET, s.z), Vector3(0, (s.y + FEET) / 2.0, 0))
	var cable := Node3D.new()
	cable.name = "Cable"
	root.add_child(cable)
	lay_cable(root, null)
	show_lights(root, false, false)
	return root


## Green while the drive has power, red while it works.
static func show_lights(root: Node3D, power: bool, light: bool) -> void:
	for l in [["Power", GREEN, power], ["Light", RED, light]]:
		var m: StandardMaterial3D = root.get_node(l[0]).material_override
		if m.emission_enabled != l[2]:
			m.emission_enabled = l[2]
			m.albedo_color = l[1] if l[2] else l[1].darkened(0.75)


## Into the serial port (`port` = its global transform; the socket looks to
## its -Z), or with the plug on the table behind the drive (`port` = null).
static func lay_cable(root: Node3D, port: Variant) -> void:
	var cable: Node3D = root.get_node("Cable")
	for c in cable.get_children():
		cable.remove_child(c)
		c.queue_free()
	var from := Vector3(0.055, 0.024, -SIZE.z / 2.0)
	var plug := Transform3D(Basis(Vector3.UP, 1.2), Vector3(0.125, PLUG_R, -0.152))
	if port != null:
		var socket: Transform3D = root.transform.affine_inverse() * port
		plug = Transform3D(socket.basis.orthonormalized(), socket * Vector3(0, 0, 0))
		plug.origin += plug.basis * Vector3(0, 0.0, -0.0145)
	var node := Node3D.new()
	node.transform = plug
	cable.add_child(node)
	# The plug lies along its Z axis, the pins towards +Z.
	for part in [[0.0066, 0.010, 0.001, Color(0.6, 0.6, 0.62)], [PLUG_R, 0.024, -0.015, DARK.lightened(0.03)],
			[0.0045, 0.012, -0.032, DARK]]:
		_cylinder(node, part[0], part[1], Vector3(0, 0, part[2]), part[3])
	_pick(node, "drive_cable", Vector3(0.022, 0.022, 0.056), Vector3(0, 0, -0.015))
	var end := plug * Vector3(0, 0, -0.036)
	var back := plug.basis * Vector3(0, 0, -1)
	var wire := MeshInstance3D.new()
	var reach := 0.09 if port != null else 0.05
	wire.mesh = Probes.tube(from, from + Vector3(0, -0.012, -reach), end + back * reach + Vector3(0, -0.02 if port != null else 0.0, 0),
		end, 0.0026)
	wire.material_override = _mat(DARK)
	cable.add_child(wire)


static func _light(root: Node3D, name: String, at: Vector3) -> void:
	var l := _box(root, Vector3(0.0075, 0.0032, 0.002), at, DARK)
	l.name = name
	l.material_override.emission_energy_multiplier = 2.5
	l.material_override.emission = GREEN if name == "Power" else RED


## The upper half: its front edge slopes back a little, like the real one.
static func _case_top(root: Node3D, y: float, h: float) -> void:
	var z := SIZE.z / 2.0
	var side := PackedVector2Array([Vector2(-z, 0), Vector2(z, 0), Vector2(z, h - 0.006), Vector2(z - 0.006, h),
		Vector2(-z + 0.004, h), Vector2(-z, h - 0.004)])
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var x := SIZE.x / 2.0
	for i in side.size():
		var a := side[i]
		var b := side[(i + 1) % side.size()]
		_quad(st, Vector3(-x, a.y, a.x), Vector3(-x, b.y, b.x), Vector3(x, b.y, b.x), Vector3(x, a.y, a.x))
	for sx in [-x, x]:
		for i in range(1, side.size() - 1):
			var tri := [side[0], side[i], side[i + 1]]
			if sx < 0.0:
				tri.reverse()
			for p in tri:
				st.set_normal(Vector3(signf(sx), 0, 0))
				st.add_vertex(Vector3(sx, p.y, p.x))
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.position.y = y
	mi.material_override = _mat(CASE)
	mi.material_override.cull_mode = BaseMaterial3D.CULL_DISABLED
	root.add_child(mi)


static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	var n := (d - a).cross(b - a).normalized()
	for p in [a, b, c, a, c, d]:
		st.set_normal(n)
		st.add_vertex(p)


static func _box(parent: Node3D, size: Vector3, at: Vector3, color: Color) -> MeshInstance3D:
	var b := BoxMesh.new()
	b.size = size
	return _add(parent, b, at, color)


## A cylinder along Z.
static func _cylinder(parent: Node3D, r: float, length: float, at: Vector3, color: Color) -> void:
	var m := CylinderMesh.new()
	m.top_radius = r
	m.bottom_radius = r
	m.height = length
	m.radial_segments = 24
	_add(parent, m, at, color).rotation.x = PI / 2.0


static func _add(parent: Node3D, mesh: Mesh, at: Vector3, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = at
	mi.material_override = _mat(color)
	parent.add_child(mi)
	return mi


static func _pick(parent: Node3D, name: String, size: Vector3, at: Vector3) -> void:
	var body := StaticBody3D.new()
	body.set_meta("instrument", name)
	body.position = at
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	shape.shape = bs
	body.add_child(shape)
	parent.add_child(body)


static func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.65
	return m
