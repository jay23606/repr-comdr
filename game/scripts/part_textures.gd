class_name PartTextures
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
## A part whose marking the case hides (`unreadable`) gets no photo, since
## the photo would show its number.

const INDEX := "res://textures/parts/parts.cfg"

var entries: Array[Dictionary] = []
var rotation := {}
var _cache := {}
var _dir := ""


func _init(index_path := INDEX) -> void:
	load_index(index_path)


func load_index(path: String) -> void:
	entries.clear()
	rotation.clear()
	_cache.clear()
	_dir = path.get_base_dir()
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return
	for s in cfg.get_sections():
		if s == "rotation":
			for d in cfg.get_section_keys(s):
				rotation[d] = float(cfg.get_value(s, d))
			continue
		entries.append({
			"id": s,
			"file": str(cfg.get_value(s, "file", "")),
			"match": Array(cfg.get_value(s, "match", [])),
			"designators": Array(cfg.get_value(s, "designators", [])),
			"source": str(cfg.get_value(s, "source", "")),
			"license": str(cfg.get_value(s, "license", "")),
		})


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
	var path: String = _dir.path_join(e.file)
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
