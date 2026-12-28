# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/vorbis/mdct.rs and
# crates/rune-audio/src/vorbis/residue.rs (shared types of part 153.22)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Checks the Vorbis shared types and free functions in `vorbis/shared_types_153_22.mojo` against
values printed by the Rust crate (scratch printer `print_153_22` in the scratchpad copy of
`rune-audio`, same inputs). Each value is a FNV-style hash over the exact bit patterns:
`h = (h * 31 + bits % 1000000007) % 1000000007`, so a match means identical bits.

Deviations from upstream:
- Rust `Imdct` fields are checked through the hashes of the same lists.
- Struct-level checks against parsed streams (`Codebook::parse`, `Floor1::parse`, `Residue::parse`)
  are deferred: parsing is in parts 153.24 and 153.25, which are not ported yet.
"""

from std.memory import bitcast
from std.testing import TestSuite, assert_equal, assert_false, assert_raises, assert_true

from rune_audio.vorbis.shared_types_153_22 import (
    Codebook,
    Floor1,
    HuffTree,
    Imdct,
    MAX_FLOOR1_VALUES,
    RESIDUE_FORMAT0,
    Residue,
    ResidueScratch,
    VQ_DENSE,
    VQ_NONE,
    apply_window,
    build_window_slope,
    imdct_new,
    imdct_transform,
    inverse_couple,
    overlap_add_and_save,
    residue_scratch_new,
)

comptime P: UInt64 = 1000000007


def fold_bits(h: UInt64, x: UInt64) -> UInt64:
    return (h * 31 + (x % P)) % P


def hash_f32(v: List[Float32]) -> UInt64:
    var h = UInt64(0)
    for i in range(len(v)):
        h = fold_bits(h, UInt64(bitcast[DType.uint32](v[i])))
    return h


def hash_f64(v: List[Float64]) -> UInt64:
    var h = UInt64(0)
    for i in range(len(v)):
        h = fold_bits(h, bitcast[DType.uint64](v[i]))
    return h


def hash_int(v: List[Int]) -> UInt64:
    var h = UInt64(0)
    for i in range(len(v)):
        h = fold_bits(h, UInt64(v[i]))
    return h


def lcg_vec(n: Int, mut state: UInt64) -> List[Float32]:
    var out = List[Float32]()
    for _ in range(n):
        state = (state * 1103515245 + 12345) % 2147483648
        out.append(Float32(Float64(state) / 2147483648.0 * 2.0 - 1.0))
    return out^


def test_imdct_fields_match_rust() raises:
    var imd64 = imdct_new(64)
    assert_equal(imd64.n, 64)
    assert_equal(len(imd64.tw_re), 16)
    assert_equal(hash_f64(imd64.tw_re), UInt64(549167640))
    assert_equal(hash_f64(imd64.tw_im), UInt64(673537268))
    assert_equal(len(imd64.fft_re), 8)
    assert_equal(hash_f64(imd64.fft_re), UInt64(701234795))
    assert_equal(hash_f64(imd64.fft_im), UInt64(690520571))
    assert_equal(hash_int(imd64.bitrev), UInt64(9507369))
    assert_equal(hash_f64(imd64.buf_re), UInt64(0))
    assert_equal(hash_f64(imd64.buf_im), UInt64(0))
    var imd256 = imdct_new(256)
    assert_equal(len(imd256.tw_re), 64)
    assert_equal(hash_f64(imd256.tw_re), UInt64(561656137))
    assert_equal(hash_f64(imd256.tw_im), UInt64(407443404))
    assert_equal(hash_f64(imd256.fft_re), UInt64(426342492))
    assert_equal(hash_f64(imd256.fft_im), UInt64(887774612))
    assert_equal(hash_int(imd256.bitrev), UInt64(128449481))


def test_imdct_rejects_bad_sizes() raises:
    with assert_raises(contains="InvalidHeader"):
        _ = imdct_new(32)
    with assert_raises(contains="InvalidHeader"):
        _ = imdct_new(96)


def test_window_slope_matches_rust() raises:
    assert_equal(hash_f32(build_window_slope(64)), UInt64(998635869))
    assert_equal(hash_f32(build_window_slope(256)), UInt64(911396586))
    var w1024 = build_window_slope(1024)
    assert_equal(len(w1024), 1024)
    assert_equal(hash_f32(w1024), UInt64(154205016))


def test_imdct_transform_matches_rust() raises:
    var state64 = UInt64(7)
    var imd64 = imdct_new(64)
    var spec64 = lcg_vec(32, state64)
    var out64 = List[Float32]()
    for _ in range(64):
        out64.append(0.0)
    imdct_transform(imd64, spec64, 0, out64, 0)
    assert_equal(hash_f32(out64), UInt64(649245770))

    var state256 = UInt64(7)
    var imd256 = imdct_new(256)
    var spec256 = lcg_vec(128, state256)
    var out256 = List[Float32]()
    for _ in range(256):
        out256.append(0.0)
    imdct_transform(imd256, spec256, 0, out256, 0)
    assert_equal(hash_f32(out256), UInt64(932781435))


def test_apply_window_matches_rust() raises:
    var n = 256
    var short = build_window_slope(64)
    var long = build_window_slope(n)
    var expected = List[UInt64]()
    expected.append(UInt64(882523731))
    expected.append(UInt64(768922562))
    expected.append(UInt64(665537795))
    expected.append(UInt64(462252995))
    # (long, prev_flag, next_flag, has_long) per case, as in the Rust printer
    var cases_long = List[Bool]()
    var cases_prev = List[Bool]()
    var cases_next = List[Bool]()
    var cases_has = List[Bool]()
    cases_long.append(False)
    cases_prev.append(False)
    cases_next.append(False)
    cases_has.append(False)
    cases_long.append(True)
    cases_prev.append(False)
    cases_next.append(True)
    cases_has.append(True)
    cases_long.append(True)
    cases_prev.append(True)
    cases_next.append(False)
    cases_has.append(True)
    cases_long.append(True)
    cases_prev.append(True)
    cases_next.append(True)
    cases_has.append(False)
    for idx in range(4):
        var state = UInt64(11 + idx)
        var s = lcg_vec(n, state)
        apply_window(s, 0, n, cases_long[idx], cases_prev[idx], cases_next[idx], 64, short, long, cases_has[idx])
        assert_equal(hash_f32(s), expected[idx])


def test_overlap_add_matches_rust() raises:
    var max_half = 128
    var channels = 2
    var bs1 = 256
    var state = UInt64(99)
    var prev_right = lcg_vec(channels * max_half, state)
    var time = lcg_vec(channels * bs1, state)
    var out = List[Float32]()
    overlap_add_and_save(prev_right, True, 64, time, 256, channels, max_half, bs1, out)
    assert_equal(len(out), 160)
    assert_equal(hash_f32(out), UInt64(168934848))
    assert_equal(hash_f32(prev_right), UInt64(196997363))

    var out2 = List[Float32]()
    overlap_add_and_save(prev_right, False, 0, time, 256, channels, max_half, bs1, out2)
    assert_equal(len(out2), 0)
    assert_equal(hash_f32(prev_right), UInt64(196997363))


def test_inverse_couple_matches_rust() raises:
    var state = UInt64(5)
    var spec = lcg_vec(64, state)
    var mags = List[Int]()
    mags.append(0)
    mags.append(2)
    var angs = List[Int]()
    angs.append(1)
    angs.append(3)
    inverse_couple(mags, angs, 16, 16, spec)
    assert_equal(hash_f32(spec), UInt64(979244059))


def test_struct_shapes() raises:
    # Struct-level parse checks are deferred (parsers live in 153.24 and 153.25).
    var tree = HuffTree(List[Int](), False)
    var cb = Codebook(1, 2, tree^, VQ_NONE, False, List[Float32]())
    assert_false(cb.has_vq())
    var cb2 = Codebook(1, 2, HuffTree(List[Int](), False), VQ_DENSE, False, List[Float32]())
    assert_true(cb2.has_vq())
    assert_equal(MAX_FLOOR1_VALUES, 65)
    var scratch = residue_scratch_new()
    assert_equal(len(scratch.classifications), 0)
    assert_equal(len(scratch.interleaved), 0)
    var res = Residue(RESIDUE_FORMAT0, 0, 0, 0, 0, 0, 0, List[Int]())
    assert_equal(res.kind, RESIDUE_FORMAT0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
