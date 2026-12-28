# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/aac/imdct.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Step 153.2: AAC IMDCT tests for `rune_audio.aac.imdct`.

Upstream inline test `shared_tables_are_reused_and_scratch_stays_private` (imdct.rs, `#[cfg(feature = "std")]`)
is ported in value form only:
- Ported: Imdct::build validates the block length (raises for 12, 8192 * 2 and non powers of two); a
  standalone build of each size gives the table length `n`; a cloned Imdct keeps its own scratch buffers
  (value copy: a transform on the clone does not change the original's buffers); two Dsp instances
  produce identical output for the same input and do not share scratch (feeding one leaves the other's
  delay state untouched).
- Not ported: the pointer-identity assertions (`core::ptr::eq` on `shared`, `plan_long`, `plan_short`,
  `tables.as_tables()`, `buf_re.as_ptr()`) and the `ImdctTablesRef::Owned` variant check. Mojo has no
  shared cached plan here (`Dsp` builds its own `Imdct`), so there is no pointer to compare, and the
  `std` feature gate has no Mojo equivalent.

Golden `golden/aac_imdct/` is written (Rust driver `golden/aac_imdct/rust`, Mojo driver
`golden/aac_imdct/aac_imdct_golden.mojo`): diff 0 over block lengths 16, 64, 256, 2048 and the 8192/12 validation.
"""

from std.testing import TestSuite, assert_equal, assert_true, assert_false, assert_raises

from rune_audio.aac.imdct import Dsp, Imdct, SHAPE_SINE, WIN_ONLY_LONG, FRAME_SAMPLES


def test_build_validates_block_length() raises:
    with assert_raises(contains="InvalidData"):
        _ = Imdct.build(12)
    with assert_raises(contains="InvalidData"):
        _ = Imdct.build(8192 * 2)
    with assert_raises(contains="InvalidData"):
        _ = Imdct.build(24)
    var small = Imdct.build(16)
    assert_equal(small.tables.n, 16)


def test_standalone_sizes_plan_their_own_length() raises:
    var long_plan = Imdct.build(2048)
    var short_plan = Imdct.build(256)
    var dynamic_plan = Imdct.build(64)
    assert_equal(long_plan.tables.n, 2048)
    assert_equal(short_plan.tables.n, 256)
    assert_equal(dynamic_plan.tables.n, 64)
    assert_equal(len(short_plan.buf_re), 256 // 4)
    assert_equal(len(long_plan.buf_im), 2048 // 4)


def test_clone_keeps_private_scratch() raises:
    var original = Imdct.build(256)
    var clone = original.copy()
    var spec = List[Float32]()
    for i in range(128):
        spec.append(Float32(i % 7) * 0.25)
    var out = List[Float32]()
    for _ in range(256):
        out.append(0.0)
    clone.transform(spec, out, 1.0 / 256.0)
    # The clone's scratch changed; the original's scratch must still be all zero.
    var any_nonzero = False
    for v in original.buf_re:
        if v != 0.0:
            any_nonzero = True
    assert_false(any_nonzero)


def test_dsp_instances_match_and_stay_isolated() raises:
    var a = Dsp()
    var b = Dsp()
    var coeffs = List[Float32]()
    for i in range(FRAME_SAMPLES):
        coeffs.append(Float32((i * 37) % 101) / 101.0 - 0.5)
    var delay_a = List[Float32]()
    var delay_b = List[Float32]()
    for _ in range(FRAME_SAMPLES):
        delay_a.append(0.0)
        delay_b.append(0.0)
    var pcm_a = a.synth(coeffs, delay_a, WIN_ONLY_LONG, SHAPE_SINE, SHAPE_SINE)
    var pcm_b = b.synth(coeffs, delay_b, WIN_ONLY_LONG, SHAPE_SINE, SHAPE_SINE)
    assert_equal(len(pcm_a), FRAME_SAMPLES)
    for i in range(FRAME_SAMPLES):
        assert_true(pcm_a[i] == pcm_b[i])
        assert_true(delay_a[i] == delay_b[i])

    # Running `a` again must not change what `b` holds for its own scratch.
    var before = b.pcm_long.copy()
    _ = a.synth(coeffs, delay_a, WIN_ONLY_LONG, SHAPE_SINE, SHAPE_SINE)
    for i in range(len(before)):
        assert_true(before[i] == b.pcm_long[i])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
