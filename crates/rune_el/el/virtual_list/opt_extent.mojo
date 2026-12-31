# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/virtual_list/opt_extent.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""4-byte NaN-boxed optional row extent (`OptExtent`) for `VirtualList`.

`NaN` encodes `None`; any finite `Float32` encodes `Some(v)`. Non-finite inputs map to `NONE`,
which keeps the finite-extent contract of `VirtualList`.

Deviations from the Rust module:
- Rust `From`/`Into` and `Debug` impls become `from_option`/`to_option` methods only.
- The Rust compile-time size assertion is a `size_of` check in the test file.
"""

from std.math import isfinite, nan


struct OptExtent(Copyable, Defaultable, Equatable, ImplicitlyCopyable, Movable):
    """Packed `Optional[Float32]`; `NaN` is the `None` sentinel."""

    var raw: Float32

    @always_inline
    def __init__(out self):
        self.raw = nan[DType.float32]()

    @always_inline
    def __init__(out self, raw: Float32):
        self.raw = raw

    @staticmethod
    @always_inline
    def none() -> OptExtent:
        """Sentinel encoding `None`."""
        return OptExtent()

    @staticmethod
    @always_inline
    def from_option(opt: Optional[Float32]) -> OptExtent:
        """Packs an optional extent; `None` and non-finite values map to `NONE`."""
        if opt:
            var v = opt.value()
            if isfinite(v):
                return OptExtent(v)
        return OptExtent()

    @always_inline
    def is_some(self) -> Bool:
        """True when an extent is present (not `NaN`)."""
        return not (self.raw != self.raw)

    @always_inline
    def is_none(self) -> Bool:
        """True when no extent is stored (`NaN`)."""
        return self.raw != self.raw

    @always_inline
    def to_option(self) -> Optional[Float32]:
        """Unpacks back to an optional extent."""
        if self.is_none():
            return None
        return Optional[Float32](self.raw)

    @always_inline
    def __eq__(self, other: OptExtent) -> Bool:
        """Equal when both are `None`, or both hold the same value."""
        if self.is_none() or other.is_none():
            return self.is_none() and other.is_none()
        return self.raw == other.raw
