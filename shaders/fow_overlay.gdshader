/*
 * Dynamic Fog of War Overlay Shader (Depth-Buffer Projection)
 * ===========================================================
 *
 * Full-screen quad parented to Camera3D inside the world SubViewport (mirroring
 * GridOverlay). Reconstructs world XZ from the reversed-Z depth buffer and
 * composites painterly ink-wash (unexplored) and parchment-indigo memory glaze
 * (explored-but-not-currently-visible) over every map type: authored terrain,
 * enclosed RoomView dungeons, structures, water, and Blender GLB maps.
 *
 * Hidden (`visible = false`) whenever Fog of War is disabled (zero GPU cost).
 */

shader_type spatial;
render_mode unshaded, depth_draw_never, depth_test_disabled, fog_disabled, cull_disabled;

uniform sampler2D depth_texture : hint_depth_texture;
uniform sampler2D fow_vis : filter_linear, repeat_disable;
uniform sampler2D fow_exp : filter_linear, repeat_disable;
uniform vec4 fow_rect = vec4(-16.0, -16.0, 0.03125, 0.03125);
// Optional building-footprint mask (L8, 1.0 inside outdoor-mounted BuildingView footprints):
// skips pixels shaded per-floor by BuildingView's own shaders so outdoor terrain receives FoW
// with zero double-glazing and zero Floor 0 fog painted over upper stories.
uniform sampler2D fow_skip_mask : filter_nearest, repeat_disable;
uniform float fow_skip_on = 0.0;
// 0.0 = Player (or Preview as Player): opaque deep ink shroud on unexplored.
// 1.0 = GM view: translucent indigo dim so the GM sees the full map underneath.
uniform float gm_mode = 0.0;

const vec3 FOW_UNEXPLORED_INK = vec3(0.032, 0.030, 0.048);
const vec3 FOW_MEMORY_TINT = vec3(0.14, 0.13, 0.21);

float fow_hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}

float fow_vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = fow_hash(i);
	float b = fow_hash(i + vec2(1.0, 0.0));
	float c = fow_hash(i + vec2(0.0, 1.0));
	float d = fow_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

vec2 fow_sample(vec2 xz) {
	vec2 uv = (xz - fow_rect.xy) * fow_rect.zw;
	if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
		return vec2(0.0);
	}
	vec2 px = 1.0 / max(vec2(textureSize(fow_vis, 0)), vec2(1.0));
	float v = texture(fow_vis, uv).r * 0.5
		+ texture(fow_vis, uv + vec2(px.x, 0.0)).r * 0.125
		+ texture(fow_vis, uv - vec2(px.x, 0.0)).r * 0.125
		+ texture(fow_vis, uv + vec2(0.0, px.y)).r * 0.125
		+ texture(fow_vis, uv - vec2(0.0, px.y)).r * 0.125;
	float e = texture(fow_exp, uv).r * 0.5
		+ texture(fow_exp, uv + vec2(px.x, 0.0)).r * 0.125
		+ texture(fow_exp, uv - vec2(px.x, 0.0)).r * 0.125
		+ texture(fow_exp, uv + vec2(0.0, px.y)).r * 0.125
		+ texture(fow_exp, uv - vec2(0.0, px.y)).r * 0.125;
	return vec2(v, max(v, e));
}

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	float raw_depth = texture(depth_texture, SCREEN_UV).r;
	if (raw_depth < 0.0001) {
		discard;
	}
	vec4 clip_pos = vec4(SCREEN_UV * 2.0 - 1.0, raw_depth, 1.0);
	vec4 view_pos = INV_PROJECTION_MATRIX * clip_pos;
	view_pos /= view_pos.w;
	vec3 world_pos = (INV_VIEW_MATRIX * view_pos).xyz;

	if (fow_skip_on > 0.5) {
		vec2 suv = (world_pos.xz - fow_rect.xy) * fow_rect.zw;
		if (suv.x >= 0.0 && suv.y >= 0.0 && suv.x <= 1.0 && suv.y <= 1.0) {
			ivec2 ssz = textureSize(fow_skip_mask, 0);
			if (ssz.x > 0 && ssz.y > 0 && texture(fow_skip_mask, suv).r > 0.5) {
				discard;
			}
		}
	}

	vec2 ve = fow_sample(world_pos.xz);
	float brush = fow_vnoise(world_pos.xz * 2.4) * 0.16 - 0.08;
	float vis = smoothstep(0.28 + brush, 0.72 + brush, ve.x);
	float exp_m = smoothstep(0.22 + brush, 0.68 + brush, ve.y);

	float unexplored_alpha = mix(0.95, 0.45, gm_mode);
	float memory_alpha = mix(0.48, 0.22, gm_mode);

	float tooth = 0.90 + 0.20 * fow_vnoise(world_pos.xz * 3.8);
	vec3 ink_col = FOW_UNEXPLORED_INK * tooth;
	vec3 mem_col = FOW_MEMORY_TINT * tooth;

	float known_alpha = mix(memory_alpha, 0.0, vis);
	float final_alpha = mix(unexplored_alpha, known_alpha, exp_m);
	if (final_alpha < 0.004) {
		discard;
	}
	vec3 final_col = mix(ink_col, mem_col, exp_m);
	ALBEDO = final_col;
	ALPHA = final_alpha;
}
