// The halo round a lantern (StructureGlow): sun-driven dusk/night flickering warm gold disc,
// clean under TONE_MAPPER_LINEAR without bloom, with PainterAir distance haze.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

#include "res://painter/shaders/painter_air.gdshaderinc"

global uniform vec4 foliage_sun;
global uniform vec4 light_pool_outdoor;

uniform vec3 halo_color : source_color = vec3(1.0, 0.56, 0.16);
uniform vec3 core_color : source_color = vec3(1.0, 0.82, 0.4);
// How opaque the wide halo is at its brightest, and how opaque the core is.
uniform float halo_alpha : hint_range(0.0, 1.0) = 0.68;
uniform float core_alpha : hint_range(0.0, 1.0) = 0.88;
// Where the core ends (as a share of the quad's half-size) and how hard the halo falls away.
uniform float core_radius : hint_range(0.05, 0.6) = 0.24;
uniform float halo_falloff : hint_range(0.5, 4.0) = 1.5;
// The disc's push toward the camera as a share of its half-size.
uniform float lift : hint_range(0.0, 1.0) = 0.5;
uniform float energy : hint_range(0.5, 3.0) = 1.0;

varying vec2 corner;
varying vec3 v_world;

void vertex() {
	vec3 center = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 right = normalize(INV_VIEW_MATRIX[0].xyz);
	vec3 up = normalize(INV_VIEW_MATRIX[1].xyz);
	// The camera's own back axis, so the push never moves the disc on the screen (an orthographic
	// camera has no single point the rays leave from).
	vec3 toward = normalize(INV_VIEW_MATRIX[2].xyz);
	float half_size = UV2.x;
	vec3 world = center + toward * half_size * lift + (right * UV.x + up * UV.y) * half_size;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(world, 1.0);
	corner = UV;
	v_world = center;
}

void fragment() {
	float night_k = 1.0 - smoothstep(0.0, 0.40, clamp(foliage_sun.w, 0.0, 1.0));
	float fl = 1.0;
	if (light_pool_outdoor.y > 0.0001) {
		float t = light_pool_outdoor.z > 0.5 ? TIME : light_pool_outdoor.w;
		float phase = dot(v_world.xz, vec2(0.83, 1.37));
		fl = 1.0 + light_pool_outdoor.y * 1.4 * (0.65 * sin(t * 5.6 + phase) + 0.35 * sin(t * 9.1 - phase * 1.3));
	}
	float d = length(corner) / max(fl, 0.85);
	float halo = pow(1.0 - smoothstep(0.0, 1.0, d), halo_falloff) * halo_alpha;
	float core = (1.0 - smoothstep(core_radius * 0.55, core_radius, d)) * core_alpha;
	float vis = mix(0.06, 1.0, night_k);
	float a = clamp((halo + core * (1.0 - halo)) * vis, 0.0, 1.0);
	vec3 col = mix(halo_color, core_color, clamp(core / max(halo + core * (1.0 - halo), 0.001), 0.0, 1.0));
	col = min(col * min(energy, 1.05) * fl, vec3(0.99));
	ALBEDO = painter_air_apply(col, v_world, INV_VIEW_MATRIX, PROJECTION_MATRIX);
	ALPHA = a;
}
