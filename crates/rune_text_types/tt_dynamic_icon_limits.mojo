# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Entry, byte-budget, and shrink-capacity limits for a dynamic icon cache."""


@fieldwise_init
struct DynamicIconLimits(Copyable, ImplicitlyCopyable, Equatable):
    var max_entries: UInt
    var max_bytes: UInt
    var shrink_min_capacity: UInt

    comptime DEFAULT_MAX_ENTRIES: UInt = 512
    comptime DEFAULT_MAX_BYTES: UInt = 4 * 1024 * 1024
    comptime DEFAULT_SHRINK_MIN_CAPACITY: UInt = 32

    @staticmethod
    def default() -> DynamicIconLimits:
        return DynamicIconLimits(512, 4 * 1024 * 1024, 32)

    def __eq__(self, other: Self) -> Bool:
        return (
            self.max_entries == other.max_entries
            and self.max_bytes == other.max_bytes
            and self.shrink_min_capacity == other.shrink_min_capacity
        )
