# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/filter/blur.rs (inline tests).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import nan
from std.testing import TestSuite, assert_equal, assert_true

from rune_svg.blit.pixmap import Pixmap, Rgba, mul255, premul_rgba, BM_NORMAL
from rune_svg.filter.blur import (
    box_diameter,
    box_pass_h,
    box_pass_v,
    box_pass_v_col,
    box_radii,
    box_recip,
    div_round_box,
    drop_shadow,
    gaussian_blur,
    gaussian_blur_owned,
    try_acquire_row_acc,
    try_alloc_capacity,
    try_alloc_row_acc,
)
from rune_svg.limits import CompileBudget


def assert_bytes(left: List[UInt8], right: List[UInt8]) raises:
    assert_equal(len(left), len(right))
    for i in range(len(left)):
        assert_equal(left[i], right[i])


def bytes4(a: Int, b: Int, c: Int, d: Int) -> List[UInt8]:
    var v = List[UInt8]()
    v.append(UInt8(a))
    v.append(UInt8(b))
    v.append(UInt8(c))
    v.append(UInt8(d))
    return v^


def sig(a: Float64, b: Float64) -> Tuple[Float32, Float32]:
    return (Float32(a), Float32(b))


def make_pm(w: Int, h: Int, var data: List[UInt8]) raises -> Pixmap:
    var opt = Pixmap.from_premul_vec(UInt32(w), UInt32(h), data^)
    if not opt:
        raise Error("bad pixmap")
    return opt.take()


def next_u64(mut state: UInt64) -> UInt64:
    var x = state
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    state = x
    return x


def next_u8(mut state: UInt64) -> UInt8:
    return UInt8((next_u64(state) >> 24) & 0xFF)


def make_pattern(w: Int, h: Int, seed: UInt64) -> List[UInt8]:
    var state = seed | 1
    var out = List[UInt8](capacity=w * h * 4)
    for _ in range(w * h * 4):
        out.append(next_u8(state))
    return out^


def fill_all(mut v: List[UInt8], value: UInt8):
    for i in range(len(v)):
        v[i] = value


def ref_box_pass_h(
    src: List[UInt8], mut dst: List[UInt8], w: Int, h: Int, left: Int, right: Int
):
    var k = left + right + 1
    var half_k = k // 2
    for y in range(h):
        var row = y * w * 4
        var sum = List[Int](length=4, fill=0)
        for dx in range(-left, right + 1):
            if dx >= 0 and dx < w:
                var idx = row + dx * 4
                for c in range(4):
                    sum[c] += Int(src[idx + c])
        for x in range(w):
            var out_idx = row + x * 4
            for c in range(4):
                dst[out_idx + c] = UInt8(min((sum[c] + half_k) // k, 255))
            var remove_x = x - left
            if remove_x >= 0 and remove_x < w:
                var idx = row + remove_x * 4
                for c in range(4):
                    sum[c] -= Int(src[idx + c])
            var add_x = x + right + 1
            if add_x >= 0 and add_x < w:
                var idx = row + add_x * 4
                for c in range(4):
                    sum[c] += Int(src[idx + c])


def ref_box_pass_v(
    src: List[UInt8], mut dst: List[UInt8], w: Int, h: Int, top: Int, bottom: Int
):
    var k = top + bottom + 1
    var half_k = k // 2
    var stride = w * 4
    for x in range(w):
        var col = x * 4
        var sum = List[Int](length=4, fill=0)
        for dy in range(-top, bottom + 1):
            if dy >= 0 and dy < h:
                var idx = dy * stride + col
                for c in range(4):
                    sum[c] += Int(src[idx + c])
        for y in range(h):
            var out_idx = y * stride + col
            for c in range(4):
                dst[out_idx + c] = UInt8(min((sum[c] + half_k) // k, 255))
            var remove_y = y - top
            if remove_y >= 0 and remove_y < h:
                var idx = remove_y * stride + col
                for c in range(4):
                    sum[c] -= Int(src[idx + c])
            var add_y = y + bottom + 1
            if add_y >= 0 and add_y < h:
                var idx = add_y * stride + col
                for c in range(4):
                    sum[c] += Int(src[idx + c])


def ref_gaussian_blur(
    src: List[UInt8], w: Int, h: Int, std_x: Float32, std_y: Float32
) -> List[UInt8]:
    var buf = src.copy()
    var tmp = List[UInt8](length=len(src), fill=0)
    if std_x > 0.0 and w > 1:
        var d = min(box_diameter(std_x), w * 2)
        if d > 1:
            var r = box_radii(d)
            ref_box_pass_h(buf, tmp, w, h, r[0], r[1])
            ref_box_pass_h(tmp, buf, w, h, r[2], r[3])
            ref_box_pass_h(buf, tmp, w, h, r[4], r[5])
            buf = tmp.copy()
    if std_y > 0.0 and h > 1:
        var d = min(box_diameter(std_y), h * 2)
        if d > 1:
            var r = box_radii(d)
            ref_box_pass_v(buf, tmp, w, h, r[0], r[1])
            ref_box_pass_v(tmp, buf, w, h, r[2], r[3])
            ref_box_pass_v(buf, tmp, w, h, r[4], r[5])
            buf = tmp.copy()
    return buf^


def test_box_recip_is_exact_across_all_kernels_and_sums() raises:
    assert_equal(box_diameter(Float32(3.0e38)), 512)
    var r0 = box_radii(0)
    assert_equal(r0[0], 0)
    var r1 = box_radii(1)
    assert_equal(r1[0], 0)
    var r2 = box_radii(2)
    assert_equal(r2[0], 1)
    assert_equal(r2[1], 0)
    assert_equal(r2[2], 0)
    assert_equal(r2[3], 1)
    var r3 = box_radii(3)
    assert_equal(r3[0], 1)
    assert_equal(r3[1], 1)
    var r4 = box_radii(4)
    assert_equal(r4[0], 2)
    assert_equal(r4[1], 1)
    assert_equal(r4[2], 1)
    assert_equal(r4[3], 2)
    var r5 = box_radii(5)
    assert_equal(r5[0], 2)
    assert_equal(r5[1], 2)
    var r512 = box_radii(512)
    assert_equal(r512[0], 256)
    assert_equal(r512[1], 255)
    assert_equal(r512[2], 255)
    assert_equal(r512[3], 256)
    assert_equal(r512[4], 256)
    assert_equal(r512[5], 256)
    assert_equal(r512[4] + r512[5] + 1, 513)

    for k in range(1, 514):
        var recip = box_recip(k)
        var half_k = k // 2
        var max_v = k * 255 + half_k
        var q = 0
        var rem = 0
        for v in range(max_v + 1):
            assert_equal((v * recip) >> 32, q)
            rem += 1
            if rem == k:
                rem = 0
                q += 1
        var sums: List[Int] = [0, k - half_k - 1, k - half_k, k * 255 - 1, k * 255]
        for sum in sums:
            assert_equal(Int(div_round_box(sum, half_k, recip)), min((sum + half_k) // k, 255))


def test_box_passes_and_allocators_match_reference_and_guard_bounds() raises:
    assert_equal(len(try_alloc_capacity(0)), 0)
    # Layout rule: the Rust Vec::capacity() check becomes a value check (the list is empty).
    assert_equal(len(try_alloc_capacity(16)), 0)
    var raised = False
    try:
        _ = try_alloc_capacity(-1)
    except:
        raised = True
    assert_true(raised)
    assert_equal(len(try_alloc_row_acc(0)), 0)
    assert_equal(len(try_alloc_row_acc(4)), 16)
    raised = False
    try:
        _ = try_alloc_row_acc(0x7FFF_FFFF_FFFF_FFFF // 4)
    except:
        raised = True
    assert_true(raised)
    raised = False
    try:
        _ = try_alloc_row_acc(0x7FFF_FFFF_FFFF_FFFF // 16 + 1)
    except:
        raised = True
    assert_true(raised)
    raised = False
    try:
        _ = try_alloc_row_acc(-1)
    except:
        raised = True
    assert_true(raised)

    var shapes: List[Tuple[Int, Int]] = [(0, 0), (0, 4), (4, 0)]
    for shape in shapes:
        var w = shape[0]
        var h = shape[1]
        var empty = List[UInt8]()
        var dst = List[UInt8](length=12, fill=0xAA)
        assert_equal(box_pass_h(empty, dst, w, h, (0, 0), (0, h))[0], 0)
        assert_equal(len(dst), 0)
        var dst_v = List[UInt8](length=12, fill=0xAA)
        var acc = List[Int](length=w * 4, fill=99)
        assert_equal(box_pass_v(empty, dst_v, acc, w, h, (0, 0), (0, h))[0], 0)
        assert_equal(len(dst_v), 0)
        var dst_col = List[UInt8](length=12, fill=0xAA)
        assert_equal(box_pass_v_col(empty, dst_col, w, h, (0, 0), (0, h))[0], 0)
        assert_equal(len(dst_col), 0)

    for w in range(1, 13):
        var acc = List[Int](length=w * 4, fill=0)
        for h in range(1, 13):
            var src = make_pattern(w, h, UInt64(w * 131 + h * 17))
            var ref_dst = List[UInt8](length=len(src), fill=0)
            var diameters: List[Int] = [0, 1, 2, 3, 4, 5, 12, 13, 20]
            for d in diameters:
                var r = box_radii(d)
                var pairs: List[Tuple[Int, Int]] = [(r[0], r[1]), (r[2], r[3]), (r[4], r[5])]
                for pair in pairs:
                    var lo = pair[0]
                    var hi = pair[1]
                    var dst_h = List[UInt8]()
                    dst_h.append(0xAA)
                    dst_h.append(0xBB)
                    dst_h.append(0xCC)
                    fill_all(ref_dst, 0x55)
                    _ = box_pass_h(src, dst_h, w, h, (lo, hi), (0, h))
                    ref_box_pass_h(src, ref_dst, w, h, lo, hi)
                    assert_bytes(dst_h, ref_dst)

                    var dst_v = List[UInt8]()
                    dst_v.append(0xDD)
                    dst_v.append(0xEE)
                    for i in range(len(acc)):
                        acc[i] = 3735928559
                    fill_all(ref_dst, 0x55)
                    _ = box_pass_v(src, dst_v, acc, w, h, (lo, hi), (0, h))
                    ref_box_pass_v(src, ref_dst, w, h, lo, hi)
                    assert_bytes(dst_v, ref_dst)

                    fill_all(dst_v, 0xCC)
                    dst_v.append(0xEE)
                    _ = box_pass_v_col(src, dst_v, w, h, (lo, hi), (0, h))
                    assert_bytes(dst_v, ref_dst)


def test_gaussian_blur_matches_reference_for_asymmetric_sigmas() raises:
    var budget = CompileBudget.root()
    var sigmas: List[Tuple[Float32, Float32]] = [
        sig(0.0, 0.0),
        sig(0.0, 1.5),
        sig(1.5, 0.0),
        sig(0.5, 2.0),
        sig(1.0, 1.0),
        sig(1.2, 3.7),
        sig(4.0, 0.8),
        sig(10.0, 2.5),
    ]
    for w in range(1, 13):
        for h in range(1, 13):
            var raw = make_pattern(w, h, UInt64(w * 997 + h * 31))
            var pm = make_pm(w, h, raw.copy())
            var plane = UInt64(len(raw))
            for sig in sigmas:
                var sx = sig[0]
                var sy = sig[1]
                var expected = ref_gaussian_blur(raw, w, h, sx, sy)
                var actual = gaussian_blur(pm, sx, sy, budget)
                assert_bytes(actual.data, expected)
                assert_equal(budget.live_alloc_bytes, plane)
                budget.release_bytes(plane)
                assert_equal(budget.live_alloc_bytes, UInt64(0))
                budget.alloc_bytes_used = 0
                budget.peak_alloc_bytes = 0


def test_gaussian_blur_charges_row_acc_and_falls_back_under_tight_budget() raises:
    var overflow_budget = CompileBudget.root()
    assert_true(not try_acquire_row_acc(-1, overflow_budget)[0])
    assert_true(not try_acquire_row_acc(0x7FFF_FFFF_FFFF_FFFF // 16 + 1, overflow_budget)[0])
    assert_equal(overflow_budget.live_alloc_bytes, UInt64(0))
    assert_equal(overflow_budget.peak_alloc_bytes, UInt64(0))
    assert_equal(overflow_budget.alloc_bytes_used, UInt64(0))

    var shapes: List[Tuple[Int, Int]] = [(1, 8), (4, 4), (7, 5), (12, 2)]
    var sigmas: List[Tuple[Float32, Float32]] = [sig(0.0, 2.5), sig(1.8, 2.5), sig(2.2, 0.0)]
    for shape in shapes:
        var w = shape[0]
        var h = shape[1]
        var raw = make_pattern(w, h, UInt64(w * 53 + h * 29))
        var pm = make_pm(w, h, raw.copy())
        var plane = UInt64(len(raw))
        var acc_bytes = UInt64(w * 16)
        for sig in sigmas:
            var sx = sig[0]
            var sy = sig[1]
            var expected = ref_gaussian_blur(raw, w, h, sx, sy)

            # Generous budget: the row-major vertical pass charges and releases acc_bytes when h >= 4.
            var generous = CompileBudget.root()
            var fast = gaussian_blur(pm, sx, sy, generous)
            assert_bytes(fast.data, expected)
            var want_extra = acc_bytes if (sy > 0.0 and h >= 4) else UInt64(0)
            assert_equal(generous.live_alloc_bytes, plane)
            assert_equal(generous.peak_alloc_bytes, plane * 2 + want_extra)
            assert_equal(generous.alloc_bytes_used, plane * 2 + want_extra)
            generous.release_bytes(plane)
            assert_equal(generous.live_alloc_bytes, UInt64(0))

            # Tight live cap (2 * plane): falls back to the zero-extra-scratch column-major pass.
            var tight_live = CompileBudget.root()
            tight_live.max_alloc_bytes = plane * 2
            var fallback_live = gaussian_blur(pm, sx, sy, tight_live)
            assert_bytes(fallback_live.data, expected)
            assert_equal(tight_live.live_alloc_bytes, plane)
            assert_equal(tight_live.peak_alloc_bytes, plane * 2)
            assert_equal(tight_live.alloc_bytes_used, plane * 2)
            tight_live.release_bytes(plane)
            assert_equal(tight_live.live_alloc_bytes, UInt64(0))

            # Tight cumulative churn cap (room for 2 * plane only): also falls back cleanly.
            var tight_churn = CompileBudget.root()
            tight_churn.max_alloc_bytes = plane * 4 + acc_bytes
            var churn_cap = tight_churn.max_alloc_bytes * 4
            tight_churn.alloc_bytes_used = churn_cap - plane * 2
            var fallback_churn = gaussian_blur(pm, sx, sy, tight_churn)
            assert_bytes(fallback_churn.data, expected)
            assert_equal(tight_churn.live_alloc_bytes, plane)
            assert_equal(tight_churn.peak_alloc_bytes, plane * 2)
            assert_equal(tight_churn.alloc_bytes_used, churn_cap)
            tight_churn.release_bytes(plane)
            assert_equal(tight_churn.live_alloc_bytes, UInt64(0))


def check_drop_shadow(
    imm src: Pixmap, max_alloc: UInt64, used: UInt64, sx: Float32, sy: Float32,
    want: List[UInt8], expect_ok: Bool, exp_live: UInt64, exp_peak: UInt64, exp_used: UInt64,
) raises:
    var col = Rgba(40, 80, 160, 200)
    var b = CompileBudget.root()
    b.max_alloc_bytes = max_alloc
    b.alloc_bytes_used = used
    var got_ok = True
    var got = List[UInt8]()
    try:
        var out = drop_shadow(src, 1.0, 1.0, sx, sy, col, b)
        got = out.data.copy()
    except:
        got_ok = False
    assert_equal(got_ok, expect_ok)
    if expect_ok:
        assert_bytes(got, want)
    assert_equal(b.live_alloc_bytes, exp_live)
    assert_equal(b.peak_alloc_bytes, exp_peak)
    assert_equal(b.alloc_bytes_used, exp_used)


def test_drop_shadow_reuses_shadow_plane_and_balances_budget() raises:
    var w = 8
    var h = 6
    var plane = UInt64(8 * 6 * 4)
    var acc = UInt64(8 * 16)
    var tint = premul_rgba(40, 80, 160, 200)
    var raw = List[UInt8](length=w * h * 4, fill=0)
    var sh = List[UInt8](length=w * h * 4, fill=0)
    var raw_px: List[Tuple[Int, List[UInt8]]] = [
        (0, bytes4(200, 100, 50, 255)),
        (19, bytes4(60, 30, 90, 128)),
        (47, bytes4(10, 20, 30, 255)),
    ]
    for item in raw_px:
        for c in range(4):
            raw[item[0] * 4 + c] = item[1][c]
    var sh_px: List[Tuple[Int, Int]] = [(9, 255), (28, 128)]
    for item in sh_px:
        for c in range(4):
            sh[item[0] * 4 + c] = UInt8(mul255(Int(tint[c]), item[1]))
    var src = make_pm(w, h, raw.copy())

    var sigmas: List[Tuple[Float32, Float32]] = [sig(1.5, 2.5), sig(2.0, 0.0), sig(0.0, 2.0)]
    for sig in sigmas:
        var sx = sig[0]
        var sy = sig[1]
        var blurred = ref_gaussian_blur(sh, w, h, sx, sy)
        var want = make_pm(w, h, blurred^)
        want.composite_pixmap(src, 0, 0, 1.0, BM_NORMAL)
        var extra = acc if sy > 0.0 else UInt64(0)
        var want_data = want.data.copy()
        check_drop_shadow(src, plane * 8, 0, sx, sy, want_data, True, plane, plane * 2 + extra, plane * 2 + extra)
        check_drop_shadow(src, plane * 2, 0, sx, sy, want_data, True, plane, plane * 2, plane * 2)
        check_drop_shadow(src, plane * 4, plane * 14, sx, sy, want_data, True, plane, plane * 2, plane * 16)
        check_drop_shadow(src, plane, 0, sx, sy, want_data, False, 0, plane, plane)
        check_drop_shadow(src, plane * 4, plane * 15, sx, sy, want_data, False, 0, plane, plane * 16)

    var zero_blurred = ref_gaussian_blur(sh, w, h, 0.0, 0.0)
    var want_zero = make_pm(w, h, zero_blurred^)
    want_zero.composite_pixmap(src, 0, 0, 1.0, BM_NORMAL)
    var zero_data = want_zero.data.copy()
    var zero_sigmas: List[Tuple[Float32, Float32]] = [sig(0.0, 0.0), sig(-1.0, 0.0), sig(0.1, 0.1)]
    for sig in zero_sigmas:
        check_drop_shadow(src, plane, 0, sig[0], sig[1], zero_data, True, plane, plane, plane)

    check_drop_shadow(src, 0, 0, 1.0, 1.0, List[UInt8](), False, 0, 0, 0)

    var p1 = make_pm(1, 1, bytes4(10, 20, 30, 40))
    var cases_ok: List[Bool] = [True, True, False]
    var cases_sx: List[Float32] = [2.0, 0.0, Float32(nan[DType.float32]())]
    var cases_sy: List[Float32] = [2.0, 0.0, 1.0]
    for i in range(3):
        var pm = p1.copy() if i == 0 else src.copy()
        var n = UInt64(len(pm.data))
        var b = CompileBudget.root()
        b.max_alloc_bytes = n
        b.charge_bytes(n)
        var ok = True
        var got = List[UInt8]()
        try:
            var out = gaussian_blur_owned(pm.copy(), cases_sx[i], cases_sy[i], b)
            got = out.data.copy()
        except:
            ok = False
        assert_equal(ok, cases_ok[i])
        if ok:
            assert_bytes(got, pm.data)
        assert_equal(b.live_alloc_bytes, n if cases_ok[i] else UInt64(0))
        assert_equal(b.peak_alloc_bytes, n)


def test_sparse_padded_blur_matches_reference_and_clears_dirty_dst() raises:
    var sizes: List[Tuple[Int, Int]] = [(1, 9), (5, 7), (9, 12)]
    var sigmas: List[Tuple[Float32, Float32]] = [sig(0.0, 2.0), sig(2.0, 0.0), sig(1.0, 1.0), sig(1.2, 2.2), sig(3.0, 4.0)]
    for size in sizes:
        var w = size[0]
        var h = size[1]
        var plane = UInt64(w * h * 4)
        # Seed: (row, [r, g, b, a]); row -1 means an all-transparent source.
        var seeds: List[Tuple[Int, List[UInt8]]] = [
            (-1, bytes4(0, 0, 0, 0)),
            (0, bytes4(255, 80, 40, 255)),
            (h // 2, bytes4(120, 200, 60, 255)),
            (h // 2, bytes4(1, 0, 0, 1)),
            (h - 1, bytes4(90, 45, 255, 255)),
        ]
        for seed in seeds:
            var raw = List[UInt8](length=w * h * 4, fill=0)
            if seed[0] >= 0:
                var at = (seed[0] * w + w // 2) * 4
                for c in range(4):
                    raw[at + c] = seed[1][c]
            var pm = make_pm(w, h, raw.copy())
            for sig in sigmas:
                var sx = sig[0]
                var sy = sig[1]
                var want = ref_gaussian_blur(raw, w, h, sx, sy)
                var caps: List[UInt64] = [plane * 4, plane * 2]
                for cap in caps:
                    var b = CompileBudget.root()
                    var ob = CompileBudget.root()
                    b.max_alloc_bytes = cap
                    ob.max_alloc_bytes = cap
                    ob.charge_bytes(plane)
                    var direct = gaussian_blur(pm, sx, sy, b)
                    assert_bytes(direct.data, want)
                    var owned = gaussian_blur_owned(pm.copy(), sx, sy, ob)
                    assert_bytes(owned.data, want)
                    assert_equal(b.live_alloc_bytes, plane)
                    assert_equal(ob.live_alloc_bytes, plane)

    var w = 5
    var acc = List[Int](length=20, fill=0)
    for h in range(1, 11):
        var ref_dst = List[UInt8](length=w * h * 4, fill=0)
        var rows: List[Int] = [-1, 0, h // 2, h - 1]
        for py in rows:
            var raw = List[UInt8](length=w * h * 4, fill=0)
            var band = (0, 0)
            if py >= 0:
                var at = (py * w + 2) * 4
                raw[at] = 250
                raw[at + 1] = 180
                raw[at + 2] = 90
                raw[at + 3] = 255
                band = (py, py + 1)
            var r = box_radii(max(h, 2))
            var pairs: List[Tuple[Int, Int]] = [(r[0], r[1]), (r[2], r[3]), (r[4], r[5]), (6, 5), (5, 6)]
            for pair in pairs:
                var lo = pair[0]
                var hi = pair[1]
                var dst = List[UInt8](length=w * h * 4 + 1, fill=0xFF)
                var got_band = box_pass_h(raw, dst, w, h, (lo, hi), (0, h))
                assert_equal(got_band[0], band[0])
                assert_equal(got_band[1], band[1])
                fill_all(ref_dst, 0)
                ref_box_pass_h(raw, ref_dst, w, h, lo, hi)
                assert_bytes(dst, ref_dst)

                fill_all(dst, 0xFF)
                for i in range(len(acc)):
                    acc[i] = 3735928559
                _ = box_pass_v(raw, dst, acc, w, h, (lo, hi), band)
                ref_box_pass_v(raw, ref_dst, w, h, lo, hi)
                assert_bytes(dst, ref_dst)

                fill_all(dst, 0xFF)
                _ = box_pass_v_col(raw, dst, w, h, (lo, hi), band)
                assert_bytes(dst, ref_dst)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
