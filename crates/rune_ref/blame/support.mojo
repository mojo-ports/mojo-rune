# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/src/blame/support.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Per-primitive predicates and unsupported-hit bookkeeping for the pixel scan.

from std.math import isfinite
from rune_ref.lib import NO_CLIP, Primitive
from rune_ref.layer import (
    LayerCtx,
    affine_bounds,
    find_layer_close,
    invert_affine,
    perspective_bounds,
    plan_scope,
    primitive_layer_bounds,
    turned_bounds,
    layer_perspective,
)
from rune_ref.shader.sdf import F2, F4, fmin, fmax
from rune_ref.blame.mod import MAX_UNSUPPORTED_HITS, UnsupportedHit, UnsupportedReason


def all_finite4(v: F4) -> Bool:
    for k in range(4):
        if not isfinite(v[k]):
            return False
    return True


def all_finite(p: Primitive) -> Bool:
    if not (
        all_finite4(p.rect)
        and all_finite4(p.radii)
        and all_finite4(p.fill)
        and all_finite4(p.border)
        and all_finite4(p.params)
        and all_finite4(p.uv)
        and all_finite4(p.clip)
        and all_finite4(p.fade)
    ):
        return False
    var origin = p.fade_origin.value() if p.fade_origin else p.clip
    if not all_finite4(origin):
        return False
    if p.clip_radii and not all_finite4(p.clip_radii.value()):
        return False
    if p.turn and not all_finite4(p.turn.value()):
        return False
    return True


def point_in_rect_aa(p: Primitive, sx: Float32, sy: Float32) -> Bool:
    var clip = p.clip
    if clip != NO_CLIP() and (sx < clip[0] or sy < clip[1] or sx >= clip[2] or sy >= clip[3]):
        return False
    var lo_x = p.rect[0] - 1.0
    var lo_y = p.rect[1] - 1.0
    var hi_x = p.rect[0] + fmax(p.rect[2], 0.0) + 1.0
    var hi_y = p.rect[1] + fmax(p.rect[3], 0.0) + 1.0
    return sx >= lo_x and sx < hi_x and sy >= lo_y and sy < hi_y


def _is_empty(r: F4) -> Bool:
    return not (r[2] > r[0] and r[3] > r[1])


struct RectUnion(Copyable, ImplicitlyCopyable):
    """Running union of `[x0, y0, x1, y1]` rectangles (Rust's `union_rect` closure state)."""

    var lo: F2
    var hi: F2
    var any: Bool

    def __init__(out self, lo: F2, hi: F2, any: Bool):
        self.lo = lo
        self.hi = hi
        self.any = any

    def add(mut self, b: F4):
        if _is_empty(b):
            return
        if not self.any:
            self.lo = F2(b[0], b[1])
            self.hi = F2(b[2], b[3])
            self.any = True
        else:
            self.lo = F2(fmin(self.lo[0], b[0]), fmin(self.lo[1], b[1]))
            self.hi = F2(fmax(self.hi[0], b[2]), fmax(self.hi[1], b[3]))


def layer_scope_may_hit_pixel(
    primitives: List[Primitive],
    start: Int,
    close: Int,
    parent: LayerCtx,
    pt: F2,
    pad: Float32,
) -> Bool:
    """Whether the layer scope `[start, close]` may cover point `pt` (padded by `pad`)."""
    ref p = primitives[start]
    if p.clip != NO_CLIP() and (
        pt[0] < p.clip[0] - 1.0
        or pt[1] < p.clip[1] - 1.0
        or pt[0] >= p.clip[2] + 1.0
        or pt[1] >= p.clip[3] + 1.0
    ):
        return False
    var all_sub_finite = True
    for k in range(start + 1, close):
        if not all_finite(primitives[k]):
            all_sub_finite = False
            break
    var edges = F4(0.0)
    var have_scope = False
    if all_sub_finite:
        var scope = plan_scope(primitives, start, close, parent)
        if not scope.visible and pad <= 1.0:
            return False
        if scope.visible:
            if not all_finite4(scope.target_edges):
                return True
            edges = scope.target_edges
            have_scope = True
    if not have_scope:
        var fallback = fallback_scope_bounds(primitives, start, close, parent.vw, parent.vh)
        if not fallback:
            return False
        edges = fallback.value()
        if not all_finite4(edges):
            return True
    var lx = edges[0]
    var ly = edges[1]
    var rx = edges[2]
    var ry = edges[3]
    var perspective = layer_perspective(p)
    var has_persp = Bool(perspective)
    var has_affine = p.params[3] == 3.0
    var affine8 = SIMD[DType.float32, 8](
        p.border[0], p.border[1], p.border[2], p.border[3], p.uv[0], p.uv[1], 0.0, 0.0
    )
    var has_turn = False
    var turn_angle: Float32 = 0.0
    var turn_pivot = F2(0.0)
    if not (has_affine or has_persp) and Bool(p.turn) and p.turn.value()[0] != 0.0:
        has_turn = True
        turn_angle = p.turn.value()[0]
        turn_pivot = F2(p.turn.value()[1], p.turn.value()[2])
    var quad = F4(lx - pad, ly - pad, rx + pad, ry + pad)
    var bounds: F4
    if has_persp:
        bounds = perspective_bounds(quad, perspective.value())
    elif has_affine:
        bounds = affine_bounds(quad, affine8)
    elif has_turn:
        bounds = turned_bounds(quad, turn_angle, turn_pivot)
    else:
        bounds = quad
    if bounds[0] != bounds[0] or bounds[1] != bounds[1] or bounds[2] != bounds[2] or bounds[3] != bounds[3]:
        return True
    return pt[0] >= bounds[0] and pt[0] < bounds[2] and pt[1] >= bounds[1] and pt[1] < bounds[3]


def fallback_scope_bounds(
    primitives: List[Primitive],
    start: Int,
    close: Int,
    vw: UInt32,
    vh: UInt32,
) -> Optional[F4]:
    """Unions nested-clip-bounded child extents without clipping against the viewport. Used when a
    blurred layer was clamped outside the viewport or when the subtree contains non-finite
    primitives (skipping non-finite or empty-clipped nested scopes instead of bailing out eagerly)."""
    ref p = primitives[start]
    var inf = Float32(1.0) / Float32(0.0)
    var acc = RectUnion(
        F2(p.rect[0], p.rect[1]),
        F2(p.rect[0] + p.rect[2], p.rect[1] + p.rect[3]),
        p.rect[2] > 0.0 and p.rect[3] > 0.0,
    )
    var unclipped = LayerCtx(vw, vh, F4(-inf, -inf, inf, inf), False, F4(0.0))
    var clip_stack = List[LayerCtx]()
    clip_stack.append(unclipped.copy())
    var cursor = start + 1
    while cursor < close:
        ref c = primitives[cursor]
        if c.params[1] == 8.0:
            if not all_finite(c) or c.fill[3] <= 0.0:
                cursor = find_layer_close(primitives, cursor, close) + 1
                continue
            var cur = clip_stack[len(clip_stack) - 1].copy()
            var next = cur.copy() if c.clip == NO_CLIP() else cur.inline_child(c.clip)
            var nc = next.limit
            if _is_empty(nc):
                cursor = find_layer_close(primitives, cursor, close) + 1
                continue
            var transformed = (c.params[3] == 3.0 or c.params[3] == 5.0) or (Bool(c.turn) and c.turn.value()[0] != 0.0)
            if transformed or c.params[2] != 0.0:
                var sub_close = find_layer_close(primitives, cursor, close)
                if sub_close > cursor + 1 or (c.rect[2] > 0.0 and c.rect[3] > 0.0):
                    if all_finite4(nc):
                        acc.add(nc)
                    else:
                        return unclipped.limit
                cursor = sub_close + 1
                continue
            clip_stack.append(next.copy())
            cursor += 1
            continue
        if c.params[1] == 9.0:
            if len(clip_stack) > 1:
                _ = clip_stack.pop()
            cursor += 1
            continue
        var cur2 = clip_stack[len(clip_stack) - 1].copy()
        if not all_finite(c):
            if all_finite4(cur2.limit):
                acc.add(cur2.limit)
                cursor += 1
                continue
            return unclipped.limit
        acc.add(cur2.inline_child(primitive_layer_bounds(c)).limit)
        cursor += 1
    if acc.any:
        return F4(acc.lo[0], acc.lo[1], acc.hi[0], acc.hi[1])
    return None


def push_unsupported(
    mut list: List[UnsupportedHit],
    mut total: Int,
    mut truncated: Bool,
    index: Int,
    p: Primitive,
    kind: UInt32,
    reason: UnsupportedReason,
):
    total += 1
    if len(list) < MAX_UNSUPPORTED_HITS:
        list.append(UnsupportedHit(index, p.node, p.source.copy(), kind, reason))
    else:
        truncated = True
