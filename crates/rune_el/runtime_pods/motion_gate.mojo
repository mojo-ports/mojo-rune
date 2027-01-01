# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime_pods/motion_gate.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure `motion_gate` probe PODs and the `at_once` channel bitmask of part 89.20.

Not ported: `Paint.intends` takes the `MotionIntent` bits as a `UInt16` (`MotionIntent` is in
el/motion, not ported yet). `Paint.at_once(i)` is named `lands_at_once(i)` here because the
`at_once` field already holds the bitmask. `Paint.colors`, `Paint.sizes` and `Paint.corners` are
`List`s indexed by the `C_*`, `S_*` constants.
"""
from rune_core.color import Color

comptime F2 = SIMD[DType.float32, 2]
comptime F4 = SIMD[DType.float32, 4]

comptime COLORS = 6
comptime C_FILL = 0
comptime C_BORDER = 1
comptime C_TEXT = 2
comptime C_SHADOW = 3
comptime C_GRADIENT = 4
comptime C_OUTLINE = 5

comptime SIZES = 5
comptime S_RADIUS = 0
comptime S_BORDER = 1
comptime S_BLUR = 2
comptime S_BACKDROP = 3
comptime S_SHADOW = 4

comptime SPRUNG_CHANNELS: UInt16 = (1 << 0) | (1 << 1) | (1 << 3) | (1 << 4) | (1 << 5) | (1 << 6) | (1 << 10)
"""Channel bits that land on an element's own `Spring::NONE`: fill, border, shadow, gradient,
outline, radius and shadow-blur."""
comptime BLUR_CHANNEL: UInt16 = 1 << 8
"""Channel bit for `"blur"`."""


struct VerticalThumbMetrics(Copyable, Movable):
    """Vertical thumb geometry attached via `El::data` for observer-driven scrollbars."""

    var min_thumb: Float32
    var device_pixels: Float32
    var clear_border: Float32

    def __init__(out self, min_thumb: Float32, device_pixels: Float32, clear_border: Float32):
        self.min_thumb = min_thumb
        self.device_pixels = device_pixels
        self.clear_border = clear_border


struct GlyphProbe(Copyable, Movable):
    """Device-pixel bounds and per-glyph origins of emitted non-apron glyph instances on one node."""

    var bounds: F4
    """Device-pixel bounding box [min_x0, min_y0, max_x1, max_y1]."""
    var origins: List[F2]
    """Per-glyph [x, y] device-pixel origins in emission order."""

    def __init__(out self, bounds: F4, var origins: List[F2]):
        self.bounds = bounds
        self.origins = origins^


struct Paint(Copyable, Movable):
    """Every painted property an element presents on one frame."""

    var colors: List[Color]
    var sizes: List[Float32]
    var corners: F4
    """All four presented corner radii, in points (TL, TR, BR, BL)."""
    var gradient_end: Color
    var effect: Optional[F4]
    var image: Optional[SIMD[DType.uint64, 2]]
    var rank: UInt32
    var intent: UInt16
    var own_intent: UInt16
    var instant: Bool
    var at_once: UInt16
    var pointer: F2
    var exact_px: Optional[F4]
    var box_px: Optional[F4]
    var glyph_px: Optional[GlyphProbe]

    def __init__(out self):
        self.colors = List[Color]()
        for _ in range(COLORS):
            self.colors.append(Color.TRANSPARENT())
        self.sizes = List[Float32]()
        for _ in range(SIZES):
            self.sizes.append(0.0)
        self.corners = F4(0.0, 0.0, 0.0, 0.0)
        self.gradient_end = Color.TRANSPARENT()
        self.effect = Optional[F4](None)
        self.image = Optional[SIMD[DType.uint64, 2]](None)
        self.rank = 0
        self.intent = 0
        self.own_intent = 0
        self.instant = False
        self.at_once = 0
        self.pointer = F2(0.0, 0.0)
        self.exact_px = Optional[F4](None)
        self.box_px = Optional[F4](None)
        self.glyph_px = Optional[GlyphProbe](None)

    def lands_at_once(self, i: Int) -> Bool:
        """Whether channel `i` of `CHANNELS` lands at once on it by design."""
        return (self.at_once & (UInt16(1) << UInt16(i))) != 0

    def intends(self, any_bits: UInt16) -> Bool:
        """Whether any of the `MotionIntent` bits `any_bits` is marked on it or an ancestor."""
        return (self.intent & any_bits) != 0

    def shows_corners(self) -> Bool:
        """Whether it paints a box whose corners show."""
        return (
            self.colors[C_FILL].a > 0.02
            or (self.colors[C_BORDER].a > 0.02 and self.sizes[S_BORDER] > 0.0)
            or self.colors[C_GRADIENT].a > 0.02
            or self.sizes[S_BACKDROP] > 0.0
        )

    def paints_box(self) -> Bool:
        """Whether it paints its own box (fill, border, gradient, outline, shadow, backdrop, image or effect)."""
        return (
            self.shows_corners()
            or self.colors[C_OUTLINE].a > 0.02
            or self.colors[C_SHADOW].a > 0.02
            or self.image.__bool__()
            or self.effect.__bool__()
        )

    def opaque(self) -> Bool:
        """Whether its own fill hides what it covers."""
        return (
            self.colors[C_FILL].a > 0.6
            or self.colors[C_GRADIENT].a > 0.6
            or self.image.__bool__()
        )


def at_once(motion: Bool, blur: Optional[Bool]) -> UInt16:
    """The `Paint.at_once` bits for an element whose own `El::motion` is `Spring::NONE` (`motion`)
    and whose own blur curve is instant (`blur`; `Some(False)` when it has a curve of its own
    that isn't). `blur` of `None` means it has no curve of its own."""
    var bits: UInt16 = SPRUNG_CHANNELS if motion else 0
    var blur_instant = motion
    if blur.__bool__():
        blur_instant = blur.value()
    if blur_instant:
        bits = bits | BLUR_CHANNEL
    return bits


struct FrameMeta(Copyable, Movable):
    """Per-frame runtime metadata captured alongside the presented element tree."""

    var timestamp_s: Float64
    var scale: Float32
    var script_step: Optional[String]
    var wake_sources: UInt16
    var wake_reason: Optional[String]
    var wake_deadline_s: Optional[Float64]
    var has_pending_wakes: Bool
    var animating: Bool
    var commit_why: UInt16

    def __init__(out self):
        self.timestamp_s = 0.0
        self.scale = 1.0
        self.script_step = Optional[String](None)
        self.wake_sources = 0
        self.wake_reason = Optional[String](None)
        self.wake_deadline_s = Optional[Float64](None)
        self.has_pending_wakes = False
        self.animating = False
        self.commit_why = 0


struct NodeMotionProbe(Copyable, Movable):
    """Runtime-only per-node motion probe collected after a frame finishes."""

    var ancestor_clip: F4
    var eff_opacity: Float32
    var velocity: F4
    var target_op: Float32
    var vel_op: Float32
    var spring_id: UInt32

    def __init__(
        out self,
        ancestor_clip: F4,
        eff_opacity: Float32,
        velocity: F4,
        target_op: Float32,
        vel_op: Float32,
        spring_id: UInt32,
    ):
        self.ancestor_clip = ancestor_clip
        self.eff_opacity = eff_opacity
        self.velocity = velocity
        self.target_op = target_op
        self.vel_op = vel_op
        self.spring_id = spring_id


struct ScrollbarThumbSpec(Copyable, Movable):
    """Scrollbar `(min_thumb_pt, device_pixels, clear_border_pt)` convention."""

    var min_thumb_pt: Float32
    var device_pixels: Float32
    var clear_border_pt: Float32

    def __init__(out self, min_thumb_pt: Float32, device_pixels: Float32, clear_border_pt: Float32):
        self.min_thumb_pt = min_thumb_pt
        self.device_pixels = device_pixels
        self.clear_border_pt = clear_border_pt


struct ScrollSample(Copyable, Movable):
    """Per-frame vertical scroll snapshot for one mounted vertical scroll viewport."""

    var path: String
    var offset_y: Float32
    var max_y: Float32
    var pinned: Bool
    var raw_offset_y: Float32
    var slack_y: Float32
    var viewport_h: Float32
    var viewport_rect: F4
    var input_delta_y: Float32
    var committed_keep_y: Float32
    var user_scrolling: Bool
    var painted_thumb: Optional[F4]
    var painted_track: Optional[F4]
    var thumb_spec: Optional[ScrollbarThumbSpec]

    def __init__(out self):
        self.path = String("")
        self.offset_y = 0.0
        self.max_y = 0.0
        self.pinned = False
        self.raw_offset_y = 0.0
        self.slack_y = 0.0
        self.viewport_h = 0.0
        self.viewport_rect = F4(0.0, 0.0, 0.0, 0.0)
        self.input_delta_y = 0.0
        self.committed_keep_y = 0.0
        self.user_scrolling = False
        self.painted_thumb = Optional[F4](None)
        self.painted_track = Optional[F4](None)
        self.thumb_spec = Optional[ScrollbarThumbSpec](None)

    @staticmethod
    def basic(var path: String, offset_y: Float32, max_y: Float32, pinned: Bool) -> ScrollSample:
        var s = ScrollSample()
        s.path = path^
        s.offset_y = offset_y
        s.max_y = max_y
        s.pinned = pinned
        s.raw_offset_y = offset_y
        return s^
