shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, specular_disabled, ambient_light_disabled;

/*
 * Detached ballistic waterfall curtain & plunge veil shader
 * =========================================================
 *
 * Uses painter_water.gdshader's approved 0.28 m tongue-column shape language over translucent
 * blue glass on a parabolic free-fall ribbon (`depth_draw_never`, `cull_back`), with zero raw
 * `hint_depth_texture` hard-threshold foam so MSAA 4x produces zero silhouette depth-edge halos.
 *
 * Vertex contract:
 *   UV      = (arc_len_m, lateral_m) — arc length along parabola (or radial m on plunge veil)
 *   CUSTOM0 = (u_norm 0..1, energy 0..1, mode [0 curtain, 1 plunge veil], edge_mask 0..1)
 *
 * Varying count: 5 varyings (world_pos, v_uv, v_c0, f_lit, f_shd), well under Metal's 31 cap.
 */

#include "res://painter/shaders/painter_noise.gdshaderinc"
#include "res://painter/shaders/light_pool.gdshaderinc"
#include "res://painter/shaders/painter_cloud_shadow.gdshaderinc"
#include "res://painter/shaders/painter_air.gdshaderinc"

uniform float p_clock = 0.0;
uniform float wave_speed : hint_range(0.0, 5.0) = 0.6;
uniform float foam_strength : hint_range(0.0, 2.0) = 1.0;

uniform vec3 p_shallow = vec3(0.35, 0.80, 0.75);
uniform vec3 p_mid = vec3(0.15, 0.50, 0.70);
uniform vec3 p_deep = vec3(0.05, 0.20, 0.55);
uniform vec3 p_foam = vec3(0.95, 0.98, 0.98);
uniform vec3 p_sky = vec3(0.70, 0.85, 0.95);
uniform vec3 p_zenith = vec3(0.35, 0.58, 0.85);
uniform vec3 p_shade_mul = vec3(0.60, 0.65, 0.85);
uniform float p_storm_dark = 0.0;

const float TONGUE_W_M = 0.28;

varying vec3 world_pos;
varying vec2 v_uv;
varying vec4 v_c0;
varying vec3 f_lit;
varying vec3 f_shd;


void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_uv = UV;
	v_c0 = CUSTOM0;
}


void fragment() {
	float u_norm = v_c0.x;
	float energy = v_c0.y;
	float mode = v_c0.z;
	float edge_mask = v_c0.w;

	float storm = clamp(p_storm_dark, 0.0, 1.0);
	vec3 view_dir = PROJECTION_MATRIX[3][3] > 0.5
		? -CAMERA_DIRECTION_WORLD
		: normalize(CAMERA_POSITION_WORLD - world_pos);
	float sky_up = clamp(abs(view_dir.y), 0.0, 1.0);
	vec3 refl_sky = mix(p_sky, p_zenith, sky_up) * mix(1.0, 0.42, storm);
	float g1 = 1.0 - sky_up;
	float graze = g1 * g1 * g1;

	if (mode > 0.5) {
		// ---- Plunge-pool impact foam veil (radial expanding painterly rings over lower pond) ----
		float r = v_uv.x;      // normalized radius 0..1
		float angle = v_uv.y;  // angle in radians
		vec2 p = world_pos.xz;
		float wob = (be_n2(p * 1.9 + vec2(p_clock * 0.45, -p_clock * 0.35)) - 0.5) * 0.22;
		float rw = r + wob;
		float core = 1.0 - smoothstep(0.15, 0.55, rw);
		float ring_phase = fract(rw * 2.6 - p_clock * 0.95);
		float rings = smoothstep(0.66, 0.86, ring_phase) * (1.0 - smoothstep(0.25, 0.96, rw));
		float break_n = smoothstep(0.28, 0.68, be_n2(vec2(angle * 2.2, rw * 5.0 - p_clock * 1.2)));
		float foam = clamp(max(core * 0.92, rings * break_n * 0.85) * foam_strength, 0.0, 1.0);
		float veil = (1.0 - smoothstep(0.35, 0.98, rw)) * 0.52;
		vec3 base = mix(p_shallow, refl_sky, clamp(0.32 + graze * 0.35, 0.0, 0.65));
		ALPHA = clamp(max(veil, foam * 0.95) * edge_mask, 0.0, 1.0);
		if (ALPHA < 0.005) {
			discard;
		}
		if (lp_is_enclosed()) {
			vec4 lp = lp_read(world_pos, vec3(0.0, 1.0, 0.0));
			f_lit = mix(lp_room(lp, base), lp_room(lp, p_foam), foam * 0.85);
			f_shd = f_lit;
			EMISSION = vec3(0.0);
		} else {
			f_lit = base * (1.0 - foam * 0.85);
			f_shd = base * p_shade_mul * (1.0 - foam * 0.85);
			vec3 em_col = p_foam;
			if (foam > 0.001) {
				em_col = painter_air_apply_perspective(em_col, world_pos, INV_VIEW_MATRIX, PROJECTION_MATRIX);
			}
			EMISSION = em_col * foam * 0.96;
		}
		ALBEDO = vec3(1.0);
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		METALLIC = 0.0;
	} else {
		// ---- Parabolic ballistic curtain: 0.28 m tongue columns over translucent blue glass ----
		float fall_speed = 3.6 * max(wave_speed, 0.25);
		float col_u = v_uv.y / TONGUE_W_M;
		float s_scroll = v_uv.x - p_clock * fall_speed;
		float s_scroll2 = v_uv.x - p_clock * fall_speed * 0.72;

		float col_n = be_n2(vec2(col_u * 1.15, s_scroll * 0.48 + 3.1));
		float col_n2 = be_n2(vec2(col_u * 2.1 + 7.4, s_scroll2 * 0.85 + 11.2));
		float tongues = smoothstep(0.42, 0.68, col_n * 0.65 + col_n2 * 0.35);

		// White-water lip at brink and aerated plunge apron at foot.
		float lip = 1.0 - smoothstep(0.02, 0.22, u_norm + (col_n - 0.5) * 0.08);
		float foot = smoothstep(0.70, 0.94, u_norm + (col_n2 - 0.5) * 0.10);
		float white = clamp(
			max(tongues * (0.68 + 0.32 * energy), max(lip * 0.92, foot * 0.95)) * foam_strength,
			0.0,
			1.0
		);

		vec3 glass = mix(p_mid, p_shallow, 0.35 + 0.35 * (1.0 - u_norm));
		glass = mix(glass, refl_sky, clamp(0.18 + graze * 0.35, 0.0, 0.55));

		// Soft analytical feather at side edges and impact (zero depth-buffer edge discontinuities).
		float side_fade = smoothstep(0.0, 0.18, edge_mask);
		float end_fade = (1.0 - smoothstep(0.93, 1.0, u_norm)) * smoothstep(0.0, 0.04, u_norm);
		float glass_alpha = mix(0.62, 0.84, energy) * side_fade * end_fade;
		float alpha = clamp(max(glass_alpha, white * 0.95 * side_fade * end_fade), 0.0, 1.0);
		ALPHA = alpha;
		if (ALPHA < 0.005) {
			discard;
		}
		if (lp_is_enclosed()) {
			vec3 world_n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
			vec4 lp = lp_read(world_pos, world_n);
			f_lit = mix(lp_room(lp, glass), lp_room(lp, p_foam), white * 0.85);
			f_shd = f_lit;
			EMISSION = vec3(0.0);
		} else {
			f_lit = glass * (1.0 - white * 0.85);
			f_shd = glass * p_shade_mul * (1.0 - white * 0.85);
			vec3 em_col = p_foam;
			if (white > 0.001) {
				em_col = painter_air_apply_perspective(em_col, world_pos, INV_VIEW_MATRIX, PROJECTION_MATRIX);
			}
			EMISSION = em_col * white * 0.94;
		}

		ALBEDO = vec3(1.0);
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		METALLIC = 0.0;
	}
}


void light() {
	if (LIGHT_IS_DIRECTIONAL) {
		float cast = 1.0 - smoothstep(0.44, 0.56, ATTENUATION);
		vec3 wc = mix(f_lit, f_shd, cast);
		if (lp_is_enclosed()) {
			wc = f_lit;
		} else {
			float cs = cloud_shadow_factor(world_pos.xz);
			if (cs > 0.0) {
				wc = mix(wc, f_shd, cs * (1.0 - cast * 0.8));
			}
			if (lp_is_outdoor()) {
				vec4 olp = lp_read(world_pos, vec3(0.0, 1.0, 0.0));
				wc = lp_outdoor_lift(wc, olp, world_pos.xz, max(f_lit, vec3(0.14)), 0.70);
			}
			wc = painter_air_apply_perspective(wc, world_pos, INV_VIEW_MATRIX, PROJECTION_MATRIX);
		}
		DIFFUSE_LIGHT += wc;
	}
}
