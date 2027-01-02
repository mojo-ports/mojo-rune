# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/selection_style.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""How a text field or selectable text paints its selection (`SelectionStyle`) and its insertion
caret geometry (`CaretStyle`).

Deviations: `Duration` is `Float64` seconds (as in `Tx.wakes`); the `Option<Duration>` pulse is
`has_pulse` plus `pulse`. `Option<Color>` ink is a `has_*_ink` flag plus a `Color`."""
from std.math import isfinite
from rune_core.color import Color, parse_hex


struct SelectionStyle(Copyable, ImplicitlyCopyable, Equatable):
    var active: Color
    var has_active_ink: Bool
    var active_ink: Color
    var inactive_: Color
    var has_inactive_ink: Bool
    var inactive_ink: Color

    def __init__(out self, highlight: Color):
        """`SelectionStyle::new`: `highlight` under the selected text, active or not."""
        self.active = highlight
        self.has_active_ink = False
        self.active_ink = Color.TRANSPARENT()
        self.inactive_ = highlight
        self.has_inactive_ink = False
        self.inactive_ink = Color.TRANSPARENT()

    @staticmethod
    def chromium() -> SelectionStyle:
        """Chromium's default selection on Windows and Linux (alpha 0.8, white ink; #323232 ink
        while inactive)."""
        var a = parse_hex("#0041c6cc").or_else(Color.TRANSPARENT())
        var i = parse_hex("#bababacc").or_else(Color.TRANSPARENT())
        var ink = parse_hex("#323232").or_else(Color.TRANSPARENT())
        return SelectionStyle(a).ink(Color.WHITE()).inactive(i, Optional[Color](ink))

    def ink(self, ink: Color) -> SelectionStyle:
        """The selected glyphs take `ink` while the window is active."""
        var s = self
        s.has_active_ink = True
        s.active_ink = ink
        return s

    def inactive(self, highlight: Color, ink: Optional[Color]) -> SelectionStyle:
        """While the window is inactive, `highlight` under the selection and `ink`, if any, on it."""
        var s = self
        s.inactive_ = highlight
        s.has_inactive_ink = Bool(ink)
        if ink:
            s.inactive_ink = ink.value()
        return s

    def pick(self, active: Bool) -> Tuple[Color, Optional[Color]]:
        """The highlight and ink for a window that is `active`."""
        if active:
            return (self.active, Optional[Color](self.active_ink) if self.has_active_ink else Optional[Color](None))
        return (self.inactive_, Optional[Color](self.inactive_ink) if self.has_inactive_ink else Optional[Color](None))

    def __eq__(self, o: SelectionStyle) -> Bool:
        return (
            self.active == o.active
            and self.has_active_ink == o.has_active_ink
            and (not self.has_active_ink or self.active_ink == o.active_ink)
            and self.inactive_ == o.inactive_
            and self.has_inactive_ink == o.has_inactive_ink
            and (not self.has_inactive_ink or self.inactive_ink == o.inactive_ink)
        )


comptime CARET_DEFAULT_WIDTH: Float32 = 1.5
comptime CARET_MIN_WIDTH: Float32 = 0.5
comptime CARET_MAX_WIDTH: Float32 = 64.0
comptime CARET_MAX_INSET: Float32 = 1024.0
comptime CARET_MAX_RADIUS: Float32 = 64.0
comptime CARET_MIN_PULSE: Float64 = 0.1
comptime CARET_MAX_PULSE: Float64 = 120.0


def _clean_nonneg(v: Float32, maxv: Float32) -> Float32:
    if not isfinite(v) or v <= 0.0:
        return 0.0
    return min(v, maxv)


struct CaretStyle(Copyable, ImplicitlyCopyable, Equatable):
    """Per-field insertion caret geometry and animation style. Defaults match the built-in caret."""

    var width: Float32
    var inset: Float32
    var radius: Float32
    var has_pulse: Bool
    var pulse: Float64

    def __init__(out self):
        self.width = CARET_DEFAULT_WIDTH
        self.inset = 0.0
        self.radius = 0.0
        self.has_pulse = False
        self.pulse = 0.0

    def __init__(out self, width: Float32, inset: Float32, radius: Float32, has_pulse: Bool, pulse: Float64):
        self.width = width
        self.inset = inset
        self.radius = radius
        self.has_pulse = has_pulse
        self.pulse = pulse

    def with_width(self, width: Float32) -> CaretStyle:
        return CaretStyle(width, self.inset, self.radius, self.has_pulse, self.pulse)

    def with_inset(self, inset: Float32) -> CaretStyle:
        return CaretStyle(self.width, inset, self.radius, self.has_pulse, self.pulse)

    def with_radius(self, radius: Float32) -> CaretStyle:
        return CaretStyle(self.width, self.inset, radius, self.has_pulse, self.pulse)

    def with_pulse_period(self, period: Float64) -> CaretStyle:
        """`pulse(period)`: smooth cosine opacity pulsing with full-cycle `period` seconds."""
        return CaretStyle(self.width, self.inset, self.radius, True, period)

    def with_pulse(self, period: Optional[Float64]) -> CaretStyle:
        """`with_pulse(Option<Duration>)`: `None` uses standard on/off blinking."""
        if period:
            return CaretStyle(self.width, self.inset, self.radius, True, period.value())
        return CaretStyle(self.width, self.inset, self.radius, False, 0.0)

    def sanitized(self) -> CaretStyle:
        """Clamps non-finite or out-of-range values (width 0.5..=64, inset 0..=1024, radius 0..=64,
        pulse zero -> none else 100 ms..=120 s)."""
        var w = CARET_DEFAULT_WIDTH
        if isfinite(self.width):
            w = min(max(self.width, CARET_MIN_WIDTH), CARET_MAX_WIDTH)
        var inset = _clean_nonneg(self.inset, CARET_MAX_INSET)
        var radius = _clean_nonneg(self.radius, CARET_MAX_RADIUS)
        var has_pulse = False
        var pulse = 0.0
        if self.has_pulse and self.pulse != 0.0:
            has_pulse = True
            pulse = min(max(self.pulse, CARET_MIN_PULSE), CARET_MAX_PULSE)
        return CaretStyle(w, inset, radius, has_pulse, pulse)

    def is_default(self) -> Bool:
        """Whether every field matches the default bit-for-bit."""
        var d = CaretStyle()
        return self.bits() == d.bits()

    def bits(self) -> Tuple[UInt32, UInt32, UInt32, Bool, UInt64]:
        return (
            UInt32(self.width.to_bits()),
            UInt32(self.inset.to_bits()),
            UInt32(self.radius.to_bits()),
            self.has_pulse,
            UInt64(self.pulse.to_bits()) if self.has_pulse else UInt64(0),
        )

    def __eq__(self, o: CaretStyle) -> Bool:
        return (
            self.width == o.width
            and self.inset == o.inset
            and self.radius == o.radius
            and self.has_pulse == o.has_pulse
            and (not self.has_pulse or self.pulse == o.pulse)
        )
