# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/png/filter.rs (tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Run with pixi run mojo run --Werror -I codecs -I deflate codecs/test_codecs_png_filter.mojo."""

from std.testing import TestSuite, assert_equal, assert_true

from rune_codecs.codecs_png_filter import (
    F_NONE,
    F_SUB,
    filter_row,
    filter_row_adaptive,
    rptr,
)
from rune_codecs.tests.codecs_test_util import assert_bytes_equal


def reference_adaptive(bpp: Int, prev: List[UInt8], src: List[UInt8], mut best_out: List[UInt8]) -> Int:
    var best_filter = F_NONE
    var best_sad = Int(9223372036854775807)
    var n = len(src)
    var cand = List[UInt8](length=n, fill=0)
    var has_prev = len(prev) > 0
    for f in range(5):
        filter_row(f, bpp, rptr(prev), has_prev, rptr(src), rptr(cand), n)
        var sad = 0
        for i in range(n):
            var b = Int(cand[i])
            sad += (256 - b) if b >= 128 else b
            if sad >= best_sad:
                sad = best_sad
                break
        if sad < best_sad:
            best_sad = sad
            best_filter = f
            for i in range(n):
                best_out[i] = cand[i]
            if sad == 0:
                break
    return best_filter


def next_u8(mut state: UInt64) -> UInt8:
    var x = state
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    state = x
    return UInt8((x >> 56) & 255)


def assert_matches_ref(bpp: Int, prev: List[UInt8], src: List[UInt8]) raises:
    var expected_row = List[UInt8](length=len(src), fill=0)
    var expected_filter = reference_adaptive(bpp, prev, src, expected_row)
    var best = List[UInt8](length=len(src), fill=0xA5)
    var cand = List[UInt8](length=len(src), fill=0x5A)
    var actual_filter = filter_row_adaptive(bpp, rptr(prev), len(prev) > 0, rptr(src), best, cand, len(src))
    assert_equal(actual_filter, expected_filter, "bpp=" + String(bpp) + " len=" + String(len(src)))
    if actual_filter == F_NONE:
        assert_bytes_equal(src, expected_row)
    else:
        assert_bytes_equal(best, expected_row, "bpp=" + String(bpp) + " len=" + String(len(src)))


def test_adaptive_filter_matches_scalar_reference() raises:
    var rng = UInt64(0x123456789ABCDEF0)
    var bpps = [1, 2, 3, 4, 6, 8]
    var lens = [0, 1, 2, 3, 7, 8, 127, 128, 129, 255, 256, 257, 300]
    for bi in range(6):
        var bpp = bpps[bi]
        for li in range(13):
            var n = lens[li]
            var zeros = List[UInt8](length=n, fill=0)
            var const_mid = List[UInt8](length=n, fill=0x80)
            var grad = List[UInt8]()
            var grad_prev = List[UInt8]()
            var alt = List[UInt8]()
            var rand_a = List[UInt8]()
            var rand_b = List[UInt8]()
            for i in range(n):
                grad.append(UInt8((i * 17) & 255))
                grad_prev.append(UInt8((i * 17 + 3) & 255))
                alt.append(UInt8(0) if (i & 1) == 0 else UInt8(0x80))
            for _ in range(n):
                rand_a.append(next_u8(rng))
            for _ in range(n):
                rand_b.append(next_u8(rng))
            var srcs = List[List[UInt8]]()
            srcs.append(zeros.copy())
            srcs.append(const_mid.copy())
            srcs.append(grad.copy())
            srcs.append(alt.copy())
            srcs.append(rand_a.copy())
            for si in range(5):
                var src = srcs[si].copy()
                assert_matches_ref(bpp, List[UInt8](), src)
                assert_matches_ref(bpp, zeros, src)
                assert_matches_ref(bpp, src, src)
                assert_matches_ref(bpp, grad_prev, src)
                assert_matches_ref(bpp, const_mid, src)
                assert_matches_ref(bpp, rand_b, src)


def test_adaptive_filter_tie_breaking_and_zero_copy_none() raises:
    var src = List[UInt8](length=300, fill=0)
    var prev = List[UInt8](length=300, fill=0)
    var best = List[UInt8](length=300, fill=0xA5)
    var cand = List[UInt8](length=300, fill=0x5A)
    var chosen = filter_row_adaptive(4, rptr(prev), True, rptr(src), best, cand, 300)
    assert_equal(chosen, F_NONE)
    for i in range(300):
        assert_equal(best[i], UInt8(0xA5))
        assert_equal(cand[i], UInt8(0x5A))

    var tie_prev: List[UInt8] = [3, 1]
    var tie_src: List[UInt8] = [2, 2]
    var b = List[UInt8](length=2, fill=0)
    var c = List[UInt8](length=2, fill=0)
    chosen = filter_row_adaptive(1, rptr(tie_prev), True, rptr(tie_src), b, c, 2)
    assert_equal(chosen, F_SUB)
    var want: List[UInt8] = [2, 0]
    assert_bytes_equal(b, want)

    var vals: List[UInt8] = [0, 1, 2, 127, 128, 129, 254, 255]
    for a in range(8):
        for bb in range(8):
            var s: List[UInt8] = [vals[a], vals[bb]]
            assert_matches_ref(1, List[UInt8](), s)
            for p0 in range(8):
                for p1 in range(8):
                    var pv: List[UInt8] = [vals[p0], vals[p1]]
                    assert_matches_ref(1, pv, s)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
