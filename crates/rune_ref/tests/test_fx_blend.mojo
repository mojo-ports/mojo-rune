# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/tests/fx_blend.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# MARKER (needs a rune_gpu device: the upstream test is behind the `gpu` feature and renders soft
# glow through FxRenderer and Offscreen, then compares against rune_ref.blend; not run here):
#   soft_glow_coverage_matches_reference_blending_in_both_spaces

from std.testing import TestSuite


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
