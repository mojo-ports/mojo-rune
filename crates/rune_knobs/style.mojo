# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/style.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The panel's colours. `Style.dark()` is the knobs library's main look."""
from rune_core.color import Color, parse_hex


def _h(s: StaticString, fallback: Color) -> Color:
    """`s` as an sRGB colour, or `fallback` if it does not parse (as `unwrap_or` in Rust)."""
    var c = parse_hex(String(s))
    if c:
        return c.value()
    return fallback


@fieldwise_init
struct Style(Copyable, ImplicitlyCopyable):
    var bg: Color
    """Wells: the preset tray, group picker and choice triggers."""
    var inset: Color
    """The selected chip or active trigger."""
    var raised: Color
    var fg: Color
    """Labels and readouts."""
    var fg2: Color
    """Secondary labels, icons, hints."""
    var fg3: Color
    """A card of rows."""
    var fill: Color
    var fill_hover: Color
    var fill_selected: Color
    """A slider's fill at rest, hovered and dragged."""
    var slider: Color
    var slider_hover: Color
    var slider_active: Color
    var handle: Color
    var border: Color
    """The hairline between rows, over their fills."""
    var rule: Color
    """The panel's top edge highlight."""
    var rim: Color
    var shadow: Color
    """The outline around a region."""
    var outline: Color

    @staticmethod
    def dark() -> Style:
        """Opaque colours worked out as the browser composites the knobs theme (sRGB), so they
        read the same in Rune's linear blending."""
        return Style(
            _h("#1d1d1f", Color.BLACK()),
            _h("#161618", Color.BLACK()),
            _h("#3c3c3e", Color.BLACK()),
            _h("#fafafa", Color.BLACK()),
            _h("#c4c4c6", Color.BLACK()),
            _h("#8a8a8d", Color.BLACK()),
            _h("#29292b", Color.BLACK()),
            _h("#313134", Color.BLACK()),
            _h("#38383b", Color.BLACK()),
            _h("#5a5a5c", Color.BLACK()),
            _h("#626264", Color.BLACK()),
            _h("#6e6e70", Color.BLACK()),
            _h("#ffffff", Color.BLACK()),
            _h("#2c2c2e", Color.BLACK()),
            Color.WHITE().alpha(0.025),
            _h("#3a3a3c", Color.BLACK()),
            Color.BLACK().alpha(0.45),
            Color.WHITE().alpha(0.55),
        )

    @staticmethod
    def light() -> Style:
        """The light look: white card, dark text, monochrome grey fills."""
        return Style(
            _h("#ffffff", Color.WHITE()),
            _h("#ebebee", Color.WHITE()),
            _h("#ffffff", Color.WHITE()),
            _h("#1d1d1f", Color.WHITE()),
            _h("#4a4a4d", Color.WHITE()),
            _h("#86868b", Color.WHITE()),
            _h("#f4f4f6", Color.WHITE()),
            _h("#e2e2e6", Color.WHITE()),
            _h("#d9d9de", Color.WHITE()),
            _h("#dcdce0", Color.WHITE()),
            _h("#d2d2d7", Color.WHITE()),
            _h("#c6c6cc", Color.WHITE()),
            _h("#1d1d1f", Color.WHITE()),
            _h("#dedee3", Color.WHITE()),
            Color.BLACK().alpha(0.05),
            _h("#e5e5ea", Color.WHITE()),
            Color.BLACK().alpha(0.16),
            Color.BLACK().alpha(0.45),
        )

    @staticmethod
    def default() -> Style:
        return Style.dark()
