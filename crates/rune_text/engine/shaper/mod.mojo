# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared shaper hints and engine-owned shaping state."""


@fieldwise_init
struct AsciiFontHint(Copyable, Equatable, ImplicitlyCopyable):
    """Explicit primary-face identity used to skip repeated ASCII font matching."""

    var blob_id: UInt64
    var index: UInt32

    def __eq__(self, other: AsciiFontHint) -> Bool:
        return self.blob_id == other.blob_id and self.index == other.index
