# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/mips.rs (scaled_dimensions only)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`scaled_dimensions`: fit `w x h` so the longest side is at most `max_px`.

Deviation: these pure functions are ported ahead of the rest of `mips.rs` (step 72) because the
decode, decoded-chain and block paths of step 71 need them: `scaled_dimensions`, the mip level
arithmetic (`mip_count_for`, `mip_dimensions`), and level selection (`select_mip_level_for_size`,
`pick_mip_level_for_size`). Step 72 should keep them here or re-export them.
"""

from std.math import floor
from rune_image.place import ImageFilter


def scaled_dimensions(w: Int, h: Int, max_px: Int) -> Tuple[Int, Int]:
    var longest = w if w > h else h
    if max_px == 0 or longest <= max_px:
        return (w, h)
    if w >= h:
        var nh = _clamp_round(Float64(h) * Float64(max_px) / Float64(w), max_px)
        return (max_px, nh)
    var nw = _clamp_round(Float64(w) * Float64(max_px) / Float64(h), max_px)
    return (nw, max_px)


def _clamp_round(v: Float64, max_px: Int) -> Int:
    var f = v
    var fl = floor(f)
    var r = fl + 1.0 if f - fl >= 0.5 else fl
    if r < 1.0:
        r = 1.0
    if r > Float64(max_px):
        r = Float64(max_px)
    return Int(r)


def round64(v: Float64) -> Float64:
    """Rust `f64::round`: half away from zero."""
    var a = v if v >= 0.0 else -v
    var f = floor(a)
    var r = f + 1.0 if a - f >= 0.5 else f
    return r if v >= 0.0 else -r


def mip_count_for(w0: Int, h0: Int) -> Int:
    """Rust `mip_count_for`: number of levels from `w0 x h0` down to `1 x 1`; 0 if either side is 0."""
    if w0 == 0 or h0 == 0:
        return 0
    var w = w0
    var h = h0
    var count = 1
    while w > 1 or h > 1:
        w = max(w // 2, 1)
        h = max(h // 2, 1)
        count += 1
    return count


def mip_dimensions(w0: Int, h0: Int, level: Int) -> Tuple[Int, Int]:
    """Rust `mip_dimensions`: dimensions of mip `level` for a `w0 x h0` base image."""
    var w = w0
    var h = h0
    for _ in range(level):
        if w == 1 and h == 1:
            break
        w = max(w // 2, 1)
        h = max(h // 2, 1)
    return (w, h)


def select_mip_level_for_size(w0: Int, h0: Int, drawn_w: Float32, drawn_h: Float32) -> Optional[Int]:
    """Rust `select_mip_level_for_size`: smallest prefiltered level whose size still covers `drawn`.

    `drawn` is clamped to `[1, base side]`; NaN behaves as `1.0`. `None` when either side is 0.
    """
    if w0 == 0 or h0 == 0:
        return None
    var w = w0
    var h = h0
    var tw = Float32(1.0) if drawn_w != drawn_w else _clamp_f32(drawn_w, Float32(1.0), Float32(w0))
    var th = Float32(1.0) if drawn_h != drawn_h else _clamp_f32(drawn_h, Float32(1.0), Float32(h0))
    var level = 0
    while w > 1 or h > 1:
        var nw = max(w // 2, 1)
        var nh = max(h // 2, 1)
        if Float32(nw) < tw or Float32(nh) < th:
            break
        w = nw
        h = nh
        level += 1
    return Optional[Int](level)


def pick_mip_level_for_size(w0: Int, h0: Int, drawn_w: Float32, drawn_h: Float32, filter: ImageFilter, limit: Int) -> Tuple[Int, Int, Int]:
    """Rust `pick_mip_level_for_size`: `(level, mip_w, mip_h)`, refined so the longer side is <= `limit`."""
    var level = 0
    if filter == ImageFilter.Linear:
        var sel = select_mip_level_for_size(w0, h0, drawn_w, drawn_h)
        level = sel.value() if sel else 0
    var d = mip_dimensions(w0, h0, level)
    var mw = d[0]
    var mh = d[1]
    while max(mw, mh) > limit and (mw > 1 or mh > 1):
        mw = max(mw // 2, 1)
        mh = max(mh // 2, 1)
        level += 1
    return (level, mw, mh)


def _clamp_f32(v: Float32, lo: Float32, hi: Float32) -> Float32:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v
