# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared shaper hints and engine-owned shaping state."""


@fieldwise_init
struct AsciiFontHint(Copyable, Equatable, ImplicitlyCopyable):
    """Explicit primary-face identity used to skip repeated ASCII font matching.
    """

    var blob_id: UInt64
    var index: UInt32

    def __eq__(self, other: AsciiFontHint) -> Bool:
        return self.blob_id == other.blob_id and self.index == other.index


struct Shaper(Movable):
    """Per-engine ASCII hints and counters used by the run shaping paths."""

    var ascii_fast_path: Bool
    var ascii_font_hint: Optional[AsciiFontHint]
    var ascii_hits: UInt64

    def __init__(out self):
        self.ascii_fast_path = True
        self.ascii_font_hint = None
        self.ascii_hits = 0

    @staticmethod
    def new() -> Shaper:
        return Shaper()

    def clear_caches(mut self):
        self.ascii_font_hint = None

    def record_ascii_hit(mut self):
        self.ascii_hits += 1
