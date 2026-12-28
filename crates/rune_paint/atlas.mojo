# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/atlas.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Glyph-atlas ABI: coverage modes, outline-store support and residency records.

Deviations from upstream:
- The object-safe traits (`OutlineSurface`, `GlyphAtlas`, `FillDriftSource`) are not ported:
  they are interfaces for implementations in `rune_text` / `rune_render`, which do not exist
  in Mojo yet.
- The process-wide `DUAL` atomic and thread-local override are replaced by the explicit
  `DualSourceState` value (no globals or thread-locals in this port); `RUNE_FILL_RECORD`
  debugging is not ported.
"""
from std.math import inf

comptime ATLAS_SIZE: UInt32 = 2048
comptime COVERAGE_LCD_RGB: UInt32 = 3
comptime COVERAGE_LCD_BGR: UInt32 = 5
comptime OUTLINE_WIDTH: UInt32 = 1024
comptime OUTLINE_MIN_ROWS: UInt32 = 4


struct DualSourceState(Copyable, ImplicitlyCopyable):
    """Dual-source blending state: 0 unknown (`None`), 1 supported, 2 refused."""

    var raw: UInt8

    def __init__(out self):
        self.raw = 0

    def note(mut self, yes: Bool):
        self.raw = 1 if yes else 2

    def state(self, override: Optional[Bool]) -> Optional[Bool]:
        """Effective state: a thread override (if given) wins over the noted state."""
        if override:
            return override.value()
        if self.raw == 1:
            return Optional[Bool](True)
        if self.raw == 2:
            return Optional[Bool](False)
        return None


@fieldwise_init
struct Fill(Copyable, ImplicitlyCopyable, Equatable):
    """One mask the renderer fills: outline record and hint, scale (px per font unit), dilation
    radius (px), pen relative to the mask's top-left texel (px, y down) and coverage mode."""

    var record: UInt32
    var hint: UInt32
    var scale: Float32
    var radius: Float32
    var pen: SIMD[DType.float32, 2]
    var coverage: UInt32

    def is_lcd(self) -> Bool:
        return self.coverage == COVERAGE_LCD_RGB or self.coverage == COVERAGE_LCD_BGR

    def is_lcd_bgr(self) -> Bool:
        return self.coverage == COVERAGE_LCD_BGR


@fieldwise_init
struct QueuedFill(Copyable, ImplicitlyCopyable):
    """One fill for the renderer: texels `[x, y, w, h]` (border excluded) and its outline."""

    var rect: SIMD[DType.uint32, 4]
    var fill: Fill


@fieldwise_init
struct AtlasCpuResidency(Copyable, ImplicitlyCopyable, Equatable):
    """CPU heap residency snapshot for glyph mask pages and the outline store."""

    var allocated_bytes: UInt64
    var used_bytes: UInt64
    var pinned_bytes: UInt64
    var evictable_bytes: UInt64
    var allocations: UInt32

    @staticmethod
    def empty() -> AtlasCpuResidency:
        return AtlasCpuResidency(0, 0, 0, 0, 0)


enum OutlineBacking(Copyable, ImplicitlyCopyable, Equatable):
    """Where an outline store's texels live after GPU upload."""

    case Cpu
    case Gpu


enum OutlineSupport(Copyable, ImplicitlyCopyable, Equatable):
    """What the renderer can do with outlines."""

    case Untried
    case MasksOnly
    case Drawn
    case Unavailable

    def draws_outlines(self) -> Bool:
        """Moving text may emit per-pixel outline primitives (shader built, or untried)."""
        return self == OutlineSupport.Untried or self == OutlineSupport.Drawn

    def queues_fills(self) -> Bool:
        """Resting outline glyphs queue fills for a batch mask filler."""
        return self == OutlineSupport.MasksOnly or self == OutlineSupport.Drawn
