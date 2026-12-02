extends CompositorEffect

## Spike (look-atmosphere round 4), depth bands B: a painter's aerial perspective on the darks
## only. With view depth (near_d untouched, far_d the full amount) each dark pixel is pulled toward
## a cool sky blue (air), the pull fading out by linear luminance knee, so distant shadows and dark
## foliage lift and turn blue while lights and mid-tones keep their colour, as in a background
## painting. A screen read after the transparent pass (the painted water is drawn by then), which a
## spatial quad cannot have: its screen copy is taken before the transparent pass (round 1). The
## table camera is orthographic, so the view depth is linear in the depth buffer (reverse Z: 1 at
## the near plane, 0 at the far plane and the sky). probes/atmo.gd sets every field.

const GLSL := """
#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(rgba16f, set = 0, binding = 0) uniform image2D color_image;
layout(set = 0, binding = 1) uniform sampler2D depth_tex;
layout(push_constant, std430) uniform Params {
	vec4 air;
	vec4 band;
	vec4 cam;
} p;

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x >= int(p.cam.z) || px.y >= int(p.cam.w)) {
		return;
	}
	float d = texelFetch(depth_tex, px, 0).r;
	if (d <= 0.0) {
		return;
	}
	float dist = p.cam.x + (1.0 - d) * (p.cam.y - p.cam.x);
	float t = clamp((dist - p.band.x) / max(p.band.y - p.band.x, 0.001), 0.0, 1.0);
	t = t * t * (3.0 - 2.0 * t);
	vec4 c = imageLoad(color_image, px);
	float lum = dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
	float w = 1.0 - smoothstep(0.0, p.band.z, lum);
	c.rgb = mix(c.rgb, p.air.rgb, p.air.a * t * w);
	imageStore(color_image, px, c);
}
"""

## The air the darks are pulled toward (linear) and the far end's share of the pull.
var air := Color(0.12, 0.18, 0.35)
var amount := 0.0
## View depths (m) of the near (untouched) and far (full amount) ground.
var near_d := 10.0
var far_d := 40.0
## Linear luminance at which the pull has faded out: darker pixels take more of it.
var knee := 0.12
## The camera's clip planes (m).
var cam_near := 0.05
var cam_far := 4000.0

var _rd: RenderingDevice = null
var _shader := RID()
var _pipeline := RID()
var _sampler := RID()


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	RenderingServer.call_on_render_thread(_build)


func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE or _rd == null:
		return
	if _sampler.is_valid():
		_rd.free_rid(_sampler)
	if _shader.is_valid():
		_rd.free_rid(_shader)


func _build() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return
	var source := RDShaderSource.new()
	source.language = RenderingDevice.SHADER_LANGUAGE_GLSL
	source.source_compute = GLSL
	var spirv := _rd.shader_compile_spirv_from_source(source)
	if spirv.compile_error_compute != "":
		push_error("atmo_darks: " + spirv.compile_error_compute)
		return
	_shader = _rd.shader_create_from_spirv(spirv)
	_pipeline = _rd.compute_pipeline_create(_shader)
	_sampler = _rd.sampler_create(RDSamplerState.new())


func _render_callback(callback_type: int, render_data: RenderData) -> void:
	if _rd == null or not _pipeline.is_valid() or amount <= 0.0:
		return
	if callback_type != EFFECT_CALLBACK_TYPE_POST_TRANSPARENT:
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buffers == null:
		return
	var size := buffers.get_internal_size()
	var push := PackedFloat32Array(
		[
			air.r,
			air.g,
			air.b,
			amount,
			near_d,
			far_d,
			knee,
			0.0,
			cam_near,
			cam_far,
			float(size.x),
			float(size.y),
		]
	)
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
