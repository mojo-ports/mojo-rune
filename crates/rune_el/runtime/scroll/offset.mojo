# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime/scroll/offset.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Scroll key anchor kinds (`ScrollKeyAnchor`) and the viewport move request (`ScrollRequest`) of
part 89.20.

`ScrollRequest` stores `Rc`-free data only: the key, optional axis targets, an optional glide
spring and the source. Its upstream `Clone, Debug` derives are not reproduced.
"""

from rune_motion.spring import Spring
from rune_el.el.layout_watch import ScrollSource


enum ScrollKeyAnchor(Copyable, ImplicitlyCopyable, Equatable):
    """How a keyed scroll request anchors its target within the viewport."""

    case NoAnchor
    """`ScrollKeyAnchor::None`."""
    case Top
    """Place the target's top `y` points below the vertical viewport's top (`Tx::scroll_key_to`)."""
    case Anchor
    """Restore a captured scroll anchor (`Tx::scroll_to_anchor`)."""
    case CenterSnapped
    """Place the target's vertical midpoint `y` points below the viewport's top, snapped to device
    pixels (`Tx::scroll_key_center_at`)."""


struct ScrollRequest(Copyable, Movable):
    """A request to move a viewport to an offset on one axis or both (`ScrollRequest`)."""

    var key: String
    var x: Optional[Float64]
    var y: Optional[Float64]
    var relative: Bool
    """When true, `x`/`y` are signed deltas applied from each axis's current target."""
    var glide: Optional[Spring]
    """The spring it glides on, or `None` to jump."""
    var anchor: ScrollKeyAnchor
    var source: ScrollSource
    var hand: Bool
    """True for hand-driven glides: releases hover hold, cancels a held press in the viewport, and
    reports `ScrollSource::Direct`."""
    var pre_jump: Bool
    """Whether distant offset glides clamp the starting offset to within `GLIDE_REACH` viewports
    of the target first (`True` by default)."""

    def __init__(
        out self,
        var key: String,
        x: Optional[Float64],
        y: Optional[Float64],
        relative: Bool,
        anchor: ScrollKeyAnchor,
        source: ScrollSource,
        hand: Bool,
        pre_jump: Bool,
    ):
        self.key = key^
        self.x = x
        self.y = y
        self.relative = relative
        self.glide = Optional[Spring](None)
        self.anchor = anchor
        self.source = source
        self.hand = hand
        self.pre_jump = pre_jump

    @staticmethod
    def to(var key: String, x: Optional[Float64], y: Optional[Float64]) -> ScrollRequest:
        """Move the viewport keyed `key` to `(x, y)` points in, at once and from an app."""
        return ScrollRequest(
            key^, x, y, False, ScrollKeyAnchor.NoAnchor, ScrollSource.Programmatic, False, True
        )

    @staticmethod
    def by(var key: String, dx: Optional[Float64], dy: Optional[Float64]) -> ScrollRequest:
        """A relative instant scroll by `(dx, dy)` points from each axis's current target."""
        return ScrollRequest(
            key^, dx, dy, True, ScrollKeyAnchor.NoAnchor, ScrollSource.Programmatic, False, True
        )

    @staticmethod
    def anchored(var key: String, at: Float64, anchor: ScrollKeyAnchor) -> ScrollRequest:
        """Place an element `at` points below the viewport's top rather than move to an offset."""
        return ScrollRequest(
            key^, None, Optional[Float64](at), False, anchor, ScrollSource.Programmatic, False, True
        )

    def with_glide(var self, spring: Spring) -> Self:
        """The same request gliding on `spring` instead of jumping."""
        self.glide = Optional[Spring](spring)
        return self^

    def with_pre_jump(var self, on: Bool) -> Self:
        """Whether distant offset glides first cut to within `GLIDE_REACH` viewports."""
        self.pre_jump = on
        return self^

    def with_source(var self, source: ScrollSource) -> Self:
        """The same request reported as `source`."""
        self.source = source
        return self^

    def by_hand(var self) -> Self:
        """A hand-driven request: releases the hover hold and cancels a held press, as the wheel
        does."""
        self.hand = True
        return self^
