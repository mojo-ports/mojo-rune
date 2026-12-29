# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-headless/src/zoom_pan/geometry.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zoom/pan geometry: fit, clamp, rotate and zoom-about math for a viewport over content.

Upstream's enums become Int codes (`CanvasBounds`, `ZoomFitMode`) and small structs
(`QuarterTurn`, `ZoomPanView`). Upstream's `[f32; 2]` pairs become `Xy` and `[f32; 4]` rects
become `Xywh`; `(f32, [f32; 2])` results become `Placed`, and `Option` becomes `Optional`.
Rust's `f32::max`/`min` ignore a NaN operand, so `rmax`/`rmin` do the same here, and f64
intermediates are kept where upstream uses them.
"""
from std.math import isfinite, isnan

comptime DEFAULT_MIN_SCALE: Float32 = 0.25
comptime DEFAULT_MAX_SCALE: Float32 = 8.0
comptime F32_EPSILON: Float32 = 1.1920928955078125e-07
comptime F32_MAX_F64: Float64 = 3.4028234663852886e38
comptime F32_FRAC_PI_2: Float32 = 1.5707963705062866
comptime F32_PI: Float32 = 3.1415927410125732

# CanvasBounds codes.
comptime BOUNDED = 0
comptime BOUNDED_TO_VIEWPORT = 1
comptime UNBOUNDED = 2

# ZoomFitMode codes.
comptime FIT_CONTAIN = 0
comptime FIT_COVER = 1


@fieldwise_init
struct Xy(Copyable, ImplicitlyCopyable):
    """Upstream's `[f32; 2]`: a size, a point or a pan offset."""
    var x: Float32
    var y: Float32


@fieldwise_init
struct Xywh(Copyable, ImplicitlyCopyable):
    """Upstream's `[f32; 4]` rectangle `[x, y, w, h]`."""
    var x: Float32
    var y: Float32
    var w: Float32
    var h: Float32


@fieldwise_init
struct Placed(Copyable, ImplicitlyCopyable):
    """Upstream's `(scale, pan)` pair."""
    var scale: Float32
    var pan: Xy


def finite_or_zero(v: Float32) -> Float32:
    if isfinite(v):
        return v
    return 0.0


def rmax(a: Float32, b: Float32) -> Float32:
    """Rust `f32::max`: a NaN operand yields the other."""
    if isnan(a):
        return b
    if isnan(b):
        return a
    if a > b:
        return a
    return b


def rmin(a: Float32, b: Float32) -> Float32:
    """Rust `f32::min`: a NaN operand yields the other."""
    if isnan(a):
        return b
    if isnan(b):
        return a
    if a < b:
        return a
    return b


def rmax64(a: Float64, b: Float64) -> Float64:
    if isnan(a):
        return b
    if isnan(b):
        return a
    if a > b:
        return a
    return b


def clamp_axis(offset: Float32, size: Float32, viewport: Float32) -> Float32:
    """Keeps one axis of a scaled item of `size` covering a `viewport` it overflows, and centred in
    one it fits. Adds `0.0` so `-0.0` normalizes to `0.0`."""
    if not (isfinite(offset) and isfinite(size) and isfinite(viewport)):
        return 0.0
    var limit = rmax64((Float64(size) - Float64(viewport)) * 0.5, 0.0)
    var c = Float64(offset)
    if c < -limit:
        c = -limit
    if c > limit:
        c = limit
    return Float32(c) + 0.0


@fieldwise_init
struct QuarterTurn(Copyable, ImplicitlyCopyable):
    """Discrete 90-degree clockwise content rotation; `n` is the clockwise turn count in 0..4."""
    var n: Int

    @staticmethod
    def from_turns(turns: Int) -> QuarterTurn:
        return QuarterTurn(((turns % 4) + 4) % 4)

    def turns(self) -> Int:
        return self.n

    def cw(self) -> QuarterTurn:
        return QuarterTurn.from_turns(self.n + 1)

    def ccw(self) -> QuarterTurn:
        return QuarterTurn.from_turns(self.n - 1)

    def inverse(self) -> QuarterTurn:
        return QuarterTurn.from_turns(-self.n)

    def delta_to(self, target: QuarterTurn) -> QuarterTurn:
        return QuarterTurn.from_turns(target.n - self.n)

    def degrees(self) -> Float32:
        if self.n == 0:
            return 0.0
        if self.n == 1:
            return 90.0
        if self.n == 2:
            return 180.0
        return 270.0

    def radians(self) -> Float32:
        if self.n == 0:
            return 0.0
        if self.n == 1:
            return F32_FRAC_PI_2
        if self.n == 2:
            return F32_PI
        return 3.0 * F32_FRAC_PI_2

    def swaps_axes(self) -> Bool:
        return self.n == 1 or self.n == 3

    def rotated_size(self, size: Xy) -> Xy:
        if self.swaps_axes():
            return Xy(size.y, size.x)
        return size

    def rotate_vec(self, v: Xy) -> Xy:
        """Rotates a 2D vector in screen-down coordinates (`+X` right, `+Y` down)."""
        if self.n == 0:
            return Xy(v.x + 0.0, v.y + 0.0)
        if self.n == 1:
            return Xy(-v.y + 0.0, v.x + 0.0)
        if self.n == 2:
            return Xy(-v.x + 0.0, -v.y + 0.0)
        return Xy(v.y + 0.0, -v.x + 0.0)


@fieldwise_init
struct ZoomPanView(Copyable, ImplicitlyCopyable):
    """What a zoom/pan viewport holds: `Fit` (untouched), or `Held` with `scale` and `pan`."""
    var held: Bool
    var scale: Float32
    var pan: Xy

    @staticmethod
    def fit() -> ZoomPanView:
        return ZoomPanView(False, 1.0, Xy(0.0, 0.0))

    @staticmethod
    def held_at(scale: Float32, pan: Xy) -> ZoomPanView:
        return ZoomPanView(True, scale, pan)


@fieldwise_init
struct ZoomPanGeom(Copyable, ImplicitlyCopyable):
    """The content size, viewport size, padding, scale limits, and pan-clamping mode."""
    var content: Xy
    var viewport: Xy
    var padding: Float32
    var min_scale: Float32
    var max_scale: Float32
    var grows: Bool
    var bounds: Int

    @staticmethod
    def default_geom() -> ZoomPanGeom:
        return ZoomPanGeom(
            Xy(1.0, 1.0),
            Xy(0.0, 0.0),
            0.0,
            DEFAULT_MIN_SCALE,
            DEFAULT_MAX_SCALE,
            False,
            BOUNDED,
        )

    @staticmethod
    def unbounded(viewport: Xy) -> ZoomPanGeom:
        var g = ZoomPanGeom.default_geom()
        g.viewport = viewport
        g.bounds = UNBOUNDED
        return g^

    def room(self) -> Xy:
        """Padded inner viewport area in which fitted content stays."""
        var pad = finite_or_zero(self.padding)
        return Xy(self._axis_room(self.viewport.x, pad), self._axis_room(self.viewport.y, pad))

    def _axis_room(self, v0: Float32, pad: Float32) -> Float32:
        var v = finite_or_zero(v0)
        var x = Float64(v) - 2.0 * Float64(pad)
        if x < 1.0:
            x = 1.0
        if x > F32_MAX_F64:
            x = F32_MAX_F64
        return Float32(x)

    def viewport_room(self) -> Xy:
        return Xy(
            rmax(finite_or_zero(self.viewport.x), 1.0),
            rmax(finite_or_zero(self.viewport.y), 1.0),
        )

    def sanitized_scale_bounds(self) -> Xy:
        var lo = DEFAULT_MIN_SCALE
        if isfinite(self.min_scale) and self.min_scale > 0.0:
            lo = self.min_scale
        var hi = DEFAULT_MAX_SCALE
        if isfinite(self.max_scale) and self.max_scale > 0.0:
            hi = self.max_scale
        return Xy(lo, rmax(hi, lo))

    def rotated_content(self, turn: QuarterTurn) -> Xy:
        return turn.rotated_size(self.content)

    def clamp_scale(self, scale: Float32) -> Float32:
        """Clamps `scale` to finite positive `[min_scale, max(min_scale, max_scale)]` bounds."""
        var b = self.sanitized_scale_bounds()
        var s = scale
        if isnan(s):
            s = 1.0
        if s < b.x:
            return b.x
        if s > b.y:
            return b.y
        return s

    def fit_scale(self) -> Float32:
        return self.fit_scale_with(FIT_CONTAIN, QuarterTurn(0))

    def fit_scale_with(self, mode: Int, turn: QuarterTurn) -> Float32:
        var room = self.room()
        var size = self.rotated_content(turn)
        var sx = room.x / rmax(size.x, 1.0)
        var sy = room.y / rmax(size.y, 1.0)
        var fit: Float32
        if mode == FIT_CONTAIN:
            fit = rmin(sx, sy)
        else:
            fit = rmax(sx, sy)
        if not self.grows:
            fit = rmin(fit, 1.0)
        return self.clamp_scale(fit)

    def fit_rect(self, world_rect: Xywh) -> Placed:
        return self.fit_rect_rotated(world_rect, QuarterTurn(0))

    def fit_rect_rotated(self, world_rect: Xywh, turn: QuarterTurn) -> Placed:
        if not (
            isfinite(world_rect.x)
            and isfinite(world_rect.y)
            and isfinite(world_rect.w)
            and isfinite(world_rect.h)
        ):
            return Placed(self.fit_scale_with(FIT_CONTAIN, turn), Xy(0.0, 0.0))
        var room = self.room()
        var rotated = turn.rotated_size(Xy(rmax(world_rect.w, 1.0), rmax(world_rect.h, 1.0)))
        var raw = rmin(room.x / rotated.x, room.y / rotated.y)
        if not self.grows:
            raw = rmin(raw, 1.0)
        var scale = self.clamp_scale(raw)
        var content_x = finite_or_zero(self.content.x)
        var content_y = finite_or_zero(self.content.y)
        var cx = Float64(world_rect.x) + Float64(world_rect.w) * 0.5
        var cy = Float64(world_rect.y) + Float64(world_rect.h) * 0.5
        var dx = Float32(cx - Float64(content_x) * 0.5)
        var dy = Float32(cy - Float64(content_y) * 0.5)
        var d_rot = turn.rotate_vec(Xy(dx, dy))
        var pan = Xy(-d_rot.x * scale + 0.0, -d_rot.y * scale + 0.0)
        return Placed(scale, self.clamp_pan_rotated(scale, pan, turn))

    def clamp_pan(self, scale: Float32, pan: Xy) -> Xy:
        return self.clamp_pan_rotated(scale, pan, QuarterTurn(0))

    def clamp_pan_rotated(self, scale0: Float32, pan0: Xy, turn: QuarterTurn) -> Xy:
        var pan = Xy(finite_or_zero(pan0.x) + 0.0, finite_or_zero(pan0.y) + 0.0)
        var scale: Float32 = 0.0
        if isfinite(scale0):
            scale = rmax(scale0, 0.0)
        if self.bounds == BOUNDED:
            var room = self.room()
            var size = self.rotated_content(turn)
            return Xy(
                clamp_axis(pan.x, size.x * scale, room.x),
                clamp_axis(pan.y, size.y * scale, room.y),
            )
        if self.bounds == BOUNDED_TO_VIEWPORT:
            var room = self.viewport_room()
            var size = self.rotated_content(turn)
            return Xy(
                clamp_axis(pan.x, size.x * scale, room.x),
                clamp_axis(pan.y, size.y * scale, room.y),
            )
        return pan

    def resolve(self, view: ZoomPanView) -> Placed:
        return self.resolve_with(view, FIT_CONTAIN, QuarterTurn(0))

    def resolve_with(self, view: ZoomPanView, mode: Int, turn: QuarterTurn) -> Placed:
        if not view.held:
            return Placed(self.fit_scale_with(mode, turn), Xy(0.0, 0.0))
        var scale = self.clamp_scale(view.scale)
        return Placed(scale, self.clamp_pan_rotated(scale, view.pan, turn))

    def content_origin(self, scale: Float32) -> Xy:
        return self.content_origin_rotated(scale, QuarterTurn(0))

    def content_origin_rotated(self, scale: Float32, turn: QuarterTurn) -> Xy:
        var size = self.rotated_content(turn)
        return Xy(
            (self.viewport.x - size.x * scale) / 2.0,
            (self.viewport.y - size.y * scale) / 2.0,
        )

    def content_rect(self, scale: Float32, pan: Xy) -> Xywh:
        return self.content_rect_rotated(scale, pan, QuarterTurn(0))

    def content_rect_rotated(self, scale: Float32, pan: Xy, turn: QuarterTurn) -> Xywh:
        var size = self.rotated_content(turn)
        var w = size.x * scale
        var h = size.y * scale
        return Xywh(
            self.viewport.x / 2.0 + pan.x - w / 2.0,
            self.viewport.y / 2.0 + pan.y - h / 2.0,
            w,
            h,
        )

    def screen_to_world(self, scale: Float32, pan: Xy, at: Xy) -> Xy:
        return self.screen_to_world_rotated(scale, pan, at, QuarterTurn(0))

    def screen_to_world_rotated(self, scale: Float32, pan: Xy, at: Xy, turn: QuarterTurn) -> Xy:
        var denom = F32_EPSILON
        if not (abs(scale) < F32_EPSILON):
            denom = scale
        var cx = self.viewport.x * 0.5 + pan.x
        var cy = self.viewport.y * 0.5 + pan.y
        var d_w = turn.inverse().rotate_vec(Xy((at.x - cx) / denom, (at.y - cy) / denom))
        return Xy(self.content.x * 0.5 + d_w.x, self.content.y * 0.5 + d_w.y)

    def world_to_screen(self, scale: Float32, pan: Xy, at: Xy) -> Xy:
        return self.world_to_screen_rotated(scale, pan, at, QuarterTurn(0))

    def world_to_screen_rotated(self, scale: Float32, pan: Xy, at: Xy, turn: QuarterTurn) -> Xy:
        var d_rot = turn.rotate_vec(Xy(at.x - self.content.x * 0.5, at.y - self.content.y * 0.5))
        return Xy(
            self.viewport.x * 0.5 + pan.x + d_rot.x * scale,
            self.viewport.y * 0.5 + pan.y + d_rot.y * scale,
        )

    def zoom_about(
        self, from_scale: Float32, from_pan: Xy, target_scale: Float32, anchor: Xy
    ) -> Optional[Placed]:
        return self.zoom_about_rotated(from_scale, from_pan, target_scale, anchor, QuarterTurn(0))

    def zoom_about_rotated(
        self,
        from_scale0: Float32,
        from_pan: Xy,
        target_scale: Float32,
        anchor: Xy,
        turn: QuarterTurn,
    ) -> Optional[Placed]:
        if isnan(target_scale) or not isfinite(anchor.x) or not isfinite(anchor.y):
            return None
        var next = self.clamp_scale(target_scale)
        var from_scale = from_scale0
        if not isfinite(from_scale0):
            from_scale = self.clamp_scale(1.0)
        var denom = F32_EPSILON
        if not (abs(from_scale) < F32_EPSILON):
            denom = from_scale
        var ratio = Float64(next) / Float64(denom)
        var fpx = finite_or_zero(from_pan.x)
        var fpy = finite_or_zero(from_pan.y)
        var ax = Float64(anchor.x) - Float64(finite_or_zero(self.viewport.x)) * 0.5
        var ay = Float64(anchor.y) - Float64(finite_or_zero(self.viewport.y)) * 0.5
        var raw = Xy(
            Float32(ax - (ax - Float64(fpx)) * ratio),
            Float32(ay - (ay - Float64(fpy)) * ratio),
        )
        return Placed(next, self.clamp_pan_rotated(next, raw, turn))

    def overflows(self, scale: Float32) -> Bool:
        return self.overflows_rotated(scale, QuarterTurn(0))

    def overflows_rotated(self, scale: Float32, turn: QuarterTurn) -> Bool:
        if self.bounds == UNBOUNDED:
            return True
        if self.bounds == BOUNDED:
            var room = self.room()
            var size = self.rotated_content(turn)
            return size.x * scale > room.x + 0.5 or size.y * scale > room.y + 0.5
        if (
            not isfinite(self.viewport.x)
            or not isfinite(self.viewport.y)
            or self.viewport.x <= 0.0
            or self.viewport.y <= 0.0
        ):
            return False
        var room = self.viewport_room()
        var size = self.rotated_content(turn)
        return size.x * scale > room.x + 0.5 or size.y * scale > room.y + 0.5
