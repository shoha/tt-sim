#[compute]
#version 450

// PERF-6 spike: fused shade_gradient + shade_steep + shade_pack (R32F smooth + R32F raw ->
// RGBA16F SHD) matching native/src/terra_painted.cpp and GroundShadeField.
// Eliminates intermediate RGBA32F gradient/steepness textures by holding the 18x18 intermediate
// tile in shared memory (~8.2 KB per 16x16 workgroup).

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(set = 0, binding = 0, r32f) uniform readonly image2D smooth_img;
layout(set = 0, binding = 1, r32f) uniform readonly image2D raw_img;
layout(set = 0, binding = 2, rgba16f) uniform writeonly image2D shd_img;

layout(push_constant, std430) uniform Params {
	int width;
	int depth;
	int rect_x0;
	int rect_y0;
	int rect_x1;
	int rect_y1;
	float step_x;
	float step_z;
} params;

shared float s_smooth[20][20];
shared float s_raw[20][20];
shared vec4 s_gs[18][18]; // x=gx, y=gz, z=ny, w=steep

void main() {
	int tile_x0 = params.rect_x0 + int(gl_WorkGroupID.x) * 16;
	int tile_y0 = params.rect_y0 + int(gl_WorkGroupID.y) * 16;
	int xmax = params.width - 1;
	int zmax = params.depth - 1;
	uint tid = gl_LocalInvocationID.y * 16u + gl_LocalInvocationID.x;

	// Load 20x20 tiles of smooth and raw heights (halo 2 around the 16x16 output tile).
	for (uint idx = tid; idx < 400u; idx += 256u) {
		int ly = int(idx / 20u);
		int lx = int(idx % 20u);
		int gx = clamp(tile_x0 + lx - 2, 0, xmax);
		int gy = clamp(tile_y0 + ly - 2, 0, zmax);
		s_smooth[ly][lx] = imageLoad(smooth_img, ivec2(gx, gy)).r;
		s_raw[ly][lx] = imageLoad(raw_img, ivec2(gx, gy)).r;
	}
	barrier();

	// Compute 18x18 (gx, gz, ny, steep) intermediates (halo 1 around the 16x16 output tile).
	// Every entry actually read by shade_pack has un-clamped (ux, uy) within [0, xmax] x [0, zmax],
	// so its +/-1 neighbors map directly to +/-1 indices in s_smooth / s_raw with border clamping.
	for (uint idx = tid; idx < 324u; idx += 256u) {
		int ly = int(idx / 18u);
		int lx = int(idx % 18u);
		int ux = tile_x0 + lx - 1;
		int uy = tile_y0 + ly - 1;
		if (ux < 0 || ux > xmax || uy < 0 || uy > zmax) {
			s_gs[ly][lx] = vec4(0.0);
			continue;
		}
		int sx = lx + 1;
		int sy = ly + 1;
		int xa = max(ux - 1, 0);
		int xb = min(ux + 1, xmax);
		int za = max(uy - 1, 0);
		int zb = min(uy + 1, zmax);
		int sxa = sx - (ux - xa);
		int sxb = sx + (xb - ux);
		int sza = sy - (uy - za);
		int szb = sy + (zb - uy);

		float gx = (s_smooth[sy][sxb] - s_smooth[sy][sxa])
				/ (float(max(xb - xa, 1)) * params.step_x);
		float gz = (s_smooth[szb][sx] - s_smooth[sza][sx])
				/ (float(max(zb - za, 1)) * params.step_z);
		float ny = 1.0 / sqrt(1.0 + gx * gx + gz * gz);

		float c = s_raw[sy][sx];
		float dx = max(abs(s_raw[sy][sxb] - c), abs(c - s_raw[sy][sxa]));
		float dz = max(abs(s_raw[szb][sx] - c), abs(c - s_raw[sza][sx]));
		float sgx = dx / params.step_x;
		float sgz = dz / params.step_z;
		float steep = 1.0 - 1.0 / sqrt(1.0 + sgx * sgx + sgz * sgz);

		s_gs[ly][lx] = vec4(gx, gz, ny, steep);
	}
	barrier();

	// Pack 16x16 output texels: (gx, gz, convexity div, softened steepness).
	int tx = int(gl_LocalInvocationID.x);
	int ty = int(gl_LocalInvocationID.y);
	int ox = tile_x0 + tx;
	int oy = tile_y0 + ty;
	if (ox < params.rect_x1 && oy < params.rect_y1) {
		int xa = max(ox - 1, 0);
		int xb = min(ox + 1, xmax);
		int za = max(oy - 1, 0);
		int zb = min(oy + 1, zmax);

		int lxc = tx + 1;
		int lyc = ty + 1;
		int lxa = lxc - (ox - xa);
		int lxb = lxc + (xb - ox);
		int lza = lyc - (oy - za);
		int lzb = lyc + (zb - oy);

		vec4 ci = s_gs[lyc][lxc];
		vec4 cxa = s_gs[lyc][lxa];
		vec4 cxb = s_gs[lyc][lxb];
		vec4 cza = s_gs[lza][lxc];
		vec4 czb = s_gs[lzb][lxc];

		float div = (cxa.x * cxa.z - cxb.x * cxb.z)
				/ (float(max(xb - xa, 1)) * params.step_x);
		div += (cza.y * cza.z - czb.y * czb.z)
				/ (float(max(zb - za, 1)) * params.step_z);

		float soft = 4.0 * ci.w;
		soft += 2.0 * (cxa.w + cxb.w + cza.w + czb.w);
		soft += s_gs[lza][lxa].w + s_gs[lza][lxb].w + s_gs[lzb][lxa].w + s_gs[lzb][lxb].w;

		imageStore(shd_img, ivec2(ox, oy), vec4(ci.x, ci.y, div, soft * 0.0625));
	}
}
