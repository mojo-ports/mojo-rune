# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/subtree_capture/rgba_tests.rs and rgba_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for premultiplied-to-straight RGBA8/BGRA8 conversion.

Not ported from rgba_fast_tests.rs: `swap_rb_2px_le_swaps_distinct_lanes_and_is_involution`, which
tests the Rust SWAR helper that this port does not have. The other fast-path tests compare the
conversion output with the scalar reference, so they run here unchanged in intent.
"""
from std.testing import assert_equal, assert_true, TestSuite
from rune_motion.oklab import srgb_decode, srgb_encode
from rune_paint.types import round_away
from rune_paint.subtree_rgba import premul_to_straight_rgba, straight_alpha


def _wrap_add(c: UInt8, k: Int) -> UInt8:
    """`c.wrapping_add(k)` for `k` in `0..256`."""
    return UInt8((Int(c) + k) % 256)


def _decode_table() -> List[Float32]:
    var decode = List[Float32]()
    for c in range(256):
        decode.append(srgb_decode(Float32(c) / 255.0))
    return decode^


def ref_srgb(decode: List[Float32], c: UInt8, a: UInt8) -> UInt8:
    var alpha = Float32(Int(a)) / 255.0
    if alpha == 0.0:
        return 0
    if alpha < 1.0:
        var linear = decode[Int(c)] / alpha
        var enc = srgb_encode(min(max(linear, Float32(0.0)), Float32(1.0)))
        return UInt8(min(max(Int(round_away(enc * 255.0)), 0), 255))
    return c


def ref_srgb_fast(decode: List[Float32], c: UInt8, a: UInt8) -> UInt8:
    if a == 0:
        return 0
    if a == 255:
        return c
    var linear = decode[Int(c)] / (Float32(Int(a)) / 255.0)
    var enc = srgb_encode(min(max(linear, Float32(0.0)), Float32(1.0)))
    return UInt8(min(max(Int(round_away(enc * 255.0)), 0), 255))


def ref_linear(c: UInt8, a: UInt8) -> UInt8:
    if a == 0:
        return 0
    if a == 255:
        return c
    var au = Int(a)
    return UInt8(min((Int(c) * 255 + au // 2) // au, 255))


def ref_convert(decode: List[Float32], mut pixels: List[UInt8], bgra: Bool, srgb_target: Bool):
    var n = len(pixels) // 4
    for p in range(n):
        var o = p * 4
        var a = pixels[o + 3]
        if a == 0:
            pixels[o] = 0
            pixels[o + 1] = 0
            pixels[o + 2] = 0
        elif a == 255:
            if bgra:
                var t = pixels[o]
                pixels[o] = pixels[o + 2]
                pixels[o + 2] = t
        else:
            var r = pixels[o + 2] if bgra else pixels[o]
            var b = pixels[o] if bgra else pixels[o + 2]
            var g = pixels[o + 1]
            if srgb_target:
                pixels[o] = ref_srgb_fast(decode, r, a)
                pixels[o + 1] = ref_srgb_fast(decode, g, a)
                pixels[o + 2] = ref_srgb_fast(decode, b, a)
            else:
                pixels[o] = ref_linear(r, a)
                pixels[o + 1] = ref_linear(g, a)
                pixels[o + 2] = ref_linear(b, a)


def _copy(v: List[UInt8]) -> List[UInt8]:
    var out = List[UInt8]()
    for k in range(len(v)):
        out.append(v[k])
    return out^


def assert_bytes(got: List[UInt8], want: List[UInt8], label: String) raises:
    assert_equal(len(got), len(want), label + ": len")
    for k in range(len(want)):
        assert_equal(Int(got[k]), Int(want[k]), label + ": byte " + String(k))


def assert_matches_all_modes(decode: List[Float32], input: List[UInt8], label: String) raises:
    for mode in range(4):
        var bgra = (mode & 1) == 1
        var srgb_target = (mode & 2) == 2
        var actual = _copy(input)
        var expected = _copy(input)
        premul_to_straight_rgba(actual, bgra, srgb_target)
        ref_convert(decode, expected, bgra, srgb_target)
        assert_bytes(actual, expected, label + " bgra=" + String(bgra) + " srgb=" + String(srgb_target))


def test_straight_alpha_lut_matches_scalar_for_all_byte_pairs() raises:
    var decode = _decode_table()
    for a in range(256):
        for c in range(256):
            var g = _wrap_add(UInt8(c), 85)
            var b = _wrap_add(UInt8(c), 170)
            var px = List[UInt8]()
            px.append(UInt8(c))
            px.append(g)
            px.append(b)
            px.append(UInt8(a))
            straight_alpha(px)
            var want = List[UInt8]()
            want.append(ref_srgb(decode, UInt8(c), UInt8(a)))
            want.append(ref_srgb(decode, g, UInt8(a)))
            want.append(ref_srgb(decode, b, UInt8(a)))
            want.append(UInt8(a))
            assert_bytes(px, want, "mismatch for c=" + String(c) + " a=" + String(a))
    # Explicit `c > a` clamp, `a == 0` zeroing, `a == 255` passthrough, and empty/short slices.
    var edge = List[UInt8]()
    for v in [188, 255, 0, 128, 255, 128, 64, 0, 12, 34, 56, 255, 0xAA, 0xBB]:
        edge.append(UInt8(v))
    straight_alpha(edge)
    var want_edge = List[UInt8]()
    for v in [255, 255, 0, 128, 0, 0, 0, 0, 12, 34, 56, 255, 0xAA, 0xBB]:
        want_edge.append(UInt8(v))
    assert_bytes(edge, want_edge, "edge")
    var empty = List[UInt8]()
    straight_alpha(empty)
    assert_equal(len(empty), 0)


def test_linear_unpremul_matches_scalar_for_all_byte_pairs() raises:
    for bgra in [False, True]:
        for a in range(256):
            for c in range(256):
                var g = _wrap_add(UInt8(c), 85)
                var b = _wrap_add(UInt8(c), 170)
                var px = List[UInt8]()
                px.append(UInt8(c))
                px.append(g)
                px.append(b)
                px.append(UInt8(a))
                premul_to_straight_rgba(px, bgra, False)
                var src_r = b if bgra else UInt8(c)
                var src_b = UInt8(c) if bgra else b
                var want = List[UInt8]()
                want.append(ref_linear(src_r, UInt8(a)))
                want.append(ref_linear(g, UInt8(a)))
                want.append(ref_linear(src_b, UInt8(a)))
                want.append(UInt8(a))
                assert_bytes(px, want, "mismatch for bgra=" + String(bgra) + " c=" + String(c) + " a=" + String(a))
    # Verify clamping (`c > a`), `a == 0` zeroing, `a == 255` passthrough/swap, and tail bytes.
    var edge = List[UInt8]()
    for v in [200, 255, 0, 128, 255, 128, 64, 0, 12, 34, 56, 255, 0xAA, 0xBB]:
        edge.append(UInt8(v))
    premul_to_straight_rgba(edge, True, False)
    var want_edge = List[UInt8]()
    for v in [0, 255, 255, 128, 0, 0, 0, 0, 56, 34, 12, 255, 0xAA, 0xBB]:
        want_edge.append(UInt8(v))
    assert_bytes(edge, want_edge, "edge")


def test_premul_to_straight_rgba_matches_reference_all_modes() raises:
    var decode = _decode_table()
    var samples = List[UInt8]()
    for v in [
        17, 99, 240, 0,   # fully transparent
        0, 1, 255, 1,     # minimum nonzero alpha with c > a clamp
        188, 64, 12, 128, # mid alpha with sRGB c > a clamp and asymmetric RGB
        250, 128, 3, 254, # near-opaque alpha
        12, 34, 56, 255,  # fully opaque
    ]:
        samples.append(UInt8(v))
    var tail = List[UInt8]()
    for v in [0xDE, 0xAD, 0xBE]:
        tail.append(UInt8(v))

    for mode in range(4):
        var bgra = (mode & 1) == 1
        var srgb_target = (mode & 2) == 2
        var empty = List[UInt8]()
        premul_to_straight_rgba(empty, bgra, srgb_target)
        for tail_len in range(len(tail) + 1):
            var actual = _copy(samples)
            for t in range(tail_len):
                actual.append(tail[t])
            var expected = _copy(actual)
            var n = len(expected) // 4
            for p in range(n):
                var o = p * 4
                if bgra:
                    var t0 = expected[o]
                    expected[o] = expected[o + 2]
                    expected[o + 2] = t0
                var a = expected[o + 3]
                if srgb_target:
                    for k in range(3):
                        expected[o + k] = ref_srgb(decode, expected[o + k], a)
                elif a == 0:
                    for k in range(3):
                        expected[o + k] = 0
                elif a != 255:
                    for k in range(3):
                        expected[o + k] = UInt8(min((Int(expected[o + k]) * 255 + Int(a) // 2) // Int(a), 255))
            premul_to_straight_rgba(actual, bgra, srgb_target)
            assert_bytes(actual, expected, "mismatch bgra=" + String(bgra) + " srgb=" + String(srgb_target) + " tail=" + String(tail_len))


def test_exhaustive_65536_pairs_match_reference_through_blocks() raises:
    var decode = _decode_table()
    for a in range(256):
        var row_buf = List[UInt8]()
        for _ in range(256 * 4):
            row_buf.append(0)
        for c in range(256):
            var base = c * 4
            row_buf[base] = UInt8(c)
            row_buf[base + 1] = _wrap_add(UInt8(c), 85)
            row_buf[base + 2] = _wrap_add(UInt8(c), 170)
            row_buf[base + 3] = UInt8(a)
        for mode in range(4):
            var bgra = (mode & 1) == 1
            var srgb_target = (mode & 2) == 2
            var actual = _copy(row_buf)
            var expected = _copy(row_buf)
            premul_to_straight_rgba(actual, bgra, srgb_target)
            ref_convert(decode, expected, bgra, srgb_target)
            assert_bytes(actual, expected, "exhaustive a=" + String(a))
    var varying = List[UInt8]()
    for a in range(256):
        varying.append(UInt8(a))
        varying.append(UInt8(min(a + 1, 255)))
        varying.append(255)
        varying.append(UInt8(a))
    assert_matches_all_modes(decode, varying, "varying-alpha-c-eq-and-gt-a")
    var direct = _copy(varying)
    var expected = _copy(varying)
    straight_alpha(direct)
    ref_convert(decode, expected, False, True)
    assert_bytes(direct, expected, "straight_alpha vs reference")


def test_buffer_lengths_0_to_64_preserve_tail_bytes_across_patterns() raises:
    var decode = _decode_table()
    var seed: UInt64 = 0x9E3779B97F4A7C15
    for ln in range(65):
        var zero = List[UInt8]()
        var dirty_zero = List[UInt8]()
        var opaque = List[UInt8]()
        var mixed = List[UInt8]()
        for _ in range(ln):
            zero.append(0)
            dirty_zero.append(0)
            opaque.append(0)
            mixed.append(0)
        var full_bytes = ln - (ln % 4)
        for i in range(0, full_bytes, 4):
            var tag = UInt8(i % 256)
            dirty_zero[i] = _wrap_add(tag, 11)
            dirty_zero[i + 1] = _wrap_add(tag, 73)
            dirty_zero[i + 2] = _wrap_add(tag, 197)
            dirty_zero[i + 3] = 0
            opaque[i] = _wrap_add(tag, 3)
            opaque[i + 1] = _wrap_add(tag, 61)
            opaque[i + 2] = _wrap_add(tag, 149)
            opaque[i + 3] = 255
            for k in range(4):
                seed ^= seed << 13
                seed ^= seed >> 7
                seed ^= seed << 17
                mixed[i + k] = UInt8((seed >> 56) & 0xFF)
        for t in range(full_bytes, ln):
            var sentinel = _wrap_add(UInt8(0xA0), t)
            zero[t] = sentinel
            dirty_zero[t] = sentinel
            opaque[t] = sentinel
            mixed[t] = sentinel
        assert_matches_all_modes(decode, zero, "zero-skip len=" + String(ln))
        assert_matches_all_modes(decode, dirty_zero, "dirty-zero len=" + String(ln))
        assert_matches_all_modes(decode, opaque, "all-opaque len=" + String(ln))
        assert_matches_all_modes(decode, mixed, "mixed-random len=" + String(ln))


def test_single_lane_perturbation_in_4px_chunk() raises:
    var decode = _decode_table()
    var bases = List[List[Int]]()
    bases.append([0, 0, 0, 0])
    bases.append([90, 120, 150, 0])
    bases.append([12, 34, 56, 255])
    var probes = List[List[Int]]()
    probes.append([0, 0, 0, 0])
    probes.append([200, 150, 100, 0])
    probes.append([12, 34, 56, 255])
    probes.append([180, 90, 45, 128])
    probes.append([1, 2, 3, 1])
    probes.append([250, 200, 150, 254])
    for bi in range(len(bases)):
        for pi in range(len(probes)):
            for lane in range(4):
                var block = List[UInt8]()
                for slot in range(4):
                    var px = probes[pi].copy() if slot == lane else bases[bi].copy()
                    for k in range(4):
                        block.append(UInt8(px[k]))
                assert_matches_all_modes(decode, block, "single-lane-probe")


def test_repeated_translucent_alpha_runs_survive_transitions() raises:
    var decode = _decode_table()
    var buf = List[UInt8]()
    # (count, alpha, dirty): zero-alpha runs are clean zeros unless `dirty`.
    var schedule = List[Tuple[Int, Int, Bool]]()
    schedule.append((5, 100, False))
    schedule.append((4, 255, False))
    schedule.append((3, 100, False))
    schedule.append((4, 0, True))
    schedule.append((8, 0, False))
    schedule.append((4, 255, False))
    schedule.append((6, 200, False))
    schedule.append((1, 200, False))
    schedule.append((4, 1, False))
    schedule.append((4, 254, False))
    schedule.append((3, 100, False))
    var seed: UInt64 = 0xD1B54A32D192ED03
    for run in range(len(schedule)):
        var entry = schedule[run]
        var count = entry[0]
        var alpha = entry[1]
        var dirty = entry[2]
        for _ in range(count):
            if alpha == 0 and not dirty:
                buf.append(0)
                buf.append(0)
                buf.append(0)
                buf.append(0)
            else:
                seed ^= seed << 13
                seed ^= seed >> 7
                seed ^= seed << 17
                var r0 = UInt8((seed >> 56) & 0xFF)
                if dirty:
                    r0 = r0 | 1
                buf.append(r0)
                for _k in range(2):
                    seed ^= seed << 13
                    seed ^= seed >> 7
                    seed ^= seed << 17
                    buf.append(UInt8((seed >> 56) & 0xFF))
                buf.append(UInt8(alpha))
    buf.append(0xDE)
    buf.append(0xAD)
    buf.append(0xBE)
    assert_matches_all_modes(decode, buf, "cached-alpha-runs")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
