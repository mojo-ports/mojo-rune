# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/tests/integration/blur_slots.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# MARKERS (need a rune_gpu device, the blur slot pipeline and offscreen readback; not run here):
#   twelve_frosted_lenses_all_blur_their_backdrop                  (rune_gpu device)
#   twenty_four_mixed_sigma_lenses_and_fluted_glass_all_blur       (rune_gpu device)
#   repeated_and_exact_mip_weights_exceed_256_lenses_without_fallback (rune_gpu device)
#   distinct_weights_past_blur_slots_fall_back_gracefully_and_reset_next_frame (rune_gpu device)
#   twelve_frosted_lenses_through_draw_with_backdrop               (rune_gpu device)

from std.testing import TestSuite


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
