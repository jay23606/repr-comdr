extends RefCounted
## The power supply's cable with its 7-pin DIN plug (issue #110). Preloaded,
## not class_name (see main.gd). World coordinates, metres.

const Probes = preload("res://scripts/probes.gd")
const PLUG_R := 0.0085
const BLACK := Color(0.05, 0.05, 0.055)


## From the brick (`from`, on its front) to a plug whose pins are at `plug`;
## `back` = the way the cable leaves the plug. A click on the plug counts as
## one on the part `designator`.
static func build(from: Vector3, plug: Vector3, back: Vector3, designator: String) -> Node3D:
	var root := Node3D.new()
	var node := Node3D.new()
	node.transform = Transform3D(Basis(Quaternion(Vector3.UP, back)), plug)
	root.add_child(node)
	for part in [[0.0066, 0.010, 0.001, Color(0.6, 0.6, 0.62)], [PLUG_R, 0.024, 0.015, BLACK.lightened(0.03)],
			[0.0045, 0.012, 0.032, BLACK]]:
		var m := CylinderMesh.new()
		m.top_radius = part[0]
		m.bottom_radius = part[0]
		m.height = part[1]
		m.radial_segments = 24
		var mi := _mesh(node, m, part[3])
		mi.position.y = part[2]
	var body := StaticBody3D.new()
	body.set_meta("designator", designator)
	body.position.y = 0.02
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(0.022, 0.04, 0.022)
	shape.shape = bs
	body.add_child(shape)
	node.add_child(body)
	var end := plug + back * 0.036
	_mesh(root, Probes.tube(from, from + Vector3(0, 0, 0.045), end + back * 0.045, end, 0.003), BLACK)
	return root


static func _mesh(parent: Node3D, mesh: Mesh, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.65
	mi.material_override = m
	parent.add_child(mi)
	return mi
