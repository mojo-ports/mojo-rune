# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/edit/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Windowed content/shaped coordinate mapping for one edit-flow piece."""
from rune_text_types.tt_direction import Flow
from rune_text_types.tt_edit import content_offset, shaped_offset

comptime IsolateRange = Tuple[UInt32, UInt32]


struct EditPiece:
    var start: UInt
    var end: UInt
    var flow: Flow
    var _isolates: List[IsolateRange]
    var _whole: Bool

    def __init__(
        out self, start: UInt, end: UInt, flow: Flow, var isolates: List[IsolateRange], whole: Bool,
    ):
        self.start = start
        self.end = end
        self.flow = flow
        self._isolates = isolates^
        self._whole = whole

    @staticmethod
    def window(start: UInt, end: UInt, flow: Flow, var isolates: List[IsolateRange]) -> Self:
        return Self(start, end, flow, isolates^, False)

    @staticmethod
    def whole(flow: Flow) -> Self:
        var isolates = List[IsolateRange]()
        return Self(0, UInt.max, flow, isolates^, True)

    def shaped(self, at: UInt) -> UInt:
        if self._whole:
            return at
        var local = at
        if local < self.start:
            local = self.start
        if local > self.end:
            local = self.end
        return shaped_offset(Span(self._isolates), local - self.start)

    def content(self, at: UInt) -> UInt:
        if self._whole:
            return at
        return self.start + content_offset(Span(self._isolates), at)
