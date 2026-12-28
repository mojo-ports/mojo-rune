# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/mod.rs (HintScratch, moved here)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`HintScratch`: reusable buffers for hinted glyph loading, owned by the caller.

Deviations:
- Rust embeds `HintScratch` in `glyf::GlyphScratch` as the field `hint`. The Mojo `GlyphScratch`
  (glyf.mojo) has no such field, so the hinting entry points take a separate `HintScratch`
  argument next to the `GlyphScratch`.
- Rust `comp_deltas: Vec<(i32, i32)>` is two parallel lists `comp_dx` and `comp_dy`.
- The autohint scratch (`AutoHintScratch`) is held in `auto`; see autohint.mojo.
- `allocated_bytes` (telemetry) is not ported.
"""
from rune_font.hint.zone import Zone
from rune_font.hint.composite import HintComponent
from rune_font.hint.math import Point26
from rune_font.hint.autohint import AutoHintScratch


struct HintScratch(Copyable):
    var out_scaled: List[Point26]
    var out_tags: List[UInt8]
    var out_contours: List[UInt16]
    var stack: List[Int32]
    var cvt: List[Int32]
    var storage: List[Int32]
    var twilight: Zone
    var glyph: Zone
    var components: List[HintComponent]
    var comp_dx: List[Int32]
    var comp_dy: List[Int32]
    var auto: AutoHintScratch

    def __init__(out self):
        self.out_scaled = List[Point26]()
        self.out_tags = List[UInt8]()
        self.out_contours = List[UInt16]()
        self.stack = List[Int32]()
        self.cvt = List[Int32]()
        self.storage = List[Int32]()
        self.twilight = Zone.new()
        self.glyph = Zone.new()
        self.components = List[HintComponent]()
        self.comp_dx = List[Int32]()
        self.comp_dy = List[Int32]()
        self.auto = AutoHintScratch()

    def reset(mut self):
        self.out_scaled.clear()
        self.out_tags.clear()
        self.out_contours.clear()
        self.components.clear()
        self.comp_dx.clear()
        self.comp_dy.clear()
