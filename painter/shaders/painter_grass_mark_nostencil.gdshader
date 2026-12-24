shader_type spatial;
render_mode cull_disabled, specular_disabled, ambient_light_disabled, world_vertex_coords;

/*
 * Painted grass mark — stencil-free variant (PainterGrassMarks)
 * =============================================================
 *
 * Identical shading and geometry to painter_grass_mark.gdshader without `stencil_mode` writes.
 * Active whenever TokenGhost has zero occluded/active ghosts on the board (recovering ~1.05 ms on
 * Forward+); PainterGrassMarks switches instantaneously to painter_grass_mark.gdshader the frame
 * any token ghost activates.
 */

#include "res://painter/shaders/painter_grass_mark_body.gdshaderinc"
