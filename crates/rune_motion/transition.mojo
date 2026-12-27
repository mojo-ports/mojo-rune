# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/transition.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""SwiftUI-style composable transitions, as data the scene evaluates and the renderer draws.

Deviations: `opacity_window` is a `SIMD[float32, 2]` `(start, end)`; Rust's `Effect::opacity(x)` /
`scale(x)` / `blur(x)` constructors are `Effect.with_opacity` / `with_scale` / `with_blur`
(field names clash with constructors); `Transition::scale/opacity/blur/offset/springs` keep
their names (they are static there) except the builder `springs`, which is `with_springs`.
"""
from std.math import isfinite
from rune_motion.spring import SpringPair
from rune_motion.tokens import pair_SETTLE
from rune_motion.value import Vec2

comptime SMALL_SCALE_FLOOR: Float32 = 0.5
comptime MIN_OPACITY_WINDOW: Float32 = 1e-3
comptime W2 = SIMD[DType.float32, 2]


enum Edge(Copyable, ImplicitlyCopyable, Equatable):
    """A side of a node."""
    case Leading
    case Trailing
    case Top
    case Bottom

    def direction(self) -> Vec2:
        """Unit direction pointing out of the node through this edge (LTR)."""
        match self:
            case Edge.Leading:
                return Vec2(-1.0, 0.0)
            case Edge.Trailing:
                return Vec2(1.0, 0.0)
            case Edge.Top:
                return Vec2(0.0, -1.0)
            case Edge.Bottom:
                return Vec2(0.0, 1.0)

    def opposite(self) -> Edge:
        match self:
            case Edge.Leading:
                return Edge.Trailing
            case Edge.Trailing:
                return Edge.Leading
            case Edge.Top:
                return Edge.Bottom
            case Edge.Bottom:
                return Edge.Top


@fieldwise_init
struct Reveal(Copyable, ImplicitlyCopyable):
    """A soft-edged wipe: the mask's `edge` side is inset by `(1 - p)` x the node's size."""
    var edge: Edge
    var feather: Float32


def finite_or(v: Float32, fallback: Float32) -> Float32:
    return v if isfinite(v) else fallback


def mul_unit(a: Float32, b: Float32) -> Float32:
    """Multiplies two unit-identity factors without turning `0.0 * inf` into `NaN`."""
    return finite_or(finite_or(a, 1.0) * finite_or(b, 1.0), 1.0)


def _clamp(x: Float32, lo: Float32, hi: Float32) -> Float32:
    return min(max(x, lo), hi)


struct Effect(Copyable, ImplicitlyCopyable, Defaultable, Equatable):
    """What an absent node looks like. Every field's identity value means "no change"."""
    var opacity: Float32
    var scale: Float32
    var anchor: Vec2
    var offset: Vec2
    var offset_fraction: Vec2
    var blur: Float32
    var reveal: Optional[Reveal]
    var small_scale: Bool
    var draw: Float32
    var opacity_window: W2

    def __init__(out self):
        """`Effect::IDENTITY`."""
        self.opacity = 1.0
        self.scale = 1.0
        self.anchor = Vec2(0.5, 0.5)
        self.offset = Vec2(0.0, 0.0)
        self.offset_fraction = Vec2(0.0, 0.0)
        self.blur = 0.0
        self.reveal = Optional[Reveal]()
        self.small_scale = False
        self.draw = 1.0
        self.opacity_window = W2(0.0, 1.0)

    @staticmethod
    def IDENTITY() -> Effect:
        return Effect()

    @staticmethod
    def with_opacity(opacity: Float32) -> Effect:
        var e = Effect()
        e.opacity = opacity
        return e

    @staticmethod
    def with_scale(scale: Float32) -> Effect:
        var e = Effect()
        e.scale = scale
        return e

    @staticmethod
    def with_blur(sigma: Float32) -> Effect:
        var e = Effect()
        e.blur = sigma
        return e

    def __eq__(self, o: Self) -> Bool:
        var rev_eq = False
        if self.reveal and o.reveal:
            rev_eq = self.reveal.value().edge == o.reveal.value().edge and self.reveal.value().feather == o.reveal.value().feather
        elif (not self.reveal) and (not o.reveal):
            rev_eq = True
        return (
            self.opacity == o.opacity and self.scale == o.scale and self.anchor == o.anchor
            and self.offset == o.offset and self.offset_fraction == o.offset_fraction and self.blur == o.blur
            and rev_eq and self.small_scale == o.small_scale and self.draw == o.draw
            and self.opacity_window[0] == o.opacity_window[0] and self.opacity_window[1] == o.opacity_window[1]
        )

    def combined(self, o: Effect) -> Effect:
        """Both effects at once: opacities and scales multiply, offsets add, blur takes the max."""
        var r = Effect()
        r.opacity = mul_unit(self.opacity, o.opacity)
        r.scale = mul_unit(self.scale, o.scale)
        r.anchor = self.anchor if self.scale != 1.0 else o.anchor
        r.offset = Vec2(self.offset.x + o.offset.x, self.offset.y + o.offset.y)
        r.offset_fraction = Vec2(
            self.offset_fraction.x + o.offset_fraction.x, self.offset_fraction.y + o.offset_fraction.y
        )
        r.blur = max(self.blur, o.blur)
        r.reveal = self.reveal if self.reveal else o.reveal
        r.small_scale = self.small_scale or o.small_scale
        r.draw = mul_unit(self.draw, o.draw)
        var is_default = self.opacity_window[0] == 0.0 and self.opacity_window[1] == 1.0
        r.opacity_window = o.opacity_window if is_default else self.opacity_window
        return r

    def travels(self) -> Bool:
        return self.offset != Vec2(0.0, 0.0) or self.offset_fraction != Vec2(0.0, 0.0)

    def shows_nothing(self) -> Bool:
        var e = self
        e.anchor = Vec2(0.5, 0.5)
        e.small_scale = False
        if self.opacity == 1.0:
            e.opacity_window = W2(0.0, 1.0)
        return e == Effect()

    def is_opacity_only(self) -> Bool:
        return (
            self.opacity < 1.0 and self.scale == 1.0 and self.offset == Vec2(0.0, 0.0)
            and self.offset_fraction == Vec2(0.0, 0.0) and self.blur == 0.0 and (not self.reveal)
            and self.draw == 1.0
        )

    def kit_rules(self, removal: Bool) -> Effect:
        """Kit's rules, enforced (scale range, blur cap, no blur on travel, removals fade out)."""
        var e = self
        e.anchor = Vec2(finite_or(e.anchor.x, 0.5), finite_or(e.anchor.y, 0.5))
        e.offset = Vec2(finite_or(e.offset.x, 0.0), finite_or(e.offset.y, 0.0))
        e.offset_fraction = Vec2(finite_or(e.offset_fraction.x, 0.0), finite_or(e.offset_fraction.y, 0.0))
        var floor = SMALL_SCALE_FLOOR if e.small_scale else Float32(0.9)
        e.scale = _clamp(finite_or(e.scale, 1.0), floor, 1.1)
        e.blur = Float32(0.0) if e.travels() else _clamp(finite_or(e.blur, 0.0), 0.0, 4.0)
        e.opacity = _clamp(finite_or(e.opacity, 1.0), 0.0, 1.0)
        e.draw = _clamp(finite_or(e.draw, 1.0), 0.0, 1.0)
        if e.reveal:
            var rv = e.reveal.value()
            rv.feather = max(finite_or(rv.feather, 0.0), Float32(0.0))
            e.reveal = Optional[Reveal](rv)
        var lo = e.opacity_window[0]
        var hi = e.opacity_window[1]
        if not (isfinite(lo) and isfinite(hi)):
            lo = 0.0
            hi = 1.0
        lo = _clamp(lo, 0.0, 1.0)
        hi = _clamp(hi, lo, 1.0)
        e.opacity_window = W2(0.0, 1.0) if hi - lo < MIN_OPACITY_WINDOW else W2(lo, hi)
        if removal:
            e.opacity = 0.0
        return e


struct Transition(Copyable, ImplicitlyCopyable):
    """Insertion and removal effects plus how the node behaves while it leaves."""
    var insertion: Effect
    var removal: Effect
    var pop_layout: Bool
    var springs: SpringPair

    def __init__(out self, insertion: Effect, removal: Effect, pop_layout: Bool, springs: SpringPair):
        self.insertion = insertion
        self.removal = removal
        self.pop_layout = pop_layout
        self.springs = springs

    @staticmethod
    def symmetric(e: Effect) -> Transition:
        return Transition(e, e, True, pair_SETTLE())

    @staticmethod
    def identity() -> Transition:
        return Transition.symmetric(Effect())

    @staticmethod
    def none() -> Transition:
        return Transition.identity().with_springs(SpringPair.NONE())

    @staticmethod
    def opacity() -> Transition:
        return Transition.symmetric(Effect.with_opacity(0.0))

    @staticmethod
    def scale(scale: Float32) -> Transition:
        var e = Effect()
        e.scale = scale
        e.opacity = 0.0
        return Transition.symmetric(e)

    @staticmethod
    def scale_anchor(scale: Float32, anchor: Vec2) -> Transition:
        var e = Effect()
        e.scale = scale
        e.anchor = anchor
        e.opacity = 0.0
        return Transition.symmetric(e)

    @staticmethod
    def offset(x: Float32, y: Float32) -> Transition:
        var e = Effect()
        e.offset = Vec2(x, y)
        return Transition.symmetric(e)

    @staticmethod
    def move_edge(edge: Edge) -> Transition:
        var e = Effect()
        e.offset_fraction = edge.direction()
        return Transition.symmetric(e)

    @staticmethod
    def push(edge: Edge) -> Transition:
        var a = Effect()
        a.offset_fraction = edge.direction()
        a.opacity = 0.0
        var b = Effect()
        b.offset_fraction = edge.opposite().direction()
        b.opacity = 0.0
        var t = Transition.symmetric(Effect())
        t.insertion = a
        t.removal = b
        return t

    @staticmethod
    def roll(edge: Edge) -> Transition:
        var a = Effect()
        a.offset_fraction = edge.direction()
        a.opacity = 0.0
        a.opacity_window = W2(0.45, 1.0)
        var b = Effect()
        b.offset_fraction = edge.opposite().direction()
        b.opacity = 0.0
        b.opacity_window = W2(0.30, 1.0)
        var t = Transition.symmetric(Effect())
        t.insertion = a
        t.removal = b
        return t

    @staticmethod
    def slide() -> Transition:
        var a = Effect()
        a.offset_fraction = Edge.Leading.direction()
        var b = Effect()
        b.offset_fraction = Edge.Trailing.direction()
        var t = Transition.symmetric(Effect())
        t.insertion = a
        t.removal = b
        return t

    @staticmethod
    def blur_replace() -> Transition:
        var e = Effect()
        e.opacity = 0.0
        e.scale = 0.96
        e.blur = 1.5
        return Transition.symmetric(e)

    @staticmethod
    def blur(sigma: Float32) -> Transition:
        var e = Effect()
        e.opacity = 0.0
        e.blur = sigma
        return Transition.symmetric(e)

    @staticmethod
    def draw() -> Transition:
        var e = Effect()
        e.draw = 0.0
        return Transition.symmetric(e)

    @staticmethod
    def reveal(edge: Edge) -> Transition:
        var e = Effect()
        e.reveal = Optional[Reveal](Reveal(edge, 24.0))
        return Transition.symmetric(e)

    @staticmethod
    def asymmetric(insertion: Transition, removal: Transition) -> Transition:
        var t = insertion
        t.removal = removal.removal
        return t

    def combined(self, other: Transition) -> Transition:
        var t = self
        t.insertion = self.insertion.combined(other.insertion)
        t.removal = self.removal.combined(other.removal)
        return t

    def with_springs(self, springs: SpringPair) -> Transition:
        var t = self
        t.springs = springs
        return t

    def allow_small_scale(self) -> Transition:
        var t = self
        t.insertion.small_scale = True
        t.removal.small_scale = True
        return t

    def hold_layout(self) -> Transition:
        var t = self
        t.pop_layout = False
        return t

    def fade_last(self, fraction: Float32) -> Transition:
        var t = self
        var hi = Float32(1.0) if fraction != fraction else _clamp(fraction, MIN_OPACITY_WINDOW, 1.0)
        t.removal.opacity_window = W2(0.0, hi)
        return t
