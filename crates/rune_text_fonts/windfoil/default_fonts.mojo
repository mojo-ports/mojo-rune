# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/default_fonts.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Direct native Inter face loading, using collection/matching.rs for the three static faces."""
from rune_font.sfnt import FontRef
from std.math import isfinite


def inter_weight(weight: Float32) -> Int:
    # CSS Fonts 4 searches upward to 500 between 400 and 500,
    # and prefers a heavier face for requests above 500.
    if not isfinite(weight) or weight <= 400:
        return 400
    return 500 if weight <= 500 else 600


def load_inter(weight: Float32, assets: String = "upstream/src/crates/rune-text-fonts/assets") raises -> FontRef:
    var selected = inter_weight(weight)
    var name = String("Regular")
    if selected == 500:
        name = "Medium"
    elif selected == 600:
        name = "SemiBold"
    with open(assets + "/Inter-" + name + ".ttf", "r") as f:
        return FontRef(f.read_bytes(), 0)
