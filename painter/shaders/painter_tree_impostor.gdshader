shader_type spatial;
render_mode skip_vertex_transform, cull_disabled, specular_disabled, ambient_light_disabled;
// Hemispherical octahedral G-buffer impostor for PainterTrees at wide orthographic zoom
// (camera.size >= SWAP_ENTER_SIZE). Reads 8x8 (128x128/cell) G-buffer atlases:
//   Atlas A (RGBA8, filter_nearest): R packed (5-bit snow readiness << 3 | 3-bit role),
//     G radial AO / tone bias (0.5 neutral), B palette variant, A hard alpha mask
//   Atlas B (RGBA8, filter_nearest): RGB continuous 3D tree-local proxy normal (ln * 0.5 + 0.5),
//     A normalized view-ray depth offset for parallax reprojection and wp_surf reconstruction
// Shades live through PainterTreeTones (palette, role_params, row_map, occ_tex, foliage_sun)
// while block-in and limb SHADOWS_ONLY casters remain active for bit-identical directional shadows.

#include "res://painter/shaders/painter_tree.gdshaderinc"
#include "res://painter/shaders/light_pool.gdshaderinc"
#include "res://painter/shaders/painter_air.gdshaderinc"
#include "res://painter/shaders/painter_cloud_shadow.gdshaderinc"

uniform sampler2DArray impostor_atlas_a : filter_nearest, repeat_disable;
uniform sampler2DArray impostor_atlas_b : filter_nearest, repeat_disable;
uniform sampler2D tree_tex : filter_nearest, repeat_disable;
uniform float grid_n = 8.0;
uniform float cell_px = 128.0;
uniform float parallax_scale = 1.0;
uniform float blend_views = 1.0;

// 11 user varyings (26/31 Metal slots, well below Metal's 31-varying ceiling).
varying vec4 v_uv01;
varying vec2 v_uv2;
varying flat vec4 v_par01;
varying flat vec4 v_par2_w01;
varying flat vec4 v_cells01;
varying flat vec4 v_cell2_w2_layer;
varying flat vec4 v_tree_meta;
varying vec3 v_wp_plane;
varying flat vec3 v_to_cam;
varying vec4 v_pool;
varying vec3 v_wp_light;

vec3 hemi_oct_decode(vec2 uv) {
	vec2 f = uv * 2.0 - 1.0;
	vec2 o = vec2(f.x + f.y, f.x - f.y) * 0.5;
	vec3 n = vec3(o.x, 1.0 - abs(o.x) - abs(o.y), o.y);
	return normalize(n);
}

vec2 hemi_oct_encode(vec3 dir) {
	vec3 d = dir;
	d.y = max(d.y, 0.0);
	vec3 p = d / max(abs(d.x) + abs(d.y) + abs(d.z), 1e-6);
	vec2 o = vec2(p.x + p.z, p.x - p.z);
	return clamp(o * 0.5 + 0.5, vec2(0.0), vec2(1.0));
}

void cell_basis(vec3 v_dir, out vec3 right_v, out vec3 up_v) {
	vec3 ref_up = abs(v_dir.y) > 0.999 ? vec3(0.0, 0.0, -1.0) : vec3(0.0, 1.0, 0.0);
	right_v = normalize(cross(ref_up, v_dir));
	up_v = cross(v_dir, right_v);
}

void project_cell(vec2 cell_idx, vec2 q, vec3 cam_right, vec3 cam_up, vec3 to_cam, out vec2 uv0, out vec2 par) {
	vec3 v_i = hemi_oct_decode(cell_idx / (grid_n - 1.0));
	vec3 r_i;
	vec3 u_i;
	cell_basis(v_i, r_i, u_i);
	vec3 p_q = cam_right * q.x + cam_up * q.y;
	float denom = max(dot(to_cam, v_i), 0.25);
	float t0 = -dot(p_q, v_i) / denom;
	vec3 p0 = p_q + to_cam * t0;
	uv0 = vec2(dot(p0, r_i) * 0.5 + 0.5, 0.5 - dot(p0, u_i) * 0.5);
	par = vec2(dot(to_cam, r_i), -dot(to_cam, u_i)) * (0.5 / denom);
}

vec2 atlas_uv(vec2 cell_idx, vec2 local_uv) {
	float pad = 0.5 / cell_px;
	return (cell_idx + clamp(local_uv, vec2(pad), vec2(1.0 - pad))) / grid_n;
}

bool in_unit(vec2 uv) {
	return uv.x >= 0.0 && uv.x <= 1.0 && uv.y >= 0.0 && uv.y <= 1.0;
}

void sample_cell(vec2 cell_idx, vec2 uv0, vec2 par, float layer, out vec4 ga, out vec4 gb) {
	float d0 = (textureLod(impostor_atlas_b, vec3(atlas_uv(cell_idx, uv0), layer), 0.0).a - 0.5) * 2.0;
	vec2 uv1 = uv0 + par * (d0 * parallax_scale);
	float d1 = (textureLod(impostor_atlas_b, vec3(atlas_uv(cell_idx, uv1), layer), 0.0).a - 0.5) * 2.0;
	vec2 uv_f = uv0 + par * (mix(d0, d1, 0.5) * parallax_scale);
	vec2 auv = atlas_uv(cell_idx, uv_f);
	ga = textureLod(impostor_atlas_a, vec3(auv, layer), 0.0);
	gb = textureLod(impostor_atlas_b, vec3(auv, layer), 0.0);
	if (!in_unit(uv_f)) {
		ga.a = 0.0;
	}
}

void vertex() {
	int trow = int(INSTANCE_CUSTOM.x + 0.5);
	float atlas_layer = floor(INSTANCE_CUSTOM.y + 0.5);
	float rx = INSTANCE_CUSTOM.z;
	float ry = INSTANCE_CUSTOM.w;

	vec4 t1 = texelFetch(tree_tex, ivec2(1, trow), 0);
	vec4 t2 = texelFetch(tree_tex, ivec2(2, trow), 0);
	vec4 t5 = texelFetch(tree_tex, ivec2(5, trow), 0);
	float inst_f = t1.w;
	float hue_o = t2.x - 0.5;
	float value_o = t2.y - 0.5;

	vec3 center_w = MODEL_MATRIX[3].xyz;
	vec3 cam_right = normalize(INV_VIEW_MATRIX[0].xyz);
	vec3 cam_up = normalize(INV_VIEW_MATRIX[1].xyz);
	vec3 to_cam = PROJECTION_MATRIX[3][3] == 0.0
		? normalize(INV_VIEW_MATRIX[3].xyz - center_w)
		: normalize(INV_VIEW_MATRIX[2].xyz);

	// Hemispherical octahedral cell triangle + barycentric weights for `to_cam`.
	vec2 g = hemi_oct_encode(to_cam) * (grid_n - 1.0);
	vec2 c_base = min(floor(g), vec2(grid_n - 2.0));
	vec2 fr = clamp(g - c_base, vec2(0.0), vec2(1.0));
	vec2 c0 = c_base;
	vec2 c1;
	vec2 c2 = c_base + vec2(1.0, 1.0);
	float w0;
	float w1;
	float w2;
	if (fr.x >= fr.y) {
		c1 = c_base + vec2(1.0, 0.0);
		w0 = 1.0 - fr.x;
		w1 = fr.x - fr.y;
		w2 = fr.y;
	} else {
		c1 = c_base + vec2(0.0, 1.0);
		w0 = 1.0 - fr.y;
		w1 = fr.y - fr.x;
		w2 = fr.x;
	}

	vec2 q = UV * 2.0 - 1.0;
	vec2 uv0_0;
	vec2 uv0_1;
	vec2 uv0_2;
	vec2 par_0;
	vec2 par_1;
	vec2 par_2;
	project_cell(c0, q, cam_right, cam_up, to_cam, uv0_0, par_0);
	project_cell(c1, q, cam_right, cam_up, to_cam, uv0_1, par_1);
	project_cell(c2, q, cam_right, cam_up, to_cam, uv0_2, par_2);

	float m_scale = length(MODEL_MATRIX[0].xyz);
	float rx_w = rx * m_scale;
	float ry_w = ry * m_scale;
	vec3 wp = center_w + cam_right * (q.x * rx_w) + cam_up * (q.y * ry_w);
	vec3 foot_w = center_w - mat3(MODEL_MATRIX) * t5.xyz;
	if (wind_amp > 0.0) {
		wp += tree_flex(wp, foot_w, 1.0);
	}

	v_uv01 = vec4(uv0_0, uv0_1);
	v_uv2 = uv0_2;
	v_par01 = vec4(par_0, par_1);
	v_par2_w01 = vec4(par_2, w0, w1);
	v_cells01 = vec4(c0, c1);
	v_cell2_w2_layer = vec4(c2, w2, atlas_layer);
	v_tree_meta = vec4(inst_f, hue_o, value_o, 0.5 * (rx_w + ry_w));
	v_wp_plane = wp;
	v_to_cam = to_cam;
	v_pool = lp_any_active() ? lp_plant(foot_w, wp, normalize(wp - center_w + vec3(0.0, 0.01, 0.0))) : vec4(0.0);

	VERTEX = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;
	NORMAL = vec3(0.0, 0.0, 1.0);
	bool alive = rx_w > 0.01 && ry_w > 0.01;
	if (tree_keep_live()) {
		float wk = live_tree_keep(foot_w, texelFetch(tree_tex, ivec2(7, trow), 0).w);
		alive = alive && wk > 0.0;
		VERTEX = live_tree_shrink(VERTEX, (VIEW_MATRIX * vec4(foot_w, 1.0)).xyz, wk);
	}
	POSITION = alive ? PROJECTION_MATRIX * vec4(VERTEX, 1.0) : vec4(2.0, 2.0, 2.0, 1.0);
}

void fragment() {
	float layer = v_cell2_w2_layer.w;
	float w0 = v_par2_w01.z;
	float w1 = v_par2_w01.w;
	float w2 = v_cell2_w2_layer.z;

	vec4 ga;
	vec4 gb;
	vec3 ln;
	float depth_01;
	float snow_r;
	int role_code;

	if (blend_views < 0.5) {
		// Single nearest octahedral cell (zero ghosting reference mode).
		if (w0 >= w1 && w0 >= w2) {
			sample_cell(v_cells01.xy, v_uv01.xy, v_par01.xy, layer, ga, gb);
		} else if (w1 >= w2) {
			sample_cell(v_cells01.zw, v_uv01.zw, v_par01.zw, layer, ga, gb);
		} else {
			sample_cell(v_cell2_w2_layer.xy, v_uv2, v_par2_w01.xy, layer, ga, gb);
		}
		if (ga.a < 0.5) {
			discard;
		}
		int packed_r = int(floor(ga.r * 255.0 + 0.5));
		role_code = packed_r & 7;
		snow_r = float(packed_r >> 3) / 31.0;
		ln = normalize(gb.rgb * 2.0 - 1.0 + vec3(0.0, 1e-6, 0.0));
		depth_01 = gb.a;
	} else {
		// Parallax-reprojected 3-view silhouette with dominant-view crisp G-buffer lookup:
		// weighted alpha morphs the silhouette across yaw while selecting the highest-weight
		// opaque view's unblurred G-buffer preserves discrete roles, crisp painted strokes, and the
		// normal variance required by PainterTreeTones' stepped tone thresholds (zero ghosting,
		// zero Jensen normal-smoothing bias).
		vec4 a0;
		vec4 b0;
		vec4 a1;
		vec4 b1;
		vec4 a2;
		vec4 b2;
		sample_cell(v_cells01.xy, v_uv01.xy, v_par01.xy, layer, a0, b0);
		sample_cell(v_cells01.zw, v_uv01.zw, v_par01.zw, layer, a1, b1);
		sample_cell(v_cell2_w2_layer.xy, v_uv2, v_par2_w01.xy, layer, a2, b2);

		float alpha_mix = w0 * a0.a + w1 * a1.a + w2 * a2.a;
		if (alpha_mix < 0.5) {
			discard;
		}

		float ow0 = w0 * step(0.45, a0.a);
		float ow1 = w1 * step(0.45, a1.a);
		float ow2 = w2 * step(0.45, a2.a);
		if (ow0 >= ow1 && ow0 >= ow2) {
			ga = a0;
			gb = b0;
		} else if (ow1 >= ow2) {
			ga = a1;
			gb = b1;
		} else {
			ga = a2;
			gb = b2;
		}
		int packed_r = int(floor(ga.r * 255.0 + 0.5));
		role_code = packed_r & 7;
		snow_r = float(packed_r >> 3) / 31.0;
		ln = normalize(gb.rgb * 2.0 - 1.0 + vec3(0.0, 1e-6, 0.0));
		depth_01 = gb.a;
	}

	int inst = int(v_tree_meta.x + 0.5);
	float hue_o = v_tree_meta.y;
	float value_o = v_tree_meta.z;
	float radius_w = v_tree_meta.w;

	float role = 0.0;
	if (role_code == 1) {
		role = 1.0;
	} else if (role_code == 2) {
		role = 8.0;
	} else if (role_code == 3) {
		role = 5.0;
	}
	bool foliage = (role_code == 0 || role_code == 2);
	float srow = (role_code == 4) ? dep_row : row_of(role, inst);
	vec4 rp2 = texelFetch(role_params, ivec2(int(srow + 0.5), 2), 0);

	vec3 to_sun = -normalize(sun_dir);
	vec3 wp_surf = v_wp_plane + v_to_cam * ((depth_01 * 2.0 - 1.0) * radius_w);

	float t;
	float variant = ga.b + hue_o;
	if (role_code == 4) {
		// Winter bare limb snow ridge: re-lit live by sun direction.
		float sl = dot(ln, to_sun);
		t = ga.g < 0.25 ? 0.12 : (sl > -0.05 ? 0.9 : 0.5);
		variant = 0.5;
	} else {
		float tone_bias = ga.g * 2.0 - 1.0;
		float ndl = dot(ln, to_sun);
		if (foliage) {
			ndl = crown_ndl18(ndl);
			t = crown_tone18(ndl + tone_bias, 0.01);
		} else {
			t = tone3(ndl, tone_bias, 0.01);
		}
		if (calm > 0.5 && form_occ(wp_surf + ln * 0.05, to_sun, inst) > 0.5) {
			t = min(t, foliage ? crown_cast18 : 0.1);
		}
		if (foliage && deposit * rp2.z * (snow_r * 4.0) > 1.0) {
			srow = dep_row;
		}
	}

	ALBEDO = palette_at(t + value_o, srow, variant);
	ALBEDO = haze17(ALBEDO, -VERTEX.z);
	if (lp_is_enclosed()) {
		ALBEDO = lp_plant_paint(v_pool, ALBEDO, ln.y);
	} else if (lp_is_outdoor()) {
		ALBEDO = lp_outdoor_lift(ALBEDO, v_pool, wp_surf.xz, ALBEDO, 0.85);
	}
	ALBEDO = painter_air_apply(ALBEDO, wp_surf, INV_VIEW_MATRIX, PROJECTION_MATRIX);
	ROUGHNESS = 1.0;
	// Match block-in's view-space crown normal and evaluate directional shadow reception on the
	// reconstructed outer 3D crown surface so shadow_normal_bias pushes outward, not toward camera.
	NORMAL = normalize((VIEW_MATRIX * vec4(ln, 0.0)).xyz);
	v_wp_light = wp_surf;
	LIGHT_VERTEX = (VIEW_MATRIX * vec4(wp_surf + ln * 0.35, 1.0)).xyz;
}

void light() {
	if (LIGHT_IS_DIRECTIONAL) {
		if (lp_is_enclosed()) {
			DIFFUSE_LIGHT += vec3(1.0);
		} else {
			float tc = tree_cast(ATTENUATION, v_wp_light);
			vec3 lit_mul = mix(vec3(1.0), cast_tint, tc);
			float cs = cloud_shadow_factor(v_wp_light.xz);
			if (cs > 0.0) {
				lit_mul = mix(lit_mul, cast_tint, cs * (1.0 - tc * 0.8));
			}
			DIFFUSE_LIGHT += lit_mul;
		}
	}
}
