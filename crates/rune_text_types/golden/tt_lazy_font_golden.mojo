# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_lazy_font import LazyFont
from std.math import nan


def emit(label: String, value: Bool):
    print(label, UInt8(value))


def main():
    var font = LazyFont.for_family("Noto Sans", "/fonts/noto.woff2")
    font.set_weight_range(500.0, 700.0)
    font.set_italic(False)
    emit("family_exact", font.matches_family("Noto Sans"))
    emit("family_ascii_case", font.matches_family("nOtO sAnS"))
    emit("family_miss", font.matches_family("Noto Sans CJK"))
    emit("weight_low_out", font.matches_weight(499.0))
    emit("weight_low_edge", font.matches_weight(500.0))
    emit("weight_high_edge", font.matches_weight(700.0))
    emit("weight_high_out", font.matches_weight(701.0))
    emit("weight_nan", font.matches_weight(nan[DType.float32]()))
    emit("italic_requested", font.matches_italic(False))
    emit("upright_rejected", font.matches_italic(True))
    emit("empty_ranges_any", font.matches_codepoint(UInt32(0x10FFFF)))
    var ranges: List[Tuple[UInt32, UInt32]] = [(UInt32(0x3000), UInt32(0x303F)), (UInt32(0x4E00), UInt32(0x9FFF))]
    var fallback = LazyFont.for_ranges("/fonts/cjk.woff2", Span(ranges))
    emit("fallback_family_any", fallback.matches_family("Anything"))
    emit("range_first_edge", fallback.matches_codepoint(UInt32(0x3000)))
    emit("range_gap", fallback.matches_codepoint(UInt32(0x3040)))
    emit("range_last_edge", fallback.matches_codepoint(UInt32(0x9FFF)))
    emit("unbounded_weight", fallback.matches_weight(100.0))
    emit("unbounded_italic", fallback.matches_italic(True))
