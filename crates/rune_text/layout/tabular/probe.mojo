# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/tabular/probe.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""TextSystem-free candidate checks for tabular probe extraction.

The complete snapshot needs atlas `Face` values and glyph emission, which belongs to the 50.1
TextSystem adapter. This file keeps the owner-independent shape gate in the current step.
"""

from std.collections import Optional
from std.memory import bitcast

from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.views.mod import get


@fieldwise_init
struct ProbeHeader(Copyable, ImplicitlyCopyable):
    var full_width_bits: UInt32
    var width_bits: UInt32
    var height_bits: UInt32
    var line_height_bits: UInt32
    var baseline_bits: UInt32
    var text_len: UInt


def probe_header(
    mut layout: BrokenParagraph, expected_len: UInt
) -> Optional[ProbeHeader]:
    """Return stable single-line metric bits when `layout` meets the probe's outer gate."""
    if (
        len(layout.lines) != 1
        or layout.shaped.base_level.is_rtl()
        or len(layout.shaped.inline_boxes) != 0
    ):
        return None
    var line = get(layout, 0)
    if not line:
        return None
    var view = line.value()
    if view.text_range() != (Int(0), Int(expected_len)):
        return None
    var metrics = view.metrics()
    return Optional[ProbeHeader](
        ProbeHeader(
            bitcast[DType.uint32](layout.full_width),
            bitcast[DType.uint32](layout.width),
            bitcast[DType.uint32](layout.height),
            bitcast[DType.uint32](metrics.line_height),
            bitcast[DType.uint32](metrics.baseline),
            expected_len,
        )
    )
