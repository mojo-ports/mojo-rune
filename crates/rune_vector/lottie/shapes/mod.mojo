# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/shapes.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bodymovin shape-layer item lowering: paths, rectangles, ellipses, polystars, fills, gradients,
strokes, dashes, trim paths, round corners, and repeaters (shapes.rs `lower_shape_items`).

Error convention, as in lower/layers.mojo: upstream `Result<_, LottieError>` becomes `Optional[_]`
with the failure in `ctx.error`. `None` means failure; callers check it.

Deviations, all forced by Mojo 1.3 (no closures, no trait objects, no Rust enums with data):
- `ShapeGeom` is one struct with a `kind` tag (`SG_*`) and every field, not a Rust enum.
- `AreaCache::get_or_insert` takes the build step as explicit `_area_from_path` /
  `_area_from_rect` calls that check the cache first.
- `round_radius` / `repeater` / `group_trim` are `Optional` locals, not borrowed references.
- `Track::sample` and `Track::is_constant` are free functions (`sample_*_track`, `_is_const`)
  because `Track` has no methods for them here.
"""

from std.math import isfinite

from rune_core.color import Color
from rune_json.value import Value
from rune_shape.path import Path
from rune_shape.shape_area import Area
from rune_shape.stroke_core import DEFAULT_MITER_LIMIT, FillRule, LineCap, LineJoin
from rune_vector.item.mod import VectorShape, sample_v2_track
from rune_vector.lottie.compose import (
    EPS_T,
    TimeMap,
    check_expression,
    is_animated_prop,
    parse_gradient_track,
    parse_keyframe_easing,
    parse_scalar_track,
    parse_vec2_track,
)
from rune_vector.lottie.limits import ERR_KEYFRAME_LIMIT_EXCEEDED, LottieError, WARN_MERGE_PATHS_DEGRADED
from rune_vector.lottie.lower.group import find_group_transform
from rune_vector.lottie.lower.masks import parse_path_track
from rune_vector.lottie.parse import LowerCtx
from rune_vector.lottie.shapes.rect_points import rounded_rect_points_libm
from rune_vector.lottie.shapes.cost import fill_copy_cost, stroke_copy_cost
from rune_vector.lottie.shapes.repeater import apply_repeater, round_half_away
from rune_vector.lottie.shapes.retained import path_track_vertex_count, path_vertex_count
from rune_vector.lottie.shared_types_78_6 import (
    field_array,
    field_bool,
    field_f32,
    field_f64,
    field_i64,
    field_str,
    obj_get,
    srgb_array_to_color,
)
from rune_vector.morph.mod import MorphPath, ellipse_path, regular_polygon_path, star_path
from rune_vector.scene import MAX_GROUP_DEPTH, VectorGroup, VectorNode
from rune_vector.style import VectorFill, VectorStroke, sample_f32_track, sample_gradient_track
from rune_vector.track import Track, TrackEasing, TrackKey, lerp_color, track_from_keys
from rune_vector.transform import Transform2D

comptime V2 = SIMD[DType.float32, 2]
comptime V4 = SIMD[DType.float32, 4]
comptime MAX_DASH_ARRAY_LEN: Int = 256
comptime FRAC_PI_2_F32: Float32 = 1.57079637050628662
comptime PI_F32: Float32 = 3.14159265358979323846

comptime SG_PATH: Int = 0
comptime SG_RECT: Int = 1
comptime SG_STATIC_RECT: Int = 2
comptime SG_ELLIPSE: Int = 3
comptime SG_STATIC_ELLIPSE: Int = 4
comptime SG_POLYSTAR: Int = 5


struct TrimSpec(Copyable, Movable):
    """Start, end and offset tracks of a trim (`tm` item or inherited from a group)."""

    var start: Track[Float32]
    var end: Track[Float32]
    var offset: Track[Float32]

    def __init__(out self, var start: Track[Float32], var end: Track[Float32], var offset: Track[Float32]):
        self.start = start^
        self.end = end^
        self.offset = offset^


struct AreaCache(Copyable, Movable):
    """Triangulated areas for one geometry, one slot per fill rule (`AreaCache`)."""

    var non_zero: Optional[Area]
    var even_odd: Optional[Area]

    def __init__(out self):
        self.non_zero = None
        self.even_odd = None

    def get(self, rule: FillRule) -> Optional[Area]:
        if rule == FillRule.NonZero:
            return self.non_zero.copy()
        return self.even_odd.copy()

    def put(mut self, rule: FillRule, var area: Area):
        if rule == FillRule.NonZero:
            self.non_zero = Optional[Area](area^)
        else:
            self.even_odd = Optional[Area](area^)

    def max_vertices(self) -> Int:
        var a = 0
        if self.non_zero:
            a = self.non_zero.value().vertex_count()
        var b = 0
        if self.even_odd:
            b = self.even_odd.value().vertex_count()
        return max(a, b)


struct ShapeGeom(Copyable, Movable):
    """One geometry item waiting for a paint item (the Rust `ShapeGeom` enum, flattened)."""

    var kind: Int
    var item_idx: Int
    var emitted: Bool
    var path_track: Track[Path]
    var areas: AreaCache
    var vertices: Int
    var center: Track[V2]
    var size: Track[V2]
    var radius: Track[Float32]
    var ell_radius: Track[V2]
    var rotate: Track[Float32]
    var rect: V4
    var radii: V4
    var points: List[V2]
    var path: Path

    def __init__(out self, kind: Int, item_idx: Int):
        self.kind = kind
        self.item_idx = item_idx
        self.emitted = False
        self.path_track = Track[Path].constant(Path())
        self.areas = AreaCache()
        self.vertices = 0
        self.center = Track[V2].constant(V2(0.0, 0.0))
        self.size = Track[V2].constant(V2(0.0, 0.0))
        self.radius = Track[Float32].constant(0.0)
        self.ell_radius = Track[V2].constant(V2(0.0, 0.0))
        self.rotate = Track[Float32].constant(0.0)
        self.rect = V4(0.0)
        self.radii = V4(0.0)
        self.points = List[V2]()
        self.path = Path()


struct ColorRawKey(Copyable, Movable):
    """Signed-second colour keyframe before the clamp to the composition (`RawKey<Color>`)."""

    var time: Float64
    var value: Color
    var easing: TrackEasing

    def __init__(out self, time: Float64, value: Color, var easing: TrackEasing):
        self.time = time
        self.value = value
        self.easing = easing^


# ---- small helpers ---------------------------------------------------------------------------


def _is_const[T: Copyable & Deinitable](track: Track[T]) -> Bool:
    return Bool(track.const_value)


def _i64_or(obj: Value, key: String, default: Int64) -> Int64:
    var v = field_i64(obj, key)
    if v:
        return v.value()
    return default


def _ty(item: Value) -> String:
    var t = field_str(item, "ty")
    if t:
        return t.value()
    return String("")


def _clamp_round(v: Float32, lo: Int, hi: Int) -> Int:
    """`(v.round() as isize).clamp(lo, hi)`: NaN maps to `lo`, infinities saturate."""
    if v != v:
        return lo
    if v >= Float32(hi):
        return hi
    if v <= Float32(lo):
        return lo
    return Int(round_half_away(v))


def _sorted_dedup_times(var times: List[Float32], max_keys: Int) -> List[Float32]:
    """Ascending sort, then drops any time within 1e-4 of the last kept time, then truncates."""
    for i in range(1, len(times)):
        var j = i
        while j > 0 and times[j - 1] > times[j]:
            var tmp = times[j - 1]
            times[j - 1] = times[j]
            times[j] = tmp
            j -= 1
    var out = List[Float32]()
    for i in range(len(times)):
        if len(out) > 0 and abs(times[i] - out[len(out) - 1]) <= 1e-4:
            continue
        out.append(times[i])
    while len(out) > max_keys:
        _ = out.pop()
    return out^


def _charge_area(area: Area, mut charged: Int, mut ctx: LowerCtx) -> Bool:
    """Charges the vertices of `area` beyond what is already charged for this geometry."""
    var verts = area.vertex_count()
    var extra = verts - charged
    if extra > 0:
        if not ctx.count_vertices(extra):
            return False
    charged = max(charged, verts)
    return True


def _area_from_path(mut geom: ShapeGeom, path: Path, rule: FillRule, mut ctx: LowerCtx) -> Optional[Area]:
    var hit = geom.areas.get(rule)
    if hit:
        return hit^
    var built = Area.new(path, rule)
    if not _charge_area(built, geom.vertices, ctx):
        return None
    geom.areas.put(rule, built.copy())
    return Optional[Area](built^)


def _area_from_rect(
    mut geom: ShapeGeom, rule: FillRule, mut ctx: LowerCtx
) -> Optional[Area]:
    var hit = geom.areas.get(rule)
    if hit:
        return hit^
    var built = Area.from_rounded_rect_points(geom.rect, geom.radii, geom.points.copy(), rule)
    if not _charge_area(built, geom.vertices, ctx):
        return None
    geom.areas.put(rule, built.copy())
    return Optional[Area](built^)


def _origin_at(center: Track[V2], size: Track[V2], t: Float64) -> V2:
    var c = sample_v2_track(center, t)
    var s = sample_v2_track(size, t)
    return V2(c[0] - s[0] * 0.5, c[1] - s[1] * 0.5)


def _rect_origin_track(center: Track[V2], size: Track[V2], max_keyframes: Int) -> Track[V2]:
    """Rectangle top-left corner track from centre and size tracks (`build_rect_origin_track`)."""
    if _is_const(center) and _is_const(size):
        return Track[V2].constant(_origin_at(center, size, 0.0))
    if _is_const(size):
        var s = sample_v2_track(size, 0.0)
        var keys = List[TrackKey[V2]]()
        for i in range(len(center.keys)):
            var k = center.keys[i].copy()
            keys.append(
                TrackKey[V2](
                    k.time,
                    V2(k.value[0] - s[0] * 0.5, k.value[1] - s[1] * 0.5),
                    k.easing.copy(),
                )
            )
        var built = track_from_keys[V2](keys^)
        if built:
            return built.value().copy()
        return Track[V2].constant(_origin_at(center, size, 0.0))
    if _is_const(center):
        var c = sample_v2_track(center, 0.0)
        var keys = List[TrackKey[V2]]()
        for i in range(len(size.keys)):
            var k = size.keys[i].copy()
            keys.append(
                TrackKey[V2](
                    k.time,
                    V2(c[0] - k.value[0] * 0.5, c[1] - k.value[1] * 0.5),
                    k.easing.copy(),
                )
            )
        var built = track_from_keys[V2](keys^)
        if built:
            return built.value().copy()
        return Track[V2].constant(_origin_at(center, size, 0.0))
    var times = List[Float32]()
    for i in range(len(center.keys)):
        times.append(center.keys[i].time)
    for i in range(len(size.keys)):
        times.append(size.keys[i].time)
    var sorted_times = _sorted_dedup_times(times^, max_keyframes)
    var keys = List[TrackKey[V2]]()
    for i in range(len(sorted_times)):
        var t = sorted_times[i]
        keys.append(TrackKey[V2](t, _origin_at(center, size, Float64(t)), TrackEasing.Linear()))
    var built = track_from_keys[V2](keys^)
    if built:
        return built.value().copy()
    return Track[V2].constant(_origin_at(center, size, 0.0))


def _uniform_radii_track(radius: Track[Float32]) -> Track[V4]:
    """Four equal corner radii from one radius track, clamped to non-negative."""
    if _is_const(radius):
        var r = max(sample_f32_track(radius, 0.0), 0.0)
        return Track[V4].constant(V4(r))
    var keys = List[TrackKey[V4]]()
    for i in range(len(radius.keys)):
        var k = radius.keys[i].copy()
        var r = max(k.value, 0.0)
        keys.append(TrackKey[V4](k.time, V4(r), k.easing.copy()))
    var built = track_from_keys[V4](keys^)
    if built:
        return built.value().copy()
    return Track[V4].constant(V4(0.0))


def _geom_cost(geom: ShapeGeom) -> Tuple[Int, Int]:
    """(vertices, keyframes) charged again when a geometry is re-emitted (`geom_cost`)."""
    if geom.kind == SG_PATH:
        var verts = max(path_track_vertex_count(geom.path_track), geom.areas.max_vertices())
        return (verts, geom.path_track.key_count())
    if geom.kind == SG_RECT:
        return (0, geom.center.key_count() + geom.size.key_count() + geom.radius.key_count())
    if geom.kind == SG_STATIC_RECT:
        return (geom.vertices, 0)
    if geom.kind == SG_ELLIPSE:
        return (0, geom.center.key_count() + geom.ell_radius.key_count())
    if geom.kind == SG_STATIC_ELLIPSE:
        return (geom.vertices, 0)
    return (geom.vertices, geom.center.key_count() + geom.rotate.key_count())


def _paint_cost(fill: Optional[VectorFill], stroke: Optional[VectorStroke]) -> Int:
    var n = 0
    if fill:
        n += fill_copy_cost(fill.value().copy())
    if stroke:
        n += stroke_copy_cost(stroke.value().copy())
    return n


def _polystar_transform(center: Track[V2], rotate: Track[Float32], max_keyframes: Int) -> Track[Transform2D]:
    """Centre and rotation folded into one transform track (`PolyStar` branch of emit)."""
    if _is_const(center) and _is_const(rotate):
        var c = sample_v2_track(center, 0.0)
        var r = sample_f32_track(rotate, 0.0)
        return Track[Transform2D].constant(Transform2D().translated(c).rotated(r))
    var times = List[Float32]()
    for i in range(len(center.keys)):
        times.append(center.keys[i].time)
    for i in range(len(rotate.keys)):
        times.append(rotate.keys[i].time)
    if len(times) == 0:
        times.append(0.0)
    var sorted_times = _sorted_dedup_times(times^, max_keyframes)
    var keys = List[TrackKey[Transform2D]]()
    for i in range(len(sorted_times)):
        var t = sorted_times[i]
        var c = sample_v2_track(center, Float64(t))
        var r = sample_f32_track(rotate, Float64(t))
        keys.append(
            TrackKey[Transform2D](
                t, Transform2D().translated(c).rotated(r), TrackEasing.Linear()
            )
        )
    var built = track_from_keys[Transform2D](keys^)
    if built:
        return built.value().copy()
    return Track[Transform2D].constant(Transform2D())


# ---- item parsers ----------------------------------------------------------------------------


def parse_color_track(
    prop_val: Optional[Value], default: Color, time: TimeMap, mut ctx: LowerCtx
) -> Optional[Track[Color]]:
    """Static or animated colour property (`parse_color_track`). None only on a budget failure."""
    if not prop_val:
        return Optional[Track[Color]](Track[Color].constant(default))
    var pv = prop_val.value().copy()
    if not pv.is_object():
        if pv.is_array():
            var direct = srgb_array_to_color(pv.items.copy())
            if direct:
                return Optional[Track[Color]](Track[Color].constant(direct.value()))
        return Optional[Track[Color]](Track[Color].constant(default))
    check_expression(pv, ctx)
    var k_opt = obj_get(pv, "k")
    if not k_opt:
        return Optional[Track[Color]](Track[Color].constant(default))
    var k = k_opt.value().copy()
    if not is_animated_prop(pv):
        var c = default
        if k.is_array():
            var cc = srgb_array_to_color(k.items.copy())
            if cc:
                c = cc.value()
        return Optional[Track[Color]](Track[Color].constant(c))
    if not k.is_array():
        return Optional[Track[Color]](Track[Color].constant(default))
    var arr = k.items.copy()
    if len(arr) > ctx.limits.max_keyframes:
        ctx.error = LottieError(
            ERR_KEYFRAME_LIMIT_EXCEEDED,
            "lottie keyframe count exceeded limit (" + String(ctx.limits.max_keyframes) + ")",
        )
        return None
    if not ctx.count_keyframes(len(arr)):
        return None
    var raw = List[ColorRawKey]()
    for idx in range(len(arr)):
        var kf = arr[idx].copy()
        if not kf.is_object():
            continue
        var frame_o = field_f64(kf, "t")
        if not frame_o:
            continue
        var c = default
        var found = False
        var s_opt = obj_get(kf, "s")
        if s_opt and s_opt.value().is_array():
            var cc = srgb_array_to_color(s_opt.value().items.copy())
            if cc:
                c = cc.value()
                found = True
        if not found and idx > 0:
            var prev = arr[idx - 1].copy()
            if prev.is_object():
                var e_opt = obj_get(prev, "e")
                if e_opt and e_opt.value().is_array():
                    var cc = srgb_array_to_color(e_opt.value().items.copy())
                    if cc:
                        c = cc.value()
        raw.append(
            ColorRawKey(
                time.frame_to_raw_secs(frame_o.value()), c, parse_keyframe_easing(kf)
            )
        )
    return Optional[Track[Color]](_build_color_track(raw^, default))


def _build_color_track(var keys: List[ColorRawKey], default: Color) -> Track[Color]:
    """Clamps signed-second colour keys to the composition (`build_track_from_raw` for Color)."""
    if len(keys) <= 1:
        if len(keys) == 1:
            return Track[Color].constant(keys[0].value)
        return Track[Color].constant(default)
    # Stable insertion sort by time, so equal timestamps keep their order.
    for i in range(1, len(keys)):
        var j = i
        while j > 0 and keys[j - 1].time > keys[j].time:
            var tmp = keys[j - 1].copy()
            keys[j - 1] = keys[j].copy()
            keys[j] = tmp^
            j -= 1
    var out = List[TrackKey[Color]]()
    var started = False
    for idx in range(len(keys)):
        var cur = keys[idx].copy()
        if cur.time >= -EPS_T:
            if not started and idx > 0:
                var prev = keys[idx - 1].copy()
                var span = cur.time - prev.time
                if prev.time < -EPS_T and cur.time > EPS_T and span > EPS_T:
                    var u = min(max(-prev.time / span, 0.0), 1.0)
                    var eased = prev.easing.eval(u, span)
                    var v0 = lerp_color(prev.value, cur.value, Float32(eased))
                    out.append(TrackKey[Color](0.0, v0, prev.easing.copy()))
            started = True
            var t = Float32(cur.time)
            if t < 0.0:
                t = 0.0
            out.append(TrackKey[Color](t, cur.value, cur.easing.copy()))
    if len(out) == 0:
        return Track[Color].constant(keys[len(keys) - 1].value)
    var built = track_from_keys[Color](out^)
    if built:
        return built.value().copy()
    return Track[Color].constant(default)


def parse_trim(item: Value, time: TimeMap, mut ctx: LowerCtx) -> Optional[TrimSpec]:
    """Trim item (`tm`): start, end and offset tracks, with reversed bounds swapped (`parse_trim`)."""
    var raw_s_o = parse_scalar_track(obj_get(item, "s"), 0.0, 0.01, time, ctx)
    if not raw_s_o:
        return None
    var raw_e_o = parse_scalar_track(obj_get(item, "e"), 100.0, 0.01, time, ctx)
    if not raw_e_o:
        return None
    var offset_o = parse_scalar_track(obj_get(item, "o"), 0.0, 1.0 / 360.0, time, ctx)
    if not offset_o:
        return None
    var raw_s = raw_s_o.value().copy()
    var raw_e = raw_e_o.value().copy()
    var offset = offset_o.value().copy()

    # Normalize start > end (Lottie permits reversed trim bounds) into start <= end.
    if _is_const(raw_s) and _is_const(raw_e):
        var a = sample_f32_track(raw_s, 0.0)
        var b = sample_f32_track(raw_e, 0.0)
        return Optional[TrimSpec](
            TrimSpec(
                Track[Float32].constant(min(a, b)),
                Track[Float32].constant(max(a, b)),
                offset^,
            )
        )
    var needs_swap = sample_f32_track(raw_s, 0.0) > sample_f32_track(raw_e, 0.0)
    for i in range(len(raw_s.keys)):
        var k = raw_s.keys[i].copy()
        if k.value > sample_f32_track(raw_e, Float64(k.time)):
            needs_swap = True
    for i in range(len(raw_e.keys)):
        var k = raw_e.keys[i].copy()
        if sample_f32_track(raw_s, Float64(k.time)) > k.value:
            needs_swap = True
    if not needs_swap:
        return Optional[TrimSpec](TrimSpec(raw_s^, raw_e^, offset^))

    var times = List[Float32]()
    for i in range(len(raw_s.keys)):
        times.append(raw_s.keys[i].time)
    for i in range(len(raw_e.keys)):
        times.append(raw_e.keys[i].time)
    var sorted_times = _sorted_dedup_times(times^, ctx.limits.max_keyframes)
    var extra_keys = len(sorted_times) * 2 - (raw_s.key_count() + raw_e.key_count())
    if extra_keys > 0:
        if not ctx.count_keyframes(extra_keys):
            return None
    var s_keys = List[TrackKey[Float32]]()
    var e_keys = List[TrackKey[Float32]]()
    for i in range(len(sorted_times)):
        var t = sorted_times[i]
        var a = sample_f32_track(raw_s, Float64(t))
        var b = sample_f32_track(raw_e, Float64(t))
        s_keys.append(TrackKey[Float32](t, min(a, b), TrackEasing.Linear()))
        e_keys.append(TrackKey[Float32](t, max(a, b), TrackEasing.Linear()))
    var start_o = track_from_keys[Float32](s_keys^)
    var end_o = track_from_keys[Float32](e_keys^)
    var start = raw_s.copy()
    if start_o:
        start = start_o.value().copy()
    var end = raw_e.copy()
    if end_o:
        end = end_o.value().copy()
    return Optional[TrimSpec](TrimSpec(start^, end^, offset^))


def parse_stroke(
    item: Value,
    is_gradient: Bool,
    trim: Optional[TrimSpec],
    time: TimeMap,
    mut ctx: LowerCtx,
) -> Optional[VectorStroke]:
    """Solid (`st`) or gradient (`gs`) stroke with caps, joins, dashes and trim (`parse_stroke`)."""
    var color: Track[Color]
    if is_gradient:
        var g_o = parse_gradient_track(item, time, ctx)
        if not g_o:
            return None
        var g = g_o.value().copy()
        if _is_const(g):
            var mid = sample_gradient_track(g, 0.0).sample(0.5)
            color = Track[Color].constant(mid)
        else:
            var keys = List[TrackKey[Color]]()
            for i in range(len(g.keys)):
                var k = g.keys[i].copy()
                keys.append(TrackKey[Color](k.time, k.value.sample(0.5), k.easing.copy()))
            var built = track_from_keys[Color](keys^)
            if built:
                color = built.value().copy()
            else:
                color = Track[Color].constant(Color.WHITE())
    else:
        var c_o = parse_color_track(obj_get(item, "c"), Color.WHITE(), time, ctx)
        if not c_o:
            return None
        color = c_o.value().copy()

    var width_o = parse_scalar_track(obj_get(item, "w"), 1.0, 1.0, time, ctx)
    if not width_o:
        return None
    var opacity_o = parse_scalar_track(obj_get(item, "o"), 100.0, 0.01, time, ctx)
    if not opacity_o:
        return None
    var cap_v = _i64_or(item, "lc", 2)
    var cap = LineCap.Round
    if cap_v == 1:
        cap = LineCap.Butt
    elif cap_v == 3:
        cap = LineCap.Square
    var join_v = _i64_or(item, "lj", 2)
    var join = LineJoin.Round
    if join_v == 1:
        join = LineJoin.Miter
    elif join_v == 3:
        join = LineJoin.Bevel
    var miter = DEFAULT_MITER_LIMIT
    var ml = field_f32(item, "ml")
    if ml:
        miter = ml.value()

    var stroke = VectorStroke(color^, width_o.value().copy())
    stroke = stroke^.set_cap(cap).set_join(join).set_miter_limit(miter).set_opacity(opacity_o.value().copy())

    var dashes_o = field_array(item, "d")
    if dashes_o:
        var dashes = dashes_o.value().copy()
        if not ctx.count_walk_steps(len(dashes)):
            return None
        var dash_array = List[Float32]()
        var dash_offset = Optional[Track[Float32]](None)
        for i in range(len(dashes)):
            var dobj = dashes[i].copy()
            if not dobj.is_object():
                continue
            var n = field_str(dobj, "n")
            var name = String("")
            if n:
                name = n.value()
            if name == "o":
                var off_o = parse_scalar_track(obj_get(dobj, "v"), 0.0, 1.0, time, ctx)
                if not off_o:
                    return None
                dash_offset = Optional[Track[Float32]](off_o.value().copy())
            elif name == "d" or name == "g":
                var v_o = parse_scalar_track(obj_get(dobj, "v"), 0.0, 1.0, time, ctx)
                if not v_o:
                    return None
                if len(dash_array) < MAX_DASH_ARRAY_LEN:
                    dash_array.append(max(sample_f32_track(v_o.value(), 0.0), 0.0))
        if len(dash_array) > 0:
            var dash_units = len(dash_array) // 16
            if dash_units > 0:
                if not ctx.count_keyframes(dash_units):
                    return None
            stroke = stroke^.set_dash_array(dash_array^)
            if dash_offset:
                stroke = stroke^.set_dash_offset(dash_offset.value().copy())

    if trim:
        var tr = trim.value().copy()
        stroke = stroke^.set_trim(tr.start.copy(), tr.end.copy()).set_trim_offset(tr.offset.copy())
    return Optional[VectorStroke](stroke^)


# ---- painting --------------------------------------------------------------------------------


def emit_painted_geoms(
    mut geoms: List[ShapeGeom],
    paint_idx: Int,
    round_radius: Optional[Track[Float32]],
    fill: Optional[VectorFill],
    stroke: Optional[VectorStroke],
    mut out: List[VectorNode],
    mut ctx: LowerCtx,
) -> Bool:
    """Emits one `VectorShape` per geometry item that precedes the paint item `paint_idx`
    (`emit_painted_geoms`). False on a budget failure (reason in `ctx.error`)."""
    var paint_cost = _paint_cost(fill, stroke)
    var has_rule = Bool(fill)
    var rule = FillRule.NonZero
    if fill:
        rule = fill.value().rule
    var paint_used = False
    for step in range(len(geoms)):
        var gi = len(geoms) - 1 - step
        if geoms[gi].item_idx >= paint_idx:
            continue
        if not ctx.count_shape():
            return False
        if geoms[gi].emitted:
            var cost = _geom_cost(geoms[gi])
            if cost[0] > 0:
                if not ctx.count_vertices(cost[0]):
                    return False
            if cost[1] > 0:
                if not ctx.count_keyframes(cost[1]):
                    return False
        if paint_used and paint_cost > 0:
            if not ctx.count_keyframes(paint_cost):
                return False
        geoms[gi].emitted = True
        paint_used = True

        var shape: VectorShape
        var kind = geoms[gi].kind
        if kind == SG_PATH:
            if _is_const(geoms[gi].path_track):
                if has_rule:
                    var const_path = geoms[gi].path_track.const_value.value().copy()
                    var area_o = _area_from_path(geoms[gi], const_path, rule, ctx)
                    if not area_o:
                        return False
                    shape = VectorShape.area(area_o.value().copy())
                else:
                    shape = VectorShape.path(sample_path_const(geoms[gi].path_track))
            else:
                shape = VectorShape.morph(MorphPath.from_track(geoms[gi].path_track.copy()))
        elif kind == SG_RECT:
            var origin = _rect_origin_track(geoms[gi].center, geoms[gi].size, ctx.limits.max_keyframes)
            var use_round = _is_const(geoms[gi].radius) and sample_f32_track(geoms[gi].radius, 0.0) <= 0.0
            var eff_radius = geoms[gi].radius.copy()
            if use_round and round_radius:
                eff_radius = round_radius.value().copy()
            var radii = _uniform_radii_track(eff_radius)
            shape = VectorShape.animated_rect(origin^, geoms[gi].size.copy(), radii^)
        elif kind == SG_STATIC_RECT:
            if has_rule:
                var area_o = _area_from_rect(geoms[gi], rule, ctx)
                if not area_o:
                    return False
                shape = VectorShape.area(area_o.value().copy())
            elif len(geoms[gi].points) == 0:
                shape = VectorShape.path(Path())
            else:
                shape = VectorShape.path(Path().polygon(geoms[gi].points.copy()))
        elif kind == SG_ELLIPSE:
            shape = VectorShape.ellipse(geoms[gi].center.copy(), geoms[gi].ell_radius.copy())
        elif kind == SG_STATIC_ELLIPSE:
            if has_rule:
                var area_o = _area_from_path(geoms[gi], geoms[gi].path.copy(), rule, ctx)
                if not area_o:
                    return False
                shape = VectorShape.area(area_o.value().copy())
            else:
                shape = VectorShape.path(geoms[gi].path.copy())
        else:
            var xform = _polystar_transform(geoms[gi].center, geoms[gi].rotate, ctx.limits.max_keyframes)
            var base: VectorShape
            if has_rule:
                var area_o = _area_from_path(geoms[gi], geoms[gi].path.copy(), rule, ctx)
                if not area_o:
                    return False
                base = VectorShape.area(area_o.value().copy())
            else:
                base = VectorShape.path(geoms[gi].path.copy())
            shape = base^.set_transform(xform^)

        if fill:
            shape = shape^.set_fill(fill.value().copy())
        if stroke:
            shape = shape^.set_stroke(stroke.value().copy())
        out.append(VectorNode.of_shape(shape^))
    return True


def sample_path_const(track: Track[Path]) -> Path:
    """Path of a constant track (the `track.sample(0.0)` of a constant)."""
    return track.const_value.value().copy()


# ---- item walker -----------------------------------------------------------------------------


def lower_shape_items(
    items: List[Value],
    time: TimeMap,
    inherited_trim: Optional[TrimSpec],
    depth: Int,
    mut ctx: LowerCtx,
) -> Optional[List[VectorNode]]:
    """Lowers one Bodymovin `shapes` array into draw-ordered nodes (`lower_shape_items`)."""
    if depth >= MAX_GROUP_DEPTH:
        return Optional[List[VectorNode]](List[VectorNode]())
    if not ctx.count_walk_steps(len(items)):
        return None

    var group_trim = inherited_trim.copy()
    var round_radius = Optional[Track[Float32]](None)
    var repeater = Optional[Value](None)
    var geoms = List[ShapeGeom]()

    for idx in range(len(items)):
        var item = items[idx].copy()
        if not item.is_object():
            continue
        if field_bool(item, "hd"):
            continue
        var ty = _ty(item)
        if ty == "sh":
            if not ctx.count_shape():
                return None
            var rev = _i64_or(item, "d", 1) == 3
            var before_verts = ctx.vertices_seen
            var track_o = parse_path_track(obj_get(item, "ks"), rev, time, ctx)
            if not track_o:
                return None
            var charged = ctx.vertices_seen - before_verts
            var g = ShapeGeom(SG_PATH, idx)
            g.path_track = track_o.value().copy()
            g.vertices = charged
            geoms.append(g^)
        elif ty == "rc":
            if not ctx.count_shape():
                return None
            var center_o = parse_vec2_track(obj_get(item, "p"), V2(0.0, 0.0), 1.0, time, ctx)
            if not center_o:
                return None
            var size_o = parse_vec2_track(obj_get(item, "s"), V2(0.0, 0.0), 1.0, time, ctx)
            if not size_o:
                return None
            var radius_o = parse_scalar_track(obj_get(item, "r"), 0.0, 1.0, time, ctx)
            if not radius_o:
                return None
            var g = ShapeGeom(SG_RECT, idx)
            g.center = center_o.value().copy()
            g.size = size_o.value().copy()
            g.radius = radius_o.value().copy()
            geoms.append(g^)
        elif ty == "el":
            if not ctx.count_shape():
                return None
            var center_o = parse_vec2_track(obj_get(item, "p"), V2(0.0, 0.0), 1.0, time, ctx)
            if not center_o:
                return None
            var radius_o = parse_vec2_track(obj_get(item, "s"), V2(0.0, 0.0), 0.5, time, ctx)
            if not radius_o:
                return None
            var center = center_o.value().copy()
            var radius = radius_o.value().copy()
            # Constant centre and radius bake into the flattened path, so gradient coordinates
            # stay group-local. `d` is ignored, so static and animated ellipses match.
            if _is_const(center) and _is_const(radius):
                var path = ellipse_path(sample_v2_track(center, 0.0), sample_v2_track(radius, 0.0))
                var vertices = path_vertex_count(path)
                if not ctx.count_vertices(vertices):
                    return None
                var g = ShapeGeom(SG_STATIC_ELLIPSE, idx)
                g.path = path^
                g.vertices = vertices
                geoms.append(g^)
            else:
                var g = ShapeGeom(SG_ELLIPSE, idx)
                g.center = center^
                g.ell_radius = radius^
                geoms.append(g^)
        elif ty == "sr":
            if not ctx.count_shape():
                return None
            var is_star = _i64_or(item, "sy", 1) == 1
            var pts_o = parse_scalar_track(obj_get(item, "pt"), 5.0, 1.0, time, ctx)
            if not pts_o:
                return None
            var or_o = parse_scalar_track(obj_get(item, "or"), 20.0, 1.0, time, ctx)
            if not or_o:
                return None
            var ir_o = parse_scalar_track(obj_get(item, "ir"), 10.0, 1.0, time, ctx)
            if not ir_o:
                return None
            var center_o = parse_vec2_track(obj_get(item, "p"), V2(0.0, 0.0), 1.0, time, ctx)
            if not center_o:
                return None
            var rotate_o = parse_scalar_track(obj_get(item, "r"), 0.0, PI_F32 / 180.0, time, ctx)
            if not rotate_o:
                return None
            # `VectorGeometry` has no animated polystar variant: `pt`, `or` and `ir` are sampled
            # at t = 0 (`os` and `is` are ignored); `p` and `r` animate through the transform.
            var count = _clamp_round(sample_f32_track(pts_o.value(), 0.0), 3, 256)
            var outer = max(sample_f32_track(or_o.value(), 0.0), 0.0)
            var inner = max(sample_f32_track(ir_o.value(), 0.0), 0.0)
            var path: Path
            if is_star:
                path = star_path(V2(0.0, 0.0), outer, inner, count, -FRAC_PI_2_F32)
            else:
                path = regular_polygon_path(V2(0.0, 0.0), outer, count, -FRAC_PI_2_F32)
            var vertices = path_vertex_count(path)
            if not ctx.count_vertices(vertices):
                return None
            var g = ShapeGeom(SG_POLYSTAR, idx)
            g.path = path^
            g.center = center_o.value().copy()
            g.rotate = rotate_o.value().copy()
            g.vertices = vertices
            geoms.append(g^)
        elif ty == "tm":
            var trim_o = parse_trim(item, time, ctx)
            if not trim_o:
                return None
            group_trim = Optional[TrimSpec](trim_o.value().copy())
        elif ty == "rd":
            var rr_o = parse_scalar_track(obj_get(item, "r"), 0.0, 1.0, time, ctx)
            if not rr_o:
                return None
            round_radius = Optional[Track[Float32]](rr_o.value().copy())
        elif ty == "rp":
            repeater = Optional[Value](item.copy())
        elif ty == "mm":
            ctx.warn(WARN_MERGE_PATHS_DEGRADED, "merge-paths boolean ops degrade to standard winding")

    # Freeze constant rectangles only after the whole group is scanned, so `rd` is resolved.
    for gi in range(len(geoms)):
        if geoms[gi].kind != SG_RECT:
            continue
        if not (_is_const(geoms[gi].center) and _is_const(geoms[gi].size)):
            continue
        var eff_radius = geoms[gi].radius.copy()
        if _is_const(geoms[gi].radius) and sample_f32_track(geoms[gi].radius, 0.0) <= 0.0:
            if round_radius:
                eff_radius = round_radius.value().copy()
        if not _is_const(eff_radius):
            continue
        var c = sample_v2_track(geoms[gi].center, 0.0)
        var s = sample_v2_track(geoms[gi].size, 0.0)
        var rect = V4(c[0] - s[0] * 0.5, c[1] - s[1] * 0.5, s[0], s[1])
        var r = sample_f32_track(eff_radius, 0.0)
        var rv: Float32 = 0.0
        if isfinite(r):
            rv = max(r, 0.0)
        var radii = V4(rv)
        var raw_points = rounded_rect_points_libm(rect, radii)
        var points = List[V2]()
        if len(raw_points) >= 3:
            points = raw_points^
        var vertices = len(points)
        if not ctx.count_vertices(vertices):
            return None
        geoms[gi].kind = SG_STATIC_RECT
        geoms[gi].rect = rect
        geoms[gi].radii = radii
        geoms[gi].points = points^
        geoms[gi].vertices = vertices

    var nodes = List[VectorNode]()
    for step in range(len(items)):
        var idx = len(items) - 1 - step
        var item = items[idx].copy()
        if not item.is_object():
            continue
        if field_bool(item, "hd"):
            continue
        var ty = _ty(item)
        if ty == "gr":
            var sub_o = field_array(item, "it")
            if sub_o:
                var sub = sub_o.value().copy()
                var xf_o = find_group_transform(sub, time, ctx)
                if not xf_o:
                    return None
                var xf = xf_o.value().copy()
                var sub_nodes_o = lower_shape_items(sub, time, group_trim.copy(), depth + 1, ctx)
                if not sub_nodes_o:
                    return None
                var sub_nodes = sub_nodes_o.value().copy()
                if len(sub_nodes) > 0:
                    var g = VectorGroup().set_transform(xf.transform.copy()).set_opacity(xf.opacity.copy())
                    var nm = field_str(item, "nm")
                    if nm:
                        g = g^.set_name(nm.value())
                    for n in range(len(sub_nodes)):
                        g.push(sub_nodes[n].copy())
                    nodes.append(VectorNode.of_group(g^))
        elif ty == "fl":
            var color_o = parse_color_track(obj_get(item, "c"), Color.WHITE(), time, ctx)
            if not color_o:
                return None
            var opacity_o = parse_scalar_track(obj_get(item, "o"), 100.0, 0.01, time, ctx)
            if not opacity_o:
                return None
            var rule = FillRule.NonZero
            if _i64_or(item, "r", 1) == 2:
                rule = FillRule.EvenOdd
            var fill = VectorFill.solid(color_o.value().copy()).rule_(rule).set_opacity(opacity_o.value().copy())
            if not emit_painted_geoms(
                geoms, idx, round_radius.copy(), Optional[VectorFill](fill^), Optional[VectorStroke](None), nodes, ctx
            ):
                return None
        elif ty == "gf":
            var grad_o = parse_gradient_track(item, time, ctx)
            if not grad_o:
                return None
            var opacity_o = parse_scalar_track(obj_get(item, "o"), 100.0, 0.01, time, ctx)
            if not opacity_o:
                return None
            var rule = FillRule.NonZero
            if _i64_or(item, "r", 1) == 2:
                rule = FillRule.EvenOdd
            var fill = VectorFill.gradient(grad_o.value().copy()).rule_(rule).set_opacity(opacity_o.value().copy())
            if not emit_painted_geoms(
                geoms, idx, round_radius.copy(), Optional[VectorFill](fill^), Optional[VectorStroke](None), nodes, ctx
            ):
                return None
        elif ty == "st" or ty == "gs":
            var stroke_o = parse_stroke(item, ty == "gs", group_trim.copy(), time, ctx)
            if not stroke_o:
                return None
            if not emit_painted_geoms(
                geoms,
                idx,
                round_radius.copy(),
                Optional[VectorFill](None),
                Optional[VectorStroke](stroke_o.value().copy()),
                nodes,
                ctx,
            ):
                return None

    if repeater:
        if len(nodes) > 0:
            return apply_repeater(repeater.value().copy(), nodes^, time, ctx)
    return Optional[List[VectorNode]](nodes^)
