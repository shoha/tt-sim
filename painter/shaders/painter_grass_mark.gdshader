shader_type spatial;
render_mode cull_disabled, specular_disabled, ambient_light_disabled, world_vertex_coords;

/*
 * Painted grass mark (a meadow tuft under the Painted look)
 * =========================================================
 *
 * Stencil-writing variant active whenever TokenGhost has an active 3D ghost or fallback ring:
 * writes TokenGhost.GROUND_STENCIL (1) so meadow grass never triggers token ghost outlines.
 * When zero token ghosts are active, PainterGrassMarks swaps to painter_grass_mark_nostencil.gdshader.
 *
 * MANAGED BY: PainterGrassMarks (painter/painter_grass_marks.gd).
 */

// The token ghost's ground mark (TokenGhost.GROUND_STENCIL): meadow grass never hides a token, so
// token_ghost.gdshader draws no line where a tuft is the nearest surface.
stencil_mode write, compare_always, 1;

#include "res://painter/shaders/painter_grass_mark_body.gdshaderinc"
