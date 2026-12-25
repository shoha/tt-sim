#[compute]
#version 450

// PERF-6 spike: separable [1 4 6 4 1] / 16 binomial blur pass (R32F -> R32F) matching
// terra::blur_rect (native/src/terra_painted.cpp) and GroundShadeField._blur().
// A single 16x16 workgroup loads a 20x20 clamped input tile into shared memory, runs the
// horizontal 5-tap pass into a 20x16 intermediate tile, then runs the vertical 5-tap pass
// and writes the 16x16 output region clipped to [rect_x0, rect_x1) x [rect_y0, rect_y1).

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(set = 0, binding = 0, r32f) uniform readonly image2D src_img;
layout(set = 0, binding = 1, r32f) uniform writeonly image2D dst_img;

layout(push_constant, std430) uniform Params {
	int width;
	int depth;
	int rect_x0;
	int rect_y0;
	int rect_x1;
	int rect_y1;
	int pad0;
	int pad1;
} params;

shared float s_raw[20][20];
shared float s_horiz[20][16];

void main() {
	int tile_x0 = params.rect_x0 + int(gl_WorkGroupID.x) * 16;
	int tile_y0 = params.rect_y0 + int(gl_WorkGroupID.y) * 16;
	int xmax = params.width - 1;
	int zmax = params.depth - 1;
	uint tid = gl_LocalInvocationID.y * 16u + gl_LocalInvocationID.x;

	// Load 20x20 clamped source samples (2-texel halo on all four sides).
	for (uint idx = tid; idx < 400u; idx += 256u) {
		int ly = int(idx / 20u);
		int lx = int(idx % 20u);
		int gx = clamp(tile_x0 + lx - 2, 0, xmax);
		int gy = clamp(tile_y0 + ly - 2, 0, zmax);
		s_raw[ly][lx] = imageLoad(src_img, ivec2(gx, gy)).r;
	}
	barrier();

	// Horizontal [1 4 6 4 1] / 16 pass over 20 rows x 16 output columns.
	for (uint idx = tid; idx < 320u; idx += 256u) {
		int ly = int(idx / 16u);
		int lx = int(idx % 16u);
		int cx = lx + 2;
		float a = s_raw[ly][cx - 2] + s_raw[ly][cx + 2];
		float b = s_raw[ly][cx - 1] + s_raw[ly][cx + 1];
		s_horiz[ly][lx] = (a + 4.0 * b + 6.0 * s_raw[ly][cx]) * 0.0625;
	}
	barrier();

	// Vertical [1 4 6 4 1] / 16 pass over 16x16 output texels.
	int tx = int(gl_LocalInvocationID.x);
	int ty = int(gl_LocalInvocationID.y);
	int ox = tile_x0 + tx;
	int oy = tile_y0 + ty;
	if (ox < params.rect_x1 && oy < params.rect_y1) {
		int cy = ty + 2;
		float a = s_horiz[cy - 2][tx] + s_horiz[cy + 2][tx];
		float b = s_horiz[cy - 1][tx] + s_horiz[cy + 1][tx];
		float val = (a + 4.0 * b + 6.0 * s_horiz[cy][tx]) * 0.0625;
		imageStore(dst_img, ivec2(ox, oy), vec4(val, 0.0, 0.0, 0.0));
	}
}
