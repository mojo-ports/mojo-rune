# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/lower/layers.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Composition layer lowering into retained groups, with precomp recursion, track mattes, layer
masks and the parent transform chain (lower/layers.rs).

Ported here (78.11): `lower_layers` and `wrap_with_parents`.

Error convention: upstream `Result<Vec<VectorNode>, LottieError>` becomes `Optional[List[VectorNode]]`
with the failure in `ctx.error`. `None` with `failed(ctx)` true is a budget or precomp-depth
failure. Callers must check `failed(ctx)` before treating `None` as an error.

"""

from std.collections import Dict

from rune_core.color import Color
from rune_json.value import Value
from rune_shape.path import Path
from rune_shape.shape_area import Area
from rune_shape.stroke_core import FillRule
from rune_vector.item.mod import VectorShape
from rune_vector.lottie.compose import TimeMap, parse_transform
from rune_vector.lottie.limits import (
    ERR_PRECOMP_DEPTH_EXCEEDED,
    LottieError,
    WARN_IMAGE_LAYER_SKIPPED,
    WARN_MISSING_PRECOMP_ASSET,
    WARN_PARENT_CYCLE_BROKEN,
    WARN_TEXT_LAYER_SKIPPED,
    WARN_THREE_D_LAYER_FLATTENED,
    WARN_UNSUPPORTED_BLEND_MODE,
    WARN_UNSUPPORTED_EFFECT,
    WARN_UNSUPPORTED_LAYER_TYPE,
    WARN_UNSUPPORTED_MATTE_MODE,
)
from rune_vector.lottie.lower.masks import (
    extract_layer_mask,
    extract_matte_path,
    failed,
    path_track_vertex_count,
)
from rune_vector.lottie.parse import LowerCtx
from rune_vector.lottie.shapes.mod import TrimSpec, lower_shape_items
from rune_vector.lottie.shared_types_78_6 import (
    field_array,
    field_bool,
    field_f32,
    field_f64,
    field_i64,
    field_str,
    obj_get,
    parse_hex_color,
)
from rune_vector.scene import MAX_GROUP_DEPTH, VectorGroup, VectorMatte, VectorNode
from rune_vector.sink.mod import VectorMatteMode
from rune_vector.track import Track
from rune_vector.transform import Transform2D

comptime MAX_PARENT_HOPS: Int = MAX_GROUP_DEPTH // 2


def _i64_or(obj: Value, key: String, default: Int64) -> Int64:
    var v = field_i64(obj, key)
    if v:
        return v.value()
    return default


def _f64_or(obj: Value, key: String, default: Float64) -> Float64:
    var v = field_f64(obj, key)
    if v:
        return v.value()
    return default


def _contains_str(items: List[String], want: String) -> Bool:
    for i in range(len(items)):
        if items[i] == want:
            return True
    return False


def lower_layers(
    layers: List[Value],
    comp_ip: Float64,
    comp_op: Float64,
    comp_dur: Float32,
    time: TimeMap,
    precomps: Dict[String, Value],
    mut precomp_stack: List[String],
    depth: Int,
    mut ctx: LowerCtx,
) -> Optional[List[VectorNode]]:
    """Lowers a layer array (lower/layers.rs `lower_layers`). Output is in draw order (bottom first)."""
    if not ctx.count_layers(len(layers)):
        return None
    if not ctx.count_walk_steps(max(len(layers), 1)):
        return None

    var by_ind = Dict[Int64, Int]()
    var matte_sources = List[Bool]()
    for _ in range(len(layers)):
        matte_sources.append(False)

    for idx in range(len(layers)):
        var layer = layers[idx].copy()
        if not layer.is_object():
            continue
        var ind = field_i64(layer, "ind")
        if ind:
            by_ind[ind.value()] = idx
        if field_bool(layer, "td"):
            matte_sources[idx] = True

    for idx in range(len(layers)):
        var layer = layers[idx].copy()
        if not layer.is_object():
            continue
        var tt = _i64_or(layer, "tt", 0)
        if tt >= 1 and tt <= 4:
            var tp = field_i64(layer, "tp")
            if tp:
                var src = by_ind.get(tp.value())
                if src:
                    matte_sources[src.value()] = True
            elif idx > 0:
                matte_sources[idx - 1] = True

    var matte_cache = Dict[Int, Optional[Track[Path]]]()
    var parent_xf = Dict[Int, Track[Transform2D]]()
    var parent_charged = Dict[Int, Int]()
    var out = List[VectorNode]()

    for step in range(len(layers)):
        var idx = len(layers) - 1 - step
        if matte_sources[idx]:
            continue
        var layer = layers[idx].copy()
        if not layer.is_object():
            continue
        if field_bool(layer, "hd"):
            continue

        if field_bool(layer, "ddd"):
            ctx.warn(WARN_THREE_D_LAYER_FLATTENED, "3D layers are flattened to 2D")
        if _i64_or(layer, "bm", 0) != 0:
            ctx.warn(WARN_UNSUPPORTED_BLEND_MODE, "non-normal blend modes degrade to source-over")
        var ef = field_array(layer, "ef")
        if ef and len(ef.value()) > 0:
            ctx.warn(WARN_UNSUPPORTED_EFFECT, "layer effects are ignored")

        var ty = _i64_or(layer, "ty", -1)
        if ty == 3:
            continue
        if ty == 2:
            ctx.warn(WARN_IMAGE_LAYER_SKIPPED, "image layers are skipped")
            continue
        if ty == 5:
            ctx.warn(WARN_TEXT_LAYER_SKIPPED, "text layers are skipped")
            continue
        if not (ty == 0 or ty == 1 or ty == 4):
            ctx.warn(WARN_UNSUPPORTED_LAYER_TYPE, "unsupported layer type skipped")
            continue

        var l_ip = _f64_or(layer, "ip", comp_ip)
        var l_op = _f64_or(layer, "op", comp_op)
        var start_s = Float32(max(time.frame_to_raw_secs(l_ip), 0.0))
        var end_s = Float32(max(time.frame_to_raw_secs(l_op), 0.0))
        if end_s <= start_s + 1e-6:
            continue

        var children = List[VectorNode]()
        if ty == 4:
            var shapes = field_array(layer, "shapes")
            if shapes:
                var lowered = lower_shape_items(
                    shapes.value().copy(), time, Optional[TrimSpec](None), depth + 1, ctx
                )
                if not lowered:
                    return None
                children = lowered.value().copy()
        elif ty == 1:
            var sw = field_f32(layer, "sw")
            var sh = field_f32(layer, "sh")
            var w = sw.value() if sw else Float32(0.0)
            var h = sh.value() if sh else Float32(0.0)
            var sc_s = field_str(layer, "sc")
            var sc = Color.BLACK()
            if sc_s:
                var parsed = parse_hex_color(sc_s.value())
                if parsed:
                    sc = parsed.value()
            if w > 0.0 and h > 0.0:
                if not ctx.count_shape():
                    return None
                if not ctx.count_vertices(4):
                    return None
                var area = Area.from_rounded_rect(
                    SIMD[DType.float32, 4](0.0, 0.0, w, h),
                    SIMD[DType.float32, 4](0.0, 0.0, 0.0, 0.0),
                    FillRule.NonZero,
                )
                children.append(
                    VectorNode.of_shape(VectorShape.area(area^).fill_color(Track[Color].constant(sc)))
                )
        else:
            # ty == 0: precomp
            var ref_o = field_str(layer, "refId")
            if not ref_o:
                ctx.warn(WARN_MISSING_PRECOMP_ASSET, "precomp layer missing refId")
                continue
            var ref_id = ref_o.value()
            if _contains_str(precomp_stack, ref_id) or len(precomp_stack) >= ctx.limits.max_precomp_depth:
                ctx.error = LottieError(
                    ERR_PRECOMP_DEPTH_EXCEEDED,
                    "precomp depth exceeded (max " + String(ctx.limits.max_precomp_depth) + ")",
                )
                return None
            var asset_o = precomps.get(ref_id)
            if not asset_o:
                ctx.warn(WARN_MISSING_PRECOMP_ASSET, "precomp asset not found")
                continue
            var asset = asset_o.value().copy()
            var st = _f64_or(layer, "st", 0.0)
            var sr = _f64_or(layer, "sr", 1.0)
            var child_time = time.child(st, sr)
            precomp_stack.append(ref_id)
            var res = Optional[List[VectorNode]](List[VectorNode]())
            var sub_layers = field_array(asset, "layers")
            if sub_layers:
                res = lower_layers(
                    sub_layers.value(),
                    comp_ip,
                    comp_op,
                    comp_dur,
                    child_time,
                    precomps,
                    precomp_stack,
                    depth + 1,
                    ctx,
                )
            _ = precomp_stack.pop()
            if not res:
                return None
            children = res.value().copy()

        if len(children) == 0:
            continue

        var xf_o = parse_transform(obj_get(layer, "ks"), time, ctx)
        if not xf_o:
            return None
        var xf = xf_o.value().copy()
        var group = VectorGroup().set_transform(xf.transform.copy()).set_opacity(xf.opacity.copy())
        var nm = field_str(layer, "nm")
        if nm:
            group = group^.set_name(nm.value())
        if start_s > 1e-4 or (comp_dur > 0.0 and end_s + 1e-4 < comp_dur):
            group = group^.set_time_range(start_s, end_s)
        var clip = extract_layer_mask(layer, time, ctx)
        if failed(ctx):
            return None
        if clip:
            group = group^.set_clip(clip.value().copy())
        for c in range(len(children)):
            group.push(children[c].copy())

        # Track matte operates in the layer's parent coordinate space.
        var wrapped = group^
        var tt = _i64_or(layer, "tt", 0)
        if tt >= 1 and tt <= 4:
            var mode = VectorMatteMode.ALPHA
            if tt == 2:
                mode = VectorMatteMode.ALPHA_INVERTED
            elif tt == 3:
                mode = VectorMatteMode.LUMA
            elif tt == 4:
                mode = VectorMatteMode.LUMA_INVERTED
            if tt != 1:
                ctx.warn(
                    WARN_UNSUPPORTED_MATTE_MODE,
                    "inverted and luma track mattes degrade on the shape backend",
                )
            var src_idx = Optional[Int](None)
            var tp = field_i64(layer, "tp")
            if tp:
                var found = by_ind.get(tp.value())
                if found:
                    src_idx = Optional[Int](found.value())
            elif idx > 0:
                src_idx = Optional[Int](idx - 1)
            if src_idx:
                var s_idx = src_idx.value()
                var matte_path: Optional[Track[Path]]
                var seen = matte_cache.get(s_idx)
                if seen:
                    var cached = seen.value().copy()
                    if cached:
                        var path = cached.value().copy()
                        var verts = path_track_vertex_count(path)
                        if verts > 0 and not ctx.count_vertices(verts):
                            return None
                        var keys = path.key_count()
                        if keys > 0 and not ctx.count_keyframes(keys):
                            return None
                    matte_path = cached^
                else:
                    var extracted = Optional[Track[Path]](None)
                    var src_layer = layers[s_idx].copy()
                    if src_layer.is_object():
                        extracted = extract_matte_path(src_layer, time, ctx)
                    if failed(ctx):
                        return None
                    matte_cache[s_idx] = extracted.copy()
                    matte_path = extracted^
                if matte_path:
                    var matte = VectorMatte(mode, matte_path.value().copy())
                    wrapped = VectorGroup().set_matte(matte^).group(wrapped^)

        # Apply ancestor parent transform chain (transforms only, matching After Effects).
        var final_group = wrap_with_parents(
            layer, wrapped^, layers, by_ind, time, parent_xf, parent_charged, ctx
        )
        if not final_group:
            return None
        out.append(VectorNode.of_group(final_group.value().copy()))

    return out^


def wrap_with_parents(
    layer: Value,
    var group: VectorGroup,
    layers: List[Value],
    by_ind: Dict[Int64, Int],
    time: TimeMap,
    mut parent_xf: Dict[Int, Track[Transform2D]],
    mut parent_charged: Dict[Int, Int],
    mut ctx: LowerCtx,
) -> Optional[VectorGroup]:
    """Wraps `group` in each ancestor's transform, nearest parent innermost (lower/layers.rs
    `wrap_with_parents`). Cycles and chains past `MAX_PARENT_HOPS` are cut with a warning."""
    var cur_parent = field_i64(layer, "parent")
    if not cur_parent:
        return Optional[VectorGroup](group^)

    var visited = List[Int64]()
    var own_ind = field_i64(layer, "ind")
    if own_ind:
        visited.append(own_ind.value())
    var hops = 0
    while cur_parent:
        var pid = cur_parent.value()
        if hops >= MAX_PARENT_HOPS or pid in visited:
            ctx.warn(WARN_PARENT_CYCLE_BROKEN, "cyclic layer parent chain broken")
            break
        visited.append(pid)
        hops += 1
        var found = by_ind.get(pid)
        if not found:
            break
        var p_idx = found.value()
        var p_layer = layers[p_idx].copy()
        if not p_layer.is_object():
            break
        var p_xf: Track[Transform2D]
        var cached_xf = parent_xf.get(p_idx)
        if cached_xf:
            p_xf = cached_xf.value().copy()
            var charged = parent_charged.get(p_idx).value()
            if charged > 0 and not ctx.count_keyframes(charged):
                return None
        else:
            var before = ctx.keys_seen
            var xf_o = parse_transform(obj_get(p_layer, "ks"), time, ctx)
            if not xf_o:
                return None
            var charged = ctx.keys_seen - before
            p_xf = xf_o.value().transform.copy()
            parent_xf[p_idx] = p_xf.copy()
            parent_charged[p_idx] = charged
        group = VectorGroup().set_transform(p_xf^).group(group^)
        cur_parent = field_i64(p_layer, "parent")
    return Optional[VectorGroup](group^)
