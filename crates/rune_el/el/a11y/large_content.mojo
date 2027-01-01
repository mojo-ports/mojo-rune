# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/a11y/large_content.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# iOS Large Content Viewer metadata (`LargeContentSpec`) for fixed-height bar and toolbar controls.
#
# Deviation: the icon is kept as `has_icon`, not as an `IconSource`. `IconSource` is not ported in
# Mojo yet (rune_text_types has only the icon value types). `is_empty` and the `icon().is_some()`
# checks keep upstream meaning; the icon payload is not carried. Not ported: the `El`
# `large_content*` builder methods (they are `El` methods that need `ElRare` storage).
"""`LargeContentSpec`: HUD title and icon-presence metadata for the iOS Large Content Viewer."""


struct LargeContentSpec(Copyable, ImplicitlyCopyable, Equatable):
    """Title and icon-presence for the Large Content Viewer HUD.

    An empty title is stored as None (upstream normalizes `""` to `None`).
    """

    var title: Optional[String]
    var has_icon: Bool

    def __init__(out self, title: String, has_icon: Bool):
        self.has_icon = has_icon
        if title == "":
            self.title = None
        else:
            self.title = Optional[String](title)

    @staticmethod
    def from_static(title: StaticString, has_icon: Bool) -> Self:
        return Self(String(title), has_icon)

    def title_text(self) -> Optional[String]:
        """The HUD title text, or None when empty or unset."""
        return self.title

    def icon_present(self) -> Bool:
        """True when an icon is attached (the icon payload itself is not ported)."""
        return self.has_icon

    def is_empty(self) -> Bool:
        """True when neither a title nor an icon is set."""
        return self.title is None and not self.has_icon

    def __eq__(self, other: Self) -> Bool:
        if self.has_icon != other.has_icon:
            return False
        if self.title is None or other.title is None:
            return self.title is None and other.title is None
        return self.title.value() == other.title.value()

    def __ne__(self, other: Self) -> Bool:
        return not (self == other)
