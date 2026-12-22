extends RefCounted
## The oscilloscope's hook probes in 3D (issue #95): a spring clip hanging on
## the measured pin, a coloured grip and its cable. No colliders: the pins
## behind a probe stay clickable. Drawn from code, sizes after common
## mini-grabber clips. Preloaded, not class_name (see main.gd).

const CLIP_LEN := 0.009  # bare metal under the grip, m
const GRIP_LEN := 0.026
const CABLE_R := 0.0011
const CABLE_STEPS := 56
const CABLE_SIDES := 8


## A probe hooked at `tip`, leaning along `lean` (unit vector, away from the
## board), its cable dropping to `cable_end` (behind the table). All in world metres.
static func build(color: Color, tip: Vector3, lean: Vector3, cable_end: Vector3) -> Node3D:
	var root := Node3D.new()
	var clip := Node3D.new()
	clip.transform = Transform3D(Basis(Quaternion(Vector3.UP, lean)), tip)
	root.add_child(clip)
	var steel := _mat(Color(0.78, 0.78, 0.8), 0.3, 0.8)
	var plastic := _mat(color, 0.45, 0.0)
	var dark := _mat(color.darkened(0.55), 0.6, 0.0)
	# The hook around the leg, then the plunger.
	var hook := MeshInstance3D.new()
	var ring := TorusMesh.new()
	ring.inner_radius = 0.0006
	ring.outer_radius = 0.0011
	hook.mesh = ring
	hook.rotation.x = PI / 2.0
	hook.material_override = steel
	clip.add_child(hook)
	_cone(clip, 0.0004, 0.0004, 0.0008, CLIP_LEN, steel)
	# Grip: tapered nose, barrel, finger flange, strain relief.
	var y := CLIP_LEN
	for part in [[0.0011, 0.0024, 0.006, plastic], [0.0024, 0.0027, 0.013, plastic],
			[0.0042, 0.0042, 0.0014, plastic], [0.0024, 0.0013, 0.0056, dark]]:
		_cone(clip, part[0], part[1], y, y + part[2], part[3])
		y += part[2]
	var start := tip + lean * y
	var cable := MeshInstance3D.new()
	cable.mesh = tube(start, start + lean * 0.06, cable_end + Vector3(0, 0.18, 0), cable_end, CABLE_R)
	cable.material_override = dark
	root.add_child(cable)
	return root


## A cone along the clip from height y0 (radius r0) to y1 (radius r1).
static func _cone(parent: Node3D, r0: float, r1: float, y0: float, y1: float, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var m := CylinderMesh.new()
	m.bottom_radius = r0
	m.top_radius = r1
	m.height = y1 - y0
	m.radial_segments = 20
	mi.mesh = m
	mi.position.y = (y0 + y1) / 2.0
	mi.material_override = mat
	parent.add_child(mi)


## A tube along a Bézier curve: a cable.
static func tube(a: Vector3, b: Vector3, c: Vector3, d: Vector3, radius: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in CABLE_STEPS + 1:
		var t := float(i) / CABLE_STEPS
		var p := a.bezier_interpolate(b, c, d, t)
		var dir := a.bezier_derivative(b, c, d, t).normalized()
		var side := dir.cross(Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT).normalized()
		var up := side.cross(dir)
		for k in CABLE_SIDES:
			var ang := TAU * k / CABLE_SIDES
			var n := side * cos(ang) + up * sin(ang)
			st.set_normal(n)
			st.add_vertex(p + n * radius)
	for i in CABLE_STEPS:
		for k in CABLE_SIDES:
			var k2 := (k + 1) % CABLE_SIDES
			var p0 := i * CABLE_SIDES + k
			var p1 := i * CABLE_SIDES + k2
			for v in [p0, p1, p0 + CABLE_SIDES, p1, p1 + CABLE_SIDES, p0 + CABLE_SIDES]:
				st.add_index(v)
	return st.commit()


static func _mat(color: Color, rough: float, metal: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metal
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m
