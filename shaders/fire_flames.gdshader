shader_type spatial;
// V2 multi-layered hand-painted gouache flames (FireField / FireLook):
//   - 2-card crossed/curved painterly flame cluster close up (`UV2.x > 0.5` companion layer),
//     collapsing cleanly to 1 billboard past LOD_SINGLE_DIST_M (45 m) in the vertex shader.
//   - 4-step gouache palette (#FFF7D6 cream heart -> #FFB324 gold body -> #F04E14 vermilion
//     licking tongues -> translucent crimson brush wisps) + self-contained soft premul warm
//     painted aura that radiates cleanly under TONE_MAPPER_LINEAR with env.glow_enabled = false.
//   - Smooth Wind curl advection + 16 Hz painterly brush-edge silhouette boil, rain height
//     damping (`weather_surface.x`), TOWARD_CAMERA = 0 in Perspective (grounded in EyeView &
//     PerspectiveOrbitView), depth melt, and painter_air_apply atmospheric distance haze.
//   - 4 user varyings (<= 6 budget, 19/31 Metal slots on mobile & forward_plus).
render_mode unshaded, blend_premul_alpha, depth_draw_never, depth_test_disabled, cull_disabled, shadows_disabled, fog_disabled, skip_vertex_transform;

#include "res://shaders/fire_noise.gdshaderinc"
#include "res://shaders/wind_global.gdshaderinc"
#include "res://painter/shaders/painter_air.gdshaderinc"

global uniform vec4 foliage_sun;
// The mood's flame core (PainterFireTint): rgb a LINEAR tone, a the share of it the cream heart
// takes over TONE_CREAM. 0 draws the shader's own.
global uniform vec4 fire_flame_core;
global uniform vec4 weather_surface;
uniform sampler2D depth_texture : hint_depth_texture, filter_linear;
// Optional FireBook flipbook (bound when loaded; procedural gouache fallback runs when
// `procedural_only > 0`, and `drawings == 0 && procedural_only == 0` collapses quads).
uniform sampler2DArray flipbook : filter_linear_mipmap, repeat_disable;
uniform vec4 seq_bounds[16];
uniform ivec4 class_first = ivec4(0, 3, 5, 8);
uniform int drawings = 0;
uniform int procedural_only = 0;
uniform vec2 wind = vec2(0.25, 0.0);

const float PROXIMITY_FADE = 0.35;
const float OCCLUDE_TOLERANCE = 0.25;
const float DRAWING_RATE = 14.0;
const float RATE_JITTER = 0.08;
// 16 Hz painterly brush-edge boil (lively gouache brushwork without stiff 12 Hz quad snapping).
const float HOLD_RATE = 16.0;
const float ROOM = 2.1;
const vec2 CLASS_SHARE = vec2(0.8, 1.0);
// Orthographic depth bias; scaled to 0.0 in Perspective (PROJECTION_MATRIX[3][3] < 0.5) so
// EyeView / PerspectiveOrbitView flames stay grounded on their coal beds.
const float TOWARD_CAMERA_M = 0.12;
const float TOWARD_CAMERA = 0.25;
// Companion cross-plane collapses past 45 m camera distance for single-billboard far LOD.
const float LOD_SINGLE_DIST_M = 45.0;
const vec2 SIZE_JITTER = vec2(0.87, 1.13);
const vec3 SHAPE_JITTER = vec3(0.25, 0.18, 0.15);
const float BOOK_TEXELS = 128.0;
const float TILE_ASPECT = 0.75;
const float LOOK_BLUR = 0.85;
const vec2 FAR_AT = vec2(0.55, 1.15);
const float FAR_BLUR = 1.1;
const vec2 NIGHT_GATE = vec2(0.004, 0.28);
const float FOOT_SHARE = 0.99;
const float FOOT_SOFT = 0.2;
const float FOOT_CURVE = 2.4;
const float FOOT_LIFT = 0.16;
const float FOOT_LIFT_H = 0.3;
const vec2 HOT_FROM = vec2(0.35, 0.95);
const float LEAN_MIN = 0.65;
const float LEAN_REACH = 1.4;
const float SIDE_SOFT = 0.15;
const float TONGUE_SWAY = 0.052;
const float TONGUE_K = 3.2;
const float TONGUE_RATE = 6.8;
const float TONGUE_SPLIT = 22.0;
const float TONGUE_CUT = 0.42;
const float TONGUE_TAPER = 0.12;
const vec2 TONGUE_CUT_H = vec2(0.25, 1.25);
const float TONGUE_UP = 0.30;
const vec2 TONGUE_UP_H = vec2(0.45, 1.35);
const vec2 TONGUE_FOOT_H = vec2(0.08, 0.42);
const float LOOK_HEAT = 0.62;
const vec4 LOOK_STOPS = vec4(0.05, 0.15, 0.27, 0.40);
const float LOOK_BLEED = 0.018;
const float LOOK_FAR_SOFT = 0.014;
const vec2 LOOK_RIM = vec2(0.22, 0.5);
// Linear 4-step gouache palette (#FFF7D6 -> #FFB324 -> #F04E14 -> translucent crimson brush wisps).
const vec3 TONE_CREAM = vec3(1.0, 0.935, 0.675);
const vec3 TONE_GOLD = vec3(1.0, 0.455, 0.018);
const vec3 TONE_AMBER = vec3(0.95, 0.24, 0.012);
const vec3 TONE_ORANGE = vec3(0.87, 0.075, 0.008);
const vec3 TONE_CRIMSON = vec3(0.46, 0.012, 0.015);
// Self-contained soft premul warm painted aura (radiates cleanly under TONE_MAPPER_LINEAR).
const vec3 AURA_WARM = vec3(1.0, 0.42, 0.055);
const vec3 AURA_OUTER = vec3(0.88, 0.18, 0.015);
const float AURA_DAY = 0.22;
const float AURA_NIGHT = 0.58;
const vec3 EMBER_TINT = vec3(1.0, 0.22, 0.02);
const vec3 SPARK_WHITE = vec3(1.0, 0.95, 0.72);
const vec3 SPARK_GOLD = vec3(1.0, 0.6, 0.16);
const vec2 SPARK_TIE = vec2(-0.2, 0.0);
const float SPARK_AIR = 0.6;
const vec2 SPARK_COOL_H = vec2(0.5, 1.3);
const vec2 SPARK_FADE_H = vec2(1.1, 1.7);
const float KIND_SPARK = 1.0;
const float SPARK_RISE_M = 1.8;
const float SPARK_RATE = 0.45;
const float SPARK_DRIFT_M = 0.45;
const uint PICK_SEQUENCE = 1u;
const uint PICK_PHASE = 2u;
const uint PICK_MIRROR = 3u;
const uint PICK_PARTING = 4u;
const uint PICK_SIZE = 5u;
const uint PICK_TALL = 6u;
const uint PICK_WIDE = 7u;
const uint PICK_TILT = 8u;
const uint PICK_HOTNESS = 9u;

// 4 user varyings total (<= 6 ceiling -> 19/31 Metal slots):
// (kind + 2.0*companion_flag, spark life / companion_weight, hot, parting phase)
varying flat vec4 f_state;
// (hotness, smooth lick phase, flipbook layer or -1.0 for procedural)
varying flat vec3 f_bands;
varying vec2 f_uv;
varying vec3 f_world;

vec2 flame_wind() {
	vec2 still = length(wind) > 1e-4 ? normalize(wind) : wind_dir.xy;
	vec2 mixed = mix(still, wind_dir.xy, wind_motion());
	vec2 dir = dot(mixed, mixed) > 1e-6 ? normalize(mixed) : wind_dir.xy;
	return dir * length(wind);
}

uint fire_pcg(uint v) {
	uint state = v * 747796405u + 2891336453u;
	uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
	return (word >> 22u) ^ word;
}

float fire_pick(uint fire, uint k) {
	return float(fire_pcg(fire ^ fire_pcg(k)) >> 8u) * (1.0 / 16777216.0);
}

void vertex() {
	float kind = floor(INSTANCE_CUSTOM.z + 1e-4);
	float foot = clamp((INSTANCE_CUSTOM.z - kind) / FOOT_SHARE, 0.0, 1.0);
	float seed = fract(INSTANCE_CUSTOM.x);
	uint fire = uint(INSTANCE_CUSTOM.w + 0.5);
	bool is_companion = UV2.x > 0.5;
	float w = length(MODEL_MATRIX[0].xyz);
	float h = length(MODEL_MATRIX[1].xyz);
	float rain = clamp(weather_surface.x, 0.0, 1.0);
	// Heavy rain gently shrinks flames.
	h *= (1.0 - 0.30 * rain);
	float grow = 1.0;
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec2 up = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xy;
	up = length(up) > 1e-4 ? normalize(up) : vec2(0.0, 1.0);
	vec2 right = vec2(up.y, -up.x);
	vec2 local = VERTEX.xy + 0.5;
	vec3 center = (VIEW_MATRIX * vec4(origin, 1.0)).xyz;
	float cam_dist = length(center);
	bool is_persp = PROJECTION_MATRIX[3][3] < 0.5;
	bool can_draw = (drawings > 0 || procedural_only > 0);
	// Past 45 m in Perspective (or far tabletop ortho view >= 16 m), collapse companion
	// crossed-plane to 1 single billboard for lean GPU fill cost!
	float ortho_h = is_persp ? 0.0 : (2.0 / max(abs(PROJECTION_MATRIX[1][1]), 1e-4));
	if (is_companion && (
		abs(kind - KIND_SPARK) < 0.5
		|| (is_persp && cam_dist > LOD_SINGLE_DIST_M)
		|| (!is_persp && ortho_h >= 16.0)
	)) {
		can_draw = false;
	}
	vec3 bands = vec3(0.0);
	float hot = 0.0;
	float clock = 0.0;
	float parting = 0.0;
	vec2 offset = vec2(0.0);
	float smooth_now = TIME;
	float boil_now = floor(TIME * HOLD_RATE) / HOLD_RATE;
	float z_shift = 0.0;
	if (abs(kind - KIND_SPARK) < 0.5) {
		float life = fract(smooth_now * SPARK_RATE * (0.7 + 0.6 * fract(seed * 7.1)) + seed * 5.0);
		clock = life;
		vec2 drift = flame_wind() / max(length(wind), 1e-4) * SPARK_DRIFT_M;
		vec3 rise = vec3(drift.x, 0.0, drift.y) * life;
		rise.y = life * SPARK_RISE_M;
		center = (VIEW_MATRIX * vec4(origin + rise, 1.0)).xyz;
		center.xy += right * sin(life * 9.0 + seed * 20.0) * 0.08;
		grow *= 1.0 - 0.5 * life;
		offset = (right * VERTEX.x + up * VERTEX.y) * w;
		f_uv = UV;
	} else {
		vec2 blown = flame_wind();
		vec2 wind_view = (VIEW_MATRIX * vec4(blown.x, 0.0, blown.y, 0.0)).xy;
		float across = dot(wind_view, right) / max(length(wind_view), 1e-4);
		float gust = fire_noise(origin.xz * 0.22 - blown * smooth_now * 2.4);
		float side = clamp(across / SIDE_SOFT, -1.0, 1.0);
		float lean_m = side * mix(LEAN_MIN, 1.0, abs(across)) * length(blown) * h;
		lean_m *= (0.85 + 0.3 * gust) * (0.9 + 0.2 * fract(seed * 29.3));
		parting = fire_pick(fire, PICK_PARTING);
		grow *= mix(SIZE_JITTER.x, SIZE_JITTER.y, fire_pick(fire, PICK_SIZE));
		hot = smoothstep(HOT_FROM.x, HOT_FROM.y, foot);
		vec3 jit = SHAPE_JITTER * mix(0.5, 1.0, hot);
		float tall = 1.0 + jit.x * (2.0 * fire_pick(fire, PICK_TALL) - 1.0);
		float wide = 1.0 + jit.y * (2.0 * fire_pick(fire, PICK_WIDE) - 1.0);
		float tilt = jit.z * (2.0 * fire_pick(fire, PICK_TILT) - 1.0) * h;
		float layer = -1.0;
		bool mirrored = fire_pick(fire, PICK_MIRROR) < 0.5;
		vec4 b = vec4(0.08, 0.04, 0.92, 0.98);
		if (drawings > 0) {
			float rate = DRAWING_RATE * (1.0 + RATE_JITTER * (2.0 * fract(seed * 13.7) - 1.0));
			float frame = boil_now * rate + seed * 17.0 + (is_companion ? 11.0 : 0.0);
			float drawing = floor(frame) + floor(fire_pick(fire, PICK_PHASE) * float(drawings));
			float share = w / max(h, 1e-3);
			int klass = share < CLASS_SHARE.x ? 0 : (share < CLASS_SHARE.y ? 1 : 2);
			int first = class_first[klass];
			int count = max(class_first[klass + 1] - first, 1);
			int pick = first + min(int(fire_pick(fire, PICK_SEQUENCE) * float(count)), count - 1);
			int d = int(mod(drawing, float(max(drawings, 1))));
			layer = float(pick * drawings + d);
			b = seq_bounds[pick];
		}
		if (is_companion) {
			mirrored = !mirrored;
			// Smoothly cross-fade companion plane: by camera distance in Perspective (30 -> 45 m)
			// and by orthographic view height in Orthographic (10 -> 16 m, since OrbitView keeps
			// Camera3D >= 52 m away).
			clock = is_persp
				? (1.0 - smoothstep(30.0, LOD_SINGLE_DIST_M, cam_dist))
				: (1.0 - smoothstep(10.0, 16.0, ortho_h));
			// Angled companion layer gives 3D volume around the flame core in EyeView/Orbit.
			float comp_sign = (fire_pick(fire, PICK_PARTING) > 0.5) ? 1.0 : -1.0;
			z_shift = -0.14 * w * comp_sign * (local.x - 0.5) - 0.05 * w;
			wide *= 0.86;
			tall *= 0.88;
			tilt += comp_sign * 0.10 * h;
		}
		vec2 span = mirrored ? vec2(1.0 - b.z, 1.0 - b.x) : b.xz;
		float uv_y = mix(b.w, b.y, local.y);
		float v = (1.0 - uv_y) * ROOM;
		float u = mix(span.x, span.y, local.x);
		f_uv = vec2(mirrored ? 1.0 - u : u, uv_y);
		float tile_w = TILE_ASPECT * ROOM * h;
		// Smooth continuous wind curl wave combined with held brush-edge boil.
		float curl = sin(v * 2.4 - smooth_now * 5.2 + parting * 6.283) * 0.055 * h * smoothstep(0.15, 1.2, v);
		offset = right * ((u - 0.5) * tile_w * wide + (lean_m + tilt) * min(v * v, LEAN_REACH) + curl);
		offset += up * v * h * tall;
		float hotness = mix(-0.04, 0.04, fire_pick(fire, PICK_HOTNESS)) - 0.05 * hot;
		bands = vec3(hotness, smooth_now * TONGUE_RATE + parting * 6.283 + (is_companion ? 2.1 : 0.0), layer);
	}
	f_state = vec4(kind + (is_companion ? 2.0 : 0.0), clock, hot, parting);
	f_bands = bands;
	// Grounded in Perspective (TOWARD_CAMERA = 0); slight forward lift only in Orthographic.
	float toward = is_persp ? 0.0 : (TOWARD_CAMERA_M + TOWARD_CAMERA * 0.5 * w);
	vec3 at = center + vec3(offset * grow, toward + z_shift);
	f_world = (INV_VIEW_MATRIX * vec4(at, 1.0)).xyz;
	VERTEX = can_draw ? at : vec3(0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float raw_kind = f_state.x;
	bool is_companion = raw_kind > 1.5;
	float kind = is_companion ? (raw_kind - 2.0) : raw_kind;
	float comp_fade = is_companion ? clamp(f_state.y, 0.0, 1.0) * 0.72 : 1.0;
	vec3 color = vec3(0.0);
	float shape = 0.0;
	vec3 aura = vec3(0.0);
	float aura_cover = 0.0;
	if (abs(kind - KIND_SPARK) < 0.5) {
		float r = length(f_uv * 2.0 - 1.0);
		float life = f_state.y;
		shape = (1.0 - smoothstep(0.25, 1.0, r)) * (1.0 - smoothstep(0.55, 0.95, life));
		color = mix(SPARK_WHITE, SPARK_GOLD, smoothstep(0.0, 0.6, r));
		color = mix(color, EMBER_TINT, smoothstep(0.3, 0.9, life));
	} else {
		float v = (1.0 - f_uv.y) * ROOM;
		float night = 1.0 - smoothstep(NIGHT_GATE.x, NIGHT_GATE.y, foliage_sun.w);
		float boil_t = floor(TIME * HOLD_RATE) / HOLD_RATE;
		float sway = TONGUE_SWAY * v * v * sin(v * TONGUE_K - f_bands.y);
		vec2 tongue_uv = f_uv + vec2(sway, 0.0);
		float across = 2.0 * f_uv.x - 1.0;

		float inside = 0.0;
		float heat_base = 0.0;
		float spark = 0.0;
		float far = 0.0;
		float brush_n = 0.5;
		if (f_bands.z >= 0.0) {
			float rho = max(length(dFdx(f_uv)), length(dFdy(f_uv))) * BOOK_TEXELS;
			far = smoothstep(FAR_AT.x, FAR_AT.y, rho);
			vec4 book = texture(flipbook, vec3(tongue_uv, f_bands.z), FAR_BLUR * far + LOOK_BLUR);
			inside = book.r - 0.5;
			// Only evaluate analytic brush breakup near the visible silhouette (saves GPU ALU on empty pixels).
			if (inside > -0.32) {
				vec2 n_uv = vec2(tongue_uv.x * 4.2 + f_state.w * 7.3, v * 2.6 - boil_t * 3.1);
				brush_n = fire_noise(n_uv);
				if (far < 0.6) {
					brush_n = brush_n * 0.68 + fire_noise(n_uv * 2.3 + vec2(3.7, -boil_t * 2.2)) * 0.32;
				}
				inside += (brush_n - 0.5) * 0.14;
			}
			heat_base = book.g * LOOK_HEAT;
			spark = min(book.b * (1.0 + 0.5 * FAR_BLUR * far), 1.0);
		} else {
			vec2 n_uv = vec2(tongue_uv.x * 4.2 + f_state.w * 7.3, v * 2.6 - boil_t * 3.1);
			brush_n = fire_noise(n_uv) * 0.68 + fire_noise(n_uv * 2.3 + vec2(3.7, -boil_t * 2.2)) * 0.32;
			float taper = mix(0.46, 0.06, smoothstep(0.0, 1.55, v));
			float cx = abs(tongue_uv.x - 0.5);
			inside = (taper - cx) * 1.85 + (brush_n - 0.48) * 0.42 - smoothstep(1.15, 1.85, v) * 0.55;
			heat_base = clamp(v * 0.24 + cx * 0.35 - (brush_n - 0.5) * 0.18, 0.0, 1.0);
		}

		float lift = 1.0 - smoothstep(0.0, FOOT_LIFT_H, v);
		inside -= FOOT_LIFT * lift * lift;
		float parting = cos(
			(tongue_uv.x - 0.5) * TONGUE_SPLIT + f_state.w * 6.283 + 0.8 * sin(f_bands.y * 0.43)
		);
		float high = smoothstep(TONGUE_CUT_H.x, TONGUE_CUT_H.y, v);
		inside -= high * (TONGUE_TAPER + TONGUE_CUT * (0.5 + 0.5 * parting));
		float px = max(fwidth(inside), 1e-4);
		float foot_soft = FOOT_SOFT * (1.0 + FOOT_CURVE * across * across);
		float foot_mask = smoothstep(0.0, foot_soft, v);
		shape = smoothstep(-px * 1.2, px * 1.2, inside) * foot_mask;

		// Soft translucent outer crimson brush wisps extending just outside the crisp core.
		float wisp_band = smoothstep(-0.18, 0.02, inside + (brush_n - 0.5) * 0.12) * (1.0 - shape);
		float wisp_a = wisp_band * smoothstep(0.18, 0.95, v) * foot_mask * 0.48;

		// Smooth, seamless self-contained soft premul warm painted aura (glows cleanly under
		// TONE_MAPPER_LINEAR while letting outer quad corners early-discard with zero oval seam!).
		vec2 aura_d = vec2(across * 1.28, (v - 0.54) / 0.78);
		float rad = length(aura_d);
		float aura_env = smoothstep(1.0, 0.05, rad);
		aura_env = aura_env * aura_env * aura_env * foot_mask;
		float aura_pulse = 0.90 + 0.10 * sin(f_bands.y * 1.3 + f_state.w * 6.283);
		float aura_str = aura_env * aura_pulse * mix(AURA_DAY, AURA_NIGHT, night) * (is_companion ? 0.0 : 1.0);
		vec3 aura_col = mix(AURA_OUTER, AURA_WARM, smoothstep(0.15, 0.85, aura_env));
		aura = aura_col * aura_str;
		aura_cover = aura_str * mix(0.22, 0.32, night);

		if (shape <= 0.002 && wisp_a <= 0.002 && spark <= 0.004 && aura_str <= 0.006) {
			discard;
		}

		float e = heat_base + f_bands.x;
		float above_foot = smoothstep(TONGUE_FOOT_H.x, TONGUE_FOOT_H.y, v);
		e += LOOK_RIM.x * (1.0 - smoothstep(0.0, LOOK_RIM.y, max(inside, 0.0))) * above_foot;
		e += TONGUE_UP * smoothstep(TONGUE_UP_H.x, TONGUE_UP_H.y, v);
		// Slight brushstroke temperature modulation for richer painted texture.
		e += (brush_n - 0.5) * 0.055;
		float bleed = max(LOOK_BLEED + LOOK_FAR_SOFT * far, fwidth(e));
		vec4 s = LOOK_STOPS;
		vec3 cream = mix(TONE_CREAM, fire_flame_core.rgb, fire_flame_core.a);
		color = mix(cream, TONE_GOLD, smoothstep(s.x - bleed, s.x + bleed, e));
		color = mix(color, TONE_AMBER, smoothstep(s.y - bleed, s.y + bleed, e));
		color = mix(color, TONE_ORANGE, smoothstep(s.z - bleed, s.z + bleed, e));
		color = mix(color, TONE_CRIMSON, smoothstep(s.w - bleed, s.w + bleed, e));
		// Blend translucent outer crimson brush wisps cleanly around the silhouette.
		float body_a = max(shape, wisp_a);
		color = mix(TONE_CRIMSON * 1.15, color, shape / max(body_a, 1e-4));
		shape = body_a;

		// Sparks bound to the body remain white-gold; airborne book sparks cool to crimson embers.
		float tied = smoothstep(SPARK_TIE.x, SPARK_TIE.y, inside);
		spark *= mix(SPARK_AIR * (1.0 - smoothstep(SPARK_FADE_H.x, SPARK_FADE_H.y, v)), 1.0, tied);
		vec3 spark_color = mix(SPARK_GOLD, SPARK_WHITE, smoothstep(0.4, 0.9, spark));
		vec3 ember_color = mix(TONE_AMBER, TONE_CRIMSON, smoothstep(SPARK_COOL_H.x, SPARK_COOL_H.y, v));
		spark_color = mix(ember_color, spark_color, tied);
		color = mix(color, spark_color, spark * (1.0 - shape));
		shape = max(shape, smoothstep(0.05, 0.5, spark));
	}

	float depth_tex = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth_tex, 1.0);
	behind.xyz /= behind.w;
	float melt = smoothstep(-OCCLUDE_TOLERANCE, PROXIMITY_FADE, VERTEX.z - behind.z);
	float alpha = clamp(shape * comp_fade, 0.0, 1.0) * melt;
	if (alpha > 0.01) {
		color = painter_air_apply(color, f_world, INV_VIEW_MATRIX, PROJECTION_MATRIX);
	}
	ALBEDO = color * alpha + aura * (1.0 - alpha) * melt;
	ALPHA = alpha + (1.0 - alpha) * aura_cover * melt;
}
