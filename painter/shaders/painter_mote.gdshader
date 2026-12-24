// Painted life (card look-atmosphere, life round 1; PainterLife): motes in the sunlit air, one
// camera-facing billboard per MultiMesh instance. Lit by the sun alone: light() takes the shadowed
// attenuation, so a mote shows only where it catches the sun, fades in the shade and takes the
// hour's sun color (through a warm tint). Added to the frame.
//
// Each mote lives a few seconds: it starts near its placed point, drifts down the wind (wind_dir,
// its sway scale and the player's motion scale) and rises a little, fading in and out. Every one
// is a soft disc; sizes are mixed (the size's square: most small, some large and a little dimmer).
// A slow large noise gathers the shown ones into patches; the sheet's amount is the share of them
// that show (each instance's rank). Nothing under a perspective camera (the eye view).
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, specular_disabled, ambient_light_disabled, fog_disabled;

// tt-sim's wind (autoloads/wind.gd): xy of wind_dir the direction on the ground, w its sway scale;
// w of wind_gust the player's motion scale (0 holds the motes in place).
global uniform vec4 wind_dir;
global uniform vec4 wind_gust;
// PainterAir perspective band (painter/painter_air.gd): x = PERSP_BEGIN_M (12 m) + pivot offset.
// Anchoring the perspective far-fade to max(painter_air_band.x - 12.0, 0.0) keeps motes visible
// in PerspectiveOrbitView at tabletop zoom while preserving EyeView's exact 32..55 m fade.
global uniform vec4 painter_air_band;

uniform float clock = 0.0;
uniform float amount = 0.0;
uniform vec3 tint : source_color = vec3(1.0, 0.84, 0.6);
uniform float gain = 1.0;
// The smallest and largest quad's width, meters. About 78 px/m at the home view at 1080p; the
// disc's visible core is about 0.43 of its quad, so 0.16 m reads as a 5 px glint and 0.4 m as a
// 13 px soft disc (life round 3; 0.08 m read as pinpoint specks in round 2). Round 9 (the critic:
// slightly larger and softer) 0.2 and 0.5 m, with a wider soft fall-off in fragment().
// look-atmosphere-2 (the owner on board item 123: "the motes should be smaller"): 0.55 of that,
// 0.11 and 0.28 m, the count and the glow unchanged.
uniform float small = 0.11;
uniform float large = 0.28;
// Meters a mote drifts over one life in a calm, and more per unit of sway.
uniform float drift_calm = 0.4;
uniform float drift_sway = 2.0;
uniform float patch_scale = 0.07;
// The disc's center at this share of its fall-off's peak (life round 11, the critic: each mote's
// core read too hot, a near-white 30-55 px blot at 960x540): the core dims by 1 - core, the soft
// halo hardly at all.
uniform float core = 0.6;

varying float v_alpha;

float hash11(float p) {
	return fract(sin(p * 127.1) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = fract(sin(dot(i, vec2(127.1, 311.7))) * 43758.5453);
	float b = fract(sin(dot(i + vec2(1.0, 0.0), vec2(127.1, 311.7))) * 43758.5453);
	float c = fract(sin(dot(i + vec2(0.0, 1.0), vec2(127.1, 311.7))) * 43758.5453);
	float d = fract(sin(dot(i + vec2(1.0, 1.0), vec2(127.1, 311.7))) * 43758.5453);
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

void vertex() {
	vec4 c = INSTANCE_CUSTOM;
	vec3 origin = MODEL_MATRIX[3].xyz;
	float sway = clamp(wind_dir.w, 0.0, 2.0) * clamp(wind_gust.w, 0.0, 1.0);
	float t = clock / mix(7.0, 14.0, c.y) + c.x;
	float life = fract(t);
	float cycle = floor(t);
	vec2 start = vec2(hash11(cycle + c.x * 31.0), hash11(cycle + c.y * 17.0 + 5.0)) - 0.5;
	vec2 dir = length(wind_dir.xy) > 0.001 ? normalize(wind_dir.xy) : vec2(0.8, 0.6);
	vec3 o = origin + vec3(start.x, 0.0, start.y) * 3.0;
	o.xz += dir * (drift_calm + drift_sway * sway) * life;
	o.y += 0.3 * life + 0.1 * sin(clock * 0.6 + c.x * 6.2831);
	o.x += 0.12 * sin(clock * 0.41 + c.x * 9.0);
	o.z += 0.12 * cos(clock * 0.37 + c.y * 7.0);
	float size = c.z * c.z;
	vec4 vp = VIEW_MATRIX * vec4(o, 1.0);
	bool persp = PROJECTION_MATRIX[3][3] < 0.5;
	float view_dist = -vp.z;
	float quad_size = mix(small, large, size);
	float persp_fade = 1.0;
	if (persp) {
		float max_world = 0.018 * max(view_dist, 0.1) / max(abs(PROJECTION_MATRIX[1][1]), 0.5);
		quad_size = min(quad_size, max_world);
		float air_offset = max(painter_air_band.x - 12.0, 0.0);
		persp_fade = smoothstep(1.5, 4.5, view_dist)
			* (1.0 - smoothstep(32.0 + air_offset, 55.0 + air_offset, view_dist))
			* 0.85;
	}
	vp.xy += VERTEX.xy * quad_size;
	POSITION = PROJECTION_MATRIX * vp;
	float fade = sin(3.14159 * life);
	float gather = smoothstep(0.3, 0.7, vnoise(origin.xz * patch_scale + vec2(clock * 0.01, 0.0)));
	float shown = 1.0 - smoothstep(amount - 0.06, amount, c.w);
	v_alpha = fade * fade * gather * shown * mix(1.0, 0.55, size) * mix(0.6, 1.0, amount) * persp_fade;
	if ((persp && view_dist < 1.5) || v_alpha < 0.002) {
		POSITION = vec4(2.0, 2.0, 2.0, 1.0);
	}
}

void fragment() {
	float d = length(UV - 0.5) * 2.0;
	float soft = 1.0 - smoothstep(0.0, 1.0, d);
	float fall = soft * sqrt(soft);
	ALBEDO = tint;
	ALPHA = fall * mix(1.0, core, fall) * v_alpha;
}

void light() {
	if (LIGHT_IS_DIRECTIONAL) {
		DIFFUSE_LIGHT += ATTENUATION * LIGHT_COLOR * gain;
	}
}
