# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Generation-fenced dynamic icon cache handle."""
from std.hash import Hashable, Hasher


struct DynamicIconId(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    var _slot: UInt32
    var _generation: UInt64

    def __init__(out self, slot: UInt32, generation: UInt64):
        self._slot = slot
        self._generation = generation

    @staticmethod
    def from_raw(slot: UInt32, generation: UInt64) -> Optional[DynamicIconId]:
        if generation == 0:
            return None
        return Optional(DynamicIconId(slot, generation))

    def slot(self) -> UInt32:
        return self._slot

    def generation(self) -> UInt64:
        return self._generation

    def __eq__(self, other: Self) -> Bool:
        return self._slot == other._slot and self._generation == other._generation

    def __hash__[H: Hasher](self, mut hasher: H):
        self._slot.__hash__(hasher)
        self._generation.__hash__(hasher)
