# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/hidden_axes.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""A variable font's hidden axes at a weight, as its named instances set them (SF Mono's and SF
Italic's `YAXS`): interpolated along `wght` between the nearest instances and held at the ends,
only axes off their default."""

from std.memory import bitcast
from rune_font.be import fixed_to_f32
from rune_text_types.engine_types import ByteTag, Variation
from rune_font.fvar import Fvar
from rune_font.sfnt import FontRef

comptime TAG_WGHT = UInt32(0x77676874)


def f32_sort_key(v: Float32) -> UInt32:
    var bits = bitcast[DType.uint32](v)
    var mask = UInt32(0xFFFFFFFF) if (bits & (UInt32(1) << 31)) != 0 else (UInt32(1) << 31)
    return bits ^ mask


@fieldwise_init
struct _Point(Copyable):
    var weight: Float32
    var hidden: List[Float32]


def _tag_bytes(t: UInt32) -> ByteTag:
    return ByteTag(UInt8((t >> 24) & 255), UInt8((t >> 16) & 255), UInt8((t >> 8) & 255), UInt8(t & 255))


def hidden_axes(font: FontRef, weight: Float32) -> List[Variation]:
    var out = List[Variation]()
    var fv_opt: Optional[Fvar]
    try:
        fv_opt = font.fvar()
    except:
        return out^
    if not fv_opt:
        return out^
    var fvar = fv_opt.take()
    var axes = fvar.axes()
    var n = len(axes)
    var wght = -1
    for i in range(n):
        if axes[i].tag.value == TAG_WGHT:
            wght = i
            break
    if wght < 0:
        return out^
    var hidden = List[Int]()
    for i in range(n):
        if i != wght and axes[i].is_hidden():
            hidden.append(i)
    if len(hidden) == 0:
        return out^
    var instances = List[List[Float32]]()
    for k in range(Int(fvar.instance_count)):
        var inst = fvar.instance(UInt16(k))
        if not inst:
            continue
        var v = List[Float32]()
        for c in inst.value().coords:
            v.append(fixed_to_f32(c))
        if len(v) == n:
            instances.append(v^)
    var points = List[_Point]()
    for v in instances:
        var at_defaults = True
        for i in range(n):
            if i == wght or axes[i].is_hidden():
                continue
            if not (abs(v[i] - fixed_to_f32(axes[i].default_value)) < 1e-3):
                at_defaults = False
                break
        if at_defaults:
            var h = List[Float32]()
            for i in hidden:
                h.append(v[i])
            points.append(_Point(v[wght], h^))
    if len(points) == 0:
        for v in instances:
            var h = List[Float32]()
            for i in hidden:
                h.append(v[i])
            points.append(_Point(v[wght], h^))
    # Of instances at one weight (SF's grades), the one nearest the hidden defaults: a stable
    # sort by (weight key, distance-from-default key).
    var keys = List[UInt64]()
    for p in points:
        var off = Float32(0.0)
        for j in range(len(hidden)):
            off += abs(p.hidden[j] - fixed_to_f32(axes[hidden[j]].default_value))
        keys.append((UInt64(f32_sort_key(p.weight)) << 32) | UInt64(f32_sort_key(off)))
    for i in range(1, len(points)):
        var j = i
        while j > 0 and keys[j] < keys[j - 1]:
            var tk = keys[j]
            keys[j] = keys[j - 1]
            keys[j - 1] = tk
            var tp = points[j].copy()
            points[j] = points[j - 1].copy()
            points[j - 1] = tp^
            j -= 1
    # dedup_by(|b, a| a.0 == b.0): drops later points with a weight equal to the kept one.
    var dd = List[_Point]()
    for p in points:
        if len(dd) > 0 and dd[len(dd) - 1].weight == p.weight:
            continue
        dd.append(p.copy())
    if len(dd) == 0:
        return out^
    var values = List[Float32]()
    var first = dd[0].copy()
    var last = dd[len(dd) - 1].copy()
    if weight <= first.weight:
        values = first.hidden.copy()
    elif weight >= last.weight:
        values = last.hidden.copy()
    else:
        var k = len(dd) - 1
        for i in range(len(dd)):
            if dd[i].weight >= weight:
                k = i
                break
        var lo = dd[k - 1].copy()
        var hi = dd[k].copy()
        var t = (weight - lo.weight) / (hi.weight - lo.weight)
        for i in range(len(lo.hidden)):
            values.append(lo.hidden[i] + (hi.hidden[i] - lo.hidden[i]) * t)
    for j in range(len(hidden)):
        var def_ = fixed_to_f32(axes[hidden[j]].default_value)
        if abs(values[j] - def_) >= 1e-3:
            out.append(Variation(_tag_bytes(axes[hidden[j]].tag.value), values[j]))
    return out^
