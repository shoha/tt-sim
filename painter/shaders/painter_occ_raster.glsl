#[compute]
#version 450

// Contact occlusion (PainterOcclusion) tile-binned RGBA16F rasterizer for Main-RD GPU occ_map.
// Mirrors ttocc::raster_disc / raster_box (native/core/occlusion_core.cpp) with ascending
// canonical mark ordering via shared-memory bitonic sort and 64-mark batched shared loads (4 KB).

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

const uint MAX_PER_TILE = 256u;
const uint BATCH_SIZE = 64u;
const int TILE_SIZE = 16;

struct GpuMark {
	vec4 m0; // shape (0=disc,1=box), channel, world_x, world_z
	vec4 m1; // yaw, hx, hz, reach_x (or disc radius)
	vec4 m2; // reach_y, corner (or disc weight), foot_x, foot_y
};

layout(set = 0, binding = 0, std430) readonly buffer MarksBuffer {
	GpuMark marks[];
};

layout(set = 0, binding = 1, std430) readonly buffer TileCountsBuffer {
	uint tile_counts[];
};

layout(set = 0, binding = 2, std430) readonly buffer TileIndicesBuffer {
	uint tile_indices[];
};

layout(set = 0, binding = 3, rgba16f) uniform writeonly image2D occ_img;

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

shared uint s_count;
shared uint s_indices[MAX_PER_TILE];
shared vec4 s_m0[BATCH_SIZE];
shared vec4 s_m1[BATCH_SIZE];
shared vec4 s_m2[BATCH_SIZE];

float occ_soft(float reach, float step_m) {
	return max(0.45 * reach, 0.5 * step_m);
}

float safe_smoothstep(float lo, float hi, float s) {
	if (lo >= hi) {
		return s < lo ? 0.0 : 1.0;
	}
	float t = clamp((s - lo) / (hi - lo), 0.0, 1.0);
	return t * t * (3.0 - 2.0 * t);
}

void main() {
	int wgx = int(gl_WorkGroupID.x);
	int wgy = int(gl_WorkGroupID.y);
	uint tile_id = uint(wgy * params.tiles_x + wgx);
	uint tid = gl_LocalInvocationID.y * 16u + gl_LocalInvocationID.x;

	if (tid == 0u) {
		s_count = min(tile_counts[tile_id], MAX_PER_TILE);
	}
	memoryBarrierShared();
	barrier();

	uint count = s_count;
	int ox = params.rect_x0 + wgx * TILE_SIZE + int(gl_LocalInvocationID.x);
	int oy = params.rect_y0 + wgy * TILE_SIZE + int(gl_LocalInvocationID.y);
	bool in_bounds = (ox < params.rect_x1 && oy < params.rect_y1);

	if (count == 0u) {
		if (in_bounds) {
			imageStore(occ_img, ivec2(ox, oy), vec4(0.0));
		}
		return;
	}

	uint base = tile_id * MAX_PER_TILE;
	s_indices[tid] = (tid < count) ? tile_indices[base + tid] : 0xFFFFFFFFu;
	memoryBarrierShared();
	barrier();

	// Sort mark indices in ascending canonical order (uniform loop bounds so every thread hits
	// every barrier).
	if (count > 1u) {
		uint n2 = 2u;
		while (n2 < count) {
			n2 <<= 1u;
		}
		for (uint k = 2u; k <= n2; k <<= 1u) {
			for (uint j = k >> 1u; j > 0u; j >>= 1u) {
				if (tid < n2) {
					uint ixj = tid ^ j;
					if (ixj > tid) {
						bool asc = (tid & k) == 0u;
						uint a = s_indices[tid];
						uint b = s_indices[ixj];
						if (asc ? (a > b) : (a < b)) {
							s_indices[tid] = b;
							s_indices[ixj] = a;
						}
					}
				}
				memoryBarrierShared();
				barrier();
			}
		}
	}

	float wx = params.origin_x + (float(ox) + 0.5) * params.step_m;
	float wz = params.origin_z + (float(oy) + 0.5) * params.step_m;
	vec4 acc = vec4(0.0);

	for (uint b0 = 0u; b0 < count; b0 += BATCH_SIZE) {
		uint bn = min(BATCH_SIZE, count - b0);
		if (tid < bn) {
			GpuMark gm = marks[s_indices[b0 + tid]];
			s_m0[tid] = gm.m0;
			s_m1[tid] = gm.m1;
			s_m2[tid] = gm.m2;
		}
		memoryBarrierShared();
		barrier();

		if (in_bounds) {
			for (uint k = 0u; k < bn; ++k) {
				vec4 m0 = s_m0[k];
				vec4 m1 = s_m1[k];
				vec4 m2 = s_m2[k];
				float dx = wx - m0.z;
				float dz = wz - m0.w;

				if (m0.x < 0.5) {
					int ch = int(m0.y);
					float r = m1.w;
					float band = occ_soft(r, params.step_m);
					float reach = r + band;
					float d2 = dx * dx + dz * dz;
					if (d2 >= reach * reach) {
						continue;
					}
					float full = max(r - band, 0.0);
					float cov = (d2 <= full * full)
							? 1.0
							: (1.0 - safe_smoothstep(r - band, reach, sqrt(d2)));
					float w = m2.y > 0.0 ? m2.y : 1.0;
					float v = cov * w;
					if (ch == 0) {
						acc.r = max(acc.r, v);
					} else if (ch == 1) {
						acc.g = max(acc.g, v);
					}
				} else {
					float yaw = m1.x;
					float hx = m1.y;
					float hz = m1.z;
					float rx = m1.w;
					float ry = m2.x;
					float r = clamp(m2.y, 0.0, min(hx, hz));
					float inner_x = hx - r;
					float inner_z = hz - r;
					float sx = occ_soft(rx, params.step_m);
					float sy = occ_soft(ry, params.step_m);
					float lo_x = rx - sx;
					float lo_y = ry - sy;
					float hi_x = rx < 0.0 ? -1.0e30 : (rx + sx);
					float hi_y = ry < 0.0 ? -1.0e30 : (ry + sy);
					float far_m = max(hi_x, hi_y);

					float cs = cos(yaw);
					float sn = sin(yaw);
					float lx = abs(dx * cs + dz * sn) - inner_x;
					float lz = abs(-dx * sn + dz * cs) - inner_z;
					float d = min(max(lx, lz), 0.0) - r;
					if (lx > 0.0 || lz > 0.0) {
						float qx = max(lx, 0.0);
						float qz = max(lz, 0.0);
						d += sqrt(qx * qx + qz * qz);
					}
					if (d >= far_m) {
						continue;
					}
					bool wrote = false;
					if (d < hi_x) {
						float v = (d <= lo_x) ? 1.0 : (1.0 - safe_smoothstep(lo_x, hi_x, d));
						if (v > acc.r) {
							acc.r = v;
							wrote = true;
						}
					}
					if (d < hi_y) {
						float v = (d <= lo_y) ? 1.0 : (1.0 - safe_smoothstep(lo_y, hi_y, d));
						if (v > acc.g) {
							acc.g = v;
							wrote = true;
						}
					}
					if (wrote && m2.w > 0.0) {
						acc.b = m2.z;
						acc.a = m2.w;
					}
				}
			}
		}
		memoryBarrierShared();
		barrier();
	}

	if (in_bounds) {
		imageStore(occ_img, ivec2(ox, oy), acc);
	}
}
