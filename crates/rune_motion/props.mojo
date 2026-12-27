# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/props.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Typed property keys and the classes the runtime applies policy by.

Deviations: `prop::OPACITY` etc. are functions `prop_OPACITY()`; `Prop[T]` carries the value type as
a parameter; `Anim.reduce_for` / `Anim.eps_for(class, pixel_scale)` are the free functions
`anim_reduce_for` / `anim_eps_for` (curve.mojo cannot import props.mojo).
"""
from std.math import isnan, isfinite, inf
from std.hash import Hasher
from rune_motion.easing import Easing
from rune_motion.curve import Curve, Anim, sanitize_rest_within
from rune_motion.layer import Eps
from rune_motion.value import Animatable, F32, Vec2, Rect, Corners, Color, Sides

comptime REDUCED_FADE_DURATION: Float32 = 0.18


@fieldwise_init
struct NodeId(Copyable, ImplicitlyCopyable, Equatable, Hashable, Comparable):
    """A stable node key from the app side."""
    var v: UInt64

    def __eq__(self, o: Self) -> Bool:
        return self.v == o.v

    def __lt__(self, o: Self) -> Bool:
        return self.v < o.v

    def __hash__[H: Hasher](self, mut hasher: H):
        self.v.__hash__(hasher)


@fieldwise_init
struct PropId(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    """An untyped property id, as it appears in events and traces."""
    var v: UInt16

    def __eq__(self, o: Self) -> Bool:
        return self.v == o.v

    def __hash__[H: Hasher](self, mut hasher: H):
        self.v.__hash__(hasher)


enum PropClass(Copyable, ImplicitlyCopyable, Equatable):
    """What kind of quantity a property is."""
    case Spatial
    case Scale
    case Rotation
    case Opacity
    case Blur
    case Color
    case Shape
    case Presence
    case Gesture
    case Other

    def eps(self, pixel_scale: Float32) -> Eps:
        """Settle thresholds, set below the 1/64 px snap quantum."""
        var scale = Float32(1.0) if isnan(pixel_scale) else min(max(pixel_scale, Float32(1.0)), Float32(1e6))
        var px = Float32(1.0) / (128.0 * scale)
        var pos: Float32
        match self:
            case PropClass.Spatial | PropClass.Shape | PropClass.Gesture | PropClass.Blur:
                pos = px
            case PropClass.Scale | PropClass.Rotation | PropClass.Presence:
                pos = 1e-5
            case PropClass.Opacity | PropClass.Color:
                pos = Float32(1.0) / 1024.0
            case PropClass.Other:
                pos = 1e-4
        return Eps(pos, pos * 10.0)

    def reduce(self, curve: Curve) -> Curve:
        """What Reduce Motion turns `curve` into for this class."""
        if is_reduced_instant(curve):
            return Curve.Instant()
        if curve.is_decay():
            return curve.copy()
        match self:
            case PropClass.Spatial | PropClass.Scale | PropClass.Rotation | PropClass.Shape | PropClass.Blur:
                return Curve.Instant()
            case PropClass.Opacity | PropClass.Color | PropClass.Presence:
                match curve:
                    case Curve.Tween(d, _):
                        if d < REDUCED_FADE_DURATION:
                            return Curve.Tween(d, Easing.ease_in_out())
                    case Curve.Hermite(d, _):
                        if d < REDUCED_FADE_DURATION:
                            return Curve.Tween(d, Easing.ease_in_out())
                    case _:
                        pass
                return REDUCED_FADE()
            case PropClass.Gesture | PropClass.Other:
                return curve.copy()

    def reduce_preserving_easing(self, curve: Curve) -> Curve:
        if is_reduced_instant(curve):
            return Curve.Instant()
        var fadey = False
        match self:
            case PropClass.Opacity | PropClass.Presence:
                fadey = True
            case _:
                pass
        if fadey:
            match curve:
                case Curve.Tween(d, e):
                    if e.is_monotonic_unit():
                        return Curve.Tween(min(d, REDUCED_FADE_DURATION), e.copy())
                case _:
                    pass
        return self.reduce(curve)


def REDUCED_FADE() -> Curve:
    return Curve.Tween(REDUCED_FADE_DURATION, Easing.ease_in_out())


def is_reduced_instant(curve: Curve) -> Bool:
    """Positive-infinity tween and Hermite durations stay non-instant here."""
    match curve:
        case Curve.Tween(d, _):
            if d == inf[DType.float32]():
                return False
        case Curve.Hermite(d, _):
            if d == inf[DType.float32]():
                return False
        case _:
            pass
    return curve.is_instant()


def anim_reduce_for(a: Anim, cls: PropClass) -> Curve:
    if a.preserve_reduced_easing:
        return cls.reduce_preserving_easing(a.curve)
    return cls.reduce(a.curve)


def anim_eps_for(a: Anim, cls: PropClass, pixel_scale: Float32) -> Eps:
    var rw = a.sanitized_rest_within()
    if rw:
        return Eps.from_pos(rw.value())
    return cls.eps(pixel_scale)


@fieldwise_init
struct Prop[T: Animatable](Copyable, ImplicitlyCopyable):
    """A typed property key: `prop_OPACITY()` is a `Prop[F32]`."""
    var id: PropId
    var cls: PropClass

    @staticmethod
    def custom(id: UInt16, cls: PropClass) -> Prop[Self.T]:
        debug_assert(id >= 64, "custom property ids start at 64")
        return Prop[Self.T](PropId(id), cls)


def prop_OPACITY() -> Prop[F32]:
    return Prop[F32](PropId(0), PropClass.Opacity)


def prop_FRAME() -> Prop[Rect]:
    """The layout frame in parent space, animated as four edges."""
    return Prop[Rect](PropId(1), PropClass.Spatial)


def prop_OFFSET() -> Prop[Vec2]:
    return Prop[Vec2](PropId(2), PropClass.Spatial)


def prop_SCALE() -> Prop[F32]:
    return Prop[F32](PropId(3), PropClass.Scale)


def prop_ROTATION() -> Prop[F32]:
    return Prop[F32](PropId(4), PropClass.Rotation)


def prop_BLUR() -> Prop[F32]:
    return Prop[F32](PropId(5), PropClass.Blur)


def prop_RADIUS() -> Prop[Corners]:
    return Prop[Corners](PropId(6), PropClass.Shape)


def prop_FILL() -> Prop[Color]:
    return Prop[Color](PropId(7), PropClass.Color)


def prop_MASK() -> Prop[Sides]:
    return Prop[Sides](PropId(8), PropClass.Shape)


def prop_SCROLL() -> Prop[Vec2]:
    return Prop[Vec2](PropId(9), PropClass.Gesture)


def prop_PRESENCE() -> Prop[F32]:
    return Prop[F32](PropId(10), PropClass.Presence)


def prop_TRAVEL() -> Prop[Vec2]:
    return Prop[Vec2](PropId(11), PropClass.Scale)


def prop_PRESENCE_OPACITY() -> Prop[F32]:
    return Prop[F32](PropId(12), PropClass.Presence)


comptime BUILTIN_COUNT = 12
