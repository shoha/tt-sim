// Drifting soft cloud shadows: 2 cheap world-XZ value noises (~30-45 m broad soft patches),
// zero texture fetches, zero varyings. Driven by global uniform vec4 cloud_shadow:
//   x = spatial frequency (~0.026 -> ~38 m patches),
//   y = strength (0 off, 0.08..0.18 in daylight),
//   z, w = noise-space drift offset (from Wind.clock() / PainterLife.clock_override).
#ifndef PAINTER_CLOUD_SHADOW_INC
#define PAINTER_CLOUD_SHADOW_INC

global uniform vec4 cloud_shadow;

float cs_vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	vec4 ix = fract(vec4(i.x, i.x + 1.0, i.x, i.x + 1.0) * 0.1031);
	vec4 iy = fract(vec4(i.y, i.y, i.y + 1.0, i.y + 1.0) * 0.1030);
	vec4 d = ix * (iy + 33.33) + iy * (ix + 33.33);
	vec4 h = fract((ix + iy + d) * (ix + d));
	return mix(mix(h.x, h.y, u.x), mix(h.z, h.w, u.x), u.y);
}

float cloud_shadow_factor(vec2 world_xz) {
	if (cloud_shadow.y <= 0.001) {
		return 0.0;
	}
	vec2 q = world_xz * cloud_shadow.x - cloud_shadow.zw;
	vec2 q2 = vec2(q.x * 1.7 + 17.3 + cloud_shadow.z * 0.15, q.y * 1.7 - 9.1 + cloud_shadow.w * 0.15);
	float n = cs_vnoise(q) * 0.72 + cs_vnoise(q2) * 0.28;
	return smoothstep(0.42, 0.78, n) * cloud_shadow.y;
}

#endif
