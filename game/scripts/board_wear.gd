extends RefCounted
## Dirt and damage painted on the board (#81, phase 3): a layer of dust and
## grime on both faces, different for every job, and decals for damage the
## simulation reports as visible at a glance (RepairBench.glance): soot around
## a part that got very hot, dried electrolyte around a leaking capacitor.
## All procedural (shaders + noise), own work. Preloaded, not class_name.

const DIRT_SHADER := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled;
uniform sampler2D dust_noise;
uniform sampler2D grime_noise;
uniform float level = 0.5;
uniform vec2 aspect = vec2(2.9, 1.0);
void fragment() {
	vec2 uv = UV;
	float dust = texture(dust_noise, uv * aspect * 5.0).r;
	float grime = texture(grime_noise, uv * aspect * 1.2).r;
	// Dust settles thicker towards the edges and corners.
	vec2 e = min(uv, 1.0 - uv) * aspect;
	float edge = 1.0 - smoothstep(0.0, 0.25, min(e.x, e.y));
	float a_dust = (smoothstep(0.45, 0.9, dust) * 0.35 + edge * 0.3) * level;
	float a_grime = smoothstep(0.6, 0.9, grime) * level * 0.5;
	float a = clamp(a_dust + a_grime, 0.0, 0.8);
	ALBEDO = mix(vec3(0.6, 0.58, 0.53), vec3(0.16, 0.12, 0.07), a_grime / (a_dust + a_grime + 0.0001));
	ALPHA = a;
	ROUGHNESS = 1.0;
}
"""

const STAIN_SHADER := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled;
uniform sampler2D noise;
uniform vec3 inner : source_color = vec3(0.03, 0.02, 0.01);
uniform vec3 outer : source_color = vec3(0.3, 0.18, 0.06);
uniform float strength = 0.9;
uniform float offset = 0.0;
void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float n = texture(noise, UV * 1.5 + vec2(offset)).r;
	float r = length(p) + (n - 0.5) * 0.6;
	ALBEDO = mix(inner, outer, smoothstep(0.0, 0.8, r));
	ALPHA = (1.0 - smoothstep(0.45, 1.0, r)) * strength;
	ROUGHNESS = 1.0;
}
"""

const LIFT := 0.00007  # over the tin of the pads (0.04 mm)

static var _dirt_shader: Shader
static var _stain_shader: Shader


## How dirty a job's board is (0.2 .. 0.8) and its noise seed: fixed per case.
static func level_for(case_id: String) -> float:
	return 0.2 + float(absi(case_id.hash()) % 61) / 100.0


static func _noise(seed: int, freq: float, size: int) -> NoiseTexture2D:
	var fn := FastNoiseLite.new()
	fn.seed = seed
	fn.frequency = freq
	fn.fractal_octaves = 4
	var t := NoiseTexture2D.new()
	t.noise = fn
	t.width = size
	t.height = size
	t.seamless = true
	return t


## The dirt layer: the board outline face a hair over each side.
## face_top / face_bottom = flat meshes of the outline with UV 0..1 over the
## board's rectangle (from BoardModel.face_mesh).
static func dirt_node(face_top: Mesh, face_bottom: Mesh, case_id: String, aspect: float) -> Node3D:
	if _dirt_shader == null:
		_dirt_shader = Shader.new()
		_dirt_shader.code = DIRT_SHADER
	var root := Node3D.new()
	root.name = "Dirt"
	var seed := case_id.hash()
	var level := level_for(case_id)
	for side in [[face_top, level], [face_bottom, level * 0.7]]:
		var m := ShaderMaterial.new()
		m.shader = _dirt_shader
		m.set_shader_parameter("dust_noise", _noise(seed, 0.05, 256))
		m.set_shader_parameter("grime_noise", _noise(seed + 1, 0.01, 256))
		m.set_shader_parameter("level", side[1])
		m.set_shader_parameter("aspect", Vector2(aspect, 1.0))
		var mi := MeshInstance3D.new()
		mi.mesh = side[0]
		mi.material_override = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
	return root


## A stain on the board around a part: "scorch" (soot, both faces: the
## laminate browns through) or "residue" (electrolyte crust, top only).
## center = the part's place on the top face; size = its footprint, m.
static func stain_node(kind: String, center: Vector3, size: Vector2, seed: int) -> Node3D:
	if _stain_shader == null:
		_stain_shader = Shader.new()
		_stain_shader.code = STAIN_SHADER
	var root := Node3D.new()
	root.name = "Stain_" + kind
	root.set_meta("kind", kind)
	var m := ShaderMaterial.new()
	m.shader = _stain_shader
	m.set_shader_parameter("noise", _noise(seed, 0.03, 128))
	m.set_shader_parameter("offset", float(seed % 97) / 97.0)
	var grow := Vector2(0.008, 0.008)
	if kind == "residue":
		m.set_shader_parameter("inner", Color(0.32, 0.2, 0.07))
		m.set_shader_parameter("outer", Color(0.55, 0.38, 0.15))
		m.set_shader_parameter("strength", 0.85)
		grow = Vector2(0.004, 0.004)
	var faces := [LIFT] if kind == "residue" else [LIFT, -0.0016 - LIFT]
	for y in faces:
		var pm := PlaneMesh.new()
		pm.size = size * 1.3 + grow
		var mi := MeshInstance3D.new()
		mi.mesh = pm
		mi.material_override = m
		mi.position = center + Vector3(0, y, 0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
	return root
