// Terrain hole polygon primitive (kind 20).
// Layout: [erase_flag, x0, z0, x1, z1, x2, z2, ...] in map-frame meters.
// erase_flag < 0.5 cuts a hole (HM = 1); erase_flag >= 0.5 restores solid ground (HM = 0) in
// document order. Pure C++, zero godot_cpp includes.
#include "../terra_hole_core.h"
#include "../terra_kinds.h"

namespace terra {

static bool hole_bounds(const Prim &p, double &x0, double &z0, double &x1, double &z1) {
	if (p.d.size() < 7) {
		return false;
	}
	int count = int((p.d.size() - 1) / 2);
	return hole_polygon_bounds(p.d.data() + 1, count, 0.25, x0, z0, x1, z1);
}

static void hole_apply(const Prim &p, const Grid &g, const Rect &r, const StampOut &out) {
	if (out.HM == nullptr || p.d.size() < 7) {
		return;
	}
	bool erase = p.d[0] >= 0.5f;
	int count = int((p.d.size() - 1) / 2);
	stamp_hole_polygon(p.d.data() + 1, count, erase, g, r, out.HM);
}

TERRA_KIND(20, "hole", STAGE_HOLES, 1, 2, hole_bounds, hole_apply);

} // namespace terra
