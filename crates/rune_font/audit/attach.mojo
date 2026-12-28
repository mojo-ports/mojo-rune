# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/audit/attach.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`GPOS` attachment subtable audit views (`CursivePos`, `MarkBasePos`, `MarkLigPos`, `MarkMarkPos`).

Deviation: Rust's `Coverage::parse(..).map_err(|_| err)` is a `try`/`except` that re-raises
`InvalidTable(tag)`. Accessors are methods with `get_` prefixes where they clash with fields.
"""
from rune_font.be import Tag, ERR_OVERFLOW, ERR_UNSUPPORTED, invalid_table, u16_at
from rune_font.audit.slice import Bytes, AuditSubtable
from rune_font.audit.arrays import req_subtable
from rune_font.audit.layout import Coverage


def _coverage_at(data: Bytes, offset: UInt16, tag: Tag) raises -> Coverage:
    var sub = req_subtable(data, Int(offset), tag)
    try:
        return Coverage.parse(sub^)
    except:
        raise invalid_table(tag)


def _header_u16(data: Bytes, off: Int, tag: Tag) raises -> UInt16:
    var v = data.u16(off)
    if not v:
        raise invalid_table(tag)
    return v.value()


struct CursivePos(AuditSubtable, Copyable, Movable):
    """`GPOS` Type 3 `CursivePos` Format 1 subtable."""

    var coverage_: Coverage
    var records: Bytes
    var count: Int

    def __init__(out self, var coverage: Coverage, var records: Bytes, count: Int):
        self.coverage_ = coverage^
        self.records = records^
        self.count = count

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> CursivePos:
        var err = invalid_table(tag)
        var fmt = data.u16(0)
        if not fmt:
            raise err^
        if fmt.value() != 1:
            raise Error(ERR_UNSUPPORTED)
        var coverage = _coverage_at(data, _header_u16(data, 2, tag), tag)
        var count = Int(_header_u16(data, 4, tag))
        var recs = data.slice(6, count * 4)
        if not recs:
            raise err^
        return CursivePos(coverage^, recs.take(), count)

    def coverage(self) -> Coverage:
        return self.coverage_.copy()

    def entry_exit_count(self) -> Int:
        return self.count

    def entry_exit(self, index: Int) -> Optional[Tuple[UInt16, UInt16]]:
        if index < 0 or index >= self.count:
            return None
        var base = index * 4
        var a = self.records.u16(base)
        var b = self.records.u16(base + 2)
        if not a or not b:
            return None
        return Optional[Tuple[UInt16, UInt16]]((a.value(), b.value()))


struct MarkAttachHeader(Copyable):
    var cov1: Coverage
    var cov2: Coverage
    var mark_class_count: UInt16
    var array1_offset: UInt16
    var array2_offset: UInt16

    def __init__(
        out self,
        var cov1: Coverage,
        var cov2: Coverage,
        mark_class_count: UInt16,
        array1_offset: UInt16,
        array2_offset: UInt16,
    ):
        self.cov1 = cov1^
        self.cov2 = cov2^
        self.mark_class_count = mark_class_count
        self.array1_offset = array1_offset
        self.array2_offset = array2_offset

    @staticmethod
    def parse(data: Bytes, is_lig: Bool, tag: Tag) raises -> MarkAttachHeader:
        var fmt = _header_u16(data, 0, tag)
        if fmt != 1:
            raise Error(ERR_UNSUPPORTED)
        var cov1 = _coverage_at(data, _header_u16(data, 2, tag), tag)
        var cov2 = _coverage_at(data, _header_u16(data, 4, tag), tag)
        var mcc = _header_u16(data, 6, tag)
        var a1 = _header_u16(data, 8, tag)
        var a2 = _header_u16(data, 10, tag)
        var arr1 = req_subtable(data, Int(a1), tag)
        var mark_count = Int(_header_u16(arr1, 0, tag))
        if not arr1.slice(2, mark_count * 4):
            raise invalid_table(tag)
        var arr2 = req_subtable(data, Int(a2), tag)
        if is_lig:
            var lig_count = Int(_header_u16(arr2, 0, tag))
            var offs_opt = arr2.slice(2, lig_count * 2)
            if not offs_opt:
                raise invalid_table(tag)
            var offs = offs_opt.take()
            for i in range(lig_count):
                var attach = req_subtable(arr2, Int(_header_u16(offs, i * 2, tag)), tag)
                _validate_anchor_matrix(attach, mcc, tag)
        else:
            _validate_anchor_matrix(arr2, mcc, tag)
        return MarkAttachHeader(cov1^, cov2^, mcc, a1, a2)


def _validate_anchor_matrix(data: Bytes, mark_class_count: UInt16, tag: Tag) raises:
    var rows = Int(_header_u16(data, 0, tag))
    var bytes = rows * Int(mark_class_count) * 2
    if not data.slice(2, bytes):
        raise invalid_table(tag)


struct MarkBasePos(AuditSubtable, Copyable, Movable):
    """`GPOS` Type 4 `MarkBasePos` Format 1 subtable."""

    var h: MarkAttachHeader

    def __init__(out self, var h: MarkAttachHeader):
        self.h = h^

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> MarkBasePos:
        return MarkBasePos(MarkAttachHeader.parse(data, False, tag))

    def mark_coverage(self) -> Coverage:
        return self.h.cov1.copy()

    def base_coverage(self) -> Coverage:
        return self.h.cov2.copy()

    def mark_class_count(self) -> UInt16:
        return self.h.mark_class_count

    def mark_array_offset(self) -> UInt16:
        return self.h.array1_offset

    def base_array_offset(self) -> UInt16:
        return self.h.array2_offset


struct MarkLigPos(AuditSubtable, Copyable, Movable):
    """`GPOS` Type 5 `MarkLigPos` Format 1 subtable."""

    var h: MarkAttachHeader

    def __init__(out self, var h: MarkAttachHeader):
        self.h = h^

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> MarkLigPos:
        return MarkLigPos(MarkAttachHeader.parse(data, True, tag))

    def mark_coverage(self) -> Coverage:
        return self.h.cov1.copy()

    def ligature_coverage(self) -> Coverage:
        return self.h.cov2.copy()

    def mark_class_count(self) -> UInt16:
        return self.h.mark_class_count

    def mark_array_offset(self) -> UInt16:
        return self.h.array1_offset

    def ligature_array_offset(self) -> UInt16:
        return self.h.array2_offset


struct MarkMarkPos(AuditSubtable, Copyable, Movable):
    """`GPOS` Type 6 `MarkMarkPos` Format 1 subtable."""

    var h: MarkAttachHeader

    def __init__(out self, var h: MarkAttachHeader):
        self.h = h^

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> MarkMarkPos:
        return MarkMarkPos(MarkAttachHeader.parse(data, False, tag))

    def mark1_coverage(self) -> Coverage:
        return self.h.cov1.copy()

    def mark2_coverage(self) -> Coverage:
        return self.h.cov2.copy()

    def mark_class_count(self) -> UInt16:
        return self.h.mark_class_count

    def mark1_array_offset(self) -> UInt16:
        return self.h.array1_offset

    def mark2_array_offset(self) -> UInt16:
        return self.h.array2_offset
