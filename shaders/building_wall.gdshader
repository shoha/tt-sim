// Multi-story cutaway building wall solid draw.
// 4 user varyings (19/31 Metal slots): reuses RoomCutaway's GPU per-side stub/whole texture and
// CORNER_M = 0.55 closed corners, adds per-floor `interior_mask` open-sky FloorLightPools domes
// (exterior outward faces keep summer sunlight; inward and interior faces read their floor's pools),
// and applies per-floor painterly FoW glaze.
shader_type spatial;
render_mode unshaded, cull_disabled;

#include "res://shaders/fow_glaze.gdshaderinc"

uniform vec3 tone : source_color = vec3(0.68, 0.62, 0.54);
uniform vec3 shade_tone : source_color = vec3(0.38, 0.36, 0.46);
// 0 plain, 1 masonry, 2 plaster, 3 wood/balustrade.
uniform int pattern = 1;
uniform sampler2D room_sides : filter_nearest, repeat_disable;
uniform float corner_m = 0.55;
uniform vec3 sun_dir = vec3(0.45, 0.72, 0.52);

instance uniform int floor_idx = 0;
instance uniform int part = 0; // 0 stub, 1 whole
instance uniform int run_row = 0;
instance uniform int side_count = 0;
instance uniform float foot_y = 0.0;
instance uniform float cut_y = 1.0;
instance uniform float top_y = 3.2;
instance uniform float apply_fow = 1.0;

const float END_INK_M = 0.045;

varying vec3 mp;
varying vec3 wp;
varying vec3 wn;
varying vec2 v_uv;

float wall_course(vec2 uv) {
	if (pattern == 1) {
		float row = floor(uv.y / 0.45);
		float len = 0.95 + 0.45 * fow_hash(vec2(row, 1.0));
		float u = uv.x / len + fow_hash(vec2(row, 2.0));
		vec2 cell = vec2(floor(u), row);
		vec2 f = vec2(fract(u) * len, fract(uv.y / 0.45) * 0.45);
		float joint = min(min(f.x, len - f.x), min(f.y, 0.45 - f.y));
		float aa = fwidth(joint) + 1e-4;
		float v = 0.82 + 0.34 * fow_hash(cell);
		return mix(0.56, v, smoothstep(0.022, 0.052 + aa, joint));
	}
	if (pattern == 2) {
		// Half-timber plaster wash.
		float wash = 0.92 + 0.12 * fow_vnoise(uv * vec2(0.8, 1.1));
		float post = abs(fract(uv.x / 2.2) - 0.5);
		float timber = 1.0 - smoothstep(0.44, 0.48, post);
		return mix(0.52, wash, timber);
	}
	if (pattern == 3) {
		return 0.88 + 0.16 * fow_vnoise(vec2(uv.x * 5.0, uv.y * 1.5));
	}
	return 1.0;
}

float side_stands(int i, ivec2 sz) {
	int ci = clamp(i, 0, sz.x - 1);
	return texelFetch(room_sides, ivec2(ci, run_row * 2 + 1), 0).r;
}

float side_state(vec3 p, out float edge) {
	edge = 1.0e3;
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
		float o = side_stands((bi + count - 1) % count, sz);
		if (o > st) {
			st = o;
			edge = corner_m - bt;
		}
	}
	if (blen - bt < corner_m && (closed || bi < count - 1)) {
		float o = side_stands((bi + 1) % count, sz);
		if (o > st) {
			st = o;
			edge = corner_m - (blen - bt);
		}
	}
	return st;
}

void vertex() {
	mp = VERTEX;
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_uv = UV;
}

void fragment() {
	float edge;
	float st = side_state(mp, edge);
	bool whole = st >= 0.999;
	if ((part == 1) != whole) {
		discard;
	}
	vec3 n = normalize(wn);
	float cv = wall_course(v_uv);
	float ndl = dot(n, normalize(sun_dir));
	float sun_w = smoothstep(-0.1, 0.45, ndl);
	vec3 own = tone * COLOR.r * cv;
	vec3 sunlit = mix(shade_tone * COLOR.r * cv, own, sun_w);
	vec3 c = sunlit;
	if (!FRONT_FACING) {
		c = shade_tone * 0.72;
	} else if (n.y > 0.7) {
		// Wall cap: pale drawn line separating stub from floor.
		c = mix(tone * 0.85, vec3(0.55, 0.52, 0.62), 0.35);
	} else {
		c = flp_shade_wall(sunlit, own, wp, n, max(wp.y - foot_y, 0.0), floor_idx);
		if (part == 1 && mp.y > cut_y) {
			float aa = fwidth(edge) + 1e-4;
			c *= mix(0.35, 1.0, smoothstep(END_INK_M - aa, END_INK_M + aa, edge));
		}
	}
	if (apply_fow > 0.5) {
		// Sample FoW slightly in front of vertical wall faces while keeping horizontal caps centered.
		vec2 n_xz = length(n.xz) > 0.2 ? normalize(n.xz) * 0.22 : vec2(0.0);
		vec2 sample_xz = wp.xz + n_xz;
		c = fow_apply_glaze(c, sample_xz, floor_idx);
	}
	ALBEDO = c;
}
