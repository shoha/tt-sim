#[compute]
#version 450

// Contact occlusion (PainterOcclusion) 16x16 tile broadphase binner for Main-RD GPU occ_map.
// Mirrors ttocc::mark_span (native/core/occlusion_core.cpp) so each raster workgroup evaluates
// only marks whose footprint intersects its 16x16 texel tile inside the active rect.

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

const uint MAX_PER_TILE = 256u;
const int TILE_SIZE = 16;

struct GpuMark {
	vec4 m0; // shape (0=disc,1=box), channel, world_x, world_z
	vec4 m1; // yaw, hx, hz, reach_x (or disc radius)
	vec4 m2; // reach_y, corner (or disc weight), foot_x, foot_y
};

layout(set = 0, binding = 0, std430) readonly buffer MarksBuffer {
	GpuMark marks[];
};

layout(set = 0, binding = 1, std430) buffer TileCountsBuffer {
	uint tile_counts[]; // length = tiles_x * tiles_y + 1 (last element = overflow counter)
};

layout(set = 0, binding = 2, std430) writeonly buffer TileIndicesBuffer {
	uint tile_indices[]; // length = tiles_x * tiles_y * MAX_PER_TILE
};

layout(push_constant, std430) uniform Params {
	float origin_x;
	float origin_z;
	float step_m;
	uint mark_count;
	int size_x;
	int size_z;
	int rect_x0;
	int rect_y0;
	int rect_x1;
	int rect_y1;
	int tiles_x;
	int tiles_y;
} params;

float occ_soft(float reach, float step_m) {
	return max(0.45 * reach, 0.5 * step_m);
}

void main() {
	uint idx = gl_GlobalInvocationID.x;
	if (idx >= params.mark_count) {
		return;
	}

	GpuMark m = marks[idx];
	float x = m.m0.z;
	float z = m.m0.w;
	float ex = -1.0;
	float ez = -1.0;

	if (m.m0.x < 0.5) {
		if (!(m.m0.y >= 0.0 && m.m0.y < 2.0)) {
			return;
		}
		float r = m.m1.w;
		if (!(r >= 0.0)) {
			return;
		}
		float reach = r + occ_soft(r, params.step_m);
		ex = reach;
		ez = reach;
	} else {
		float hx = m.m1.y;
		float hz = m.m1.z;
		if (!(hx >= 0.0 && hz >= 0.0)) {
			return;
		}
		float rx = m.m1.w;
		float ry = m.m2.x;
		bool any_reach = false;
		float far_m = -1.0e30;
		if (rx >= 0.0) {
			far_m = rx + occ_soft(rx, params.step_m);
			any_reach = true;
		}
		if (ry >= 0.0) {
			far_m = max(far_m, ry + occ_soft(ry, params.step_m));
			any_reach = true;
		}
		if (!any_reach) {
			return;
		}
		float yaw = m.m1.x;
		float cs = abs(cos(yaw));
		float sn = abs(sin(yaw));
		ex = cs * hx + sn * hz + far_m;
		ez = sn * hx + cs * hz + far_m;
	}

	if (!(ex >= 0.0 && ez >= 0.0)) {
		return;
	}

	float inv = 1.0 / params.step_m;
	float fx0 = (x - ex - params.origin_x) * inv;
	float fx1 = (x + ex - params.origin_x) * inv;
	float fz0 = (z - ez - params.origin_z) * inv;
	float fz1 = (z + ez - params.origin_z) * inv;
	float max_fx = float(params.size_x - 1);
	float max_fz = float(params.size_z - 1);
	if (!(fx1 >= 0.0 && fx0 <= max_fx && fz1 >= 0.0 && fz0 <= max_fz)) {
		return;
	}

	int i0 = max(int(clamp(floor(fx0), 0.0, max_fx)), params.rect_x0);
	int i1 = min(int(clamp(floor(fx1), 0.0, max_fx)), params.rect_x1 - 1);
	int j0 = max(int(clamp(floor(fz0), 0.0, max_fz)), params.rect_y0);
	int j1 = min(int(clamp(floor(fz1), 0.0, max_fz)), params.rect_y1 - 1);
	if (i1 < i0 || j1 < j0) {
		return;
	}

	int tx0 = (i0 - params.rect_x0) / TILE_SIZE;
	int tx1 = (i1 - params.rect_x0) / TILE_SIZE;
	int ty0 = (j0 - params.rect_y0) / TILE_SIZE;
	int ty1 = (j1 - params.rect_y0) / TILE_SIZE;
	uint total_tiles = uint(params.tiles_x * params.tiles_y);

	for (int ty = ty0; ty <= ty1; ++ty) {
		for (int tx = tx0; tx <= tx1; ++tx) {
			uint tile_id = uint(ty * params.tiles_x + tx);
			uint slot = atomicAdd(tile_counts[tile_id], 1u);
			if (slot < MAX_PER_TILE) {
				tile_indices[tile_id * MAX_PER_TILE + slot] = idx;
			} else {
				atomicAdd(tile_counts[total_tiles], 1u);
			}
		}
	}
}
