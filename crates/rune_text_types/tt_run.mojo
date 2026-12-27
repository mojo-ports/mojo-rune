# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/spec.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared text with a precomputed layout cache key."""
from std.memory import ArcPointer, Pointer
from rune_core.tok import TextStyle
from rune_text_types.tt_run_hash import run_hash, run_key


struct Run(Copyable):
    """A string whose graphemes are displayed by separate text cells."""

    var _text: ArcPointer[String]
    var hash: UInt64

    def __init__(out self, var text: String):
        self.hash = run_hash(text)
        self._text = ArcPointer(text^)

    @staticmethod
    def new(var text: String) -> Run:
        return Run(text^)

    def as_str(ref self) -> StringSpan[origin_of(self)]:
        var bytes = self._text[].as_bytes()
        # This handle retains the immutable String for the duration of self's borrow.
        var data = Pointer[UInt8, origin_of(self)](unsafe_from_address=Int(bytes.unsafe_ptr()))
        return StringSpan(unsafe_from_utf8=Span(unsafe_ptr=data, length=len(bytes)))

    def key(self, style: TextStyle, scale: Float32) -> UInt64:
        return run_key(self.hash, style, scale)
