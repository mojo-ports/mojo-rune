# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/tx/commit.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# What a change does with motion: `Commit` (from `Tx.instant`, `Tx.animated`, `Tx.settle`) and the
# `MotionSource` its layout moves on.
#
# Deviation: the Rust enums become structs holding a small tag. Rust `Debug` becomes `trace_name`.
"""`Commit` and `MotionSource`: how a `Tx` change animates or snaps its layout."""

from rune_motion.curve import Anim, Curve
from rune_motion.spring import Spring


struct Commit(Copyable, ImplicitlyCopyable, Equatable, Defaultable):
    """What a change does with motion. The last `instant`/`animated`/`settle` call in a handler wins.

    Tags: 0 Animate (default), 1 Unprompted, 2 Instant, 3 Settle, 4 SettleKeepScroll,
    5 SettleAnimated.
    """

    var tag: UInt8

    comptime ANIMATE: UInt8 = 0
    comptime UNPROMPTED: UInt8 = 1
    comptime INSTANT: UInt8 = 2
    comptime SETTLE: UInt8 = 3
    comptime SETTLE_KEEP_SCROLL: UInt8 = 4
    comptime SETTLE_ANIMATED: UInt8 = 5

    def __init__(out self):
        self.tag = Self.ANIMATE

    def __init__(out self, tag: UInt8):
        self.tag = tag

    def __eq__(self, other: Commit) -> Bool:
        return self.tag == other.tag

    def trace_name(self, unprompted: Bool) -> String:
        if self.tag == Self.UNPROMPTED or (self.tag == Self.ANIMATE and unprompted):
            return "unprompted"
        if self.tag == Self.ANIMATE:
            return "animate"
        if self.tag == Self.INSTANT:
            return "instant"
        if self.tag == Self.SETTLE:
            return "settle"
        if self.tag == Self.SETTLE_KEEP_SCROLL:
            return "settle-keep-scroll"
        return "settle-animated"

    def without_input(self) -> Commit:
        if self.tag == Self.ANIMATE:
            return Commit(Self.UNPROMPTED)
        return self.instant()

    @staticmethod
    def new(snaps: Bool, lands: Bool) -> Commit:
        """The two facts (snap, land) as one intent."""
        if not snaps and not lands:
            return Commit(Self.ANIMATE)
        if snaps and not lands:
            return Commit(Self.INSTANT)
        if snaps and lands:
            return Commit(Self.SETTLE)
        return Commit(Self.SETTLE_ANIMATED)

    def snaps(self) -> Bool:
        """This change's own layout applies at once instead of moving on its spring."""
        return (
            self.tag == Self.UNPROMPTED
            or self.tag == Self.INSTANT
            or self.tag == Self.SETTLE
            or self.tag == Self.SETTLE_KEEP_SCROLL
        )

    def lands(self) -> Bool:
        """This change lands every running track: growth, reveals and motion."""
        return (
            self.tag == Self.SETTLE
            or self.tag == Self.SETTLE_KEEP_SCROLL
            or self.tag == Self.SETTLE_ANIMATED
        )

    def pins_bottom(self) -> Bool:
        """This change also re-pins stick-to-bottom viewports to their end."""
        return self.tag == Self.SETTLE or self.tag == Self.SETTLE_ANIMATED

    def snap(self, snaps: Bool) -> Commit:
        """Set or clear the snap, keeping whether running tracks land."""
        if self.tag == Self.SETTLE_KEEP_SCROLL and snaps:
            return Commit(Self.SETTLE_KEEP_SCROLL)
        return Commit.new(snaps, self.lands())

    def instant(self) -> Commit:
        """`Tx.instant`: this change applies at once."""
        return self.snap(True)

    def animated(self) -> Commit:
        """`Tx.animated`: this change animates; running tracks still land if asked to."""
        return self.snap(False)

    def merge(self, one: Commit) -> Commit:
        """Two handlers' asks for one commit."""
        var snaps = self.snaps() or one.snaps()
        var lands = self.lands() or one.lands()
        var pins = self.pins_bottom() or one.pins_bottom()
        if not snaps and not lands:
            return Commit(Self.ANIMATE)
        if snaps and not lands:
            return Commit(Self.INSTANT)
        if snaps and lands:
            if pins:
                return Commit(Self.SETTLE)
            return Commit(Self.SETTLE_KEEP_SCROLL)
        return Commit(Self.SETTLE_ANIMATED)


struct MotionSource(Copyable):
    """The motion a change's layout moves on: a spring (`Tx.motion`) or a curve (`Tx.motion_curve`).

    For a curve, `spring` is the zero-bounce stand-in of its duration for what only takes a
    spring (matched flights). `is_curve` selects the variant.
    """

    var is_curve: Bool
    var spring: Spring
    var anim: Anim

    def __init__(out self, spring: Spring):
        self.is_curve = False
        self.spring = spring
        self.anim = Anim.from_spring(spring)

    def __init__(out self, var anim: Anim, spring: Spring):
        self.is_curve = True
        self.spring = spring
        self.anim = anim^

    @staticmethod
    def curve(var anim: Anim) -> MotionSource:
        """`Tx.motion_curve`'s source: the curve, and its stand-in spring."""
        var spring: Spring
        match anim.curve:
            case Curve.Spring(s):
                spring = s
            case _:
                spring = Spring(max(anim.curve.logical_duration(), 0.01), 0.0)
        return MotionSource(anim^, spring)

    def get_spring(self) -> Spring:
        """The spring this change's layout moves on."""
        return self.spring

    def get_anim(self) -> Anim:
        """The curve this change's layout moves on, for what draws progress rather than a spring."""
        if self.is_curve:
            return self.anim.copy()
        return Anim.from_spring(self.spring)
