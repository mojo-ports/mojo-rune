# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/secret/string.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Owned secret UTF-8 bytes with redacted formatting and explicit zeroization."""

from std.memory import Pointer
from rune_core.wipe import wipe_bytes
from rune_unicode.grapheme import ClusterState
from rune_unicode.lookup import lookup
from rune_unicode.utf8 import cp_at, floor_boundary, is_boundary, utf8_len


def multiline_secret_mask() -> String:
    return "••••••••••••"


struct SecretString(Movable):
    """Non-copyable secret bytes. Reads are borrowed through `expose_secret`."""

    var _bytes: List[UInt8]

    def __init__(out self):
        self._bytes = List[UInt8]()

    def __init__(out self, text: String):
        self._bytes = List[UInt8]()
        for byte in text.as_bytes():
            self._bytes.append(byte)

    def byte_length(self) -> Int:
        return len(self._bytes)

    def is_empty(self) -> Bool:
        return len(self._bytes) == 0

    def char_count(self) -> Int:
        var count = 0
        for byte in self._bytes:
            if byte < 0x80 or byte >= 0xC0:
                count += 1
        return count

    def prev_grapheme_boundary(self, at: Int) -> Int:
        var bytes = self.expose_secret().as_bytes()
        var end = floor_boundary(bytes, max(0, min(at, len(bytes))))
        if end == 0:
            return 0
        var state = ClusterState(lookup(cp_at(bytes, 0)))
        var boundary = 0
        var i = utf8_len(bytes[0])
        while i < end:
            if state.step(lookup(cp_at(bytes, i))):
                boundary = i
            i += utf8_len(bytes[i])
        return boundary

    def next_grapheme_boundary(self, at: Int) -> Int:
        var bytes = self.expose_secret().as_bytes()
        var start = floor_boundary(bytes, max(0, min(at, len(bytes))))
        if start >= len(bytes):
            return len(bytes)
        var state = ClusterState(lookup(cp_at(bytes, start)))
        var i = start + utf8_len(bytes[start])
        while i < len(bytes):
            if state.step(lookup(cp_at(bytes, i))):
                return i
            i += utf8_len(bytes[i])
        return len(bytes)

    def masked_display(self, multiline: Bool = False) -> String:
        if self.is_empty():
            return String()
        if multiline:
            return multiline_secret_mask()
        var out = String()
        for _ in range(self.char_count()):
            out += "•"
        return out^

    def expose_secret(ref self) -> StringSpan[origin_of(self)]:
        var data = Pointer[UInt8, origin_of(self)](
            unsafe_from_address=Int(self._bytes.unsafe_ptr())
        )
        return StringSpan(
            unsafe_from_utf8=Span(unsafe_ptr=data, length=len(self._bytes))
        )

    def ct_eq(self, other: SecretString) -> Bool:
        var diff = UInt64(len(self._bytes) ^ len(other._bytes))
        var n = max(len(self._bytes), len(other._bytes))
        for i in range(n):
            var left = self._bytes[i] if i < len(self._bytes) else UInt8(0)
            var right = other._bytes[i] if i < len(other._bytes) else UInt8(0)
            diff |= UInt64(left ^ right)
        return diff == 0

    def ct_eq_str(self, other: String) -> Bool:
        var other_bytes = other.as_bytes()
        var diff = UInt64(len(self._bytes) ^ len(other_bytes))
        var n = max(len(self._bytes), len(other_bytes))
        for i in range(n):
            var left = self._bytes[i] if i < len(self._bytes) else UInt8(0)
            var right = other_bytes[i] if i < len(other_bytes) else UInt8(0)
            diff |= UInt64(left ^ right)
        return diff == 0

    def clear(mut self):
        wipe_bytes(self._bytes)
        self._bytes.clear()

    def replace(mut self, text: String):
        var next = List[UInt8]()
        for byte in text.as_bytes():
            next.append(byte)
        wipe_bytes(self._bytes)
        self._bytes = next^

    def replace_range(
        mut self, start: Int, end: Int, replacement: String
    ) -> Bool:
        if (
            start < 0
            or end < start
            or end > len(self._bytes)
            or not is_boundary(self._bytes, start)
            or not is_boundary(self._bytes, end)
        ):
            return False
        if start == end and replacement.byte_length() == 0:
            return True
        var next = List[UInt8]()
        for i in range(start):
            next.append(self._bytes[i])
        for byte in replacement.as_bytes():
            next.append(byte)
        for i in range(end, len(self._bytes)):
            next.append(self._bytes[i])
        wipe_bytes(self._bytes)
        self._bytes = next^
        return True

    def replace_range_sanitized(
        mut self,
        start: Int,
        end: Int,
        replacement: String,
        multiline: Bool,
    ) -> Bool:
        """Replace bytes while filtering line breaks directly into the secret buffer.
        """
        if (
            start < 0
            or end < start
            or end > len(self._bytes)
            or not is_boundary(self._bytes, start)
            or not is_boundary(self._bytes, end)
        ):
            return False
        if start == end and replacement.byte_length() == 0:
            return True
        var source = replacement.as_bytes()
        var next = List[UInt8]()
        for i in range(start):
            next.append(self._bytes[i])
        var i = 0
        while i < len(source):
            if multiline and source[i] == 13:
                next.append(10)
                i += 1
                if i < len(source) and source[i] == 10:
                    i += 1
            elif not multiline and (source[i] == 10 or source[i] == 13):
                i += 1
            elif (
                not multiline
                and source[i] == 0xE2
                and i + 2 < len(source)
                and source[i + 1] == 0x80
                and (source[i + 2] == 0xA8 or source[i + 2] == 0xA9)
            ):
                i += 3
            else:
                var step = utf8_len(source[i])
                for j in range(i, i + step):
                    next.append(source[j])
                i += step
        for i in range(end, len(self._bytes)):
            next.append(self._bytes[i])
        wipe_bytes(self._bytes)
        self._bytes = next^
        return True

    def truncate(mut self, byte_length: Int) -> Bool:
        if byte_length >= len(self._bytes):
            return True
        return self.replace_range(byte_length, len(self._bytes), String())

    def __repr__(self) -> String:
        return "SecretString(***)"

    def __deinit__(deinit self):
        wipe_bytes(self._bytes)
