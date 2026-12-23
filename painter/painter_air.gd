class_name PainterAir
extends CompositorEffect

## Painted's air pass: one compute pass after the opaque pass and before the sky and the
## transparent pass, so the painted water draws over air-lit ground and takes none of it. It
## carries two terms, both from the depth buffer of the table's orthographic camera (a perspective
## camera, the eye view, is left alone):
##
## Valley air. The pixel's world height, rebuilt from its depth, gives an amount k on an
## exponential height profile (PainterScene.valley_fog: [member share] at the lowest ground, 0 at
## the air's top). The blend is in OKLab and is a glaze, not a fog: the air's color is added onto
## the ground's own at k * [member warmth] times the pixel's lightness share of the air's
## (rel = L / L_air), so the ground keeps its chroma and turns toward the air's hue, and the
## lightness is lifted toward the air's by k * [member glow] times rel squared, so a lit face
## glows and a shade keeps nearly its value. A dark is never pulled toward a light color, so the
## low ground does not go milky.
##
## Far darks. From [member far_from] of the way up the screen's ground to its top edge, darks
## under [member knee] linear luminance are lifted and cooled toward [member dark] (the sky's hue
## at a mid lightness) by [member darks] (the sheet's far-air-amount by the hour), as distant
## shadows turn blue in a background painting. Lights and mid-tones keep their color.
##
## Cost: one full-screen compute dispatch (8x8 groups) with a depth read and two OKLab
## conversions per pixel; it measures inside the noise of a 3 ms frame at 1920x1080.
##
## The camera terms are read on the main thread before each frame is drawn (frame_pre_draw), from
## [member viewport]'s camera: rebuilt on the render thread from the scene data's projection they
## read every pixel as below the valley floor. PainterScene sets the color and amount fields at
## each take and zeroes the amounts on release.
##
## Renderer-aware guard & inline fallback (AirMode):
## - Forward+ MSAA 0x (`AirMode.COMPOSITOR`): runs the native POST_OPAQUE compute CompositorEffect.
## - Forward+ MSAA 2x/4x/8x (`AirMode.INLINE_FALLBACK`): Godot 4.7.2 Metal MSAA resolve overwrites
##   POST_OPAQUE output even with access_resolved_color/depth; disables the compositor dispatch and
##   publishes global shader uniforms (`painter_air_*`) for opaque Painted shaders'
##   `painter_air.gdshaderinc` include, keeping water/waterfalls/GridOverlay 100% un-glazed with
##   zero depth halos.
## - Forward Mobile 0x/4x (`AirMode.INLINE_FALLBACK`): Mobile lacks POST_OPAQUE callbacks and
##   color-target STORAGE_BIT; skips attaching the CompositorEffect (zero engine warnings/errors)
##   and draws the exact same OKLab valley air + far darks via `painter_air.gdshaderinc`.

enum AirMode { COMPOSITOR, INLINE_FALLBACK, DISABLED }

const GLOBAL_AIR := &"painter_air_air"
const GLOBAL_VALLEY := &"painter_air_valley"
const GLOBAL_DARK := &"painter_air_dark"
const GLOBAL_BAND := &"painter_air_band"
const GLOBAL_LOOK := &"painter_air_look"
const GLOBAL_HAZE := &"painter_air_haze"
const GLOBAL_SUN := &"painter_air_sun"

## Radial aerial-perspective band for perspective cameras (EyeView): foreground within 12 m stays
## crisp for tactical clarity; far distance scales with StreetSkyLook.map_reach().
const PERSP_BEGIN_M := 12.0
const PERSP_END_MIN_M := 75.0
const PERSP_END_REACH := 1.15
const DEFAULT_PERSP_REACH_M := 65.0
## Viewport metadata keys written by EyeView each frame with its live map reach & glide offset (m).
const EYE_REACH_META := &"eye_air_reach"
const EYE_OFFSET_META := &"eye_air_offset"

const GLSL := """
#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(rgba16f, set = 0, binding = 0) uniform image2D color_image;
layout(set = 0, binding = 1) uniform sampler2D depth_tex;
layout(push_constant, std430) uniform Params {
	vec4 ycam;
	vec4 clip;
	vec4 air;
	vec4 valley;
	vec4 dark;
	vec4 band;
	vec4 look;
	vec4 haze;
} p;

// Moves the OKLab chroma [ab] toward [tgt] by [w] along the chord, with the chroma interpolated
// on its own, so a mix between far-apart hues turns through a hue between them, never gray.
vec2 hue_mix(vec2 ab, vec2 tgt, float w) {
	vec2 m = mix(ab, tgt, w);
	float c = mix(length(ab), length(tgt), w);
	float lm = length(m);
	return lm > 1e-5 ? m * (c / lm) : tgt * (c / max(length(tgt), 1e-5));
}

// Round 8's three valley-air directions for the owner (mode 1, 2, 3; see the header). [kq] is
// the height falloff (1 at the lowest ground, 0 at the air's top), [w] the hour's strength there,
// [warm] how far the ground already leans toward the air's hue (sand: hold its chroma back).
vec3 shade_light(vec3 lab, vec2 tgt, float kq, float w, float warm) {
	float s = 1.0 - smoothstep(0.38, 0.72, lab.x);
	vec3 o = lab;
	o.x = lab.x + kq * w * s * 0.16;
	o.x = mix(o.x, 0.62, min(kq * w * 0.15, 1.0));
	o.yz = hue_mix(lab.yz, tgt, min(kq * w * s * 0.9 * (1.0 - 0.6 * warm), 1.0));
	return o;
}

// The chroma [now] the gold brings a ground of chroma [was] to, held at [cap] (0: none; see
// gold_chroma): the hue still turns, but no ground passes the cap, and one already past it keeps
// its own chroma.
vec2 chroma_cap(vec2 was, vec2 now, float cap) {
	float c = length(now);
	float most = max(cap, length(was));
	return cap > 0.0 && c > most ? now * (most / c) : now;
}

vec3 golden_light(vec3 lab, vec2 tgt, float kq, float w, float warm) {
	float lit = smoothstep(0.42, 0.75, lab.x);
	float g = kq * w * lit;
	vec3 o = lab;
	o.yz = chroma_cap(lab.yz, lab.yz + tgt * (g * 0.85 * (1.0 - 0.6 * warm)), p.look.z);
	o.x = lab.x + min(g * 0.8, 1.0) * max(p.air.x - lab.x, 0.0);
	return o;
}

vec3 light_haze(vec3 lab, vec2 tgt, float kq, float w) {
	float s = 1.0 - smoothstep(0.45, 0.80, lab.x);
	float h = min(kq * (0.08 + 0.3 * w) * (0.7 + 0.6 * s), 1.0);
	vec3 o = lab;
	o.x = mix(lab.x, max(p.air.x, 0.80), h);
	o.yz = hue_mix(lab.yz, tgt, h);
	return o;
}

vec3 to_lab(vec3 c) {
	c = max(c, vec3(0.0));
	float l = pow(0.4122214708 * c.r + 0.5363325363 * c.g + 0.0514459929 * c.b, 1.0 / 3.0);
	float m = pow(0.2119034982 * c.r + 0.6806995451 * c.g + 0.1073969566 * c.b, 1.0 / 3.0);
	float s = pow(0.0883024619 * c.r + 0.2817188376 * c.g + 0.6299787005 * c.b, 1.0 / 3.0);
	return vec3(
		0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
		1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
		0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
	);
}

vec3 to_rgb(vec3 lab) {
	float l = lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z;
	float m = lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z;
	float s = lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z;
	l = l * l * l;
	m = m * m * m;
	s = s * s * s;
	return vec3(
		4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
		-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
		-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
	);
}

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x >= int(p.valley.z) || px.y >= int(p.valley.w)) {
		return;
	}
	float d = texelFetch(depth_tex, px, 0).r;
	if (d <= 0.0) {
		return;
	}
	vec2 ndc = vec2(
		(float(px.x) + 0.5) / p.valley.z * 2.0 - 1.0, 1.0 - (float(px.y) + 0.5) / p.valley.w * 2.0
	);
	float dist = p.clip.x + (1.0 - d) * (p.clip.y - p.clip.x);
	float y = p.ycam.x + p.ycam.y * ndc.x + p.ycam.z * ndc.y + p.ycam.w * dist;
	float k = min(1.0 - exp(min(0.0, (y - p.valley.x) * p.valley.y)), p.air.w);
	float t = 0.0;
	if (p.band.y > p.band.x + 0.01) {
		t = clamp((dist - p.band.x) / (p.band.y - p.band.x), 0.0, 1.0);
		t = t * t * (3.0 - 2.0 * t);
	}
	vec4 c = imageLoad(color_image, px);
	float lum = dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
	int mode = int(p.band.w + 0.5);
	if (mode == 1) {
		c.rgb = mix(vec3(lum * 0.5), vec3(0.0, 0.45, 1.0), 0.8 * k / max(p.air.w, 0.001));
	} else if (mode == 2) {
		float line = fract(t * 4.0) < 0.03 ? 0.25 : 1.0;
		c.rgb = vec3(t, 0.12, 1.0 - t) * line;
	} else {
		vec3 lab = to_lab(c.rgb);
		vec3 o = lab;
		int look = int(p.look.x + 0.5);
		if (look == 0) {
			float rel = clamp(lab.x / max(p.air.x, 0.001), 0.0, 1.0);
			o.yz = lab.yz + p.air.yz * (k * rel * p.clip.w);
			o.x = lab.x + min(k * p.clip.z, 1.0) * max(p.air.x - lab.x, 0.0) * rel * rel;
		} else {
			float kn = k / max(p.air.w, 0.001);
			float kq = kn * sqrt(kn) * p.look.y;
			float ca = length(p.air.yz);
			vec2 dir = p.air.yz / max(ca, 1e-5);
			float warm = clamp(dot(lab.yz, dir) / 0.06, 0.0, 1.0);
			float w = 0.6 + 0.5 * p.air.w;
			if (look == 1) {
				o = shade_light(lab, dir * max(ca * 1.4, 0.10), kq, w, warm);
			} else if (look == 2) {
				o = golden_light(lab, dir * max(ca, 0.09), kq, w, warm);
			} else if (look == 3) {
				o = light_haze(lab, dir * max(ca, 0.06), kq, p.air.w);
			} else {
				// B and C together: the light lands on the ground, then the air in front hazes it.
				// The haze is a mix (it moves a color part of the way to the air's), so it never
				// adds the gold twice; on lit ground it covers half as much as alone, so B's gold
				// still reads, and the shade and the distance take C whole.
				float lit = smoothstep(0.42, 0.75, lab.x);
				o = golden_light(lab, dir * max(ca, 0.09), kq, w, warm);
				o = light_haze(o, dir * max(ca, 0.06), kq * (1.0 - 0.5 * lit), p.air.w);
			}
		}
		float far_k = p.dark.w * t;
		float kd = far_k * (1.0 - smoothstep(0.0, p.band.z, lum));
		o.x = mix(o.x, max(o.x, p.dark.x), kd);
		o.yz = mix(o.yz, p.dark.yz, kd);
		// Broadened orthographic aerial recession: subtle OKLab chroma compression and gentle
		// midtone pull toward the active mood's haze (matched in painter_air.gdshaderinc).
		o.yz *= (1.0 - far_k * 0.14);
		float mid_k = far_k * 0.08 * smoothstep(0.06, 0.28, lum);
		o.x = mix(o.x, p.haze.x, mid_k);
		o.yz = mix(o.yz, p.haze.yz, mid_k);
		c.rgb = max(to_rgb(o), vec3(0.0));
	}
	imageStore(color_image, px, c);
}
"""

## Mirrors the last values published to RenderingServer's global shader parameters (readable in
## headless tests where RenderingServer.global_shader_parameter_get returns null).
static var published: Dictionary = {
	GLOBAL_AIR: Vector4(0.85, 0.0, 0.0, 0.0),
	GLOBAL_VALLEY: Vector4(0.0, 0.0, 1.6, 1.2),
	GLOBAL_DARK: Vector4(0.55, 0.0, 0.0, 0.0),
	GLOBAL_BAND: Vector4(0.0, 0.0, 0.22, 0.0),
	GLOBAL_LOOK: Vector4(4.0, 1.75, 0.16, 0.0),
	GLOBAL_HAZE: Vector4(0.91, -0.02, -0.02, 1.0),
	GLOBAL_SUN: Vector4(0.0, 1.0, 0.0, 1.0),
}

## The valley air's color (OKLab L, a, b) and the most of it any ground takes (0: none).
var air := Vector3(0.85, 0.0, 0.0)
var share := 0.0
## The valley air's top (world meters) and falloff (an exponential height profile, as Godot's
## fog_height and fog_height_density; PainterScene.valley_fog).
var top := 0.0
var falloff := 0.0
## The valley air's lightness lift per unit of its amount (capped at the full lift) and the share
## of its color added onto the ground's own (at 1 and a hue mix the glaze reads as nothing).
var glow := 1.6
var warmth := 1.2
## The far darks' air (OKLab L, a, b) and their full amount (0: none).
var dark := Vector3(0.55, 0.0, 0.0)
var darks := 0.0
## Active mood's haze color (OKLab L, a, b) and directional sunward scatter weight (0..1).
var haze := Vector3(0.91, -0.02, -0.02)
var sun_scatter := 1.0
## Linear luminance at which the far darks' pull has faded out.
var knee := 0.22
## The share of the way from the screen's nearest to its furthest ground where the darks start.
var far_from := 0.35
## The height of the ground's middle (world meters): the plane the darks' distances are taken on.
var ground_mid := 0.0
## Map world bounds used for perspective radial aerial reach fallback.
var map_bounds := AABB()
## Optional explicit perspective reach override in meters (<= 0 reads viewport meta / map_bounds).
var perspective_reach := 0.0
## Base cloud shadow strength published per frame by PainterScene (0 disables cloud shadow ticks).
var cloud_strength := 0.0
## 0 the pass, 1 the valley amount (blue), 2 the far darks' distance (blue near, red far).
var debug := 0
## The valley air's look, default 4: 0 the glaze above; 1 colored light in the shade (low shade
## lifted by a bounded amount toward a saturated hour color, value contrast compressed a little,
## lit ground barely touched); 2 golden light on lit ground (the glaze made visible, lit pixels
## only), "B"; 3 a light haze (shade and, less, lit ground mixed toward a light hour color of
## chroma 0.06 or more), "C". Modes 1 to 3 fall off with the height share to the power 1.5, take
## nearly the same strength at every hour (so each hour's color shows), and hold chroma back on
## ground already leaning toward the air's hue (sand). 4 is B and C together: B's gold on lit
## ground, then C's haze in front of it, at half its cover on lit ground so the gold still reads
## (the haze is a mix, so it never adds the gold twice); the shade and the distance take C whole.
var mode := 4
## The valley-air directions' strength (modes 1 to 4; mode 0 ignores it): a multiplier on the
## height share, 1 the base amounts. Each term is capped, so a strength near 2 saturates a term
## at the lowest ground rather than overshooting the air's color. 1.75 is the chosen amount.
var strength := 1.75
## The most OKLab chroma the golden light brings any ground to (modes 2 and 4; 0: no cap). The gold
## is added onto the ground's own chroma, so ground that is already lighter and more chromatic than
## the meadow (a fresh river carve's floor: the lowest dry ground, full gold) would go past the
## meadow's olive-gold to a lemon patch. Ground over the cap keeps its own.
var gold_chroma := 0.16
## The valley air's relief (0 to 1; PainterScene.air_relief): the share of strength the air
## takes, sent as part of the strength push value, so a flat meadow beside one raised landform
## takes a little air and a valley the full (the height share alone cannot say it: modes 1 to 4
## divide it out, so the lowest ground would take the full strength on any relief).
var relief := 1.0
## The viewport whose camera the pass reads (LevelEnvironmentManager's world viewport).
var viewport: Viewport = null
## Effective rendering path chosen by `sync_mode()` (COMPOSITOR, INLINE_FALLBACK, or DISABLED).
var active_mode: AirMode = AirMode.COMPOSITOR
## Optional explicit AirMode override for tests/probes (-1 = automatic renderer/MSAA detection).
var mode_override: int = -1

# The camera terms of the frame about to be drawn (see the header).
var _ortho := false
var _persp := false
var _ycam := Vector4.ZERO
var _clip := Vector2(0.05, 4000.0)
var _edges := Vector2.ZERO
var _persp_band := Vector2(PERSP_BEGIN_M, PERSP_END_MIN_M)
var _rd: RenderingDevice = null
var _shader := RID()
var _pipeline := RID()
var _sampler := RID()


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_OPAQUE
	sync_mode()
	RenderingServer.frame_pre_draw.connect(_pre_draw)
	if supports_compositor():
		RenderingServer.call_on_render_thread(_build)


func _notification(what: int) -> void:
	# The frame_pre_draw connection goes with the object (a callable on a freed object is dropped).
	if what != NOTIFICATION_PREDELETE:
		return
	if active_mode == AirMode.INLINE_FALLBACK:
		clear_globals()
	if _rd == null:
		return
	if _sampler.is_valid():
		_rd.free_rid(_sampler)
	if _shader.is_valid():
		_rd.free_rid(_shader)


## True when `rendering_method` supports the POST_OPAQUE compute CompositorEffect callback without
## engine warnings (Forward+ only; Forward Mobile and Compatibility lack POST_OPAQUE support).
static func supports_compositor_for(rendering_method: String) -> bool:
	return rendering_method == "forward_plus"


## Resolves the active PainterAir backend for `rendering_method`, viewport `msaa_3d`, and whether
## the active camera is `perspective` (perspective cameras always route to INLINE_FALLBACK on
## supported renderers so EyeView receives OKLab aerial perspective with zero extra passes). Pure.
static func resolve_mode(
	rendering_method: String, msaa_3d: Viewport.MSAA, perspective: bool = false
) -> AirMode:
	if perspective:
		if rendering_method in ["forward_plus", "mobile", "gl_compatibility"]:
			return AirMode.INLINE_FALLBACK
		return AirMode.DISABLED
	if rendering_method == "forward_plus" and msaa_3d == Viewport.MSAA_DISABLED:
		return AirMode.COMPOSITOR
	if rendering_method in ["forward_plus", "mobile", "gl_compatibility"]:
		return AirMode.INLINE_FALLBACK
	return AirMode.DISABLED


## Radial aerial-perspective band `Vector2(begin_m, end_m)` for a perspective camera whose distance
## to the map's farthest corner is `reach` meters (`StreetSkyLook.map_reach`), shifted by `offset_m`
## during `EyeGlide`'s dolly-zoom so the distant telephoto camera never washes out the board. Pure.
static func perspective_band(reach: float, offset_m: float = 0.0) -> Vector2:
	var shift := maxf(offset_m, 0.0)
	return Vector2(PERSP_BEGIN_M + shift, maxf(PERSP_END_MIN_M, reach * PERSP_END_REACH) + shift)


## Resolves perspective map reach (meters) from an explicit override, else `StreetSkyLook.map_reach`
## against `bounds`, else `DEFAULT_PERSP_REACH_M`. Pure.
static func resolve_reach(camera_pos: Vector3, bounds: AABB, explicit_reach: float = 0.0) -> float:
	if explicit_reach > 0.0:
		return explicit_reach
	if bounds.size.x > 0.0 and bounds.size.z > 0.0:
		return StreetSkyLook.map_reach(Vector2(camera_pos.x, camera_pos.z), bounds)
	return DEFAULT_PERSP_REACH_M


static func _set_global(param_name: StringName, value: Vector4) -> void:
	published[param_name] = value
	RenderingServer.global_shader_parameter_set(param_name, value)


## Clears the inline fallback's global shader uniforms (safe outside Painted, on release, or on
## test teardown).
static func clear_globals() -> void:
	_set_global(GLOBAL_AIR, Vector4(0.85, 0.0, 0.0, 0.0))
	_set_global(GLOBAL_VALLEY, Vector4(0.0, 0.0, 1.6, 1.2))
	_set_global(GLOBAL_DARK, Vector4(0.55, 0.0, 0.0, 0.0))
	_set_global(GLOBAL_BAND, Vector4(0.0, 0.0, 0.22, 0.0))
	_set_global(GLOBAL_LOOK, Vector4(4.0, 1.75, 0.16, 0.0))
	_set_global(GLOBAL_HAZE, Vector4(0.91, -0.02, -0.02, 1.0))
	_set_global(GLOBAL_SUN, Vector4(0.0, 1.0, 0.0, 1.0))


## True when the current renderer supports attaching the POST_OPAQUE CompositorEffect.
func supports_compositor() -> bool:
	return supports_compositor_for(RenderingServer.get_current_rendering_method())


## True when the native POST_OPAQUE compute compositor path is active.
func uses_compositor() -> bool:
	return active_mode == AirMode.COMPOSITOR


## True when the renderer-aware inline opaque-shader fallback path is active.
func uses_inline_fallback() -> bool:
	return active_mode == AirMode.INLINE_FALLBACK


## Re-evaluates `active_mode` from the active renderer, viewport MSAA, and camera projection,
## toggles CompositorEffect `enabled` accordingly, and syncs global shader uniforms.
func sync_mode() -> AirMode:
	var method := RenderingServer.get_current_rendering_method()
	var msaa := viewport.msaa_3d if is_instance_valid(viewport) else Viewport.MSAA_DISABLED
	if mode_override >= 0:
		active_mode = mode_override as AirMode
	else:
		active_mode = resolve_mode(method, msaa, _persp)
	enabled = active_mode == AirMode.COMPOSITOR and _ortho
	sync_globals()
	return active_mode


## Pushes or disables the inline fallback's global shader uniforms for the current camera & terms.
func sync_globals() -> void:
	var inline_on := active_mode == AirMode.INLINE_FALLBACK and (_ortho or _persp) and is_drawing()
	if not inline_on:
		_set_global(GLOBAL_LOOK, Vector4(float(mode), strength * relief, gold_chroma, 0.0))
		return
	_set_global(GLOBAL_AIR, Vector4(air.x, air.y, air.z, share))
	_set_global(GLOBAL_VALLEY, Vector4(top, falloff, glow, warmth))
	_set_global(GLOBAL_DARK, Vector4(dark.x, dark.y, dark.z, darks))
	if _persp:
		_set_global(GLOBAL_BAND, Vector4(_persp_band.x, _persp_band.y, knee, float(debug)))
	else:
		_set_global(
			GLOBAL_BAND, Vector4(lerpf(_edges.x, _edges.y, far_from), _edges.y, knee, float(debug))
		)
	_set_global(GLOBAL_HAZE, Vector4(haze.x, haze.y, haze.z, sun_scatter))
	var sun_v := FoliageLight.last_sun
	var sun_dir := Vector3(sun_v.x, sun_v.y, sun_v.z)
	if sun_dir.length_squared() > 1e-4:
		sun_dir = sun_dir.normalized()
		_set_global(GLOBAL_SUN, Vector4(sun_dir.x, sun_dir.y, sun_dir.z, clampf(sun_v.w, 0.0, 1.0)))
	else:
		_set_global(GLOBAL_SUN, Vector4(0.0, 1.0, 0.0, 0.0))
	_set_global(GLOBAL_LOOK, Vector4(float(mode), strength * relief, gold_chroma, 1.0))


## Whether the pass has anything to draw.
func is_drawing() -> bool:
	return share > 0.0 or darks > 0.0 or debug != 0


## An orthographic [param camera]'s height terms for a view of [param view] pixels: a pixel's
## world height is x + y * ndc.x + z * ndc.y + w * view depth (ndc in -1..1, y up). Pure.
static func height_terms(camera: Camera3D, view: Vector2) -> Vector4:
	var half_h := camera.size * 0.5
	var half_w := half_h * view.x / maxf(view.y, 1.0)
	if camera.keep_aspect == Camera3D.KEEP_WIDTH:
		half_w = camera.size * 0.5
		half_h = half_w * view.y / maxf(view.x, 1.0)
	var basis := camera.global_basis
	return Vector4(camera.global_position.y, basis.x.y * half_w, basis.y.y * half_h, -basis.z.y)


## The OKLab chroma (a, b) [param now] that the gold brings a ground of chroma [param was] to, held
## at [param cap] (0: none), as the pass computes it: the hue is kept, the length is at most the cap
## or the ground's own, whichever is more. Pure.
static func chroma_cap(was: Vector2, now: Vector2, cap: float) -> Vector2:
	var most := maxf(cap, was.length())
	return now * (most / now.length()) if cap > 0.0 and now.length() > most else now


## The view depths at which the plane at height [param mid] meets the bottom and the top edge of
## the screen's middle column, for the height terms [param ycam]: Vector2(near, far), zero for a
## camera that looks nearly level. Pure.
static func edge_depths(ycam: Vector4, mid: float) -> Vector2:
	if absf(ycam.w) < 0.05:
		return Vector2.ZERO
	return Vector2((mid - ycam.x + ycam.z) / ycam.w, (mid - ycam.x - ycam.z) / ycam.w)


func _pre_draw() -> void:
	var camera := viewport.get_camera_3d() if is_instance_valid(viewport) else null
	_ortho = camera != null and camera.projection == Camera3D.PROJECTION_ORTHOGONAL
	_persp = camera != null and camera.projection == Camera3D.PROJECTION_PERSPECTIVE
	if _ortho and is_drawing():
		_ycam = height_terms(camera, viewport.get_visible_rect().size)
		_clip = Vector2(camera.near, camera.far)
		_edges = edge_depths(_ycam, ground_mid)
	elif _persp and is_drawing():
		var vp_reach := (
			float(viewport.get_meta(EYE_REACH_META, 0.0)) if is_instance_valid(viewport) else 0.0
		)
		var vp_offset := (
			float(viewport.get_meta(EYE_OFFSET_META, 0.0)) if is_instance_valid(viewport) else 0.0
		)
		var explicit := perspective_reach if perspective_reach > 0.0 else vp_reach
		_persp_band = perspective_band(
			resolve_reach(camera.global_position, map_bounds, explicit), vp_offset
		)
	if cloud_strength > 0.0:
		PainterScene.publish_cloud_shadow(cloud_strength)
	sync_mode()


func _build() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return
	var source := RDShaderSource.new()
	source.language = RenderingDevice.SHADER_LANGUAGE_GLSL
	source.source_compute = GLSL
	var spirv := _rd.shader_compile_spirv_from_source(source)
	if spirv.compile_error_compute != "":
		push_error("PainterAir: " + spirv.compile_error_compute)
		return
	_shader = _rd.shader_create_from_spirv(spirv)
	_pipeline = _rd.compute_pipeline_create(_shader)
	_sampler = _rd.sampler_create(RDSamplerState.new())


func _render_callback(callback_type: int, render_data: RenderData) -> void:
	if (
		active_mode != AirMode.COMPOSITOR
		or _rd == null
		or not _pipeline.is_valid()
		or not is_drawing()
		or not _ortho
	):
		return
	if callback_type != EFFECT_CALLBACK_TYPE_POST_OPAQUE:
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buffers == null:
		return
	var size := buffers.get_internal_size()
	var push := PackedFloat32Array([_ycam.x, _ycam.y, _ycam.z, _ycam.w])
	push.append_array([_clip.x, _clip.y, glow, warmth])
	push.append_array([air.x, air.y, air.z, share, top, falloff, float(size.x), float(size.y)])
	push.append_array([dark.x, dark.y, dark.z, darks])
	push.append_array([lerpf(_edges.x, _edges.y, far_from), _edges.y, knee, float(debug)])
	push.append_array([float(mode), strength * relief, gold_chroma, 0.0])
	push.append_array([haze.x, haze.y, haze.z, sun_scatter])
	var bytes := push.to_byte_array()
	for view in buffers.get_view_count():
		var color := RDUniform.new()
		color.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		color.binding = 0
		color.add_id(buffers.get_color_layer(view))
		var depth := RDUniform.new()
		depth.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		depth.binding = 1
		depth.add_id(_sampler)
		depth.add_id(buffers.get_depth_layer(view))
		var uniforms := UniformSetCacheRD.get_cache(_shader, 0, [color, depth])
		var list := _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(list, _pipeline)
		_rd.compute_list_bind_uniform_set(list, uniforms, 0)
		_rd.compute_list_set_push_constant(list, bytes, bytes.size())
		_rd.compute_list_dispatch(list, ceili(size.x / 8.0), ceili(size.y / 8.0), 1)
		_rd.compute_list_end()
