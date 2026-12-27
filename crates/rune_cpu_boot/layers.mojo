# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot/src/bin.rs and bin/cold.rs (layer planning, unturned/uncached/non-spatial subset)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Layer planning: which `Kind::Layer` scopes draw (hidden / flat / into their own target), their
pixel bounds, and every instance's pixel bounds cut to the scope it sits in.

Not ported: turned, affine, cached (`El::cache`) and spatial-node layers, element shaders, cutout holes.
"""
from std.math import floor, ceil
from rune_paint.types import V4
from rune_paint.instance import Instance, Kind, NO_CLIP
from rune_paint.bounds import pixel_bounds, layer_bounds
from rune_core.blend_mode import BlendMode, Blend

comptime I4 = SIMD[DType.int32, 4]
comptime HIDDEN: Int = 0
comptime FLAT: Int = 1
comptime RENDER: Int = 2


@fieldwise_init
struct LayerPlan(Copyable):
    var begin: Int
    var end: Int
    var show: Int
    var bounds: I4
    var additive: Bool
    var blend_mode: BlendMode


@fieldwise_init
struct OpenLayer(Copyable):
    var at: Int
    var edges: V4
    var clip: V4
    var limit: V4


@fieldwise_init
struct Plan(Movable):
    var layers: List[LayerPlan]
    var scope: List[Int]
    var bounds: List[I4]


def cut(a: I4, b: I4) -> I4:
    var r = I4(max(a[0], b[0]), max(a[1], b[1]), min(a[2], b[2]), min(a[3], b[3]))
    if r[2] > r[0] and r[3] > r[1]:
        return r
    return I4(0)


def is_scissor_clip(clip: V4, fade: SIMD[DType.uint32, 4]) -> Bool:
    if clip == NO_CLIP:
        return True
    if fade != SIMD[DType.uint32, 4](0):
        return False
    for k in range(4):
        var v = clip[k]
        var rounded = Float32(Int(v + 0.5)) if v >= 0.0 else -Float32(Int(-v + 0.5))
        if not (abs(v - rounded) < 1e-3):
            return False
    return True


def _union(e: V4, x0: Float32, y0: Float32, x1: Float32, y1: Float32) -> V4:
    if x1 <= x0 or y1 <= y0:
        return e
    return V4(min(e[0], x0), min(e[1], y0), max(e[2], x1), max(e[3], y1))


def _nonempty(c: V4) -> Bool:
    return c[2] > c[0] and c[3] > c[1]


def _to_i32(v: Float32) -> Int32:
    return Int32(Int(v))


def plan_layers(instances: List[Instance], w: Int, h: Int) -> Plan:
    var layers = List[LayerPlan]()
    var scope = List[Int](length=len(instances), fill=-1)
    var open = List[OpenLayer]()
    var viewport = V4(0, 0, Float32(w), Float32(h))
    for index in range(len(instances)):
        var i = instances[index]
        var k = i.kind()
        if k and k.value() == Kind.Layer:
            var has_parent = len(open) > 0
            var limit = NO_CLIP
            var parent_at = -1
            if has_parent:
                var p = open[len(open) - 1].copy()
                parent_at = p.at
                limit = V4(max(p.clip[0], p.limit[0]), max(p.clip[1], p.limit[1]), min(p.clip[2], p.limit[2]), min(p.clip[3], p.limit[3]))
            var opacity = Float32(0.0) if i.fill[3] != i.fill[3] else min(max(i.fill[3], Float32(0.0)), Float32(1.0))
            var cache_marker = i.params[3] == 1.0
            var hidden = (
                opacity == 0.0
                or not _nonempty(i.clip)
                or i.is_affine_layer()
                or i.is_perspective_layer()
                or (parent_at >= 0 and layers[parent_at].show == HIDDEN)
            )
            var additive = i.layer_blend() == Blend.PlusLighter
            var mode = i.layer_blend_mode()
            var additive_parent = parent_at >= 0 and layers[parent_at].additive
            var hole = i.radii
            var flat = (
                (not cache_marker)
                and (not i.layer_fade_stops())
                and opacity == 1.0
                and (not additive)
                and (not additive_parent)
                and mode.is_normal()
                and (not i.layer_isolated())
                and i.fade[3] == 0
                and is_scissor_clip(i.clip, i.fade)
                and hole[3] == 0.0
            )
            var show = RENDER
            if hidden:
                show = HIDDEN
            elif flat:
                show = FLAT
            scope[index] = len(layers)
            open.append(OpenLayer(len(layers), V4(i.rect[0], i.rect[1], i.rect[0] + i.rect[2], i.rect[1] + i.rect[3]), i.clip, limit))
            layers.append(LayerPlan(index, 0, show, I4(0), additive, mode))
        elif k and k.value() == Kind.LayerEnd:
            if len(open) == 0:
                continue
            var o = open.pop()
            scope[index] = o.at
            var vis = V4(0)
            if layers[o.at].show != HIDDEN:
                var c = V4(max(o.clip[0], o.limit[0]), max(o.clip[1], o.limit[1]), min(o.clip[2], o.limit[2]), min(o.clip[3], o.limit[3]))
                if _nonempty(c):
                    var raw = V4(
                        max(max(o.edges[0], c[0]), Float32(0.0)),
                        max(max(o.edges[1], c[1]), Float32(0.0)),
                        min(min(o.edges[2], c[2]), viewport[2]),
                        min(min(o.edges[3], c[3]), viewport[3]),
                    )
                    if _nonempty(raw):
                        vis = V4(floor(raw[0]), floor(raw[1]), ceil(raw[2]), ceil(raw[3]))
            layers[o.at].end = index
            var shown = V4(max(vis[0], Float32(0.0)), max(vis[1], Float32(0.0)), min(vis[2], viewport[2]), min(vis[3], viewport[3]))
            layers[o.at].bounds = I4(_to_i32(shown[0]), _to_i32(shown[1]), _to_i32(shown[2]), _to_i32(shown[3]))
            if vis[2] <= vis[0] or vis[3] <= vis[1]:
                layers[o.at].show = HIDDEN
            if layers[o.at].show == HIDDEN:
                layers[o.at].bounds = I4(0)
            var visible = layers[o.at].show != HIDDEN
            if visible and len(open) > 0:
                var pi = len(open) - 1
                open[pi].edges = _union(open[pi].edges, vis[0], vis[1], vis[2], vis[3])
                if (not layers[o.at].blend_mode.is_normal()) and layers[open[pi].at].show == FLAT:
                    layers[open[pi].at].show = RENDER
        else:
            if len(open) > 0:
                var b = layer_bounds(i)
                var pi = len(open) - 1
                open[pi].edges = _union(open[pi].edges, b[0], b[1], b[2], b[3])
    for k in range(len(open)):
        layers[open[k].at].show = HIDDEN
        layers[open[k].at].end = len(instances) - 1
    # Scope walk: every instance's pixel bounds cut to the scope it sits in.
    var bounds = List[I4](length=len(instances), fill=I4(0))
    var stack = List[I4]()
    var n = 0
    var count = len(instances)
    while n < count:
        var p = scope[n]
        var kk = instances[n].kind()
        if p >= 0 and kk and kk.value() == Kind.Layer:
            ref l = layers[p]
            var has_inside = len(stack) > 0
            var inside = stack[len(stack) - 1] if has_inside else I4(0)
            if l.show == HIDDEN:
                n = min(max(l.end, n), count - 1) + 1
                continue
            if l.show == FLAT:
                var i = instances[n]
                var s: I4
                if i.clip == NO_CLIP:
                    s = inside if has_inside else I4(0, 0, Int32(w), Int32(h))
                else:
                    var cx0 = max(i.clip[0], Float32(0.0))
                    var cy0 = max(i.clip[1], Float32(0.0))
                    var cx1 = min(i.clip[2], Float32(w))
                    var cy1 = min(i.clip[3], Float32(h))
                    var sc = I4(0)
                    if cx1 > cx0 and cy1 > cy0:
                        sc = I4(
                            _to_i32(min(max(floor(cx0), Float32(0.0)), Float32(w))),
                            _to_i32(min(max(floor(cy0), Float32(0.0)), Float32(h))),
                            _to_i32(min(max(ceil(cx1), Float32(0.0)), Float32(w))),
                            _to_i32(min(max(ceil(cy1), Float32(0.0)), Float32(h))),
                        )
                    s = cut(sc, inside) if has_inside else sc
                stack.append(s)
            else:
                bounds[n] = cut(l.bounds, inside) if has_inside else l.bounds
                stack.append(bounds[n])
        elif p >= 0 and kk and kk.value() == Kind.LayerEnd:
            var popped = stack.pop() if len(stack) > 0 else I4(0)
            bounds[n] = popped if layers[p].show == RENDER else I4(0)
        else:
            var b = pixel_bounds(instances[n], Int32(w), Int32(h))
            bounds[n] = cut(b, stack[len(stack) - 1]) if len(stack) > 0 else b
        n += 1
    return Plan(layers^, scope^, bounds^)
