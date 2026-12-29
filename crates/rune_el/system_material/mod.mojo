# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/system_material/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""System material identity and the per-window native material limits.

The Rust module re-exports `params`; here `params.mojo` imports `SystemMaterial` from this file
instead, so this file does not import `params` (that would be an import cycle).
"""


@fieldwise_init
struct SystemMaterial(Copyable, ImplicitlyCopyable, Equatable):
    """A backdrop material the system composites behind a window (`SystemMaterial` enum)."""

    var code: Int

    def __eq__(self, o: Self) -> Bool:
        return self.code == o.code

    def __ne__(self, o: Self) -> Bool:
        return self.code != o.code

    @staticmethod
    def glass() -> SystemMaterial:
        """Liquid Glass on macOS 26 and later; the popover material on earlier macOS."""
        return SystemMaterial(0)

    @staticmethod
    def popover() -> SystemMaterial:
        """The popover vibrancy material (`NSVisualEffectView`, `.popover`)."""
        return SystemMaterial(1)

    @staticmethod
    def sidebar() -> SystemMaterial:
        """The sidebar vibrancy material (`NSVisualEffectView`, `.sidebar`)."""
        return SystemMaterial(2)

    @staticmethod
    def backdrop() -> SystemMaterial:
        """Tunable behind-window blur (`CABackdropLayer` + `CAFilter` on macOS)."""
        return SystemMaterial(3)


comptime MAX_NATIVE_MATERIALS = 4
"""Default native material views per window."""

comptime MAX_NATIVE_MATERIALS_CAP = 64
"""Hard upper bound on per-window native material views."""
