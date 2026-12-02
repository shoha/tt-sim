class_name PainterAir
extends CompositorEffect

## Painted's air pass (card look-atmosphere, round 6): one compute pass after the opaque pass and
## before the sky and the transparent pass, so the painted water draws over air-lit ground and
## takes none of it. It carries two terms, both from the depth buffer (the table camera is
## orthographic; a perspective camera, the eye view, is left alone):
##
## Valley air. The pixel's world height, rebuilt from its depth, gives an amount on Godot's height
## fog profile (PainterScene.valley_fog: [member share] at the lowest ground, 0 at the air's top).
## The blend is in OKLab and is not a fog: hue and chroma move toward the air's colour at the
## pixel's own lightness, and lightness is lifted toward the air's only in proportion to the
## pixel's own (squared), so a lit face glows and a shade keeps nearly its value and takes the
## air's hue. A dark is never pulled toward a light colour, so the low ground does not go milky.
##
## Far darks (round 5's bands B). From [member far_from] of the way up the screen's ground to its
## top edge, darks under [member knee] linear luminance are lifted and cooled toward
## [member dark] (the sky's hue at a mid lightness), as distant shadows turn blue in a background
## painting. Lights and mid-tones keep their colour.
##
## PainterScene sets every field from the sheet at each take and zeroes the amounts on release.

const GLSL := """
#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(rgba16f, set = 0, binding = 0) uniform image2D color_image;
layout(set = 0, binding = 1) uniform sampler2D depth_tex;
layout(push_constant, std430) uniform Params {
	vec4 hy;
	vec4 hz;
	vec4 hw;
	vec4 air;
	vec4 valley;
	vec4 dark;
	vec4 band;
} p;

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
	vec4 n = vec4(
		(float(px.x) + 0.5) / p.valley.z * 2.0 - 1.0,
		1.0 - (float(px.y) + 0.5) / p.valley.w * 2.0,
		1.0 - 2.0 * d,
		1.0
	);
	float w = dot(p.hw, n);
	float y = dot(p.hy, n) / w;
	float dist = -dot(p.hz, n) / w;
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
		float rel = clamp(lab.x / max(p.air.x, 0.001), 0.0, 1.0);
		vec3 o = lab;
		o.yz = mix(lab.yz, p.air.yz * rel, k);
		o.x = lab.x + k * max(p.air.x - lab.x, 0.0) * rel * rel;
		float kd = p.dark.w * t * (1.0 - smoothstep(0.0, p.band.z, lum));
		o.x = mix(o.x, max(o.x, p.dark.x), kd);
		o.yz = mix(o.yz, p.dark.yz, kd);
		c.rgb = max(to_rgb(o), vec3(0.0));
	}
	imageStore(color_image, px, c);
}
"""

## The valley air's colour (OKLab L, a, b) and the most of it any ground takes (0: none).
var air := Vector3(0.85, 0.0, 0.0)
var share := 0.0
## The valley air's top (world metres) and falloff (Godot's fog_height, fog_height_density).
var top := 0.0
var falloff := 0.0
## The far darks' air (OKLab L, a, b) and their full amount (0: none).
var dark := Vector3(0.55, 0.0, 0.0)
var darks := 0.0
## Linear luminance at which the far darks' pull has faded out.
var knee := 0.15
## The share of the way from the screen's nearest to its furthest ground where the darks start.
var far_from := 0.35
## The height of the ground's middle (world metres): the plane the darks' distances are taken on.
var ground_mid := 0.0
## 0 the pass, 1 the valley amount (blue), 2 the far darks' distance (blue near, red far).
var debug := 0

var _rd: RenderingDevice = null
var _shader := RID()
var _pipeline := RID()
var _sampler := RID()


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_OPAQUE
	RenderingServer.call_on_render_thread(_build)


func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE or _rd == null:
		return
	if _sampler.is_valid():
		_rd.free_rid(_sampler)
	if _shader.is_valid():
		_rd.free_rid(_shader)


## Whether the pass has anything to draw.
func is_drawing() -> bool:
	return share > 0.0 or darks > 0.0 or debug != 0


## The three rows that rebuild a pixel from its normalised device position n (x, y in -1..1, y up;
## z = 1 - 2 * depth, Godot's reversed depth): world height = dot(rows[0], n) / dot(rows[2], n) and
## view depth = -dot(rows[1], n) / dot(rows[2], n), for the camera's [param proj] and [param xform].
## Pure.
static func rows(proj: Projection, xform: Transform3D) -> Array[Vector4]:
	var inv := proj.inverse()
	var r: Array[Vector4] = []
	for i in 4:
		r.append(Vector4(inv.x[i], inv.y[i], inv.z[i], inv.w[i]))
	var by := Vector3(xform.basis.x.y, xform.basis.y.y, xform.basis.z.y)
	var hy := r[0] * by.x + r[1] * by.y + r[2] * by.z + r[3] * xform.origin.y
	return [hy, r[2], r[3]]


## The view depths at which the plane at height [param mid] meets the bottom and the top edge of
## the screen (the middle column) for an orthographic camera: Vector2(near, far). Pure.
static func edge_depths(proj: Projection, xform: Transform3D, mid: float) -> Vector2:
	var r := rows(proj, xform)
	var out := Vector2.ZERO
	for i in 2:
		var sy := -1.0 if i == 0 else 1.0
		var a := Vector4(0.0, sy, -1.0, 1.0)
		var b := Vector4(0.0, sy, 1.0, 1.0)
		var ya := r[0].dot(a) / r[2].dot(a)
		var yb := r[0].dot(b) / r[2].dot(b)
		var da := -r[1].dot(a) / r[2].dot(a)
		var db := -r[1].dot(b) / r[2].dot(b)
		var f := (mid - ya) / (yb - ya) if absf(yb - ya) > 0.0001 else 0.0
		out[i] = lerpf(da, db, f)
	return out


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
	if _rd == null or not _pipeline.is_valid() or not is_drawing():
		return
	if callback_type != EFFECT_CALLBACK_TYPE_POST_OPAQUE:
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var data := render_data.get_render_scene_data()
	if buffers == null or data == null:
		return
	var proj := data.get_cam_projection()
	if not proj.is_orthogonal():
		return
	var xform := data.get_cam_transform()
	var r := rows(proj, xform)
	var edges := edge_depths(proj, xform, ground_mid)
	var size := buffers.get_internal_size()
	var push := PackedFloat32Array()
	for row in r:
		push.append_array([row.x, row.y, row.z, row.w])
	push.append_array([air.x, air.y, air.z, share, top, falloff, float(size.x), float(size.y)])
	push.append_array([dark.x, dark.y, dark.z, darks])
	push.append_array([lerpf(edges.x, edges.y, far_from), edges.y, knee, float(debug)])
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
