# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/audit/gpos.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fail-closed static audit views for OpenType `GPOS` (lookup types 1 through 9).

Deviations (correctness-preserving): `Result` is `raise`; `Option<T>` is `Optional[T]`; the
Rust `[ValueRecord; 2]` is `Tuple[ValueRecord, ValueRecord]`; `PairSet` iteration is `get` plus
`len()`; `GlyphId` is `UInt16`; `FontRef` is `rune_font.sfnt.FontRef`.
"""
from rune_font.be import Tag, GPOS, ERR_UNSUPPORTED, ERR_OVERFLOW, invalid_table, u16_at
from rune_font.audit.slice import AuditSubtable, Bytes
from rune_font.audit.arrays import (
    Offset16Array,
    Subtables,
    RawSubtables,
    req_subtable,
    u16_array_at,
)
from rune_font.audit.layout import Coverage, ClassDef, FeatureList, LookupFlag, ScriptList
from rune_font.audit.variations import (
    FeatureVariations,
    LayoutHeader,
    parse_lookup_header,
    resolve_extension_type,
)
from rune_font.audit.context import SequenceContext, ChainedSequenceContext
from rune_font.audit.attach import CursivePos, MarkBasePos, MarkLigPos, MarkMarkPos
from rune_font.audit.value import ValueFormat, ValueRecord
from rune_font.sfnt import FontRef

comptime GPOS_SINGLE: UInt16 = 1
comptime GPOS_PAIR: UInt16 = 2
comptime GPOS_CURSIVE: UInt16 = 3
comptime GPOS_MARK_TO_BASE: UInt16 = 4
comptime GPOS_MARK_TO_LIG: UInt16 = 5
comptime GPOS_MARK_TO_MARK: UInt16 = 6
comptime GPOS_CONTEXT: UInt16 = 7
comptime GPOS_CHAIN_CONTEXT: UInt16 = 8
comptime GPOS_EXTENSION: UInt16 = 9


struct Gpos(Copyable):
    """Fail-closed audit view of an OpenType `GPOS` table (version 1.0 or 1.1)."""

    var header: LayoutHeader

    def __init__(out self, var header: LayoutHeader):
        self.header = header^

    @staticmethod
    def parse(var data: Bytes) raises -> Gpos:
        return Gpos(LayoutHeader.parse(data^, GPOS))

    @staticmethod
    def from_font(font: FontRef) raises -> Optional[Gpos]:
        """Parses the optional `GPOS` table from `font`, `None` when absent."""
        if not font.table_record(GPOS):
            return None
        var bytes = font.expect_table(GPOS)
        return Optional[Gpos](Gpos.parse(Bytes(bytes^)))

    def script_list(self) raises -> ScriptList:
        return ScriptList.parse(self.header.script_list.copy(), GPOS)

    def feature_list(self) raises -> FeatureList:
        return FeatureList.parse(self.header.feature_list.copy(), GPOS)

    def has_feature_variations(self) -> Bool:
        return Bool(self.header.feature_variations)

    def feature_variations(self) raises -> Optional[FeatureVariations]:
        if not self.header.feature_variations:
            return None
        var fv = self.header.feature_variations.value().copy()
        return Optional[FeatureVariations](FeatureVariations.parse(fv^, GPOS))

    def lookup_list(self) raises -> Offset16Array[GposLookup]:
        var count_opt = self.header.lookup_list.u16(0)
        if not count_opt:
            raise invalid_table(GPOS)
        var count = Int(count_opt.value())
        var offsets = u16_array_at(self.header.lookup_list, 2, count, GPOS)
        return Offset16Array[GposLookup](self.header.lookup_list.copy(), offsets^, count, GPOS)


struct GposLookup(AuditSubtable, Copyable, Movable):
    """Validated `GPOS` `Lookup` table header (subtables resolved lazily)."""

    var data: Bytes
    var lookup_type: UInt16
    var flag: LookupFlag
    var subtable_count: UInt16
    var mark_filtering_set: Optional[UInt16]

    def __init__(
        out self,
        var data: Bytes,
        lookup_type: UInt16,
        flag: LookupFlag,
        subtable_count: UInt16,
        mark_filtering_set: Optional[UInt16],
    ):
        self.data = data^
        self.lookup_type = lookup_type
        self.flag = flag
        self.subtable_count = subtable_count
        self.mark_filtering_set = mark_filtering_set

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> GposLookup:
        var h = parse_lookup_header(data.copy(), tag)
        return GposLookup(data.copy(), h.lookup_type, h.flag, h.subtable_count, h.mark_filtering_set)

    def get_lookup_type(self) -> UInt16:
        return self.lookup_type

    def lookup_flag(self) -> LookupFlag:
        return self.flag

    def get_mark_filtering_set(self) -> Optional[UInt16]:
        return self.mark_filtering_set

    def get_subtable_count(self) -> UInt16:
        return self.subtable_count

    def subtables(self) raises -> PositionSubtables:
        """Typed subtables of this lookup, unwrapping `ExtensionPos` (9)."""
        var is_ext = self.lookup_type == GPOS_EXTENSION
        var eff_type: UInt16 = self.lookup_type
        if is_ext:
            var resolved = resolve_extension_type(self.data.copy(), Int(self.subtable_count), GPOS_EXTENSION, GPOS)
            if not resolved:
                return PositionSubtables.EmptyExtension()
            eff_type = resolved.value()
        var raw = RawSubtables(self.data.copy(), Int(self.subtable_count), is_ext, GPOS)
        if eff_type == GPOS_SINGLE:
            return PositionSubtables.Single(Subtables[SinglePos](raw^))
        if eff_type == GPOS_PAIR:
            return PositionSubtables.Pair(Subtables[PairPos](raw^))
        if eff_type == GPOS_CURSIVE:
            return PositionSubtables.Cursive(Subtables[CursivePos](raw^))
        if eff_type == GPOS_MARK_TO_BASE:
            return PositionSubtables.MarkToBase(Subtables[MarkBasePos](raw^))
        if eff_type == GPOS_MARK_TO_LIG:
            return PositionSubtables.MarkToLig(Subtables[MarkLigPos](raw^))
        if eff_type == GPOS_MARK_TO_MARK:
            return PositionSubtables.MarkToMark(Subtables[MarkMarkPos](raw^))
        if eff_type == GPOS_CONTEXT:
            return PositionSubtables.Contextual(Subtables[SequenceContext](raw^))
        if eff_type == GPOS_CHAIN_CONTEXT:
            return PositionSubtables.ChainContextual(Subtables[ChainedSequenceContext](raw^))
        raise Error(ERR_UNSUPPORTED)


union PositionSubtables(Copyable):
    """Typed `GPOS` lookup subtable collection (`EmptyExtension` when an extension has no inner type)."""

    case EmptyExtension()
    case Single(Subtables[SinglePos])
    case Pair(Subtables[PairPos])
    case Cursive(Subtables[CursivePos])
    case MarkToBase(Subtables[MarkBasePos])
    case MarkToLig(Subtables[MarkLigPos])
    case MarkToMark(Subtables[MarkMarkPos])
    case Contextual(Subtables[SequenceContext])
    case ChainContextual(Subtables[ChainedSequenceContext])


struct SinglePosFormat1(Copyable):
    var data: Bytes
    var coverage: Coverage
    var value_format: ValueFormat
    var value: ValueRecord

    def __init__(out self, var data: Bytes, var coverage: Coverage, value_format: ValueFormat, value: ValueRecord):
        self.data = data^
        self.coverage = coverage^
        self.value_format = value_format
        self.value = value


struct SinglePosFormat2(Copyable):
    var data: Bytes
    var coverage: Coverage
    var value_format: ValueFormat
    var value_count: UInt16

    def __init__(out self, var data: Bytes, var coverage: Coverage, value_format: ValueFormat, value_count: UInt16):
        self.data = data^
        self.coverage = coverage^
        self.value_format = value_format
        self.value_count = value_count


union SinglePos(AuditSubtable, Copyable, Movable):
    """`GPOS` Type 1 `SinglePos` subtable (formats 1 and 2)."""

    case Format1(SinglePosFormat1)
    case Format2(SinglePosFormat2)

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> SinglePos:
        var err = invalid_table(tag)
        var fmt = data.u16(0)
        var cov_off = data.u16(2)
        if not fmt or not cov_off:
            raise err^
        var sub = req_subtable(data, Int(cov_off.value()), tag)
        var coverage: Coverage
        try:
            coverage = Coverage.parse(sub^)
        except:
            raise err^
        var vf_raw = data.u16(4)
        if not vf_raw:
            raise err^
        var value_format = ValueFormat.from_raw(vf_raw.value())
        var f = fmt.value()
        if f == 1:
            var value = ValueRecord.parse(data.copy(), 6, value_format)
            return SinglePos.Format1(SinglePosFormat1(data.copy(), coverage^, value_format, value))
        if f == 2:
            var vc = data.u16(6)
            if not vc:
                raise err^
            var len_bytes = Int(vc.value()) * value_format.byte_len()
            if not data.slice(8, len_bytes):
                raise err^
            return SinglePos.Format2(SinglePosFormat2(data.copy(), coverage^, value_format, vc.value()))
        raise Error(ERR_UNSUPPORTED)

    def coverage(self) -> Coverage:
        match self:
            case Self.Format1(f1):
                return f1.coverage.copy()
            case Self.Format2(f2):
                return f2.coverage.copy()

    def value_format(self) -> ValueFormat:
        match self:
            case Self.Format1(f1):
                return f1.value_format
            case Self.Format2(f2):
                return f2.value_format

    def data(self) -> Bytes:
        match self:
            case Self.Format1(f1):
                return f1.data.copy()
            case Self.Format2(f2):
                return f2.data.copy()

    def get(self, gid: UInt16) raises -> Optional[ValueRecord]:
        match self:
            case Self.Format1(f1):
                if not f1.coverage.get(gid):
                    return None
                return Optional[ValueRecord](f1.value)
            case Self.Format2(f2):
                var ci = f2.coverage.get(gid)
                if not ci:
                    return None
                if ci.value() >= f2.value_count:
                    raise invalid_table(GPOS)
                var off = 8 + Int(ci.value()) * f2.value_format.byte_len()
                return Optional[ValueRecord](ValueRecord.parse(f2.data.copy(), off, f2.value_format))


union PairPos(AuditSubtable, Copyable, Movable):
    """`GPOS` Type 2 `PairPos` subtable (formats 1 and 2)."""

    case Format1(PairPosFormat1)
    case Format2(PairPosFormat2)

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> PairPos:
        var fmt = data.u16(0)
        if not fmt:
            raise invalid_table(tag)
        if fmt.value() == 1:
            return PairPos.Format1(PairPosFormat1.parse(data, tag))
        if fmt.value() == 2:
            return PairPos.Format2(PairPosFormat2.parse(data, tag))
        raise Error(ERR_UNSUPPORTED)

    def coverage(self) -> Coverage:
        match self:
            case Self.Format1(f):
                return f.coverage.copy()
            case Self.Format2(f):
                return f.coverage.copy()


struct PairPosFormat1(Copyable):
    """`PairPos` Format 1 (explicit glyph pairs)."""

    var data: Bytes
    var coverage: Coverage
    var vf1: ValueFormat
    var vf2: ValueFormat
    var offsets: Bytes
    var count: Int

    def __init__(
        out self,
        var data: Bytes,
        var coverage: Coverage,
        vf1: ValueFormat,
        vf2: ValueFormat,
        var offsets: Bytes,
        count: Int,
    ):
        self.data = data^
        self.coverage = coverage^
        self.vf1 = vf1
        self.vf2 = vf2
        self.offsets = offsets^
        self.count = count

    @staticmethod
    def parse(data: Bytes, tag: Tag) raises -> PairPosFormat1:
        var err = invalid_table(tag)
        var cov_off = data.u16(2)
        if not cov_off:
            raise err^
        var sub = req_subtable(data, Int(cov_off.value()), tag)
        var coverage: Coverage
        try:
            coverage = Coverage.parse(sub^)
        except:
            raise err^
        var vf1_raw = data.u16(4)
        if not vf1_raw:
            raise err^
        var vf1 = ValueFormat.from_raw(vf1_raw.value())
        var vf2_raw = data.u16(6)
        if not vf2_raw:
            raise err^
        var vf2 = ValueFormat.from_raw(vf2_raw.value())
        var count = data.u16(8)
        if not count:
            raise err^
        var n = Int(count.value())
        var offsets = u16_array_at(data, 10, n, tag)
        return PairPosFormat1(data.copy(), coverage^, vf1, vf2, offsets^, n)

    def get_data(self) -> Bytes:
        return self.data.copy()

    def get_coverage(self) -> Coverage:
        return self.coverage.copy()

    def value_format1(self) -> ValueFormat:
        return self.vf1

    def value_format2(self) -> ValueFormat:
        return self.vf2

    def pair_set_count(self) -> Int:
        return self.count

    def pair_set(self, index: Int) raises -> PairSet:
        var err = invalid_table(GPOS)
        if index < 0 or index >= self.count:
            raise err^
        var off = self.offsets.u16(index * 2)
        if not off:
            raise err^
        var ps = req_subtable(self.data, Int(off.value()), GPOS)
        var cnt = ps.u16(0)
        if not cnt:
            raise err^
        var count = Int(cnt.value())
        var sz1 = self.vf1.byte_len()
        var sz2 = self.vf2.byte_len()
        var stride = 2 + sz1 + sz2
        var records_opt = ps.slice(2, count * stride)
        if not records_opt:
            raise err^
        return PairSet(ps^, records_opt.take(), count, stride, self.vf1, self.vf2, sz1)


struct PairSet(Copyable):
    """Validated `PairSet` record array for a single first glyph."""

    var data: Bytes
    var records: Bytes
    var count: Int
    var stride: Int
    var vf1: ValueFormat
    var vf2: ValueFormat
    var sz1: Int

    def __init__(
        out self,
        var data: Bytes,
        var records: Bytes,
        count: Int,
        stride: Int,
        vf1: ValueFormat,
        vf2: ValueFormat,
        sz1: Int,
    ):
        self.data = data^
        self.records = records^
        self.count = count
        self.stride = stride
        self.vf1 = vf1
        self.vf2 = vf2
        self.sz1 = sz1

    def get_data(self) -> Bytes:
        """Base for `ValueRecord` device/variation-index offsets inside this set (`PairPos` Format 1)."""
        return self.data.copy()

    def len(self) -> Int:
        return self.count

    def is_empty(self) -> Bool:
        return self.count == 0

    def get(self, index: Int) -> Optional[PairValueRecord]:
        if index < 0 or index >= self.count:
            return None
        var base = index * self.stride
        var second = self.records.u16(base)
        if not second:
            return None
        try:
            var v1 = ValueRecord.parse(self.records.copy(), base + 2, self.vf1)
            var v2 = ValueRecord.parse(self.records.copy(), base + 2 + self.sz1, self.vf2)
            return Optional[PairValueRecord](PairValueRecord(second.value(), v1, v2))
        except:
            return None

    def records_list(self) -> List[PairValueRecord]:
        var out = List[PairValueRecord]()
        for i in range(self.count):
            var r = self.get(i)
            if not r:
                break
            out.append(r.take())
        return out^


struct PairValueRecord(Copyable, ImplicitlyCopyable, Equatable):
    """Single entry inside a `PairSet`."""

    var second_glyph: UInt16
    var value1: ValueRecord
    var value2: ValueRecord

    def __init__(out self, second_glyph: UInt16, value1: ValueRecord, value2: ValueRecord):
        self.second_glyph = second_glyph
        self.value1 = value1
        self.value2 = value2

    def __eq__(self, o: PairValueRecord) -> Bool:
        return self.second_glyph == o.second_glyph and self.value1 == o.value1 and self.value2 == o.value2


struct PairPosFormat2(Copyable):
    """`PairPos` Format 2 (class-based pair adjustment matrix)."""

    var data: Bytes
    var coverage: Coverage
    var vf1: ValueFormat
    var vf2: ValueFormat
    var cd1: ClassDef
    var cd2: ClassDef
    var c1_count: UInt16
    var c2_count: UInt16
    var sz1: Int
    var cell_size: Int

    def __init__(
        out self,
        var data: Bytes,
        var coverage: Coverage,
        vf1: ValueFormat,
        vf2: ValueFormat,
        var cd1: ClassDef,
        var cd2: ClassDef,
        c1_count: UInt16,
        c2_count: UInt16,
        sz1: Int,
        cell_size: Int,
    ):
        self.data = data^
        self.coverage = coverage^
        self.vf1 = vf1
        self.vf2 = vf2
        self.cd1 = cd1^
        self.cd2 = cd2^
        self.c1_count = c1_count
        self.c2_count = c2_count
        self.sz1 = sz1
        self.cell_size = cell_size

    @staticmethod
    def parse(data: Bytes, tag: Tag) raises -> PairPosFormat2:
        var err = invalid_table(tag)
        var cov_off = data.u16(2)
        if not cov_off:
            raise err^
        var cov_sub = req_subtable(data, Int(cov_off.value()), tag)
        var coverage: Coverage
        try:
            coverage = Coverage.parse(cov_sub^)
        except:
            raise err^
        var vf1_raw = data.u16(4)
        if not vf1_raw:
            raise err^
        var vf1 = ValueFormat.from_raw(vf1_raw.value())
        var vf2_raw = data.u16(6)
        if not vf2_raw:
            raise err^
        var vf2 = ValueFormat.from_raw(vf2_raw.value())
        var cd1_off = data.u16(8)
        if not cd1_off:
            raise err^
        var cd1_sub = req_subtable(data, Int(cd1_off.value()), tag)
        var cd1: ClassDef
        try:
            cd1 = ClassDef.parse(cd1_sub^)
        except:
            raise err^
        var cd2_off = data.u16(10)
        if not cd2_off:
            raise err^
        var cd2_sub = req_subtable(data, Int(cd2_off.value()), tag)
        var cd2: ClassDef
        try:
            cd2 = ClassDef.parse(cd2_sub^)
        except:
            raise err^
        var c1_count = data.u16(12)
        var c2_count = data.u16(14)
        if not c1_count or not c2_count:
            raise err^
        var sz1 = vf1.byte_len()
        var cell_size = sz1 + vf2.byte_len()
        var total = Int(c1_count.value()) * Int(c2_count.value()) * cell_size
        if total > 0xFFFFFFFF:
            raise Error(ERR_OVERFLOW)
        if not data.slice(16, total):
            raise err^
        return PairPosFormat2(
            data.copy(),
            coverage^,
            vf1,
            vf2,
            cd1^,
            cd2^,
            c1_count.value(),
            c2_count.value(),
            sz1,
            cell_size,
        )

    def get_data(self) -> Bytes:
        return self.data.copy()

    def get_coverage(self) -> Coverage:
        return self.coverage.copy()

    def value_format1(self) -> ValueFormat:
        return self.vf1

    def value_format2(self) -> ValueFormat:
        return self.vf2

    def class_def1(self) -> ClassDef:
        return self.cd1.copy()

    def class_def2(self) -> ClassDef:
        return self.cd2.copy()

    def class1_count(self) -> UInt16:
        return self.c1_count

    def class2_count(self) -> UInt16:
        return self.c2_count

    def values(self, class1: UInt16, class2: UInt16) raises -> Tuple[ValueRecord, ValueRecord]:
        if class1 >= self.c1_count or class2 >= self.c2_count:
            raise invalid_table(GPOS)
        var idx = Int(class1) * Int(self.c2_count) + Int(class2)
        var off = 16 + idx * self.cell_size
        var v1 = ValueRecord.parse(self.data.copy(), off, self.vf1)
        var v2 = ValueRecord.parse(self.data.copy(), off + self.sz1, self.vf2)
        return (v1, v2)
