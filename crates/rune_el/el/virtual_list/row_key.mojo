# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/virtual_list/row_key.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact small-string-optimized row key (`RowKey`) for `VirtualList`.

Keys up to `INLINE_CAP` (22) UTF-8 bytes are stored inline in a SIMD register with no heap
allocation. Longer keys spill to a shared `ArcPointer[String]`, so copies are O(1) and
`ptr_eq` can detect a shared allocation.

Deviations from the Rust module:
- Rust `Rc<str>` is `ArcPointer[String]`; the spilled string is not a `str` slice.
- Rust `Deref<Target = str>`, `Borrow<str>` and the `PartialEq<str>`/`From` family become
  `as_str()`, `eq_str()` and the constructors. Mojo has no operator overloads across types here.
- `Debug`/`Display` are not ported; `as_str()` gives the text.
- `Hash` hashes the UTF-8 bytes, which matches Rust's `str` hash input order.
- `RowKeySet` wraps `Set[RowKey]`, with `insert` returning whether the key was new.
"""

from std.hash import Hasher
from std.memory import ArcPointer
from std.collections import Set


comptime INLINE_CAP: Int = 22
"""Maximum UTF-8 byte length stored inline without heap allocation."""


struct RowKey(Comparable, Copyable, Defaultable, Equatable, Hashable, Movable):
    """Row key with inline storage for short keys and a shared spill for long keys."""

    var spilled: Bool
    var spill: Optional[ArcPointer[String]]
    var inline_len: Int
    var inline_bytes: SIMD[DType.uint8, 32]

    def __init__(out self):
        """Empty inline key."""
        self.spilled = False
        self.spill = None
        self.inline_len = 0
        self.inline_bytes = SIMD[DType.uint8, 32](0)

    def __init__(out self, s: StringSpan):
        """Builds a key from `s`, inlining it when it fits in `INLINE_CAP` bytes."""
        var n = s.byte_length()
        self.spill = None
        self.inline_bytes = SIMD[DType.uint8, 32](0)
        if n <= INLINE_CAP:
            self.spilled = False
            self.inline_len = n
            var src = s.as_bytes()
            for i in range(n):
                self.inline_bytes[i] = src[i]
        else:
            self.spilled = True
            self.inline_len = 0
            self.spill = Optional[ArcPointer[String]](ArcPointer[String](String(s)))

    @staticmethod
    def from_string(var s: String) -> RowKey:
        """Builds a key from an owned `String`, sharing long keys without a copy of the text."""
        if s.byte_length() <= INLINE_CAP:
            return RowKey(s)
        var key = RowKey()
        key.spilled = True
        key.spill = Optional[ArcPointer[String]](ArcPointer[String](s^))
        return key^

    def is_inline(self) -> Bool:
        """True when the key is stored inline with zero heap allocation."""
        return not self.spilled

    def byte_len(self) -> Int:
        """Length of the key in UTF-8 bytes."""
        if self.spilled:
            return self.spill.value()[].byte_length()
        return self.inline_len

    def byte_at(self, i: Int) -> UInt8:
        """UTF-8 byte at index `i`; the caller keeps `i < byte_len()`."""
        if self.spilled:
            return self.spill.value()[].as_bytes()[i]
        return self.inline_bytes[i]

    def as_str(self) -> String:
        """Copies the key's text out as a `String`."""
        if self.spilled:
            return self.spill.value()[]
        var out = String()
        for i in range(self.inline_len):
            out += chr(Int(self.inline_bytes[i]))
        return out

    def eq_str(self, other: StringSpan) -> Bool:
        """Byte-wise equality against `other`."""
        var n = self.byte_len()
        if n != other.byte_length():
            return False
        var src = other.as_bytes()
        for i in range(n):
            if self.byte_at(i) != src[i]:
                return False
        return True

    def heap_bytes(self) -> Int:
        """Heap bytes outside the inline slot: 0 when inline, else two words plus the length."""
        if self.spilled:
            return 2 * 8 + self.spill.value()[].byte_length()
        return 0

    def ptr_eq(self, other: RowKey) -> Bool:
        """True when both keys are spilled and share the same allocation."""
        if not (self.spilled and other.spilled):
            return False
        return self.spill.value() is other.spill.value()

    def __eq__(self, other: Self) -> Bool:
        if self.ptr_eq(other):
            return True
        var n = self.byte_len()
        if n != other.byte_len():
            return False
        for i in range(n):
            if self.byte_at(i) != other.byte_at(i):
                return False
        return True

    def __lt__(self, other: Self) -> Bool:
        """Lexicographic byte order, as `[u8]::cmp` in Rust."""
        var n = self.byte_len()
        var m = other.byte_len()
        var k = n if n < m else m
        for i in range(k):
            var a = self.byte_at(i)
            var b = other.byte_at(i)
            if a != b:
                return a < b
        return n < m

    def __hash__[H: Hasher](self, mut hasher: H):
        var s = self.as_str()
        hasher.update(s.as_bytes())


struct RowKeySet(Defaultable, Movable):
    """Set of `RowKey` values with an `insert` that accepts any key-like input."""

    var keys: Set[RowKey]

    def __init__(out self):
        self.keys = Set[RowKey]()

    def insert(mut self, key: RowKey) -> Bool:
        """Adds `key`; returns `True` when it was not already present."""
        if key in self.keys:
            return False
        self.keys.add(key)
        return True

    def __len__(self) -> Int:
        return len(self.keys)

    def __contains__(self, key: RowKey) -> Bool:
        return key in self.keys
