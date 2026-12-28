# STAND-IN (step 69 not ported). Mirrors crates/rune-svg/src/blit/pixmap.rs `pub enum BlendMode` and
# its `parse` (CSS mix-blend-mode keywords). The rasterizer and Pixmap are not ported; the compile
# module only needs the blend-mode identity and the keyword table.
# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/pixmap.rs (BlendMode only).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Blend mode stand-in: BM_* ids and blend_mode_parse (Rust BlendMode::parse)."""

from rune_svg.svg_bytes import trim, eq_ignore_ascii_case

comptime BM_NORMAL: Int = 0
comptime BM_MULTIPLY: Int = 1
comptime BM_SCREEN: Int = 2
comptime BM_OVERLAY: Int = 3
comptime BM_DARKEN: Int = 4
comptime BM_LIGHTEN: Int = 5
comptime BM_COLOR_DODGE: Int = 6
comptime BM_COLOR_BURN: Int = 7
comptime BM_HARD_LIGHT: Int = 8
comptime BM_SOFT_LIGHT: Int = 9
comptime BM_DIFFERENCE: Int = 10
comptime BM_EXCLUSION: Int = 11


def blend_mode_parse(s: String) -> Int:
    """Returns the BM_* id for a CSS keyword (case-insensitive), or -1 when unknown."""
    var t = trim(s)
    var names = List[String]()
    names.append("normal")
    names.append("multiply")
    names.append("screen")
    names.append("overlay")
    names.append("darken")
    names.append("lighten")
    names.append("color-dodge")
    names.append("color-burn")
    names.append("hard-light")
    names.append("soft-light")
    names.append("difference")
    names.append("exclusion")
    for i in range(len(names)):
        if eq_ignore_ascii_case(t, names[i]):
            return i
    return -1
