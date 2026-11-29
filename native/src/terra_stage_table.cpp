// The stage table's region rules (see terra_stage_table.h): the one place a stage's region is made
// from its row, so the derive loop never names a halo.
#include "terra_stage_table.h"

namespace terra {

// A document-grid array's change is kept in derive samples, so it grows by the same halo.
static bool per_sample(int a) {
	return ARRAYS[a].kind == K_SAMPLES || ARRAYS[a].kind == K_DOC;
}

Dirty stage_read_change(const StageDef &s, const Dirty *changed, const Grid &g) {
	Dirty d;
	d.init(g);
	for (int a = 0; a < A_COUNT; a++) {
		if ((s.reads & bit(a)) && per_sample(a)) {
			d.merge(changed[a], g);
		}
	}
	return d;
}

Dirty stage_region(const StageDef &s, const Dirty *changed, const Dirty &own, const Grid &g) {
	Dirty d = stage_read_change(s, changed, g).dilate(s.halo > 0 ? s.halo : 0, g);
	for (int a = 0; a < A_COUNT; a++) {
		if ((s.reads & bit(a)) && !per_sample(a)) {
			d.merge(changed[a], g);
		}
	}
	d.merge(own, g);
	if (s.snap) {
		for (int t = 0; t < g.ntiles(); t++) {
			if (!d.t[t].empty()) {
				d.t[t] = g.tile_rect(t);
			}
		}
	}
	return d;
}

} // namespace terra
