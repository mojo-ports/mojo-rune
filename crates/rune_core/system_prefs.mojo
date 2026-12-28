# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/system_prefs.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure-data system preference types and helpers: accent and focus/selection colours, system
contrast colours, scroll-bar preference, double-click interval and shortcut inhibition status.

Deviations: Rust `Default` impls are `default_*` functions; `Option<ScrollBars>` is
`Optional[ScrollBars]`; the `#[cfg(target_os = "ios")]` arm is not ported (macOS build).
"""
from rune_core.color import Color


comptime DEFAULT_DOUBLE_CLICK_SECS: Float64 = 0.5
comptime MIN_DOUBLE_CLICK_SECS: Float64 = 0.05
comptime MAX_DOUBLE_CLICK_SECS: Float64 = 5.0


def sanitize_double_click_interval(secs: Float64) -> Float64:
    """Finite values in `0.05..=5.0` s pass through; NaN, infinite, or out-of-range values fall
    back to `0.5` s."""
    if secs == secs and secs - secs == 0.0 and secs >= MIN_DOUBLE_CLICK_SECS and secs <= MAX_DOUBLE_CLICK_SECS:
        return secs
    return DEFAULT_DOUBLE_CLICK_SECS


def _half(c: Color) -> Color:
    return Color(c.r, c.g, c.b, c.a * 0.5)


def _selection_tint(c: Color) -> Color:
    return Color(c.r, c.g, c.b, c.a * 0.3)


@fieldwise_init
struct SystemAccent(Copyable, ImplicitlyCopyable, Equatable):
    """The accent, focus ring and text selection colours, each for light (index 0) and dark
    (index 1). Focus is 50% and selection 30% alpha of the accent when built with `new`."""

    var accent_light: Color
    var accent_dark: Color
    var focus_light: Color
    var focus_dark: Color
    var selection_light: Color
    var selection_dark: Color

    def __eq__(self, o: SystemAccent) -> Bool:
        return (
            self.accent_light == o.accent_light
            and self.accent_dark == o.accent_dark
            and self.focus_light == o.focus_light
            and self.focus_dark == o.focus_dark
            and self.selection_light == o.selection_light
            and self.selection_dark == o.selection_dark
        )

    def with_focus(self, light: Color, dark: Color) -> SystemAccent:
        """The same accent with focus rings in these colours."""
        return SystemAccent(
            self.accent_light, self.accent_dark, light, dark, self.selection_light, self.selection_dark
        )

    def with_selection(self, light: Color, dark: Color) -> SystemAccent:
        """The same accent with text selection highlights in these colours."""
        return SystemAccent(self.accent_light, self.accent_dark, self.focus_light, self.focus_dark, light, dark)

    def accent(self, dark: Bool) -> Color:
        return self.accent_dark if dark else self.accent_light

    def focus(self, dark: Bool) -> Color:
        return self.focus_dark if dark else self.focus_light

    def selection(self, dark: Bool) -> Color:
        return self.selection_dark if dark else self.selection_light


def system_accent_new(light: Color, dark: Color) -> SystemAccent:
    """An accent in light and dark, with focus rings at 50% alpha and selection at 30%."""
    return SystemAccent(
        light, dark, _half(light), _half(dark), _selection_tint(light), _selection_tint(dark)
    )


def system_accent_default() -> SystemAccent:
    """macOS's default blue (`#007AFF` light, `#0A84FF` dark), focus at 50%, selection at 30%."""
    return system_accent_new(
        Color(0.0, 0.194618, 1.0, 1.0),
        Color(0.003035, 0.23074, 1.0, 1.0),
    )


@fieldwise_init
struct SystemContrast(Copyable, ImplicitlyCopyable, Equatable):
    """The colours a system contrast theme asks every app to paint with, in linear sRGB."""

    var window: Color
    var text: Color
    var highlight: Color
    var highlight_text: Color
    var disabled: Color
    var button: Color
    var button_text: Color
    var link: Color


enum ScrollBars(Copyable, ImplicitlyCopyable, Equatable):
    """The system's "Show scroll bars" preference."""

    case Automatic
    case WhenScrolling
    case Always

    def is_overlay(self, scroller_overlay: Bool) -> Bool:
        """Whether scroll bars overlay and fade out at rest, given whether the pointing device
        prefers overlay scrollers."""
        match self:
            case ScrollBars.Automatic:
                return scroller_overlay
            case ScrollBars.WhenScrolling:
                return True
            case ScrollBars.Always:
                return False


def scroll_bars_default() -> ScrollBars:
    """`ScrollBars::default()`: WhenScrolling."""
    return ScrollBars.WhenScrolling


@fieldwise_init
struct SystemScrollBars(Copyable, ImplicitlyCopyable, Equatable):
    var bars: ScrollBars
    var scroller_overlay: Bool
    var jump_to_click: Bool

    def __eq__(self, o: SystemScrollBars) -> Bool:
        return (
            self.bars == o.bars
            and self.scroller_overlay == o.scroller_overlay
            and self.jump_to_click == o.jump_to_click
        )

    def is_overlay(self) -> Bool:
        return self.bars.is_overlay(self.scroller_overlay)

    def with_override(self, bars: Optional[ScrollBars]) -> SystemScrollBars:
        if bars:
            return SystemScrollBars(bars.value(), self.scroller_overlay, self.jump_to_click)
        return self


def system_scroll_bars_default() -> SystemScrollBars:
    """`SystemScrollBars::DEFAULT`: WhenScrolling, overlay, no jump-to-click."""
    return SystemScrollBars(ScrollBars.WhenScrolling, True, False)


enum ShortcutsInhibitStatus(Copyable, ImplicitlyCopyable, Equatable):
    """Live platform status of per-window system shortcut inhibition."""

    case Inactive
    case Active
    case PermissionRequired
    case Unsupported

    def index(self) -> Int:
        """Declaration order: Inactive 0, Active 1, PermissionRequired 2, Unsupported 3."""
        match self:
            case ShortcutsInhibitStatus.Inactive:
                return 0
            case ShortcutsInhibitStatus.Active:
                return 1
            case ShortcutsInhibitStatus.PermissionRequired:
                return 2
            case ShortcutsInhibitStatus.Unsupported:
                return 3


def shortcuts_inhibit_status_default() -> ShortcutsInhibitStatus:
    """`ShortcutsInhibitStatus::default()`: Inactive."""
    return ShortcutsInhibitStatus.Inactive
