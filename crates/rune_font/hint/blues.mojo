# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/blues.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Vertical blue-zone metric extraction and overshoot snapping for light autohinting.

Deviations:
- Rust `[BlueZone; MAX_BLUE_ZONES]` is `List[BlueZone]` of length 6; `zone_count` gives the used
  prefix, as in Rust.
- Rust `GlyphScratch::with_font_id` (a per-font cache key scope) is not ported; the glyph scratch
  is a plain local value.
- Rust `BboxSink` over `outline_glyph` is `BboxOnly`, which accumulates the control-point bounding
  box with `include_bbox`.
- Rust `mvar.delta(tag, coords)` is `Mvar.delta`; the same tags (`HDSC`, `XHGT`, `CPHT`, `HASC`).
- Rust `Option` chains are written with explicit `Optional` tests.
- Median sorts use `small_sort_unstable` (sort.mojo) to match Rust tie order.
"""
from std.math import isfinite
from rune_font.be import *
from rune_font.cmap import Cmap
from rune_font.glyf import GlyphScratch
from rune_font.cff import CffScratch
from rune_font.outline import OutlineSink, Rect, include_bbox
from rune_font.outline_glyph import outline_glyph, has_non_zero_coords
from rune_font.sfnt import FontRef
from rune_font.mvar import HASC, HDSC, XHGT, CPHT, Mvar
from rune_font.metrics import Os2, Hhea
from rune_font.hint.sort import FloatKey, LessKey, small_sort_unstable, total_lt_f32

comptime MAX_BLUE_ZONES = 6
comptime DEFAULT_BLUE_SCALE_1000: Float32 = 0.039625
comptime OVERSHOOT_CUTOFF_PX: Float32 = 0.75
comptime BLUE_FUZZ_PX: Float32 = 0.25
comptime MAX_OVERSHOOT_EM_FRAC: Float32 = 0.08


@fieldwise_init
struct BlueZone(Copyable, ImplicitlyCopyable):
    """Vertical alignment zone (baseline, x-height, cap-height, ascender, or descender)."""
    var ref_y: Float32
    var shoot_y: Float32
    var fitted_ref: Float32
    var fitted_shoot: Float32
    var top: Bool
    var active: Bool


def blue_zone_default() -> BlueZone:
    return BlueZone(0.0, 0.0, 0.0, 0.0, False, False)


@fieldwise_init
struct ZoneOrderKey(Copyable, ImplicitlyCopyable, LessKey):
    var ref_y: Float32
    var idx: Int

    def lt(self, other: Self) -> Bool:
        return total_lt_f32(self.ref_y, other.ref_y)


struct AutoHintMetrics(Copyable):
    var zones: List[BlueZone]
    var zone_count: Int
    var scale: Float32
    var ppem: Float32
    var blue_scale: Float32
    var suppress_overshoot: Bool

    def __init__(
        out self,
        var zones: List[BlueZone],
        zone_count: Int,
        scale: Float32,
        ppem: Float32,
        blue_scale: Float32,
        suppress_overshoot: Bool,
    ):
        self.zones = zones^
        self.zone_count = zone_count
        self.scale = scale
        self.ppem = ppem
        self.blue_scale = blue_scale
        self.suppress_overshoot = suppress_overshoot

    def blue_zones_len(self) -> Int:
        return self.zone_count


struct BboxOnly(OutlineSink, Copyable):
    var bbox: Optional[Rect]

    def __init__(out self):
        self.bbox = Optional[Rect]()

    def move_to(mut self, x: Float32, y: Float32):
        include_bbox(self.bbox, x, y)

    def line_to(mut self, x: Float32, y: Float32):
        include_bbox(self.bbox, x, y)

    def quad_to(mut self, cx: Float32, cy: Float32, x: Float32, y: Float32):
        include_bbox(self.bbox, cx, cy)
        include_bbox(self.bbox, x, y)

    def curve_to(mut self, c1x: Float32, c1y: Float32, c2x: Float32, c2y: Float32, x: Float32, y: Float32):
        include_bbox(self.bbox, c1x, c1y)
        include_bbox(self.bbox, c2x, c2y)
        include_bbox(self.bbox, x, y)

    def close(mut self):
        pass


def _max_f32(a: Float32, b: Float32) -> Float32:
    """`f32::max` for non-NaN inputs."""
    return a if a >= b else b


def _min_f32(a: Float32, b: Float32) -> Float32:
    return a if a <= b else b


def autohint_metrics_finalize(
    var zones: List[BlueZone], count: Int, upem: Float32, ppem: Float32
) -> AutoHintMetrics:
    var scale = ppem / upem
    var default_scale = DEFAULT_BLUE_SCALE_1000 * (1000.0 / upem)
    var observed_os: Float32 = 0.0
    for i in range(count):
        var d = zones[i].shoot_y - zones[i].ref_y
        if d < 0.0:
            d = -d
        observed_os = _max_f32(observed_os, d)
    var blue_scale: Float32
    if observed_os > 1e-4:
        blue_scale = _min_f32(OVERSHOOT_CUTOFF_PX / observed_os, default_scale)
    else:
        blue_scale = default_scale
    var suppress = scale < blue_scale
    for i in range(count):
        var z = zones[i]
        var s_ref = z.ref_y * scale
        var s_shoot = z.shoot_y * scale
        z.fitted_ref = round_f32(s_ref)
        var gap = s_shoot - s_ref
        if gap < 0.0:
            gap = -gap
        z.active = suppress and gap < OVERSHOOT_CUTOFF_PX
        var raw_shoot = round_f32(s_shoot)
        if z.active:
            z.fitted_shoot = z.fitted_ref
        elif z.top:
            z.fitted_shoot = _max_f32(raw_shoot, z.fitted_ref)
        else:
            z.fitted_shoot = _min_f32(raw_shoot, z.fitted_ref)
        zones[i] = z
    var keys = List[ZoneOrderKey]()
    for i in range(count):
        keys.append(ZoneOrderKey(zones[i].ref_y, i))
    var sorted_zones = List[BlueZone]()
    small_sort_unstable(keys)
    for k in range(count):
        sorted_zones.append(zones[keys[k].idx])
    for k in range(count, len(zones)):
        sorted_zones.append(zones[k])
    return AutoHintMetrics(sorted_zones^, count, scale, ppem, blue_scale, suppress)


def autohint_metrics_from_units_per_em(units_per_em: UInt16, ppem: Float32) -> AutoHintMetrics:
    """Minimal fallback metrics containing only the baseline (`0`)."""
    var upem = Float32(max(Int(units_per_em), 1))
    var zones = List[BlueZone]()
    for _ in range(MAX_BLUE_ZONES):
        zones.append(blue_zone_default())
    return autohint_metrics_finalize(zones^, 1, upem, ppem)


def _sample_median_y(
    font: FontRef,
    cmap: Cmap,
    coords: List[Int16],
    chars: List[UInt32],
    use_max: Bool,
    mut scratch: GlyphScratch,
    mut cff: CffScratch,
) -> Optional[Float32]:
    var vals = List[FloatKey]()
    for i in range(len(chars)):
        if len(vals) >= 8:
            break
        var gid = cmap.map_codepoint(chars[i])
        if not gid:
            continue
        var sink = BboxOnly()
        var ok = True
        try:
            _ = outline_glyph(font, gid.value(), coords, scratch, cff, sink)
        except:
            ok = False
        if ok and sink.bbox:
            var rect = sink.bbox.value()
            var v = rect.y_max if use_max else rect.y_min
            if isfinite(v):
                vals.append(FloatKey(v))
    if len(vals) == 0:
        return None
    small_sort_unstable(vals)
    return vals[len(vals) // 2].v


def _clamp_overshoot(ref_y: Float32, candidate: Optional[Float32], top: Bool, max_os: Float32) -> Float32:
    if not candidate:
        return ref_y
    var c = candidate.value()
    var delta = c - ref_y if top else ref_y - c
    if delta > 0.0 and delta <= max_os:
        return c
    return ref_y


def _head_upem(font: FontRef) -> Float32:
    try:
        var h = font.head()
        return Float32(max(Int(h.units_per_em), 1))
    except:
        return 1000.0


def _opt_os2(font: FontRef) -> Optional[Os2]:
    try:
        return Optional[Os2](font.os2())
    except:
        return None


def _opt_hhea(font: FontRef) -> Optional[Hhea]:
    try:
        return Optional[Hhea](font.hhea())
    except:
        return None


def _opt_cmap(font: FontRef) -> Optional[Cmap]:
    try:
        return Optional[Cmap](font.cmap())
    except:
        return None


def _opt_mvar(font: FontRef, coords: List[Int16]) -> Optional[Mvar]:
    if not has_non_zero_coords(coords):
        return None
    try:
        return font.mvar()
    except:
        return None


def autohint_metrics_from_font(font: FontRef, ppem: Float32, coords: List[Int16]) -> AutoHintMetrics:
    """Computes vertical blue zones for `font` at `ppem` and normalized `coords`."""
    var upem = _head_upem(font)
    var max_os = upem * MAX_OVERSHOOT_EM_FRAC
    var mvar = _opt_mvar(font, coords)
    var os2_val = _opt_os2(font)
    var hhea_val = _opt_hhea(font)
    var cmap_val = _opt_cmap(font)

    var delta_hdsc = _delta(mvar, HDSC, coords)
    var delta_xhgt = _delta(mvar, XHGT, coords)
    var delta_cpht = _delta(mvar, CPHT, coords)
    var delta_hasc = _delta(mvar, HASC, coords)

    # descender fallback: OS/2 typo descender if < 0, else hhea descender if < 0
    var desc_fb = Optional[Float32]()
    if os2_val and os2_val.value().s_typo_descender < 0:
        desc_fb = Optional[Float32](Float32(Int(os2_val.value().s_typo_descender)) + delta_hdsc)
    elif hhea_val and hhea_val.value().descender < 0:
        desc_fb = Optional[Float32](Float32(Int(hhea_val.value().descender)) + delta_hdsc)
    var x_fb = Optional[Float32]()
    if os2_val and os2_val.value().sx_height:
        var v = os2_val.value().sx_height.value()
        if v > 0:
            x_fb = Optional[Float32](Float32(Int(v)) + delta_xhgt)
    var cap_fb = Optional[Float32]()
    if os2_val and os2_val.value().s_cap_height:
        var v = os2_val.value().s_cap_height.value()
        if v > 0:
            cap_fb = Optional[Float32](Float32(Int(v)) + delta_cpht)
    var asc_fb = Optional[Float32]()
    if os2_val and os2_val.value().s_typo_ascender > 0:
        asc_fb = Optional[Float32](Float32(Int(os2_val.value().s_typo_ascender)) + delta_hasc)
    elif hhea_val and hhea_val.value().ascender > 0:
        asc_fb = Optional[Float32](Float32(Int(hhea_val.value().ascender)) + delta_hasc)

    var min_sep = upem * 0.01
    var raw = List[BlueZone]()
    for _ in range(MAX_BLUE_ZONES):
        raw.append(blue_zone_default())
    var count = 0
    var scratch = GlyphScratch()
    var cff = CffScratch()

    # (flat chars, round chars, fallback, top)
    var flat_sets = List[List[UInt32]]()
    var round_sets = List[List[UInt32]]()
    var fallbacks = List[Optional[Float32]]()
    var tops = List[Bool]()
    flat_sets.append(_cps("pq"))
    round_sets.append(_cps("gj"))
    fallbacks.append(desc_fb)
    tops.append(False)
    flat_sets.append(List[UInt32]())
    round_sets.append(_cps("OCoec"))
    fallbacks.append(Optional[Float32](0.0))
    tops.append(False)
    flat_sets.append(_cps("xzvw"))
    round_sets.append(_cps("oecs"))
    fallbacks.append(x_fb)
    tops.append(True)
    flat_sets.append(_cps("HEFTI"))
    round_sets.append(_cps("OCGQ"))
    fallbacks.append(cap_fb)
    tops.append(True)
    flat_sets.append(_cps("bdfhkl"))
    round_sets.append(List[UInt32]())
    fallbacks.append(asc_fb)
    tops.append(True)

    for s in range(5):
        var top = tops[s]
        var sampled = Optional[Float32]()
        if cmap_val and len(flat_sets[s]) > 0:
            var m = _sample_median_y(font, cmap_val.value(), coords, flat_sets[s], top, scratch, cff)
            if m:
                var v = m.value()
                if (v > 0.0) if top else (v < 0.0):
                    sampled = Optional[Float32](v)
        var ref_y: Float32
        if sampled:
            ref_y = sampled.value()
        elif fallbacks[s]:
            ref_y = fallbacks[s].value()
        else:
            continue
        var os = Optional[Float32]()
        if cmap_val and len(round_sets[s]) > 0:
            os = _sample_median_y(font, cmap_val.value(), coords, round_sets[s], top, scratch, cff)
        var shoot_y = _clamp_overshoot(ref_y, os, top, max_os)
        var dup = False
        for k in range(count):
            var z = raw[k]
            var d = z.ref_y - ref_y
            if d < 0.0:
                d = -d
            if z.top == top and d <= min_sep:
                dup = True
                break
        if isfinite(ref_y) and isfinite(shoot_y) and count < MAX_BLUE_ZONES and not dup:
            raw[count] = BlueZone(ref_y, shoot_y, 0.0, 0.0, top, False)
            count += 1
    return autohint_metrics_finalize(raw^, count, upem, ppem)


def _delta(mvar: Optional[Mvar], tag: Tag, coords: List[Int16]) -> Float32:
    if not mvar:
        return 0.0
    var d = mvar.value().delta(tag, coords)
    return d.value() if d else 0.0


def _cps(s: StringLiteral) -> List[UInt32]:
    """ASCII characters of a literal as code points."""
    var out = List[UInt32]()
    for b in s.as_bytes():
        out.append(UInt32(b))
    return out^


def autohint_snap_blue(metrics: AutoHintMetrics, y_px: Float32, top: Bool) -> Optional[Float32]:
    """Snaps a scaled pixel `y_px` to the closest matching blue zone for `top` edges."""
    if not isfinite(y_px):
        return None
    var best_dist: Float32 = 1e30
    var best_target = Optional[Float32]()
    for i in range(metrics.zone_count):
        var z = metrics.zones[i]
        if z.top != top:
            continue
        var s_ref = z.ref_y * metrics.scale
        var s_shoot = z.shoot_y * metrics.scale
        var shoot_gap = z.shoot_y - z.ref_y
        if shoot_gap < 0.0:
            shoot_gap = -shoot_gap
        var has_shoot = shoot_gap > 1e-4
        var outward: Float32
        if has_shoot:
            var reach_g = s_shoot - s_ref
            if reach_g < 0.0:
                reach_g = -reach_g
            var reach = reach_g + BLUE_FUZZ_PX
            if z.active:
                outward = _min_f32(reach, OVERSHOOT_CUTOFF_PX)
            else:
                outward = reach
        elif z.active:
            outward = OVERSHOOT_CUTOFF_PX
        else:
            outward = BLUE_FUZZ_PX
        var delta = y_px - s_ref if top else s_ref - y_px
        if delta < -BLUE_FUZZ_PX or delta > outward:
            continue
        var dist = delta
        if dist < 0.0:
            dist = -dist
        if dist < best_dist:
            best_dist = dist
            var d_shoot = y_px - s_shoot
            if d_shoot < 0.0:
                d_shoot = -d_shoot
            var d_ref = y_px - s_ref
            if d_ref < 0.0:
                d_ref = -d_ref
            var use_shoot = (not z.active) and has_shoot and d_shoot < d_ref
            best_target = Optional[Float32](z.fitted_shoot if use_shoot else z.fitted_ref)
    return best_target
