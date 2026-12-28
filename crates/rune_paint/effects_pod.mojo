# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/effects_pod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""GPU-free layer-effect draw descriptors and blur-cohort PODs.

Deviations from upstream:
- `sin`, `cos`, `hypot` call the platform libm through `external_call` (Rust's f32 calls);
  rune_libm's `sinf` differs by 1 ULP on about 3% of inputs.
- `[[f32; 2]; 16]` stop lists are `SIMD[float32, 32]` (stop k at lanes 2k = t, 2k+1 = alpha).
- `[DropShadowEntry; 16]` and `[ScrollFadeBlurEdge; 4]` are Lists of fixed length.
- `std::hash::Hasher` with `rune_motion::Fx` is the local struct `Fx` below (same mixing:
  `h = (rotl(h, 5) ^ word) * 0x517cc1b727220a95`, `finish() = h`).
"""
from std.ffi import external_call
from std.math import ceil, isfinite
from std.memory import bitcast
from rune_paint.shader_spec import MAX_MASK_STOPS, MAX_MOTION_BLUR_RADIUS
from rune_paint.types import V4, round_away
from rune_paint.layer import MAX_LAYER_BLUR_SIGMA

comptime MAX_DROP_SHADOWS: Int = 16
comptime MAX_MOTION_BLUR_TAPS: UInt32 = 64
comptime MIN_MOTION_BLUR_PX: Float32 = 0.25
comptime MIN_SCROLL_FADE_BLUR_PX: Float32 = 1e-3
comptime LAYER_MASK_PARAM: Float32 = 4.0
comptime LAYER_MOTION_BLUR_PARAM: Float32 = 6.0
comptime LAYER_SCROLL_FADE_BLUR_PARAM: Float32 = 7.0
comptime LAYER_DROP_SHADOW_PARAM: Float32 = 8.0
comptime TAU_F32: Float32 = 6.2831855


# The platform libm (what Rust's f32 `sin_cos`/`hypot` call); rune_libm differs by 1 ULP on ~3%.
@always_inline
def sinf(x: Float32) -> Float32:
    return external_call["sinf", Float32](x)


@always_inline
def cosf(x: Float32) -> Float32:
    return external_call["cosf", Float32](x)


@always_inline
def hypotf(x: Float32, y: Float32) -> Float32:
    return external_call["hypotf", Float32](x, y)


@always_inline
def clean_f32(v: Float32) -> Float32:
    """Finite and non-zero passes through; NaN, inf and zero (incl. -0.0) become +0.0."""
    if isfinite(v) and v != 0.0:
        return v
    return 0.0


@always_inline
def canon_bits(v: Float32) -> UInt32:
    """Bit pattern with -0.0 folded to +0.0 (Rust `canon_bits`)."""
    if v == 0.0:
        return bitcast[DType.uint32](Float32(0.0))
    return bitcast[DType.uint32](v)


@always_inline
def _clamp01(v: Float32) -> Float32:
    """Rust `clamp(0.0, 1.0)` for non-NaN input."""
    if v < 0.0:
        return 0.0
    if v > 1.0:
        return 1.0
    return v


struct Fx(Copyable, ImplicitlyCopyable):
    """`rune_motion::Fx` (unkeyed, for small fixed keys): `add(i) = (rotl(h, 5) ^ i) * K`."""

    var h: UInt64

    def __init__(out self):
        self.h = 0

    @always_inline
    def add(mut self, i: UInt64):
        var rot = (self.h << 5) | (self.h >> 59)
        self.h = (rot ^ i) * 0x517CC1B727220A95

    def write_u8(mut self, v: UInt8):
        self.add(UInt64(v))

    def write_u32(mut self, v: UInt32):
        self.add(UInt64(v))

    def write_usize(mut self, v: Int):
        self.add(UInt64(v))

    def write_i64(mut self, v: Int64):
        self.add(bitcast[DType.uint64](v))

    def finish(self) -> UInt64:
        return self.h


@fieldwise_init
struct BlurCohortSlot(Copyable, ImplicitlyCopyable):
    """One viewport-visible presence-blur reservation collected during paint."""

    var node_id: UInt64
    var rect: SIMD[DType.int32, 4]
    var needs_direct_scratch: Bool


def _mask_hash(box_rect: V4, angle: Float32, stop_count: UInt8, stops: SIMD[DType.float32, 32]) -> UInt64:
    var h = Fx()
    for k in range(4):
        h.write_u32(canon_bits(box_rect[k]))
    h.write_u32(canon_bits(angle))
    h.write_u8(stop_count)
    var n = min(Int(stop_count), MAX_MASK_STOPS)
    for k in range(n):
        h.write_u32(canon_bits(stops[2 * k]))
        h.write_u32(canon_bits(stops[2 * k + 1]))
    return h.finish()


@fieldwise_init
struct LayerMaskDraw(Copyable, ImplicitlyCopyable):
    """Per-layer linear-gradient alpha mask record (stops are `t, alpha` pairs)."""

    var layer_instance: UInt32
    var box_rect: V4
    var angle: Float32
    var stop_count: UInt8
    var stops: SIMD[DType.float32, 32]
    var state_hash: UInt64

    @staticmethod
    def new(
        layer_instance: UInt32, box_rect_in: V4, angle_in: Float32, raw_stops: List[SIMD[DType.float32, 2]]
    ) -> LayerMaskDraw:
        """Normalized mask from sorted `(position, alpha)` stops (extra stops past 16 are dropped)."""
        var angle = clean_f32(angle_in)
        var box = V4(0)
        for k in range(4):
            box[k] = box_rect_in[k] if isfinite(box_rect_in[k]) else Float32(0.0)
        var count = min(len(raw_stops), MAX_MASK_STOPS)
        var stops = SIMD[DType.float32, 32](0)
        for k in range(count):
            var t = raw_stops[k][0]
            var a = raw_stops[k][1]
            var tc = Float32(0.0) if t != t else _clamp01(t)
            var ac = Float32(0.0) if a != a else _clamp01(a)
            stops[2 * k] = 0.0 if tc == 0.0 else tc
            stops[2 * k + 1] = 0.0 if ac == 0.0 else ac
        var stop_count = UInt8(count)
        var state = _mask_hash(box, angle, stop_count, stops)
        return LayerMaskDraw(layer_instance, box, angle, stop_count, stops, state)

    def translate(mut self, dx: Float32, dy: Float32):
        self.box_rect[0] += dx
        self.box_rect[1] += dy
        self.state_hash = _mask_hash(self.box_rect, self.angle, self.stop_count, self.stops)

    def center_and_axis(self) -> Tuple[SIMD[DType.float32, 2], SIMD[DType.float32, 2]]:
        """`(center, axis)` matching the CSS gradient line `t = 0.5 + dot(pos - center, axis)`."""
        var x = self.box_rect[0]
        var y = self.box_rect[1]
        var w = self.box_rect[2]
        var h = self.box_rect[3]
        var s = sinf(self.angle)
        var c = cosf(self.angle)
        var dx = s
        var dy = -c
        var wp = max(w, Float32(0.0))
        var hp = max(h, Float32(0.0))
        var span = max(abs(dx) * wp + abs(dy) * hp, Float32(1e-3))
        return (
            SIMD[DType.float32, 2](x + w * 0.5, y + h * 0.5),
            SIMD[DType.float32, 2](dx / span, dy / span),
        )

    def eval_alpha(self, pos: SIMD[DType.float32, 2]) -> Float32:
        """Mask alpha at device-pixel `pos` (matches WGSL `eval_mask_alpha`)."""
        var count = min(Int(self.stop_count), MAX_MASK_STOPS)
        if count == 0:
            return 1.0
        var first_t = self.stops[0]
        var first_a = self.stops[1]
        if count == 1:
            return _clamp01(first_a)
        var ca = self.center_and_axis()
        var center = ca[0]
        var axis = ca[1]
        var t = 0.5 + (pos[0] - center[0]) * axis[0] + (pos[1] - center[1]) * axis[1]
        if t < first_t:
            return _clamp01(first_a)
        var last_t = self.stops[2 * (count - 1)]
        var last_a = self.stops[2 * (count - 1) + 1]
        if t >= last_t:
            return _clamp01(last_a)
        var prev_t = first_t
        var prev_a = first_a
        for k in range(1, count):
            var next_t = self.stops[2 * k]
            var next_a = self.stops[2 * k + 1]
            if t < next_t:
                var span = next_t - prev_t
                var u: Float32 = 0.0
                if span > 1e-6:
                    u = _clamp01((t - prev_t) / span)
                return _clamp01(prev_a + (next_a - prev_a) * u)
            prev_t = next_t
            prev_a = next_a
        return _clamp01(last_a)


@always_inline
def _clamp_velocity(v: SIMD[DType.float32, 2], max_radius: Float32) -> Tuple[SIMD[DType.float32, 2], Float32]:
    var raw_len = hypotf(v[0], v[1])
    if not isfinite(raw_len) or raw_len <= 0.0 or max_radius <= 0.0:
        return (SIMD[DType.float32, 2](0.0, 0.0), 0.0)
    if raw_len > max_radius:
        var s = max_radius / raw_len
        return (SIMD[DType.float32, 2](v[0] * s, v[1] * s), max_radius)
    return (v, raw_len)


@always_inline
def _eval_affine_velocity(
    pos: SIMD[DType.float32, 2],
    pivot: SIMD[DType.float32, 2],
    offset: SIMD[DType.float32, 2],
    linear: V4,
) -> SIMD[DType.float32, 2]:
    var qx = pos[0] - pivot[0]
    var qy = pos[1] - pivot[1]
    return SIMD[DType.float32, 2](
        offset[0] + linear[0] * qx + linear[1] * qy,
        offset[1] + linear[2] * qx + linear[3] * qy,
    )


def _motion_hash(
    box_rect: V4,
    pivot: SIMD[DType.float32, 2],
    offset: SIMD[DType.float32, 2],
    linear: V4,
    max_radius: Float32,
    smooth_shutter: Bool,
    reach_px: SIMD[DType.float32, 2],
) -> UInt64:
    var h = Fx()
    for k in range(4):
        h.write_u32(canon_bits(box_rect[k]))
    for k in range(2):
        h.write_u32(canon_bits(pivot[k]))
    for k in range(2):
        h.write_u32(canon_bits(offset[k]))
    for k in range(4):
        h.write_u32(canon_bits(linear[k]))
    h.write_u32(canon_bits(max_radius))
    h.write_u8(UInt8(1) if smooth_shutter else UInt8(0))
    for k in range(2):
        h.write_u32(canon_bits(reach_px[k]))
    return h.finish()


@fieldwise_init
struct LayerMotionBlurDraw(Copyable, ImplicitlyCopyable):
    """Per-layer shutter motion-blur record."""

    var layer_instance: UInt32
    var box_rect: V4
    var pivot: SIMD[DType.float32, 2]
    var offset: SIMD[DType.float32, 2]
    var linear: V4
    var max_radius: Float32
    var smooth_shutter: Bool
    var reach_px: SIMD[DType.float32, 2]
    var state_hash: UInt64

    @staticmethod
    def new(
        layer_instance: UInt32,
        box_rect_in: V4,
        pivot_in: SIMD[DType.float32, 2],
        offset_in: SIMD[DType.float32, 2],
        linear_in: V4,
        max_radius_in: Float32,
        smooth_shutter: Bool,
    ) -> Optional[LayerMotionBlurDraw]:
        """Sanitized record, or None when the clamped smear is below `MIN_MOTION_BLUR_PX`."""
        var box = V4(clean_f32(box_rect_in[0]), clean_f32(box_rect_in[1]), clean_f32(box_rect_in[2]), clean_f32(box_rect_in[3]))
        var pivot = SIMD[DType.float32, 2](clean_f32(pivot_in[0]), clean_f32(pivot_in[1]))
        var offset = SIMD[DType.float32, 2](clean_f32(offset_in[0]), clean_f32(offset_in[1]))
        var linear = V4(clean_f32(linear_in[0]), clean_f32(linear_in[1]), clean_f32(linear_in[2]), clean_f32(linear_in[3]))
        var max_radius: Float32 = 0.0
        if isfinite(max_radius_in) and max_radius_in > 0.0:
            max_radius = min(max_radius_in, MAX_MOTION_BLUR_RADIUS)
        if max_radius < MIN_MOTION_BLUR_PX or box[2] <= 0.0 or box[3] <= 0.0:
            return None
        var x = box[0]
        var y = box[1]
        var w = box[2]
        var h = box[3]
        var max_len: Float32 = 0.0
        var max_vx: Float32 = 0.0
        var max_vy: Float32 = 0.0
        var pts = List[SIMD[DType.float32, 2]]()
        pts.append(SIMD[DType.float32, 2](x, y))
        pts.append(SIMD[DType.float32, 2](x + w, y))
        pts.append(SIMD[DType.float32, 2](x, y + h))
        pts.append(SIMD[DType.float32, 2](x + w, y + h))
        pts.append(pivot)
        for k in range(len(pts)):
            var cv = _clamp_velocity(_eval_affine_velocity(pts[k], pivot, offset, linear), max_radius)
            var v = cv[0]
            var ln = cv[1]
            max_len = max(max_len, ln)
            max_vx = max(max_vx, abs(v[0]))
            max_vy = max(max_vy, abs(v[1]))
        if max_len < MIN_MOTION_BLUR_PX:
            return None
        var half_cap = max_radius * 0.5
        var reach = SIMD[DType.float32, 2](min(max_vx * 0.5, half_cap), min(max_vy * 0.5, half_cap))
        var state = _motion_hash(box, pivot, offset, linear, max_radius, smooth_shutter, reach)
        return LayerMotionBlurDraw(
            layer_instance, box, pivot, offset, linear, max_radius, smooth_shutter, reach, state
        )

    @staticmethod
    def compose_fields(
        parent_pivot: SIMD[DType.float32, 2],
        parent_offset: SIMD[DType.float32, 2],
        parent_linear: V4,
        child_pivot: SIMD[DType.float32, 2],
        child_offset: SIMD[DType.float32, 2],
        child_linear: V4,
    ) -> Tuple[SIMD[DType.float32, 2], V4]:
        """`v_total(p) = v_parent(p) + v_child(p)`, rebased onto `child_pivot`."""
        var at_child = _eval_affine_velocity(child_pivot, parent_pivot, parent_offset, parent_linear)
        var off = SIMD[DType.float32, 2](
            clean_f32(child_offset[0] + at_child[0]), clean_f32(child_offset[1] + at_child[1])
        )
        var lin = V4(
            clean_f32(child_linear[0] + parent_linear[0]),
            clean_f32(child_linear[1] + parent_linear[1]),
            clean_f32(child_linear[2] + parent_linear[2]),
            clean_f32(child_linear[3] + parent_linear[3]),
        )
        return (off, lin)

    def translate(mut self, dx: Float32, dy: Float32):
        self.box_rect[0] += dx
        self.box_rect[1] += dy
        self.pivot[0] += dx
        self.pivot[1] += dy
        self.state_hash = _motion_hash(
            self.box_rect, self.pivot, self.offset, self.linear, self.max_radius, self.smooth_shutter, self.reach_px
        )

    def _velocity_and_len_at(self, pos: SIMD[DType.float32, 2]) -> Tuple[SIMD[DType.float32, 2], Float32]:
        return _clamp_velocity(
            _eval_affine_velocity(pos, self.pivot, self.offset, self.linear), self.max_radius
        )

    def velocity_at(self, pos: SIMD[DType.float32, 2]) -> SIMD[DType.float32, 2]:
        return self._velocity_and_len_at(pos)[0]

    def tap_count_at(self, pos: SIMD[DType.float32, 2]) -> UInt32:
        var ln = self._velocity_and_len_at(pos)[1]
        if ln < MIN_MOTION_BLUR_PX:
            return 1
        var c = ceil(ln)
        return min(max(UInt32(c), UInt32(3)), MAX_MOTION_BLUR_TAPS)

    def smear_bounds(self) -> V4:
        return V4(
            self.box_rect[0] - self.reach_px[0],
            self.box_rect[1] - self.reach_px[1],
            self.box_rect[0] + self.box_rect[2] + self.reach_px[0],
            self.box_rect[1] + self.box_rect[3] + self.reach_px[1],
        )

    def eval_box_coverage(self, pos: SIMD[DType.float32, 2]) -> Float32:
        """Shutter coverage at `pos` for a solid opaque rectangle occupying `box_rect`."""
        var x = self.box_rect[0]
        var y = self.box_rect[1]
        var w = self.box_rect[2]
        var h = self.box_rect[3]
        var vl = self._velocity_and_len_at(pos)
        var v = vl[0]
        var ln = vl[1]
        if ln < MIN_MOTION_BLUR_PX:
            return _inside(pos, x, y, w, h)
        var c = max(min(UInt32(ceil(ln)), MAX_MOTION_BLUR_TAPS), UInt32(3))
        var inv_n = 1.0 / Float32(c)
        var acc: Float32 = 0.0
        var wsum: Float32 = 0.0
        for k in range(Int(c)):
            var t = (Float32(k) + 0.5) * inv_n - 0.5
            var sp = SIMD[DType.float32, 2](pos[0] - t * v[0], pos[1] - t * v[1])
            var sample = _inside(sp, x, y, w, h)
            var weight: Float32 = 1.0
            if self.smooth_shutter:
                weight = 0.5 * (1.0 + cosf(TAU_F32 * t))
            acc += sample * weight
            wsum += weight
        return acc / max(wsum, Float32(1e-4))


@always_inline
def _inside(p: SIMD[DType.float32, 2], x: Float32, y: Float32, w: Float32, h: Float32) -> Float32:
    if p[0] >= x and p[0] < x + w and p[1] >= y and p[1] < y + h:
        return 1.0
    return 0.0


@fieldwise_init
struct ScrollFadeBlurEdge(Copyable, ImplicitlyCopyable):
    """Progressive blur parameters for one side (0 left, 1 top, 2 right, 3 bottom)."""

    var strip_width_px: Float32
    var sigma_edge_px: Float32

    def is_active(self) -> Bool:
        return (
            isfinite(self.strip_width_px)
            and isfinite(self.sigma_edge_px)
            and self.strip_width_px > 0.0
            and self.sigma_edge_px > MIN_SCROLL_FADE_BLUR_PX
        )


@fieldwise_init
struct ScrollFadeExemptRange(Copyable, ImplicitlyCopyable):
    var start: UInt32
    var end: UInt32
    var edge_mask: UInt8


def _sat_add_u32(a: UInt32, b: UInt32) -> UInt32:
    var s = UInt64(a) + UInt64(b)
    return UInt32(min(s, UInt64(0xFFFFFFFF)))


def _scroll_hash(
    clip_rect: V4, edges: List[ScrollFadeBlurEdge], exempt: List[ScrollFadeExemptRange]
) -> UInt64:
    var h = Fx()
    for k in range(4):
        h.write_u32(canon_bits(clip_rect[k]))
    for k in range(len(edges)):
        h.write_u32(canon_bits(edges[k].strip_width_px))
        h.write_u32(canon_bits(edges[k].sigma_edge_px))
    h.write_usize(len(exempt))
    for k in range(len(exempt)):
        h.write_u32(exempt[k].start)
        h.write_u32(exempt[k].end)
        h.write_u8(exempt[k].edge_mask)
    return h.finish()


@fieldwise_init
struct LayerScrollFadeBlurDraw(Copyable, Movable):
    """Per-viewport progressive scroll-fade blur record (List fields: copies are explicit)."""

    var layer_instance: UInt32
    var clip_rect: V4
    var edges: List[ScrollFadeBlurEdge]
    var exempt_ranges: List[ScrollFadeExemptRange]
    var state_hash: UInt64

    def __init__(out self, *, copy: Self):
        self.layer_instance = copy.layer_instance
        self.clip_rect = copy.clip_rect
        self.edges = copy.edges.copy()
        self.exempt_ranges = copy.exempt_ranges.copy()
        self.state_hash = copy.state_hash

    @staticmethod
    def new(
        layer_instance: UInt32, clip_rect_in: V4, raw_edges: List[ScrollFadeBlurEdge]
    ) -> Optional[LayerScrollFadeBlurDraw]:
        """Sanitized record, or None when `clip_rect` is empty or no edge is active."""
        var clip = V4(clean_f32(clip_rect_in[0]), clean_f32(clip_rect_in[1]), clean_f32(clip_rect_in[2]), clean_f32(clip_rect_in[3]))
        if not (clip[2] > clip[0] and clip[3] > clip[1]):
            return None
        var edges = List[ScrollFadeBlurEdge]()
        for _ in range(4):
            edges.append(ScrollFadeBlurEdge(0.0, 0.0))
        var any_on = False
        for k in range(4):
            var w = max(clean_f32(raw_edges[k].strip_width_px), Float32(0.0))
            var s = min(max(clean_f32(raw_edges[k].sigma_edge_px), Float32(0.0)), MAX_LAYER_BLUR_SIGMA)
            if w > 0.0 and s > MIN_SCROLL_FADE_BLUR_PX:
                edges[k] = ScrollFadeBlurEdge(w, s)
                any_on = True
        if not any_on:
            return None
        var exempt = List[ScrollFadeExemptRange]()
        var state = _scroll_hash(clip, edges, exempt)
        return LayerScrollFadeBlurDraw(layer_instance, clip, edges^, exempt^, state)

    def refresh_hash(mut self):
        self.state_hash = _scroll_hash(self.clip_rect, self.edges, self.exempt_ranges)

    def translate(mut self, dx_in: Float32, dy_in: Float32):
        var dx = clean_f32(dx_in)
        var dy = clean_f32(dy_in)
        self.clip_rect[0] += dx
        self.clip_rect[1] += dy
        self.clip_rect[2] += dx
        self.clip_rect[3] += dy
        self.refresh_hash()

    def shift_instances_from(mut self, at: UInt32, delta: UInt32):
        """Shifts `layer_instance` and every `[start, end)` exempt range for insertions at `at`."""
        if self.layer_instance >= at:
            self.layer_instance = _sat_add_u32(self.layer_instance, delta)
        for k in range(len(self.exempt_ranges)):
            var r = self.exempt_ranges[k]
            if r.start < r.end:
                if r.start >= at:
                    r.start = _sat_add_u32(r.start, delta)
                if r.end > at:
                    r.end = _sat_add_u32(r.end, delta)
            elif r.start >= at:
                r.start = _sat_add_u32(r.start, delta)
                r.end = r.start
            self.exempt_ranges[k] = r
        self.refresh_hash()

    def eval_sigma(self, edge: Int, pos: SIMD[DType.float32, 2]) -> Float32:
        """Edge blur `sigma(d) = sigma_edge * d^2` at device pixel `pos` for `edge`."""
        var e = self.edges[edge]
        if not e.is_active():
            return 0.0
        var dist_inward: Float32
        if edge == 0:
            dist_inward = pos[0] - self.clip_rect[0]
        elif edge == 1:
            dist_inward = pos[1] - self.clip_rect[1]
        elif edge == 2:
            dist_inward = self.clip_rect[2] - pos[0]
        else:
            dist_inward = self.clip_rect[3] - pos[1]
        var d = _clamp01(1.0 - dist_inward / e.strip_width_px)
        return e.sigma_edge_px * d * d


def _q64(v: Float32) -> Int64:
    """Rust `(v * 64.0).round() as i64` (saturating; NaN to 0)."""
    var x = v * 64.0
    if x != x:
        return 0
    if x >= 9.2e18:
        return Int64(9223372036854775807)
    if x <= -9.2e18:
        return Int64(-9223372036854775807) - 1
    return Int64(Int(round_away(x)))


@fieldwise_init
struct DropShadowEntry(Copyable, ImplicitlyCopyable):
    """One resolved alpha-cast drop shadow: device-pixel offset, sigma and blend-space colour."""

    var offset_px: SIMD[DType.float32, 2]
    var sigma_px: Float32
    var color: V4

    @staticmethod
    def zero() -> DropShadowEntry:
        return DropShadowEntry(SIMD[DType.float32, 2](0.0, 0.0), 0.0, V4(0))

    def sanitized(self) -> Optional[DropShadowEntry]:
        """Sanitized entry, or None when alpha is non-positive."""
        var color = V4(clean_f32(self.color[0]), clean_f32(self.color[1]), clean_f32(self.color[2]), clean_f32(self.color[3]))
        if color[3] <= 0.0:
            return None
        var offset = SIMD[DType.float32, 2](clean_f32(self.offset_px[0]), clean_f32(self.offset_px[1]))
        var sigma: Float32 = 0.0
        if isfinite(self.sigma_px) and self.sigma_px > 0.0:
            sigma = min(self.sigma_px, MAX_LAYER_BLUR_SIGMA)
        return DropShadowEntry(offset, sigma, color)


def _shadow_words(sh: DropShadowEntry, mut h: Fx):
    h.write_u32(canon_bits(sh.offset_px[0]))
    h.write_u32(canon_bits(sh.offset_px[1]))
    h.write_u32(canon_bits(sh.sigma_px))
    for k in range(4):
        h.write_u32(canon_bits(sh.color[k]))


def _shadow_hash(
    box_size: SIMD[DType.float32, 2], count: UInt8, shadows: List[DropShadowEntry], reach: V4
) -> UInt64:
    var h = Fx()
    h.write_u32(canon_bits(box_size[0]))
    h.write_u32(canon_bits(box_size[1]))
    h.write_u8(count)
    var n = min(Int(count), MAX_DROP_SHADOWS)
    for k in range(n):
        _shadow_words(shadows[k], h)
    for k in range(4):
        h.write_u32(canon_bits(reach[k]))
    return h.finish()


@fieldwise_init
struct LayerDropShadowDraw(Copyable, Movable):
    """Per-layer alpha-cast drop shadow record (up to 16 entries, painter order)."""

    var layer_instance: UInt32
    var box_rect: V4
    var count: UInt8
    var shadows: List[DropShadowEntry]
    var reach_px: V4
    var state_hash: UInt64

    def __init__(out self, *, copy: Self):
        self.layer_instance = copy.layer_instance
        self.box_rect = copy.box_rect
        self.count = copy.count
        self.shadows = copy.shadows.copy()
        self.reach_px = copy.reach_px
        self.state_hash = copy.state_hash

    @staticmethod
    def new(layer_instance: UInt32, box_rect_in: V4, raw: List[DropShadowEntry]) -> Optional[LayerDropShadowDraw]:
        """Sanitized record, or None when no entry has positive alpha."""
        var box = V4(clean_f32(box_rect_in[0]), clean_f32(box_rect_in[1]), clean_f32(box_rect_in[2]), clean_f32(box_rect_in[3]))
        var shadows = List[DropShadowEntry]()
        for _ in range(MAX_DROP_SHADOWS):
            shadows.append(DropShadowEntry.zero())
        var count = 0
        var reach = V4(0)
        for k in range(len(raw)):
            if count >= MAX_DROP_SHADOWS:
                break
            var cleaned = raw[k].sanitized()
            if not cleaned:
                continue
            var clean = cleaned.value()
            var pad = ceil(3.0 * clean.sigma_px)
            var ox = clean.offset_px[0]
            var oy = clean.offset_px[1]
            reach[0] = max(reach[0], max(-ox, Float32(0.0)) + pad)
            reach[1] = max(reach[1], max(-oy, Float32(0.0)) + pad)
            reach[2] = max(reach[2], max(ox, Float32(0.0)) + pad)
            reach[3] = max(reach[3], max(oy, Float32(0.0)) + pad)
            shadows[count] = clean
            count += 1
        if count == 0:
            return None
        var count8 = UInt8(count)
        var state = _shadow_hash(SIMD[DType.float32, 2](box[2], box[3]), count8, shadows, reach)
        return LayerDropShadowDraw(layer_instance, box, count8, shadows^, reach, state)

    def hash_relative(self, origin: SIMD[DType.float32, 2], mut h: Fx):
        """Box and shadow parameters relative to `origin`, box position quantized to 1/64 px."""
        h.write_i64(_q64(self.box_rect[0] - origin[0]))
        h.write_i64(_q64(self.box_rect[1] - origin[1]))
        h.write_i64(_q64(self.box_rect[2]))
        h.write_i64(_q64(self.box_rect[3]))
        h.write_u8(self.count)
        for k in range(min(Int(self.count), MAX_DROP_SHADOWS)):
            _shadow_words(self.shadows[k], h)
        for k in range(4):
            h.write_u32(canon_bits(self.reach_px[k]))

    def translate(mut self, dx: Float32, dy: Float32):
        self.box_rect[0] = clean_f32(self.box_rect[0] + dx)
        self.box_rect[1] = clean_f32(self.box_rect[1] + dy)

    def shift_instances_from(mut self, at: UInt32, delta: UInt32):
        if self.layer_instance >= at:
            self.layer_instance = _sat_add_u32(self.layer_instance, delta)

    def resolve_sigma_slots(self) -> Tuple[SIMD[DType.float32, 16], Int, SIMD[DType.int8, 16]]:
        """Distinct non-zero sigmas (in first-seen order) and each entry's slot (`-1` = sharp)."""
        var sigmas = SIMD[DType.float32, 16](0)
        var distinct = 0
        var map = SIMD[DType.int8, 16](-1)
        for k in range(Int(self.count)):
            var sh = self.shadows[k]
            if sh.sigma_px <= 0.0:
                map[k] = -1
                continue
            var bits = canon_bits(sh.sigma_px)
            var found = -1
            for s in range(distinct):
                if canon_bits(sigmas[s]) == bits:
                    found = s
                    break
            if found >= 0:
                map[k] = Int8(found)
            else:
                sigmas[distinct] = sh.sigma_px
                map[k] = Int8(distinct)
                distinct += 1
        return (sigmas, distinct, map)
