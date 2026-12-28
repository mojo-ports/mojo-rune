# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/css/mod.rs
# (the define_props! table, PropId::from_name and from_name_ascii_case_insensitive).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Closed set of SVG presentation attributes that participate in the CSS cascade.

A PropId is an Int index into PROP_NAMES (Rust discriminant). NO_PROP stands for None.
"""

comptime NO_PROP: Int = -1
comptime MAX_PROP_NAME_LEN = 32
comptime PROP_COUNT = 43

comptime PROP_FONT_SIZE = 0
comptime PROP_COLOR = 1
comptime PROP_FILL = 2
comptime PROP_FILL_OPACITY = 3
comptime PROP_FILL_RULE = 4
comptime PROP_CLIP_RULE = 5
comptime PROP_STROKE = 6
comptime PROP_STROKE_OPACITY = 7
comptime PROP_STROKE_WIDTH = 8
comptime PROP_STROKE_LINECAP = 9
comptime PROP_STROKE_LINEJOIN = 10
comptime PROP_STROKE_MITERLIMIT = 11
comptime PROP_STROKE_DASHARRAY = 12
comptime PROP_STROKE_DASHOFFSET = 13
comptime PROP_VISIBILITY = 14
comptime PROP_PAINT_ORDER = 15
comptime PROP_SHAPE_RENDERING = 16
comptime PROP_MARKER = 17
comptime PROP_MARKER_START = 18
comptime PROP_MARKER_MID = 19
comptime PROP_MARKER_END = 20
comptime PROP_FONT_FAMILY = 21
comptime PROP_FONT_WEIGHT = 22
comptime PROP_FONT_STYLE = 23
comptime PROP_TEXT_ANCHOR = 24
comptime PROP_DOMINANT_BASELINE = 25
comptime PROP_LETTER_SPACING = 26
comptime PROP_OPACITY = 27
comptime PROP_MIX_BLEND_MODE = 28
comptime PROP_DISPLAY = 29
comptime PROP_VECTOR_EFFECT = 30
comptime PROP_CLIP_PATH = 31
comptime PROP_MASK = 32
comptime PROP_FILTER = 33
comptime PROP_ISOLATION = 34
comptime PROP_MASK_TYPE = 35
comptime PROP_STOP_COLOR = 36
comptime PROP_STOP_OPACITY = 37
comptime PROP_FLOOD_COLOR = 38
comptime PROP_FLOOD_OPACITY = 39
comptime PROP_WORD_SPACING = 40
comptime PROP_COLOR_INTERPOLATION_FILTERS = 41
comptime PROP_OVERFLOW = 42


def prop_names() -> List[String]:
    var n = List[String]()
    n.append("font-size")
    n.append("color")
    n.append("fill")
    n.append("fill-opacity")
    n.append("fill-rule")
    n.append("clip-rule")
    n.append("stroke")
    n.append("stroke-opacity")
    n.append("stroke-width")
    n.append("stroke-linecap")
    n.append("stroke-linejoin")
    n.append("stroke-miterlimit")
    n.append("stroke-dasharray")
    n.append("stroke-dashoffset")
    n.append("visibility")
    n.append("paint-order")
    n.append("shape-rendering")
    n.append("marker")
    n.append("marker-start")
    n.append("marker-mid")
    n.append("marker-end")
    n.append("font-family")
    n.append("font-weight")
    n.append("font-style")
    n.append("text-anchor")
    n.append("dominant-baseline")
    n.append("letter-spacing")
    n.append("opacity")
    n.append("mix-blend-mode")
    n.append("display")
    n.append("vector-effect")
    n.append("clip-path")
    n.append("mask")
    n.append("filter")
    n.append("isolation")
    n.append("mask-type")
    n.append("stop-color")
    n.append("stop-opacity")
    n.append("flood-color")
    n.append("flood-opacity")
    n.append("word-spacing")
    n.append("color-interpolation-filters")
    n.append("overflow")
    return n^


def prop_from_name(name: String) -> Int:
    """Exact lowercase SVG presentation attribute or CSS property name; NO_PROP if unknown."""
    var names = prop_names()
    for i in range(len(names)):
        if names[i] == name:
            return i
    return NO_PROP


def prop_from_name_ascii_case_insensitive(name: String) -> Int:
    var direct = prop_from_name(name)
    if direct != NO_PROP:
        return direct
    var bytes = name.as_bytes()
    if len(bytes) > MAX_PROP_NAME_LEN:
        return NO_PROP
    var has_upper = False
    for b in bytes:
        if b >= 128:
            return NO_PROP
        if 65 <= b <= 90:
            has_upper = True
    if not has_upper:
        return NO_PROP
    var lower = List[UInt8]()
    for b in bytes:
        if 65 <= b <= 90:
            lower.append(b + 32)
        else:
            lower.append(b)
    return prop_from_name(String(unsafe_from_utf8=lower))
