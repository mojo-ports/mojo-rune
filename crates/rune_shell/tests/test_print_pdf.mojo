# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/print/pdf_tests.rs (4 tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""PDF encoder tests of print/pdf.rs (step 121.18, upstream `pdf_tests.rs`).

Ported: none of the 4 upstream tests yet.
Not ported, reason: all 4 tests call the PDF encoder directly (`rgba_to_rgb_on_white`,
`rgba_to_rgb_on_white_into`, `rle_encode`, `rle_encode_into`, `rle_decode`, `encode_pages`)
and build `PrintPage` / `PrintOptions` values from upstream print.rs. The Mojo port has no
`print/pdf.mojo` and no `print` types yet; the print types belong to the step 121.3 print
part, which is open. They need no threads, unwinding, GPU or window server, so they can be
ported once those modules exist:
  - rgba_to_rgb_bulk_white_and_transparent_parity
  - rgba_to_rgb_scratch_reuses_capacity_without_bleed
  - rle_bounded_parity_and_early_abort
  - encode_pages_multipage_matches_single_page_streams
Reference helper `over_white` already exists in rune_image (crates/rune_image/pixels/convert.mojo).
"""

from std.testing import TestSuite


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
