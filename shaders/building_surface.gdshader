// Multi-story painted building and yard surface shader.
// 4 user varyings (19/31 Metal slots): renders open-sky summer daylight outdoors,
// `interior_mask`-gated per-floor FloorLightPools indoors (zero cross-floor bleed), and
// painterly ink-wash/parchment FoW glaze.
shader_type spatial;
render_mode cull_back, specular_disabled, ambient_light_disabled;

#include "res://shaders/fow_glaze.gdshaderinc"

uniform vec3 base_lit : source_color = vec3(0.72, 0.62, 0.48);
uniform vec3 base_shade : source_color = vec3(0.36, 0.34, 0.44);
// 0 plain/stone, 1 flagstone, 2 tavern wood planks, 3 summer meadow grass, 4 terracotta roof tiles.
uniform int pattern = 0;

instance uniform int floor_idx = 0;
instance uniform float indoor_surface = 0.0;
instance uniform float apply_fow = 1.0;

varying vec3 v_wp;
varying vec3 v_wn;
varying vec2 v_uv;
varying vec4 v_col;

float surface_pattern(vec2 p, int pat) {
	if (pat == 1) {
		// Flagstone slabs with dark mortar joints.
		vec2 g = p / vec2(0.85, 0.65);
		float row = floor(g.y);
		g.x += fract(row * 0.5) * 0.5;
		vec2 cell = floor(g);
		vec2 f = fract(g);
		float edge = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y));
		float v = 0.86 + 0.24 * fow_hash(cell);
		return mix(0.62, v, smoothstep(0.03, 0.07, edge));
	}
	if (pat == 2) {
		// Warm tavern timber floorboards.
		float board = floor(p.y / 0.28);
		float fy = fract(p.y / 0.28);
		float seam = min(fy, 1.0 - fy);
		float butt = fract((p.x + fow_hash(vec2(board, 3.0)) * 3.1) / 2.2);
		float butt_s = min(butt, 1.0 - butt);
		float grain = 0.93 + 0.14 * fow_vnoise(vec2(p.x * 1.6, p.y * 9.0));
		float var_v = 0.88 + 0.22 * fow_hash(vec2(board, floor((p.x + fow_hash(vec2(board, 3.0)) * 3.1) / 2.2)));
		return grain * var_v * mix(0.68, 1.0, smoothstep(0.02, 0.08, min(seam, butt_s * 3.5)));
	}
	if (pat == 3) {
		// Summer meadow dry-brush washes.
		float n1 = fow_vnoise(p * 0.35);
		float n2 = fow_vnoise(p * 1.8 + vec2(4.2, 1.7));
		return 0.84 + 0.22 * n1 + 0.10 * n2;
	}
	if (pat == 4) {
		// Pitched roof terracotta shingle courses.
		vec2 g = p * vec2(2.6, 3.2);
		float row = floor(g.y);
		g.x += fract(row * 0.5) * 0.5;
		vec2 f = fract(g);
		float v = 0.84 + 0.28 * fow_hash(floor(g));
		float lip = smoothstep(0.04, 0.14, f.y);
		return v * mix(0.68, 1.0, lip);
	}
	return 0.94 + 0.12 * fow_vnoise(p * 1.5);
}

void vertex() {
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_uv = UV;
	v_col = COLOR;
}

void fragment() {
	ALBEDO = vec3(1.0);
	ROUGHNESS = 1.0;
}

void light() {
	if (LIGHT_IS_DIRECTIONAL) {
		vec3 n = normalize(v_wn);
		float pat = surface_pattern(pattern == 4 ? v_uv * 10.0 : v_wp.xz, pattern);
		float ndl = dot(n, LIGHT);
		float lit_w = smoothstep(-0.08, 0.35, ndl) * mix(0.25, 1.0, ATTENUATION);
		vec3 own_lit = base_lit * v_col.rgb * pat;
		vec3 own_shd = base_shade * v_col.rgb * pat;
		vec3 sunlit = mix(own_shd, own_lit, lit_w);
		vec3 col = flp_shade_floor(sunlit, own_lit, v_wp.xz, floor_idx, indoor_surface);
		if (apply_fow > 0.5) {
			col = fow_apply_glaze(col, v_wp.xz, floor_idx);
		}
		DIFFUSE_LIGHT += col;
	}
}
