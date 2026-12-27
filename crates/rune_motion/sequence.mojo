# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/sequence.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Finite and repeating keyframe sequences (opacity/scale/translate/rotate and box-shadow).

Deviations: `&'static [Beat]` becomes an owned `List`; builder methods that share a name with a
field are prefixed `with_` (`with_delay`, `with_fps`, `with_opacity`, ...); `Cycle.DISPLAY_RATE`
(0.0) is a local constant because cycle.rs is not part of this port.
"""
from std.math import isfinite
from rune_motion.easing import Easing

comptime DISPLAY_RATE: Float32 = 0.0


enum SequenceMode(Copyable, ImplicitlyCopyable):
    case Hold  # holds its first beat during delay and its last beat after ending
    case Release  # leaves the element at its own pose when not playing
    case Repeating  # loops continuously until removed


def normalize_sequence_fps(fps: Float32) -> Float32:
    if isfinite(fps) and fps > 0.0:
        return Float32(1.0) if fps < 1.0 else fps
    return DISPLAY_RATE


struct Beat(Copyable):
    """A full pose at elapsed seconds. Easing belongs to the segment arriving here."""
    var at: Float64
    var opacity: Float32
    var scale: Float32
    var translate: SIMD[DType.float32, 2]
    var rotate: Float32
    var easing: Easing

    def __init__(out self, at: Float64):
        self.at = at
        self.opacity = 1.0
        self.scale = 1.0
        self.translate = SIMD[DType.float32, 2](0.0, 0.0)
        self.rotate = 0.0
        self.easing = Easing.ease_in_out()

    def with_opacity(var self, value: Float32) -> Beat:
        self.opacity = value
        return self^

    def with_scale(var self, value: Float32) -> Beat:
        self.scale = value
        return self^

    def with_translate(var self, x: Float32, y: Float32) -> Beat:
        self.translate = SIMD[DType.float32, 2](x, y)
        return self^

    def with_rotate(var self, radians: Float32) -> Beat:
        self.rotate = radians
        return self^

    def with_easing(var self, var easing: Easing) -> Beat:
        self.easing = easing^
        return self^


struct Sequence(Copyable):
    var frames: List[Beat]
    var delay: Float64
    var mode: SequenceMode
    var fps: Float32

    def __init__(out self, var frames: List[Beat]):
        debug_assert(
            len(frames) >= 2 and frames[0].at == 0.0, "keyframes need at least two poses, starting at zero"
        )
        for i in range(len(frames) - 1):
            debug_assert(isfinite(frames[i + 1].at) and frames[i + 1].at > frames[i].at, "keyframe times must increase")
        for i in range(len(frames)):
            ref p = frames[i]
            debug_assert(
                isfinite(p.opacity) and isfinite(p.scale) and p.scale >= 0.0
                and isfinite(p.translate[0]) and isfinite(p.translate[1]) and isfinite(p.rotate),
                "invalid keyframe pose",
            )
        self.frames = frames^
        self.delay = 0.0
        self.mode = SequenceMode.Hold
        self.fps = DISPLAY_RATE

    def with_delay(var self, seconds: Float64) -> Sequence:
        debug_assert(isfinite(seconds) and seconds >= 0.0, "delay must be finite and >= 0")
        self.delay = seconds
        return self^

    def release(var self) -> Sequence:
        self.mode = SequenceMode.Release
        return self^

    def repeating(var self) -> Sequence:
        self.mode = SequenceMode.Repeating
        return self^

    def with_fps(var self, fps: Float32) -> Sequence:
        self.fps = normalize_sequence_fps(fps)
        return self^

    def is_repeating(self) -> Bool:
        match self.mode:
            case SequenceMode.Repeating:
                return True
            case _:
                return False

    def duration(self) -> Float64:
        return self.frames[len(self.frames) - 1].at

    def moves(self) -> Bool:
        """Whether any beat translates or rotates the element."""
        for i in range(len(self.frames)):
            ref b = self.frames[i]
            if b.translate[0] != 0.0 or b.translate[1] != 0.0 or b.rotate != 0.0:
                return True
        return False

    def rest(self) -> Beat:
        """The pose the sequence rests at when it isn't playing."""
        match self.mode:
            case SequenceMode.Hold:
                return self.frames[len(self.frames) - 1].copy()
            case SequenceMode.Release:
                return Beat(self.duration())
            case SequenceMode.Repeating:
                return self.frames[0].copy()

    def sample(self, elapsed: Float64) -> Beat:
        if elapsed <= 0.0:
            return self.frames[0].copy()
        for i in range(len(self.frames) - 1):
            if elapsed < self.frames[i + 1].at:
                ref a = self.frames[i]
                ref b = self.frames[i + 1]
                var t = b.easing.eval(Float32((elapsed - a.at) / (b.at - a.at)))
                var out = Beat(elapsed)
                out.opacity = a.opacity + (b.opacity - a.opacity) * t
                out.scale = max(a.scale + (b.scale - a.scale) * t, Float32(0.0))
                out.translate = SIMD[DType.float32, 2](
                    a.translate[0] + (b.translate[0] - a.translate[0]) * t,
                    a.translate[1] + (b.translate[1] - a.translate[1]) * t,
                )
                out.rotate = a.rotate + (b.rotate - a.rotate) * t
                out.easing = b.easing.copy()
                return out^
        return self.frames[len(self.frames) - 1].copy()


struct ShadowBeat(Copyable):
    """One box-shadow keyframe at elapsed seconds."""
    var at: Float64
    var x: Float32
    var y: Float32
    var blur: Float32
    var spread: Float32
    var alpha: Float32
    var easing: Easing

    def __init__(out self, at: Float64):
        self.at = at
        self.x = 0.0
        self.y = 0.0
        self.blur = 0.0
        self.spread = 0.0
        self.alpha = 1.0
        self.easing = Easing.ease_in_out()

    def with_offset(var self, x: Float32, y: Float32) -> ShadowBeat:
        self.x = x
        self.y = y
        return self^

    def with_blur(var self, value: Float32) -> ShadowBeat:
        self.blur = value
        return self^

    def with_spread(var self, value: Float32) -> ShadowBeat:
        self.spread = value
        return self^

    def with_alpha(var self, value: Float32) -> ShadowBeat:
        self.alpha = value
        return self^

    def with_easing(var self, var easing: Easing) -> ShadowBeat:
        self.easing = easing^
        return self^


struct ShadowSequence(Copyable):
    var frames: List[ShadowBeat]
    var delay: Float64
    var mode: SequenceMode
    var fps: Float32

    def __init__(out self, var frames: List[ShadowBeat]):
        debug_assert(
            len(frames) >= 2 and frames[0].at == 0.0, "shadow keyframes need at least two poses, starting at zero"
        )
        for i in range(len(frames) - 1):
            debug_assert(
                isfinite(frames[i + 1].at) and frames[i + 1].at > frames[i].at, "shadow keyframe times must increase"
            )
        for i in range(len(frames)):
            ref p = frames[i]
            debug_assert(
                isfinite(p.x) and isfinite(p.y) and isfinite(p.blur) and p.blur >= 0.0
                and isfinite(p.spread) and isfinite(p.alpha) and p.alpha >= 0.0,
                "invalid shadow keyframe pose",
            )
        self.frames = frames^
        self.delay = 0.0
        self.mode = SequenceMode.Hold
        self.fps = DISPLAY_RATE

    def with_delay(var self, seconds: Float64) -> ShadowSequence:
        debug_assert(isfinite(seconds) and seconds >= 0.0, "delay must be finite and >= 0")
        self.delay = seconds
        return self^

    def release(var self) -> ShadowSequence:
        self.mode = SequenceMode.Release
        return self^

    def repeating(var self) -> ShadowSequence:
        self.mode = SequenceMode.Repeating
        return self^

    def with_fps(var self, fps: Float32) -> ShadowSequence:
        self.fps = normalize_sequence_fps(fps)
        return self^

    def is_repeating(self) -> Bool:
        match self.mode:
            case SequenceMode.Repeating:
                return True
            case _:
                return False

    def duration(self) -> Float64:
        return self.frames[len(self.frames) - 1].at

    def rest(self) -> ShadowBeat:
        match self.mode:
            case SequenceMode.Hold:
                return self.frames[len(self.frames) - 1].copy()
            case SequenceMode.Release:
                return ShadowBeat(self.duration())
            case SequenceMode.Repeating:
                return self.frames[0].copy()

    def sample(self, elapsed: Float64) -> ShadowBeat:
        if elapsed <= 0.0:
            return self.frames[0].copy()
        for i in range(len(self.frames) - 1):
            if elapsed < self.frames[i + 1].at:
                ref a = self.frames[i]
                ref b = self.frames[i + 1]
                var t = b.easing.eval(Float32((elapsed - a.at) / (b.at - a.at)))
                var out = ShadowBeat(elapsed)
                out.x = a.x + (b.x - a.x) * t
                out.y = a.y + (b.y - a.y) * t
                out.blur = max(a.blur + (b.blur - a.blur) * t, Float32(0.0))
                out.spread = a.spread + (b.spread - a.spread) * t
                out.alpha = min(max(a.alpha + (b.alpha - a.alpha) * t, Float32(0.0)), Float32(1.0))
                out.easing = b.easing.copy()
                return out^
        return self.frames[len(self.frames) - 1].copy()
