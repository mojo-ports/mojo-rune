# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_text_fonts.sysfont_msyh_weight_bits import msyh_weight_bit
from rune_text_fonts.sysfont_segoe_style_bits import segoe_style_bit


def aggregate_windows_span_style_masks(
    base_weight: Float32,
    base_italic: Bool,
    spans: List[Tuple[Optional[Float32], Bool]],
) -> Tuple[UInt8, UInt16]:
    """Union requested MSYH weight and Segoe style bits across base and span styles."""
    var msyh = msyh_weight_bit(base_weight)
    var segoe = segoe_style_bit(base_weight, base_italic)
    var has_weight = False
    var has_italic = False
    for span_weight, span_italic in spans:
        if span_weight:
            has_weight = True
            msyh |= msyh_weight_bit(span_weight.value())
            segoe |= segoe_style_bit(span_weight.value(), base_italic or span_italic)
        if span_italic:
            has_italic = True
            var effective_weight = span_weight.value() if span_weight else base_weight
            segoe |= segoe_style_bit(effective_weight, True)
    if has_weight and has_italic:
        for span_weight, _ in spans:
            if span_weight:
                segoe |= segoe_style_bit(span_weight.value(), True)
    return (msyh, segoe)
