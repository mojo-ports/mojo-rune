# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/audit/arrays.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zero-copy validated big-endian arrays, offset arrays, and lookup subtable views.

Deviations (correctness-preserving):
- Rust `Iterator` types (`U16Iter`, `Offset16Iter`, `SubtableIter`, ...) are replaced by
  `len()` plus indexed `get(i)`; callers loop `for i in range(len)`. Items that would be
  `Result<T, _>` in an iterator are `raise`d by `get` and caught by the caller.
- Rust `Option<GlyphId>` is `Optional[UInt16]` (the Mojo port has no `GlyphId` newtype).
- `checked_mul` overflow cannot occur here (counts are `u16`, multiplied by 2 or 4 in `Int`),
  so the `Overflow` branches are unreachable; they are kept as comments only.
"""
from rune_font.be import Tag, invalid_table
from rune_font.audit.slice import AuditSubtable, Bytes, Cursor, SequenceLookupRecord


struct U16Array(Copyable):
    """Validated zero-copy array of big-endian `u16` values."""

    var data: Bytes
    var count: Int

    def __init__(out self, var data: Bytes, count: Int):
        self.data = data^
        self.count = count

    def len(self) -> Int:
        return self.count

    def is_empty(self) -> Bool:
        return self.count == 0

    def get(self, index: Int) -> Optional[UInt16]:
        if index < 0 or index >= self.count:
            return None
        return self.data.u16(index * 2)

    def first(self) -> Optional[UInt16]:
        return self.get(0)

    def items(self) -> List[UInt16]:
        """Eager replacement for `iter()`; stops at the first missing value like the iterator."""
        var out = List[UInt16]()
        for i in range(self.count):
            var v = self.get(i)
            if not v:
                break
            out.append(v.value())
        return out^


struct GlyphArray(Copyable):
    """Validated zero-copy array of big-endian 16-bit glyph identifiers."""

    var inner: U16Array

    def __init__(out self, var inner: U16Array):
        self.inner = inner^

    def len(self) -> Int:
        return self.inner.len()

    def is_empty(self) -> Bool:
        return self.inner.is_empty()

    def get(self, index: Int) -> Optional[UInt16]:
        return self.inner.get(index)

    def first(self) -> Optional[UInt16]:
        return self.get(0)

    def items(self) -> List[UInt16]:
        return self.inner.items()


struct SeqLookupArray(Copyable):
    """Validated zero-copy array of `SequenceLookupRecord` entries (4 bytes each)."""

    var data: Bytes
    var count: Int

    def __init__(out self, var data: Bytes, count: Int):
        self.data = data^
        self.count = count

    def len(self) -> Int:
        return self.count

    def is_empty(self) -> Bool:
        return self.count == 0

    def get(self, index: Int) -> Optional[SequenceLookupRecord]:
        if index < 0 or index >= self.count:
            return None
        var base = index * 4
        var seq = self.data.u16(base)
        var lookup = self.data.u16(base + 2)
        if not seq or not lookup:
            return None
        return Optional[SequenceLookupRecord](SequenceLookupRecord(seq.value(), lookup.value()))

    def items(self) -> List[SequenceLookupRecord]:
        var out = List[SequenceLookupRecord]()
        for i in range(self.count):
            var v = self.get(i)
            if not v:
                break
            out.append(v.value())
        return out^


struct Offset16Array[T: AuditSubtable](Copyable):
    """Validated array of non-nullable 16-bit offsets into `parent`, resolving elements lazily."""

    var parent: Bytes
    var offsets: Bytes
    var count: Int
    var tag: Tag

    def __init__(out self, var parent: Bytes, var offsets: Bytes, count: Int, tag: Tag):
        self.parent = parent^
        self.offsets = offsets^
        self.count = count
        self.tag = tag

    def len(self) -> Int:
        return self.count

    def is_empty(self) -> Bool:
        return self.count == 0

    def get(self, index: Int) raises -> Self.T:
        """Resolves and parses the `index`-th subtable, failing closed on null or out-of-bounds offset."""
        var err = invalid_table(self.tag)
        if index < 0 or index >= self.count:
            raise err^
        var off = self.offsets.u16(index * 2)
        if not off:
            raise err^
        return Self.T.parse_subtable(req_subtable(self.parent, Int(off.value()), self.tag), self.tag)


struct OptOffset16Array[T: AuditSubtable](Copyable):
    """Validated array of nullable 16-bit offsets into `parent` (`0` resolves to `None`)."""

    var inner: Offset16Array[Self.T]

    def __init__(out self, var parent: Bytes, var offsets: Bytes, count: Int, tag: Tag):
        self.inner = Offset16Array[Self.T](parent^, offsets^, count, tag)

    def len(self) -> Int:
        return self.inner.count

    def is_empty(self) -> Bool:
        return self.inner.count == 0

    def get(self, index: Int) raises -> Optional[Self.T]:
        """`None` when `index` is out of range or its offset is `0`; `raise` when a non-zero offset
        or its target subtable is malformed."""
        if index < 0 or index >= self.inner.count:
            return None
        var err = invalid_table(self.inner.tag)
        var off = self.inner.offsets.u16(index * 2)
        if not off:
            raise err^
        if off.value() == 0:
            return None
        var slice = req_subtable(self.inner.parent, Int(off.value()), self.inner.tag)
        return Optional[Self.T](Self.T.parse_subtable(slice, self.inner.tag))


struct RawSubtables(Copyable):
    """Raw subtable windows of one lookup; `Extension` wrappers are unwrapped in `get`."""

    var lookup: Bytes
    var count: Int
    var is_extension: Bool
    var tag: Tag

    def __init__(out self, var lookup: Bytes, count: Int, is_extension: Bool, tag: Tag):
        self.lookup = lookup^
        self.count = count
        self.is_extension = is_extension
        self.tag = tag

    def get(self, index: Int) raises -> Bytes:
        var err = invalid_table(self.tag)
        if index < 0 or index >= self.count:
            raise err^
        var off = self.lookup.u16(6 + index * 2)
        if not off:
            raise err^
        var raw = req_subtable(self.lookup, Int(off.value()), self.tag)
        if self.is_extension:
            var inner_off = raw.u32(4)
            if not inner_off:
                raise err^
            return req_subtable_u32(raw, inner_off.value(), self.tag)
        return raw^


struct Subtables[T: AuditSubtable](Copyable):
    """Zero-copy typed view over the subtables of one `GSUB` or `GPOS` lookup."""

    var raw: RawSubtables

    def __init__(out self, var raw: RawSubtables):
        self.raw = raw^

    def len(self) -> Int:
        return self.raw.count

    def is_empty(self) -> Bool:
        return self.raw.count == 0

    def get(self, index: Int) raises -> Self.T:
        return Self.T.parse_subtable(self.raw.get(index), self.raw.tag)


def req_subtable(parent: Bytes, offset: Int, tag: Tag) raises -> Bytes:
    """Non-null `Offset16` target inside `parent`, as a tail window."""
    if offset == 0 or offset >= parent.len():
        raise invalid_table(tag)
    var t = parent.tail(offset)
    if not t:
        raise invalid_table(tag)
    return t.take()


def req_subtable_u32(parent: Bytes, offset: UInt32, tag: Tag) raises -> Bytes:
    """Non-null `Offset32` target inside `parent`, as a tail window."""
    if offset == 0:
        raise invalid_table(tag)
    var off = Int(offset)
    if off >= parent.len():
        raise invalid_table(tag)
    var t = parent.tail(off)
    if not t:
        raise invalid_table(tag)
    return t.take()


def u16_array_at(data: Bytes, offset: Int, count: Int, tag: Tag) raises -> Bytes:
    var s = data.slice(offset, count * 2)
    if not s:
        raise invalid_table(tag)
    return s.take()


def read_u16_array(mut cur: Cursor, count: Int, tag: Tag) raises -> U16Array:
    var b = cur.read_bytes(count * 2)
    if not b:
        raise invalid_table(tag)
    return U16Array(b.take(), count)


def read_glyph_array(mut cur: Cursor, count: Int, tag: Tag) raises -> GlyphArray:
    return GlyphArray(read_u16_array(cur, count, tag))


def read_seq_lookup_array(mut cur: Cursor, count: Int, tag: Tag) raises -> SeqLookupArray:
    var b = cur.read_bytes(count * 4)
    if not b:
        raise invalid_table(tag)
    return SeqLookupArray(b.take(), count)


def read_offset16_array[T: AuditSubtable](
    var parent: Bytes, mut cur: Cursor, count: Int, tag: Tag
) raises -> Offset16Array[T]:
    var b = cur.read_bytes(count * 2)
    if not b:
        raise invalid_table(tag)
    return Offset16Array[T](parent^, b.take(), count, tag)
