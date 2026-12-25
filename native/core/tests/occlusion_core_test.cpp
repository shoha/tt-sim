// Standalone pure C++17 unit tests & performance benchmark for ttocc::occlusion_core.
// Built and executed under both -O2 and ASan+UBSan+libc++ hardening by native/core/build_and_test.sh.
#include "occlusion_core.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <random>
#include <vector>

namespace {

int failures = 0;

void check(bool cond, const char *msg) {
	if (!cond) {
		std::fprintf(stderr, "FAIL: %s\n", msg);
		++failures;
	}
}

void check_near(double a, double b, double tol, const char *msg) {
	if (std::abs(a - b) > tol || !std::isfinite(a)) {
		std::fprintf(stderr, "FAIL: %s (got %.6f, want %.6f, tol %.6f)\n", msg, a, b, tol);
		++failures;
	}
}

void push_disc(std::vector<float> &buf, int ch, float x, float z, float r, float weight = 1.0f) {
	float m[ttocc::MARK_STRIDE] = { 0.0f, static_cast<float>(ch), x, z, 0.0f, 0.0f, 0.0f, r, 0.0f, weight, 0.0f, 0.0f };
	buf.insert(buf.end(), m, m + ttocc::MARK_STRIDE);
}

void push_box(
		std::vector<float> &buf,
		float x,
		float z,
		float yaw,
		float hx,
		float hz,
		float rx,
		float ry,
		float corner,
		float fx = 0.0f,
		float fy = 0.0f) {
	float m[ttocc::MARK_STRIDE] = { 1.0f, 0.0f, x, z, yaw, hx, hz, rx, ry, corner, fx, fy };
	buf.insert(buf.end(), m, m + ttocc::MARK_STRIDE);
}

float at(const std::vector<float> &data, int32_t sx, double ox, double oz, double step, double x, double z, int ch) {
	const int32_t i = static_cast<int32_t>((x - ox) / step);
	const int32_t j = static_cast<int32_t>((z - oz) / step);
	return data[static_cast<size_t>((j * sx + i) * ttocc::CHANNELS + ch)];
}

void test_cover_and_half_conversion() {
	check_near(ttocc::cover(0.0, 1.0, 0.25), 1.0, 1e-6, "cover(0) == 1");
	check_near(ttocc::cover(1.0, 1.0, 0.25), 0.5, 1e-6, "cover(reach) == 0.5");
	check_near(ttocc::cover(1.6, 1.0, 0.25), 0.0, 1e-6, "cover(far) == 0");

	const float samples[] = { 0.0f, -0.0f, 0.25f, 0.5f, 0.62f, 1.0f, 3.75f, 128.5f, -4.25f };
	for (float v : samples) {
		const uint16_t h = ttocc::float_to_half(v);
		const float back = ttocc::half_to_float(h);
		check_near(back, v, std::max(1e-3, std::abs(v) * 1e-3), "float_to_half round-trip");
	}
	check(ttocc::float_to_half(std::numeric_limits<float>::quiet_NaN()) == 0u, "NaN maps to 0");
	check_near(ttocc::half_to_float(ttocc::float_to_half(1.0e9f)), 65504.0, 1e-3, "overflow clamps");
	check_near(ttocc::half_to_float(ttocc::float_to_half(-1.0e9f)), -65504.0, 1e-3, "neg overflow clamps");
}

void test_disc_box_and_partial_exactness() {
	std::mt19937 rng(7);
	std::uniform_real_distribution<float> pos(-3.5f, 3.5f);
	std::uniform_real_distribution<float> rad(0.2f, 1.2f);
	std::uniform_real_distribution<float> hdist(0.1f, 0.6f);
	std::uniform_real_distribution<float> yaw_d(0.0f, 6.2831853f);

	std::vector<float> marks;
	for (int k = 0; k < 40; ++k) {
		const float x = pos(rng);
		const float z = pos(rng);
		if (k % 3 == 0) {
			push_disc(marks, k % 2, x, z, rad(rng), 0.85f);
		} else {
			const float hx = hdist(rng);
			const float hz = hdist(rng);
			const float corner = std::min(hx, hz);
			const float seam = std::min(0.22f, 0.5f * corner);
			const float pool = std::min(0.45f + 0.35f * std::sqrt(hx * hx + hz * hz), corner);
			push_box(marks, x, z, yaw_d(rng), hx, hz, pool, seam, corner, 2.0f, 1.5f);
		}
	}

	ttocc::BakeInput in;
	in.origin_x = -12.0;
	in.origin_z = -12.0;
	in.size_x = 96;
	in.size_z = 96;
	in.texel_m = 0.25;
	in.new_marks = marks.data();
	in.new_mark_count = 40;
	in.pack_rgbah = true;

	std::vector<float> field;
	const ttocc::BakeOutput first = ttocc::bake_occlusion(in, field);
	check(first.whole, "first bake is whole");
	check(first.texels_written == 96 * 96, "first bake writes all texels");
	check(first.rgbah.size() == 96u * 96u * 4u, "first bake packs RGBAH");

	// Exact no-op with reversed mark order.
	std::vector<float> reversed;
	for (int k = 39; k >= 0; --k) {
		reversed.insert(reversed.end(), marks.begin() + k * ttocc::MARK_STRIDE, marks.begin() + (k + 1) * ttocc::MARK_STRIDE);
	}
	ttocc::BakeInput noop = in;
	noop.prev_origin_x = in.origin_x;
	noop.prev_origin_z = in.origin_z;
	noop.prev_size_x = in.size_x;
	noop.prev_size_z = in.size_z;
	noop.prev_texel_m = in.texel_m;
	noop.prev_marks = first.sorted_marks.data();
	noop.prev_mark_count = static_cast<int32_t>(first.sorted_marks.size() / ttocc::MARK_STRIDE);
	noop.new_marks = reversed.data();
	noop.new_mark_count = 40;
	const ttocc::BakeOutput noop_out = ttocc::bake_occlusion(noop, field);
	check(noop_out.texels_written == 0, "order-independent no-op rewrites 0 texels");
	check(noop_out.rgbah.empty(), "no-op skips RGBAH repack");

	// Partial edit: move one mark, remove one, add one -> must match whole bake bit-for-bit!
	std::vector<float> edited = marks;
	edited[5 * ttocc::MARK_STRIDE + 2] += 0.6f;
	edited.erase(edited.begin() + 20 * ttocc::MARK_STRIDE, edited.begin() + 21 * ttocc::MARK_STRIDE);
	push_box(edited, 1.0f, -2.0f, 0.4f, 0.3f, 0.2f, 0.2f, 0.1f, 0.2f);

	ttocc::BakeInput inc = noop;
	inc.new_marks = edited.data();
	inc.new_mark_count = static_cast<int32_t>(edited.size() / ttocc::MARK_STRIDE);
	const ttocc::BakeOutput inc_out = ttocc::bake_occlusion(inc, field);
	check(!inc_out.whole, "small diff uses partial dirty rects");
	check(inc_out.texels_written > 0 && inc_out.texels_written < (96 * 96) / 3, "partial texels bounded");

	ttocc::BakeInput whole_in = in;
	whole_in.new_marks = edited.data();
	whole_in.new_mark_count = inc.new_mark_count;
	std::vector<float> whole_field;
	const ttocc::BakeOutput whole_out = ttocc::bake_occlusion(whole_in, whole_field);
	check(field == whole_field, "partial bake equals whole bake bit-for-bit");
	check(inc_out.rgbah == whole_out.rgbah, "partial RGBAH equals whole RGBAH bit-for-bit");

	// Verify disc center coverage & channel isolation.
	std::vector<float> single;
	push_disc(single, 0, 0.0f, 0.0f, 1.0f, 0.62f);
	ttocc::BakeInput sin{};
	sin.origin_x = -4.0;
	sin.origin_z = -4.0;
	sin.size_x = 32;
	sin.size_z = 32;
	sin.texel_m = 0.25;
	sin.new_marks = single.data();
	sin.new_mark_count = 1;
	std::vector<float> sfield;
	ttocc::bake_occlusion(sin, sfield);
	check_near(at(sfield, 32, -4.0, -4.0, 0.25, 0.25, 0.25, 0), 0.62, 1e-5, "weighted disc center");
	check_near(at(sfield, 32, -4.0, -4.0, 0.25, 0.25, 0.25, 1), 0.0, 1e-6, "other channel untouched");
}

void test_hostile_inputs() {
	std::vector<float> bad;
	const float nan_v = std::numeric_limits<float>::quiet_NaN();
	const float inf_v = std::numeric_limits<float>::infinity();
	push_disc(bad, 0, nan_v, 0.0f, 1.0f);
	push_disc(bad, 0, inf_v, 0.0f, 1.0f);
	push_disc(bad, 99, 0.0f, 0.0f, -5.0f);
	push_box(bad, 1.0e20f, -1.0e20f, 0.0f, 1.0e15f, 1.0e15f, 1.0f, 1.0f, 0.5f);
	push_box(bad, 0.0f, 0.0f, 0.0f, 1.0f, 1.0f, -1.0f, -1.0f, 0.0f);
	// Hostile huge float channel (would trigger UBSan float-cast-overflow without guard).
	const float huge_ch_pos[ttocc::MARK_STRIDE] = { 0.0f, 1.0e20f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f, 1.0f, 0.0f, 0.0f };
	const float huge_ch_neg[ttocc::MARK_STRIDE] = { 0.0f, -1.0e20f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f, 1.0f, 0.0f, 0.0f };
	bad.insert(bad.end(), huge_ch_pos, huge_ch_pos + ttocc::MARK_STRIDE);
	bad.insert(bad.end(), huge_ch_neg, huge_ch_neg + ttocc::MARK_STRIDE);

	ttocc::BakeInput in{};
	in.origin_x = -16.0;
	in.origin_z = -16.0;
	in.size_x = 64;
	in.size_z = 64;
	in.texel_m = 0.5;
	in.new_marks = bad.data();
	in.new_mark_count = static_cast<int32_t>(bad.size() / ttocc::MARK_STRIDE);
	in.pack_rgbah = true;
	std::vector<float> field;
	const ttocc::BakeOutput out = ttocc::bake_occlusion(in, field);
	check(out.texels_written == 64 * 64, "hostile inputs do not crash or overflow");
	for (float v : field) {
		check(std::isfinite(v), "output field stays finite");
	}

	// Negative broadphase slots m.v[5]/m.v[6] on a disc must not cause partial update to skip it.
	std::vector<float> neg_slot_marks;
	const float neg_disc[ttocc::MARK_STRIDE] = { 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, -10.0f, -10.0f, 2.0f, 0.0f, 1.0f, 0.0f, 0.0f };
	neg_slot_marks.insert(neg_slot_marks.end(), neg_disc, neg_disc + ttocc::MARK_STRIDE);
	push_disc(neg_slot_marks, 1, 1.0f, 0.0f, 1.0f, 1.0f);
	ttocc::BakeInput ns_in = in;
	ns_in.new_marks = neg_slot_marks.data();
	ns_in.new_mark_count = 2;
	std::vector<float> ns_field;
	const ttocc::BakeOutput ns_first = ttocc::bake_occlusion(ns_in, ns_field);
	// Move the second disc slightly to trigger a partial dirty-rect pass overlapping the first disc.
	std::vector<float> neg_slot_edited = neg_slot_marks;
	neg_slot_edited[ttocc::MARK_STRIDE + 2] = 1.5f;
	ttocc::BakeInput ns_inc = ns_in;
	ns_inc.prev_origin_x = ns_in.origin_x;
	ns_inc.prev_origin_z = ns_in.origin_z;
	ns_inc.prev_size_x = ns_in.size_x;
	ns_inc.prev_size_z = ns_in.size_z;
	ns_inc.prev_texel_m = ns_in.texel_m;
	ns_inc.prev_marks = ns_first.sorted_marks.data();
	ns_inc.prev_mark_count = 2;
	ns_inc.new_marks = neg_slot_edited.data();
	ns_inc.new_mark_count = 2;
	ttocc::bake_occlusion(ns_inc, ns_field);
	std::vector<float> ns_whole_field;
	ttocc::BakeInput ns_whole = ns_in;
	ns_whole.new_marks = neg_slot_edited.data();
	ns_whole.new_mark_count = 2;
	ttocc::bake_occlusion(ns_whole, ns_whole_field);
	check(ns_field == ns_whole_field, "negative v[5]/v[6] on disc keeps partial == whole bit-exact");

	// Zero / invalid grid sizes rejected cleanly.
	ttocc::BakeInput empty{};
	empty.size_x = 0;
	empty.size_z = 64;
	std::vector<float> ef;
	check(ttocc::bake_occlusion(empty, ef).texels_written == 0, "0-width rejected");
}

void test_512m_performance() {
	std::mt19937 rng(42);
	std::uniform_real_distribution<float> pos(-240.0f, 240.0f);
	std::uniform_real_distribution<float> drad(1.5f, 3.8f);
	std::uniform_real_distribution<float> hdist(0.5f, 3.0f);
	std::uniform_real_distribution<float> yaw_d(0.0f, 6.2831853f);

	std::vector<float> marks;
	marks.reserve(2000u * ttocc::MARK_STRIDE);
	for (int k = 0; k < 2000; ++k) {
		const float x = pos(rng);
		const float z = pos(rng);
		if (k % 3 == 0) {
			push_disc(marks, 0, x, z, drad(rng), 0.62f);
		} else {
			push_box(marks, x, z, yaw_d(rng), hdist(rng), hdist(rng), 1.2f, 0.45f, 0.35f);
		}
	}

	ttocc::BakeInput in{};
	in.origin_x = -264.0;
	in.origin_z = -264.0;
	in.size_x = 1024;
	in.size_z = 1024;
	in.texel_m = 528.0 / 1024.0;
	in.new_marks = marks.data();
	in.new_mark_count = 2000;
	in.pack_rgbah = true;

	std::vector<float> field;
	auto t0 = std::chrono::steady_clock::now();
	const ttocc::BakeOutput out = ttocc::bake_occlusion(in, field);
	auto t1 = std::chrono::steady_clock::now();
	const double full_ms = std::chrono::duration<double, std::milli>(t1 - t0).count();

	// Incremental 1-mark edit on 1024x1024.
	marks[0 * ttocc::MARK_STRIDE + 2] += 1.0f;
	ttocc::BakeInput inc = in;
	inc.prev_origin_x = in.origin_x;
	inc.prev_origin_z = in.origin_z;
	inc.prev_size_x = in.size_x;
	inc.prev_size_z = in.size_z;
	inc.prev_texel_m = in.texel_m;
	inc.prev_marks = out.sorted_marks.data();
	inc.prev_mark_count = 2000;
	inc.new_marks = marks.data();
	auto t2 = std::chrono::steady_clock::now();
	const ttocc::BakeOutput inc_out = ttocc::bake_occlusion(inc, field);
	auto t3 = std::chrono::steady_clock::now();
	const double inc_ms = std::chrono::duration<double, std::milli>(t3 - t2).count();

	std::printf(
			"occlusion_core 512m 1024x1024 (2000 marks): full+rgbah=%.3f ms (texels=%lld), partial_1mark=%.3f ms (texels=%lld)\n",
			full_ms,
			static_cast<long long>(out.texels_written),
			inc_ms,
			static_cast<long long>(inc_out.texels_written));
	check(out.texels_written == 1024 * 1024, "512m full wrote all texels");
	check(inc_out.texels_written > 0 && inc_out.texels_written < 10000, "512m partial 1-mark small");
}

} // namespace

int main() {
	test_cover_and_half_conversion();
	test_disc_box_and_partial_exactness();
	test_hostile_inputs();
	test_512m_performance();
	if (failures > 0) {
		std::fprintf(stderr, "occlusion_core_test: %d FAILED\n", failures);
		return 1;
	}
	std::printf("occlusion_core_test: ALL PASSED\n");
	return 0;
}
