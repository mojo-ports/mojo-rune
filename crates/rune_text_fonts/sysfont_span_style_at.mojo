# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def windows_span_style_at(
    base_weight: Float32,
    base_italic: Bool,
    spans: List[Tuple[UInt32, UInt32, Optional[Float32], Bool]],
    at: UInt32,
) -> Tuple[Float32, Bool]:
    """Resolve the last covering weight span and whether an italic span covers this byte."""
    var weight = base_weight
    var italic = base_italic
    for start, end, span_weight, span_italic in spans:
        if start <= at and at < end:
            if span_weight:
                weight = span_weight.value()
            if span_italic:
                italic = True
    return (weight, italic)
