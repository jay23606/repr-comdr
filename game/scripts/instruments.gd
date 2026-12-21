extends RefCounted
## Instruments that stand on the bench (issue #79), built from code: the
## multimeter, the oscilloscope, the logic probe and the meter's test probes.
## Every body has a collider with the meta "instrument". Preloaded, not
## class_name (see main.gd). All sizes in metres.

const METER_SIZE := Vector3(0.078, 0.03, 0.138)
const SCOPE_SIZE := Vector3(0.21, 0.13, 0.09)
const PEN_LEN := 0.14
const LED_COLORS := {"high": Color(1.0, 0.12, 0.05), "low": Color(0.1, 0.9, 0.2), "pulsing": Color(1.0, 0.75, 0.05)}
const KNOB := Color(0.45, 0.45, 0.47)


## The multimeter lying on its back; `face` is the texture of its front.
static func meter(face: Texture2D) -> Node3D:
	var root := Node3D.new()
	_box(root, METER_SIZE, Vector3(0, METER_SIZE.y / 2.0, 0), Color(0.86, 0.42, 0.08))
	_screen(root, Vector2(METER_SIZE.x, METER_SIZE.z), Transform3D(Basis(Vector3.RIGHT, -PI / 2.0),
		Vector3(0, METER_SIZE.y + 0.0003, 0)), face)
	_pick(root, "meter", METER_SIZE, METER_SIZE.y / 2.0)
	return root


## The oscilloscope standing on the table, its front to +Z.
static func scope(picture: Texture2D) -> Node3D:
	var root := Node3D.new()
	var s := SCOPE_SIZE
	_box(root, s, Vector3(0, s.y / 2.0 + 0.006, 0), Color(0.3, 0.31, 0.32))
	for x in [-0.08, 0.08]:
		_box(root, Vector3(0.02, 0.006, 0.07), Vector3(x, 0.003, 0), Color(0.1, 0.1, 0.1))
	var front := s.z / 2.0
	_box(root, Vector3(0.132, 0.108, 0.002), Vector3(-0.032, 0.073, front), Color(0.08, 0.08, 0.09))
	_screen(root, Vector2(0.12, 0.096), Transform3D(Basis.IDENTITY, Vector3(-0.032, 0.073, front + 0.0013)), picture)
	for y in [0.112, 0.082]:
		for x in [0.055, 0.084]:
			_knob(root, Vector3(x, y, front), 0.009, KNOB)
	# The two inputs, in the colours of their probes.
	for i in 2:
		var at := input_at(i)
		_knob(root, Vector3(at.x, at.y, front), 0.0085, [Color(0.95, 0.72, 0.02), Color(0.05, 0.22, 0.85)][i])
		_knob(root, Vector3(at.x, at.y, front + 0.004), 0.0055, KNOB)
	_pick(root, "scope", s, s.y / 2.0 + 0.006)
	return root


## Where the cable of probe i leaves the scope, in the scope's frame.
static func input_at(i: int) -> Vector3:
	return Vector3(0.055 + 0.029 * i, 0.04, SCOPE_SIZE.z / 2.0 + 0.012)


## A pointed probe with its tip at the origin and the grip up along +Y.
static func test_probe(color: Color) -> Node3D:
	var root := Node3D.new()
	_cone(root, 0.0002, 0.0009, 0.0, 0.004, Color(0.8, 0.8, 0.82), 0.8)
	_cone(root, 0.0009, 0.0009, 0.004, 0.017, Color(0.8, 0.8, 0.82), 0.8)
	_cone(root, 0.0022, 0.0032, 0.017, 0.032, color)
	_cone(root, 0.0052, 0.0052, 0.032, 0.0345, color)
	_cone(root, 0.0034, 0.0042, 0.0345, 0.095, color)
	_cone(root, 0.003, 0.0016, 0.095, 0.106, color.darkened(0.4))
	return root


## The logic probe: a pen with one light, tip at the origin, grip along +Y.
static func logic_pen(level := "") -> Node3D:
	var root := Node3D.new()
	_cone(root, 0.0002, 0.0009, 0.0, 0.004, Color(0.8, 0.8, 0.82), 0.8)
	_cone(root, 0.0009, 0.0009, 0.004, 0.014, Color(0.8, 0.8, 0.82), 0.8)
	_cone(root, 0.002, 0.0062, 0.014, 0.03, Color(0.12, 0.13, 0.16))
	_cone(root, 0.0062, 0.0062, 0.03, 0.128, Color(0.2, 0.35, 0.6))
	_cone(root, 0.0062, 0.004, 0.128, PEN_LEN, Color(0.12, 0.13, 0.16))
	var lit := LED_COLORS.has(level)
	_cone(root, 0.0068, 0.0068, 0.034, 0.041, LED_COLORS.get(level, Color(0.25, 0.25, 0.25)))
	if lit:
		var m: StandardMaterial3D = root.get_child(-1).material_override
		m.emission_enabled = true
		m.emission = LED_COLORS[level]
		m.emission_energy_multiplier = 2.0
	return root


## A collider that says which instrument a click hit.
static func _pick(root: Node3D, name: String, size: Vector3, y: float) -> void:
	var body := StaticBody3D.new()
	body.set_meta("instrument", name)
	body.position.y = y
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	shape.shape = bs
	body.add_child(shape)
	root.add_child(body)


## The pen lying on the table along X, with a finger-sized collider.
static func pen_on_table() -> Node3D:
	var root := Node3D.new()
	var pen := logic_pen()
	pen.rotation.z = -PI / 2.0
	pen.position = Vector3(-PEN_LEN / 2.0, 0.0068, 0)
	root.add_child(pen)
	_pick(root, "logic", Vector3(PEN_LEN, 0.016, 0.018), 0.008)
	return root


static func _screen(parent: Node3D, size: Vector2, at: Transform3D, tex: Texture2D) -> void:
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = size
	mi.mesh = q
	mi.transform = at
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_texture = tex
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mi.material_override = m
	parent.add_child(mi)


static func _box(parent: Node3D, size: Vector3, at: Vector3, color: Color) -> void:
	var mi := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = size
	mi.mesh = b
	mi.position = at
	mi.material_override = _mat(color, 0.0)
	parent.add_child(mi)


static func _knob(parent: Node3D, at: Vector3, r: float, color: Color) -> void:
	var mi := MeshInstance3D.new()
	var m := CylinderMesh.new()
	m.top_radius = r * 0.9
	m.bottom_radius = r
	m.height = 0.012
	mi.mesh = m
	mi.position = at + Vector3(0, 0, 0.004)
	mi.rotation.x = PI / 2.0
	mi.material_override = _mat(color, 0.0)
	parent.add_child(mi)


static func _cone(parent: Node3D, r0: float, r1: float, y0: float, y1: float, color: Color, metal := 0.0) -> void:
	var mi := MeshInstance3D.new()
	var m := CylinderMesh.new()
	m.bottom_radius = r0
	m.top_radius = r1
	m.height = y1 - y0
	m.radial_segments = 20
	mi.mesh = m
	mi.position.y = (y0 + y1) / 2.0
	mi.material_override = _mat(color, metal)
	parent.add_child(mi)


static func _mat(color: Color, metal: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.metallic = metal
	m.roughness = 0.3 if metal > 0.0 else 0.55
	return m
