# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/frame.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Window frame changes app code asks for: where the frame lands (clamp, anchor, centre,
explicit origin), and the spring that carries it there one display frame at a time.

Rects are top-down `[x, y, w, h]` as `SIMD[DType.float32, 4]`; sizes and origins are tuples.

Deviations from Rust:
- `Option<T>` is `Optional[T]`; `f64` times are `Float64` seconds.
- `pick_visible_area` takes a `List` of `(bounds, visible)` pairs.
- Deferred: the `impl App` methods `resize_anchor` and `on_frame_landed` (they need `crate::App`,
  117.6's After gate 116.30), and the `FrameLanded`, `FrameRequest`, `sanitize_frame` and
  `sanitize_spring` re-exports (they need rune_el window/frame.rs, not ported)."""

from std.math import floor, isfinite
from rune_motion.spring import Spring
from rune_host.window.spec.display import ResizeAnchor


# Half a device pixel at 2x: the frame rounds to whole pixels, so closer is landed.
comptime FRAME_EPSILON: Float32 = 0.25


def _round_half_away(x: Float32) -> Float32:
    """Rust's `f32::round`: halves round away from zero."""
    if x >= 0.0:
        return floor(x + 0.5)
    return -floor(-x + 0.5)


struct AspectConstraint(Copyable, ImplicitlyCopyable, Equatable):
    """Content aspect ratio used when clamping a requested outer frame to an upper bound: `ratio`
    is the content width-to-height ratio, and `chrome` is the non-client delta (outer - content)."""

    var ratio: Tuple[Float32, Float32]
    var chrome: Tuple[Float32, Float32]

    def __init__(out self, ratio: Tuple[Float32, Float32], chrome: Tuple[Float32, Float32]):
        self.ratio = ratio
        self.chrome = chrome

    def __eq__(self, other: AspectConstraint) -> Bool:
        return self.ratio == other.ratio and self.chrome == other.chrome


def clamp_outer_to_visible(
    outer: Tuple[Float32, Float32],
    min_outer: Tuple[Float32, Float32],
    visible_size: Tuple[Float32, Float32],
    aspect: Optional[AspectConstraint],
) -> Tuple[Float32, Float32]:
    """Clamps a requested outer size to the screen's usable area without shrinking below
    `min_outer`. Non-positive visible dimensions leave that axis unchanged. With a valid `aspect`
    and an overflow, the content area scales down proportionally to fit."""

    def clamp_axis(v: Float32, lo: Float32, avail: Float32) -> Float32:
        if avail > 0.0:
            return min(v, max(avail, lo))
        return v

    var clamped = (
        clamp_axis(outer[0], min_outer[0], visible_size[0]),
        clamp_axis(outer[1], min_outer[1], visible_size[1]),
    )
    if not aspect:
        return clamped
    var a = aspect.value()
    var ok = (
        isfinite(a.ratio[0])
        and isfinite(a.ratio[1])
        and a.ratio[0] > 0.0
        and a.ratio[1] > 0.0
    )
    if not ok:
        return clamped
    var r = Float64(a.ratio[0]) / Float64(a.ratio[1])
    if not (isfinite(Float32(r)) and r > 0.0):
        return clamped
    if clamped == outer:
        return outer
    var chrome_w = Float64(max(a.chrome[0], 0.0)) if isfinite(a.chrome[0]) else 0.0
    var chrome_h = Float64(max(a.chrome[1], 0.0)) if isfinite(a.chrome[1]) else 0.0
    var req_cw = max(Float64(outer[0]) - chrome_w, 0.0)
    var req_ch = max(Float64(outer[1]) - chrome_h, 0.0)
    var box_cw = max(Float64(clamped[0]) - chrome_w, 0.0)
    var box_ch = max(Float64(clamped[1]) - chrome_h, 0.0)
    var min_cw = min(max(Float64(min_outer[0]) - chrome_w, 0.0), req_cw)
    var min_ch = min(max(Float64(min_outer[1]) - chrome_h, 0.0), req_ch)
    var fit_cw: Float64
    var fit_ch: Float64
    if box_cw <= box_ch * r:
        fit_cw = box_cw
        fit_ch = box_cw / r
    else:
        fit_cw = box_ch * r
        fit_ch = box_ch
    var cw = min(max(fit_cw, min_cw), box_cw)
    var ch = min(max(fit_ch, min_ch), box_ch)
    return (Float32(cw + chrome_w), Float32(ch + chrome_h))


def target(
    current: SIMD[DType.float32, 4],
    outer: Optional[Tuple[Float32, Float32]],
    min_outer: Tuple[Float32, Float32],
    center: Bool,
    visible: SIMD[DType.float32, 4],
    anchor: ResizeAnchor,
    aspect: Optional[AspectConstraint],
) -> SIMD[DType.float32, 4]:
    """Where a frame request lands, in top-down screen coordinates `[x, y, w, h]`. Centring
    follows AppKit's `center`: centred across, a quarter of the spare height above. A frame never
    moves further off the visible area than it already was."""
    return target_with_origin(current, None, outer, min_outer, center, visible, anchor, aspect)


def target_with_origin(
    current: SIMD[DType.float32, 4],
    origin: Optional[Tuple[Float32, Float32]],
    outer: Optional[Tuple[Float32, Float32]],
    min_outer: Tuple[Float32, Float32],
    center: Bool,
    visible: SIMD[DType.float32, 4],
    anchor: ResizeAnchor,
    aspect: Optional[AspectConstraint],
) -> SIMD[DType.float32, 4]:
    """Like `target`, with an optional explicit outer-frame origin. An origin with `center` false
    bypasses the anchor and clamps inside `visible`."""
    var vx = visible[0]
    var vy = visible[1]
    var vw = visible[2]
    var vh = visible[3]
    var w: Float32
    var h: Float32
    if outer:
        var o = outer.value()
        var fitted = clamp_outer_to_visible(o, min_outer, (vw, vh), aspect)
        w = fitted[0]
        h = fitted[1]
    else:
        w = current[2]
        h = current[3]
    var explicit_pos = center or origin.__bool__()
    var x: Float32
    var y: Float32
    if center:
        x = vx + floor((vw - w) / 2.0)
        y = vy + floor((vh - h) / 4.0)
    elif origin:
        x = origin.value()[0]
        y = origin.value()[1]
    else:
        if anchor.pins_right():
            x = current[0] + current[2] - w
        elif anchor.centers_x():
            x = current[0] + (current[2] - w) / 2.0
        else:
            x = current[0]
        if anchor.pins_bottom():
            y = current[1] + current[3] - h
        elif anchor.centers_y():
            y = current[1] + (current[3] - h) / 2.0
        else:
            y = current[1]
    var left: Float32
    var top: Float32
    var right: Float32
    var bottom: Float32
    if explicit_pos:
        left = vx
        top = vy
        right = vx + vw
        bottom = vy + vh
    else:
        left = min(current[0], vx)
        top = min(current[1], vy)
        right = max(current[0] + current[2], vx + vw)
        bottom = max(current[1] + current[3], vy + vh)
    if not explicit_pos and anchor.pins_right():
        x = min(max(x, left), right - w)
    else:
        x = max(min(x, right - w), left)
    if not explicit_pos and anchor.pins_bottom():
        y = min(max(y, top), bottom - h)
    else:
        y = max(min(y, bottom - h), top)
    return SIMD[DType.float32, 4](x, y, w, h)


def pick_visible_area(
    rect: SIMD[DType.float32, 4],
    screens: List[Tuple[SIMD[DType.float32, 4], SIMD[DType.float32, 4]]],
) -> Optional[SIMD[DType.float32, 4]]:
    """Picks the usable work area from `screens` (each `(bounds, visible)` in the same top-down
    coordinates) best matching the target `rect`: largest intersection with `bounds`, breaking
    ties and off-screen targets by the smallest squared distance from the rect's centre to the
    bounds. The first of equals wins. Returns None when `screens` is empty."""
    var rx0 = rect[0]
    var ry0 = rect[1]
    var rx1 = rect[0] + max(rect[2], 0.0)
    var ry1 = rect[1] + max(rect[3], 0.0)
    var cx = (rx0 + rx1) * 0.5
    var cy = (ry0 + ry1) * 0.5
    var best_area = Float64(0.0)
    var best_vis = Optional[SIMD[DType.float32, 4]]()
    for i in range(len(screens)):
        var b = screens[i][0]
        var vis = screens[i][1]
        var ix = Float64(max(min(rx1, b[0] + b[2]) - max(rx0, b[0]), 0.0))
        var iy = Float64(max(min(ry1, b[1] + b[3]) - max(ry0, b[1]), 0.0))
        var area = ix * iy
        if area > best_area:
            best_area = area
            best_vis = Optional[SIMD[DType.float32, 4]](vis)
    if best_vis:
        return best_vis
    if len(screens) == 0:
        return None
    var best_i = 0
    var best_d = Float64(-1.0)
    for i in range(len(screens)):
        var s = screens[i][0]
        var dx = Float64(cx - min(max(cx, s[0]), s[0] + max(s[2], 0.0)))
        var dy = Float64(cy - min(max(cy, s[1]), s[1] + max(s[3], 0.0)))
        var d = dx * dx + dy * dy
        if best_d < 0.0 or d < best_d:
            best_d = d
            best_i = i
    return Optional[SIMD[DType.float32, 4]](screens[best_i][1])


def outer_rect_from_insets(content: SIMD[DType.float32, 4], insets: SIMD[DType.float32, 4]) -> SIMD[DType.float32, 4]:
    """A top-down content rect as its outer rect, given positive chrome insets
    `[left, top, right, bottom]`."""
    return SIMD[DType.float32, 4](
        content[0] - insets[0],
        content[1] - insets[1],
        max(content[2] + insets[0] + insets[2], 0.0),
        max(content[3] + insets[1] + insets[3], 0.0),
    )


def content_rect_from_insets(outer: SIMD[DType.float32, 4], insets: SIMD[DType.float32, 4]) -> SIMD[DType.float32, 4]:
    """A top-down outer rect as its content rect, given positive chrome insets
    `[left, top, right, bottom]`."""
    return SIMD[DType.float32, 4](
        outer[0] + insets[0],
        outer[1] + insets[1],
        max(outer[2] - insets[0] - insets[2], 0.0),
        max(outer[3] - insets[1] - insets[3], 0.0),
    )


def snap(rect: SIMD[DType.float32, 4], scale: Float32) -> SIMD[DType.float32, 4]:
    """Rounds a frame to whole device pixels, so content and drawable sizes agree."""
    var out = SIMD[DType.float32, 4]()
    for i in range(4):
        out[i] = _round_half_away(rect[i] * scale) / scale
    return out


def snap_anchored(rect: SIMD[DType.float32, 4], scale: Float32, anchor: ResizeAnchor) -> SIMD[DType.float32, 4]:
    """Rounds a frame to whole device pixels while keeping the anchor's pinned right and bottom
    edges invariant, which avoids a 1-pixel jitter."""
    var w = _round_half_away(rect[2] * scale) / scale
    var h = _round_half_away(rect[3] * scale) / scale
    var x: Float32
    var y: Float32
    if anchor.pins_right():
        x = _round_half_away((rect[0] + rect[2]) * scale) / scale - w
    else:
        x = _round_half_away(rect[0] * scale) / scale
    if anchor.pins_bottom():
        y = _round_half_away((rect[1] + rect[3]) * scale) / scale - h
    else:
        y = _round_half_away(rect[1] * scale) / scale
    return SIMD[DType.float32, 4](x, y, w, h)


def _snap_to(v: Float32, s: Float32) -> Float32:
    return _round_half_away(v * s) / s


def snap_edges(rect: SIMD[DType.float32, 4], scale: Float32) -> SIMD[DType.float32, 4]:
    """Rounds all four edges independently to whole device pixels, so every edge stays within
    `0.5 / scale` of the analytical spring during a combined move and resize."""
    var s = scale if (isfinite(scale) and scale > 0.0) else Float32(1.0)
    var min_px = 1.0 / s
    var x = _snap_to(rect[0], s)
    var y = _snap_to(rect[1], s)
    var w = max(_snap_to(rect[0] + rect[2], s) - x, min_px)
    var h = max(_snap_to(rect[1] + rect[3], s) - y, min_px)
    return SIMD[DType.float32, 4](x, y, w, h)


struct FrameAnim(Copyable, ImplicitlyCopyable):
    """A frame moving to `to` on a spring, sampled on the host's clock (seconds). Each component
    is its own closed-form track, so a retarget keeps position and velocity."""

    var has_spring: Bool
    var spring: Spring
    var start: Float64
    var start_rect: SIMD[DType.float32, 4]
    var velocity: SIMD[DType.float32, 4]
    var to_rect: SIMD[DType.float32, 4]
    var end: Float64
    # Whether settling or superseding this animation reports FrameLanded (deferred).
    var notify: Bool
    # Whether an explicit origin was requested (snaps all four edges instead of ResizeAnchor).
    var explicit_origin: Bool

    def __init__(
        out self,
        spring: Optional[Spring],
        now: Float64,
        start_rect: SIMD[DType.float32, 4],
        velocity: SIMD[DType.float32, 4],
        to_rect: SIMD[DType.float32, 4],
    ):
        self.has_spring = spring.__bool__()
        self.spring = spring.value() if spring else Spring.NONE()
        var settle = Float32(0.0)
        if self.has_spring:
            for i in range(4):
                settle = max(settle, self.spring.settling_duration_from(start_rect[i], velocity[i], to_rect[i], FRAME_EPSILON))
        self.start = now
        self.start_rect = start_rect
        self.velocity = velocity
        self.to_rect = to_rect
        self.end = now + Float64(settle)
        self.notify = False
        self.explicit_origin = False

    def with_meta(var self, notify: Bool, explicit_origin: Bool) -> FrameAnim:
        """Attaches landing-notification and snapping metadata to this animation."""
        self.notify = notify
        self.explicit_origin = explicit_origin
        return self^

    def snap_rect(self, rect: SIMD[DType.float32, 4], scale: Float32, anchor: ResizeAnchor) -> SIMD[DType.float32, 4]:
        """Snaps a sampled frame to whole device pixels: edge-consistent for explicit moves,
        anchor-pinned for edge-anchored resizes."""
        if self.explicit_origin:
            return snap_edges(rect, scale)
        return snap_anchored(rect, scale, anchor)

    def sample(self, now: Float64) -> Tuple[SIMD[DType.float32, 4], SIMD[DType.float32, 4]]:
        """The frame and its velocity at `now`."""
        if not self.has_spring or now >= self.end:
            return (self.to_rect, SIMD[DType.float32, 4](0.0))
        var t = Float32(max(now - self.start, 0.0))
        var at = SIMD[DType.float32, 4](0.0)
        var vel = SIMD[DType.float32, 4](0.0)
        for i in range(4):
            var pv = self.spring.sample(self.start_rect[i], self.velocity[i], self.to_rect[i], t)
            at[i] = pv[0]
            vel[i] = pv[1]
        return (at, vel)

    def done(self, now: Float64) -> Bool:
        return not self.has_spring or now >= self.end

    def shift(mut self, dx: Float32, dy: Float32):
        """Moves the whole path by `(dx, dy)`: someone dragged the window mid-flight, and the
        size carries on from where they put it."""
        self.start_rect[0] += dx
        self.start_rect[1] += dy
        self.to_rect[0] += dx
        self.to_rect[1] += dy


def retarget(
    previous: Optional[FrameAnim],
    spring: Optional[Spring],
    now: Float64,
    start_rect: SIMD[DType.float32, 4],
    to_rect: SIMD[DType.float32, 4],
) -> FrameAnim:
    """Starts from where an earlier animation is now, at its speed, or from rest at `start_rect`."""
    var from_rect = start_rect
    var vel = SIMD[DType.float32, 4](0.0)
    if previous:
        var s = previous.value().sample(now)
        from_rect = s[0]
        vel = s[1]
    var has = spring.__bool__()
    return FrameAnim(spring, now, from_rect, vel if has else SIMD[DType.float32, 4](0.0), to_rect)


def clamp_size(size: Tuple[Float32, Float32], min_size: Tuple[Float32, Float32], max_size: Optional[Tuple[Float32, Float32]]) -> Tuple[Float32, Float32]:
    """A requested content size inside the window's minimum and maximum sizes."""
    var max_w = Float32(3.4028234663852886e38)
    var max_h = Float32(3.4028234663852886e38)
    if max_size:
        max_w = max_size.value()[0]
        max_h = max_size.value()[1]
    return (min(max(size[0], min_size[0]), max_w), min(max(size[1], min_size[1]), max_h))


def clamp_size_with_aspect(
    size: Tuple[Float32, Float32],
    min_size: Tuple[Float32, Float32],
    max_size: Optional[Tuple[Float32, Float32]],
    aspect_ratio: Optional[Tuple[Float32, Float32]],
) -> Tuple[Float32, Float32]:
    """Like `clamp_size`, scaling down proportionally at `aspect_ratio` when `max_size`
    constrains an oversized request, without shrinking below `min_size`."""
    if not aspect_ratio:
        return clamp_size(size, min_size, max_size)
    var floored = (max(size[0], min_size[0]), max(size[1], min_size[1]))
    if max_size:
        return clamp_outer_to_visible(
            floored,
            min_size,
            max_size.value(),
            Optional[AspectConstraint](AspectConstraint(aspect_ratio.value(), (Float32(0.0), Float32(0.0)))),
        )
    return floored


def rescaled(size: Tuple[Int, Int], from_scale: Float64, to_scale: Float64) -> Tuple[Int, Int]:
    """The drawable size a window takes when its scale changes and it keeps its logical size,
    rounded as winit rounds it."""

    return (_scale_px(size[0], from_scale, to_scale), _scale_px(size[1], from_scale, to_scale))


def _scale_px(v: Int, from_scale: Float64, to_scale: Float64) -> Int:
    return Int(floor(Float64(v) / from_scale * to_scale + 0.5))


def scale_change_size(
    size: Tuple[Int, Int], from_scale: Float64, to_scale: Float64, maximized: Bool, fullscreen: Bool
) -> Tuple[Int, Int]:
    """The drawable size a Windows window takes on a scale change. A maximized or full-screen
    window keeps `size`, since the system already sent the new monitor's size."""
    if maximized or fullscreen:
        return size
    return rescaled(size, from_scale, to_scale)
