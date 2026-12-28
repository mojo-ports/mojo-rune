# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/mod.rs (HintError, moved here)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`HintError`: the TrueType hinting error enum.

Deviation: Rust's `HintError` lives in `hint/mod.rs`. It moves to its own file so the sub-modules
can raise it without importing the entry file (Mojo has no import cycles). Variants are integer
`kind` codes with one payload `val`; `FONT` keeps the font error text in `text`.
"""


comptime HE_FONT = 0
comptime HE_UNEXPECTED_EOF = 1
comptime HE_STACK_OVERFLOW = 2
comptime HE_STACK_UNDERFLOW = 3
comptime HE_CALL_STACK_OVERFLOW = 4
comptime HE_CALL_STACK_UNDERFLOW = 5
comptime HE_INSTRUCTION_BUDGET = 6
comptime HE_DIVIDE_BY_ZERO = 7
comptime HE_INVALID_JUMP = 8
comptime HE_INVALID_ZONE = 9
comptime HE_INVALID_CVT_INDEX = 10
comptime HE_INVALID_STORAGE_INDEX = 11
comptime HE_INVALID_POINT_INDEX = 12
comptime HE_INVALID_CONTOUR_INDEX = 13
comptime HE_INVALID_DEFINITION = 14
comptime HE_TOO_MANY_DEFINITIONS = 15
comptime HE_DEFINITION_IN_GLYPH = 16
comptime HE_NESTED_DEFINITION = 17
comptime HE_UNHANDLED_OPCODE = 18
comptime HE_INVALID_STACK_VALUE = 19
comptime HE_NEGATIVE_LOOP_COUNTER = 20
comptime HE_INVALID_PPEM = 21


struct HintError(Copyable, ImplicitlyCopyable, Writable):
    var kind: Int
    var val: Int
    var text: String

    def __init__(out self, kind: Int, val: Int = 0):
        self.kind = kind
        self.val = val
        self.text = ""

    def write_to(self, mut writer: Some[Writer]):
        if self.kind == HE_FONT:
            writer.write(self.text)
        elif self.kind == HE_UNEXPECTED_EOF:
            writer.write("unexpected end of TrueType bytecode")
        elif self.kind == HE_STACK_OVERFLOW:
            writer.write("TrueType value stack overflow")
        elif self.kind == HE_STACK_UNDERFLOW:
            writer.write("TrueType value stack underflow")
        elif self.kind == HE_CALL_STACK_OVERFLOW:
            writer.write("TrueType call stack overflow")
        elif self.kind == HE_CALL_STACK_UNDERFLOW:
            writer.write("TrueType call stack underflow")
        elif self.kind == HE_INSTRUCTION_BUDGET:
            writer.write("TrueType bytecode exceeded instruction or loop budget")
        elif self.kind == HE_DIVIDE_BY_ZERO:
            writer.write("TrueType division by zero")
        elif self.kind == HE_INVALID_JUMP:
            writer.write("TrueType relative jump out of bounds")
        elif self.kind == HE_INVALID_ZONE:
            writer.write("invalid TrueType zone index ", self.val)
        elif self.kind == HE_INVALID_CVT_INDEX:
            writer.write("TrueType CVT index ", self.val, " out of bounds")
        elif self.kind == HE_INVALID_STORAGE_INDEX:
            writer.write("TrueType storage index ", self.val, " out of bounds")
        elif self.kind == HE_INVALID_POINT_INDEX:
            writer.write("TrueType point index ", self.val, " out of bounds")
        elif self.kind == HE_INVALID_CONTOUR_INDEX:
            writer.write("TrueType contour index ", self.val, " out of bounds")
        elif self.kind == HE_INVALID_DEFINITION:
            writer.write("undefined TrueType function or instruction ", self.val)
        elif self.kind == HE_TOO_MANY_DEFINITIONS:
            writer.write("too many TrueType function definitions")
        elif self.kind == HE_DEFINITION_IN_GLYPH:
            writer.write("FDEF/IDEF is not permitted inside a glyph program")
        elif self.kind == HE_NESTED_DEFINITION:
            writer.write("nested FDEF/IDEF definition")
        elif self.kind == HE_UNHANDLED_OPCODE:
            writer.write("unhandled TrueType opcode ", self.val)
        elif self.kind == HE_INVALID_STACK_VALUE:
            writer.write("invalid TrueType stack argument ", self.val)
        elif self.kind == HE_NEGATIVE_LOOP_COUNTER:
            writer.write("negative TrueType SLOOP count")
        else:
            writer.write("invalid non-positive or non-finite hinting ppem")


def font_error(text: String) -> HintError:
    """`HintError::Font(e)`: wraps a font-layer error message."""
    var e = HintError(HE_FONT, 0)
    e.text = text
    return e^
