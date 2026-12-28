# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/audit/kern.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zero-copy, fail-closed views for legacy `kern` subtables.

Deviations (correctness-preserving):
- `KernSubtables` is Rust's `Iterator<Item = Result<_, _>>` as `next() raises -> Optional`:
  `None` at the end, `raise` once on the first error (then `None`), like the Rust `done` flag.
- Rust iterators `KernFormat0Iter` are `pairs_list()` (eager list).
- Accessors clashing with field names use a trailing underscore on the field (`aat_`, `sub`).
- `search_kern_pairs` and `MAX_LEGACY_KERN_SUBTABLES` come from `rune_font.kern`.
"""
from rune_font.be import KERN, ERR_UNSUPPORTED, invalid_table
from rune_font.audit.slice import Bytes
from rune_font.kern import MAX_LEGACY_KERN_SUBTABLES, search_kern_pairs
from rune_font.view import View


def new_kern_subtables(data: Bytes, is_aat: Bool, n_tables: UInt32) -> KernSubtables:
    return KernSubtables(data.copy(), 8 if is_aat else 4, is_aat, n_tables, 0, False)


struct KernSubtables(Copyable):
    """Zero-copy, fail-closed walk over the subtables of a `kern` table."""

    var data: Bytes
    var offset: Int
    var is_aat: Bool
    var remaining: UInt32
    var yielded: UInt32
    var done: Bool

    def __init__(
        out self,
        var data: Bytes,
        offset: Int,
        is_aat: Bool,
        remaining: UInt32,
        yielded: UInt32,
        done: Bool,
    ):
        self.data = data^
        self.offset = offset
        self.is_aat = is_aat
        self.remaining = remaining
        self.yielded = yielded
        self.done = done

    def read_next(mut self) raises -> KernSubtable:
        var err = invalid_table(KERN)
        if self.yielded >= MAX_LEGACY_KERN_SUBTABLES:
            raise err^
        var header_len = 8 if self.is_aat else 6
        var avail = self.data.len() - self.offset
        if avail < 0:
            avail = 0
        if avail < header_len:
            raise err^
        var sub_len: Int
        var coverage: UInt16
        var tuple_index: UInt16
        if self.is_aat:
            var raw_len = self.data.u32(self.offset)
            var cov = self.data.u16(self.offset + 4)
            var tup = self.data.u16(self.offset + 6)
            if not raw_len or not cov or not tup:
                raise err^
            sub_len = Int(raw_len.value())
            coverage = cov.value()
            tuple_index = tup.value()
        else:
            var raw_opt = self.data.u16(self.offset + 2)
            if not raw_opt:
                raise err^
            var raw = Int(raw_opt.value())
            if raw < header_len:
                raise err^
            if self.remaining == 1 and avail > 0xFFFF and raw == (avail & 0xFFFF):
                sub_len = avail
            else:
                sub_len = raw
            var cov = self.data.u16(self.offset + 4)
            if not cov:
                raise err^
            coverage = cov.value()
            tuple_index = 0
        if sub_len < header_len:
            raise err^
        var sub_opt = self.data.slice(self.offset, sub_len)
        if not sub_opt:
            raise err^
        self.offset += sub_len
        self.remaining -= 1
        self.yielded += 1
        return KernSubtable(sub_opt.take(), self.is_aat, coverage, tuple_index)

    def next(mut self) raises -> Optional[KernSubtable]:
        """Next subtable, `None` when exhausted; raises once on the first malformed subtable."""
        if self.done or self.remaining == 0:
            return None
        try:
            return Optional[KernSubtable](self.read_next())
        except e:
            self.done = True
            raise e^

    def subtables_list(mut self) -> List[KernSubtable]:
        """Eager collection of the valid prefix (stops at the first error, like the iterator)."""
        var out = List[KernSubtable]()
        while True:
            try:
                var s = self.next()
                if not s:
                    break
                out.append(s.take())
            except:
                break
        return out^


struct KernSubtable(Copyable):
    """Zero-copy view of one legacy OpenType or Apple AAT `kern` subtable (header included)."""

    var sub: Bytes
    var aat_: Bool
    var coverage: UInt16
    var tuple_idx: UInt16

    def __init__(out self, var sub: Bytes, aat: Bool, coverage: UInt16, tuple_idx: UInt16):
        self.sub = sub^
        self.aat_ = aat
        self.coverage = coverage
        self.tuple_idx = tuple_idx

    def header_len(self) -> Int:
        return 8 if self.aat_ else 6

    def is_aat(self) -> Bool:
        return self.aat_

    def is_vertical(self) -> Bool:
        if self.aat_:
            return (self.coverage & 0x8000) != 0
        return (self.coverage & 0x0001) == 0

    def is_horizontal(self) -> Bool:
        return not self.is_vertical()

    def is_cross_stream(self) -> Bool:
        if self.aat_:
            return (self.coverage & 0x4000) != 0
        return (self.coverage & 0x0004) != 0

    def is_variable(self) -> Bool:
        return self.aat_ and (self.coverage & 0x2000) != 0

    def is_minimum(self) -> Bool:
        return (not self.aat_) and (self.coverage & 0x0002) != 0

    def is_override(self) -> Bool:
        return (not self.aat_) and (self.coverage & 0x0008) != 0

    def format(self) -> UInt8:
        if self.aat_:
            return UInt8(self.coverage & 0x00FF)
        return UInt8(self.coverage >> 8)

    def is_state_machine(self) -> Bool:
        return self.format() == 1

    def tuple_index(self) -> UInt16:
        return self.tuple_idx

    def data(self) -> Bytes:
        """Raw payload following the 6-byte (OpenType) or 8-byte (AAT) header."""
        var t = self.sub.tail(self.header_len())
        return t.take()

    def kind(self) raises -> KernSubtableKind:
        var f = self.format()
        if f == 0:
            return KernSubtableKind.Format0(KernFormat0.parse(self.data()))
        if f == 1:
            return KernSubtableKind.Format1(self.data())
        if f == 2:
            return KernSubtableKind.Format2(KernFormat2.parse(self.sub.copy(), self.header_len()))
        if f == 3:
            return KernSubtableKind.Format3(self.data())
        raise Error(ERR_UNSUPPORTED)


union KernSubtableKind(Copyable):
    """Typed `kern` subtable body. Format 1 and 3 keep the raw AAT payload."""

    case Format0(KernFormat0)
    case Format1(Bytes)
    case Format2(KernFormat2)
    case Format3(Bytes)


struct KernPair(Copyable, ImplicitlyCopyable, Equatable):
    """Single kerning pair stored inside a `KernFormat0` subtable."""

    var left: UInt16
    var right: UInt16
    var value: Int16

    def __init__(out self, left: UInt16, right: UInt16, value: Int16):
        self.left = left
        self.right = right
        self.value = value

    def __eq__(self, o: KernPair) -> Bool:
        return self.left == o.left and self.right == o.right and self.value == o.value


struct KernFormat0(Copyable):
    """Zero-copy view of a validated `kern` Format 0 sorted pair array."""

    var pairs: Bytes
    var count: Int

    def __init__(out self, var pairs: Bytes, count: Int):
        self.pairs = pairs^
        self.count = count

    @staticmethod
    def parse(var body: Bytes) raises -> KernFormat0:
        var err = invalid_table(KERN)
        var c = body.u16(0)
        if not c:
            raise err^
        var count = Int(c.value())
        var pairs = body.slice(8, count * 6)
        if not pairs:
            raise err^
        return KernFormat0(pairs.take(), count)

    def len(self) -> Int:
        return self.count

    def is_empty(self) -> Bool:
        return self.count == 0

    def get(self, index: Int) -> Optional[KernPair]:
        if index < 0 or index >= self.count:
            return None
        var base = index * 6
        var l = self.pairs.u16(base)
        var r = self.pairs.u16(base + 2)
        var v = self.pairs.i16(base + 4)
        if not l or not r or not v:
            return None
        return Optional[KernPair](KernPair(l.value(), r.value(), v.value()))

    def pairs_list(self) -> List[KernPair]:
        var out = List[KernPair]()
        for i in range(self.count):
            var p = self.get(i)
            if not p:
                break
            out.append(p.take())
        return out^

    def kerning(self, left: UInt16, right: UInt16) -> Optional[Int16]:
        """Kerning adjustment in font units for `(left, right)`."""
        var needle = (UInt32(left) << 16) | UInt32(right)
        return search_kern_pairs(
            self.pairs.buf[], View(self.pairs.base, self.pairs.end), self.count, needle
        )


struct KernClassTable(Copyable):
    """Zero-copy class offset table inside a `KernFormat2` subtable."""

    var first_glyph_: UInt16
    var offsets: Bytes
    var count: Int

    def __init__(out self, first_glyph: UInt16, var offsets: Bytes, count: Int):
        self.first_glyph_ = first_glyph
        self.offsets = offsets^
        self.count = count

    @staticmethod
    def parse(var data: Bytes) raises -> KernClassTable:
        var err = invalid_table(KERN)
        var first = data.u16(0)
        var c = data.u16(2)
        if not first or not c:
            raise err^
        var count = Int(c.value())
        var offs = data.slice(4, count * 2)
        if not offs:
            raise err^
        return KernClassTable(first.value(), offs.take(), count)

    def first_glyph(self) -> UInt16:
        return self.first_glyph_

    def len(self) -> Int:
        return self.count

    def is_empty(self) -> Bool:
        return self.count == 0

    def value(self, gid: UInt16) -> Optional[UInt16]:
        """Raw byte-offset class entry for `gid`, or `None` outside the table range."""
        if gid < self.first_glyph_:
            return None
        var idx = Int(gid - self.first_glyph_)
        if idx >= self.count:
            return None
        return self.offsets.u16(idx * 2)


struct KernFormat2(Copyable):
    """Zero-copy view of a validated `kern` Format 2 two-dimensional class kerning array."""

    var subtable: Bytes
    var row_width: UInt16
    var left_class_table: KernClassTable
    var right_class_table: KernClassTable
    var array_offset: Int

    def __init__(
        out self,
        var subtable: Bytes,
        row_width: UInt16,
        var left_class_table: KernClassTable,
        var right_class_table: KernClassTable,
        array_offset: Int,
    ):
        self.subtable = subtable^
        self.row_width = row_width
        self.left_class_table = left_class_table^
        self.right_class_table = right_class_table^
        self.array_offset = array_offset

    @staticmethod
    def parse(var subtable: Bytes, header_len: Int) raises -> KernFormat2:
        var err = invalid_table(KERN)
        var body_opt = subtable.slice(header_len, 8)
        if not body_opt:
            raise err^
        var body = body_opt.take()
        var rw_opt = body.u16(0)
        var lo = body.u16(2)
        var ro = body.u16(4)
        var ao = body.u16(6)
        if not rw_opt or not lo or not ro or not ao:
            raise err^
        var row_width = rw_opt.value()
        var rw = Int(row_width)
        var body_end = header_len + 8
        var left_off = Int(lo.value())
        var right_off = Int(ro.value())
        var array_offset = Int(ao.value())
        var slen = subtable.len()
        if (
            rw == 0
            or (rw & 1) != 0
            or left_off < body_end
            or right_off < body_end
            or array_offset < body_end
            or array_offset >= slen
            or array_offset + rw > slen
        ):
            raise err^
        var lt_opt = subtable.tail(left_off)
        if not lt_opt:
            raise err^
        var left_class_table = KernClassTable.parse(lt_opt.take())
        var rt_opt = subtable.tail(right_off)
        if not rt_opt:
            raise err^
        var right_class_table = KernClassTable.parse(rt_opt.take())
        for i in range(left_class_table.count):
            var row_opt = left_class_table.offsets.u16(i * 2)
            if not row_opt:
                raise err^
            var row = Int(row_opt.value())
            if row < array_offset or row + rw > slen:
                raise err^
        for i in range(right_class_table.count):
            var col_opt = right_class_table.offsets.u16(i * 2)
            if not col_opt:
                raise err^
            var col = Int(col_opt.value())
            if (col & 1) != 0 or col + 2 > rw:
                raise err^
        return KernFormat2(subtable^, row_width, left_class_table^, right_class_table^, array_offset)

    def get_row_width(self) -> UInt16:
        return self.row_width

    def get_left_class_table(self) -> KernClassTable:
        return self.left_class_table.copy()

    def get_right_class_table(self) -> KernClassTable:
        return self.right_class_table.copy()

    def get_array_offset(self) -> Int:
        return self.array_offset

    def kerning(self, left: UInt16, right: UInt16) -> Optional[Int16]:
        """Kerning adjustment in font units for `(left, right)`, if present and in bounds."""
        var rw = Int(self.row_width)
        var lo = self.left_class_table.value(left)
        if not lo:
            return None
        var left_off = Int(lo.value())
        if left_off < self.array_offset or left_off + rw > self.subtable.len():
            return None
        var ro = self.right_class_table.value(right)
        var right_off = Int(ro.value()) if ro else 0
        if right_off + 2 > rw:
            return None
        return self.subtable.i16(left_off + right_off)
