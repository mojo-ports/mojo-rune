# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/src/blame/scan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# The scalar front-to-back scan behind `blame_pixel_with_limit`.

from std.math import isfinite
from rune_libm.libm_bits import ceilf, floorf
from rune_ref.lib import MAX_LAYER_DEPTH, NO_CLIP, RBox, Scene, decode, encode
from rune_ref.layer import LayerCtx, find_layer_close, is_inline_layer
from rune_ref.shader.mod import fragment, layer_clip_coverage
from rune_ref.shader.sdf import F2, F4, clamp01, clampf
from rune_ref.blame.mod import (
    DEFAULT_MAX_CONTRIBUTORS,
    MAX_CONTRIBUTORS_LIMIT,
    PixelAttribution,
    PixelContribution,
    UnsupportedHit,
    UnsupportedReason,
)
from rune_ref.blame.support import all_finite, all_finite4, layer_scope_may_hit_pixel, point_in_rect_aa, push_unsupported

comptime U32_MAX_KIND: UInt32 = 0xFFFF_FFFF


def _kind_of(raw: Float32) -> Int:
    """Rust `(0.0..=100.0).contains(&raw) && raw.fract() == 0.0 ? raw as u32 : u32::MAX`, as Int with
    -1 standing for `u32::MAX`."""
    if raw >= 0.0 and raw <= 100.0 and raw == floorf(raw):
        return Int(raw)
    return -1


def _kind_u32(kind: Int) -> UInt32:
    if kind < 0:
        return U32_MAX_KIND
    return UInt32(kind)


def _edge_u(v: Float32, mx: Int) -> Int:
    """Rust `v.clamp(0.0, max as f32) as u32`."""
    return Int(clampf(v, 0.0, Float32(mx)))


def blame_pixel(scene: Scene, x: UInt32, y: UInt32) -> PixelAttribution:
    """Evaluates single-point scoped pixel attribution at `(x, y)` using `DEFAULT_MAX_CONTRIBUTORS`."""
    return blame_pixel_with_limit(scene, x, y, DEFAULT_MAX_CONTRIBUTORS)


def blame_pixel_with_limit(scene: Scene, x: UInt32, y: UInt32, max_contributors: Int) -> PixelAttribution:
    """Attributes pixel `(x, y)` without allocating a full-frame owner surface, retaining up to
    `max_contributors.min(MAX_CONTRIBUTORS_LIMIT)` topmost contributors."""
    if scene.width == 0 or scene.height == 0 or x >= scene.width or y >= scene.height:
        return PixelAttribution(
            x,
            y,
            False,
            False,
            SIMD[DType.uint8, 4](0),
            None,
            False,
            0,
            List[PixelContribution](),
            False,
            0,
            List[UnsupportedHit](),
            0,
            False,
        )

    var cap = min(max_contributors, MAX_CONTRIBUTORS_LIMIT)
    var clear = scene.clear if all_finite4(scene.clear) else F4(0.0)
    var resolved_rgba = encode(clear)

    var atlas_expected = Int(scene.atlas.width) * Int(scene.atlas.height)
    var atlas_ok = scene.atlas.width > 0 and scene.atlas.height > 0 and atlas_expected == len(scene.atlas.data)

    var sx = Float32(x) + 0.5
    var sy = Float32(y) + 0.5

    var zero_box = RBox(0, 0, Int(scene.width), Int(scene.height))
    var scissor_stack = List[RBox]()
    var ctx_stack = List[LayerCtx]()
    for _ in range(MAX_LAYER_DEPTH + 1):
        scissor_stack.append(zero_box.copy())
        ctx_stack.append(LayerCtx.root(scene.width, scene.height))
    var depth = 0

    var ring = List[PixelContribution]()
    # With `cap > 0` the ring's back is always the last contributor; with `cap == 0` only the last
    # contribution is kept here.
    var uncapped_last = List[PixelContribution]()
    var total_contributors = 0
    var dropped_contributors = 0
    var unsupported = List[UnsupportedHit]()
    var total_unsupported = 0
    var unsupported_truncated = False

    var end = len(scene.primitives)
    var cursor = 0
    while cursor < end:
        ref p = scene.primitives[cursor]
        if not all_finite(p):
            var raw_kind = p.params[1]
            var kind = 8 if raw_kind == 8.0 else (9 if raw_kind == 9.0 else -1)
            push_unsupported(
                unsupported, total_unsupported, unsupported_truncated, cursor, p,
                _kind_u32(kind), UnsupportedReason.NonFinitePrimitive,
            )
            if kind == 8:
                var close = find_layer_close(scene.primitives, cursor, end)
                if close >= end:
                    push_unsupported(
                        unsupported, total_unsupported, unsupported_truncated, cursor, p,
                        _kind_u32(kind), UnsupportedReason.UnbalancedLayer,
                    )
                    break
                cursor = close + 1
            else:
                if kind == 9:
                    if depth == 0:
                        push_unsupported(
                            unsupported, total_unsupported, unsupported_truncated, cursor, p,
                            _kind_u32(kind), UnsupportedReason.UnbalancedLayer,
                        )
                    else:
                        depth -= 1
                cursor += 1
            continue

        var kind = _kind_of(p.params[1])
        if kind < 0:
            push_unsupported(
                unsupported, total_unsupported, unsupported_truncated, cursor, p,
                U32_MAX_KIND, UnsupportedReason.UnknownKind,
            )
            cursor += 1
            continue

        var scissor = scissor_stack[depth].copy()
        var inside_scissor = Int(x) >= scissor.x0 and Int(x) < scissor.x1 and Int(y) >= scissor.y0 and Int(y) < scissor.y1

        if kind == 8:
            var close = find_layer_close(scene.primitives, cursor, end)
            if close >= end:
                push_unsupported(
                    unsupported, total_unsupported, unsupported_truncated, cursor, p,
                    _kind_u32(kind), UnsupportedReason.UnbalancedLayer,
                )
                break
            if p.params[2] != 0.0:
                if p.fill[3] > 0.0 and inside_scissor and layer_scope_may_hit_pixel(
                    scene.primitives, cursor, close, ctx_stack[depth].copy(), F2(sx, sy),
                    abs(p.params[2]) * 3.0 + 1.0,
                ):
                    push_unsupported(
                        unsupported, total_unsupported, unsupported_truncated, cursor, p,
                        _kind_u32(kind), UnsupportedReason.LayerBlur,
                    )
                cursor = close + 1
                continue
            if is_inline_layer(p, False):
                if depth >= MAX_LAYER_DEPTH:
                    if inside_scissor:
                        push_unsupported(
                            unsupported, total_unsupported, unsupported_truncated, cursor, p,
                            _kind_u32(kind), UnsupportedReason.LayerDepthExceeded,
                        )
                    cursor = close + 1
                    continue
                var sub_scissor = scissor.copy()
                if p.clip != NO_CLIP():
                    sub_scissor = RBox(
                        max(_edge_u(floorf(p.clip[0]), Int(scene.width)), scissor.x0),
                        max(_edge_u(floorf(p.clip[1]), Int(scene.height)), scissor.y0),
                        min(_edge_u(ceilf(p.clip[2]), Int(scene.width)), scissor.x1),
                        min(_edge_u(ceilf(p.clip[3]), Int(scene.height)), scissor.y1),
                    )
                if Int(x) < sub_scissor.x0 or Int(x) >= sub_scissor.x1 or Int(y) < sub_scissor.y0 or Int(y) >= sub_scissor.y1:
                    cursor = close + 1
                    continue
                var next_ctx = ctx_stack[depth].inline_child(p.clip)
                depth += 1
                scissor_stack[depth] = sub_scissor.copy()
                ctx_stack[depth] = next_ctx.copy()
                cursor += 1
                continue

            # Non-inline layer: zero alpha draws nothing; narrow hits using `plan_scope`
            # bounds so off-pixel isolated/transformed layers do not taint unrelated pixels.
            if p.fill[3] > 0.0 and inside_scissor and layer_scope_may_hit_pixel(
                scene.primitives, cursor, close, ctx_stack[depth].copy(), F2(sx, sy), 1.0,
            ):
                var transformed = (Bool(p.turn) and p.turn.value()[0] != 0.0) or p.params[3] == 3.0 or p.params[3] == 5.0
                if transformed:
                    push_unsupported(
                        unsupported, total_unsupported, unsupported_truncated, cursor, p,
                        _kind_u32(kind), UnsupportedReason.TransformedLayer,
                    )
                elif layer_clip_coverage(p, F2(sx, sy)) > 0.0:
                    push_unsupported(
                        unsupported, total_unsupported, unsupported_truncated, cursor, p,
                        _kind_u32(kind), UnsupportedReason.IsolatedLayer,
                    )
            cursor = close + 1
            continue

        if kind == 9:
            if depth == 0:
                push_unsupported(
                    unsupported, total_unsupported, unsupported_truncated, cursor, p,
                    _kind_u32(kind), UnsupportedReason.UnbalancedLayer,
                )
            else:
                depth -= 1
            cursor += 1
            continue

        if not inside_scissor:
            cursor += 1
            continue

        if kind == 7:
            if point_in_rect_aa(p, sx, sy):
                push_unsupported(
                    unsupported, total_unsupported, unsupported_truncated, cursor, p,
                    _kind_u32(kind), UnsupportedReason.Image,
                )
            cursor += 1
            continue
        if kind == 13:
            if point_in_rect_aa(p, sx, sy):
                push_unsupported(
                    unsupported, total_unsupported, unsupported_truncated, cursor, p,
                    _kind_u32(kind), UnsupportedReason.BackdropBlur,
                )
            cursor += 1
            continue
        if kind == 12:
            var unbounded = p.rect[2] == 0.0 and p.rect[3] == 0.0
            if unbounded or point_in_rect_aa(p, sx, sy):
                push_unsupported(
                    unsupported, total_unsupported, unsupported_truncated, cursor, p,
                    _kind_u32(kind), UnsupportedReason.CustomShader,
                )
            cursor += 1
            continue
        if kind == 11 and p.uv[2] < 0.0:
            if point_in_rect_aa(p, sx, sy):
                push_unsupported(
                    unsupported, total_unsupported, unsupported_truncated, cursor, p,
                    _kind_u32(kind), UnsupportedReason.ConicGradient,
                )
            cursor += 1
            continue
        if kind == 2 and (not atlas_ok or p.params[3] <= 0.0):
            if point_in_rect_aa(p, sx, sy):
                push_unsupported(
                    unsupported, total_unsupported, unsupported_truncated, cursor, p,
                    _kind_u32(kind), UnsupportedReason.InvalidAtlas,
                )
            cursor += 1
            continue
        if not ((kind >= 0 and kind <= 6) or kind == 10 or kind == 11):
            push_unsupported(
                unsupported, total_unsupported, unsupported_truncated, cursor, p,
                _kind_u32(kind), UnsupportedReason.UnknownKind,
            )
            cursor += 1
            continue

        var col = fragment(p, scene.atlas, F2(sx, sy))
        if not all_finite4(col):
            push_unsupported(
                unsupported, total_unsupported, unsupported_truncated, cursor, p,
                _kind_u32(kind), UnsupportedReason.NonFinitePrimitive,
            )
            cursor += 1
            continue
        if col[3] > 0.0:
            var dst = decode(resolved_rgba)
            var blended = col + dst * F4(1.0 - col[3])
            resolved_rgba = encode(blended)

            total_contributors += 1
            var alpha = col[3]
            var contrib = PixelContribution(
                cursor,
                p.node,
                p.source.copy(),
                UInt32(kind),
                col,
                alpha,
                alpha >= 1.0 - 1e-6,
            )
            if cap > 0:
                if len(ring) == cap:
                    _ = ring.pop(0)
                    dropped_contributors += 1
                ring.append(contrib^)
            else:
                dropped_contributors += 1
                uncapped_last = List[PixelContribution]()
                uncapped_last.append(contrib^)
        cursor += 1

    if depth != 0 and end > 0:
        ref last_p = scene.primitives[end - 1]
        push_unsupported(
            unsupported, total_unsupported, unsupported_truncated, end - 1, last_p,
            _kind_u32(_kind_of(last_p.params[1])), UnsupportedReason.UnbalancedLayer,
        )

    var last_contributor: Optional[PixelContribution] = None
    if cap > 0:
        if len(ring) > 0:
            last_contributor = ring[len(ring) - 1].copy()
    elif len(uncapped_last) > 0:
        last_contributor = uncapped_last[0].copy()
    var translucent_top = False
    if last_contributor:
        var lc = last_contributor.value().copy()
        translucent_top = lc.alpha > 0.0 and not lc.opaque
    var contributors = ring^
    var contributors_truncated = total_contributors > len(contributors)

    return PixelAttribution(
        x,
        y,
        True,
        total_unsupported == 0,
        resolved_rgba,
        last_contributor^,
        translucent_top,
        total_contributors,
        contributors^,
        contributors_truncated,
        dropped_contributors,
        unsupported^,
        total_unsupported,
        unsupported_truncated,
    )
