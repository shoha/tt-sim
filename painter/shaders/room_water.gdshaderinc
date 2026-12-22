// Room water: how the painted water draws under the light pools (light_pool_on; docs/systems/painter.md
// "Light pools", "Room water"). In a pool-lit room water is a dark mirror: near-black indigo glass,
// darker than the shaded floor round it, that shows the room's light rather than its own colours.
//
// The model, per fragment:
// - The edge comes from the water field's shore distance (the bicubic fa.z), averaged over a ring of
//   eight taps RW_RING_M out, which rounds the field's grid corners, and it begins RW_WET.x inside the
//   contour: a translucent wet-stone band, then opaque water from RW_WET.y. The depth buffer's water
//   column is not used for the edge: its zero line is where the flat water plane cuts the coarse
//   ground mesh, and drew a pond as a polygon of 8 to 10 straight sides.
// - The body is one flat plane of near-black indigo glass (RW_GLASS), never darker toward its centre.
//   A thin band along its far shore (away from the viewer) is a little lighter, the room's shade
//   mirrored, so the glass reads as a surface lying in the floor and not as a hole.
// - Each light source within reach (room_src, handed over from LightPoolField.mirror_sources by
//   PainterWater) shows in the glass in two parts:
//   (a) the flame: one short stroke in the source's own colour at full chroma, gold at its root. Its
//       root is the flame's mirror image (rw_image) when that falls on the water, else on the shore
//       on the source's side (far shore for a source behind the water); it points toward the
//       viewer, as a glint on water stretches toward the eye, and is gone within RW_STROKE_LEN of the water's half-width (a third of its width).
//   (b) the lit floor and wall by the source: where the source's pool reaches the water (lp's
//       strength), a soft glow in the pool's lit colour, broken across the view into two or three
//       broad soft shapes that stretch toward the viewer (RW_GLOW_BANDS_M apart), fading to the
//       glass as the pool weakens across the pond. It follows the pool radially from the source.
//   With the source gone, both are gone and the glass is still water. The sway changes only the
//   stroke's width and both parts' brightness, on slow sines (RW_SWAY_S); no outline moves.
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
// The walks that find the water's chords through a fragment: bounded SDF sphere-tracing over
// RW_CHORD_STEPS iterations up to RW_CHORD_MAX_M (4 m), with a minimum step of RW_CHORD_MIN_STEP
// and a midpoint refinement tap at the shore crossing to keep 0.25 m edge accuracy.
const int RW_CHORD_STEPS = 8;
const float RW_CHORD_M = 0.25;
const float RW_CHORD_MIN_STEP = 0.5;
const float RW_CHORD_MAX_M = 4.0;
const float RW_CHORD_D = 0.05;
// The glass (sRGB 0..255): a deep indigo-black, a colour and never grey.
// It sits clearly below the shaded floor but above black: a darker glass, (10, 10, 30) at OKLab L
// 0.116 against the shaded flagstones' 0.21 to 0.23, reads as a hole in the floor with no source on it.
const vec3 RW_GLASS = vec3(17.0, 18.0, 52.0);
// The lighter band along the far shore: where it begins (share of the chord along the view from the
// heart, 1 at the far shore) and how much of the room's shade it mirrors.
const vec2 RW_FAR = vec2(0.35, 0.95);
const float RW_FAR_MIX = 0.6;
// The flame's stroke: how far inside the shore its root sits (meters), how far across the view from
// the heart it may sit, its length and its half-width at the root (shares of the water's half-width
// R), and its emission at the root.
const float RW_STROKE_IN = 0.45;
const float RW_STROKE_ACROSS = 0.6;
const float RW_STROKE_LEN = 0.67;
const float RW_STROKE_W = 0.09;
const float RW_STROKE_GAIN = 3.0;
// The lit floor's glow: the pool strengths over which it rises, the spacing (meters) of its broad
// shapes across the view, and its emission against the pool's lit colour.
const vec2 RW_GLOW_POOL = vec2(0.25, 0.75);
const float RW_GLOW_BANDS_M = 1.3;
const float RW_GLOW_GAIN = 0.55;
// The sway: periods (seconds) of the stroke's width, its brightness and the glow's brightness, and
// their depths.
const vec3 RW_SWAY_S = vec3(5.0, 4.3, 6.0);
const vec3 RW_SWAY = vec3(0.3, 0.25, 0.2);

// sRGB 0..255 to linear.
vec3 rw_hex(float r, float g, float b) {
	return pow(vec3(r, g, b) / 255.0, vec3(2.2));
}

// Sparse tiled water-field layout shared with PainterWaterPack (64x64 interior + 1-texel pad = 66x66).
const int RW_FLD_TILE = 64;
const int RW_FLD_PAD = 1;
const int RW_FLD_LAYER = 66;
const float RW_SHORE_DRY = -4.0;

// Samples the shore distance (fld_a.b) from the sparse RGBA16F tile pool through the 2D LUT.
float rw_sample_shore(
	sampler2DArray field, sampler2D lut, ivec2 tiles, vec2 dim, vec2 tc
) {
	vec2 cl = clamp(tc, vec2(0.5), dim - vec2(0.5));
	vec2 s = cl - 0.5;
	ivec2 tile = clamp(ivec2(floor(s / float(RW_FLD_TILE))), ivec2(0), max(tiles - 1, ivec2(0)));
	int sl = int(texelFetch(lut, tile, 0).r + 0.5) - 1;
	if (sl < 0) {
		return RW_SHORE_DRY;
	}
	vec2 local_tc = (s - vec2(tile * RW_FLD_TILE)) + float(RW_FLD_PAD) + 0.5;
	return texture(field, vec3(local_tc / float(RW_FLD_LAYER), float(sl))).b;
}

// The shore distance at field texel coordinate `tc` (fld_a's: shore distance in b) averaged over the
// ring, the centre tap `d0` counted twice.
float rw_shore(
	sampler2DArray field, sampler2D lut, ivec2 tiles, vec2 tc, vec2 inv_step, vec2 dim, float d0
) {
	vec2 pr = RW_RING_M * inv_step;
	float sum = d0 * 2.0;
	for (int k = 0; k < 8; k++) {
		float ang = float(k) * 0.7854;
		sum += rw_sample_shore(field, lut, tiles, dim, tc + vec2(cos(ang), sin(ang)) * pr);
	}
	return sum / 10.0;
}

// How far (meters) the water runs from field texel coordinate `tc` along map direction `dir` (unit)
// before its shore distance falls below RW_CHORD_D, from shore distance `d0`: uses conservative SDF
// sphere-tracing on fld_a.b (Euclidean shore distance) with a midpoint refinement tap on crossing,
// keeping 0.25 m edge precision and exact 4 m max reach at a fraction of the fixed-step taps.
float rw_reach(
	sampler2DArray field,
	sampler2D lut,
	ivec2 tiles,
	vec2 tc,
	vec2 inv_step,
	vec2 dim,
	vec2 dir,
	float d0
) {
	if (d0 < RW_CHORD_D) {
		return 0.0;
	}
	vec2 dir_tc = dir * inv_step;
	float prev_t = 0.0;
	float prev_d = d0;
	for (int k = 0; k < RW_CHORD_STEPS; k++) {
		float step_m = max(RW_CHORD_MIN_STEP, (prev_d - RW_CHORD_D) * 0.85);
		float t = min(prev_t + step_m, RW_CHORD_MAX_M);
		float dk = rw_sample_shore(field, lut, tiles, dim, tc + dir_tc * t);
		if (dk < RW_CHORD_D) {
			if (t - prev_t > RW_CHORD_M * 1.1) {
				float tm = 0.5 * (prev_t + t);
				float dm = rw_sample_shore(field, lut, tiles, dim, tc + dir_tc * tm);
				if (dm < RW_CHORD_D) {
					t = tm;
					dk = dm;
				} else {
					prev_t = tm;
					prev_d = dm;
				}
			}
			float f = clamp((prev_d - RW_CHORD_D) / max(prev_d - dk, 1e-4), 0.0, 1.0);
			return mix(prev_t, t, f);
		}
		if (t >= RW_CHORD_MAX_M) {
			return RW_CHORD_MAX_M;
		}
		prev_t = t;
		prev_d = dk;
	}
	return RW_CHORD_MAX_M;
}

// The water's frame seen from map `xz` (field texel coordinate `tc`, shore distance `d0`), the
// viewer along map direction `to_cam`: xy the heart, z the water's half-width (its shore distance at
// the heart), w the half-length of the chord along the view through `xz`. The heart's place across
// the view is the middle of the chord across the view through `xz`, and along the view the middle of
// the chord along it: every fragment of one line across (or along) the view shares its chord, so a
// shape drawn in the frame keeps a straight, steady outline. The half-width is read at the heart,
// where the shore distance peaks, so an error in the heart's place barely changes it.
vec4 rw_frame(
	sampler2DArray field,
	sampler2D lut,
	ivec2 tiles,
	vec2 tc,
	vec2 inv_step,
	vec2 dim,
	vec2 xz,
	vec2 to_cam,
	float d0
) {
	vec2 across = vec2(-to_cam.y, to_cam.x);
	float ap = rw_reach(field, lut, tiles, tc, inv_step, dim, across, d0);
	float am = rw_reach(field, lut, tiles, tc, inv_step, dim, -across, d0);
	float fore = rw_reach(field, lut, tiles, tc, inv_step, dim, to_cam, d0);
	float back = rw_reach(field, lut, tiles, tc, inv_step, dim, -to_cam, d0);
	vec2 heart = xz + across * 0.5 * (ap - am) + to_cam * 0.5 * (fore - back);
	float r = rw_sample_shore(field, lut, tiles, dim, tc + (heart - xz) * inv_step);
	return vec4(heart, max(r, RW_WET.y + 0.2), max(0.5 * (fore + back), RW_WET.y));
}

// Where a flame at map `s` (xz) and `h` meters above the water plane at height `wy`, mirrored in the
// plane, shows on it from the camera at world `cam` (map XZ).
vec2 rw_image(vec2 s, float h, vec3 cam, float wy) {
	float k = (cam.y - wy) / max(cam.y - wy + h, 1e-3);
	return mix(cam.xz, s, k);
}

// The room water at world `wp` with shore distance `d` (meters), frame `frame` (rw_frame; `framed`
// false when no field gives one: no stroke, glow or far band is drawn), pool `lp` (lp_read's), camera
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
	vec3 glass = rw_hex(RW_GLASS.x, RW_GLASS.y, RW_GLASS.z);
	vec3 wet = shade * 0.35;
	body = mix(wet, glass, smoothstep(RW_WET.y - 0.02, RW_WET.y + 0.08, d));
	add = vec3(0.0);
	float R = frame.z;
	if (framed) {
		float opaque = smoothstep(RW_WET.y, RW_WET.y + 0.15, d);
		// The far shore's thin band: the room's shade mirrored, its edge rippling slowly.
		float far = dot(xz - heart, -to_cam) / frame.w + 0.04 * sin(t * 1.05 + dot(xz, across) * 2.5);
		body = mix(body, mix(shade, mid, 0.3), smoothstep(RW_FAR.x, RW_FAR.y, far) * RW_FAR_MIX * opaque);
		// The lit floor mirrored: broad soft shapes stretched toward the viewer where a pool reaches.
		float near_lit = smoothstep(RW_GLOW_POOL.x, RW_GLOW_POOL.y, lp.a);
		float shapes = 0.5 + 0.5 * sin(dot(xz, across) * 6.2832 / RW_GLOW_BANDS_M + dot(xz, to_cam) * 0.6);
		float glow = near_lit * mix(0.3, 1.0, smoothstep(0.25, 0.85, shapes));
		glow *= 1.0 + RW_SWAY.z * sin(t * 6.2832 / RW_SWAY_S.z);
		add += lp_lin(lp_lit_of(tint)) * glow * RW_GLOW_GAIN * opaque;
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
			// The stroke's root: the flame's mirror image where it falls on the water, else on the
			// shore on the source's side, across the view at the source's place (held within
			// RW_STROKE_ACROSS of the heart) and on the far or near shore as the source stands behind
			// or before the water. A root at the shore point nearest the source would sit at the
			// water's side end, where a stroke pointing toward the viewer has no water to lie on.
			vec2 img = rw_image(src.xz, src.y, cam, wp.y) - heart.xy;
			vec2 to_src = src.xz - heart.xy;
			float a = clamp(dot(to_src, across), -RW_STROKE_ACROSS * R, RW_STROKE_ACROSS * R);
			float chord = sqrt(max(R * R - a * a, 0.0)) - RW_STROKE_IN;
			vec2 shore = across * a + to_cam * sign(dot(to_src, to_cam)) * max(chord, 0.0);
			vec2 root = length(img) < R - RW_STROKE_IN ? img : shore;
			vec2 rel = xz - heart.xy - root;
			float u = dot(rel, to_cam) / R;
			float v = dot(rel, across) / R;
			float len = clamp(u / RW_STROKE_LEN, 0.0, 1.0);
			float w = RW_STROKE_W * mix(1.0, 0.45, len) * (1.0 + RW_SWAY.x * sin(t * 6.2832 / RW_SWAY_S.x + ph));
			float along = smoothstep(-0.12, 0.0, u) * (1.0 - smoothstep(0.0, 1.0, len)) * exp(-max(u, 0.0) / 0.3);
			float stroke = exp(-(v * v) / (w * w)) * along;
			float shine = 1.0 + RW_SWAY.y * sin(t * 6.2832 / RW_SWAY_S.y + ph * 1.3);
			// The source's colour at full chroma (largest channel 1), gold at the stroke's root.
			vec3 hue = col.rgb / max(max(col.r, max(col.g, col.b)), 1e-4);
			vec3 c = mix(lp_lin(hue), lp_lin(lp_core_of(hue)), smoothstep(0.5, 0.95, stroke) * 0.5);
			add += c * stroke * shine * col.w * reach * opaque * RW_STROKE_GAIN;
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
