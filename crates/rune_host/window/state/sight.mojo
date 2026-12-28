# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/sight.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Whether a shown window can be seen: a set of covers, empty meaning seen.

Deviation: upstream `Sight::Covered(NonZeroU8)` is a bit set that is never empty. Here `Sight` is a
`UInt8` bit set where 0 means `Seen`, which keeps the same states and the same `step` rules.
Upstream's `#[cfg(not(wasm32))]` split is not kept: the port targets native platforms only."""


enum Cover(Copyable, ImplicitlyCopyable, Equatable):
    # What says a shown window can't be seen.
    # System: the system's occlusion notification.
    # Surface: a drawable refused as occluded, before any notification said so.
    # Windows: other windows cover it whole, it is minimised, or on another virtual desktop.

    case System
    case Surface
    case Windows


def cover_bit(cover: Cover) -> UInt8:
    """The bit a cover occupies in a `Sight` set (`Cover as u8` upstream)."""
    if cover == Cover.System:
        return 1
    if cover == Cover.Surface:
        return 2
    return 4


struct Sight(Copyable, ImplicitlyCopyable):
    """A shown window's sight. `bits == 0` is `Seen`; otherwise the set of covers, never empty
    when covered."""

    var bits: UInt8

    def __init__(out self, bits: UInt8 = 0):
        self.bits = bits

    @staticmethod
    def seen() -> Sight:
        return Sight(0)

    def covered(self) -> Bool:
        return self.bits != 0

    def has(self, cover: Cover) -> Bool:
        """Whether `cover` is among what covers it."""
        return (self.bits & cover_bit(cover)) != 0

    def step(self, cover: Cover, on: Bool) -> Sight:
        """`cover` starts (`on`) or stops covering the window. A notification, either way,
        supersedes a refused drawable's guess, which only stood in for one."""
        var bits = self.bits
        if cover != Cover.Surface:
            bits = bits & ~cover_bit(Cover.Surface)
        if on:
            bits = bits | cover_bit(cover)
        else:
            bits = bits & ~cover_bit(cover)
        return Sight(bits)
