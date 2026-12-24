shader_type spatial;
render_mode unshaded, cull_back, depth_draw_never, blend_mix;

// Analytic mood-tinted contact shadow for MPFB2 miniature tokens (shared by Mpfb2ContactShadowBatch
// and isolated preview ContactShadowBlob). Reads live PainterScene painted_token_shade /
// painted_token_tone globals so contact shadows tint harmoniously toward the active mood's shade
// hue (violet-plum at dusk, indigo at night, cool slate in winter) and soften during blue hour
// instead of double-darkening. Zero texture fetches and preserves COLOR.a for MultiMesh GM-Hidden
// opacity modulation.

global uniform vec4 painted_token_shade;
global uniform vec4 painted_token_tone;

const vec3 DEFAULT_SHADOW_RGB = vec3(0.08, 0.09, 0.18);
const float PEAK_ALPHA = 0.34;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = clamp(1.0 - smoothstep(0.18, 0.96, r), 0.0, 1.0);
	float mood_on = clamp(painted_token_tone.w, 0.0, 1.0);
	vec3 shd = max(painted_token_shade.rgb, vec3(0.02));
	float shd_lum = max(dot(shd, vec3(0.2126, 0.7152, 0.0722)), 1e-4);
	// Normalize mood shade hue to deep shadow value (~0.11 linear) and blend subtly with base slate.
	vec3 mood_rgb = clamp((shd / shd_lum) * 0.11, vec3(0.02), vec3(0.24));
	vec3 col = mix(DEFAULT_SHADOW_RGB, mood_rgb, mood_on * 0.65);
	// Soften contact opacity slightly during shadowless blue-hour/low-key transitions.
	float key_scale = mix(1.0, mix(0.68, 1.0, clamp(painted_token_tone.y, 0.0, 1.0)), mood_on);
	ALBEDO = col * COLOR.rgb;
	ALPHA = a * a * PEAK_ALPHA * key_scale * COLOR.a;
}
