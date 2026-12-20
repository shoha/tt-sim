// Multi-story cutaway wall ghost depth pre-pass (1st pass of 2-pass glass ghosting).
// 1 user varying (16/31 Metal slots); instance uniforms match building_wall_ghost.gdshader's order.
shader_type spatial;
render_mode unshaded, cull_back, blend_mix, depth_draw_always;

uniform sampler2D room_sides : filter_nearest, repeat_disable;
uniform float corner_m = 0.55;

instance uniform int floor_idx = 0;
instance uniform int run_row = 0;
instance uniform int side_count = 0;
instance uniform float cut_y = 1.0;
instance uniform float top_y = 3.2;
instance uniform float apply_fow = 1.0;

varying vec3 mp;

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
}

void fragment() {
	if (mp.y < cut_y + 0.005) {
		discard;
	}
	if (side_state(mp) >= 0.999) {
		discard;
	}
	ALBEDO = vec3(0.0);
	ALPHA = 0.0;
}
