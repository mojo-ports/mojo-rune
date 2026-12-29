# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/lower/masks.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Additive layer masks and track-matte geometry, lowered into animated paths (lower/masks.rs).

Ported here (78.11): `extract_layer_mask`, `extract_matte_path`, and their helpers (rect, ellipse
and transformed path tracks), plus the anim.rs helpers they need: `parse_path_track`,
`path_vertex_count`, `path_track_vertex_count`, and `build_path_track`.

Error convention: upstream `Result<Option<T>, LottieError>` becomes `Optional[T]` with the failure in
`ctx.error`. `None` with `failed(ctx)` true is a budget or parse failure; `None` with it false means
"no mask" or "no matte". Callers must check `failed(ctx)` before reading `None` as absence.
"""

from rune_json.value import Value
from rune_shape.path import Path
from rune_shape.shape_gradient import F4
from rune_vector.item.mod import sample_transform_track, sample_v2_track
from rune_vector.lottie.compose import (
    TimeMap,
    check_expression,
    is_animated_prop,
    parse_keyframe_easing,
    parse_scalar_track,
    parse_transform,
    parse_vec2_track,
)
from rune_vector.lottie.dotlottie.data_uri import NO_ERROR
from rune_vector.lottie.limits import LottieError, WARN_UNSUPPORTED_MASK_MODE
from rune_vector.lottie.lower.group import find_group_transform
from rune_vector.lottie.parse import LowerCtx, parse_bezier_path
from rune_vector.lottie.shared_types_78_6 import (
    field_array,
    field_bool,
    field_f32,
    field_f64,
    field_i64,
    field_str,
    obj_get,
)
from rune_vector.morph.mod import (
    ellipse_path,
    morph_paths,
    path_track_is_constant,
    rounded_rect_path,
    sample_path,
    transform_path,
)
from rune_vector.scene import MAX_GROUP_DEPTH, VectorClip, transform_track_is_constant
from rune_vector.style import sample_f32_track
from rune_vector.track import Track, TrackEasing, TrackKey, track_from_keys, track_is_constant
from rune_vector.transform import Transform2D

comptime V2 = SIMD[DType.float32, 2]
comptime TIME_MERGE_EPS: Float32 = 1e-4
comptime EPS_T: Float64 = 1e-6


def failed(ctx: LowerCtx) -> Bool:
    """True when a budget or parse failure is recorded in `ctx.error`."""
    return ctx.error.kind != NO_ERROR


def path_vertex_count(path: Path) -> Int:
    """Flattened vertices owned by one `Path` (anim.rs `path_vertex_count`)."""
    var total = 0
    for s in range(len(path.subpaths)):
        total += len(path.subpaths[s].points)
    return total


def path_track_vertex_count(track: Track[Path]) -> Int:
    """Vertices across all keyframes, or the constant pose (anim.rs `path_track_vertex_count`)."""
    var constant = track.as_constant()
    if constant:
        return path_vertex_count(constant.value())
    var total = 0
    for i in range(len(track.keys)):
        total += path_vertex_count(track.keys[i].value)
    return total


@fieldwise_init
struct PathRawKey(Copyable, Movable):
    """Signed-second keyframe of a `Path` track before clamping to the composition."""

    var time: Float64
    var value: Path
    var easing: TrackEasing


def build_path_track(var keys: List[PathRawKey], default: Path) -> Track[Path]:
    """Generic `build_track_from_raw` for `Path` (anim.rs): stable time sort, clamps to `t >= 0`, and
    interpolates the crossing into a key at 0 when keys precede the composition start."""
    var n = len(keys)
    if n <= 1:
        if n == 1:
            return Track[Path].constant(keys[0].value.copy())
        return Track[Path].constant(default.copy())
    for i in range(1, n):
        var j = i
        while j > 0 and keys[j - 1].time > keys[j].time:
            var tmp = keys[j - 1].copy()
            keys[j - 1] = keys[j].copy()
            keys[j] = tmp^
            j -= 1
    var out = List[TrackKey[Path]]()
    var started = False
    for idx in range(n):
        var cur = keys[idx].copy()
        if cur.time >= -EPS_T:
            if not started and idx > 0:
                var prev = keys[idx - 1].copy()
                var span = cur.time - prev.time
                if prev.time < -EPS_T and cur.time > EPS_T and span > EPS_T:
                    var u = -prev.time / span
                    if u < 0.0:
                        u = 0.0
                    if u > 1.0:
                        u = 1.0
                    var eased = prev.easing.eval(u, span)
                    var v0 = morph_paths(prev.value, cur.value, eased)
                    out.append(TrackKey[Path](0.0, v0^, prev.easing.copy()))
            started = True
            var t = Float32(cur.time)
            if t < 0.0:
                t = 0.0
            out.append(TrackKey[Path](t, cur.value.copy(), cur.easing.copy()))
    if len(out) == 0:
        return Track[Path].constant(keys[n - 1].value.copy())
    var built = track_from_keys[Path](out^)
    if built:
        return built.value().copy()
    return Track[Path].constant(default.copy())


def parse_path_track(
    prop_val: Optional[Value], reverse: Bool, time: TimeMap, mut ctx: LowerCtx
) -> Optional[Track[Path]]:
    """Static or animated Bodymovin Bezier shape (`ks` / `pt`) as `Track[Path]`. None only on failure."""
    if not prop_val:
        return Track[Path].constant(Path())
    var prop = prop_val.value().copy()
    if not prop.is_object():
        return Track[Path].constant(Path())
    check_expression(prop, ctx)
    var k_opt = obj_get(prop, "k")
    if not k_opt:
        return Track[Path].constant(Path())
    var k = k_opt.value().copy()
    if not is_animated_prop(prop):
        var p = parse_bezier_path(k, reverse, ctx)
        if not p:
            return None
        return Track[Path].constant(p.value().copy())
    if not k.is_array():
        return Track[Path].constant(Path())
    var arr = k.items.copy()
    if len(arr) > ctx.limits.max_keyframes:
        ctx.error = LottieError.keyframe_limit_exceeded(ctx.limits.max_keyframes)
        return None
    if not ctx.count_keyframes(len(arr)):
        return None
    var raw = List[PathRawKey]()
    for idx in range(len(arr)):
        var kf = arr[idx].copy()
        if not kf.is_object():
            continue
        var frame_opt = field_f64(kf, "t")
        if not frame_opt:
            continue
        var shape_val = obj_get(kf, "s")
        if not shape_val and idx > 0:
            var prev = arr[idx - 1].copy()
            if prev.is_object():
                shape_val = obj_get(prev, "e")
        var path = Path()
        if shape_val:
            var parsed = parse_bezier_path(shape_val.value().copy(), reverse, ctx)
            if not parsed:
                return None
            path = parsed.value().copy()
        raw.append(
            PathRawKey(time.frame_to_raw_secs(frame_opt.value()), path^, parse_keyframe_easing(kf))
        )
    return build_path_track(raw^, Path())


def _sorted_unique_times(var times: List[Float32], max_keys: Int) -> List[Float32]:
    """Stable insertion sort; drops a time within `1e-4` of the last kept one; caps the count."""
    var n = len(times)
    for i in range(1, n):
        var j = i
        while j > 0 and times[j - 1] > times[j]:
            var tmp = times[j - 1]
            times[j - 1] = times[j]
            times[j] = tmp
            j -= 1
    var out = List[Float32]()
    for i in range(n):
        if len(out) >= max_keys:
            break
        var t = times[i]
        if len(out) > 0 and abs(t - out[len(out) - 1]) <= TIME_MERGE_EPS:
            continue
        out.append(t)
    return out^


def _append_key_times[T: Copyable & Deinitable](track: Track[T], mut times: List[Float32]):
    for i in range(len(track.keys)):
        times.append(track.keys[i].time)


def _rect_path_at(center: Track[V2], size: Track[V2], radius: Track[Float32], t: Float64) -> Path:
    var c = sample_v2_track(center, t)
    var s = sample_v2_track(size, t)
    var r = sample_f32_track(radius, t)
    if r < 0.0:
        r = 0.0
    return rounded_rect_path(F4(c[0] - s[0] * 0.5, c[1] - s[1] * 0.5, s[0], s[1]), F4(r, r, r, r))


def _sample_rect_to_path(
    center: Track[V2], size: Track[V2], radius: Track[Float32], mut ctx: LowerCtx
) -> Optional[Track[Path]]:
    """Animated or constant rounded rectangle (`rc` item) as a `Track[Path]`."""
    if track_is_constant[V2](center) and track_is_constant[V2](size) and track_is_constant[Float32](radius):
        var p = _rect_path_at(center, size, radius, 0.0)
        if not ctx.count_vertices(path_vertex_count(p)):
            return None
        return Track[Path].constant(p^)
    var times = List[Float32]()
    _append_key_times[V2](center, times)
    _append_key_times[V2](size, times)
    _append_key_times[Float32](radius, times)
    var uniq = _sorted_unique_times(times^, ctx.limits.max_keyframes)
    var keys = List[TrackKey[Path]]()
    for i in range(len(uniq)):
        var t = uniq[i]
        var p = _rect_path_at(center, size, radius, Float64(t))
        if not ctx.count_vertices(path_vertex_count(p)):
            return None
        keys.append(TrackKey[Path](t, p^, TrackEasing.Linear()))
    var built = track_from_keys[Path](keys^)
    if built:
        return built.value().copy()
    return Track[Path].constant(_rect_path_at(center, size, radius, 0.0))


def _ellipse_path_at(center: Track[V2], radius: Track[V2], t: Float64) -> Path:
    return ellipse_path(sample_v2_track(center, t), sample_v2_track(radius, t))


def _sample_ellipse_to_path(
    center: Track[V2], radius: Track[V2], mut ctx: LowerCtx
) -> Optional[Track[Path]]:
    """Animated or constant ellipse (`el` item) as a `Track[Path]`."""
    if track_is_constant[V2](center) and track_is_constant[V2](radius):
        var p = _ellipse_path_at(center, radius, 0.0)
        if not ctx.count_vertices(path_vertex_count(p)):
            return None
        return Track[Path].constant(p^)
    var times = List[Float32]()
    _append_key_times[V2](center, times)
    _append_key_times[V2](radius, times)
    var uniq = _sorted_unique_times(times^, ctx.limits.max_keyframes)
    var keys = List[TrackKey[Path]]()
    for i in range(len(uniq)):
        var t = uniq[i]
        var p = _ellipse_path_at(center, radius, Float64(t))
        if not ctx.count_vertices(path_vertex_count(p)):
            return None
        keys.append(TrackKey[Path](t, p^, TrackEasing.Linear()))
    var built = track_from_keys[Path](keys^)
    if built:
        return built.value().copy()
    return Track[Path].constant(_ellipse_path_at(center, radius, 0.0))


def _transform_path_track(
    path: Track[Path], xform: Track[Transform2D], mut ctx: LowerCtx
) -> Optional[Track[Path]]:
    """Maps a `Track[Path]` through a `Track[Transform2D]` into parent space."""
    if path_track_is_constant(path) and transform_track_is_constant(xform):
        var m0 = sample_transform_track(xform, 0.0).to_affine()
        return Track[Path].constant(transform_path(sample_path(path, 0.0), m0))
    var times = List[Float32]()
    _append_key_times[Path](path, times)
    _append_key_times[Transform2D](xform, times)
    if len(times) == 0:
        times.append(0.0)
    var uniq = _sorted_unique_times(times^, ctx.limits.max_keyframes)
    var extra = len(uniq) - (len(path.keys) + len(xform.keys))
    if extra > 0:
        if not ctx.count_keyframes(extra):
            return None
    var keys = List[TrackKey[Path]]()
    for idx in range(len(uniq)):
        var t = uniq[idx]
        var p = sample_path(path, Float64(t))
        if idx > 0:
            if not ctx.count_vertices(path_vertex_count(p)):
                return None
        var m = sample_transform_track(xform, Float64(t)).to_affine()
        keys.append(TrackKey[Path](t, transform_path(p, m), TrackEasing.Linear()))
    var built = track_from_keys[Path](keys^)
    if built:
        return built.value().copy()
    var m0 = sample_transform_track(xform, 0.0).to_affine()
    return Track[Path].constant(transform_path(sample_path(path, 0.0), m0))


def _extract_first_shape_path(
    items: List[Value], time: TimeMap, depth: Int, mut ctx: LowerCtx
) -> Optional[Track[Path]]:
    """First usable shape (`sh`, `rc`, `el`, or a group's first) of a shape list, as a path track."""
    if depth >= MAX_GROUP_DEPTH // 2:
        return None
    if not ctx.count_walk_steps(len(items)):
        return None
    for iv_idx in range(len(items)):
        var item = items[iv_idx].copy()
        if not item.is_object():
            continue
        if field_bool(item, "hd"):
            continue
        var ty_opt = field_str(item, "ty")
        var ty = ty_opt.value() if ty_opt else String("")
        if ty == "sh":
            var d = field_i64(item, "d")
            var rev = (d.value() == 3) if d else False
            return parse_path_track(obj_get(item, "ks"), rev, time, ctx)
        elif ty == "rc":
            var c = parse_vec2_track(obj_get(item, "p"), V2(0.0, 0.0), 1.0, time, ctx)
            if not c:
                return None
            var s = parse_vec2_track(obj_get(item, "s"), V2(0.0, 0.0), 1.0, time, ctx)
            if not s:
                return None
            var r = parse_scalar_track(obj_get(item, "r"), 0.0, 1.0, time, ctx)
            if not r:
                return None
            return _sample_rect_to_path(c.value().copy(), s.value().copy(), r.value().copy(), ctx)
        elif ty == "el":
            var c = parse_vec2_track(obj_get(item, "p"), V2(0.0, 0.0), 1.0, time, ctx)
            if not c:
                return None
            var r = parse_vec2_track(obj_get(item, "s"), V2(0.0, 0.0), 0.5, time, ctx)
            if not r:
                return None
            return _sample_ellipse_to_path(c.value().copy(), r.value().copy(), ctx)
        elif ty == "gr":
            var sub_opt = field_array(item, "it")
            if sub_opt:
                var sub = sub_opt.value().copy()
                var gx = find_group_transform(sub, time, ctx)
                if not gx:
                    return None
                var group_xform = gx.value().transform.copy()
                var inner = _extract_first_shape_path(sub, time, depth + 1, ctx)
                if failed(ctx):
                    return None
                if inner:
                    return _transform_path_track(inner.value().copy(), group_xform, ctx)
    return None


def extract_layer_mask(layer: Value, time: TimeMap, mut ctx: LowerCtx) -> Optional[VectorClip]:
    """The layer's first additive, non-inverted mask as a clip (`masksProperties`). Others warn."""
    var masks_opt = field_array(layer, "masksProperties")
    if not masks_opt:
        return None
    var masks = masks_opt.value().copy()
    if not ctx.count_walk_steps(len(masks)):
        return None
    var first_clip = Optional[VectorClip](None)
    for mi in range(len(masks)):
        var m = masks[mi].copy()
        if not m.is_object():
            continue
        var mode = String("a")
        var mode_opt = field_str(m, "mode")
        if mode_opt:
            mode = mode_opt.value()
        if mode == "n":
            continue
        var inv = field_bool(m, "inv")
        if mode == "a" and not inv and not first_clip:
            var pt = parse_path_track(obj_get(m, "pt"), False, time, ctx)
            if not pt:
                return None
            first_clip = Optional[VectorClip](VectorClip(pt.value().copy()))
        else:
            ctx.warn(
                WARN_UNSUPPORTED_MASK_MODE,
                "non-additive, inverted, or stacked masks degrade to primary additive clip",
            )
    return first_clip^


def extract_matte_path(matte_layer: Value, time: TimeMap, mut ctx: LowerCtx) -> Optional[Track[Path]]:
    """Primary path of a track-matte source layer, transformed into the parent's space."""
    var xf_opt = parse_transform(obj_get(matte_layer, "ks"), time, ctx)
    if not xf_opt:
        return None
    var matte_xform = xf_opt.value().transform.copy()
    var ty_opt = field_i64(matte_layer, "ty")
    var ty = ty_opt.value() if ty_opt else Int64(-1)
    var local = Optional[Track[Path]](None)
    if ty == 1:
        var sw_opt = field_f32(matte_layer, "sw")
        var sh_opt = field_f32(matte_layer, "sh")
        var w = sw_opt.value() if sw_opt else Float32(0.0)
        var h = sh_opt.value() if sh_opt else Float32(0.0)
        if w > 0.0 and h > 0.0:
            local = Optional[Track[Path]](
                Track[Path].constant(rounded_rect_path(F4(0.0, 0.0, w, h), F4(0.0, 0.0, 0.0, 0.0)))
            )
    elif ty == 4:
        var shapes = field_array(matte_layer, "shapes")
        if shapes:
            local = _extract_first_shape_path(shapes.value().copy(), time, 0, ctx)
            if failed(ctx):
                return None
    if not local:
        return None
    return _transform_path_track(local.value().copy(), matte_xform, ctx)
