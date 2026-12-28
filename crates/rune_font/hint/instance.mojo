# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/mod.rs (HintInstance, moved here)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`HintInstance`: cached per-size TrueType hinting state (after `fpgm` and `prep`).

Deviations:
- Rust `HintInstance::new` / `from_program` construct the instance and need the interpreter;
  they live in mod.mojo (no import cycles). This file holds the struct and its accessors.
- Rust `tables: Option<glyph::HintTables>` (a validated-range cache for reuse across glyphs) is
  not ported: every glyph loads through the uncached path, which Rust also takes when the cache
  does not match. Output is the same; only speed differs.
- Rust `FuncDef`/`Point26`/`Zone` vectors become Mojo `List`s; `coords` is `List[Int16]` (raw 2.14).
- `effective_mode` reads `retained.mode` (Rust: the tt-hinting branch).
"""
from rune_font.hint.zone import FuncDef
from rune_font.hint.math import Point26
from rune_font.hint.state import RetainedState, retained_default
from rune_font.hint.mode import *
from rune_font.hint.autohint import AutoHintMetrics


struct HintInstance(Copyable):
    var fdefs: List[FuncDef]
    var idefs: List[FuncDef]
    var cvt: List[Int32]
    var storage: List[Int32]
    var twilight_orig: List[Point26]
    var twilight_cur: List[Point26]
    var twilight_tags: List[UInt8]
    var retained: RetainedState
    var max_stack: Int
    var axis_count: UInt16
    var units_per_em: UInt16
    var ppem: Float32
    var coords: List[Int16]
    var has_glyf: Bool
    var requested_mode: Int
    var autohint: Optional[AutoHintMetrics]

    def __init__(out self):
        self.fdefs = List[FuncDef]()
        self.idefs = List[FuncDef]()
        self.cvt = List[Int32]()
        self.storage = List[Int32]()
        self.twilight_orig = List[Point26]()
        self.twilight_cur = List[Point26]()
        self.twilight_tags = List[UInt8]()
        self.retained = retained_default()
        self.max_stack = 0
        self.axis_count = 0
        self.units_per_em = 0
        self.ppem = 0.0
        self.coords = List[Int16]()
        self.has_glyf = False
        self.requested_mode = HM_NONE
        self.autohint = None

    def mode(self) -> Int:
        """Requested `HintMode` code."""
        return self.requested_mode

    def effective_mode(self) -> Int:
        return self.retained.mode

    def uses_autohint(self) -> Bool:
        return Bool(self.autohint)

    def rounded_ppem(self) -> Int32:
        return self.retained.ppem

    def scale(self) -> Int32:
        return self.retained.scale

    def is_enabled(self) -> Bool:
        """Glyph-level bytecode runs: not `HM_NONE` and not disabled by `INSTCTRL` bit 0."""
        if self.uses_autohint():
            return True
        return (
            self.has_glyf
            and self.retained.mode != HM_NONE
            and (self.retained.instruct_control & 1) == 0
        )

    def backward_compatibility(self) -> Bool:
        return hm_backward_compatibility(self.retained.mode, self.retained.instruct_control)

    def function_count(self) -> Int:
        var n = 0
        for i in range(len(self.fdefs)):
            if self.fdefs[i].active:
                n += 1
        return n
