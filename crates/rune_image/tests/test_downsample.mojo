# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/downsample_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Part 72.5: `downsample_rgba` tests (8 upstream tests, all 8 ported here).

Ported: all tests that need no threads, unwinding or GPU:
`downsample_rgba_handles_wide_and_tall_sources_crossing_max_side`,
`downsample_rgba_linear_premultiplied_accuracy_and_zero_alpha_rgb`,
`downsample_rgba_identity_preserves_exact_bytes`,
`downsample_rgba_rejects_invalid_inputs_without_panicking`,
`validate_downsample_rgba_enforces_filter_table_budget_after_length_check`,
`emit_rgba_row_full_alpha_matches_u128_reference_and_boundaries`,
`downsample_rgba_translucent_corner_and_opaque_scan_lengths`,
`downsample_rgba_extreme_ratio_alternating_pixels_preserves_linear_midpoint` (65536x1 and 33554432x1
cases; the latter allocates 134 MB). The extreme ratio takes the f64 precise path
(`mips/precise.rs`, step 72.6), now dispatched from `mips/area/mod.mojo`.

Deviations: the Rust `Result` error checks are `try`/`except` with a flag. `alive` hooks are not
used (the Mojo path is always alive). The `mips::emit_rgba_row` and `srgb_encode_u16` imports
come from `rune_image.mips.area.mod` and `rune_image.mips.srgb` (the tests import the area module directly, not the `mips/mod.mojo` facade).
Run with `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port` on this file.
"""

from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_image.lib import MAX_PIXELS, MAX_SIDE
from rune_image.mips.area.mod import downsample_rgba, emit_rgba_row, validate_downsample_rgba
from rune_image.mips.srgb import srgb_table


def push4(mut v: List[UInt8], r: Int, g: Int, b: Int, a: Int):
    v.append(UInt8(r))
    v.append(UInt8(g))
    v.append(UInt8(b))
    v.append(UInt8(a))


def fill_solid(width: Int, height: Int, r: Int, g: Int, b: Int, a: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=width * height * 4)
    for _ in range(width * height):
        push4(out, r, g, b, a)
    return out^


def check4(buf: List[UInt8], idx: Int, r: Int, g: Int, b: Int, a: Int) raises:
    """Assert the RGBA pixel `idx` of `out` equals `(r, g, b, a)`."""
    var o = idx * 4
    assert_equal(Int(buf[o]), r)
    assert_equal(Int(buf[o + 1]), g)
    assert_equal(Int(buf[o + 2]), b)
    assert_equal(Int(buf[o + 3]), a)


def rejects(w: Int, h: Int, src: List[UInt8], dw: Int, dh: Int) -> Bool:
    """True when `downsample_rgba` raises for these arguments."""
    try:
        _ = downsample_rgba(w, h, src, dw, dh)
        return False
    except e:
        return True


def test_downsample_rgba_handles_wide_and_tall_sources_crossing_max_side() raises:
    # Exact 8192 x 1 boundary: left half red, right half blue -> 1024 x 1.
    var exact = List[UInt8](capacity=8192 * 4)
    for x in range(8192):
        if x < 4096:
            push4(exact, 255, 0, 0, 255)
        else:
            push4(exact, 0, 0, 255, 255)
    var out_exact = downsample_rgba(8192, 1, exact, 1024, 1)
    assert_equal(len(out_exact), 1024 * 4)
    for x in range(1024):
        if x < 512:
            check4(out_exact, x, 255, 0, 0, 255)
        else:
            check4(out_exact, x, 0, 0, 255, 255)

    # Odd 8193 x 1 past MAX_SIDE: 1/3 white, 2/3 black -> linear 1/3 ~ sRGB 156.
    var over = List[UInt8](capacity=8193 * 4)
    for x in range(8193):
        var v = 255 if x % 3 == 1 else 0
        push4(over, v, v, v, 255)
    var out_over = downsample_rgba(8193, 1, over, 1, 1)
    assert_equal(len(out_over), 4)
    assert_true(155 <= Int(out_over[0]) and Int(out_over[0]) <= 157)
    assert_equal(out_over[0], out_over[1])
    assert_equal(out_over[1], out_over[2])
    assert_equal(Int(out_over[3]), 255)

    # Wide panoramic 11520 x 16 -> 1280 x 2 with four distinct opaque quadrants.
    var w = 11520
    var h = 16
    var wide = List[UInt8](capacity=w * h * 4)
    for y in range(h):
        for x in range(w):
            var left = x < w // 2
            var top = y < h // 2
            if left and top:
                push4(wide, 255, 0, 0, 255)
            elif (not left) and top:
                push4(wide, 0, 255, 0, 255)
            elif left and (not top):
                push4(wide, 0, 0, 255, 255)
            else:
                push4(wide, 255, 255, 0, 255)
    var out_wide = downsample_rgba(w, h, wide, 1280, 2)
    assert_equal(len(out_wide), 1280 * 2 * 4)
    for y in range(2):
        for x in range(1280):
            var idx = y * 1280 + x
            var left = x < 640
            var top = y == 0
            if left and top:
                check4(out_wide, idx, 255, 0, 0, 255)
            elif (not left) and top:
                check4(out_wide, idx, 0, 255, 0, 255)
            elif left and (not top):
                check4(out_wide, idx, 0, 0, 255, 255)
            else:
                check4(out_wide, idx, 255, 255, 0, 255)

    # Tall 16 x 9000 -> 2 x 1000 with top/bottom split.
    var tw = 16
    var th = 9000
    var tall = List[UInt8](capacity=tw * th * 4)
    for y in range(th):
        for _ in range(tw):
            if y < th // 2:
                push4(tall, 20, 120, 240, 255)
            else:
                push4(tall, 240, 160, 40, 255)
    var out_tall = downsample_rgba(tw, th, tall, 2, 1000)
    assert_equal(len(out_tall), 2 * 1000 * 4)
    check4(out_tall, 0, 20, 120, 240, 255)
    check4(out_tall, 499 * 2, 20, 120, 240, 255)
    check4(out_tall, 500 * 2, 240, 160, 40, 255)
    check4(out_tall, 1000 * 2 - 1, 240, 160, 40, 255)


def test_downsample_rgba_linear_premultiplied_accuracy_and_zero_alpha_rgb() raises:
    # Opaque dyadic 4 x 4 -> 2 x 2 black/white checkerboard -> linear 0.5 = sRGB 188 (not 128).
    var checker = List[UInt8](capacity=4 * 4 * 4)
    for y in range(4):
        for x in range(4):
            var v = 255 if (x + y) % 2 == 0 else 0
            push4(checker, v, v, v, 255)
    var out_dyadic = downsample_rgba(4, 4, checker, 2, 2)
    assert_equal(len(out_dyadic), 2 * 2 * 4)
    for p in range(4):
        check4(out_dyadic, p, 188, 188, 188, 255)

    # General non-dyadic opaque 6 x 6 -> 2 x 2: each 3 x 3 block has 3 white and 6 black -> 1/3.
    var non_dyadic = List[UInt8](capacity=6 * 6 * 4)
    for _ in range(6):
        for x in range(6):
            var v = 255 if x % 3 == 0 else 0
            push4(non_dyadic, v, v, v, 255)
    var out_gen = downsample_rgba(6, 6, non_dyadic, 2, 2)
    assert_equal(len(out_gen), 2 * 2 * 4)
    for p in range(4):
        var o = p * 4
        assert_true(155 <= Int(out_gen[o]) and Int(out_gen[o]) <= 157)
        assert_equal(out_gen[o], out_gen[o + 1])
        assert_equal(out_gen[o + 1], out_gen[o + 2])
        assert_equal(Int(out_gen[o + 3]), 255)

    # Translucent premultiplied: opaque red + transparent green must NOT bleed green.
    var premul = List[UInt8]()
    push4(premul, 255, 0, 0, 255)
    push4(premul, 0, 255, 0, 0)
    var out_premul = downsample_rgba(2, 1, premul, 1, 1)
    assert_equal(Int(out_premul[0]), 255)
    assert_equal(Int(out_premul[1]), 0)
    assert_equal(Int(out_premul[2]), 0)
    assert_true(127 <= Int(out_premul[3]) and Int(out_premul[3]) <= 128)

    # Fully transparent source with non-zero RGB must emit zeroed RGB [0, 0, 0, 0].
    var dirty_transparent = fill_solid(2, 2, 255, 128, 64, 0)
    var out_zero = downsample_rgba(2, 2, dirty_transparent, 1, 1)
    check4(out_zero, 0, 0, 0, 0, 0)


def test_downsample_rgba_identity_preserves_exact_bytes() raises:
    # Includes dirty zero-alpha RGB, low-alpha, mid-gray and opaque bytes: 1:1 is a plain copy.
    var src = List[UInt8]()
    push4(src, 123, 45, 67, 0)
    push4(src, 255, 127, 1, 1)
    push4(src, 17, 128, 254, 128)
    push4(src, 200, 100, 50, 255)
    var out = downsample_rgba(2, 2, src, 2, 2)
    assert_equal(len(out), len(src))
    for i in range(len(src)):
        assert_equal(out[i], src[i])


def test_downsample_rgba_rejects_invalid_inputs_without_panicking() raises:
    var valid_4x4 = fill_solid(4, 4, 10, 20, 30, 255)
    var empty = List[UInt8]()

    # Zero dimensions.
    assert_true(rejects(0, 0, empty, 0, 0))
    assert_true(rejects(0, 4, empty, 0, 4))
    assert_true(rejects(4, 0, empty, 4, 0))
    assert_true(rejects(4, 4, valid_4x4, 0, 4))
    assert_true(rejects(4, 4, valid_4x4, 4, 0))

    # Upscaling (either or both axes).
    assert_true(rejects(4, 4, valid_4x4, 5, 4))
    assert_true(rejects(4, 4, valid_4x4, 4, 5))
    assert_true(rejects(4, 4, valid_4x4, 8, 8))
    var one_px = List[UInt8]()
    push4(one_px, 1, 2, 3, 255)
    assert_true(rejects(1, 1, one_px, 2, 1))

    # Destination exceeding MAX_SIDE (8192), even with exact valid source length and 1:1 dims.
    var over_side = MAX_SIDE + 1
    var strip = fill_solid(over_side, 1, 255, 255, 255, 255)
    assert_true(rejects(over_side, 1, strip, over_side, 1))
    assert_true(rejects(1, over_side, strip, 1, over_side))

    # Mismatched byte lengths.
    var short = valid_4x4.copy()
    _ = short.pop()
    assert_true(rejects(4, 4, short, 2, 2))
    var too_long = valid_4x4.copy()
    too_long.append(0)
    assert_true(rejects(4, 4, too_long, 2, 2))
    assert_true(rejects(1, 1, empty, 1, 1))

    # Overflowing dimensions.
    assert_true(rejects(4294967295, 4294967295, empty, 1, 1))
    assert_true(rejects(4294967295, 2, empty, 1, 1))
    assert_true(rejects(65536, 65536, empty, 1, 1))


def test_validate_downsample_rgba_enforces_filter_table_budget_after_length_check() raises:
    # Exact budget boundary: src + 2 * dst == MAX_PIXELS succeeds without allocating pixels.
    var ok_side = MAX_PIXELS - 2
    var ok_bytes = ok_side * 4
    validate_downsample_rgba(ok_side, 1, ok_bytes, 1, 1)
    validate_downsample_rgba(1, ok_side, ok_bytes, 1, 1)

    # One pixel past budget with a matching byte length hits the filter-table budget error.
    var over_side = MAX_PIXELS - 1
    var over_bytes = over_side * 4
    var msg_w = String("")
    try:
        validate_downsample_rgba(over_side, 1, over_bytes, 1, 1)
    except e:
        msg_w = String(e)
    assert_true("filter table budget" in msg_w, "horizontal budget error: " + msg_w)

    var msg_h = String("")
    try:
        validate_downsample_rgba(1, over_side, over_bytes, 1, 1)
    except e:
        msg_h = String(e)
    assert_true("filter table budget" in msg_h, "vertical budget error: " + msg_h)


def ref_emit_rgba(v: SIMD[DType.uint64, 4]) -> List[UInt8]:
    """Scalar u128 reference for one straight RGBA accumulator (Rust `ref_emit`)."""
    var out = List[UInt8]()
    var va = v[3]
    var a64 = (va + (UInt64(1) << UInt64(47))) >> UInt64(48)
    if a64 > UInt64(255):
        a64 = UInt64(255)
    var a = UInt8(Int(a64))
    if a == 0 or va == 0:
        out.append(0)
        out.append(0)
        out.append(0)
        out.append(0)
        return out^
    var va128 = UInt128(va)
    var half = va128 >> UInt128(1)
    var srgb = srgb_table()
    for c in range(3):
        var q = ((UInt128(v[c]) << UInt128(17)) + half) // va128
        if q > UInt128(65535):
            q = UInt128(65535)
        out.append(srgb.encode_u16(UInt16(Int(q)), 255))
    out.append(a)
    return out^


def test_emit_rgba_row_full_alpha_matches_u128_reference_and_boundaries() raises:
    comptime FULL_VA: UInt64 = UInt64(255) << UInt64(48)
    comptime FULL_BIAS: UInt64 = UInt64(255) << UInt64(30)
    comptime FULL_MAX_RGB: UInt64 = (UInt64(65535) * UInt64(255)) << UInt64(31)
    comptime STEP: UInt64 = UInt64(255) << UInt64(31)
    var srgb = srgb_table()

    var edges = List[UInt64]()
    edges.append(0)
    edges.append(1)
    edges.append(FULL_BIAS - 1)
    edges.append(FULL_BIAS)
    edges.append(FULL_BIAS + 1)
    edges.append(STEP - 1)
    edges.append(STEP)
    edges.append(STEP + 1)
    edges.append(FULL_MAX_RGB - FULL_BIAS - 1)
    edges.append(FULL_MAX_RGB - FULL_BIAS)
    edges.append(FULL_MAX_RGB - 1)
    edges.append(FULL_MAX_RGB)
    edges.append(FULL_MAX_RGB + 1)
    edges.append(FULL_VA)
    edges.append(UInt64.max - FULL_BIAS)
    edges.append(UInt64.max)

    var vert = List[SIMD[DType.uint64, 4]]()
    for i in range(len(edges)):
        var c = edges[i]
        var lo = c - 1 if c > UInt64(0) else UInt64(0)
        var hi = c + 1 if c < UInt64.max else UInt64.max
        vert.append(SIMD[DType.uint64, 4](c, lo, hi, FULL_VA))

    # Alpha values just below FULL_VA that still round to 255 must keep exact u128 division.
    var near_full = (UInt64(254) << UInt64(48)) + (UInt64(1) << UInt64(47))
    var near_r = UInt64(10110) * STEP
    var near_g = UInt64(14014) * STEP
    var near_b = UInt64(19822) * STEP
    vert.append(SIMD[DType.uint64, 4](near_r, near_g, near_b, near_full))
    vert.append(SIMD[DType.uint64, 4](FULL_MAX_RGB, near_g, FULL_BIAS, FULL_VA - 1))
    vert.append(SIMD[DType.uint64, 4](FULL_MAX_RGB, FULL_MAX_RGB, FULL_MAX_RGB, UInt64(0)))
    vert.append(SIMD[DType.uint64, 4](FULL_MAX_RGB, FULL_MAX_RGB, FULL_MAX_RGB, (UInt64(1) << UInt64(47)) - 1))

    var state = UInt64(0x9E3779B97F4A7C15)
    for i in range(4096):
        var g = UInt64(0)
        var b = UInt64(0)
        # splitmix64 draws, same order as the Rust test.
        state = state + UInt64(0x9E3779B97F4A7C15)
        var z = (state ^ (state >> UInt64(30))) * UInt64(0xBF58476D1CE4E5B9)
        z = (z ^ (z >> UInt64(27))) * UInt64(0x94D049BB133111EB)
        var full = z ^ (z >> UInt64(31))
        var r = full if i % 16 == 0 else full % (FULL_MAX_RGB + 1)
        for k in range(2):
            state = state + UInt64(0x9E3779B97F4A7C15)
            var zz = (state ^ (state >> UInt64(30))) * UInt64(0xBF58476D1CE4E5B9)
            zz = (zz ^ (zz >> UInt64(27))) * UInt64(0x94D049BB133111EB)
            zz = zz ^ (zz >> UInt64(31))
            if k == 0:
                g = zz % (FULL_MAX_RGB + 1)
            else:
                b = zz % (FULL_MAX_RGB + 1)
        vert.append(SIMD[DType.uint64, 4](r, g, b, FULL_VA))

    var got = List[UInt8]()
    emit_rgba_row(vert, srgb, got)
    var want = List[UInt8]()
    for i in range(len(vert)):
        var px = ref_emit_rgba(vert[i])
        for j in range(4):
            want.append(px[j])
    assert_equal(len(got), len(want))
    for i in range(len(want)):
        assert_equal(got[i], want[i], "emit mismatch at byte " + String(i))

    var single_full = List[SIMD[DType.uint64, 4]]()
    single_full.append(SIMD[DType.uint64, 4](near_r, near_g, near_b, FULL_VA))
    var at_full = List[UInt8]()
    emit_rgba_row(single_full, srgb, at_full)
    var single_near = List[SIMD[DType.uint64, 4]]()
    single_near.append(SIMD[DType.uint64, 4](near_r, near_g, near_b, near_full))
    var at_near = List[UInt8]()
    emit_rgba_row(single_near, srgb, at_near)
    assert_equal(Int(at_near[3]), 255)
    var want_near = ref_emit_rgba(SIMD[DType.uint64, 4](near_r, near_g, near_b, near_full))
    for j in range(4):
        assert_equal(at_near[j], want_near[j])
    var differs = False
    for j in range(4):
        if at_near[j] != at_full[j]:
            differs = True
    assert_true(differs)


def test_downsample_rgba_translucent_corner_and_opaque_scan_lengths() raises:
    # 18 x 18 -> 6 x 6 (non-dyadic 3 x 3 blocks): one translucent corner forces the straight-alpha
    # row path across all 36 output blocks; the 35 opaque blocks must stay opaque and close to the
    # all-opaque reference.
    var w = 18
    var h = 18
    var nw = 6
    var nh = 6
    var opaque_src = List[UInt8](capacity=w * h * 4)
    for y in range(h):
        for x in range(w):
            push4(opaque_src, (x * 17 + y * 9) % 256, (x * 5 + y * 23 + 40) % 256, (x * 13 + y * 11 + 80) % 256, 255)
    var corner_src = opaque_src.copy()
    corner_src[3] = 128
    var got = downsample_rgba(w, h, corner_src, nw, nh)
    var ref_op = downsample_rgba(w, h, opaque_src, nw, nh)
    assert_true(Int(got[3]) < 255, "translucent corner must stay translucent")
    for idx in range(1, nw * nh):
        assert_equal(Int(got[idx * 4 + 3]), 255, "opaque block must stay opaque")
        for c in range(3):
            var d = Int(got[idx * 4 + c]) - Int(ref_op[idx * 4 + c])
            if d < 0:
                d = -d
            assert_true(d <= 1, "block " + String(idx) + " channel " + String(c))

    # Lengths 2..=15 with one transparent pixel at every position: alpha must drop, green must not bleed.
    for n in range(2, 16):
        var solid = fill_solid(n, 1, 255, 0, 0, 255)
        var solid_out = downsample_rgba(n, 1, solid, 1, 1)
        check4(solid_out, 0, 255, 0, 0, 255)
        for pos in range(n):
            var row = fill_solid(n, 1, 255, 0, 0, 255)
            row[pos * 4] = 0
            row[pos * 4 + 1] = 255
            row[pos * 4 + 2] = 0
            row[pos * 4 + 3] = 0
            var out = downsample_rgba(n, 1, row, 1, 1)
            assert_true(Int(out[3]) < 255, "len " + String(n) + " pos " + String(pos) + " missed alpha")
            assert_equal(Int(out[1]), 0, "len " + String(n) + " pos " + String(pos) + " bled green")

    # 1 x 65 with a single transparent pixel at the chunk-tail row 64.
    var tall = fill_solid(1, 65, 255, 0, 0, 255)
    tall[64 * 4] = 0
    tall[64 * 4 + 1] = 255
    tall[64 * 4 + 2] = 0
    tall[64 * 4 + 3] = 0
    var out_tall = downsample_rgba(1, 65, tall, 1, 1)
    assert_true(Int(out_tall[3]) < 255 and Int(out_tall[1]) == 0, "missed chunk tail alpha")


def test_downsample_rgba_extreme_ratio_alternating_pixels_preserves_linear_midpoint() raises:
    # 65,536 x 1 -> 1 x 1 crosses the 16,384x f64 precise-path threshold: alternating black/white
    # must average to linear 0.5 = sRGB ~188 (+-1). The 33,554,432 x 1 case is not ported (134 MB).
    var wide_bw = List[UInt8](capacity=65536 * 4)
    for _ in range(32768):
        push4(wide_bw, 0, 0, 0, 255)
        push4(wide_bw, 255, 255, 255, 255)
    var out_op = downsample_rgba(65536, 1, wide_bw, 1, 1)
    assert_equal(len(out_op), 4)
    var v = Int(out_op[0])
    assert_true(187 <= v and v <= 189, "expected sRGB ~188")
    assert_equal(Int(out_op[1]), v)
    assert_equal(Int(out_op[2]), v)
    assert_equal(Int(out_op[3]), 255)

    # Translucent extreme ratio: alternating opaque red and transparent green must not bleed green.
    var wide_tr = List[UInt8](capacity=65536 * 4)
    for _ in range(32768):
        push4(wide_tr, 255, 0, 0, 255)
        push4(wide_tr, 0, 255, 0, 0)
    var out_tr = downsample_rgba(65536, 1, wide_tr, 1, 1)
    assert_equal(Int(out_tr[0]), 255)
    assert_equal(Int(out_tr[1]), 0)
    assert_equal(Int(out_tr[2]), 0)
    var a = Int(out_tr[3])
    assert_true(127 <= a and a <= 128, "expected ~128 alpha")

    # 33,554,432 x 1 -> 1 x 1 (2x the 24-bit fixed-point weight sum): 24-bit quantization would
    # otherwise emit alternating [1, 0] taps and collapse alternating black/white to 0 or 255.
    var huge_bw = List[UInt8](capacity=33554432 * 4)
    for _ in range(16777216):
        push4(huge_bw, 0, 0, 0, 255)
        push4(huge_bw, 255, 255, 255, 255)
    var out_huge = downsample_rgba(33554432, 1, huge_bw, 1, 1)
    assert_equal(len(out_huge), 4)
    var vh = Int(out_huge[0])
    assert_true(187 <= vh and vh <= 189, "expected sRGB ~188")
    assert_equal(Int(out_huge[1]), vh)
    assert_equal(Int(out_huge[2]), vh)
    assert_equal(Int(out_huge[3]), 255)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
