// Multi-story cutaway wall ghost color pass (2nd pass of 2-pass glass ghosting, matching
// room_wall_ghost.gdshader's GHOST_ALPHA = 0.10 / GHOST_TOP_ALPHA = 0.30).
// 3 user varyings (18/31 Metal slots).
shader_type spatial;
render_mode unshaded, cull_back, blend_mix, depth_draw_never;

#include "res://shaders/fow_glaze.gdshaderinc"

uniform vec3 tone : source_color = vec3(0.68, 0.62, 0.54);
uniform sampler2D room_sides : filter_nearest, repeat_disable;
uniform float corner_m = 0.55;

instance uniform int floor_idx = 0;
instance uniform int run_row = 0;
instance uniform int side_count = 0;
instance uniform float cut_y = 1.0;
instance uniform float top_y = 3.2;
instance uniform float apply_fow = 1.0;

const float GHOST_ALPHA = 0.10;
const float GHOST_TOP_ALPHA = 0.30;
const float GHOST_TOP_INK = 0.45;
const vec3 GHOST_INK = vec3(0.0080, 0.0074, 0.0115);
const float GHOST_TOP_M = 0.08;

varying vec3 mp;
varying vec3 wp;
varying vec3 wn;

float side_stands(int i, ivec2 sz) {
	int ci = clamp(i, 0, sz.x - 1);
	return texelFetch(room_sides, ivec2(ci, run_row * 2 + 1), 0).r;
}

float side_state(vec3 p) {
	if (side_count <= 0) {
		return 1.0;
	}
	ivec2 sz = textureSize(room_sides, 0);
	if (sz.x <= 0 || run_row < 0 || run_row * 2 + 1 >= sz.y) {
		return 1.0;
	}
	int count = min(side_count, sz.x);
	float best = 1.0e9;
	int bi = 0;
	float bt = 0.0;
	float blen = 1.0;
	for (int i = 0; i < count; i++) {
		vec4 s = texelFetch(room_sides, ivec2(i, run_row * 2), 0);
		vec2 ab = s.zw - s.xy;
		float len = max(length(ab), 1.0e-4);
		float t = dot(p.xz - s.xy, ab) / len;
		float d = distance(p.xz, s.xy + ab * clamp(t / len, 0.0, 1.0));
		if (d < best) {
			best = d;
			bi = i;
			bt = t;
			blen = len;
		}
	}
	bool closed = texelFetch(room_sides, ivec2(0, run_row * 2 + 1), 0).g > 0.5;
	float st = side_stands(bi, sz);
	if (bt < corner_m && (closed || bi > 0)) {
		st = max(st, side_stands((bi + count - 1) % count, sz));
	}
	if (blen - bt < corner_m && (closed || bi < count - 1)) {
		st = max(st, side_stands((bi + 1) % count, sz));
	}
	return st;
}

void vertex() {
	mp = VERTEX;
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	if (mp.y < cut_y + 0.005) {
		discard;
	}
	float st = side_state(mp);
	if (st >= 0.999) {
		discard;
	}
	vec3 n = normalize(wn);
	vec3 c = tone * COLOR.r;
	float top = max(smoothstep(0.6, 0.8, n.y), step(top_y - GHOST_TOP_M, mp.y));
	vec3 g = mix(c, mix(c, GHOST_INK, GHOST_TOP_INK), top);
	float a = mix(GHOST_ALPHA, GHOST_TOP_ALPHA, top);
	if (apply_fow > 0.5 && fow_on > 0.5) {
		vec2 ve = fow_sample(wp.xz, floor_idx);
		// Keep unexplored cut walls invisible so ghosting never reveals hidden room shapes.
		a *= smoothstep(0.15, 0.65, ve.y);
	}
	ALBEDO = mix(g, c, st);
	ALPHA = mix(a, 1.0, st);
}
