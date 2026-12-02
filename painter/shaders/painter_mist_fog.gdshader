// Painted life (card look-atmosphere; PainterLife mist_mode 1, life round 10): the morning mist as
// volumetric fog. One FogVolume box lies over each water, from its surface to a little above it and
// a little past its banks; a slow drifting warped noise gathers its density into a few broad soft
// banks, densest low over the water and thinning upward and toward the box's sides. The fog is lit
// by the sun and the sky (the environment's ambient inject) and adds a little light of its own, so
// it reads as cool luminous white rather than grey. `density` is the sheet's eased mist amount.
shader_type fog;

uniform float clock = 0.0;
uniform float density = 0.0;
uniform vec3 albedo : source_color = vec3(0.9, 0.95, 1.0);
uniform vec3 emission : source_color = vec3(0.0);
uniform float scale = 0.08;
// Metres over which the fog fades in from the box's sides.
uniform float side_fade = 1.5;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash(i);
	float b = hash(i + vec2(1.0, 0.0));
	float c = hash(i + vec2(0.0, 1.0));
	float d = hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

void fog() {
	float t = clock;
	vec2 p = WORLD_POSITION.xz * scale + vec2(t * 0.012, t * 0.004);
	vec2 warp = vec2(vnoise(p * 0.5 + vec2(3.1, t * 0.003)), vnoise(p * 0.5 + vec2(7.7, 1.3)));
	vec2 q = p + (warp - 0.5) * 1.3;
	float n = vnoise(q) * 0.7 + vnoise(q * 2.2 + 5.0 + WORLD_POSITION.y * 0.3) * 0.3;
	float cover = smoothstep(0.32, 0.72, n);
	float body = 1.0 - smoothstep(0.1, 1.0, UVW.y);
	float side = smoothstep(0.0, side_fade, -SDF);
	DENSITY = density * cover * body * side;
	ALBEDO = albedo;
	EMISSION = emission;
}
