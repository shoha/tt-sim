shader_type spatial;
render_mode cull_back, specular_disabled, ambient_light_disabled;

// Painterly rock-plane shader for snap-fitted cave-mouth and overhang collar shells and stone
// aqueduct masonry. Matches painter_ground_body.gdshaderinc's world-space chiseled rock planes
// (FACET_CELL, PLANE_OCHRE/CREAM/HALF/VIOLET, FOOT_BOUNCE) using 5 varyings (well below Metal's
// 31-varying cap) and applies PainterAir's inline fallback when active.

#include "res://painter/shaders/painter_noise.gdshaderinc"
#include "res://painter/shaders/light_pool.gdshaderinc"
#include "res://painter/shaders/painter_air.gdshaderinc"

stencil_mode write, compare_always, 1;

global uniform vec4 foliage_sun;

uniform vec3 rock_lit = vec3(0.46, 0.40, 0.34);
uniform vec3 rock_shd = vec3(0.18, 0.17, 0.24);
uniform vec3 floor_lit = vec3(0.30, 0.25, 0.20);
uniform vec3 floor_shd = vec3(0.12, 0.11, 0.16);
uniform float key_lit = 1.0;

const vec3 FACET_CELL = vec3(3.0, 2.4, 3.0);
const float FACET_YAW = 0.61;
const float FACET_TIP = 0.26;
const float FACET_WARP = 0.5;
const float FACET_WARP2 = 0.2;

const vec3 PLANE_OCHRE = vec3(1.16, 0.96, 0.72);
const vec3 PLANE_CREAM = vec3(1.22, 1.12, 0.92);
const vec3 PLANE_BRIGHT = vec3(1.14, 1.10, 1.00);
const vec3 PLANE_HALF = vec3(0.82, 0.70, 0.62);
const float HALF_VARY = 0.15;
const vec3 PLANE_VIOLET = vec3(0.90, 0.90, 1.22);
const vec3 FOOT_BOUNCE = vec3(1.30, 1.06, 0.80);

varying vec3 v_world_pos;
varying vec3 v_world_nrm;
varying vec3 v_lit;
varying vec3 v_shd;
varying vec2 v_meta; // x = cave interior darkening (0..1), y = floor share (0..1)

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_nrm = normalize(mat3(MODEL_MATRIX) * NORMAL);
	v_meta = vec2(COLOR.r, COLOR.g);
}

void fragment() {
	vec3 n = normalize(v_world_nrm);
	vec3 p = v_world_pos;

	// World-space chiseled rock planes matching painter_ground_body.
	vec3 w1 = vec3(
		p_noise(p * 0.45 + 11.0),
		p_noise(p * 0.45 + 27.0),
		p_noise(p * 0.45 + 43.0)
	) - 0.5;
	vec3 w2 = vec3(
		p_noise(p * 1.35 + 61.0),
		p_noise(p * 1.35 + 79.0),
		p_noise(p * 1.35 + 97.0)
	) - 0.5;
	vec3 cell = floor((p + w1 * FACET_WARP + w2 * FACET_WARP2) / FACET_CELL);
	float h0 = p_hash(cell);
	float h1 = p_hash(cell + vec3(17.0, 31.0, 47.0));
	float h2 = p_hash(cell + vec3(53.0, 71.0, 89.0));

	// Perturb facet normal deterministically by cell yaw and tip.
	float yaw = (h0 - 0.5) * 2.0 * FACET_YAW;
	float tip = (h1 - 0.5) * 2.0 * FACET_TIP;
	float cy = cos(yaw);
	float sy = sin(yaw);
	vec3 pn = normalize(vec3(
		n.x * cy - n.z * sy,
		clamp(n.y + tip, -1.0, 1.0),
		n.x * sy + n.z * cy
	));

	vec3 sun_dir = length(foliage_sun.xyz) > 0.01 ? normalize(foliage_sun.xyz) : normalize(vec3(0.5, 0.8, 0.3));
	float nl_base = dot(n, sun_dir);
	float nl_plane = dot(pn, sun_dir);

	vec3 base_lit = mix(rock_lit, floor_lit, v_meta.y);
	vec3 base_shd = mix(rock_shd, floor_shd, v_meta.y);

	vec3 plane_lit = base_lit * mix(PLANE_OCHRE, PLANE_CREAM, h2);
	if (nl_plane > nl_base + 0.06) {
		plane_lit *= PLANE_BRIGHT;
	} else if (nl_plane < nl_base - 0.10) {
		plane_lit *= PLANE_HALF * (1.0 + (h0 - 0.5) * 2.0 * HALF_VARY);
	}

	vec3 plane_shd = base_shd * mix(vec3(1.0), PLANE_VIOLET, 0.35 + 0.35 * h1);
	// Warm bounce near cave mouth foot.
	float foot = 1.0 - smoothstep(0.0, 1.4, max(p.y, 0.0));
	plane_shd *= mix(vec3(1.0), FOOT_BOUNCE, foot * 0.25 * (1.0 - v_meta.x));

	// Cave interior ambient occlusion cools and deepens inner vault walls under directional light;
	// under active light pools, keep the faceted rock/floor base tone so torches illuminate walls,
	// ceilings, and floors naturally through lp_rock / lp_room.
	if (lp_is_enclosed()) {
		v_lit = plane_lit;
		v_shd = plane_shd;
	} else {
		float cave_ao = mix(1.0, 0.42, v_meta.x);
		v_lit = mix(plane_shd, plane_lit, key_lit) * cave_ao;
		v_shd = plane_shd * cave_ao;
	}

	ALBEDO = vec3(1.0);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}

void light() {
	if (LIGHT_IS_DIRECTIONAL) {
		vec3 col;
		if (lp_is_enclosed()) {
			vec3 n = normalize(v_world_nrm);
			vec3 rock_col = lp_rock(v_world_pos, n, v_lit);
			vec3 floor_col = lp_room(lp_read(v_world_pos, n), v_lit);
			col = mix(rock_col, floor_col, v_meta.y);
		} else {
			float nl = dot(NORMAL, LIGHT);
			float lit_form = smoothstep(0.05, 0.14, nl);
			float lit_shadow = smoothstep(0.44, 0.56, ATTENUATION);
			float k = min(lit_form, lit_shadow) * (1.0 - v_meta.x * 0.85);
			col = mix(v_shd, v_lit, k);
			if (lp_is_outdoor()) {
				vec3 n = normalize(v_world_nrm);
				vec4 olp = mix(lp_read_turned(v_world_pos, n), lp_read(v_world_pos, n), v_meta.y);
				col = lp_outdoor_lift(col, olp, v_world_pos.xz, max(v_lit, vec3(0.18)), 1.15);
			}
		}
		DIFFUSE_LIGHT += painter_air_apply(col, v_world_pos, INV_VIEW_MATRIX, PROJECTION_MATRIX);
	}
}
