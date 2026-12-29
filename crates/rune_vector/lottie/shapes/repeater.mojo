# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/shapes/repeater.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bodymovin repeater (`rp`) expansion helpers.

Ported here (78.10): `finite_or_zero`, `round_half_away`, `repeater_scale`, `repeater_copy_count`,
`repeater_copy_frac`, `repeater_copy_opacity`, `repeater_copy_transform`, and `apply_repeater`
(copy budgeting with `add_subtree_cost` from shapes/cost.mojo, then one stepped group per copy).
"""

from rune_json.value import Value
from rune_vector.lottie.compose import TimeMap, parse_scalar_track, parse_transform
from rune_vector.lottie.parse import LowerCtx
from rune_vector.lottie.shapes.cost import SubtreeCost, add_subtree_cost
from rune_vector.item.mod import sample_transform_track
from rune_vector.lottie.shared_types_78_6 import field_obj, obj_get
from rune_vector.style import sample_f32_track
from rune_vector.scene import VectorGroup, VectorNode
from rune_vector.track import Track
from std.math import isfinite, isnan, pow, trunc
from rune_vector.transform import Transform2D


def finite_or_zero(v: Float32) -> Float32:
    """Returns `v` if finite, else 0."""
    if isfinite(v):
        return v
    return 0.0


def round_half_away(v: Float32) -> Float32:
    """Rounds to the nearest integer, ties away from zero (Rust `f32::round`).

    Non-finite inputs are returned unchanged.
    """
    if not isfinite(v):
        return v
    var t = trunc(v)
    var d = v - t
    if d >= 0.5:
        t += 1.0
    elif d <= -0.5:
        t -= 1.0
    return t


def repeater_scale(base: Float32, k: Float32) -> Float32:
    """Evaluates `base^k` for a repeater step scale without producing NaN or Inf.

    Negative bases use the magnitude and the sign of the rounded exponent (ties away from zero).
    Non-finite inputs return 1. A non-finite result returns 0.
    """
    if not isfinite(base) or not isfinite(k):
        return 1.0
    var v: Float32
    if base < 0.0:
        var mag = pow(-base, k)
        var rounded = round_half_away(k)
        # Parity of an integer-valued float: r - 2 * floor(r / 2) is 0 for even, 1 for odd.
        var parity = rounded - 2.0 * trunc(rounded / 2.0)
        var sign: Float32 = 1.0 if parity == 0.0 else -1.0
        v = sign * mag
    else:
        v = pow(base, k)
    if isfinite(v):
        return v
    return 0.0


def repeater_copy_count(value: Float32, max_copies: Int) -> Int:
    """Rounds a copy-count track value and clamps it to `0..=max_copies`.

    NaN maps to 0 (Rust `as isize` saturating cast); +Inf maps to `max_copies`.
    """
    if isnan(value) or value <= -1.0 / 0.0:
        return 0
    if value >= 1.0 / 0.0 or value >= Float32(max_copies):
        return max_copies
    var r = round_half_away(value)
    if r <= 0.0:
        return 0
    return Int(r)


def repeater_copy_frac(idx: Int, copies: Int) -> Float32:
    """Normalized position of copy `idx` in `0..copies`: `idx / (copies - 1)`, or 0 when single."""
    if copies > 1:
        return Float32(idx) / Float32(copies - 1)
    return 0.0


def repeater_copy_opacity(start: Float32, end: Float32, idx: Int, copies: Int) -> Float32:
    """Opacity of copy `idx`, lerped from `start` to `end` and clamped to `0..=1`.

    A non-finite lerp result returns 1.
    """
    var raw = start + (end - start) * repeater_copy_frac(idx, copies)
    if isfinite(raw):
        return min(max(raw, 0.0), 1.0)
    return 1.0


def repeater_copy_transform(step: Transform2D, k: Float32) -> Transform2D:
    """Per-copy transform: the repeater step scaled by the copy index plus offset `k`.

    Translate, rotate and skew are scaled by `k` (non-finite results become 0). Scale uses
    `repeater_scale`. Pivot is copied unchanged.
    """
    var out = Transform2D()
    out.translate = SIMD[DType.float32, 2](
        finite_or_zero(step.translate[0] * k),
        finite_or_zero(step.translate[1] * k),
    )
    out.scale = SIMD[DType.float32, 2](
        repeater_scale(step.scale[0], k),
        repeater_scale(step.scale[1], k),
    )
    out.rotate = finite_or_zero(step.rotate * k)
    out.skew = SIMD[DType.float32, 2](
        finite_or_zero(step.skew[0] * k),
        finite_or_zero(step.skew[1] * k),
    )
    out.pivot = step.pivot
    return out


def apply_repeater(
    rp: Value,
    var base_nodes: List[VectorNode],
    time: TimeMap,
    mut ctx: LowerCtx,
) -> Optional[List[VectorNode]]:
    """Expands `base_nodes` into `copies` stepped groups (repeater.rs `apply_repeater`).
    None on a budget or parse failure (reason in `ctx.error`)."""
    var copies_o = parse_scalar_track(obj_get(rp, "c"), 1.0, 1.0, time, ctx)
    if not copies_o:
        return None
    var offset_o = parse_scalar_track(obj_get(rp, "o"), 0.0, 1.0, time, ctx)
    if not offset_o:
        return None
    var copies = repeater_copy_count(sample_f32_track(copies_o.value(), 0.0), ctx.limits.max_repeater_copies)
    if copies == 0:
        return Optional[List[VectorNode]](List[VectorNode]())
    var extra_copies = copies - 1
    if extra_copies > 0:
        var cost = SubtreeCost()
        add_subtree_cost(base_nodes, 0, cost)
        var per_copy_nodes = max(cost.nodes, len(base_nodes))
        if not ctx.count_shapes(extra_copies * per_copy_nodes):
            return None
        if cost.vertices > 0:
            if not ctx.count_vertices(extra_copies * cost.vertices):
                return None
        if cost.keyframes > 0:
            if not ctx.count_keyframes(extra_copies * cost.keyframes):
                return None
    var offset = sample_f32_track(offset_o.value(), 0.0)
    var tr = field_obj(rp, "tr")
    var step_o = parse_transform(obj_get(rp, "tr"), time, ctx)
    if not step_o:
        return None
    var step_t2d = sample_transform_track(step_o.value().transform, 0.0)
    var so_o = parse_scalar_track(_tr_field(tr, "so"), 100.0, 0.01, time, ctx)
    if not so_o:
        return None
    var eo_o = parse_scalar_track(_tr_field(tr, "eo"), 100.0, 0.01, time, ctx)
    if not eo_o:
        return None
    var so = sample_f32_track(so_o.value(), 0.0)
    var eo = sample_f32_track(eo_o.value(), 0.0)

    var out = List[VectorNode]()
    for idx in range(copies):
        var k = Float32(idx) + offset
        var xform = repeater_copy_transform(step_t2d, k)
        var opacity = repeater_copy_opacity(so, eo, idx, copies)
        var g = VectorGroup().set_transform(Track[Transform2D].constant(xform^)).set_opacity(
            Track[Float32].constant(opacity)
        )
        for n in range(len(base_nodes)):
            g.push(base_nodes[n].copy())
        out.append(VectorNode.of_group(g^))
    return Optional[List[VectorNode]](out^)


def _tr_field(tr: Optional[Value], key: String) -> Optional[Value]:
    if tr:
        return obj_get(tr.value(), key)
    return None
