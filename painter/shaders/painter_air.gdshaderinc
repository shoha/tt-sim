// Inline opaque-shader fallback for PainterAir (valley air + far darks in OKLab).
//
// Active ONLY when PainterAir selects Mode.INLINE_FALLBACK (Forward Mobile, which lacks
// POST_OPAQUE compositor callbacks and color-target STORAGE_BIT, and Forward+ with MSAA 2x/4x/8x
// on Godot 4.7.2 Metal where MSAA resolve overwrites POST_OPAQUE). Under Forward+ MSAA 0x,
// `painter_air_look.w` is 0.0 so this function returns immediately in a single uniform branch while
// PainterAir's POST_OPAQUE compute pass draws.
//
// Zero new varyings: callers pass world Y (from existing varying or INV_VIEW_MATRIX * VERTEX) and
// view depth (-VERTEX.z) inside light()/fragment(). Only opaque Painted shaders include this file;
// water, elevated WaterLayer, BallisticWaterfall, mist, and GridOverlay never include it, ensuring
// zero over-glazing and zero MSAA 4x depth halos.
#ifndef PAINTER_AIR_INC
#define PAINTER_AIR_INC

// (air.x, air.y, air.z, share)
global uniform vec4 painter_air_air;
// (top, falloff, glow, warmth)
global uniform vec4 painter_air_valley;
// (dark.x, dark.y, dark.z, darks)
global uniform vec4 painter_air_dark;
// (far_near, far_far, knee, debug)
global uniform vec4 painter_air_band;
// (mode, strength * relief, gold_chroma, inline_active [0 = off/compositor, 1 = inline])
global uniform vec4 painter_air_look;
// (haze_L, haze_a, haze_b, sun_scatter_strength)
global uniform vec4 painter_air_haze;
// (to_sun.x, to_sun.y, to_sun.z, sun_weight) mirrored from FoliageLight.last_sun
global uniform vec4 painter_air_sun;

vec2 pair_hue_mix(vec2 ab, vec2 tgt, float w) {
	vec2 m = mix(ab, tgt, w);
	float c = mix(length(ab), length(tgt), w);
	float lm = length(m);
	return lm > 1e-5 ? m * (c / lm) : tgt * (c / max(length(tgt), 1e-5));
}

vec2 pair_chroma_cap(vec2 was, vec2 now, float cap) {
	float c = length(now);
	float most = max(cap, length(was));
	return cap > 0.0 && c > most ? now * (most / c) : now;
}

vec3 pair_shade_light(vec3 lab, vec2 tgt, float kq, float w, float warm) {
	float s = 1.0 - smoothstep(0.38, 0.72, lab.x);
	vec3 o = lab;
	o.x = lab.x + kq * w * s * 0.16;
	o.x = mix(o.x, 0.62, min(kq * w * 0.15, 1.0));
	o.yz = pair_hue_mix(lab.yz, tgt, min(kq * w * s * 0.9 * (1.0 - 0.6 * warm), 1.0));
	return o;
}

vec3 pair_golden_light(vec3 lab, vec2 tgt, float kq, float w, float warm) {
	float lit = smoothstep(0.42, 0.75, lab.x);
	float g = kq * w * lit;
	vec3 o = lab;
	o.yz = pair_chroma_cap(lab.yz, lab.yz + tgt * (g * 0.85 * (1.0 - 0.6 * warm)), painter_air_look.z);
	o.x = lab.x + min(g * 0.8, 1.0) * max(painter_air_air.x - lab.x, 0.0);
	return o;
}

vec3 pair_light_haze(vec3 lab, vec2 tgt, float kq, float w) {
	float s = 1.0 - smoothstep(0.45, 0.80, lab.x);
	float h = min(kq * (0.08 + 0.3 * w) * (0.7 + 0.6 * s), 1.0);
	vec3 o = lab;
	o.x = mix(lab.x, max(painter_air_air.x, 0.80), h);
	o.yz = pair_hue_mix(lab.yz, tgt, h);
	return o;
}

vec3 pair_to_lab(vec3 c) {
	c = max(c, vec3(0.0));
	vec3 lms = pow(
		max(
			vec3(
				0.4122214708 * c.r + 0.5363325363 * c.g + 0.0514459929 * c.b,
				0.2119034982 * c.r + 0.6806995451 * c.g + 0.1073969566 * c.b,
				0.0883024619 * c.r + 0.2817188376 * c.g + 0.6299787005 * c.b
			),
			vec3(1e-7)
		),
		vec3(1.0 / 3.0)
	);
	return vec3(
		0.2104542553 * lms.x + 0.7936177850 * lms.y - 0.0040720468 * lms.z,
		1.9779984951 * lms.x - 2.4285922050 * lms.y + 0.4505937099 * lms.z,
		0.0259040371 * lms.x + 0.7827717662 * lms.y - 0.8086757660 * lms.z
	);
}

vec3 pair_to_rgb(vec3 lab) {
	float l = lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z;
	float m = lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z;
	float s = lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z;
	l = l * l * l;
	m = m * m * m;
	s = s * s * s;
	return vec3(
		4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
		-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
		-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
	);
}

// Applies perspective radial aerial recession in OKLab (shared by opaque perspective PainterAir
// and perspective-only distant water recession).
vec3 pair_apply_persp_haze(vec3 o, vec3 to_px, float view_dist, float lum_v, float t) {
	float air_w = t * mix(0.35, 1.0, max(painter_air_dark.w, painter_air_air.w));
	float sun_align = max(dot(to_px, painter_air_sun.xyz) / max(view_dist, 1e-4), 0.0);
	float s2 = sun_align * sun_align;
	float scatter = (s2 * s2) * painter_air_haze.w * painter_air_sun.w;
	vec3 tgt = mix(
		mix(painter_air_haze.xyz, painter_air_dark.xyz, 0.35),
		vec3(min(max(painter_air_haze.x, painter_air_air.x) + 0.06, 0.96), mix(painter_air_haze.yz, painter_air_air.yz, 0.55)),
		min(scatter * 0.85, 1.0)
	);
	float dark_boost = 1.0 - smoothstep(0.0, painter_air_band.z * 1.4, lum_v);
	o.yz *= (1.0 - min(air_w * 0.42, 0.55));
	float lift_k = min(air_w * (0.28 + 0.24 * dark_boost + 0.16 * scatter), 0.72);
	o.x = mix(o.x, max(o.x * 0.75 + tgt.x * 0.25, tgt.x), lift_k * 0.78);
	o.yz = mix(o.yz, tgt.yz, lift_k);
	return o;
}

// Applies PainterAir inline when enabled (`painter_air_look.w > 0.5`) for both orthographic table
// cameras (`proj[3][3] > 0.5`) and perspective EyeView / PerspectiveOrbitView cameras
// (`proj[3][3] < 0.5`). Works in both light() and fragment() with zero extra varyings.
vec3 painter_air_apply(vec3 rgb, vec3 world_pos, mat4 inv_view, mat4 proj) {
	if (painter_air_look.w <= 0.5) {
		return rgb;
	}
	bool persp = proj[3][3] < 0.5;
	float world_y = world_pos.y;
	vec3 to_px = world_pos - inv_view[3].xyz;
	float view_dist = persp ? length(to_px) : dot(to_px, -inv_view[2].xyz);
	float k = 0.0;
	if (world_y < painter_air_valley.x && painter_air_air.w > 0.0) {
		float vf = persp
			? smoothstep(max(painter_air_band.x - 4.0, 0.0), painter_air_band.x + 12.0, view_dist)
			: 1.0;
		if (vf > 1e-4) {
			k = min(
				1.0 - exp((world_y - painter_air_valley.x) * painter_air_valley.y),
				painter_air_air.w
			) * vf;
		}
	}
	float t = 0.0;
	if (painter_air_band.y > painter_air_band.x + 0.01) {
		t = clamp(
			(view_dist - painter_air_band.x) / (painter_air_band.y - painter_air_band.x), 0.0, 1.0
		);
		t = t * t * (3.0 - 2.0 * t);
	}
	int dbg = int(painter_air_band.w + 0.5);
	if (dbg == 0 && k <= 1e-4 && t <= 1e-4) {
		return rgb;
	}
	float lum_v = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
	if (dbg == 1) {
		return mix(
			vec3(lum_v * 0.5),
			vec3(0.0, 0.45, 1.0),
			0.8 * k / max(painter_air_air.w, 0.001)
		);
	}
	if (dbg == 2) {
		float line = fract(t * 4.0) < 0.03 ? 0.25 : 1.0;
		return vec3(t, 0.12, 1.0 - t) * line;
	}
	vec3 lab = pair_to_lab(rgb);
	vec3 o = lab;
	if (persp) {
		if (k > 1e-4) {
			float kv = k * min(painter_air_look.y * 0.55, 1.0);
			float lit_s = smoothstep(0.35, 0.78, o.x);
			o.x = mix(o.x, max(o.x, painter_air_air.x), kv * (0.35 + 0.35 * lit_s));
			o.yz = mix(o.yz, painter_air_air.yz, kv * 0.75);
		}
		if (t > 1e-4) {
			o = pair_apply_persp_haze(o, to_px, view_dist, lum_v, t);
		}
	} else {
		int look = int(painter_air_look.x + 0.5);
		if (k > 1e-4) {
			if (look == 0) {
				float rel = clamp(lab.x / max(painter_air_air.x, 0.001), 0.0, 1.0);
				o.yz = lab.yz + painter_air_air.yz * (k * rel * painter_air_valley.w);
				o.x = lab.x
					+ min(k * painter_air_valley.z, 1.0) * max(painter_air_air.x - lab.x, 0.0) * rel * rel;
			} else {
				float kn = k / max(painter_air_air.w, 0.001);
				float kq = kn * sqrt(kn) * painter_air_look.y;
				float ca = length(painter_air_air.yz);
				vec2 dir = painter_air_air.yz / max(ca, 1e-5);
				float warm = clamp(dot(lab.yz, dir) / 0.06, 0.0, 1.0);
				float w = 0.6 + 0.5 * painter_air_air.w;
				if (look == 1) {
					o = pair_shade_light(lab, dir * max(ca * 1.4, 0.10), kq, w, warm);
				} else if (look == 2) {
					o = pair_golden_light(lab, dir * max(ca, 0.09), kq, w, warm);
				} else if (look == 3) {
					o = pair_light_haze(lab, dir * max(ca, 0.06), kq, painter_air_air.w);
				} else {
					float lit = smoothstep(0.42, 0.75, lab.x);
					o = pair_golden_light(lab, dir * max(ca, 0.09), kq, w, warm);
					o = pair_light_haze(o, dir * max(ca, 0.06), kq * (1.0 - 0.5 * lit), painter_air_air.w);
				}
			}
		}
		float far_k = painter_air_dark.w * t;
		float kd = far_k * (1.0 - smoothstep(0.0, painter_air_band.z, lum_v));
		o.x = mix(o.x, max(o.x, painter_air_dark.x), kd);
		o.yz = mix(o.yz, painter_air_dark.yz, kd);
		// Broadened orthographic aerial recession: matches PainterAir.GLSL compute pass.
		o.yz *= (1.0 - far_k * 0.14);
		float mid_k = far_k * 0.08 * smoothstep(0.06, 0.28, lum_v);
		o.x = mix(o.x, painter_air_haze.x, mid_k);
		o.yz = mix(o.yz, painter_air_haze.yz, mid_k);
	}
	return max(pair_to_rgb(o), vec3(0.0));
}

// Perspective-only radial aerial recession for distant water surfaces (EyeView &
// PerspectiveOrbitView). Orthographic views (`proj[3][3] >= 0.5`) return `rgb` untouched and
// valley air (`k`) is skipped so water never over-glazes in ortho or foreground while distant
// basins recede cleanly into horizon haze.
vec3 painter_air_apply_perspective(vec3 rgb, vec3 world_pos, mat4 inv_view, mat4 proj) {
	if (painter_air_look.w <= 0.5 || proj[3][3] >= 0.5) {
		return rgb;
	}
	vec3 to_px = world_pos - inv_view[3].xyz;
	float view_dist = length(to_px);
	float t = 0.0;
	if (painter_air_band.y > painter_air_band.x + 0.01) {
		t = clamp(
			(view_dist - painter_air_band.x) / (painter_air_band.y - painter_air_band.x), 0.0, 1.0
		);
		t = t * t * (3.0 - 2.0 * t);
	}
	if (t <= 1e-4) {
		return rgb;
	}
	float lum_v = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
	vec3 o = pair_apply_persp_haze(pair_to_lab(rgb), to_px, view_dist, lum_v, t);
	return max(pair_to_rgb(o), vec3(0.0));
}

#endif
