# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/highlight_key.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Short UTF-8 highlight keys stored inline, longer keys held in shared storage."""
from std.hash import Hasher
from std.memory import ArcPointer, Pointer
from std.sys.info import size_of

comptime INLINE_CAP = 22 if size_of[Int]() == 8 else 10


union _HighlightKeyRepr(Copyable):
    case Inline(String)
    case Shared(ArcPointer[String])


struct HighlightKey(Comparable, Copyable, Defaultable, Equatable, Hashable, Sized, Writable):
    var _repr: _HighlightKeyRepr

    def __init__(out self):
        self._repr = _HighlightKeyRepr.Inline(String())

    def __init__(out self, var text: String):
        if text.byte_length() <= INLINE_CAP:
            # Construct from bytes so even a short String with retained capacity stays inline.
            var small = String(unsafe_from_utf8=text.as_bytes())
            self._repr = _HighlightKeyRepr.Inline(small^)
        else:
            self._repr = _HighlightKeyRepr.Shared(ArcPointer(text^))

    @staticmethod
    def new(text: String) -> HighlightKey:
        return HighlightKey(text.copy())

    @staticmethod
    def from_shared(text: ArcPointer[String]) -> HighlightKey:
        if text[].byte_length() <= INLINE_CAP:
            return HighlightKey.new(text[])
        return HighlightKey(_HighlightKeyRepr.Shared(text.copy()))

    def __init__(out self, var repr: _HighlightKeyRepr):
        self._repr = repr^

    def is_inline(self) -> Bool:
        match self._repr:
            case _HighlightKeyRepr.Inline(_):
                return True
            case _HighlightKeyRepr.Shared(_):
                return False

    def as_str(self) -> StringSpan[origin_of(self)]:
        var address: Int
        var length: Int
        match self._repr:
            case _HighlightKeyRepr.Inline(text):
                address = Int(text.as_bytes().unsafe_ptr())
                length = text.byte_length()
            case _HighlightKeyRepr.Shared(text):
                address = Int(text[].as_bytes().unsafe_ptr())
                length = text[].byte_length()
        # Both payloads remain alive for the duration of the borrow of self.
        var bytes = Pointer[UInt8, origin_of(self)](unsafe_from_address=address)
        return StringSpan(unsafe_from_utf8=Span(unsafe_ptr=bytes, length=length))

    def __len__(self) -> Int:
        return self.as_str().byte_length()

    def is_empty(self) -> Bool:
        return len(self) == 0

    def heap_bytes(self) -> Int:
        if self.is_inline():
            return 0
        return len(self)

    def __eq__(self, other: Self) -> Bool:
        return self.as_str() == other.as_str()

    def __lt__(self, other: Self) -> Bool:
        return self.as_str() < other.as_str()

    def __hash__[H: Hasher](self, mut hasher: H):
        self.as_str().__hash__(hasher)

    def write_to[W: Writer](self, mut writer: W):
        writer.write(self.as_str())
