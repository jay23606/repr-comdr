extends RefCounted
## What the nose finds over the board (issue #82): coloured clouds drifting
## over it for a few seconds. A nose knows the place, not the part, so every
## cloud is wide and sits a little beside its source; the same place each
## time. Drawn from code. Preloaded, not class_name (see main.gd).

const SECONDS := 10.0
const TEXEL := 5.0  # board mm per texel
const REACH := 20.0  # mm, how wide a smell spreads (sigma)
const DRIFT := 12.0  # mm, how far beside the source a cloud may sit
## smell -> [colour, strength, what the player reads]
const KINDS := {
	"burnt": [Color(0.95, 0.12, 0.08), 1.6, "burnt"],
	"electrolyte": [Color(0.75, 0.95, 0.1), 1.3, "fishy, electrolyte"],
	"hot_plastic": [Color(1.0, 0.55, 0.05), 1.0, "hot plastic"],
	"warm_dust": [Color(0.75, 0.72, 0.65), 0.35, "warm dust"],
}
const SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled;
uniform sampler2D cloud : source_color, filter_linear;
uniform sampler2D noise : filter_linear_mipmap, repeat_enable;
uniform float fade = 1.0;
void fragment() {
	vec2 drift = vec2(TIME * 0.02, TIME * -0.013);
	vec2 bend = vec2(texture(noise, UV * vec2(2.0, 0.7) + drift).r, texture(noise, UV * vec2(2.0, 0.7) - drift).r) - 0.5;
	vec4 c = texture(cloud, UV + bend * vec2(0.03, 0.08));
	float smoke = 0.55 + 0.9 * texture(noise, UV * vec2(3.0, 1.0) + drift * 2.0).r;
	ALBEDO = c.rgb;
	ALPHA = clamp(c.a * smoke, 0.0, 0.85) * fade;
}
"""

static var _shader: Shader

var kinds: Array[String] = []  # what is in the air, strongest first
var node: MeshInstance3D
var left := SECONDS
var _image: Image


## sources: Array of [smell, centre in board mm, seed].
func _init(sources: Array, board_mm: Vector2) -> void:
	var clouds := []
	for s in sources:
		var rng := RandomNumberGenerator.new()
		rng.seed = s[2]
		var beside := Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(0.4, 1.0) * DRIFT
		clouds.append([KINDS[s[0]][0], KINDS[s[0]][1], s[1] + beside])
	for k in KINDS:
		if sources.any(func(s: Array) -> bool: return s[0] == k):
			kinds.append(k)
	var w := ceili(board_mm.x / TEXEL)
	var h := ceili(board_mm.y / TEXEL)
	_image = Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var at := Vector2(x + 0.5, y + 0.5) * TEXEL
			var sum := 0.0
			var mix := Vector3.ZERO
			for c in clouds:
				var a: float = c[1] * exp(-at.distance_squared_to(c[2]) / (2.0 * REACH * REACH))
				sum += a
				mix += Vector3(c[0].r, c[0].g, c[0].b) * a
			if sum > 0.0:
				mix /= sum
			_image.set_pixel(x, y, Color(mix.x, mix.y, mix.z, 1.0 - exp(-sum)))


## The layer over the board, `size` in metres, centred on the origin.
func build(size: Vector2) -> MeshInstance3D:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER
	var fn := FastNoiseLite.new()
	fn.frequency = 0.02
	var noise := NoiseTexture2D.new()
	noise.noise = fn
	noise.width = 128
	noise.height = 128
	noise.seamless = true
	var m := ShaderMaterial.new()
	m.shader = _shader
	m.render_priority = 10
	m.set_shader_parameter("cloud", ImageTexture.create_from_image(_image))
	m.set_shader_parameter("noise", noise)
	var pm := PlaneMesh.new()
	pm.size = size
	node = MeshInstance3D.new()
	node.name = "Smells"
	node.mesh = pm
	node.material_override = m
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return node


## Time passes; false when the smell is gone.
func tick(delta: float) -> bool:
	left -= delta
	if node != null:
		node.material_override.set_shader_parameter("fade", clampf(minf(left, SECONDS - left), 0.0, 1.0))
	return left > 0.0


## How strong it smells at a place (board mm), 0..1.
func strength(at: Vector2) -> float:
	var p := Vector2i(at / TEXEL).clamp(Vector2i.ZERO, _image.get_size() - Vector2i.ONE)
	return _image.get_pixelv(p).a
