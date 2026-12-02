// Spike (look-atmosphere), air with life (4): drifting motes or pollen, one billboard per
// MultiMesh instance. Lit by the sun alone (light() takes the shadowed attenuation), added to the
// frame, so a mote shows only where it catches the sun: in clearings, not under the canopy.
// Motion runs on `clock`, which probes/atmo.gd advances, so a filmed frame is reproducible.
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, specular_disabled, ambient_light_disabled, fog_disabled;

uniform float clock = 0.0;
uniform vec3 mote_color : source_color = vec3(1.0, 0.92, 0.7);
uniform float size = 0.07;
uniform float gain = 2.5;
uniform vec3 drift = vec3(0.22, 0.03, 0.08);
uniform vec3 box_min = vec3(-45.0, 0.0, -45.0);
uniform vec3 box_size = vec3(90.0, 0.0, 90.0);

varying float v_alpha;

void vertex() {
	vec4 c = INSTANCE_CUSTOM;
	vec3 origin = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float ph = c.x * 6.2831;
	vec3 o = origin + drift * clock * (0.6 + c.y);
	o.xz = box_min.xz + mod(o.xz - box_min.xz, box_size.xz);
	o.y += 0.25 * sin(clock * 0.7 + ph);
	o.x += 0.3 * sin(clock * 0.45 + ph * 1.3);
	o.z += 0.2 * cos(clock * 0.38 + ph * 0.7);
	vec4 vp = VIEW_MATRIX * vec4(o, 1.0);
	vp.xy += VERTEX.xy * size * (0.7 + 0.6 * c.w);
	POSITION = PROJECTION_MATRIX * vp;
	float tw = 0.5 + 0.5 * sin(clock * (1.2 + c.z * 2.0) + ph);
	v_alpha = 0.25 + 0.75 * tw * tw * tw;
}

void fragment() {
	float d = length(UV - 0.5) * 2.0;
	float a = 1.0 - smoothstep(0.0, 1.0, d);
	ALBEDO = mote_color;
	ALPHA = a * a * v_alpha;
}

void light() {
	DIFFUSE_LIGHT += ATTENUATION * LIGHT_COLOR * gain;
}
