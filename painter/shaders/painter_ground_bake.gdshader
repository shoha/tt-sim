// Painted ground clipmap strip bake (GroundClipmap): renders static world-space layers of
// painter_ground_body top-down and unshaded into toroidal RGBA8 windows. bake_pass 0 writes lit
// color (scaled by 1/PCLIP_HDR); bake_pass 1 writes shade color (or pstep under light pools) and
// a 1-bit scree mask in alpha.
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_always, cull_back;

#define PAINTER_BAKE_OUT
#include "res://painter/shaders/painter_ground_body.gdshaderinc"
