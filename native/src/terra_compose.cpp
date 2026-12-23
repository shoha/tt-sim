// Stage 1, compose, and stage 5d, paint (from spike terraform-s2-cpu): the stamp stages. Each
// primitive of the stage is applied by its kind's kernel (src/kinds/, terra_kinds.h), per sample in
// document order, so any rect gives the same bits. Compose sums the landform primitives and sculpt
// strokes into one height (every kernel is additive, writes a weight the smooth pass reads, or, as
// the terrace, reads the height composed so far); paint lays the coats. Positions are in the map
// document's centered frame (terra_core.h Grid). Stage 1b, smooth, is here too.
#include <cstring>

#include "terra_kinds.h"
#include "terra_stages.h"

namespace terra {

void stamp_rect(const std::vector<const Prim *> &prims, const std::vector<const KindDef *> &kinds,
		const std::vector<Rect> &bounds, const Grid &g, const Rect &r, const StampOut &out) {
	if (r.empty()) {
		return;
	}
	bool has_erode = false;
	for (size_t k = 0; k < prims.size(); k++) {
		if (kinds[k]->id == KIND_ERODE && !bounds[k].inter(r).empty()) {
			has_erode = true;
			break;
		}
	}
	if (!has_erode) {
		for (int j = r.y0; j < r.y1; j++) {
			int64_t o = out.idx(r.x0, j, g.w);
			size_t n = size_t(r.x1 - r.x0);
			for (float *a : { out.H, out.SW }) {
				if (a) {
					std::memset(a + o, 0, n * sizeof(float));
				}
			}
			if (out.HM) {
				std::memset(out.HM + o, 0, n);
			}
		}
		for (size_t k = 0; k < prims.size(); k++) {
			Rect b = bounds[k].inter(r);
			if (!b.empty()) {
				kinds[k]->apply(*prims[k], g, b, out);
			}
		}
		return;
	}

	// Backward pass: grow needed rects through every overlapping kind 23 (erode) halo so each
	// erosion window sees exact pre-erosion heights across TILE=128 seams without racing siblings.
	std::vector<Rect> need(prims.size());
	Rect active = r;
	for (int k = int(prims.size()) - 1; k >= 0; k--) {
		const size_t ku = size_t(k);
		need[ku] = bounds[ku].inter(active);
		if (kinds[ku]->id == KIND_ERODE && !need[ku].empty()) {
			active = active.unite(need[ku].grow(ERODE_HALO).clip(g.w, g.h));
		}
	}
	const Rect work_r = active;
	const bool use_local = (work_r.x0 < r.x0 || work_r.y0 < r.y0 || work_r.x1 > r.x1 || work_r.y1 > r.y1);
	if (!use_local) {
		for (int j = r.y0; j < r.y1; j++) {
			int64_t o = out.idx(r.x0, j, g.w);
			size_t n = size_t(r.x1 - r.x0);
			for (float *a : { out.H, out.SW }) {
				if (a) {
					std::memset(a + o, 0, n * sizeof(float));
				}
			}
			if (out.HM) {
				std::memset(out.HM + o, 0, n);
			}
		}
		for (size_t k = 0; k < prims.size(); k++) {
			if (!need[k].empty()) {
				kinds[k]->apply(*prims[k], g, need[k], out);
			}
		}
		return;
	}

	const int lw = work_r.x1 - work_r.x0;
	const int lh = work_r.y1 - work_r.y0;
	const size_t ln = size_t(lw) * size_t(lh);
	std::vector<float> loc_h(out.H ? ln : 0, 0.0f);
	std::vector<float> loc_sw(out.SW ? ln : 0, 0.0f);
	StampOut loc;
	loc.H = out.H ? loc_h.data() : nullptr;
	loc.SW = out.SW ? loc_sw.data() : nullptr;
	loc.pitch = lw;
	loc.rows = lh;
	loc.x0 = work_r.x0;
	loc.y0 = work_r.y0;
	for (size_t k = 0; k < prims.size(); k++) {
		if (!need[k].empty()) {
			kinds[k]->apply(*prims[k], g, need[k], loc);
		}
	}
	const size_t row_bytes = size_t(r.x1 - r.x0) * sizeof(float);
	for (int j = r.y0; j < r.y1; j++) {
		if (out.H) {
			std::memcpy(out.H + out.idx(r.x0, j, g.w), loc.H + loc.idx(r.x0, j, g.w), row_bytes);
		}
		if (out.SW) {
			std::memcpy(out.SW + out.idx(r.x0, j, g.w), loc.SW + loc.idx(r.x0, j, g.w), row_bytes);
		}
	}
}

// The smooth stage's model (card terraform-p2-sculpt-kinds; passes since card terraform-p3-smooth).
// HeightStroke smooths once per dab, moving each sample inside the brush toward the mean of a box
// (half width HeightBrush.smooth_kernel: 0.35 of the brush radius) by 1 - exp(-rate w s), from the
// heights the dabs before left: repeated, that is diffusion confined to the ground the brush swept,
// whose spread is the per-dab box variance times the exposure (the dabs' a are small, at most 0.13 a
// 30 fps frame). The stroke kind therefore sums exposure times its dab's box variance into SW (m^2 s),
// and the stage diffuses by SMOOTH_RATE SW in SMOOTH_PASSES passes: each pass moves a sample to the
// mean of a box of a pass's share of that variance, read from the pass before. One pass from the raw
// heights (the model before) could not follow it: a wide box over the raw heights reaches ground the
// brush never swept, so a held mound kept its crest and steep flanks (GAP-S1: 4.4 cm mean, 32 cm worst
// and 3 degrees steeper by the path than HeightStroke, test_terra_smooth_mound). The box half width
// is continuous: the means of the two whole widths around it are blended (a half width under one
// sample blends the sample with its 3 by 3 mean, so a light touch stays light). Box sums come from a
// summed-area table of each pass's heights in fixed point (int64, exact), so any rect gives the same
// bits: a rect's pass p is computed over the rect grown by the passes after it.
namespace {
// Fixed point of the summed-area table: 2^20 units a meter.
constexpr double SAT_UNIT = 1048576.0;
// HeightBrush.SMOOTH_KERNEL_FRACTION: the smoothing box's half width as a share of the brush radius.
constexpr double SMOOTH_KERNEL_FRACTION = 0.35;

// The continuous half width (samples) of a box of `var` m^2 at `step`: R (R + 1) / 3 step^2 = var.
double box_half(double var, double step) {
	return 0.5 * (std::sqrt(1.0 + 12.0 * var / (step * step)) - 1.0);
}
} // namespace

double smooth_box_var(double radius, double step) {
	double s = 2.0 * step;
	double k = std::max(1.0, double(std::lround(radius * SMOOTH_KERNEL_FRACTION / s)));
	return k * (k + 1.0) / 3.0 * s * s;
}

void smooth_passes(const Grid &g, const Rect &r, const float *Hraw, const float *SW, const ParFor &par, Rect &f,
		std::vector<float> &H) {
	// Rows [y0, y1) through `par`, in bands of SMOOTH_BAND rows a task.
	constexpr int SMOOTH_BAND = 16;
	auto rows = [&](int y0, int y1, const std::function<void(int)> &fn) {
		const int bands = (y1 - y0 + SMOOTH_BAND - 1) / SMOOTH_BAND;
		par(bands, [&](int k) {
			const int a = y0 + k * SMOOTH_BAND, b = std::min(y1, a + SMOOTH_BAND);
			for (int j = a; j < b; j++) {
				fn(j);
			}
		});
	};
	// The heights over everything the passes read, pass by pass in place (a pass reads the previous
	// one's heights through its summed-area table, built before it writes).
	f = r.grow(SMOOTH_R * SMOOTH_PASSES + 1).clip(g.w, g.h);
	const int fw = f.x1 - f.x0, fh = f.y1 - f.y0;
	H.resize(size_t(fw) * fh);
	rows(f.y0, f.y1, [&](int j) {
		std::memcpy(&H[size_t(j - f.y0) * fw], Hraw + int64_t(j) * g.w + f.x0, size_t(fw) * sizeof(float));
	});
	// The samples each pass must write, last pass first: the smooth-weighted samples of r for the
	// last, and for each pass before it those within a box (SMOOTH_R) of what the next one writes,
	// as bounds. A pass's other samples are never read again, and its table need only span its
	// bounds grown by a box: the sums are exact, so any table gives the same bits (card
	// terraform-p3-smooth round 2: a held Smooth's stage 2.1 -> 1.3 ms a frame over 25 tiles,
	// headless; the one-pass stage before was 0.4).
	Rect need[SMOOTH_PASSES];
	Rect want = r;
	for (int p = SMOOTH_PASSES - 1; p >= 0; p--) {
		// Each band's bounds, then their union.
		const int bands = std::max(0, (want.y1 - want.y0 + SMOOTH_BAND - 1) / SMOOTH_BAND);
		std::vector<Rect> found(static_cast<size_t>(bands));
		par(bands, [&](int k) {
			const int a = want.y0 + k * SMOOTH_BAND, z = std::min(want.y1, a + SMOOTH_BAND);
			Rect b;
			for (int j = a; j < z; j++) {
				const float *row = SW + int64_t(j) * g.w;
				for (int i = want.x0; i < want.x1; i++) {
					if (row[i] > 0.0f) {
						b = b.unite(Rect{ i, j, i + 1, j + 1 });
					}
				}
			}
			found[size_t(k)] = b;
		});
		Rect b;
		for (const Rect &q : found) {
			b = b.unite(q);
		}
		need[p] = b;
		want = b.empty() ? Rect() : b.grow(SMOOTH_R).clip(g.w, g.h);
	}
	std::vector<int64_t> S;
	for (int p = 0; p < SMOOTH_PASSES; p++) {
		Rect e = need[p];
		if (e.empty()) {
			continue;
		}
		Rect t = e.grow(SMOOTH_R + 1).clip(g.w, g.h);
		int tw = t.x1 - t.x0 + 1, th = t.y1 - t.y0 + 1;
		S.assign(size_t(tw) * th, 0);
		// Each row's running sums, then down each band of columns: exact integers, so the same table
		// as one sweep.
		rows(1, th, [&](int y) {
			int64_t run = 0;
			const float *row = &H[size_t(t.y0 + y - 1 - f.y0) * fw + (t.x0 - f.x0)];
			int64_t *out = &S[size_t(y) * tw];
			for (int x = 1; x < tw; x++) {
				run += std::llround(double(row[x - 1]) * SAT_UNIT);
				out[x] = run;
			}
		});
		constexpr int SAT_COLS = 64;
		par((tw + SAT_COLS - 1) / SAT_COLS, [&](int k) {
			const int a = k * SAT_COLS, b = std::min(tw, a + SAT_COLS);
			for (int y = 1; y < th; y++) {
				int64_t *out = &S[size_t(y) * tw];
				const int64_t *up = out - tw;
				for (int x = a; x < b; x++) {
					out[x] += up[x];
				}
			}
		});
		// The mean of the box of half widths (rx, rz) around (i, j), clipped to the grid.
		auto mean = [&](int i, int j, int rx, int rz) {
			int x0 = std::max(i - rx, 0), x1 = std::min(i + rx + 1, g.w);
			int z0 = std::max(j - rz, 0), z1 = std::min(j + rz + 1, g.h);
			x0 -= t.x0, x1 -= t.x0, z0 -= t.y0, z1 -= t.y0;
			int64_t s = S[size_t(z1) * tw + x1] - S[size_t(z0) * tw + x1] - S[size_t(z1) * tw + x0] + S[size_t(z0) * tw + x0];
			return double(s) / SAT_UNIT / double(int64_t(x1 - x0) * (z1 - z0));
		};
		rows(e.y0, e.y1, [&](int j) {
			for (int i = e.x0; i < e.x1; i++) {
				float sw = SW[int64_t(j) * g.w + i];
				if (sw <= 0.0f) {
					continue;
				}
				double var = SMOOTH_RATE * double(sw) / SMOOTH_PASSES;
				double hx = std::min(box_half(var, g.sx), double(SMOOTH_R - 1));
				double hz = std::min(box_half(var, g.sz), double(SMOOTH_R - 1));
				int rx = int(hx), rz = int(hz);
				double fx = hx - rx, fz = hz - rz;
				// Bilinear in the two half widths: the four whole boxes around the continuous one.
				double m = mean(i, j, rx, rz) * (1.0 - fx) * (1.0 - fz) + mean(i, j, rx + 1, rz) * fx * (1.0 - fz) +
						mean(i, j, rx, rz + 1) * (1.0 - fx) * fz + mean(i, j, rx + 1, rz + 1) * fx * fz;
				H[size_t(j - f.y0) * fw + (i - f.x0)] = float(m);
			}
		});
	}
}

} // namespace terra
