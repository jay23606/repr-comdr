extends RefCounted
## Photo textures for the tops of parts (#20, roadmap 5).
##
## The index `res://textures/parts/parts.cfg` lists one section per photo:
##
##   [vic_8565]
##   file = "vic_8565.png"        ; next to parts.cfg, long side horizontal,
##                                ; pin 1 end (notch) on the left
##   match = ["8565"]             ; substrings of the component's "part"
##   designators = []             ; or exact designators (win over match)
##   source = "own photo, Honza, 2026-12"
##   license = "MIT"              ; or CC BY 4.0, CC0 ... (THIRD_PARTY.md too)
##
## Optional section [rotation]: designator = degrees, turning the photo on
## the board, clockwise seen from above (0 = pin 1 end towards -X / left,
## 90 = towards -Z / back). Without it a part whose
## footprint is taller than wide gets 90.
##
## Optional section [board]: file = a straightened top-down photo of the
## whole board (tools/board_photo.py), covering board size_mm exactly. It
## lies on the PCB, and every part without its own photo gets its top cut
## out of it, so the bench looks like the photo.
##
## A part whose marking the case hides (`unreadable`) gets no photo, since
## the photo would show its number.

const INDEX := "res://textures/parts/parts.cfg"
## Photos we may not publish (web, auctions: no licence) stay on the
## developer's disk: this folder is in .gitignore, same format, and its
## entries and [board] win over the shipped ones.
const LOCAL_INDEX := "res://textures/local/parts.cfg"

var entries: Array[Dictionary] = []
var rotation := {}
var board := {}  # the [board] section, empty without one
var _cache := {}


func _init(index_path := INDEX, local_path := LOCAL_INDEX) -> void:
	load_index(index_path)
	if local_path != "":
		load_index(local_path, false)


## Read an index; with `fresh` false its entries go in front of (win over)
## the ones already loaded.
func load_index(path: String, fresh := true) -> void:
	if fresh:
		entries.clear()
		rotation.clear()
		board.clear()
		_cache.clear()
	var dir := path.get_base_dir()
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return
	var added: Array[Dictionary] = []
	for s in cfg.get_sections():
		if s == "board":
			board = {"id": s, "file": str(cfg.get_value(s, "file", "")), "dir": dir,
				"source": str(cfg.get_value(s, "source", "")),
				"license": str(cfg.get_value(s, "license", ""))}
			continue
		if s == "rotation":
			for d in cfg.get_section_keys(s):
				rotation[d] = float(cfg.get_value(s, d))
			continue
		added.append({
			"id": s,
			"dir": dir,
			"file": str(cfg.get_value(s, "file", "")),
			"match": Array(cfg.get_value(s, "match", [])),
			"designators": Array(cfg.get_value(s, "designators", [])),
			"source": str(cfg.get_value(s, "source", "")),
			"license": str(cfg.get_value(s, "license", "")),
		})
	added.append_array(entries)
	entries = added


## The index entry for a component dictionary (from RepairBench.components()),
## or an empty dictionary.
func entry_for(c: Dictionary) -> Dictionary:
	if c.get("unreadable", false):
		return {}
	var d: String = c.get("designator", "")
	for e in entries:
		if e.designators.has(d):
			return e
	var part: String = c.get("part", "")
	if part == "":
		return {}
	for e in entries:
		for m in e.match:
			if part.contains(str(m)):
				return e
	return {}


func texture_for(c: Dictionary) -> Texture2D:
	var e := entry_for(c)
	if e.is_empty():
		return null
	return load_texture(e)


## Imported resource when Godot has imported the PNG (editor, exports, after
## `godot --import`), otherwise the raw file (fresh checkout, tests).
func load_texture(e: Dictionary) -> Texture2D:
	var path: String = (e.dir as String).path_join(e.file)
	if _cache.has(path):
		return _cache[path]
	var tex: Texture2D = null
	if path.begins_with("res://") and ResourceLoader.exists(path):
		tex = load(path)
	else:
		var img := Image.load_from_file(ProjectSettings.globalize_path(path))
		if img != null and not img.is_empty():
			img.generate_mipmaps()
			tex = ImageTexture.create_from_image(img)
	_cache[path] = tex
	return tex


## The whole-board photo, or null.
func board_texture() -> Texture2D:
	return null if board.is_empty() else load_texture(board)


## Degrees to turn the photo about the vertical axis for this footprint.
func rotation_for(d: String, size_mm: Vector2) -> float:
	if rotation.has(d):
		return rotation[d]
	return 90.0 if size_mm.y > size_mm.x else 0.0


## A flat quad with the photo, lying on top of a body of `size` (x, z in
## metres) at height `y`. The photo's long side follows the long side of
## the footprint.
static func top_quad(tex: Texture2D, size: Vector2, y: float, deg: float) -> MeshInstance3D:
	var turned := absf(fmod(deg, 180.0)) > 45.0 and absf(fmod(deg, 180.0)) < 135.0
	var pm := PlaneMesh.new()
	pm.size = Vector2(size.y, size.x) if turned else size
	var mi := MeshInstance3D.new()
	mi.mesh = pm
	mi.position = Vector3(0, y + 0.00005, 0)
	mi.rotation_degrees = Vector3(0, -deg, 0)
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.roughness = 0.6
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mi.material_override = m
	mi.set_meta("photo", true)
	return mi


## The part's top cut out of the board photo: a quad of the footprint size
## (x, z in metres) showing the footprint's rectangle of the board texture.
static func board_quad(tex: Texture2D, pos_mm: Vector2, size_mm: Vector2,
		board_mm: Vector2, mm: float, y: float) -> MeshInstance3D:
	var mi := top_quad(tex, size_mm * mm, y, 0.0)
	var m: StandardMaterial3D = mi.material_override
	m.uv1_scale = Vector3(size_mm.x / board_mm.x, size_mm.y / board_mm.y, 1)
	m.uv1_offset = Vector3(pos_mm.x / board_mm.x, pos_mm.y / board_mm.y, 0)
	return mi


## What the board looks like where a part was desoldered: solder mask with
## tinned pads and empty holes, two rows for a DIP, one pad at each end
## otherwise. Long side horizontal, like the photos.
static func footprint_texture(size_mm: Vector2, leads: int) -> ImageTexture:
	const PX := 12.0
	var length := maxf(size_mm.x, size_mm.y)
	var width := minf(size_mm.x, size_mm.y)
	var img := Image.create(maxi(8, int(length * PX)), maxi(8, int(width * PX)), false,
		Image.FORMAT_RGB8)
	img.fill(Color(0.09, 0.27, 0.13))
	var silk := Color(0.85, 0.87, 0.82)
	var w := img.get_width()
	var h := img.get_height()
	for x in w:  # silkscreen outline
		img.set_pixel(x, 1, silk)
		img.set_pixel(x, h - 2, silk)
	for y in h:
		img.set_pixel(1, y, silk)
		img.set_pixel(w - 2, y, silk)
	var pads: Array[Vector2] = []
	if leads >= 4:
		var n := leads / 2
		var pitch := length / n
		var row := maxf(width / 2.0 - 1.3, 0.8)
		for i in n:
			var x := (i + 0.5) * pitch
			pads.append(Vector2(x, width / 2.0 - row))
			pads.append(Vector2(x, width / 2.0 + row))
	else:
		var r := minf(width / 2.0, 1.2)
		pads.append(Vector2(r + 0.3, width / 2.0))
		pads.append(Vector2(length - r - 0.3, width / 2.0))
	var ring := minf(0.8, width / 4.0) * PX
	var hole := ring * 0.5
	for c in pads:
		var cx := c.x * PX
		var cy := c.y * PX
		for y in range(int(cy - ring), int(cy + ring) + 1):
			for x in range(int(cx - ring), int(cx + ring) + 1):
				if x < 0 or y < 0 or x >= w or y >= h:
					continue
				var d := Vector2(x - cx, y - cy).length()
				if d <= hole:
					img.set_pixel(x, y, Color(0.04, 0.04, 0.03))
				elif d <= ring:
					img.set_pixel(x, y, Color(0.78, 0.78, 0.74))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


# --- Electrolytic capacitors: drawn, not photographed (own work, MIT) -------

static func is_electrolytic(c: Dictionary) -> bool:
	return str(c.get("part", "")).contains("Electrolytic")


## A can in a plastic sleeve with the minus stripe: radial ones stand on the
## footprint with the vent cross on top, axial ones lie along it.
## Returns {body: MeshInstance3D centred on its origin, top: the top disc or
## null, height: metres above the board}.
static func electrolytic(c: Dictionary, mm: float) -> Dictionary:
	var sz: Vector2 = c.size_mm
	var axial := str(c.get("part", "")).contains("axial")
	var d := minf(sz.x, sz.y)
	var length := maxf(sz.x, sz.y) if axial else d * 1.3 + 3.0
	var cyl := CylinderMesh.new()
	cyl.top_radius = d / 2.0 * mm
	cyl.bottom_radius = d / 2.0 * mm
	cyl.height = length * mm
	cyl.radial_segments = 32
	var body := MeshInstance3D.new()
	body.mesh = cyl
	var m := StandardMaterial3D.new()
	m.albedo_texture = _sleeve_texture()
	m.roughness = 0.45
	body.material_override = m
	var top: MeshInstance3D = null
	if axial:
		# Lying: the cylinder axis along the long side of the footprint.
		body.rotation_degrees = Vector3(90, 0, 0) if sz.y > sz.x else Vector3(0, 0, 90)
	else:
		var pm := PlaneMesh.new()
		pm.size = Vector2(d, d) * mm
		top = MeshInstance3D.new()
		top.mesh = pm
		top.position = Vector3(0, length * mm / 2.0 + 0.00005, 0)
		var tm := StandardMaterial3D.new()
		tm.albedo_texture = _vent_texture()
		tm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		tm.metallic = 0.6
		tm.roughness = 0.4
		top.material_override = tm
		top.set_meta("photo", true)
		body.add_child(top)
	return {"body": body, "top": top, "height": (d if axial else length) * mm}


static var _sleeve: ImageTexture
static var _vent: ImageTexture


## Sleeve around the can: dark blue with a light minus stripe.
static func _sleeve_texture() -> ImageTexture:
	if _sleeve != null:
		return _sleeve
	var img := Image.create(256, 64, false, Image.FORMAT_RGB8)
	img.fill(Color(0.07, 0.09, 0.28))
	var band := Color(0.72, 0.74, 0.78)
	img.fill_rect(Rect2i(16, 0, 40, 64), band)
	for y in range(6, 64, 14):  # the "-" marks printed in the stripe
		img.fill_rect(Rect2i(30, y, 12, 3), Color(0.07, 0.09, 0.28))
	img.generate_mipmaps()
	_sleeve = ImageTexture.create_from_image(img)
	return _sleeve


## Top of a radial can: sleeve rim, bare aluminium, stamped vent cross.
static func _vent_texture() -> ImageTexture:
	if _vent != null:
		return _vent
	const N := 128
	var img := Image.create(N, N, false, Image.FORMAT_RGBA8)
	var c := (N - 1) / 2.0
	for y in N:
		for x in N:
			var r := Vector2(x - c, y - c).length()
			var col := Color(0, 0, 0, 0)
			if r <= c:
				col = Color(0.07, 0.09, 0.28)
			if r <= c * 0.86:
				col = Color(0.74, 0.75, 0.77)
				var dx := absf(x - c)
				var dy := absf(y - c)
				if (dx < 2.5 or dy < 2.5) and r < c * 0.62:
					col = Color(0.42, 0.43, 0.45)
			img.set_pixel(x, y, col)
	img.generate_mipmaps()
	_vent = ImageTexture.create_from_image(img)
	return _vent
