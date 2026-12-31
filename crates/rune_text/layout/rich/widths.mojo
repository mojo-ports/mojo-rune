# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/rich/widths.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure ASCII width scanning primitives from rich width estimation.

`TextSystem` shaping and sentinel-probe integration depend on 50.1 and 50.15. This file keeps the
owner-independent printable mask, min/max accumulator, and padded-code eligibility scan.
"""

from std.collections import List, Optional
from std.math import isfinite

from rune_text.break_override import chromium_break_override


comptime PADDED_CODE_OPEN_LEN: Int = 9
comptime PADDED_CODE_CLOSE_LEN: Int = 9


@fieldwise_init
struct PaddedCodeInner(Movable):
    var text: String
    var mask: UInt128


@fieldwise_init
struct AsciiWidthAcc(Movable):
    var x: Float32
    var min_width: Float32
    var max_width: Float32
    var trailing_spaces: List[Float32]
    var wrap_anywhere: Bool

    def __init__(out self, wrap_anywhere: Bool):
        self.x = 0.0
        self.min_width = 0.0
        self.max_width = 0.0
        self.trailing_spaces = List[Float32](capacity=16)
        self.wrap_anywhere = wrap_anywhere

    def _emit_line(mut self, is_eof: Bool) -> Bool:
        var raw_hang = Float32(0.0)
        for i in range(len(self.trailing_spaces) - 1, -1, -1):
            raw_hang += self.trailing_spaces[i]
        var hanging = raw_hang
        if is_eof:
            hanging = raw_hang - (
                raw_hang - max(min(raw_hang, self.x), Float32(0.0))
            )
        var line_width = self.x - hanging
        if not isfinite(line_width):
            return False
        if line_width > self.min_width:
            self.min_width = line_width
        self.x = 0.0
        self.trailing_spaces.clear()
        return True

    def push(mut self, text: String, start: Int, advance: Float32) -> Bool:
        var bytes = text.as_bytes()
        if start < 0 or start >= len(bytes) or not isfinite(advance) or advance <= 0.0:
            return False
        var byte = bytes[start]
        var is_space = byte == UInt8(0x20)
        if self.x != 0.0 and start > 0 and not is_space:
            var before_before = UInt32(0)
            if start >= 2:
                before_before = UInt32(bytes[start - 2])
            var maybe_break = chromium_break_override(
                before_before, UInt32(bytes[start - 1]), UInt32(byte)
            )
            if not maybe_break:
                return False
            if maybe_break.value() or self.wrap_anywhere:
                if not isfinite(self.x + advance) or not self._emit_line(False):
                    return False
        var next_x = self.x + advance
        var next_max = self.max_width + advance
        if not isfinite(next_x) or not isfinite(next_max) or next_max == Float32.max_finite:
            return False
        self.x = next_x
        self.max_width = next_max
        if is_space:
            if len(self.trailing_spaces) == 16:
                return False
            self.trailing_spaces.append(advance)
        else:
            self.trailing_spaces.clear()
        return True

    def finish(mut self) -> Optional[Tuple[Float32, Float32]]:
        if self.x != 0.0 and not self._emit_line(True):
            return None
        return Optional[Tuple[Float32, Float32]]((self.min_width, self.max_width))


def scan_printable_ascii_mask(text: String) -> Optional[UInt128]:
    """Return the source 128-bit presence mask for nonempty printable ASCII bytes."""
    var bytes = text.as_bytes()
    var mask = UInt128(0)
    for byte in bytes:
        if byte < UInt8(0x20) or byte >= UInt8(0x7F):
            return None
        mask |= UInt128(1) << UInt128(byte)
    return Optional[UInt128](mask)


def scan_padded_code_inner(text: String) -> Optional[PaddedCodeInner]:
    """Recognize a no-wrap printable ASCII inner body between the exact bidi/pad sentinels."""
    var bytes = text.as_bytes()
    var open_text = String("\u202F\u202F\u2066")
    var close_text = String("\u2069\u202F\u202F")
    var open = open_text.as_bytes()
    var close = close_text.as_bytes()
    var minimum = PADDED_CODE_OPEN_LEN + PADDED_CODE_CLOSE_LEN + 1
    if len(bytes) < minimum or UInt(len(bytes)) > UInt(0xFFFF_FFFF) - UInt(minimum - 1):
        return None
    for i in range(PADDED_CODE_OPEN_LEN):
        if bytes[i] != open[i]:
            return None
    var inner_start = PADDED_CODE_OPEN_LEN
    var inner_end = len(bytes) - PADDED_CODE_CLOSE_LEN
    for i in range(PADDED_CODE_CLOSE_LEN):
        if bytes[inner_end + i] != close[i]:
            return None
    var first = bytes[inner_start]
    var last = bytes[inner_end - 1]
    if not ((first >= UInt8(0x30) and first <= UInt8(0x39)) or
        (first >= UInt8(0x41) and first <= UInt8(0x5A)) or
        (first >= UInt8(0x61) and first <= UInt8(0x7A)) or first == UInt8(0x5F)):
        return None
    if not ((last >= UInt8(0x30) and last <= UInt8(0x39)) or
        (last >= UInt8(0x41) and last <= UInt8(0x5A)) or
        (last >= UInt8(0x61) and last <= UInt8(0x7A)) or last == UInt8(0x5F)):
        return None
    var mask = UInt128(0)
    var inner = List[UInt8](capacity=inner_end - inner_start)
    for i in range(inner_start, inner_end):
        var byte = bytes[i]
        if byte < UInt8(0x21) or byte >= UInt8(0x7F):
            return None
        if i > inner_start:
            var before_before = UInt32(0)
            if i >= inner_start + 2:
                before_before = UInt32(bytes[i - 2])
            var maybe_break = chromium_break_override(
                before_before, UInt32(bytes[i - 1]), UInt32(byte)
            )
            if not maybe_break or maybe_break.value():
                return None
        mask |= UInt128(1) << UInt128(byte)
        inner.append(byte)
    return Optional[PaddedCodeInner](
        PaddedCodeInner(String(unsafe_from_utf8=inner), mask)
    )
