/*
 * The painted look of a pack token (TokenToon, Settings > Graphics > "Token shading"). One
 * ShaderMaterial per source BaseMaterial3D of a pack token's mesh: the source's albedo (color,
 * texture, vertex color), emission, alpha mode and culling are kept, and the lighting is
 * replaced by three soft bands, so photographic PBR packs, chunky vertex-color art and user
 * imports read as one painted family beside the avatar kit and the painted plants.
 *
 * - Bands. The wrapped light term (NdotL, with the cast shadow folded in) goes through two soft
 *   steps: shade, mid, lit. The lit band is a gain of 0.92 on the light (1.05 and 1.18 were
 *   tried: the sun hits a top face at about 0.7 of full, so a flat 1.05 washed the bear from tan
 *   to peach and the cutout leaves to lime), and the albedo passes a luminance knee first (hue
 *   kept), so a pale model stays pale instead of clipping to white in sun.
 * - Shade tint, per source. The shade band is darker AND shifted: a violet for a warm albedo, a
 *   deeper blue-indigo for a cool one, scaled by how saturated the albedo is (a gray-blue stays
 *   blue and light, never a heavy violet; a saturated orange gets a clear violet). It is
 *   added through SPECULAR_LIGHT, which the engine adds after the albedo multiply: a plain
 *   multiplier cannot put blue into an orange whose blue channel is near zero. The tint is read
 *   from the fragment's own ALBEDO, so a uniform material gets its average albedo's tint and a
 *   textured one gets the tint of the color under each fragment (no seams).
 * - Rim. A light, warm rim, weaker on pale surfaces.
 *
 * Variants are made by prepending defines (TokenToon builds them once, immutable): MODE_SCISSOR
 * (alpha cutout), MODE_BLEND (alpha blend, with the per-mesh `fade` instance uniform the GM-hidden
 * 40 percent state drives), CULL_OFF (double-sided). Skinning needs nothing here: the engine skins
 * VERTEX and NORMAL before a shader sees them.
 */

shader_type spatial;
#ifdef CULL_OFF
render_mode cull_disabled;
#endif
#include "res://painter/shaders/light_pool.gdshaderinc"
#include "res://painter/shaders/painter_air.gdshaderinc"

// Published by PainterScene.take() from the active mood at the live sun elevation.
global uniform vec4 painted_token_shade;
global uniform vec4 painted_token_lit;
global uniform vec4 painted_token_tone;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_tex = false;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform vec3 uv1_scale = vec3(1.0);
uniform vec3 uv1_offset = vec3(0.0);
uniform bool use_vertex_color = false;
uniform bool vertex_color_srgb = false;
uniform sampler2D emission_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform bool use_emission_tex = false;
uniform vec3 emission_color : source_color = vec3(0.0);
uniform float emission_energy = 1.0;
uniform float alpha_cutoff = 0.5;
#ifdef MODE_BLEND
// The GM-hidden token's alpha, set per mesh instance (the material is shared by every token that
// shares its source).
instance uniform float fade = 1.0;
#endif

group_uniforms look;
// Gains on the light's color and energy for the three bands.
uniform float shade_gain : hint_range(0.0, 1.0) = 0.38;
uniform float mid_gain : hint_range(0.0, 1.2) = 0.70;
uniform float lit_gain : hint_range(0.5, 1.5) = 0.92;
// Where the bands change on the wrapped light term (0..1), and how soft the change is.
uniform vec2 band_edges = vec2(0.16, 0.54);
uniform float band_soft : hint_range(0.01, 0.4) = 0.12;
uniform float wrap : hint_range(0.0, 1.0) = 0.35;
// A little more paint than the photographic source: saturation about the luminance.
uniform float saturation : hint_range(0.5, 1.8) = 1.10;
// Albedo luminance above the knee is compressed (hue kept), so pale models do not clip.
uniform float knee : hint_range(0.3, 1.0) = 0.66;
// The shade tint (linear colors, unit-ish, scaled by the albedo's luminance), its strength, and
// the share of it a mid-band pixel gets.
uniform vec3 warm_shade = vec3(0.50, 0.26, 0.92);
uniform vec3 cool_shade = vec3(0.14, 0.24, 0.90);
uniform float tint_strength : hint_range(0.0, 1.0) = 0.32;
uniform float mid_tint : hint_range(0.0, 1.0) = 0.20;
uniform vec3 rim_color : source_color = vec3(1.0, 0.86, 0.62);
uniform float rim_power : hint_range(0.5, 8.0) = 3.0;
uniform float rim_strength : hint_range(0.0, 1.5) = 0.24;

const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);
// Under the pools a token keeps its own hue and most of its value: the pool adds form, not paint
// (light()). Light multiplies the albedo, so every term below is a near-white light: a red flower
// stays red and green leaves stay green. The palette's steps painted over the albedo would turn a
// red flower coral and green leaves ochre and leave a teal body unlit.
// The dim key outside every pool (light energy), and how far it takes the room's indigo.
const float POOL_DIM = 0.3;
const float POOL_DIM_COOL = 0.3;
// The dim key's value on a face turned down and one turned up: a form in the dark.
const vec2 POOL_DIM_UP = vec2(0.8, 1.15);
// The side toward a source: its light energy and how far it takes the pool's colour.
const float POOL_LIT = 1.15;
const float POOL_LIT_WARM = 0.3;
// The side away from a source: the dim key times this, cooled this far toward the indigo, plus this
// much of the room's shade colour past the albedo, so the far side sinks toward the room's dark.
const float POOL_FAR = 1.0;
const float POOL_FAR_COOL = 0.55;
const float POOL_FAR_SINK = 0.5;
// The source's direction as a token takes it: toward the source along the map, and this far up
// (about 37 degrees). A pool reads as light falling from above; at the flame's own height (1.35 m)
// a flower's top faced across the light and the body seen from the camera, with the torch behind
// it, was all far side.
const float POOL_SRC_UP = 0.75;
// The terminator: where a face's turn to the source (cosine) crosses from the far side to the lit
// one, a single soft step so a round body shows one clear edge. And the pool strength over which
// the lit side comes in (the pool's dark edge lights nothing).
const vec2 POOL_TERM = vec2(-0.4, -0.1);
const vec2 POOL_REACH = vec2(0.1, 0.4);
// A thin warm rim on the silhouette's side toward the source: its power on the view angle and its
// strength in the palette's lit step.
const float POOL_RIM_POWER = 3.0;
const float POOL_RIM = 1.2;
// The share of the view rim (fragment) the token keeps under pools.
const float POOL_RIM_KEEP = 0.25;

varying vec4 v_color;
// The fragment's world position, for the light pools.
varying vec3 f_lpw;

void vertex() {
	v_color = COLOR;
}

void fragment() {
	f_lpw = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec4 c = albedo_color;
	if (use_tex) {
		c *= texture(albedo_tex, UV * uv1_scale.xy + uv1_offset.xy);
	}
	if (use_vertex_color) {
		vec3 vc = v_color.rgb;
		if (vertex_color_srgb) {
			vc = mix(vc / 12.92, pow((vc + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), vc));
		}
		c.rgb *= vc;
		c.a *= v_color.a;
	}
	float lum = dot(c.rgb, LUMA);
	vec3 col = max(mix(vec3(lum), c.rgb, saturation), vec3(0.0));
	// Luminance knee: compress the top of the range, keeping the hue.
	float l = max(dot(col, LUMA), 1e-4);
	float kneed = l <= knee ? l : knee + (1.0 - knee) * (1.0 - exp(-(l - knee) / (1.0 - knee)));
	col *= kneed / l;
	ALBEDO = col;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
	vec3 emit = emission_color;
	if (use_emission_tex) {
		emit *= texture(emission_tex, UV).rgb;
	}
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), rim_power);
	float pale = clamp(kneed, 0.0, 1.0);
	float rim_keep = lp_is_enclosed() ? POOL_RIM_KEEP : 1.0;
	EMISSION = emit * emission_energy + mix(rim_color, col * 1.6, 0.45) * rim * rim_strength * mix(1.0, 0.45, pale) * rim_keep;
#ifdef MODE_SCISSOR
	ALPHA = c.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cutoff;
#endif
#ifdef MODE_BLEND
	ALPHA = c.a * fade;
#endif
}

void light() {
	if (LIGHT_IS_DIRECTIONAL && lp_is_enclosed()) {
		// Under enclosed light pools (mode 1) the key gives nothing, and the pool where the token
		// stands lights it by form.
		vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
		vec4 lp = lp_read(f_lpw, vec3(0.0, 1.0, 0.0));
		vec3 pool = lp_lin(lp.a > 0.0 ? lp.rgb : vec3(1.0));
		vec3 indigo = lp_lin(light_pool_shade.rgb);
		vec3 cool = indigo / max(indigo.b, max(indigo.r, max(indigo.g, 1e-4)));
		float up = smoothstep(-0.3, 0.8, wn.y);
		vec3 dim = POOL_DIM * mix(POOL_DIM_UP.x, POOL_DIM_UP.y, up) * mix(vec3(1.0), cool, POOL_DIM_COOL);
		float reach = smoothstep(POOL_REACH.x, POOL_REACH.y, lp.a);
		vec2 dir = lp_source_dir(f_lpw.xz);
		float facing = dot(wn, normalize(vec3(dir.x, POOL_SRC_UP, dir.y)));
		float toward = smoothstep(POOL_TERM.x, POOL_TERM.y, facing);
		vec3 lit_e = POOL_LIT * mix(vec3(1.0), pool, POOL_LIT_WARM);
		vec3 far_e = dim * POOL_FAR * mix(vec3(1.0), cool, POOL_FAR_COOL);
		DIFFUSE_LIGHT += mix(mix(dim, far_e, reach), lit_e, toward * reach);
		SPECULAR_LIGHT += indigo * POOL_FAR_SINK * (1.0 - toward) * reach;
		float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), POOL_RIM_POWER);
		SPECULAR_LIGHT += lp_lin(lp_lit_of(lp.rgb)) * POOL_RIM * rim * smoothstep(0.0, 0.4, facing) * reach;
	} else if (LIGHT_IS_DIRECTIONAL) {
		// The three soft bands of the directional key, coupled to live painted_token_* globals
		// when PainterScene is active so pack tokens unify with seasonal/dusk/night Painted terrain.
		float mood_on = clamp(painted_token_tone.w, 0.0, 1.0);
		float cast_atten = mix(1.0, ATTENUATION, mix(1.0, clamp(painted_token_tone.z, 0.0, 1.0), mood_on));
		float t = clamp((dot(NORMAL, LIGHT) + wrap) / (1.0 + wrap), 0.0, 1.0) * cast_atten;
		t *= mix(1.0, clamp(painted_token_tone.y, 0.0, 1.0), mood_on);
		vec3 light_energy = LIGHT_COLOR / PI;
		float b1 = smoothstep(band_edges.x - band_soft, band_edges.x + band_soft, t);
		float b2 = smoothstep(band_edges.y - band_soft, band_edges.y + band_soft, t);
		float w_shade = 1.0 - b1;
		float w_mid = b1 * (1.0 - b2);
		float shd_gain = mix(shade_gain, clamp(painted_token_tone.x, 0.30, 0.78) * 0.72, mood_on);
		vec3 lit_tint = mix(vec3(1.0), painted_token_lit.rgb, mood_on * 0.55);
		vec3 diff_term = light_energy * (shd_gain * w_shade + mid_gain * w_mid + lit_gain * b2 * lit_tint);

		// Shade tint from albedo blended smoothly with live mood shade hue when Painted is active.
		vec3 a = ALBEDO;
		float mx = max(a.r, max(a.g, a.b));
		float sat = (mx - min(a.r, min(a.g, a.b))) / max(mx, 1e-3);
		float warm = clamp((a.r - a.b) / max(mx, 0.05), -1.0, 1.0);
		vec3 base_hue = mix(cool_shade, warm_shade, smoothstep(-0.25, 0.35, warm));
		vec3 hue = mix(base_hue, painted_token_shade.rgb * 1.15, mood_on * clamp(painted_token_shade.a, 0.0, 0.85));
		float lum = dot(a, LUMA);
		vec3 tint = hue * lum * tint_strength * mix(0.25, 1.0, sat);
		vec3 spec_term = light_energy * tint * (w_shade + mid_tint * w_mid);

		vec3 shaded = a * diff_term + spec_term;
		vec3 out_c = shaded;
		if (lp_is_outdoor()) {
			vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
			vec4 olp = lp_read_turned(f_lpw, wn);
			out_c = lp_outdoor_lift(out_c, olp, f_lpw.xz, max(a, vec3(0.08)), 0.90);
			float reach = smoothstep(POOL_REACH.x, POOL_REACH.y, olp.a) * clamp(light_pool_outdoor.x, 0.0, 1.0);
			if (reach > 0.001) {
				vec2 dir = lp_source_dir(f_lpw.xz);
				float facing = dot(wn, normalize(vec3(dir.x, POOL_SRC_UP, dir.y)));
				float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), POOL_RIM_POWER);
				out_c += lp_lin(olp.rgb) * (0.45 * rim * smoothstep(0.0, 0.45, facing) * reach);
			}
		}
		if (mood_on > 0.5) {
			out_c = painter_air_apply(out_c, f_lpw, INV_VIEW_MATRIX, PROJECTION_MATRIX);
		}
		DIFFUSE_LIGHT += diff_term;
		SPECULAR_LIGHT += spec_term + (out_c - shaded);
	} else {
		// Non-directional lights (Classic fallback).
		float t = clamp((dot(NORMAL, LIGHT) + wrap) / (1.0 + wrap), 0.0, 1.0) * ATTENUATION;
		vec3 light_energy = LIGHT_COLOR / PI;
		float b1 = smoothstep(band_edges.x - band_soft, band_edges.x + band_soft, t);
		float b2 = smoothstep(band_edges.y - band_soft, band_edges.y + band_soft, t);
		float w_shade = 1.0 - b1;
		float w_mid = b1 * (1.0 - b2);
		DIFFUSE_LIGHT += light_energy * (shade_gain * w_shade + mid_gain * w_mid + lit_gain * b2);
		vec3 a = ALBEDO;
		float mx = max(a.r, max(a.g, a.b));
		float sat = (mx - min(a.r, min(a.g, a.b))) / max(mx, 1e-3);
		float warm = clamp((a.r - a.b) / max(mx, 0.05), -1.0, 1.0);
		vec3 hue = mix(cool_shade, warm_shade, smoothstep(-0.25, 0.35, warm));
		float lum = dot(a, LUMA);
		vec3 tint = hue * lum * tint_strength * mix(0.25, 1.0, sat);
		SPECULAR_LIGHT += light_energy * tint * (w_shade + mid_tint * w_mid);
	}
}
