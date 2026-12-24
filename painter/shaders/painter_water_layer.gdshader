shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, specular_disabled, ambient_light_disabled;

/*
 * Detached elevated WaterLayer shader (multi-elevation water)
 * ===========================================================
 *
 * Draws elevated water reaches (aqueducts, cliff-top springs, rooftop basins) above Layer 0
 * WaterField without writing depth (`depth_draw_never`) and without reading `hint_screen_texture`
 * or raw `hint_depth_texture` bank edges:
 *   - Zero depth-clipping of Layer 0 water underneath across 360-deg yaw & 21.6..80 deg pitch.
 *   - Zero ghost shoreline foam on Layer 0: bank foam comes strictly from reach-local `shore_sdf`
 *     carried in CUSTOM0.z (0 at wall/rim, > 0 inward).
 *   - Zero MSAA 4x depth-edge halos around wading tokens or aqueduct parapets: token wakes and
 *     ripple arcs come analytically from `layer_disturbance_points` in this layer's elevation band,
 *     while opaque tokens cleanly depth-test against this surface with native MSAA 4x coverage.
 *
 * Varying count: 6 varyings (world_pos, v_uv, v_c0, v_c1, f_lit, f_shd), well under Metal's 31 cap.
 */

#include "res://painter/shaders/painter_noise.gdshaderinc"
#include "res://painter/shaders/light_pool.gdshaderinc"
#include "res://painter/shaders/painter_cloud_shadow.gdshaderinc"
#include "res://painter/shaders/painter_air.gdshaderinc"

global uniform vec4 foliage_sun;
global uniform bool water_quality_skip_fine_detail;

uniform float p_clock = 0.0;
uniform float wave_speed : hint_range(0.0, 5.0) = 0.6;
uniform float foam_strength : hint_range(0.0, 2.0) = 1.0;

// PainterSheet linear tones (same uniform names as painter_water.gdshader so PainterWater can tone).
uniform vec3 p_shallow = vec3(0.35, 0.80, 0.75);
uniform vec3 p_mid = vec3(0.15, 0.50, 0.70);
uniform vec3 p_deep = vec3(0.05, 0.20, 0.55);
uniform vec3 p_lit = vec3(0.50, 0.80, 0.90);
uniform vec3 p_shade = vec3(0.04, 0.15, 0.40);
uniform vec3 p_foam = vec3(0.95, 0.98, 0.98);
uniform vec3 p_glint = vec3(1.00, 0.95, 0.70);
uniform vec3 p_ice = vec3(0.80, 0.85, 0.95);
uniform vec3 p_sky = vec3(0.70, 0.85, 0.95);
uniform vec3 p_zenith = vec3(0.35, 0.58, 0.85);
uniform vec3 p_shade_mul = vec3(0.60, 0.65, 0.85);
uniform float p_opacity = 0.86;
uniform float p_foam_w = 0.22;
uniform float p_boil = 3.2;
uniform float p_ice_amt = 0.0;
uniform float p_storm_dark = 0.0;

// Analytical wading-token disturbances in THIS WaterLayer's elevation band: (wx, wz, radius, active).
uniform vec4 layer_disturbance_points[4];

varying vec3 world_pos;
varying vec2 v_uv;   // x = downstream arc s (m), y = normalized lateral t (-1..1)
varying vec4 v_c0;   // x = local_depth (m), y = energy (0..1), z = local shore_sdf (m), w = layer_id
varying vec4 v_c1;   // xy = world flow unit dir, z = flow speed (m/s), w = bed_y
varying vec3 f_lit;
varying vec3 f_shd;


void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_uv = UV;
	v_c0 = CUSTOM0;
	v_c1 = CUSTOM1;
}


// Dual-phase flow-advected painterly noise along reach-local (s, t) with zero coordinate stretching.
float reach_blobs(vec2 st, float speed, float scale, float seed) {
	float period = 2.4;
	float ta = fract(p_clock / period);
	float tb = fract(p_clock / period + 0.5);
	float drift = max(speed, 0.25) * period * 1.15;
	vec2 qa = vec2(st.x - ta * drift, st.y) / scale;
	vec2 qb = vec2(st.x - tb * drift, st.y) / scale;
	float na = be_n2(qa + vec2(seed, floor(p_clock / period) * 3.1));
	float nb = be_n2(qb + vec2(seed + 1.7, floor(p_clock / period + 0.5) * 3.1));
	float wa = 1.0 - abs(2.0 * ta - 1.0);
	return max(na * (0.65 + 0.35 * wa), nb * (0.65 + 0.35 * (1.0 - wa)));
}


void fragment() {
	float local_depth = max(v_c0.x, 0.01);
	float energy = clamp(v_c0.y, 0.0, 1.0);
	float shore_sdf = v_c0.z;
	vec2 flow_dir = length(v_c1.xy) > 0.001 ? normalize(v_c1.xy) : vec2(1.0, 0.0);
	float flow_speed = max(v_c1.z, 0.0);

	// 1. View-ray thickness through the elevated water column (oblique views read deeper).
	vec3 view_dir = PROJECTION_MATRIX[3][3] > 0.5
		? -CAMERA_DIRECTION_WORLD
		: normalize(CAMERA_POSITION_WORLD - world_pos);
	float path_len = local_depth / max(abs(view_dir.y), 0.18);
	float wob = 0.78 + 0.44 * be_n2(world_pos.xz * 0.22 + vec2(p_clock * 0.04, 1.7));
	float d_band = clamp(path_len * wob * 0.85, 0.0, 1.0);

	// 60%-posterized 3-band OKLCH sheet wash (matching painter_water.gdshader).
	float step_m = smoothstep(0.18, 0.42, d_band);
	float step_d = smoothstep(0.55, 0.82, d_band);
	vec3 wash = mix(p_shallow, p_mid, step_m);
	wash = mix(wash, p_deep, step_d);

	// Sky-gradient Fresnel reflection + storm darkening (matching painter_water.gdshader).
	float storm = clamp(p_storm_dark, 0.0, 1.0);
	float storm_sun = 1.0 - storm * 0.78;
	vec3 sun_d = length(foliage_sun.xyz) > 0.01 ? normalize(foliage_sun.xyz) : normalize(vec3(0.5, 0.8, 0.3));
	vec3 reflected_w = vec3(-view_dir.x, abs(view_dir.y), -view_dir.z);
	float sky_up = clamp(reflected_w.y, 0.0, 1.0);
	vec3 refl_sky = mix(p_sky, p_zenith, sky_up) * mix(1.0, 0.42, storm);
	float sun_dot = max(dot(reflected_w, sun_d), 0.0);
	float sd2 = sun_dot * sun_dot;
	float sd4 = sd2 * sd2;
	float sun_col = (sd4 * sd4) * clamp(foliage_sun.w, 0.0, 1.0) * storm_sun;
	refl_sky = mix(refl_sky, p_glint, sun_col * 0.28);
	float g1 = 1.0 - sky_up;
	float graze = g1 * g1 * g1;
	float refl_k = clamp(graze * 0.55 + sun_col * 0.18 * (0.35 + 0.65 * graze), 0.0, 0.75);
	wash = mix(wash, refl_sky, refl_k);

	// Winter ice freezing over calm basins and reach rims (matching painter_water.gdshader).
	float ice_k = 0.0;
	if (p_ice_amt > 0.001) {
		float still = 1.0 - smoothstep(0.05, 0.45, flow_speed);
		float rim = 1.0 - smoothstep(0.15, 0.65, shore_sdf);
		float want = p_ice_amt * max(still, rim * 0.85);
		float edge_ice = (be_n2(world_pos.xz * 0.7 + vec2(3.1, 7.3)) - 0.5) * 0.30;
		ice_k = smoothstep(0.35, 0.55, want + edge_ice);
		vec3 ice_col = mix(p_ice, mix(p_ice, p_lit, 0.25), smoothstep(0.55, 0.75, be_n2(world_pos.xz * 0.35 + 5.0)));
		wash = mix(wash, ice_col, ice_k);
	}

	// 2. Painterly flow-advected brush strokes in reach-local coordinates.
	vec2 st = vec2(v_uv.x, v_uv.y * max(shore_sdf * 2.0 + 0.5, 1.2));
	float stroke_a = reach_blobs(st, flow_speed * wave_speed, 0.85, 4.1);
	float stroke_b = reach_blobs(st * vec2(0.7, 1.6), flow_speed * wave_speed * 0.85, 0.65, 11.3);
	float hi_dab = smoothstep(0.62, 0.76, stroke_a) * (1.0 - smoothstep(0.0, 0.25, 0.22 - shore_sdf));
	float lo_dab = smoothstep(0.66, 0.80, stroke_b);
	wash = mix(wash, p_lit, hi_dab * 0.36 * (1.0 - ice_k));
	wash = mix(wash, p_shade, lo_dab * 0.28 * (1.0 - ice_k));

	// 3. Reach-local shoreline lap ribbon (zero depth_tex read -> zero MSAA halo & zero ghost foam).
	float edge_n = (be_n2(vec2(v_uv.x * 2.1 - p_clock * flow_speed * 0.6, v_uv.y * 3.0 + 2.3)) - 0.5) * 0.14;
	float rim_w = p_foam_w * (0.75 + 0.45 * energy);
	float shore_foam = (1.0 - smoothstep(rim_w * 0.35, rim_w, shore_sdf + edge_n)) * foam_strength;
	float riffle_foam = smoothstep(0.55, 0.78, stroke_a * (0.4 + 0.8 * energy)) * energy * 0.75 * foam_strength;

	// 4. Analytical wading-token disturbance rings & downstream wake (strictly this layer's tokens).
	float token_foam = 0.0;
	vec2 across_dir = vec2(-flow_dir.y, flow_dir.x);
	for (int i = 0; i < 4; i++) {
		vec4 dp = layer_disturbance_points[i];
		if (dp.w < 0.5) {
			continue;
		}
		vec2 rel = world_pos.xz - dp.xy;
		float dist = length(rel);
		// Procedural raindrop impulses (WaterRippleRegistry, z < -0.001 holds -life in [-1, 0]):
		// delicate expanding ring with no wading collar, no boat V-wake, and skipped on ice.
		if (dp.z < -0.001) {
			if (ice_k < 0.5) {
				float life = clamp(-dp.z, 0.0, 1.0);
				float drop_r = mix(0.08, 0.52, life);
				float drop_ring = 1.0 - smoothstep(0.025, 0.055, abs(dist - drop_r));
				token_foam = max(token_foam, drop_ring * (1.0 - life) * 0.72);
			}
			continue;
		}
		float r = max(dp.z, 0.25);
		// Soft contact collar right around the wading token's silhouette.
		float collar = (1.0 - smoothstep(r * 0.85, r * 1.35, dist));
		// Expanding stepped painterly ripple arcs.
		float phase = fract(dist * 1.65 - p_clock * 1.15);
		float ring = smoothstep(0.72, 0.88, phase) * (1.0 - smoothstep(r * 0.9, r * 3.4, dist));
		float break_n = smoothstep(0.32, 0.65, be_n2(rel * 3.4 + vec2(p_clock * 0.3, 5.0)));
		// Downstream V-wake teardrop.
		float along = dot(rel, flow_dir);
		float side = abs(dot(rel, across_dir));
		float wake_w = r * (0.7 + max(along, 0.0) * 0.32);
		float wake = step(0.0, along) * (1.0 - smoothstep(0.0, r * 3.8, along))
			* (1.0 - smoothstep(wake_w * 0.55, wake_w, side)) * break_n * 0.75;
		token_foam = max(token_foam, max(collar * 0.85, max(ring * break_n * 0.7, wake)));
	}

	float white = clamp(max(max(shore_foam * 0.72, riffle_foam), token_foam) * (1.0 - ice_k * 0.85), 0.0, 1.0);

	// 5. Subtle sun glints (gated on fine quality, unfrozen ice, and storm attenuation).
	float glint = 0.0;
	if (!water_quality_skip_fine_detail && ice_k < 0.5) {
		float sun_side = smoothstep(0.15, 0.75, dot(normalize(view_dir + sun_d), vec3(0.0, 1.0, 0.0)));
		float g_n = reach_blobs(st * 1.8, flow_speed * 1.1, 0.42, 19.7);
		glint = smoothstep(0.80, 0.92, g_n) * sun_side * 0.55 * (1.0 - white) * storm_sun;
	}

	// Crisp reach-local shoreline alpha feather (no depth buffer discontinuity needed).
	float edge_alpha = smoothstep(-0.02, 0.06, shore_sdf);
	float wash_alpha = mix(0.52, p_opacity, clamp(d_band * 0.9 + 0.15, 0.0, 1.0));
	wash_alpha = mix(wash_alpha, 0.96, ice_k);
	float alpha = clamp(max(wash_alpha, white * 0.95) * edge_alpha, 0.0, 1.0);

	if (lp_is_enclosed()) {
		vec4 lp = lp_read(world_pos, vec3(0.0, 1.0, 0.0));
		vec3 room_wash = lp_room(lp, wash);
		vec3 room_foam = lp_room(lp, p_foam);
		f_lit = mix(room_wash, room_foam, white * 0.85);
		f_shd = f_lit;
		EMISSION = vec3(0.0);
	} else {
		f_lit = wash * (1.0 - white * 0.85);
		f_shd = wash * p_shade_mul * (1.0 - white * 0.85);
		float em_w = clamp(max(white * 0.92, glint), 0.0, 1.0);
		vec3 em_col = p_foam * white * 0.92 + p_glint * glint;
		if (em_w > 0.001) {
			em_col = painter_air_apply_perspective(em_col / em_w, world_pos, INV_VIEW_MATRIX, PROJECTION_MATRIX) * em_w;
		}
		EMISSION = em_col;
	}

	ALBEDO = vec3(1.0);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
	ALPHA = alpha;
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
				wc = lp_outdoor_lift(wc, olp, world_pos.xz, max(f_lit, vec3(0.14)), 0.75);
			}
			wc = painter_air_apply_perspective(wc, world_pos, INV_VIEW_MATRIX, PROJECTION_MATRIX);
		}
		DIFFUSE_LIGHT += wc;
	}
}
