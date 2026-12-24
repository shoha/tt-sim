// Multi-style procedural skybox for the painted look (docs/systems/painter.md).
//
// Unified multi-pass shader_type sky running identically on Forward Mobile (macOS Metal) and
// Forward+ (Windows/Linux):
//   1. AT_CUBEMAP_PASS (first branch): fast analytical Rayleigh/Ozone + PainterSheet gradient +
//      soft solar glow + far ground for clean IBL under Sky.PROCESS_MODE_INCREMENTAL. Never
//      calls fwidth(), SCREEN_UV, or QUARTER_RES_COLOR.
//   2. void_on > 0.5 (enclosed rooms/dungeons): deep indigo void with dithered corner vignette.
//   3. AT_QUARTER_RES_PASS (eye_on >= 0.5 only): curved planetary cloud shell intersection using
//      the procedural seamless 256x256 RGBA8 cloud_noise_lut (drifted by global uniform
//      sky_cloud_drift — zero engine clock references so radiance never rebuilds per frame),
//      3-tap Beer-Lambert optical depth + powder lift + dual-lobe Henyey-Greenstein silver
//      lining, packed strictly into 10-bit RGB (coverage, lit_tone, silver_lining) with
//      ALPHA = 1.0 for Forward Mobile RGB10A2_UNORM safety.
//   4. Full-res composite:
//      - Ortho table view (eye_on < 0.5): subtle vertical SCREEN_UV.y backdrop gradient from
//        shade-tinted foot_color at bottom toward soft horizon_color at top.
//      - Perspective eye view / glide (eye_on >= 0.5): analytical Rayleigh + Chappuis ozone
//        twilight belt + Mie aureole blended with PainterSheet tones, unclamped sky_sun_dir and
//        sky_moon_dir, 3D hashed night starfield, crisp limb-darkened sun disc and phased moon,
//        high-altitude full-res wispy cirrus, style-shaped QUARTER_RES_COLOR cumulus, and
//        4-octave periodic atmospheric mountain/forest ridges meeting foot_color seamlessly.

shader_type sky;
render_mode use_quarter_res_pass;

global uniform vec4 sky_cloud_drift;
global uniform vec4 weather_surface;

uniform vec3 zenith_color : source_color = vec3(0.62, 0.78, 0.95);
uniform vec3 horizon_color : source_color = vec3(0.88, 0.93, 0.95);
uniform vec3 foot_color : source_color = vec3(0.66, 0.74, 0.55);
uniform vec3 glow_color : source_color = vec3(1.0, 0.96, 0.88);
// How much of the sun's color the sky gathers around it (0 none).
uniform float glow_amount : hint_range(0.0, 1.0) = 0.35;
// Below 1 the zenith color reaches lower (a deeper sky).
uniform float sky_curve : hint_range(0.1, 2.0) = 0.6;
// The width of the soft band where the sky meets the far ground (EYEDIR.y).
uniform float foot_blend : hint_range(0.001, 0.5) = 0.08;

group_uniforms void_surround;
// 1 under an enclosed mood (PainterScene): the whole background is void_color, with a soft
// vignette that takes void_vignette of it away at the screen's corners.
uniform float void_on : hint_range(0.0, 1.0) = 0.0;
uniform vec3 void_color : source_color = vec3(0.03, 0.03, 0.06);
uniform float void_vignette : hint_range(0.0, 1.0) = 0.55;
const float VOID_INNER = 0.9;
const float VOID_OUTER = 1.32;
const float VOID_DITHER = 0.035;

group_uniforms eye;
// 0 in the table view; 1 at the eye (EyeSky), where clouds, celestial bodies, and ridges draw.
uniform float eye_on : hint_range(0.0, 1.0) = 0.0;
// The map's skyline (StreetSkyLook's 7 silhouette parameters).
uniform float eye_seed = 5.0;
uniform float hill_base_deg = -2.5;
uniform float hill_height_deg = 14.0;
uniform float hill_period : hint_range(2.0, 24.0, 1.0) = 5.0;
uniform float hill_angular : hint_range(0.0, 1.0) = 0.0;
uniform float crown_deg : hint_range(0.0, 3.0) = 0.6;
uniform float crown_freq = 50.0;
uniform float crown_shape : hint_range(0.0, 1.0) = 0.3;
// The mood's backdrop tones (PainterBackdrop): the three ranges, the tree-line, the sunlit tops.
uniform vec3 hill_far_color : source_color = vec3(0.62, 0.74, 0.90);
uniform vec3 hill_mid_color : source_color = vec3(0.50, 0.68, 0.62);
uniform vec3 hill_near_color : source_color = vec3(0.40, 0.62, 0.40);
uniform vec3 crown_color : source_color = vec3(0.24, 0.48, 0.32);
uniform vec3 hill_lit_color : source_color = vec3(0.62, 0.78, 0.42);
// The clouds' lit top, cool underside, and weather-modulated base coverage.
uniform vec3 cloud_light_color : source_color = vec3(1.0, 0.98, 0.92);
uniform vec3 cloud_shade_color : source_color = vec3(0.70, 0.72, 0.92);
uniform float cloud_cover : hint_range(0.0, 1.0) = 0.55;

group_uniforms sky_dynamics;
// Seamless 256x256 RGBA8 noise LUT generated procedurally by SkyNoiseLut.
uniform sampler2D cloud_noise_lut : repeat_enable, filter_linear_mipmap;
// Unclamped astronomical sun & moon directions (decoupled from LIGHT0's key-min/moon-el clamp).
uniform vec3 sky_sun_dir = vec3(0.45, 0.70, 0.55);
uniform vec3 sky_moon_dir = vec3(-0.45, -0.30, -0.55);
// 1 when PainterScene has published sky_sun_dir/sky_moon_dir; 0 falls back to LIGHT0_DIRECTION.
uniform float sky_sun_valid : hint_range(0.0, 1.0) = 0.0;
// Storm optical-depth thickening and underside cooling driven by rain/snow intensity.
uniform float cloud_storm_darkness : hint_range(0.0, 1.0) = 0.0;

group_uniforms sky_style;
// 7-uniform Style Profile block (RenderStyle.SKY_STYLE_PROFILES):
// Painted (default), Illustrated, Realistic, Dark Fantasy.
uniform float sky_style_step : hint_range(0.0, 1.0) = 0.55;
uniform float sky_cloud_softness : hint_range(0.0, 1.0) = 0.35;
uniform float sky_cloud_coverage : hint_range(0.0, 1.0) = 0.50;
uniform float sky_cirrus_amount : hint_range(0.0, 1.0) = 0.45;
uniform float sky_horizon_glow : hint_range(0.0, 2.0) = 0.85;
uniform float sky_palette_tint : hint_range(0.0, 1.0) = 0.72;
uniform float sky_star_strength : hint_range(0.0, 1.0) = 0.55;

const float TURN = 6.28318530718;
const float HALF_TURN = 3.14159265359;
// Concentric planetary shell geometry (km) for curved cloud perspective foreshortening.
const float PLANET_R = 6371.0;
const float CUMULUS_H = 2.4;
const float CIRRUS_H = 9.0;
// Degrees over which the near ridge rises out of foot_color at its foot.
const float FOOT_RISE_DEG = 1.6;
// Angular cosines for crisp solar (~1.6 deg) and lunar (~1.9 deg) discs.
const float SUN_DISC_COS = 0.99961;
const float MOON_DISC_COS = 0.99945;


float h1(float n, float off) {
	float p = fract(n * 0.1031 + off * 0.1731 + eye_seed * 0.0973);
	p *= p + 33.33;
	return fract(p * (p + p));
}


vec3 hash33(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.xxy + p.yxx) * p.zyx);
}


float screen_dither(vec2 frag_xy) {
	return fract(52.9829189 * fract(dot(frag_xy, vec2(0.06711056, 0.00583715))));
}


// Ray distance along EYEDIR (elevation sine dy) to a concentric shell at altitude h above radius r.
float ray_shell_dist(float dy, float r, float h) {
	float b = r * max(dy, 0.0);
	return -b + sqrt(b * b + 2.0 * r * h + h * h);
}


// Henyey-Greenstein scattering phase function (normalized for forward/back scatter balance).
float hg_phase(float cos_theta, float g) {
	float g2 = g * g;
	float denom = max(1.0 + g2 - 2.0 * g * cos_theta, 0.001);
	return (1.0 - g2) / (4.0 * HALF_TURN * pow(denom, 1.5));
}


// Periodic 1D value noise over one full turn of azimuth (t in [0, TURN), integer period).
float vnoise(float t, float period, float off, float ang) {
	float x = t / TURN * period;
	float i = floor(x);
	float f = x - i;
	float a = h1(mod(i, period), off);
	float b = h1(mod(i + 1.0, period), off);
	f = mix(f * f * (3.0 - 2.0 * f), f, ang);
	return mix(a, b, f);
}


// One round crown (or conifer cone) per cell along the near range tree-line.
float crowns(float t, float freq, float off) {
	float x = t / TURN * freq;
	float i = floor(x);
	float f = x - i;
	float hgt = 0.35 + 0.65 * h1(mod(i, freq), off);
	float u = 2.0 * f - 1.0;
	return hgt * mix(sqrt(max(1.0 - u * u, 0.0)), 1.0 - abs(u), crown_shape);
}


// 4-octave periodic mountain/forest ridge profile at azimuth t (degrees).
// Preserves all 7 StreetSkyLook silhouette controls while adding craggy high-frequency shoulders.
float hill_top(float t, float fi, float tt) {
	float ang = hill_angular * (1.0 - 0.72 * tt);
	float p1 = max(floor(hill_period * mix(1.0, 2.0, tt) + 0.5) + fi, 2.0);
	float p2 = floor(p1 * 2.1) + 1.0;
	float p3 = floor(p2 * 2.05) + 1.0;
	float p4 = floor(p3 * 1.95) + 1.0;

	float o1 = vnoise(t, p1, fi * 17.3 + 2.0, ang);
	float o2 = vnoise(t, p2, fi * 5.1 + 9.0, ang);
	float o3 = vnoise(t, p3, fi * 11.7 + 23.0, ang);
	float o4 = vnoise(t, p4, fi * 19.9 + 41.0, ang);

	// Blend toward ridged-abs crags on angular alpine/badlands ranges without disturbing rolling hills.
	float r2 = 1.0 - abs(o2 * 2.0 - 1.0);
	float r3 = 1.0 - abs(o3 * 2.0 - 1.0);
	float r4 = 1.0 - abs(o4 * 2.0 - 1.0);
	float n = (
		0.52 * o1
		+ 0.26 * mix(o2, r2 * r2, ang * 0.75)
		+ 0.14 * mix(o3, r3 * r3, ang * 0.85)
		+ 0.08 * mix(o4, r4, ang * 0.70)
	);
	float profile = max(0.5 + (n - 0.5) * 1.85, mix(0.44, 0.22, tt));
	return hill_base_deg + hill_height_deg * mix(1.0, 0.42, tt) * profile;
}


vec3 active_sun_dir() {
	if (sky_sun_valid > 0.5) {
		return normalize(sky_sun_dir);
	}
	return LIGHT0_ENABLED ? normalize(LIGHT0_DIRECTION) : normalize(sky_sun_dir);
}


vec3 active_moon_dir(vec3 sun_dir) {
	if (sky_sun_valid > 0.5) {
		return normalize(sky_moon_dir);
	}
	return normalize(vec3(-sun_dir.x, clamp(-sun_dir.y * 1.4 + 0.25, -0.5, 0.75), -sun_dir.z));
}


// Analytical Rayleigh + Chappuis Ozone twilight belt + Mie solar aureole blended with
// PainterSheet curated tones via sky_palette_tint. Safe for both AT_CUBEMAP_PASS and full-res.
vec3 atmosphere_color(vec3 dir, vec3 sun_dir, bool detailed) {
	float y = clamp(dir.y, 0.0, 1.0);
	float sy = clamp(sun_dir.y, -1.0, 1.0);
	float mu = dot(dir, sun_dir);

	float day_t = smoothstep(-0.08, 0.24, sy);
	float twilight_t = smoothstep(-0.22, 0.01, sy) * (1.0 - smoothstep(0.08, 0.42, sy));
	float night_t = smoothstep(0.04, -0.15, sy);

	// Fast rational optical airmass approximation (matches Kasten-Young without pow()).
	float oy = 1.0 - y;
	float airmass = 1.0 / (y + 0.115 * oy * oy + 0.032);
	float horiz_scatter = clamp(1.0 - exp(-airmass * 0.27), 0.0, 1.0);

	// Physical Rayleigh + Ozone curves in linear light.
	vec3 phys_day_zen = vec3(0.042, 0.155, 0.54);
	vec3 phys_day_hor = vec3(0.45, 0.67, 0.88);
	vec3 phys_day = mix(phys_day_zen, phys_day_hor, horiz_scatter);

	vec3 phys_twi_zen = vec3(0.024, 0.055, 0.21);
	vec3 phys_twi_warm = vec3(0.96, 0.31, 0.09);
	vec3 phys_twi_rose = vec3(0.44, 0.19, 0.36);
	vec3 phys_twi_shadow = vec3(0.055, 0.075, 0.17);
	float sun_side = smoothstep(-0.35, 0.65, mu);
	float venus_band = smoothstep(0.0, 0.09, y) * (1.0 - smoothstep(0.11, 0.38, y));
	vec3 anti_sun_hor = mix(phys_twi_shadow, phys_twi_rose, venus_band * 0.85);
	vec3 twi_hor = mix(anti_sun_hor, phys_twi_warm, sun_side);
	vec3 phys_twi = mix(phys_twi_zen, twi_hor, pow(horiz_scatter, 0.82));

	vec3 phys_night_zen = vec3(0.007, 0.013, 0.042);
	vec3 phys_night_hor = vec3(0.025, 0.042, 0.088);
	vec3 phys_night = mix(phys_night_zen, phys_night_hor, horiz_scatter);

	vec3 phys = mix(phys_night, phys_day, day_t);
	phys = mix(phys, phys_twi, twilight_t * 0.88);

	// Curated PainterSheet gradient, blended with physical atmosphere via sky_palette_tint.
	vec3 sheet_sky = mix(horizon_color, zenith_color, pow(y, sky_curve));
	vec3 col = mix(phys, sheet_sky, sky_palette_tint);

	// Preserve Chappuis ozone rose/amber twilight richness even on high palette-tint styles.
	if (detailed && twilight_t > 0.001) {
		float oz_weight = twilight_t * sky_horizon_glow * (0.28 + 0.52 * (1.0 - sky_palette_tint));
		vec3 oz_tint = mix(phys_twi_rose, phys_twi_warm, sun_side);
		float oz_mask = horiz_scatter * (0.45 + 0.55 * venus_band + 0.45 * sun_side);
		col = mix(col, max(col, oz_tint * 0.85), clamp(oz_weight * oz_mask * 0.52, 0.0, 0.65));
	}

	// Storm overcast atmospheric cooling/muting.
	if (cloud_storm_darkness > 0.001) {
		vec3 storm_air = mix(horizon_color, cloud_shade_color, 0.62) * 0.68;
		col = mix(col, storm_air, cloud_storm_darkness * 0.38 * (0.55 + 0.45 * horiz_scatter));
	}

	// Mie forward-scattering solar aureole around the unclamped sun direction (pow-free).
	float toward = max(mu, 0.0);
	float t2 = toward * toward;
	float t4 = t2 * t2;
	float t8 = t4 * t4;
	float t24 = t8 * t8 * t8;
	float t48 = t24 * t24;
	float t96 = t48 * t48;
	float sun_lift = smoothstep(-0.16, 0.12, sy);
	float storm_att = 1.0 - 0.55 * cloud_storm_darkness;
	float mie = t4 * 0.55 + t24 * 0.45 + (detailed ? t96 * 0.32 : 0.0);
	float glow_strength = clamp(mie * glow_amount * sky_horizon_glow * sun_lift * storm_att, 0.0, 1.0);
	vec3 mie_col = mix(glow_color, vec3(1.0, 0.44, 0.14), twilight_t * (1.0 - 0.45 * sky_palette_tint));
	col = mix(col, mie_col, glow_strength * (1.0 - night_t * 0.65));

	// Below-horizon transition into far ground foot_color.
	float below = smoothstep(0.0, -foot_blend, dir.y);
	col = mix(col, foot_color, below);
	return col;
}


// Quarter-res curved planetary cumulus shell evaluation.
// Returns (coverage, lit_tone, silver_lining) strictly in [0, 1] for 10-bit RGB10A2_UNORM safety.
vec3 eval_cumulus_quarter(vec3 dir, vec3 sun_dir, vec3 moon_dir) {
	if (dir.y <= 0.001) {
		return vec3(0.0, 0.5, 0.0);
	}
	float dist = ray_shell_dist(dir.y, PLANET_R, CUMULUS_H);
	vec2 shell_p = dir.xz * (dist / CUMULUS_H);
	vec2 uv = shell_p * 0.165 + vec2(eye_seed * 0.037, eye_seed * 0.023);
	vec2 drift = sky_cloud_drift.xy;

	// Base Perlin-Worley shape + subtle painterly brush UV warp driven by sky_style_step.
	// Dyadic drift multiplier (1.25 * 64.0 = 80.0) wraps seamlessly with Wind.SKY_DRIFT_WRAP.
	vec4 n_base = texture(cloud_noise_lut, uv + drift);
	vec2 warp = (n_base.ga - 0.5) * mix(0.055, 0.125, sky_style_step);
	vec4 n_det = texture(cloud_noise_lut, uv * 2.25 + drift * 1.25 + warp + vec2(0.31, 0.67));

	float night_t = smoothstep(0.04, -0.15, sun_dir.y);
	float eff_cov = clamp(cloud_cover + (sky_cloud_coverage - 0.5) * 0.55, 0.0, 0.98);
	// Part non-storm clouds gently at night so stars and the moon shine through clear skies.
	eff_cov *= mix(1.0, 0.56, night_t * (1.0 - cloud_storm_darkness));

	float shape = n_base.r * 0.62 + n_det.g * 0.28 + n_det.b * 0.10;
	float erode = (1.0 - n_det.b) * mix(0.14, 0.25, sky_cloud_softness) * (1.0 - 0.45 * eff_cov);
	float billow = shape - erode;

	float thresh = mix(0.86, 0.24, eff_cov);
	float edge_w = mix(0.038, 0.20, sky_cloud_softness);
	float raw_cov = smoothstep(thresh, thresh + edge_w, billow);
	float horiz_fade = exp(-dist * 0.0115) * smoothstep(0.004, 0.052, dir.y);
	float coverage = raw_cov * horiz_fade;

	// Skip directional shadow taps well outside any cloud fringe (keeps bilinear upsample smooth).
	if (billow < thresh - 0.14) {
		return vec3(0.0, 0.65, 0.0);
	}

	// 3 directional Beer-Lambert shadow taps projected toward the unclamped sun (or moon at night).
	float sun_vis = smoothstep(-0.14, 0.14, sun_dir.y);
	float moon_vis = smoothstep(0.06, -0.10, sun_dir.y) * smoothstep(-0.04, 0.18, moon_dir.y);
	vec3 light_dir = sun_vis >= moon_vis * 0.5 ? sun_dir : moon_dir;
	vec2 sun_proj = light_dir.xz / max(abs(light_dir.y) + 0.42, 0.42);
	float proj_len = length(sun_proj);
	if (proj_len > 1.4) {
		sun_proj *= 1.4 / proj_len;
	}
	vec2 step_uv = sun_proj * 0.038;

	vec4 s1 = texture(cloud_noise_lut, uv + drift + step_uv * 0.8);
	vec4 s2 = texture(cloud_noise_lut, uv + drift + step_uv * 2.1);
	vec4 s3 = texture(cloud_noise_lut, uv + drift + step_uv * 4.0);
	float t1 = max((s1.r * 0.68 + s1.g * 0.32) - (thresh - 0.05), 0.0);
	float t2 = max((s2.r * 0.68 + s2.g * 0.32) - (thresh - 0.05), 0.0);
	float t3 = max((s3.r * 0.68 + s3.g * 0.32) - (thresh - 0.05), 0.0);
	float local_thick = max(billow - thresh, 0.0) * 1.65;
	float tau = local_thick + (t1 * 0.45 + t2 * 0.35 + t3 * 0.20) * 3.1;

	float absorption = mix(2.25, 4.10, cloud_storm_darkness);
	float beer = exp(-tau * absorption);
	float powder = 1.0 - exp(-2.4 * max(tau, 0.05));
	float crest_lift = clamp((billow - thresh) * 2.4, 0.0, 1.0);
	float direct_energy = max(sun_vis, moon_vis * 0.65);
	float lit_direct = beer * mix(0.55, 1.15, powder) * direct_energy;
	float lit_tone = clamp(
		(0.08 + lit_direct * 0.78 + crest_lift * 0.18 * direct_energy)
			* (1.0 - 0.40 * cloud_storm_darkness),
		0.0,
		1.0
	);

	// Dual-lobe Henyey-Greenstein sunward silver lining.
	float mu = dot(dir, sun_dir);
	float hg = hg_phase(mu, 0.72) * 0.78 + hg_phase(mu, -0.22) * 0.22;
	float silver = clamp(
		hg * exp(-tau * 0.90) * (0.25 + 0.75 * raw_cov) * sun_vis * horiz_fade * 0.62,
		0.0,
		1.0
	);
	return vec3(clamp(coverage, 0.0, 1.0), lit_tone, silver);
}


// Subtle 3D spherical cell starfield (fades with twilight, horizon haze, and cloud cover).
vec3 eval_stars(vec3 dir, float night_t, float cloud_cov) {
	float vis = (
		night_t
		* sky_star_strength
		* smoothstep(0.03, 0.20, dir.y)
		* (1.0 - cloud_cov * 0.94)
		* (1.0 - cloud_storm_darkness * 0.72)
	);
	if (vis <= 0.002) {
		return vec3(0.0);
	}
	vec3 acc = vec3(0.0);
	// Primary landmark stars.
	vec3 p1 = dir * 195.0;
	vec3 id1 = floor(p1);
	vec3 f1 = fract(p1) - 0.5;
	vec3 r1 = hash33(id1 + vec3(eye_seed * 0.13));
	if (r1.x > 0.978) {
		vec3 off = (r1 - 0.5) * 0.50;
		float d = length(f1 - off);
		float radius = mix(0.28, 0.16, sky_star_strength);
		float star = smoothstep(radius, 0.0, d) * (0.60 + 0.40 * r1.y);
		vec3 tint = mix(vec3(0.76, 0.88, 1.0), vec3(1.0, 0.92, 0.78), r1.z);
		acc += tint * star * 1.45;
	}
	// Secondary fine dust stars.
	vec3 p2 = dir * 340.0;
	vec3 id2 = floor(p2);
	vec3 f2 = fract(p2) - 0.5;
	vec3 r2 = hash33(id2 + vec3(eye_seed * 0.29 + 17.0));
	if (r2.x > 0.974) {
		vec3 off2 = (r2 - 0.5) * 0.52;
		float d2 = length(f2 - off2);
		float star2 = smoothstep(0.22, 0.0, d2) * (0.40 + 0.60 * r2.y);
		acc += vec3(0.84, 0.90, 1.0) * star2 * 0.72;
	}
	return acc * vis;
}


// Crisp limb-darkened sun disc and phased lunar disc (rendered behind clouds and ridges).
vec3 add_celestials(vec3 col, vec3 dir, vec3 sun_dir, vec3 moon_dir, float cloud_cov) {
	float above_hor = smoothstep(-0.025, 0.025, dir.y);
	if (above_hor <= 0.001) {
		return col;
	}
	float clear_sky = (1.0 - cloud_cov * 0.86) * (1.0 - cloud_storm_darkness * 0.78);

	// Sun disc with soft limb darkening and tight solar corona.
	float sun_dot = dot(dir, sun_dir);
	if (sun_dot > 0.994 && sun_dir.y > -0.06) {
		float disc = smoothstep(SUN_DISC_COS - 0.00022, SUN_DISC_COS + 0.00012, sun_dot);
		float limb = sqrt(clamp((sun_dot - (SUN_DISC_COS - 0.00022)) / 0.00060, 0.0, 1.0));
		float corona = smoothstep(0.994, 1.0, sun_dot) * 0.40;
		float twilight_t = smoothstep(-0.10, 0.02, sun_dir.y) * (1.0 - smoothstep(0.06, 0.34, sun_dir.y));
		vec3 sun_col = mix(glow_color * 1.18, vec3(1.18, 0.58, 0.18), twilight_t * 0.75);
		col += sun_col * (disc * (0.65 + 0.35 * limb) + corona) * clear_sky * above_hor;
	}

	// Phased moon disc on sky_moon_dir at twilight and night.
	float moon_vis = smoothstep(0.14, -0.06, sun_dir.y);
	float moon_dot = dot(dir, moon_dir);
	if (moon_vis > 0.005 && moon_dot > 0.992 && moon_dir.y > -0.05) {
		float m_disc = smoothstep(MOON_DISC_COS - 0.00016, MOON_DISC_COS + 0.00010, moon_dot);
		float m_halo = smoothstep(0.992, 1.0, moon_dot) * 0.28 * sky_horizon_glow;
		// Construct local tangent normal on the lunar disc for crescent/gibbous phase shading.
		vec3 up_ref = abs(moon_dir.y) < 0.95 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
		vec3 mx = normalize(cross(up_ref, moon_dir));
		vec3 my = cross(moon_dir, mx);
		vec2 local_xy = vec2(dot(dir, mx), dot(dir, my)) / 0.0332;
		float z2 = max(1.0 - dot(local_xy, local_xy), 0.0);
		vec3 surf_n = normalize(mx * local_xy.x + my * local_xy.y - moon_dir * sqrt(z2));
		// Sculpted waxing-gibbous terminator so the lunar phase reads crisply across night hours.
		vec3 phase_dir = normalize(mix(-sun_dir, mx * 0.78 + my * 0.32 - moon_dir * 0.54, 0.65));
		float phase = smoothstep(-0.12, 0.30, dot(surf_n, phase_dir));
		vec3 moon_col = vec3(0.92, 0.95, 1.04) * (0.10 + 0.90 * phase);
		col = mix(col, max(col, moon_col), m_disc * moon_vis * clear_sky * above_hor);
		col += vec3(0.45, 0.58, 0.80) * m_halo * moon_vis * clear_sky * above_hor;
	}
	return col;
}


// Full-res high-altitude wispy cirrus streaks on a concentric 9 km curved shell.
vec3 add_cirrus(vec3 col, vec3 dir, vec3 sun_dir, float cumulus_cov) {
	float strength = sky_cirrus_amount * (1.0 - 0.70 * cloud_storm_darkness);
	if (strength <= 0.005 || dir.y <= 0.008 || cumulus_cov > 0.96) {
		return col;
	}
	float dist = ray_shell_dist(dir.y, PLANET_R, CIRRUS_H);
	vec2 shell_p = dir.xz * (dist / CIRRUS_H);
	// Anisotropic stretch along wind drift so streaks read as wind-swept jet-stream fibers.
	vec2 drift_hi = sky_cloud_drift.zw;
	vec2 uv_a = shell_p * vec2(0.065, 0.145) + drift_hi + vec2(eye_seed * 0.019, 0.11);
	vec4 ca = texture(cloud_noise_lut, uv_a);
	if (ca.a < 0.30) {
		return col;
	}
	// Dyadic drift multiplier (1.1875 * 64.0 = 76.0) wraps seamlessly with Wind.SKY_DRIFT_WRAP.
	vec2 uv_b = shell_p * vec2(0.16, 0.34) + drift_hi * 1.1875 + (ca.rg - 0.5) * 0.16;
	vec4 cb = texture(cloud_noise_lut, uv_b);

	float streak = ca.a * 0.62 + cb.b * 0.38;
	float wisp = smoothstep(0.56, 0.86, streak) * exp(-dist * 0.0042) * smoothstep(0.01, 0.14, dir.y);
	float alpha = clamp(wisp * strength * 0.68 * (1.0 - cumulus_cov * 0.85), 0.0, 0.75);
	if (alpha <= 0.002) {
		return col;
	}
	float twilight_t = smoothstep(-0.14, 0.02, sun_dir.y) * (1.0 - smoothstep(0.08, 0.38, sun_dir.y));
	float night_t = smoothstep(0.04, -0.15, sun_dir.y);
	vec3 cirrus_col = mix(cloud_light_color, mix(glow_color, vec3(1.0, 0.48, 0.22), 0.45), twilight_t * 0.82);
	cirrus_col = mix(cirrus_col, cloud_shade_color * 0.65, night_t * 0.70);
	return mix(col, cirrus_col, alpha);
}


// Composite quarter-res cumulus (coverage, lit_tone, silver_lining) with full-res style shaping.
vec3 composite_cumulus(vec3 col, vec3 dir, vec3 sun_dir, vec3 q_cloud) {
	float cov = q_cloud.r;
	if (cov <= 0.002 || dir.y <= 0.001) {
		return col;
	}
	float tone = q_cloud.g;
	float silver = q_cloud.b;

	// Painterly value bands controlled continuously by sky_style_step (0 smooth -> 1 crisp cel).
	float step_w = mix(0.12, 0.025, smoothstep(0.40, 0.85, sky_style_step));
	float band = mix(0.10, 0.54, smoothstep(0.32 - step_w, 0.32 + step_w, tone));
	band = mix(band, 0.98, smoothstep(0.64 - step_w, 0.64 + step_w, tone));
	float shaped_tone = mix(tone, band, sky_style_step);

	// Crispness refinement in full-res so Painted/Illustrated edges stay sharp despite quarter-res.
	float crisp_cov = smoothstep(0.08, mix(0.16, 0.56, sky_cloud_softness), cov);
	float alpha = clamp(mix(cov, crisp_cov, (1.0 - sky_cloud_softness) * 0.78), 0.0, 1.0);

	float twilight_t = smoothstep(-0.16, 0.02, sun_dir.y) * (1.0 - smoothstep(0.08, 0.38, sun_dir.y));
	float night_t = smoothstep(0.04, -0.15, sun_dir.y);

	vec3 c_shade = mix(cloud_shade_color * 0.82, cloud_shade_color * 0.40, cloud_storm_darkness);
	vec3 c_light = mix(cloud_light_color, mix(cloud_light_color, glow_color, 0.58), twilight_t * 0.68);
	c_light = mix(c_light, mix(cloud_shade_color, vec3(0.46, 0.55, 0.72), 0.48), night_t * 0.50);
	vec3 c_col = mix(c_shade, c_light, shaped_tone);

	// Luminous sunward silver lining rim.
	float rim_gain = sky_horizon_glow * mix(0.85, 1.45, 1.0 - sky_palette_tint * 0.45);
	c_col += glow_color * silver * rim_gain * (1.0 - 0.40 * cloud_storm_darkness);

	// Dissolve low distant clouds gently into the horizon band.
	float dist_haze = smoothstep(0.09, 0.008, dir.y);
	c_col = mix(c_col, horizon_color, dist_haze * 0.42);
	return mix(col, c_col, alpha);
}


// Upgraded 4-octave periodic atmospheric mountain/forest ridges + near tree-line meeting foot_color.
vec3 add_ridges(vec3 col, vec3 dir, vec3 sun_dir) {
	float el = degrees(asin(clamp(dir.y, -1.0, 1.0)));
	if (el >= hill_base_deg + hill_height_deg + crown_deg + 1.5) {
		return col;
	}
	float az = atan(dir.x, -dir.z) + HALF_TURN;
	float sun_horiz = length(sun_dir.xz);
	float dir_horiz = max(length(dir.xz), 1e-4);
	float sun_up = smoothstep(-0.12, 0.14, sun_dir.y);
	float facing = (
		sun_horiz > 1e-4
		? (dot(dir.xz, sun_dir.xz) / (dir_horiz * sun_horiz))
			* sun_up
			* smoothstep(0.0, 0.10, sun_horiz)
		: 0.0
	);
	float aa = max(fwidth(el), 0.004);
	float f_pos = max(facing, 0.0);
	float glow_t = f_pos * f_pos;

	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		float tt = fi * 0.5;
		bool nearest = i == 2;
		float top = hill_top(az, fi, tt);
		float crown_top = top;
		if (nearest) {
			crown_top += crown_deg * crowns(az, floor(crown_freq), 9.0);
		}
		float soft = nearest ? aa * 1.2 : max(mix(0.65, 0.28, tt), aa);
		float m = 1.0 - smoothstep(crown_top - soft, crown_top + soft, el);
		if (m <= 0.0) {
			continue;
		}
		vec3 c = i == 0 ? hill_far_color : (i == 1 ? hill_mid_color : hill_near_color);
		// Sunlit ridge crest band on the sunward side, stronger on nearer ranges.
		float depth = top - el;
		float band = max(top - hill_base_deg, 0.2) * mix(0.24, 0.40, tt);
		float lit = 1.0 - smoothstep(band * 0.55, band, depth);
		c = mix(c, hill_lit_color, lit * mix(0.25, 0.55, tt) * (0.30 + 0.70 * glow_t));
		if (nearest) {
			float canopy = crown_deg * (0.6 + 0.9 * vnoise(az, floor(crown_freq * 0.15), 71.0, 0.0));
			float in_crown = smoothstep(-0.15, 0.15, el - (top - canopy));
			vec3 crown_c = mix(crown_color, hill_lit_color, 0.30 * glow_t);
			c = mix(c, crown_c, in_crown * step(0.05, crown_deg));
			c = mix(c, foot_color, 1.0 - smoothstep(hill_base_deg, hill_base_deg + FOOT_RISE_DEG, el));
		} else {
			// Farther ranges dissolve into atmospheric horizon haze toward their feet.
			float foot = 1.0 - clamp((el - hill_base_deg) / max(top - hill_base_deg, 0.1), 0.0, 1.0);
			vec3 mist_col = mix(horizon_color, glow_color, glow_t * 0.22 * sky_horizon_glow);
			c = mix(c, mist_col, foot * foot * mix(0.72, 0.45, tt));
		}
		col = mix(col, c, m);
	}
	return col;
}


void sky() {
	vec3 dir = normalize(EYEDIR);
	vec3 sun_dir = active_sun_dir();
	vec3 out_col = vec3(0.0);

	// 1. AT_CUBEMAP_PASS MUST BE FIRST: Godot can set AT_CUBEMAP_PASS and AT_QUARTER_RES_PASS
	// simultaneously when writing octahedral radiance mips. Output only fast analytical IBL.
	if (AT_CUBEMAP_PASS) {
		out_col = void_on > 0.5 ? void_color : atmosphere_color(dir, sun_dir, false);
	} else if (void_on > 0.5) {
		// 2. Enclosed dungeon / indoor void surround (early-exit in quarter-res too).
		if (!AT_QUARTER_RES_PASS) {
			vec2 d = (SCREEN_UV - 0.5) * vec2(1.0, 0.82);
			float fall = smoothstep(VOID_INNER, VOID_OUTER, length(d) * 2.0);
			float grain = screen_dither(FRAGCOORD.xy);
			out_col = (
				void_color
				* (1.0 - void_vignette * fall)
				* (1.0 + VOID_DITHER * (grain - 0.5))
			);
		}
	} else if (AT_QUARTER_RES_PASS) {
		// 3. Quarter-res curved planetary cloud shell pass (early-exit in table view -> ~0 ms).
		if (eye_on >= 0.5) {
			vec3 moon_dir = active_moon_dir(sun_dir);
			out_col = eval_cumulus_quarter(dir, sun_dir, moon_dir);
		}
	} else if (eye_on < 0.5) {
		// 4a. Ortho table view (eye_on < 0.5): subtle vertical SCREEN_UV.y backdrop gradient
		// around foot_color so the board sits in a gentle atmospheric field instead of a flat slab.
		float top_t = smoothstep(0.55, 0.0, SCREEN_UV.y);
		float bot_t = smoothstep(0.45, 1.0, SCREEN_UV.y);
		vec3 shade_foot = mix(foot_color, foot_color * 0.84 + cloud_shade_color * 0.08, 0.38);
		vec3 ortho_col = mix(foot_color, shade_foot, bot_t);
		ortho_col = mix(ortho_col, mix(foot_color, horizon_color, 0.26), top_t);
		float grain = screen_dither(FRAGCOORD.xy);
		out_col = ortho_col + (grain - 0.5) * (1.0 / 255.0);
	} else if (dir.y < sin(radians(hill_base_deg - 0.5))) {
		// Below the near ridge foot: exact foot_color handoff to ground skirt without sky ALU cost.
		out_col = foot_color;
	} else {
		// 4b. Full-res Perspective / EyeView / EyeGlide composite.
		vec3 moon_dir = active_moon_dir(sun_dir);
		vec3 col = atmosphere_color(dir, sun_dir, true);
		vec3 q_cloud = QUARTER_RES_COLOR.rgb;
		float night_t = smoothstep(0.04, -0.15, sun_dir.y);

		col += eval_stars(dir, night_t, q_cloud.r);
		col = add_celestials(col, dir, sun_dir, moon_dir, q_cloud.r);
		col = add_cirrus(col, dir, sun_dir, q_cloud.r);
		col = composite_cumulus(col, dir, sun_dir, q_cloud);
		float storm_flash = clamp(weather_surface.z, 0.0, 1.0);
		if (storm_flash > 0.001) {
			float cloud_lit = smoothstep(0.15, 0.85, q_cloud.r) * smoothstep(0.02, 0.45, dir.y);
			col += vec3(0.45, 0.56, 0.78) * (storm_flash * (0.14 + 0.42 * cloud_lit));
		}
		col = add_ridges(col, dir, sun_dir);
		out_col = col;
	}

	COLOR = out_col;
	ALPHA = 1.0;
}
