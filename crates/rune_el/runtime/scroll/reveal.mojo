# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime/scroll/reveal.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""One `Tx::scroll_into_view`, `Tx::scroll_center` or `Tx::scroll_center_highlight_*` request
(`ScrollReveal`)."""


def _opt_str_eq(a: Optional[String], b: Optional[String]) -> Bool:
    if a.__bool__() != b.__bool__():
        return False
    if not a.__bool__():
        return True
    return a.value() == b.value()


struct ScrollReveal(Copyable, Equatable, Movable):
    var scope: Optional[String]
    var key: String
    var highlight: Optional[String]
    """Optional `TextHighlight` key resolved anywhere inside `key`'s subtree."""
    var center: Bool
    """Centre the target vertically rather than scroll it just into view."""
    var unless_visible: Bool
    """Skip vertical scrolling when the target is already fully visible inside the viewport."""
    var animated: Bool
    """Glide there on the scroll spring rather than jump."""

    def __init__(
        out self,
        var scope: Optional[String],
        var key: String,
        var highlight: Optional[String],
        center: Bool,
        unless_visible: Bool,
        animated: Bool,
    ):
        self.scope = scope^
        self.key = key^
        self.highlight = highlight^
        self.center = center
        self.unless_visible = unless_visible
        self.animated = animated

    @staticmethod
    def new_into_view(var scope: Optional[String], var key: String) -> ScrollReveal:
        return ScrollReveal(scope^, key^, Optional[String](None), False, False, False)

    @staticmethod
    def new_center(var scope: Optional[String], var key: String, animated: Bool) -> ScrollReveal:
        return ScrollReveal(scope^, key^, Optional[String](None), True, False, animated)

    @staticmethod
    def new_center_unless_visible(
        var scope: Optional[String], var key: String, animated: Bool
    ) -> ScrollReveal:
        return ScrollReveal(scope^, key^, Optional[String](None), True, True, animated)

    @staticmethod
    def new_center_highlight(
        var scope: Optional[String], var row: String, var highlight: String, animated: Bool
    ) -> ScrollReveal:
        return ScrollReveal(scope^, row^, Optional[String](highlight^), True, False, animated)

    @staticmethod
    def new_center_highlight_unless_visible(
        var scope: Optional[String], var row: String, var highlight: String, animated: Bool
    ) -> ScrollReveal:
        return ScrollReveal(scope^, row^, Optional[String](highlight^), True, True, animated)

    def __eq__(self, other: Self) -> Bool:
        return (
            _opt_str_eq(self.scope, other.scope)
            and self.key == other.key
            and _opt_str_eq(self.highlight, other.highlight)
            and self.center == other.center
            and self.unless_visible == other.unless_visible
            and self.animated == other.animated
        )

    def __ne__(self, other: Self) -> Bool:
        return not self.__eq__(other)
