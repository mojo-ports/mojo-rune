# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/layout_watch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""What moved a scroll viewport's offset in a frame (`ScrollSource`), part 89.20.

Not ported yet: `ScrollPos` (it needs `Direction` and the layout-watch handler types) and the
`IntersectionSpec` / `IntersectionEntry` types, which store `Rc<dyn Fn>` handlers.
"""


enum ScrollSource(Copyable, ImplicitlyCopyable, Equatable):
    """Cause of a scroll offset change. When more than one cause moves a viewport in the same
    frame, the highest-priority source wins: Direct > Momentum > EdgeReturn > Programmatic > None.
    """

    case NoScroll
    """No scroll motion occurred this frame (`ScrollSource::None`, the default)."""
    case Direct
    """Direct user input: touch drag, wheel or trackpad scroll, wheel notch ease, scroll keys,
    middle-click autoscroll, selection edge-scroll, or scroll-bar drag."""
    case Momentum
    """Post-release momentum coasting inside `[0, max]`, including trackpad momentum phases and
    touch or programmatic flings."""
    case EdgeReturn
    """Elastic rubber-band spring returning from overscroll to the nearest boundary after a touch
    release."""
    case Programmatic
    """App- or layout-driven motion: `Tx::scroll_*` requests, `stick_bottom` following content
    growth, scroll anchor compensation, and caret follow."""

    def rank(self) -> Int:
        """Priority rank: higher wins when two sources move the same viewport in one frame."""
        if self == ScrollSource.Direct:
            return 4
        if self == ScrollSource.Momentum:
            return 3
        if self == ScrollSource.EdgeReturn:
            return 2
        if self == ScrollSource.Programmatic:
            return 1
        return 0

    def stronger(self, other: Self) -> ScrollSource:
        """The higher-priority of the two sources (`self` on a tie)."""
        if other.rank() > self.rank():
            return other
        return self
