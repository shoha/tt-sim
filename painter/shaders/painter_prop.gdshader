shader_type spatial;
render_mode cull_disabled, specular_disabled, ambient_light_disabled;

/*
 * Painted furnishing (a settlement prop under the Painted look)
 * ============================================================
 *
 * The street furniture of a dressed village (AuthoredSettlements: crates, barrels, carts, stalls,
 * wells, signposts, lamp posts, haystacks, laundry, benches ...) in the sheet's colors, instead of
 * Classic's saturated vertex colors. A prop's parts keep the color procgen painted them from the
 * prop's own palette (one tone of wood, hay, accent, stone and cloth drawn per seed), and that
 * paint says which of eight sheet ramps a vertex takes (prop_tone: wood the timber's, hay the
 * thatch's, a red, orange or pink paint the clay, a green the turf, a blue, teal or violet the
 * slate, a cream or white the plaster, a gray the wall stone), so winter, dusk and grimdark tone a
 * village's props as they tone its houses, and a market is still red, blue, green and gold cloth
 * over honey wood. How light or dark the paint is picks the ramp's variant (the sheet's two
 * lightnesses of each role), so two barrels are never the same brown; broad soft patches and a few
 * soft brush streaks break each part's one tone into a few dabs, a fold line gives the edges a
 * confident ink, and in winter what faces up wears the roofs' shared snow layer as a soft cap
 * (painter_snow.gdshaderinc).
 *
 * The selector light of the plants and buildings (painter_selector, painter_structure): ALBEDO
 * white, the ambient off, light() picks the shade, middle or lit color from N.L and the sun's
 * ATTENUATION, so a prop reads tt-sim's one directional shadow map. Seen from both sides (a
 * single-sided cloth or a plank), the normal turned to the eye's side. No fragment is ever cut
 * away: a prop is a handful of boxes, so a scalloped outline would only chew its corners.
 *
 * Cost: two 3D value noises and one streak noise a fragment, no texture reads.
 *
 * MANAGED BY: PainterVillage (painter/painter_village.gd).
 */

#include "res://painter/shaders/painter_noise.gdshaderinc"
#include "res://painter/shaders/light_pool.gdshaderinc"
#include "res://painter/shaders/painter_snow.gdshaderinc"
#include "res://painter/shaders/painter_air.gdshaderinc"

// LINEAR [shade0, mid0, lit0, shade1, mid1, lit1] for each of the eight tones: 0 timber, 1 wall
// stone, 2 thatch, 3 clay, 4 turf, 5 slate, 6 plaster, 7 spare (the thatch's again).
uniform vec3 ramps[48];
// The structure snow's switch (1 in winter, PainterBuildings.snow_switch) and the snow's LINEAR
// [shade, mid, lit].
uniform float snow = 0.0;
uniform vec3 snow_ramp[3];
// The N.L where the shade, middle and lit steps meet (sheet tone-lo, tone-hi).
uniform float tone_lo = -0.08;
uniform float tone_hi = 0.48;
// How much of the key's light the faces show (PainterScene.key_lit()): through the blue hour every
// face fades to its shade color, so a flat face never pops as the swinging key's terminator
// crosses it.
uniform float key_lit = 1.0;
// How far a cast shadow steps a face into its shade color.
uniform float cast_amount = 0.94;
// -1: the tone comes from the paint; else every vertex takes this tone (a stone part, a hay part).
uniform int force_tone = -1;
// The patches (1/m, how much of them shows), the streaks (1/m) and the fold line's strength.
uniform float patch_freq = 1.7;
uniform float patch_mix = 0.7;
uniform float streak_freq = 2.6;
uniform float ink = 0.4;
// How much of a vertex's own lightness picks the ramp's variant (the rest is the patches').
uniform float paint_mix = 0.65;
// Wet-bank darkening within 0.35 m above waterline when water_present (PainterSurfaces._bind_wet(),
// 0 new Metal varyings).
uniform sampler2D water_weights : hint_default_black, filter_linear, repeat_disable;
uniform bool water_present = false;
uniform sampler2D water_level_map : hint_default_black, filter_linear, repeat_disable;
uniform bool water_level_map_present = false;
uniform vec2 layer_grid_origin = vec2(0.0);
uniform vec2 layer_grid_step = vec2(0.25);

const float WET_BANK_HEIGHT_M = 0.35;
const vec3 WET_BANK_TINT = vec3(0.60, 0.54, 0.45);

varying vec3 v_wp;
varying vec3 v_wn;
varying flat int v_tone;
varying flat float v_paint;

varying vec3 f_n;
varying vec3 f_shd;
varying vec3 f_mid;
varying vec3 f_lit;
varying float f_wob;
// x: half the width of the light's steps, y: how far the wobble moves them (soft on snow).
varying vec2 f_soft;

// The sheet ramp a part's paint takes (the paint as the recipe wrote it, sRGB-like numbers).
int prop_tone(vec3 c) {
	float hi = max(c.r, max(c.g, c.b));
	float lo = min(c.r, min(c.g, c.b));
	float sat = hi > 0.001 ? (hi - lo) / hi : 0.0;
	if (sat < 0.18) {
		return hi > 0.85 ? 6 : 1;
	}
	float d = max(hi - lo, 0.001);
	float h;
	if (hi == c.r) {
		h = mod((c.g - c.b) / d, 6.0);
	} else if (hi == c.g) {
		h = (c.b - c.r) / d + 2.0;
	} else {
		h = (c.r - c.g) / d + 4.0;
	}
	h *= 60.0;
	// Wood: the honey and brown of oak boards.
	if (h >= 18.0 && h < 36.0 && sat < 0.66 && hi < 0.88) {
		return 0;
	}
	// Hay, straw and gold.
	if (h >= 36.0 && h < 65.0) {
		return 2;
	}
	if (h >= 65.0 && h < 165.0) {
		return 4;
	}
	if (h >= 165.0 && h < 330.0) {
		return 5;
	}
	return 3;
}

void vertex() {
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wn = normalize(mat3(MODEL_MATRIX) * NORMAL);
	v_tone = force_tone >= 0 ? force_tone : prop_tone(COLOR.rgb);
	// 0 for a dark paint, 1 for a light one (oak runs about 0.62 to 0.86, hay and cloth above).
	// Wood's paints run darker (the fences' 0.45, posts 0.24, boards 0.81): its own span, so a
	// fence takes the middle of the honey ramp and not its darkest variant.
	float top = max(COLOR.r, max(COLOR.g, COLOR.b));
	v_paint = v_tone == 0 ? clamp((top - 0.2) / 0.62, 0.0, 1.0) : clamp((top - 0.6) / 0.32, 0.0, 1.0);
}

void fragment() {
	ALBEDO = vec3(1.0);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
	vec3 n = normalize(v_wn);
	if (!FRONT_FACING) {
		n = -n;
	}
	vec3 wp = v_wp;
	float pn = mix(p_noise(wp * patch_freq + 7.0), p_noise(wp * patch_freq * 3.1 + 21.0), 0.3);
	float patch = mix(0.5, smoothstep(0.36, 0.64, pn), patch_mix);
	float variant = mix(patch, v_paint, paint_mix);
	// Soft streaks along a part's grain: the wood's, and a cloth's folds (a dab lighter or darker).
	float streak = be_cut(vec2(wp.y * streak_freq * 0.6, (wp.x + wp.z) * streak_freq * 0.9 + wp.y * 0.2));
	float dark = max(-streak, 0.0) * 0.14;
	float light = max(streak, 0.0) * 0.16;
	// The fold line: where the shading normal turns within a pixel (a box's edge, a lid's lip).
	dark += smoothstep(0.2, 0.6, length(fwidth(NORMAL))) * ink;
	// Snow on what faces up (winter): the roofs' shared layer (painter_snow.gdshaderinc), a soft
	// thick cap: its top lit and swelling, the light turning over it in soft dabs, and where a part
	// curves away from the sky (a haystack's shoulder, a barrel's rim) its edge rounds off into the
	// blue shade, never a scalloped patch. Where it lies, and its rim, is the snow law (card
	// snow-one-law), as on a roof, a coping and a boulder. A prop is small: the layer's frame is the
	// world's at 1.6 times, so a swell is a crate's size.
	float cover = 0.0;
	vec4 sp = vec4(0.0, 0.0, 0.5, 0.0);
	float rim = 0.0;
	if (snow > 0.0 && snow_hold(snow, n.y) > 0.0) {
		vec2 sf = wp.xz * 1.6;
		vec3 law = snow_law(snow, n.y, wp, false);
		cover = law.x;
		sp = snow_paint(sf, 1.0);
		rim = law.z;
		vec3 roll = snow_roll(SNOW_FAR, SNOW_FAR, sf);
		vec2 flat_n = n.xz;
		vec2 away = length(flat_n) > 0.05 ? normalize(flat_n) : vec2(0.7071);
		n = normalize(n + vec3(away.x, 0.0, away.y) * (roll.x + rim * 0.6) * cover);
	}
	dark = clamp(dark * (1.0 - cover), 0.0, 0.7);
	light = clamp(light * (1.0 - cover), 0.0, 0.6);
	vec2 sm = snow_marks(cover, sp, rim * 0.5, 0.0);
	dark = clamp(dark + sm.x, 0.0, 0.7);
	light = clamp(light + sm.y, 0.0, 0.6);
	int base = v_tone * 6;
	vec3 shd = mix(ramps[base], ramps[base + 3], variant);
	vec3 mid = mix(ramps[base + 1], ramps[base + 4], variant);
	vec3 lit = mix(ramps[base + 2], ramps[base + 5], variant);
	shd = mix(shd, snow_ramp[0], cover);
	mid = mix(mid, snow_ramp[1], cover);
	lit = mix(lit, snow_ramp[2], cover);
	vec3 deep = shd * 0.82;
	vec3 o_shd = mix(mix(shd, deep, dark), mid, light * 0.5);
	vec3 o_mid = mix(mix(mid, shd, dark), lit, light * 0.6);
	vec3 o_lit = mix(mix(lit, mid, dark), lit * 1.06, light);
	vec3 p_lit = snow_warm(o_lit, sp.w * cover);
	vec3 p_shd = mix(o_shd, snow_sky_shade(o_shd, o_mid, clamp(n.y, 0.0, 1.0) * (1.0 - rim)), cover);
	vec3 p_mid = o_mid;
	if (water_present) {
		vec2 wsize = vec2(textureSize(water_weights, 0));
		vec2 muv = ((wp.xz - layer_grid_origin) / max(layer_grid_step, vec2(1e-4)) + 0.5) / max(wsize, vec2(1.0));
		if (muv.x >= 0.0 && muv.x <= 1.0 && muv.y >= 0.0 && muv.y <= 1.0) {
			float wet = textureLod(water_weights, muv, 0.0).a;
			if (wet > 0.15) {
				float wet_n = (p_noise(wp * 3.1 + vec3(17.0, 5.0, 29.0)) - 0.5) * 0.10;
				float horiz_k = smoothstep(0.28, 0.52, wet + wet_n * 1.4);
				float vert_k = 1.0;
				if (water_level_map_present) {
					float wl = textureLod(water_level_map, muv, 0.0).r;
					if (wl > -900.0) {
						float above_m = wp.y - wl;
						vert_k = 1.0 - smoothstep(WET_BANK_HEIGHT_M * 0.55, WET_BANK_HEIGHT_M, above_m + wet_n);
					} else {
						vert_k = 0.0;
					}
				}
				float wet_band = clamp(horiz_k * vert_k, 0.0, 1.0);
				if (wet_band > 0.001) {
					vec3 dark_mul = mix(vec3(1.0), WET_BANK_TINT, wet_band);
					p_shd *= dark_mul;
					p_mid *= dark_mul;
					float rim_k = wet_band * smoothstep(0.45, 0.88, n.y) * 0.14;
					p_lit = p_lit * dark_mul * (1.0 + rim_k);
				}
			}
		}
	}
	f_lit = p_lit;
	f_shd = p_shd;
	f_mid = p_mid;
	f_n = n;
	f_wob = mix(p_noise(wp * 1.7 + 5.0), sp.z, cover);
	f_soft = vec2(mix(0.01, 0.06, cover), mix(0.12, 0.32, cover));
}

void light() {
	if (LIGHT_IS_DIRECTIONAL) {
		vec3 lw = normalize((INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz);
		float cast = 1.0 - smoothstep(0.45, 0.55, ATTENUATION + (f_wob - 0.5) * 0.2);
		float x = dot(normalize(f_n), lw) + (f_wob - 0.5) * f_soft.y;
		vec3 col = mix(f_shd, f_mid, smoothstep(tone_lo - f_soft.x, tone_lo + f_soft.x, x));
		col = mix(col, f_lit, smoothstep(tone_hi - f_soft.x, tone_hi + f_soft.x, x));
		col = mix(f_shd, col, key_lit);
		col = mix(col, f_shd, cast * cast_amount);
		vec3 out_col = lp_paint(col, lp_read(v_wp, f_n), col);
		DIFFUSE_LIGHT += painter_air_apply(out_col, v_wp, INV_VIEW_MATRIX, PROJECTION_MATRIX);
	}
}
