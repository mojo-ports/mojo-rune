# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/aac/codebooks.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Step 153.3: AAC codebook tests for `rune_audio.aac.codebooks`.

Upstream tests (rune-audio src/aac/codebooks.rs, 1 inline test) status:
- `build_and_clone_share_cached_tables` NOT ported: it asserts pointer identity (`core::ptr::eq`) of the
  `Rc`-cached tables across `Codebooks::build()` and `clone()`. Mojo `List` values have no shared-pointer
  identity to compare, so the assertion has no equivalent here.
  Substitute `test_build_is_deterministic` below checks that two `build_codebooks()` calls produce equal
  table contents. It does not replace the pointer-identity check.

src/aac/ics.rs has no inline tests (its test lines are covered by tests/aac.rs in step 153.27).
Golden `golden/aac_codebooks/` is not written in this pass (it needs a Rust scratch printer run).
"""

from std.testing import TestSuite, assert_equal, assert_true

from rune_audio.aac.codebooks import NUM_CODEBOOKS, POW43_LEN, build_codebooks


def test_build_is_deterministic() raises:
    var first = build_codebooks()
    var second = build_codebooks()
    assert_equal(len(first.roots), NUM_CODEBOOKS)
    assert_equal(len(first.pow43), POW43_LEN)
    assert_equal(len(first.normal_scf), 256)
    assert_equal(len(first.intensity_scf), 256)
    assert_equal(len(first.nodes), len(second.nodes))
    for i in range(len(first.roots)):
        assert_equal(first.roots[i], second.roots[i])
    for i in range(len(first.nodes)):
        assert_equal(first.nodes[i], second.nodes[i])
    for i in range(len(first.pow43)):
        assert_true(first.pow43[i] == second.pow43[i])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
