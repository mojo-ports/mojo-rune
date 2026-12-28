# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/audit/variations.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`FeatureVariations`, `FeatureTableSubstitution`, and shared `GSUB`/`GPOS` lookup header helpers.

Deviations (correctness-preserving): Rust iterators are replaced by `records()` (eager list)
and indexed `get`; `Result` is `raise`; `LayoutHeader` and `ParsedLookup` are plain structs.
"""
from rune_font.be import Tag, ERR_OVERFLOW, ERR_EOF, ERR_UNSUPPORTED, invalid_table, u16_at, u32_at
from rune_font.audit.slice import Bytes
from rune_font.audit.arrays import req_subtable, req_subtable_u32
from rune_font.audit.layout import Feature, LookupFlag


struct FeatureVariations(Copyable):
    """Validated OpenType `FeatureVariations` table (version 1.0)."""

    var data: Bytes
    var records: Bytes
    var count: Int
    var tag: Tag

    def __init__(out self, var data: Bytes, var records: Bytes, count: Int, tag: Tag):
        self.data = data^
        self.records = records^
        self.count = count
        self.tag = tag

    @staticmethod
    def parse(var data: Bytes, tag: Tag) raises -> FeatureVariations:
        var err = invalid_table(tag)
        if data.len() < 8:
            raise err^
        var v = data.u16(0)
        if not v:
            raise err^
        if v.value() != 1:
            raise Error(ERR_UNSUPPORTED)
        var raw_count = data.u32(4)
        if not raw_count:
            raise err^
        var count = Int(raw_count.value())
        var recs = data.slice(8, count * 8)
        if not recs:
            raise err^
        return FeatureVariations(data.copy(), recs.take(), count, tag)

    def len(self) -> Int:
        return self.count

    def is_empty(self) -> Bool:
        return self.count == 0

    def get(self, index: Int) -> Optional[FeatureVariationRecord]:
        if index < 0 or index >= self.count:
            return None
        var base = index * 8
        var cond = self.records.u32(base)
        var subst = self.records.u32(base + 4)
        if not cond or not subst:
            return None
        return Optional[FeatureVariationRecord](
            FeatureVariationRecord(self.data.copy(), cond.value(), subst.value(), self.tag)
        )

    def records_list(self) -> List[FeatureVariationRecord]:
        var out = List[FeatureVariationRecord]()
        for i in range(self.count):
            var r = self.get(i)
            if not r:
                break
            out.append(r.take())
        return out^


struct FeatureVariationRecord(Copyable):
    """Single record inside a `FeatureVariations` table."""

    var parent: Bytes
    var condition_set_offset_: UInt32
    var subst_offset: UInt32
    var tag: Tag

    def __init__(out self, var parent: Bytes, condition_set_offset: UInt32, subst_offset: UInt32, tag: Tag):
        self.parent = parent^
        self.condition_set_offset_ = condition_set_offset
        self.subst_offset = subst_offset
        self.tag = tag

    def condition_set_offset(self) -> UInt32:
        return self.condition_set_offset_

    def feature_table_substitution(self) raises -> Optional[FeatureTableSubstitution]:
        if self.subst_offset == 0:
            return None
        var slice = req_subtable_u32(self.parent, self.subst_offset, self.tag)
        return Optional[FeatureTableSubstitution](FeatureTableSubstitution.parse(slice^, self.tag))


struct FeatureTableSubstitution(Copyable):
    """Validated `FeatureTableSubstitution` table (version 1.0)."""

    var data: Bytes
    var records: Bytes
    var count: Int
    var tag: Tag

    def __init__(out self, var data: Bytes, var records: Bytes, count: Int, tag: Tag):
        self.data = data^
        self.records = records^
        self.count = count
        self.tag = tag

    @staticmethod
    def parse(var data: Bytes, tag: Tag) raises -> FeatureTableSubstitution:
        var err = invalid_table(tag)
        if data.len() < 6:
            raise err^
        var v = data.u16(0)
        if not v:
            raise err^
        if v.value() != 1:
            raise Error(ERR_UNSUPPORTED)
        var c = data.u16(4)
        if not c:
            raise err^
        var count = Int(c.value())
        var recs = data.slice(6, count * 6)
        if not recs:
            raise err^
        return FeatureTableSubstitution(data.copy(), recs.take(), count, tag)

    def len(self) -> Int:
        return self.count

    def is_empty(self) -> Bool:
        return self.count == 0

    def get(self, index: Int) -> Optional[FeatureTableSubstitutionRecord]:
        if index < 0 or index >= self.count:
            return None
        var base = index * 6
        var fi = self.records.u16(base)
        var ao = self.records.u32(base + 2)
        if not fi or not ao:
            return None
        return Optional[FeatureTableSubstitutionRecord](
            FeatureTableSubstitutionRecord(self.data.copy(), fi.value(), ao.value(), self.tag)
        )

    def records_list(self) -> List[FeatureTableSubstitutionRecord]:
        var out = List[FeatureTableSubstitutionRecord]()
        for i in range(self.count):
            var r = self.get(i)
            if not r:
                break
            out.append(r.take())
        return out^


struct FeatureTableSubstitutionRecord(Copyable):
    """Single alternate-feature mapping inside a `FeatureTableSubstitution`."""

    var parent: Bytes
    var feature_index_: UInt16
    var alternate_offset: UInt32
    var tag: Tag

    def __init__(out self, var parent: Bytes, feature_index: UInt16, alternate_offset: UInt32, tag: Tag):
        self.parent = parent^
        self.feature_index_ = feature_index
        self.alternate_offset = alternate_offset
        self.tag = tag

    def feature_index(self) -> UInt16:
        return self.feature_index_

    def alternate_feature(self) raises -> Feature:
        var slice = req_subtable_u32(self.parent, self.alternate_offset, self.tag)
        return Feature.parse(slice^, self.tag)


struct LayoutHeader(Copyable):
    """Top-level `GSUB`/`GPOS` header: the four table windows (`FeatureVariations` optional)."""

    var script_list: Bytes
    var feature_list: Bytes
    var lookup_list: Bytes
    var feature_variations: Optional[Bytes]

    def __init__(
        out self,
        var script_list: Bytes,
        var feature_list: Bytes,
        var lookup_list: Bytes,
        var feature_variations: Optional[Bytes],
    ):
        self.script_list = script_list^
        self.feature_list = feature_list^
        self.lookup_list = lookup_list^
        self.feature_variations = feature_variations^

    @staticmethod
    def parse(var data: Bytes, tag: Tag) raises -> LayoutHeader:
        var err = invalid_table(tag)
        if data.len() < 10:
            raise err^
        var v = data.u16(0)
        if not v:
            raise err^
        if v.value() != 1:
            raise Error(ERR_UNSUPPORTED)
        var minor = data.u16(2)
        if not minor:
            raise err^
        var so = data.u16(4)
        var fo = data.u16(6)
        var lo = data.u16(8)
        if not so or not fo or not lo:
            raise err^
        var script_list = req_subtable(data, Int(so.value()), tag)
        var feature_list = req_subtable(data, Int(fo.value()), tag)
        var lookup_list = req_subtable(data, Int(lo.value()), tag)
        var fv = Optional[Bytes]()
        if minor.value() >= 1:
            var fv_off = data.u32(10)
            if not fv_off:
                raise err^
            if fv_off.value() != 0:
                fv = Optional[Bytes](req_subtable_u32(data, fv_off.value(), tag))
        return LayoutHeader(script_list^, feature_list^, lookup_list^, fv^)


struct ParsedLookup(Copyable):
    var lookup_type: UInt16
    var flag: LookupFlag
    var subtable_count: UInt16
    var mark_filtering_set: Optional[UInt16]

    def __init__(
        out self,
        lookup_type: UInt16,
        flag: LookupFlag,
        subtable_count: UInt16,
        mark_filtering_set: Optional[UInt16],
    ):
        self.lookup_type = lookup_type
        self.flag = flag
        self.subtable_count = subtable_count
        self.mark_filtering_set = mark_filtering_set


def parse_lookup_header(data: Bytes, tag: Tag) raises -> ParsedLookup:
    var err = invalid_table(tag)
    var lt = data.u16(0)
    var fl = data.u16(2)
    var sc = data.u16(4)
    if not lt or not fl or not sc:
        raise err^
    var offsets_len = Int(sc.value()) * 2
    var mfs_off = 6 + offsets_len
    if mfs_off > data.len():
        raise err^
    var flag = LookupFlag(fl.value())
    var mfs = Optional[UInt16]()
    if flag.contains(LookupFlag.USE_MARK_FILTERING_SET()):
        var m = data.u16(mfs_off)
        if not m:
            raise err^
        mfs = Optional[UInt16](m.value())
    return ParsedLookup(lt.value(), flag, sc.value(), mfs)


def resolve_extension_type(lookup: Bytes, count: Int, ext_type: UInt16, tag: Tag) raises -> Optional[UInt16]:
    """Common inner lookup type of all `Extension` subtables, or `None` when `count == 0`."""
    var err = invalid_table(tag)
    if count == 0:
        return None
    var resolved = Optional[UInt16]()
    for i in range(count):
        var off = lookup.u16(6 + i * 2)
        if not off:
            raise err^
        var ext = req_subtable(lookup, Int(off.value()), tag)
        var fmt = ext.u16(0)
        if not fmt:
            raise err^
        if fmt.value() != 1:
            raise Error(ERR_UNSUPPORTED)
        var inner_type = ext.u16(2)
        if not inner_type:
            raise err^
        if inner_type.value() == 0 or inner_type.value() == ext_type:
            raise err^
        var inner_off = ext.u32(4)
        if not inner_off:
            raise err^
        _ = req_subtable_u32(ext, inner_off.value(), tag)
        if not resolved:
            resolved = Optional[UInt16](inner_type.value())
        elif resolved.value() != inner_type.value():
            raise err^
    return resolved
