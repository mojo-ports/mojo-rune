# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/tests/integration/in_layer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# MARKERS: all 19 upstream tests render through the rune::render Harness (rune_gpu device, offscreen
# frames, pixel readback). None is ported yet; each needs a device, so none runs here.
#   fill_in_a_faded_rounded_layer_matches_the_plain_fill_faded
#   fills_match_across_blend_modes_when_opaque
#   faint_occlusion_keeps_the_glow_lit_in_gamma_blend
#   grain_is_symmetric_in_both_blend_modes
#   slot_scale_scales_effect_lengths_and_radii_without_bleed
#   fill_under_a_rounded_scroll_container_clips_without_a_layer
#   backdrop_slots_blur_background_and_stack_glass_over_glass_in_painter_order
#   backdrop_origin_tracks_fractional_scale_scroll_live_offset_and_nested_layers
#   negative_layer_origins_copy_the_visible_region_at_all_window_edges
#   backdrop_slot_in_an_isolated_layer_reads_and_blurs_that_layers_target
#   srgb_blend_decodes_backdrop_without_double_encoding_on_frame_and_layer_targets
#   plastic_matches_across_blend_modes
#   fx_blend_modes_over_cream_paper_and_fallback_without_backdrop
#   lens_veil_mixes_tint_under_rim_light_and_scales_with_presence
#   lens_frost_sigma_widens_blur_monotonically_above_18_pt
#   self_fading_frosted_glass_samples_real_backdrop_while_fading_ancestor_stays_backdrop_root
#   lens_preserve_backdrop_alpha_keeps_veil_alpha_in_both_blend_modes
#   set_layer_backdrop_preserves_source_texture_view
#   (all rune_gpu device, Harness snapshots)

from std.testing import TestSuite


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
