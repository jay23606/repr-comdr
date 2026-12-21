extends RefCounted
## The bare board drawn from the KiCad replica of the 250469 (bwack,
## CERN OHL v1.2): outline, pads with their holes on both sides, legs and
## solder joints of every part, and one pick box per pad so a click on a leg
## or a joint selects that pin. Data: res://board/250469/pads.json, written by
## tools/kicad_board.py. Without that file the game falls back to a plain box.
## Preloaded, not class_name (see main.gd).

const PATH := "res://board/250469/pads.json"
const THICK := 0.0016  # board thickness, m
const COPPER := 0.00004  # pad height over the mask, m

var size_mm := Vector2.ZERO
var outline: Array = []  # loops of [x, y] mm; [0] = the board edge
var footprints := {}  # ref -> {ref, side, x, y, rot, body, pads: [...]}


func _init(path := PATH) -> void:
	if not FileAccess.file_exists(path):
		return
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(d) != TYPE_DICTIONARY:
		push_warning("board model: cannot read " + path)
		return
	size_mm = Vector2(d.size_mm[0], d.size_mm[1])
	outline = d.outline
	for f in d.footprints:
		if f.ref != "" and not f.ref.begins_with("REF"):
			footprints[f.ref] = f


func loaded() -> bool:
	return not footprints.is_empty()


## The pin number of the simulation for a pad: same number, else the same
## name (transistor pads are named E/B/C), else -1 (pin not modelled).
static func pin_for(c: Dictionary, pad: String) -> int:
	for p in c.get("pins", []):
		if str(p.number) == pad:
			return p.number
	for p in c.get("pins", []):
		if p.name == pad:
			return p.number
	return -1


## The board: the outline extruded to 1.6 mm, top face at y_top (m).
## origin = scene position of the board's (0, 0) mm corner.
func board_mesh(origin: Vector3, mm: float, y_top: float, color: Color) -> MeshInstance3D:
	var poly := PackedVector2Array()
	for p in outline[0]:
		poly.append(Vector2(p[0], p[1]) * mm)
	if Geometry2D.is_polygon_clockwise(poly):
		poly.reverse()
	var idx := Geometry2D.triangulate_polygon(poly)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var yb := y_top - THICK
	# Top face looks up (+y): x right, z = board y towards the viewer.
	for i in range(0, idx.size(), 3):
		for k in [0, 1, 2]:
			var v := poly[idx[i + k]]
			st.set_normal(Vector3.UP)
			st.add_vertex(Vector3(v.x, y_top, v.y))
		for k in [0, 2, 1]:
			var v := poly[idx[i + k]]
			st.set_normal(Vector3.DOWN)
			st.add_vertex(Vector3(v.x, yb, v.y))
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		var n := Vector3(b.y - a.y, 0, -(b.x - a.x)).normalized()
		for v in [Vector3(a.x, y_top, a.y), Vector3(b.x, yb, b.y), Vector3(b.x, y_top, b.y),
				Vector3(a.x, y_top, a.y), Vector3(a.x, yb, a.y), Vector3(b.x, yb, b.y)]:
			st.set_normal(n)
			st.add_vertex(v)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.position = origin
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.55
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	return mi


## All pads of the board on both faces plus their holes, as a few multimeshes
## under one node. Pads stay when a part is pulled: the holes show then.
func pads_node(origin: Vector3, mm: float, y_top: float) -> Node3D:
	var root := Node3D.new()
	root.name = "Pads"
	root.position = origin
	var round_t: Array[Transform3D] = []
	var rect_t: Array[Transform3D] = []
	var hole_t: Array[Transform3D] = []
	var yb := y_top - THICK
	for f in footprints.values():
		for p in f.pads:
			var at := Vector3(p.x * mm, 0, p.y * mm)
			var basis := Basis(Vector3.UP, deg_to_rad(p.rot))
			var size := Vector3(p.w * mm, COPPER, p.h * mm)
			var faces: Array = [y_top + COPPER / 2.0, yb - COPPER / 2.0]
			if p.side == "top":
				faces = [y_top + COPPER / 2.0]
			elif p.side == "bottom":
				faces = [yb - COPPER / 2.0]
			for y in faces:
				var t := Transform3D(basis.scaled_local(size), at + Vector3(0, y, 0))
				if p.shape == "rect" or p.shape == "roundrect":
					rect_t.append(t)
				else:
					round_t.append(t)
			if p.drill > 0.0:
				var hd: float = p.drill * mm
				# A dark disc a hair above each face: the hole seen from outside.
				for y in [y_top + COPPER * 1.5, yb - COPPER * 1.5]:
					hole_t.append(Transform3D(Basis.from_scale(Vector3(hd, COPPER, hd)),
						at + Vector3(0, y, 0)))
	var tin := Color(0.74, 0.74, 0.72)
	root.add_child(_multi(_cyl(), round_t, tin, 0.35, 0.8))
	root.add_child(_multi(BoxMesh.new(), rect_t, tin, 0.35, 0.8))
	root.add_child(_multi(_cyl(), hole_t, Color(0.03, 0.03, 0.03), 0.9, 0.0))
	return root


## Legs above the board and solder joints under it for one part, in the
## frame of its place node (centre of its body, on the top face of the board).
## DIP chips get bent legs from the plastic out to the row of holes.
func leads_node(ref: String, center: Vector3, origin: Vector3, mm: float, body_h: float) -> Node3D:
	var root := Node3D.new()
	root.name = "Leads"
	if not footprints.has(ref):
		return root
	var f: Dictionary = footprints[ref]
	var legs: Array[Transform3D] = []
	var joints: Array[Transform3D] = []
	var dip: bool = ref.begins_with("U") and f.pads.size() >= 4
	var bx: float = (f.body[0] + f.body[2] / 2.0) * mm
	var bz: float = (f.body[1] + f.body[3] / 2.0) * mm
	var half := Vector2(f.body[2], f.body[3]) * mm / 2.0
	var leg_y := minf(body_h * 0.45, 0.0018)
	for p in f.pads:
		if p.drill <= 0.0:
			continue
		var at := Vector3(origin.x + p.x * mm - center.x, 0, origin.z + p.y * mm - center.z)
		if dip:
			# Shoulder from the plastic edge to the hole, then down into it.
			var out := Vector3(at.x, 0, at.z) - Vector3(bx - center.x, 0, bz - center.z)
			var along_x: bool = half.x < half.y
			var edge := half.x if along_x else half.y
			var dist := absf(out.x if along_x else out.z)
			var len := maxf(dist - edge, 0.0003) + 0.0004
			var mid := at - (Vector3(signf(out.x), 0, 0) if along_x else Vector3(0, 0, signf(out.z))) * (len / 2.0 - 0.0002)
			var s := Vector3(len, 0.00025, 0.0005) if along_x else Vector3(0.0005, 0.00025, len)
			legs.append(Transform3D(Basis.from_scale(s), mid + Vector3(0, leg_y, 0)))
			legs.append(Transform3D(Basis.from_scale(Vector3(0.0005, leg_y + 0.0006, 0.00025 if along_x else 0.0005)),
				at + Vector3(0, leg_y / 2.0 - 0.0003, 0)))
		else:
			# A short wire stub where the lead enters the board.
			legs.append(Transform3D(Basis.from_scale(Vector3(0.0006, 0.0015, 0.0006)),
				at + Vector3(0, 0.00075, 0)))
		# Under the board: a cone of solder with the clipped lead in it.
		var r: float = minf(p.w, p.h) * mm * 0.9
		joints.append(Transform3D(Basis.from_scale(Vector3(r, 0.0011, r)),
			at + Vector3(0, -THICK - 0.00055, 0)))
		legs.append(Transform3D(Basis.from_scale(Vector3(0.0005, 0.0014, 0.0005)),
			at + Vector3(0, -THICK - 0.0007, 0)))
	var cone := _cyl()
	cone.top_radius = 0.15
	cone.bottom_radius = 0.5
	root.add_child(_multi(BoxMesh.new(), legs, Color(0.78, 0.78, 0.76), 0.3, 0.9))
	var j := _multi(cone, joints, Color(0.8, 0.8, 0.78), 0.25, 0.9)
	_flip_cones(j)  # tip down, away from the board
	root.add_child(j)
	return root


## Cone instances point down: mirror each about y.
static func _flip_cones(mmi: MultiMeshInstance3D) -> void:
	var mm := mmi.multimesh
	for i in mm.instance_count:
		var t := mm.get_instance_transform(i)
		t.basis = t.basis * Basis(Vector3.RIGHT, PI)
		mm.set_instance_transform(i, t)


## One pick box per pad: through the board, up over the legs and down over
## the joint. Meta designator + pin (simulation pin, -1 if not modelled) + pad.
func pick_bodies(parent: Node3D, origin: Vector3, mm: float, y_top: float, components: Dictionary) -> void:
	for f in footprints.values():
		if not components.has(f.ref):
			continue
		var c: Dictionary = components[f.ref]
		for p in f.pads:
			var body := StaticBody3D.new()
			body.set_meta("designator", f.ref)
			body.set_meta("pin", pin_for(c, p.n))
			body.set_meta("pad", p.n)
			body.position = origin + Vector3(p.x * mm, y_top - THICK / 2.0 + 0.0005, p.y * mm)
			body.rotation.y = deg_to_rad(p.rot)
			var shape := CollisionShape3D.new()
			var bs := BoxShape3D.new()
			bs.size = Vector3(maxf(p.w, 1.2) * mm, THICK + 0.005, maxf(p.h, 1.2) * mm)
			shape.shape = bs
			body.add_child(shape)
			parent.add_child(body)


## Unit cylinder: 1 wide, 1 high, so instance scales are sizes in metres.
static func _cyl() -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = 0.5
	c.bottom_radius = 0.5
	c.height = 1.0
	c.radial_segments = 16
	c.rings = 1
	return c


static func _multi(mesh: Mesh, ts: Array[Transform3D], color: Color, rough: float, metal: float) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = ts.size()
	for i in ts.size():
		mm.set_instance_transform(i, ts[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metal
	mmi.material_override = m
	return mmi
