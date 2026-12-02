// Painted life (card look-atmosphere; PainterLife mist_mode 2, life round 10): the morning mist
// painted into the surfaces themselves, with no geometry of its own. A few large soft blobs of a
// world-space warped noise, drifting slowly, lift the water (painter_water.gdshader) toward a cool
// luminous white, and the ground (painter_ground_body.gdshaderinc) by the same mask where its wet
// line says the water is near, so the mist lies over both and spills a little onto the banks.
// life_mist: x the lift at full cover (0 draws nothing), y the life clock (seconds).
uniform vec4 life_mist = vec4(0.0);
uniform vec3 life_mist_color : source_color = vec3(0.8, 0.9, 1.0);

float life_mist_hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float life_mist_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = life_mist_hash(i);
	float b = life_mist_hash(i + vec2(1.0, 0.0));
	float c = life_mist_hash(i + vec2(0.0, 1.0));
	float d = life_mist_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// The lift (0 to life_mist.x) at world point `w`: blobs about 12 m across, creeping 0.15 m/s.
float life_mist_cover(vec2 w) {
	if (life_mist.x <= 0.001) {
		return 0.0;
	}
	float t = life_mist.y;
	vec2 p = w * 0.08 + vec2(t * 0.012, t * 0.004);
	vec2 warp = vec2(life_mist_noise(p * 0.5 + vec2(3.1, t * 0.003)), life_mist_noise(p * 0.5 + vec2(7.7, 1.3)));
	vec2 q = p + (warp - 0.5) * 1.3;
	float n = life_mist_noise(q) * 0.7 + life_mist_noise(q * 2.2 + 5.0) * 0.3;
	return smoothstep(0.36, 0.74, n) * life_mist.x;
}
