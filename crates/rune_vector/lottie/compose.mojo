# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/compose.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Gradient stop decoding, multi-channel track composition, and decomposed `Transform2D`
lowering for Bodymovin / Lottie properties.

Ported here (78.8): gradient stop decoding (`decode_gradient_stops`, `build_shape_gradient`,
`gradient_heap_stop_units`), `combine_pair_tracks`, `parse_transform` and `compose_transform_sample`,
plus the keyframe helpers that compose.rs imports from anim.rs (`TimeMap`, `check_expression`,
`is_animated_prop`, `parse_keyframe_easing`, `parse_scalar_track`, `parse_vec2_track`).

Deviations:
- anim.rs's track decoders live here. anim.mojo is still the 78.7 stub, and these helpers are
  needed by compose.rs, so they sit next to their only consumer. Rust `Track<f32>` decoding
  runs through the `Track[Vec2F]` builder with the y lane ignored (`_track_x`), so one raw-key
  path serves both; componentwise lerp equals the scalar lerp on the x lane.
- Rust `Option<&T>` arguments are `Optional[Value]`; `Result<_, LottieError>` is `Optional[_]`
  with the failure stored in `LowerCtx.error` (see parse.mojo).
- `parse_gradient_track` (animated gradient path) lerps stop lists with `gradient_lerp`, which lives
  in lottie/gradient_lerp.mojo (the VectorLerp for `Gradient` from rune-vector track.rs; rune_shape has none).
"""

from std.math import isfinite, sqrt
from rune_core.color import Color
from rune_motion.easing import Easing
from rune_motion.oklab import srgb_decode
from rune_json.value import Value
from rune_shape.shape_gradient import Gradient as ShapeGradient
from rune_vector.lottie.gradient_lerp import gradient_lerp
from rune_vector.lottie.limits import (
    ERR_KEYFRAME_LIMIT_EXCEEDED,
    LottieError,
    WARN_EXPRESSION_IGNORED,
)
from rune_vector.lottie.parse import LowerCtx
from rune_vector.lottie.shared_types_78_6 import (
    Vec2F,
    field_array,
    field_bool,
    field_f64,
    field_i64,
    field_obj,
    obj_get,
    obj_has,
    parse_vec2,
    val_f32,
)
from rune_vector.track import (
    Track,
    TrackEasing,
    TrackKey,
    lerp_f32,
    sample_step,
    track_from_keys,
)
from rune_vector.transform import Transform2D, libm_sin_cos

comptime MERGE_CURVE_SUBDIVS: Int = 8
comptime MAX_GRADIENT_STOPS: Int = 64
comptime SPATIAL_SUBDIVS: Int = 12
comptime EPS_T: Float64 = 1e-6
comptime PI_F32: Float32 = 3.14159265358979323846


@fieldwise_init
struct TimeMap(Copyable, ImplicitlyCopyable, Movable):
    """Maps local composition/precomp frames into root scene seconds."""

    var comp_ip: Float64
    var frame_rate: Float64
    var offset_frames: Float64
    var stretch: Float64

    def frame_to_raw_secs(self, frame: Float64) -> Float64:
        var root_frame = self.offset_frames + frame * self.stretch
        return (root_frame - self.comp_ip) / self.frame_rate

    def child(self, st_frames: Float64, stretch: Float64) -> TimeMap:
        var sr = stretch
        if not isfinite(sr) or abs(sr) <= 1e-6:
            sr = 1.0
        return TimeMap(
            self.comp_ip,
            self.frame_rate,
            self.offset_frames + st_frames * self.stretch,
            self.stretch * sr,
        )


@fieldwise_init
struct RawKey(Copyable, Movable):
    """Signed-second keyframe before `build_track_v2` clamps it to the composition."""

    var time: Float64
    var value: Vec2F
    var easing: TrackEasing


@fieldwise_init
struct GradientStop(Copyable, ImplicitlyCopyable, Movable):
    var pos: Float32
    var color: Color


@fieldwise_init
struct TransformTracks(Copyable, Movable):
    """Rust `(Track<Transform2D>, Track<f32>)` pair from `parse_transform`."""

    var transform: Track[Transform2D]
    var opacity: Track[Float32]


def _clamp01(x: Float32) -> Float32:
    if x < 0.0:
        return 0.0
    if x > 1.0:
        return 1.0
    return x


def _clamp_unit64(x: Float64) -> Float64:
    if x < 0.0:
        return 0.0
    if x > 1.0:
        return 1.0
    return x


def _is_linear(e: TrackEasing) -> Bool:
    match e:
        case TrackEasing.Linear():
            return True
        case _:
            return False


def _is_hold(e: TrackEasing) -> Bool:
    return e.is_hold()


def _is_const[T: Copyable & Deinitable](track: Track[T]) -> Bool:
    return Bool(track.const_value)


def _lerp_v2(a: Vec2F, b: Vec2F, t: Float32) -> Vec2F:
    return Vec2F(lerp_f32(a[0], b[0], t), lerp_f32(a[1], b[1], t))


def _sample_f32(track: Track[Float32], t: Float64) -> Float32:
    """Rust `Track<f32>::sample`: constant value, or the keyframe at/around `t`."""
    if track.const_value:
        return track.const_value.value()
    var step = sample_step[Float32](track.keys, t)
    if step.seg < 0:
        return track.keys[step.index].value
    return lerp_f32(track.keys[step.seg].value, track.keys[step.seg + 1].value, step.t)


def _sample_v2(track: Track[Vec2F], t: Float64) -> Vec2F:
    """Rust `Track<[f32; 2]>::sample`."""
    if track.const_value:
        return track.const_value.value()
    var step = sample_step[Vec2F](track.keys, t)
    if step.seg < 0:
        return track.keys[step.index].value
    return _lerp_v2(track.keys[step.seg].value, track.keys[step.seg + 1].value, step.t)


def _track_x(track: Track[Vec2F]) -> Track[Float32]:
    """Projects a `Track[Vec2F]` built from scalar keys onto its x lane."""
    if track.const_value:
        return Track[Float32].constant(track.const_value.value()[0])
    var keys = List[TrackKey[Float32]]()
    for k in track.keys:
        keys.append(TrackKey[Float32](k.time, k.value[0], k.easing.copy()))
    return Track[Float32](Optional[Float32](None), keys^)


# --- Gradient stops --------------------------------------------------------------------------


def _stop_heap_units(stop_count: Int) -> Int:
    if stop_count > 2:
        return (stop_count + 3) // 4
    return 0


def gradient_heap_stop_units(track: Track[ShapeGradient]) -> Int:
    """Keyframe-equivalent budget weight for heap-allocated colour stops (`> 2` stops per ramp)
    owned by a `Track[ShapeGradient]`."""
    if track.const_value:
        return _stop_heap_units(len(track.const_value.value().colors))
    var total = 0
    for k in track.keys:
        total += _stop_heap_units(len(k.value.colors))
    return total


def decode_gradient_stops(
    raw_vals: List[Value], color_count: Int, mut ctx: LowerCtx
) -> Optional[List[GradientStop]]:
    """Decodes a Bodymovin gradient colour array (`[pos, r, g, b, ...]`, then optional alpha
    stops). None only on a budget failure."""
    var out = List[GradientStop]()
    if not ctx.count_walk_steps(len(raw_vals)):
        return None
    var cap = color_count
    if cap > MAX_GRADIENT_STOPS:
        cap = MAX_GRADIENT_STOPS
    if cap <= 0 or len(raw_vals) < 4:
        return Optional[List[GradientStop]](out^)

    var nums = List[Float32]()
    for v in raw_vals:
        var x = val_f32(v)
        if x:
            nums.append(x.value())
    var ni = 0
    for _ in range(cap):
        if ni + 3 >= len(nums):
            break
        var pos = nums[ni]
        var r = nums[ni + 1]
        var g = nums[ni + 2]
        var b = nums[ni + 3]
        ni += 4
        out.append(
            GradientStop(
                _clamp01(pos),
                Color(
                    srgb_decode(_clamp01(r)),
                    srgb_decode(_clamp01(g)),
                    srgb_decode(_clamp01(b)),
                    1.0,
                ),
            )
        )
    if len(out) < cap:
        return Optional[List[GradientStop]](out^)

    var skip = (color_count - len(out)) * 4
    if skip > len(raw_vals) or (skip > 0 and ni + skip - 1 >= len(nums)):
        return Optional[List[GradientStop]](out^)
    ni += skip

    var alpha_pos = List[Float32]()
    var alpha_val = List[Float32]()
    while len(alpha_pos) < MAX_GRADIENT_STOPS:
        if ni + 1 >= len(nums):
            break
        alpha_pos.append(_clamp01(nums[ni]))
        alpha_val.append(_clamp01(nums[ni + 1]))
        ni += 2
    if len(alpha_pos) > 0:
        var last = len(alpha_pos) - 1
        for i in range(len(out)):
            var t = out[i].pos
            var a: Float32
            if t <= alpha_pos[0]:
                a = alpha_val[0]
            elif t >= alpha_pos[last]:
                a = alpha_val[last]
            else:
                a = alpha_val[last]
                for w in range(last):
                    if t <= alpha_pos[w + 1]:
                        var span = alpha_pos[w + 1] - alpha_pos[w]
                        var u: Float32 = 1.0
                        if span > 1e-6:
                            u = _clamp01((t - alpha_pos[w]) / span)
                        a = alpha_val[w] + (alpha_val[w + 1] - alpha_val[w]) * u
                        break
            out[i].color.a = a
    return Optional[List[GradientStop]](out^)


def _stops_to_lists(stops: List[GradientStop]) -> Tuple[List[Float32], List[Color]]:
    var pos = List[Float32]()
    var cols = List[Color]()
    for s in stops:
        pos.append(s.pos)
        cols.append(s.color)
    return (pos^, cols^)


def build_shape_gradient(
    is_radial: Bool, start: Vec2F, end: Vec2F, stops: List[GradientStop]
) -> ShapeGradient:
    """Linear ramp from `start` to `end`, or a radial ramp centred on `start` with radius `|end - start|`."""
    var lists = _stops_to_lists(stops)
    if is_radial:
        var dx = end[0] - start[0]
        var dy = end[1] - start[1]
        var radius = sqrt(dx * dx + dy * dy)
        if radius < 1e-4:
            radius = 1e-4
        return ShapeGradient.radial(start, Vec2F(radius, radius), lists[0], lists[1])
    return ShapeGradient.linear(start, end, lists[0], lists[1])


# --- Keyframe helpers (anim.rs) ---------------------------------------------------------------


def check_expression(prop: Value, mut ctx: LowerCtx):
    """Records a warning when a property carries a non-empty expression string (`x`)."""
    var expr = field_str_of(prop, "x")
    if expr:
        var s = String(expr.value().strip())
        if s.byte_length() > 0:
            ctx.warn(WARN_EXPRESSION_IGNORED, "property expressions are ignored")


def field_str_of(obj: Value, key: String) -> Optional[String]:
    var v = obj.get(key)
    if not v:
        return None
    return v.value().as_str()


def is_animated_prop(prop: Value) -> Bool:
    if field_bool(prop, "a"):
        return True
    var arr = field_array(prop, "k")
    if arr and len(arr.value()) > 0:
        var first = arr.value()[0].copy()
        if first.is_object() and obj_has(first, "t"):
            return True
    return False


def _first_handle_f32(v: Value) -> Optional[Float32]:
    if v.is_number():
        return val_f32(v)
    if v.is_array() and len(v.items) > 0:
        return val_f32(v.items[0])
    return None


def parse_keyframe_easing(kf: Value) -> TrackEasing:
    """Bodymovin keyframe `{ h, o, i }` to a `TrackEasing` (Hold, Linear, or a cubic Bézier)."""
    if field_bool(kf, "h"):
        return TrackEasing.Hold()
    var o_opt = field_obj(kf, "o")
    if not o_opt:
        return TrackEasing.Linear()
    var i_opt = field_obj(kf, "i")
    if not i_opt:
        return TrackEasing.Linear()
    var o = o_opt.value().copy()
    var i = i_opt.value().copy()
    var ox_v = obj_get(o, "x")
    var oy_v = obj_get(o, "y")
    var ix_v = obj_get(i, "x")
    var iy_v = obj_get(i, "y")
    if not ox_v or not oy_v or not ix_v or not iy_v:
        return TrackEasing.Linear()
    var ox_o = _first_handle_f32(ox_v.value())
    var oy_o = _first_handle_f32(oy_v.value())
    var ix_o = _first_handle_f32(ix_v.value())
    var iy_o = _first_handle_f32(iy_v.value())
    if not ox_o or not oy_o or not ix_o or not iy_o:
        return TrackEasing.Linear()
    var ox = _clamp01(ox_o.value())
    var ix = _clamp01(ix_o.value())
    var oy = oy_o.value()
    var iy = iy_o.value()
    if abs(ox - oy) <= 1e-4 and abs(ix - iy) <= 1e-4:
        return TrackEasing.Linear()
    return TrackEasing.Curve(Easing.cubic(ox, oy, ix, iy))


def extract_scalar(v: Value) -> Optional[Float32]:
    if v.is_number():
        return val_f32(v)
    if v.is_array() and len(v.items) > 0:
        return val_f32(v.items[0])
    return None


def _build_track_v2(var keys: List[RawKey], default: Vec2F) -> Track[Vec2F]:
    """Converts signed-second keys into a non-negative `Track[Vec2F]`, preserving exact
    interpolated values across `t = 0` when keys precede the composition start."""
    if len(keys) <= 1:
        if len(keys) == 1:
            return Track[Vec2F].constant(keys[0].value)
        return Track[Vec2F].constant(default)
    # Stable insertion sort by time (equal timestamps keep their order).
    for i in range(1, len(keys)):
        var j = i
        while j > 0 and keys[j - 1].time > keys[j].time:
            var tmp = keys[j - 1].copy()
            keys[j - 1] = keys[j].copy()
            keys[j] = tmp^
            j -= 1
    var out = List[TrackKey[Vec2F]]()
    var started = False
    for idx in range(len(keys)):
        var cur = keys[idx].copy()
        if cur.time >= -EPS_T:
            if not started and idx > 0:
                var prev = keys[idx - 1].copy()
                var span = cur.time - prev.time
                if prev.time < -EPS_T and cur.time > EPS_T and span > EPS_T:
                    var u = _clamp_unit64(-prev.time / span)
                    var eased = prev.easing.eval(u, span)
                    var v0 = _lerp_v2(prev.value, cur.value, eased)
                    out.append(TrackKey[Vec2F](0.0, v0, prev.easing.copy()))
            started = True
            var t = Float32(cur.time)
            if t < 0.0:
                t = 0.0
            out.append(TrackKey[Vec2F](t, cur.value, cur.easing.copy()))
    if len(out) == 0:
        return Track[Vec2F].constant(keys[len(keys) - 1].value)
    var built = track_from_keys[Vec2F](out^)
    if built:
        return built.value().copy()
    return Track[Vec2F].constant(default)


def parse_scalar_track(
    prop_val: Optional[Value], default: Float32, scale: Float32, time: TimeMap, mut ctx: LowerCtx
) -> Optional[Track[Float32]]:
    """Static or animated Bodymovin scalar property to `Track[f32]`, multiplied by `scale`."""
    var scaled_default = default * scale
    if not prop_val:
        return Optional[Track[Float32]](Track[Float32].constant(scaled_default))
    var pv = prop_val.value().copy()
    var direct = extract_scalar(pv)
    if direct:
        return Optional[Track[Float32]](Track[Float32].constant(direct.value() * scale))
    if not pv.is_object():
        return Optional[Track[Float32]](Track[Float32].constant(scaled_default))
    check_expression(pv, ctx)
    var k_opt = pv.get("k")
    if not k_opt:
        return Optional[Track[Float32]](Track[Float32].constant(scaled_default))
    var k = k_opt.value().copy()
    if not is_animated_prop(pv):
        var v = extract_scalar(k)
        var val = default
        if v:
            val = v.value()
        return Optional[Track[Float32]](Track[Float32].constant(val * scale))
    if not k.is_array():
        return Optional[Track[Float32]](Track[Float32].constant(scaled_default))
    var arr = k.items.copy()
    if len(arr) > ctx.limits.max_keyframes:
        ctx.error = LottieError(
            ERR_KEYFRAME_LIMIT_EXCEEDED,
            "lottie keyframe count exceeded limit (" + String(ctx.limits.max_keyframes) + ")",
        )
        return None
    if not ctx.count_keyframes(len(arr)):
        return None
    var raw = List[RawKey]()
    for idx in range(len(arr)):
        var item = arr[idx].copy()
        if not item.is_object():
            continue
        var frame_o = field_f64(item, "t")
        if not frame_o:
            continue
        var start_v = Optional[Float32](None)
        var s_opt = obj_get(item, "s")
        if s_opt:
            start_v = extract_scalar(s_opt.value())
        if not start_v and idx > 0:
            var prev = arr[idx - 1].copy()
            if prev.is_object():
                var e_opt = obj_get(prev, "e")
                if e_opt:
                    start_v = extract_scalar(e_opt.value())
        var start_val = default
        if start_v:
            start_val = start_v.value()
        var easing = parse_keyframe_easing(item)
        raw.append(
            RawKey(
                time.frame_to_raw_secs(frame_o.value()),
                Vec2F(start_val * scale, 0.0),
                easing^,
            )
        )
    return Optional[Track[Float32]](_track_x(_build_track_v2(raw^, Vec2F(scaled_default, 0.0))))


def _eval_cubic_2d(p0: Vec2F, c1: Vec2F, c2: Vec2F, p1: Vec2F, u: Float32) -> Vec2F:
    var inv = 1.0 - u
    var b0 = inv * inv * inv
    var b1 = 3.0 * inv * inv * u
    var b2 = 3.0 * inv * u * u
    var b3 = u * u * u
    return Vec2F(
        b0 * p0[0] + b1 * c1[0] + b2 * c2[0] + b3 * p1[0],
        b0 * p0[1] + b1 * c1[1] + b2 * c2[1] + b3 * p1[1],
    )


def _is_nonzero_vec2(v: Vec2F) -> Bool:
    return abs(v[0]) > 1e-4 or abs(v[1]) > 1e-4


def _vec2_or(v: Optional[Value], fallback: Vec2F) -> Vec2F:
    if not v:
        return fallback
    var p = parse_vec2(v.value())
    if p:
        return p.value()
    return fallback


struct SpatialKey(Copyable, Movable):
    var time: Float64
    var start: Vec2F
    var easing: TrackEasing
    var to: Vec2F
    var ti: Vec2F

    def __init__(out self, time: Float64, start: Vec2F, var easing: TrackEasing, to: Vec2F, ti: Vec2F):
        self.time = time
        self.start = start
        self.easing = easing^
        self.to = to
        self.ti = ti


def parse_vec2_track(
    prop_val: Optional[Value], default: Vec2F, scale: Float32, time: TimeMap, mut ctx: LowerCtx
) -> Optional[Track[Vec2F]]:
    """Static, animated, or split-dimension (`s: true`) Bodymovin 2D property to `Track[Vec2F]`."""
    var scaled_default = Vec2F(default[0] * scale, default[1] * scale)
    if not prop_val:
        return Optional[Track[Vec2F]](Track[Vec2F].constant(scaled_default))
    var pv = prop_val.value().copy()
    var direct = parse_vec2(pv)
    if direct:
        var d = direct.value()
        return Optional[Track[Vec2F]](Track[Vec2F].constant(Vec2F(d[0] * scale, d[1] * scale)))
    if not pv.is_object():
        return Optional[Track[Vec2F]](Track[Vec2F].constant(scaled_default))
    check_expression(pv, ctx)
    if field_bool(pv, "s") and (obj_has(pv, "x") or obj_has(pv, "y")):
        var tx = parse_scalar_track(obj_get(pv, "x"), default[0], scale, time, ctx)
        if not tx:
            return None
        var ty = parse_scalar_track(obj_get(pv, "y"), default[1], scale, time, ctx)
        if not ty:
            return None
        return combine_pair_tracks(tx.value().copy(), ty.value().copy(), ctx)
    var k_opt = pv.get("k")
    if not k_opt:
        return Optional[Track[Vec2F]](Track[Vec2F].constant(scaled_default))
    var k = k_opt.value().copy()
    if not is_animated_prop(pv):
        var v = _vec2_or(Optional[Value](k.copy()), default)
        return Optional[Track[Vec2F]](Track[Vec2F].constant(Vec2F(v[0] * scale, v[1] * scale)))
    if not k.is_array():
        return Optional[Track[Vec2F]](Track[Vec2F].constant(scaled_default))
    var arr = k.items.copy()
    if len(arr) > ctx.limits.max_keyframes:
        ctx.error = LottieError(
            ERR_KEYFRAME_LIMIT_EXCEEDED,
            "lottie keyframe count exceeded limit (" + String(ctx.limits.max_keyframes) + ")",
        )
        return None
    if not ctx.count_keyframes(len(arr)):
        return None

    var keys = List[SpatialKey]()
    for idx in range(len(arr)):
        var item = arr[idx].copy()
        if not item.is_object():
            continue
        var frame_o = field_f64(item, "t")
        if not frame_o:
            continue
        var start_opt = Optional[Vec2F](None)
        var s_opt = obj_get(item, "s")
        if s_opt:
            start_opt = parse_vec2(s_opt.value())
        if not start_opt and idx > 0:
            var prev = arr[idx - 1].copy()
            if prev.is_object():
                var e_opt = obj_get(prev, "e")
                if e_opt:
                    start_opt = parse_vec2(e_opt.value())
        var start = default
        if start_opt:
            start = start_opt.value()
        var to = _vec2_or(obj_get(item, "to"), Vec2F(0.0, 0.0))
        var ti = _vec2_or(obj_get(item, "ti"), Vec2F(0.0, 0.0))
        keys.append(
            SpatialKey(
                time.frame_to_raw_secs(frame_o.value()),
                Vec2F(start[0] * scale, start[1] * scale),
                parse_keyframe_easing(item),
                Vec2F(to[0] * scale, to[1] * scale),
                Vec2F(ti[0] * scale, ti[1] * scale),
            )
        )

    var raw = List[RawKey]()
    var max_keys = ctx.limits.max_keyframes
    for idx in range(len(keys)):
        var t0 = keys[idx].time
        var p0 = keys[idx].start
        var easing = keys[idx].easing.copy()
        var to = keys[idx].to
        var ti = keys[idx].ti
        var has_spatial = (
            idx + 1 < len(keys)
            and not _is_hold(easing)
            and (_is_nonzero_vec2(to) or _is_nonzero_vec2(ti))
        )
        if has_spatial and len(raw) + SPATIAL_SUBDIVS < max_keys:
            var t1 = keys[idx + 1].time
            var p1 = keys[idx + 1].start
            var span = t1 - t0
            if span > EPS_T:
                if not ctx.count_keyframes(SPATIAL_SUBDIVS - 1):
                    return None
                var c1 = Vec2F(p0[0] + to[0], p0[1] + to[1])
                var c2 = Vec2F(p1[0] + ti[0], p1[1] + ti[1])
                raw.append(RawKey(t0, p0, TrackEasing.Linear()))
                for step in range(1, SPATIAL_SUBDIVS):
                    var frac = Float64(step) / Float64(SPATIAL_SUBDIVS)
                    var u = _clamp01(easing.eval(frac, span))
                    raw.append(
                        RawKey(
                            t0 + frac * span,
                            _eval_cubic_2d(p0, c1, c2, p1, u),
                            TrackEasing.Linear(),
                        )
                    )
                continue
        raw.append(RawKey(t0, p0, easing^))
    return Optional[Track[Vec2F]](_build_track_v2(raw^, scaled_default))


# --- Track composition ------------------------------------------------------------------------


def _dedup_and_subdivide_times(times: List[Float64], max_keys: Int) -> List[Float64]:
    """Sorts, merges times within 1e-4, and inserts `MERGE_CURVE_SUBDIVS` samples per gap."""
    var sorted_t = times.copy()
    for i in range(1, len(sorted_t)):
        var j = i
        while j > 0 and sorted_t[j - 1] > sorted_t[j]:
            var tmp = sorted_t[j - 1]
            sorted_t[j - 1] = sorted_t[j]
            sorted_t[j] = tmp
            j -= 1
    var unique = List[Float64]()
    for t_raw in sorted_t:
        var t = t_raw
        if t < 0.0:
            t = 0.0
        if len(unique) == 0 or abs(t - unique[len(unique) - 1]) > 1e-4:
            unique.append(t)
    if len(unique) <= 1:
        return unique^
    var out = List[Float64]()
    for w in range(len(unique) - 1):
        var t0 = unique[w]
        var t1 = unique[w + 1]
        out.append(t0)
        var span = t1 - t0
        if span > 1e-4 and len(out) + MERGE_CURVE_SUBDIVS < max_keys:
            for s in range(1, MERGE_CURVE_SUBDIVS):
                out.append(t0 + span * (Float64(s) / Float64(MERGE_CURVE_SUBDIVS)))
    out.append(unique[len(unique) - 1])
    return out^


def _collect_track_times[T: Copyable & Deinitable](
    track: Track[T], mut out: List[Float64], mut non_linear: Bool
):
    for k in track.keys:
        out.append(Float64(k.time))
        if not _is_linear(k.easing):
            non_linear = True


def _sorted_dedup_times(var times: List[Float64]) -> List[Float64]:
    for i in range(1, len(times)):
        var j = i
        while j > 0 and times[j - 1] > times[j]:
            var tmp = times[j - 1]
            times[j - 1] = times[j]
            times[j] = tmp
            j -= 1
    var out = List[Float64]()
    for t in times:
        if len(out) == 0 or abs(t - out[len(out) - 1]) > 1e-4:
            out.append(t)
    return out^


def combine_pair_tracks(
    var tx: Track[Float32], var ty: Track[Float32], mut ctx: LowerCtx
) -> Optional[Track[Vec2F]]:
    """Combines two independent `Track[f32]` channels into one `Track[Vec2F]`."""
    if _is_const(tx) and _is_const(ty):
        return Optional[Track[Vec2F]](
            Track[Vec2F].constant(Vec2F(_sample_f32(tx, 0.0), _sample_f32(ty, 0.0)))
        )
    if _is_const(tx):
        var x = _sample_f32(tx, 0.0)
        var keys = List[TrackKey[Vec2F]]()
        for k in ty.keys:
            keys.append(TrackKey[Vec2F](k.time, Vec2F(x, k.value), k.easing.copy()))
        var built = track_from_keys[Vec2F](keys^)
        if built:
            return Optional[Track[Vec2F]](built.value().copy())
        return Optional[Track[Vec2F]](Track[Vec2F].constant(Vec2F(x, _sample_f32(ty, 0.0))))
    if _is_const(ty):
        var y = _sample_f32(ty, 0.0)
        var keys = List[TrackKey[Vec2F]]()
        for k in tx.keys:
            keys.append(TrackKey[Vec2F](k.time, Vec2F(k.value, y), k.easing.copy()))
        var built = track_from_keys[Vec2F](keys^)
        if built:
            return Optional[Track[Vec2F]](built.value().copy())
        return Optional[Track[Vec2F]](Track[Vec2F].constant(Vec2F(_sample_f32(tx, 0.0), y)))

    var times = List[Float64]()
    var non_linear = False
    _collect_track_times[Float32](tx, times, non_linear)
    _collect_track_times[Float32](ty, times, non_linear)
    var sample_times: List[Float64]
    if non_linear:
        sample_times = _dedup_and_subdivide_times(times, ctx.limits.max_keyframes)
    else:
        sample_times = _sorted_dedup_times(times^)
    var extra = len(sample_times) - (len(tx.keys) + len(ty.keys))
    if extra > 0:
        if not ctx.count_keyframes(extra):
            return None
    var keys = List[TrackKey[Vec2F]]()
    for t in sample_times:
        keys.append(
            TrackKey[Vec2F](
                Float32(t),
                Vec2F(_sample_f32(tx, t), _sample_f32(ty, t)),
                TrackEasing.Linear(),
            )
        )
    var built = track_from_keys[Vec2F](keys^)
    if built:
        return Optional[Track[Vec2F]](built.value().copy())
    return Optional[Track[Vec2F]](
        Track[Vec2F].constant(Vec2F(_sample_f32(tx, 0.0), _sample_f32(ty, 0.0)))
    )


def compose_transform_sample(
    anchor: Vec2F,
    position: Vec2F,
    scale: Vec2F,
    rotate: Float32,
    skew: Float32,
    skew_axis: Float32,
) -> Transform2D:
    var sc = libm_sin_cos(skew_axis)
    var sa_s = sc[0]
    var sa_c = sc[1]
    var sk = Vec2F(0.0, 0.0)
    if abs(skew) > 1e-5:
        sk = Vec2F(-skew * sa_c, -skew * sa_s)
    return Transform2D(
        Vec2F(position[0] - anchor[0], position[1] - anchor[1]),
        scale,
        rotate,
        sk,
        anchor,
    )


def _transform_identity() -> Transform2D:
    return Transform2D.IDENTITY()


def _collect_all_times(
    anchor: Track[Vec2F],
    position: Track[Vec2F],
    scale: Track[Vec2F],
    rotate: Track[Float32],
    skew: Track[Float32],
    skew_axis: Track[Float32],
    mut times: List[Float64],
    mut non_linear: Bool,
):
    _collect_track_times[Vec2F](anchor, times, non_linear)
    _collect_track_times[Vec2F](position, times, non_linear)
    _collect_track_times[Vec2F](scale, times, non_linear)
    _collect_track_times[Float32](rotate, times, non_linear)
    _collect_track_times[Float32](skew, times, non_linear)
    _collect_track_times[Float32](skew_axis, times, non_linear)


def parse_transform(
    ks_val: Optional[Value], time: TimeMap, mut ctx: LowerCtx
) -> Optional[TransformTracks]:
    """Bodymovin transform object (`ks` on a layer or `tr` in a shape group) to its transform and
    opacity tracks. None only on a budget failure."""
    if not ks_val or not ks_val.value().is_object():
        return Optional[TransformTracks](
            TransformTracks(
                Track[Transform2D].constant(_transform_identity()),
                Track[Float32].constant(1.0),
            )
        )
    var ks = ks_val.value().copy()
    var deg_to_rad = PI_F32 / 180.0

    var anchor_o = parse_vec2_track(obj_get(ks, "a"), Vec2F(0.0, 0.0), 1.0, time, ctx)
    if not anchor_o:
        return None
    var position_o = parse_vec2_track(obj_get(ks, "p"), Vec2F(0.0, 0.0), 1.0, time, ctx)
    if not position_o:
        return None
    var scale_o = parse_vec2_track(obj_get(ks, "s"), Vec2F(100.0, 100.0), 0.01, time, ctx)
    if not scale_o:
        return None
    var rot_prop = obj_get(ks, "r")
    if not rot_prop:
        rot_prop = obj_get(ks, "rz")
    var rotate_o = parse_scalar_track(rot_prop, 0.0, deg_to_rad, time, ctx)
    if not rotate_o:
        return None
    var skew_o = parse_scalar_track(obj_get(ks, "sk"), 0.0, deg_to_rad, time, ctx)
    if not skew_o:
        return None
    var skew_axis_o = parse_scalar_track(obj_get(ks, "sa"), 0.0, deg_to_rad, time, ctx)
    if not skew_axis_o:
        return None
    var opacity_o = parse_scalar_track(obj_get(ks, "o"), 100.0, 0.01, time, ctx)
    if not opacity_o:
        return None

    var anchor = anchor_o.value().copy()
    var position = position_o.value().copy()
    var scale = scale_o.value().copy()
    var rotate = rotate_o.value().copy()
    var skew = skew_o.value().copy()
    var skew_axis = skew_axis_o.value().copy()
    var opacity = opacity_o.value().copy()

    var a_c = _is_const(anchor)
    var p_c = _is_const(position)
    var s_c = _is_const(scale)
    var r_c = _is_const(rotate)
    var sk_c = _is_const(skew)
    var sa_c = _is_const(skew_axis)

    if a_c and p_c and s_c and r_c and sk_c and sa_c:
        var only = compose_transform_sample(
            _sample_v2(anchor, 0.0),
            _sample_v2(position, 0.0),
            _sample_v2(scale, 0.0),
            _sample_f32(rotate, 0.0),
            _sample_f32(skew, 0.0),
            _sample_f32(skew_axis, 0.0),
        )
        return Optional[TransformTracks](
            TransformTracks(Track[Transform2D].constant(only), opacity^)
        )

    var animated_count = 0
    if not a_c:
        animated_count += 1
    if not p_c:
        animated_count += 1
    if not s_c:
        animated_count += 1
    if not r_c:
        animated_count += 1
    if not sk_c:
        animated_count += 1
    if not sa_c:
        animated_count += 1

    var a0 = _sample_v2(anchor, 0.0)
    var p0 = _sample_v2(position, 0.0)
    var s0 = _sample_v2(scale, 0.0)
    var r0 = _sample_f32(rotate, 0.0)
    var sk0 = _sample_f32(skew, 0.0)
    var sa0 = _sample_f32(skew_axis, 0.0)
    var eval0 = compose_transform_sample(a0, p0, s0, r0, sk0, sa0)

    if animated_count == 1:
        var keys = List[TrackKey[Transform2D]]()
        if not a_c:
            for k in anchor.keys:
                keys.append(
                    TrackKey[Transform2D](
                        k.time,
                        compose_transform_sample(k.value, p0, s0, r0, sk0, sa0),
                        k.easing.copy(),
                    )
                )
        elif not p_c:
            for k in position.keys:
                keys.append(
                    TrackKey[Transform2D](
                        k.time,
                        compose_transform_sample(a0, k.value, s0, r0, sk0, sa0),
                        k.easing.copy(),
                    )
                )
        elif not s_c:
            for k in scale.keys:
                keys.append(
                    TrackKey[Transform2D](
                        k.time,
                        compose_transform_sample(a0, p0, k.value, r0, sk0, sa0),
                        k.easing.copy(),
                    )
                )
        elif not r_c:
            for k in rotate.keys:
                keys.append(
                    TrackKey[Transform2D](
                        k.time,
                        compose_transform_sample(a0, p0, s0, k.value, sk0, sa0),
                        k.easing.copy(),
                    )
                )
        elif not sk_c:
            for k in skew.keys:
                keys.append(
                    TrackKey[Transform2D](
                        k.time,
                        compose_transform_sample(a0, p0, s0, r0, k.value, sa0),
                        k.easing.copy(),
                    )
                )
        else:
            for k in skew_axis.keys:
                keys.append(
                    TrackKey[Transform2D](
                        k.time,
                        compose_transform_sample(a0, p0, s0, r0, sk0, k.value),
                        k.easing.copy(),
                    )
                )
        var built = track_from_keys[Transform2D](keys^)
        var track: Track[Transform2D]
        if built:
            track = built.value().copy()
        else:
            track = Track[Transform2D].constant(eval0)
        return Optional[TransformTracks](TransformTracks(track^, opacity^))

    var times = List[Float64]()
    var non_linear = False
    _collect_all_times(anchor, position, scale, rotate, skew, skew_axis, times, non_linear)
    var sample_times: List[Float64]
    if non_linear:
        sample_times = _dedup_and_subdivide_times(times, ctx.limits.max_keyframes)
    else:
        sample_times = _sorted_dedup_times(times^)
    var input_keys = (
        len(anchor.keys)
        + len(position.keys)
        + len(scale.keys)
        + len(rotate.keys)
        + len(skew.keys)
        + len(skew_axis.keys)
    )
    var extra = len(sample_times) - input_keys
    if extra > 0:
        if not ctx.count_keyframes(extra):
            return None
    var keys = List[TrackKey[Transform2D]]()
    for t in sample_times:
        var pose = compose_transform_sample(
            _sample_v2(anchor, t),
            _sample_v2(position, t),
            _sample_v2(scale, t),
            _sample_f32(rotate, t),
            _sample_f32(skew, t),
            _sample_f32(skew_axis, t),
        )
        keys.append(TrackKey[Transform2D](Float32(t), pose, TrackEasing.Linear()))
    var built2 = track_from_keys[Transform2D](keys^)
    var track2: Track[Transform2D]
    if built2:
        track2 = built2.value().copy()
    else:
        track2 = Track[Transform2D].constant(eval0)
    return Optional[TransformTracks](TransformTracks(track2^, opacity^))


def _empty_gradient() -> ShapeGradient:
    return ShapeGradient.linear(
        Vec2F(0.0, 0.0), Vec2F(1.0, 0.0), List[Float32](), List[Color]()
    )


def _stops_of(g: ShapeGradient) -> List[GradientStop]:
    var out = List[GradientStop]()
    for i in range(len(g.positions)):
        out.append(GradientStop(g.positions[i], g.colors[i]))
    return out^


def _sample_gradient_stops(
    is_radial: Bool,
    times: List[Float64],
    stops: List[List[GradientStop]],
    easings: List[TrackEasing],
    t: Float64,
) -> List[GradientStop]:
    """Stop list at `t` from the keyframed stop lists (Rust `sample_stops_at` closure)."""
    var n = len(times)
    if n == 0:
        return List[GradientStop]()
    if n == 1 or t <= times[0] + EPS_T:
        return stops[0].copy()
    if t >= times[n - 1] - EPS_T:
        return stops[n - 1].copy()
    var seg = 0
    while seg + 1 < n and times[seg + 1] <= t + EPS_T:
        seg += 1
    var t0 = times[seg]
    var span = times[seg + 1] - t0
    if span <= EPS_T:
        return stops[seg + 1].copy()
    var u = (t - t0) / span
    if u < 0.0:
        u = 0.0
    if u > 1.0:
        u = 1.0
    var eased = easings[seg].eval(u, span)
    var g0 = build_shape_gradient(is_radial, Vec2F(0.0, 0.0), Vec2F(1.0, 0.0), stops[seg])
    var g1 = build_shape_gradient(is_radial, Vec2F(0.0, 0.0), Vec2F(1.0, 0.0), stops[seg + 1])
    return _stops_of(gradient_lerp(g0, g1, eased))


def parse_gradient_track(
    item: Value, time: TimeMap, mut ctx: LowerCtx
) -> Optional[Track[ShapeGradient]]:
    """Bodymovin gradient fill (`gf`) or gradient stroke (`gs`) object to `Track[ShapeGradient]`.
    None only on a budget or keyframe-limit failure (reason in `ctx.error`)."""
    var t_opt = field_i64(item, "t")
    var is_radial = t_opt and t_opt.value() == 2
    var start_o = parse_vec2_track(obj_get(item, "s"), Vec2F(0.0, 0.0), 1.0, time, ctx)
    if not start_o:
        return None
    var end_o = parse_vec2_track(obj_get(item, "e"), Vec2F(100.0, 0.0), 1.0, time, ctx)
    if not end_o:
        return None
    var start_track = start_o.value().copy()
    var end_track = end_o.value().copy()

    var g_obj_o = field_obj(item, "g")
    if not g_obj_o:
        return Optional[Track[ShapeGradient]](Track[ShapeGradient].constant(_empty_gradient()))
    var g_obj = g_obj_o.value().copy()
    var color_count = 0
    var p_opt = field_i64(g_obj, "p")
    if p_opt and p_opt.value() > 0:
        color_count = Int(p_opt.value())
    var k_prop_o = field_obj(g_obj, "k")
    if not k_prop_o:
        return Optional[Track[ShapeGradient]](Track[ShapeGradient].constant(_empty_gradient()))
    var k_prop = k_prop_o.value().copy()
    check_expression(k_prop, ctx)
    var k_val_o = obj_get(k_prop, "k")
    if not k_val_o:
        return Optional[Track[ShapeGradient]](Track[ShapeGradient].constant(_empty_gradient()))
    var k_val = k_val_o.value().copy()

    var animated_stops = False
    var kf_times = List[Float64]()
    var kf_stops = List[List[GradientStop]]()
    var kf_easings = List[TrackEasing]()
    if not is_animated_prop(k_prop):
        var stops = List[GradientStop]()
        if k_val.is_array():
            var decoded = decode_gradient_stops(k_val.items, color_count, ctx)
            if not decoded:
                return None
            stops = decoded.value().copy()
        kf_times.append(0.0)
        kf_stops.append(stops^)
        kf_easings.append(TrackEasing.Linear())
    else:
        if not k_val.is_array():
            return Optional[Track[ShapeGradient]](Track[ShapeGradient].constant(_empty_gradient()))
        var arr = k_val.items.copy()
        if len(arr) > ctx.limits.max_keyframes:
            ctx.error = LottieError(
                ERR_KEYFRAME_LIMIT_EXCEEDED,
                "lottie keyframe count exceeded limit (" + String(ctx.limits.max_keyframes) + ")",
            )
            return None
        if not ctx.count_keyframes(len(arr)):
            return None
        animated_stops = True
        for idx in range(len(arr)):
            var kf = arr[idx].copy()
            if not kf.is_object():
                continue
            var frame_o = field_f64(kf, "t")
            if not frame_o:
                continue
            # Stops come from this key's `s`, else the previous key's `e`.
            var has_raw = False
            var raw_arr = List[Value]()
            var s_opt = obj_get(kf, "s")
            if s_opt and s_opt.value().is_array():
                raw_arr = s_opt.value().items.copy()
                has_raw = True
            elif idx > 0:
                var prev = arr[idx - 1].copy()
                if prev.is_object():
                    var e_opt = obj_get(prev, "e")
                    if e_opt and e_opt.value().is_array():
                        raw_arr = e_opt.value().items.copy()
                        has_raw = True
            var stops = List[GradientStop]()
            if has_raw:
                var decoded = decode_gradient_stops(raw_arr, color_count, ctx)
                if not decoded:
                    return None
                stops = decoded.value().copy()
            kf_times.append(time.frame_to_raw_secs(frame_o.value()))
            kf_stops.append(stops^)
            kf_easings.append(parse_keyframe_easing(kf))

    var const_start = _is_const(start_track)
    var const_end = _is_const(end_track)
    if len(kf_times) <= 1 and const_start and const_end:
        var stops = List[GradientStop]()
        if len(kf_stops) > 0:
            stops = kf_stops[0].copy()
        var stop_units = _stop_heap_units(len(stops))
        if stop_units > 0:
            if not ctx.count_keyframes(stop_units):
                return None
        return Optional[Track[ShapeGradient]](
            Track[ShapeGradient].constant(
                build_shape_gradient(
                    is_radial,
                    _sample_v2(start_track, 0.0),
                    _sample_v2(end_track, 0.0),
                    stops,
                )
            )
        )

    # Unified timeline across start, end and stop keyframes.
    var times = List[Float64]()
    for k in start_track.keys:
        times.append(Float64(k.time))
    for k in end_track.keys:
        times.append(Float64(k.time))
    for t in kf_times:
        if t >= 0.0:
            times.append(t)
    if len(times) == 0:
        times.append(0.0)
    var sample_times = _dedup_and_subdivide_times(times, ctx.limits.max_keyframes)
    var base_keys = len(start_track.keys) + len(end_track.keys)
    if animated_stops:
        base_keys += len(kf_times)
    var extra_keys = len(sample_times) - base_keys
    if extra_keys > 0:
        if not ctx.count_keyframes(extra_keys):
            return None
    var max_stops = 0
    for s in kf_stops:
        if len(s) > max_stops:
            max_stops = len(s)
    var stop_units = len(sample_times) * _stop_heap_units(max_stops)
    if stop_units > 0:
        if not ctx.count_keyframes(stop_units):
            return None

    var keys = List[TrackKey[ShapeGradient]]()
    for t in sample_times:
        var s = _sample_v2(start_track, t)
        var e = _sample_v2(end_track, t)
        var stops = _sample_gradient_stops(is_radial, kf_times, kf_stops, kf_easings, t)
        keys.append(
            TrackKey[ShapeGradient](
                Float32(t),
                build_shape_gradient(is_radial, s, e, stops),
                TrackEasing.Linear(),
            )
        )
    var built = track_from_keys[ShapeGradient](keys^)
    if built:
        return Optional[Track[ShapeGradient]](built.value().copy())
    return Optional[Track[ShapeGradient]](Track[ShapeGradient].constant(_empty_gradient()))
