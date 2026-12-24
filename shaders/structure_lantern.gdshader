// A lantern's glass (a street lamp, a wayside shrine's light): muted tinted glass by day,
// flickering warm amber/gold candlelit panes at dusk and night (gated on foliage_sun.w), clean
// under TONE_MAPPER_LINEAR without bloom, with PainterAir distance haze.
shader_type spatial;
render_mode unshaded, cull_disabled;

#include "res://painter/shaders/painter_air.gdshaderinc"

global uniform vec4 foliage_sun;
global uniform vec4 light_pool_outdoor;

// The amber the paint is pulled toward, and how far.
uniform vec3 amber = vec3(1.0, 0.42, 0.08);
uniform float amber_share : hint_range(0.0, 1.0) = 0.5;
// Peak warmth at dusk/night (clamped cleanly under linear tonemap).
uniform float energy : hint_range(0.5, 4.0) = 1.05;
// How much deeper (towards amber, darker) the glass is at a grazing angle.
uniform float edge_fall : hint_range(0.0, 1.0) = 0.35;

void fragment() {
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float night_k = 1.0 - smoothstep(0.0, 0.40, clamp(foliage_sun.w, 0.0, 1.0));
	vec3 col = pow(COLOR.rgb, vec3(2.2));
	vec3 base = mix(col, amber, amber_share);
	float facing = clamp(abs(dot(normalize(NORMAL), normalize(VIEW))), 0.0, 1.0);
	float core = smoothstep(0.1, 0.9, facing);

	float fl = 1.0;
	if (light_pool_outdoor.y > 0.0001) {
		float t = light_pool_outdoor.z > 0.5 ? TIME : light_pool_outdoor.w;
		float phase = dot(floor(wp.xz * 2.0), vec2(1.73, 2.91));
		fl = 1.0 + light_pool_outdoor.y * 1.3 * (0.65 * sin(t * 5.6 + phase) + 0.35 * sin(t * 9.1 - phase * 1.4));
	}

	vec3 day_glass = mix(vec3(0.28, 0.34, 0.38), base * 0.52, 0.45) * mix(1.0 - edge_fall * 0.5, 1.0, core);
	vec3 night_flame = mix(amber * 0.88, vec3(1.0, 0.84, 0.38), core) * min(energy, 1.15) * fl;
	vec3 out_col = mix(day_glass, min(night_flame, vec3(0.99)), night_k);
	ALBEDO = painter_air_apply(out_col, wp, INV_VIEW_MATRIX, PROJECTION_MATRIX);
}
