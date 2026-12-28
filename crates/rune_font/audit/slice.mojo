# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/be.rs and crates/rune-font/src/audit/arrays.rs (slice plumbing: `&'a [u8]` stand-in)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Borrowed byte windows for the audit views.

Rust's `&'a [u8]` becomes `Bytes`: a shared, reference-counted buffer plus an absolute
`[base, end)` window. Sub-slices share the buffer (no copy), so the audit views are zero-copy
like upstream. `Cursor` mirrors `be::Cursor::read_bytes` (returns `None` where upstream returns
`Err(UnexpectedEof)`; callers map that to `InvalidTable(tag)` as upstream does).

Deviation: `Bytes` is an `ArcPointer` over a `List[UInt8]`, not a lifetime-tied borrow. The
buffer is immutable after construction, so sharing it is safe in a single-threaded port.
"""
from std.memory import ArcPointer
from rune_font.be import Tag


trait AuditSubtable(Copyable, Deinitable, Movable):
    """Zero-copy audit subtable views parsed from a validated window (upstream `AuditSubtable`)."""

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> Self:
        ...


@fieldwise_init
struct SequenceLookupRecord(Copyable, ImplicitlyCopyable):
    """Upstream `context::SequenceLookupRecord`; defined here so arrays and context do not import each other."""

    var sequence_index: UInt16
    var lookup_list_index: UInt16


struct Bytes(Copyable):
    var buf: ArcPointer[List[UInt8]]
    var base: Int
    var end: Int

    def __init__(out self, var data: List[UInt8]):
        self.end = len(data)
        self.base = 0
        self.buf = ArcPointer[List[UInt8]](data^)

    def __init__(out self, buf: ArcPointer[List[UInt8]], base: Int, end: Int):
        self.buf = buf
        self.base = base
        self.end = end

    def len(self) -> Int:
        return self.end - self.base

    def is_empty(self) -> Bool:
        return self.end == self.base

    def at(self, rel: Int) -> UInt8:
        """Unchecked relative byte; callers check bounds first."""
        return self.buf[][self.base + rel]

    def u8(self, rel: Int) -> Optional[UInt8]:
        if rel < 0 or rel + 1 > self.len():
            return None
        return Optional[UInt8](self.at(rel))

    def u16(self, rel: Int) -> Optional[UInt16]:
        if rel < 0 or rel + 2 > self.len():
            return None
        return Optional[UInt16]((UInt16(self.at(rel)) << 8) | UInt16(self.at(rel + 1)))

    def i16(self, rel: Int) -> Optional[Int16]:
        var v = self.u16(rel)
        if not v:
            return None
        return Optional[Int16](Int16(Int(v.value()) - (0x10000 if v.value() >= 0x8000 else 0)))

    def u24(self, rel: Int) -> Optional[UInt32]:
        if rel < 0 or rel + 3 > self.len():
            return None
        return Optional[UInt32](
            (UInt32(self.at(rel)) << 16) | (UInt32(self.at(rel + 1)) << 8) | UInt32(self.at(rel + 2))
        )

    def u32(self, rel: Int) -> Optional[UInt32]:
        if rel < 0 or rel + 4 > self.len():
            return None
        return Optional[UInt32](
            (UInt32(self.at(rel)) << 24)
            | (UInt32(self.at(rel + 1)) << 16)
            | (UInt32(self.at(rel + 2)) << 8)
            | UInt32(self.at(rel + 3))
        )

    def tail(self, off: Int) -> Optional[Bytes]:
        """`tail_at`: window from `off` to the end of this window."""
        if off < 0 or off > self.len():
            return None
        return Optional[Bytes](Bytes(self.buf, self.base + off, self.end))

    def slice(self, off: Int, count: Int) -> Optional[Bytes]:
        """`slice_at`: `count` bytes from `off`."""
        if off < 0 or count < 0 or off > self.len() or count > self.len() - off:
            return None
        return Optional[Bytes](Bytes(self.buf, self.base + off, self.base + off + count))

    def to_list(self) -> List[UInt8]:
        var out = List[UInt8](capacity=self.len())
        for i in range(self.len()):
            out.append(self.at(i))
        return out^


struct Cursor(Copyable):
    """`be::Cursor` over a `Bytes` window: `read_bytes` advances, failing without moving."""

    var b: Bytes
    var pos: Int

    def __init__(out self, var b: Bytes):
        self.b = b^
        self.pos = 0

    def read_u16(mut self) -> Optional[UInt16]:
        var b = self.read_bytes(2)
        if not b:
            return None
        var w = b.take()
        return w.u16(0)

    def skip(mut self, count: Int) -> Bool:
        if count < 0 or count > self.b.len() - self.pos:
            return False
        self.pos += count
        return True

    def read_bytes(mut self, count: Int) -> Optional[Bytes]:
        if count < 0 or count > self.b.len() - self.pos:
            return None
        var out = self.b.slice(self.pos, count)
        self.pos += count
        return out^
