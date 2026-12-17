// Room water: how the painted water draws under the light pools (light_pool_on; docs/systems/painter.md
// "Light pools", "Room water"). In a pool-lit room water is a dark mirror: near-black indigo glass that
// shows what is around it rather than its own colours.
//
// The model, per fragment:
// - The edge comes from the water field's shore distance (the bicubic fa.z), averaged over a ring of
//   eight taps RW_RING_M out, which rounds the field's grid corners, and it begins RW_WET.x inside the
//   contour: a translucent wet-stone band, then opaque water from RW_WET.y. The depth buffer's water
//   column is not used for the edge: its zero line is where the flat water plane cuts the coarse
//   ground mesh, and drew a pond as a polygon of 8 to 10 straight sides.
// - The body is one flat plane of glass in the room's indigo, never darker toward its centre. Its far
//   side (away from the viewer) carries the lit room behind it, a lighter violet taken from the room
//   palette's shade and middle (light_pool_shade, light_pool_mid), warmer where a pool lights it.
// - Each light source within reach (room_src, handed over from LightPoolField.mirror_sources by
//   PainterWater) is mirrored as LIGHT ON GLASS: one soft continuous column in its colour, its head on
//   the far half of the pond on the source's side (where the flame's mirror image falls, held inside
//   the water), stretched toward the viewer, widest and brightest at the head and fading and narrowing
//   along its length. Its sway changes only its width, brightness and a small sideways drift of the
//   whole column, on slow sines (periods 4.3 to 6 s); nothing modulates it along its length, so its
//   outline never breaks into pieces or changes form.
// - A thin wet line follows the shore inside the wet band: bright in a pool's colour where a pool
//   lights it, a dim pale violet elsewhere, so the water reads as a surface even in shade.
// The water's frame (its heart, half-width and the chord along the view) is found per fragment by
// walking the shore distance across and along the view (rw_frame): the shared material draws every
// body, so no per-body centre is known. Every fragment of one line across or along the view finds the
// same chord, so shapes drawn in the frame keep straight, steady outlines. Along a river the heart is
// the middle of the river's local width.

#ifndef ROOM_WATER_INC
#define ROOM_WATER_INC

// The sources the glass mirrors: (x, flame height above the water, z, radius; radius 0 is none) and
// (sRGB colour, strength). RW_SRC matches LightPoolField.MIRROR_MAX.
#define RW_SRC 8
uniform vec4 room_src[RW_SRC];
uniform vec4 room_src_col[RW_SRC];

// The wet band: it begins RW_WET.x meters inside the field's contour, the water is opaque from RW_WET.y
// over RW_OPAQUE_SOFT.
const vec2 RW_WET = vec2(0.1, 0.3);
const float RW_OPAQUE_SOFT = 0.1;
const float RW_WET_ALPHA = 0.5;
// The ring of shore-distance taps that rounds the contour (meters out).
const float RW_RING_M = 0.45;
// The walks that find the water's chords through a fragment: RW_CHORD_N steps of RW_CHORD_M meters
// (one field texel; reaches 4 m), ending where the shore distance falls below RW_CHORD_D.
const int RW_CHORD_N = 16;
const float RW_CHORD_M = 0.25;
const float RW_CHORD_D = 0.05;
// The column: its head's place along the view (shares of the half-width R, negative is away from the
// viewer), how far its head may sit across the view from the heart (share of R), its length and its
// half-width at the head (shares of R), the share of the width it keeps at its tail.
const vec2 RW_HEAD_ALONG = vec2(-0.75, -0.45);
const float RW_HEAD_ACROSS = 0.3;
const float RW_LENGTH = 1.9;
const float RW_WIDTH = 0.17;
const float RW_TAIL_WIDTH = 0.5;
// The sway: periods (seconds) of the width, the brightness and the sideways drift, and their depths.
const vec3 RW_SWAY_S = vec3(5.0, 4.3, 6.0);
const vec3 RW_SWAY = vec3(0.15, 0.14, 0.05);

// sRGB 0..255 to linear.
vec3 rw_hex(float r, float g, float b) {
	return pow(vec3(r, g, b) / 255.0, vec3(2.2));
}

// The shore distance at field texel coordinate `tc` (fld_a's: shore distance in b) averaged over the
// ring, the centre tap `d0` counted twice.
float rw_shore(sampler2D field, vec2 tc, vec2 inv_step, vec2 dim, float d0) {
	vec2 pr = RW_RING_M * inv_step;
	float sum = d0 * 2.0;
	for (int k = 0; k < 8; k++) {
		float ang = float(k) * 0.7854;
		sum += texture(field, (tc + vec2(cos(ang), sin(ang)) * pr) / dim).b;
	}
	return sum / 10.0;
}

// How far (meters) the water runs from field texel coordinate `tc` along map direction `dir` (unit)
// before its shore distance falls below RW_CHORD_D, from shore distance `d0`: linear between the
// walk's taps, so it moves smoothly; the walk's length when the water runs on past it.
float rw_reach(sampler2D field, vec2 tc, vec2 inv_step, vec2 dim, vec2 dir, float d0) {
	float prev = d0;
	for (int k = 1; k <= RW_CHORD_N; k++) {
		float dk = texture(field, (tc + dir * (float(k) * RW_CHORD_M) * inv_step) / dim).b;
		if (dk < RW_CHORD_D) {
			float f = clamp((prev - RW_CHORD_D) / max(prev - dk, 1e-4), 0.0, 1.0);
			return (float(k - 1) + f) * RW_CHORD_M;
		}
		prev = dk;
	}
	return float(RW_CHORD_N) * RW_CHORD_M;
}

// The water's frame seen from map `xz` (field texel coordinate `tc`, shore distance `d0`), the
// viewer along map direction `to_cam`: xy the heart, z the water's half-width (its shore distance at
// the heart), w the half-length of the chord along the view through `xz`. The heart's place across
// the view is the middle of the chord across the view through `xz`, and along the view the middle of
// the chord along it: every fragment of one line across (or along) the view shares its chord, so a
// column drawn in the frame keeps a straight, steady outline. The half-width is read at the heart,
// where the shore distance peaks, so an error in the heart's place barely changes it.
vec4 rw_frame(sampler2D field, vec2 tc, vec2 inv_step, vec2 dim, vec2 xz, vec2 to_cam, float d0) {
	vec2 across = vec2(-to_cam.y, to_cam.x);
	float ap = rw_reach(field, tc, inv_step, dim, across, d0);
	float am = rw_reach(field, tc, inv_step, dim, -across, d0);
	float fore = rw_reach(field, tc, inv_step, dim, to_cam, d0);
	float back = rw_reach(field, tc, inv_step, dim, -to_cam, d0);
	vec2 heart = xz + across * 0.5 * (ap - am) + to_cam * 0.5 * (fore - back);
	float r = texture(field, (tc + (heart - xz) * inv_step) / dim).b;
	return vec4(heart, max(r, RW_WET.y + 0.2), max(0.5 * (fore + back), RW_WET.y));
}

// Where a flame at map `s` (xz) and `h` meters above the water plane at height `wy`, mirrored in the
// plane, shows on it from the camera at world `cam` (map XZ).
vec2 rw_image(vec2 s, float h, vec3 cam, float wy) {
	float k = (cam.y - wy) / max(cam.y - wy + h, 1e-3);
	return mix(cam.xz, s, k);
}

// The room water at world `wp` with shore distance `d` (meters), frame `frame` (rw_frame; `framed`
// false when no field gives one: no column and no far sheen are drawn), pool `lp` (lp_read's), camera
// at world `cam`, `to_cam` the map direction toward the viewer (unit), at `t` seconds: `body` (linear,
// the colour the light pass draws), `add` (linear emission) and the alpha.
float room_water(vec3 wp, float d, vec4 frame, bool framed, vec4 lp, vec3 cam, vec2 to_cam, float t, out vec3 body, out vec3 add) {
	vec2 heart = frame.xy;
	vec2 xz = wp.xz;
	vec2 across = vec2(-to_cam.y, to_cam.x);
	vec3 tint = lp.rgb / max(max(lp.r, max(lp.g, lp.b)), 1e-4);
	float pool = smoothstep(0.12, 0.6, lp.a);
	vec3 shade = pow(light_pool_shade.rgb, vec3(2.2));
	vec3 mid = pow(light_pool_mid.rgb, vec3(2.2));
	// Near-black, but a colour: the room's indigo shade deepened, never grey.
	vec3 glass = mix(rw_hex(24.0, 27.0, 72.0), shade * 0.55, 0.3);
	vec3 wet = shade * 0.35;
	body = mix(wet, glass, smoothstep(RW_WET.y - 0.02, RW_WET.y + 0.08, d));
	add = vec3(0.0);
	float R = frame.z;
	if (framed) {
		// The far side mirrors the lit room behind it, its edge rippling slowly.
		float far = dot(xz - heart, -to_cam) / frame.w + 0.05 * sin(t * 1.05 + dot(xz, across) * 2.5);
		vec3 room = mix(shade, mid, 0.6) * 1.5;
		room = mix(room, room * mix(vec3(1.0), lp_lit_of(tint) * 1.2, 0.35), pool);
		body = mix(body, room, smoothstep(-0.25, 1.0, far) * 0.75 * smoothstep(RW_WET.y, RW_WET.y + 0.15, d));
		float inside = smoothstep(0.35, 0.6, d);
		for (int i = 0; i < RW_SRC; i++) {
			vec4 src = room_src[i];
			vec4 col = room_src_col[i];
			if (src.w <= 0.0 || col.w <= 0.0) {
				continue;
			}
			float reach = 1.0 - clamp((length(src.xz - heart.xy) - R) / src.w, 0.0, 1.0);
			if (reach <= 0.0) {
				continue;
			}
			float ph = float(i) * 1.7;
			// The head: the mirror image held on the far half of the water, on the source's side.
			vec2 rel_img = rw_image(src.xz, src.y, cam, wp.y) - heart.xy;
			float ha = clamp(dot(rel_img, across), -RW_HEAD_ACROSS * R, RW_HEAD_ACROSS * R);
			ha += RW_SWAY.z * R * sin(t * 6.2832 / RW_SWAY_S.z + ph);
			float hs = clamp(dot(rel_img, to_cam), RW_HEAD_ALONG.x * R, RW_HEAD_ALONG.y * R);
			vec2 rel = xz - heart.xy;
			float u = (dot(rel, to_cam) - hs) / R;
			float v = (dot(rel, across) - ha) / R;
			float len = smoothstep(0.0, RW_LENGTH, u);
			float w = RW_WIDTH * mix(1.0, RW_TAIL_WIDTH, len) * (1.0 + RW_SWAY.x * sin(t * 6.2832 / RW_SWAY_S.x + ph));
			float along = smoothstep(-0.4, 0.06, u) * (1.0 - len) * (0.6 + 0.4 * exp(-max(u, 0.0) / 0.6));
			float column = exp(-(v * v) / (w * w)) * along;
			float glow = 1.0 + RW_SWAY.y * sin(t * 6.2832 / RW_SWAY_S.y + ph * 1.3);
			// The source's colour, paling toward white-gold in the column's heart.
			vec3 c = mix(pow(col.rgb, vec3(2.2)), rw_hex(255.0, 232.0, 176.0), smoothstep(0.6, 0.95, column) * 0.45);
			add += c * column * glow * col.w * reach * inside * 1.5;
		}
	}
	// The wet line along the shore: the pool's colour where a pool lights it, a dim pale violet elsewhere.
	float line = smoothstep(RW_WET.y - 0.07, RW_WET.y - 0.01, d) * (1.0 - smoothstep(RW_WET.y + 0.01, RW_WET.y + 0.1, d));
	vec3 line_col = mix(mid * 1.6 + vec3(0.02, 0.02, 0.05), lp_lin(mix(vec3(1.0), lp_lit_of(tint), 0.6)), pool);
	add += line_col * line * mix(0.35, 0.6, pool);
	float wet_a = smoothstep(RW_WET.x - 0.06, RW_WET.x + 0.04, d) * RW_WET_ALPHA;
	return max(wet_a, smoothstep(RW_WET.y, RW_WET.y + RW_OPAQUE_SOFT, d));
}
#endif
