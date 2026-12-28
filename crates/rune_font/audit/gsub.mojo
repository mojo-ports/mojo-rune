# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/audit/gsub.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fail-closed static audit views for OpenType `GSUB` (lookup types 1 through 8).

Deviations (correctness-preserving): `Result` is `raise`; `SingleSubst.apply` returns
`Optional[UInt16]` (glyph IDs are `UInt16`); the Rust wrapping add `gid + delta` is computed
as `(gid + delta) & 0xFFFF` on `Int`; `FontRef` is `rune_font.sfnt.FontRef`.
"""
from rune_font.be import Tag, GSUB, ERR_UNSUPPORTED, invalid_table
from rune_font.audit.slice import AuditSubtable, Bytes, Cursor
from rune_font.audit.arrays import (
    Offset16Array,
    GlyphArray,
    U16Array,
    Subtables,
    RawSubtables,
    read_glyph_array,
    read_offset16_array,
    req_subtable,
    u16_array_at,
)
from rune_font.audit.layout import Coverage, FeatureList, LookupFlag, ScriptList
from rune_font.audit.variations import (
    FeatureVariations,
    LayoutHeader,
    parse_lookup_header,
    resolve_extension_type,
)
from rune_font.audit.context import SequenceContext, ChainedSequenceContext
from rune_font.sfnt import FontRef

comptime GSUB_SINGLE: UInt16 = 1
comptime GSUB_MULTIPLE: UInt16 = 2
comptime GSUB_ALTERNATE: UInt16 = 3
comptime GSUB_LIGATURE: UInt16 = 4
comptime GSUB_CONTEXT: UInt16 = 5
comptime GSUB_CHAIN_CONTEXT: UInt16 = 6
comptime GSUB_EXTENSION: UInt16 = 7
comptime GSUB_REVERSE_CHAIN: UInt16 = 8


struct Gsub(Copyable):
    """Fail-closed audit view of an OpenType `GSUB` table (version 1.0 or 1.1)."""

    var header: LayoutHeader

    def __init__(out self, var header: LayoutHeader):
        self.header = header^

    @staticmethod
    def parse(var data: Bytes) raises -> Gsub:
        return Gsub(LayoutHeader.parse(data^, GSUB))

    @staticmethod
    def from_font(font: FontRef) raises -> Optional[Gsub]:
        """Parses the optional `GSUB` table from `font`, `None` when absent."""
        if not font.table_record(GSUB):
            return None
        var bytes = font.expect_table(GSUB)
        return Optional[Gsub](Gsub.parse(Bytes(bytes^)))

    def script_list(self) raises -> ScriptList:
        return ScriptList.parse(self.header.script_list.copy(), GSUB)

    def feature_list(self) raises -> FeatureList:
        return FeatureList.parse(self.header.feature_list.copy(), GSUB)

    def has_feature_variations(self) -> Bool:
        return Bool(self.header.feature_variations)

    def feature_variations(self) raises -> Optional[FeatureVariations]:
        if not self.header.feature_variations:
            return None
        var fv = self.header.feature_variations.value().copy()
        return Optional[FeatureVariations](FeatureVariations.parse(fv^, GSUB))

    def lookup_list(self) raises -> Offset16Array[GsubLookup]:
        var count_opt = self.header.lookup_list.u16(0)
        if not count_opt:
            raise invalid_table(GSUB)
        var count = Int(count_opt.value())
        var offsets = u16_array_at(self.header.lookup_list, 2, count, GSUB)
        return Offset16Array[GsubLookup](self.header.lookup_list.copy(), offsets^, count, GSUB)


struct GsubLookup(AuditSubtable, Copyable, Movable):
    """Validated `GSUB` `Lookup` table header (subtables resolved lazily)."""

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
    def parse_subtable(data: Bytes, tag: Tag) raises -> GsubLookup:
        var h = parse_lookup_header(data.copy(), tag)
        return GsubLookup(data.copy(), h.lookup_type, h.flag, h.subtable_count, h.mark_filtering_set)

    def get_lookup_type(self) -> UInt16:
        return self.lookup_type

    def lookup_flag(self) -> LookupFlag:
        return self.flag

    def get_mark_filtering_set(self) -> Optional[UInt16]:
        return self.mark_filtering_set

    def get_subtable_count(self) -> UInt16:
        return self.subtable_count

    def subtables(self) raises -> SubstitutionSubtables:
        """Typed subtables of this lookup, unwrapping `ExtensionSubst` (7)."""
        var is_ext = self.lookup_type == GSUB_EXTENSION
        var eff_type: UInt16 = self.lookup_type
        if is_ext:
            var resolved = resolve_extension_type(self.data.copy(), Int(self.subtable_count), GSUB_EXTENSION, GSUB)
            if not resolved:
                return SubstitutionSubtables.EmptyExtension()
            eff_type = resolved.value()
        var raw = RawSubtables(self.data.copy(), Int(self.subtable_count), is_ext, GSUB)
        if eff_type == GSUB_SINGLE:
            return SubstitutionSubtables.Single(Subtables[SingleSubst](raw^))
        if eff_type == GSUB_MULTIPLE:
            return SubstitutionSubtables.Multiple(Subtables[MultipleSubst](raw^))
        if eff_type == GSUB_ALTERNATE:
            return SubstitutionSubtables.Alternate(Subtables[AlternateSubst](raw^))
        if eff_type == GSUB_LIGATURE:
            return SubstitutionSubtables.Ligature(Subtables[LigatureSubst](raw^))
        if eff_type == GSUB_CONTEXT:
            return SubstitutionSubtables.Contextual(Subtables[SequenceContext](raw^))
        if eff_type == GSUB_CHAIN_CONTEXT:
            return SubstitutionSubtables.ChainContextual(Subtables[ChainedSequenceContext](raw^))
        if eff_type == GSUB_REVERSE_CHAIN:
            return SubstitutionSubtables.Reverse(Subtables[ReverseChainSingleSubst](raw^))
        raise Error(ERR_UNSUPPORTED)


union SubstitutionSubtables(Copyable):
    """Typed `GSUB` lookup subtable collection (`EmptyExtension` when an extension has no inner type)."""

    case EmptyExtension()
    case Single(Subtables[SingleSubst])
    case Multiple(Subtables[MultipleSubst])
    case Alternate(Subtables[AlternateSubst])
    case Ligature(Subtables[LigatureSubst])
    case Contextual(Subtables[SequenceContext])
    case ChainContextual(Subtables[ChainedSequenceContext])
    case Reverse(Subtables[ReverseChainSingleSubst])


struct SingleSubstFormat1(Copyable):
    var coverage: Coverage
    var delta_glyph_id: Int16

    def __init__(out self, var coverage: Coverage, delta_glyph_id: Int16):
        self.coverage = coverage^
        self.delta_glyph_id = delta_glyph_id


struct SingleSubstFormat2(Copyable):
    var coverage: Coverage
    var substitutes: GlyphArray

    def __init__(out self, var coverage: Coverage, var substitutes: GlyphArray):
        self.coverage = coverage^
        self.substitutes = substitutes^


union SingleSubst(AuditSubtable, Copyable, Movable):
    """`GSUB` Type 1 `SingleSubst` subtable (formats 1 and 2)."""

    case Format1(SingleSubstFormat1)
    case Format2(SingleSubstFormat2)

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> SingleSubst:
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
        var f = fmt.value()
        if f == 1:
            var d = data.i16(4)
            if not d:
                raise err^
            return SingleSubst.Format1(SingleSubstFormat1(coverage^, d.value()))
        if f == 2:
            var count = data.u16(4)
            if not count:
                raise err^
            var n = Int(count.value())
            var bytes = u16_array_at(data, 6, n, tag)
            return SingleSubst.Format2(SingleSubstFormat2(coverage^, GlyphArray(U16Array(bytes^, n))))
        raise Error(ERR_UNSUPPORTED)

    def coverage(self) -> Coverage:
        match self:
            case Self.Format1(f1):
                return f1.coverage.copy()
            case Self.Format2(f2):
                return f2.coverage.copy()

    def apply(self, gid: UInt16) raises -> Optional[UInt16]:
        """Maps `gid` through this subtable; raises if a covered Format 2 index is missing."""
        match self:
            case Self.Format1(f1):
                if not f1.coverage.get(gid):
                    return None
                return Optional[UInt16](UInt16((Int(gid) + Int(f1.delta_glyph_id)) & 0xFFFF))
            case Self.Format2(f2):
                var ci = f2.coverage.get(gid)
                if not ci:
                    return None
                var sub = f2.substitutes.get(Int(ci.value()))
                if not sub:
                    raise invalid_table(GSUB)
                return sub


def parse_glyph_list_at(parent: Bytes, offsets: Bytes, count: Int, index: Int) raises -> GlyphArray:
    """Sequence (`MultipleSubst`) or alternate set (`AlternateSubst`) at `index`."""
    var err = invalid_table(GSUB)
    if index < 0 or index >= count:
        raise err^
    var off = offsets.u16(index * 2)
    if not off:
        raise err^
    var slice = req_subtable(parent, Int(off.value()), GSUB)
    var n = slice.u16(0)
    if not n:
        raise err^
    var nn = Int(n.value())
    var bytes = u16_array_at(slice, 2, nn, GSUB)
    return GlyphArray(U16Array(bytes^, nn))


struct MultipleSubst(AuditSubtable, Copyable, Movable):
    """`GSUB` Type 2 `MultipleSubst` Format 1 subtable."""

    var data: Bytes
    var coverage_: Coverage
    var offsets: Bytes
    var count: Int

    def __init__(out self, var data: Bytes, var coverage: Coverage, var offsets: Bytes, count: Int):
        self.data = data^
        self.coverage_ = coverage^
        self.offsets = offsets^
        self.count = count

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> MultipleSubst:
        var err = invalid_table(tag)
        var fmt = data.u16(0)
        if not fmt:
            raise err^
        if fmt.value() != 1:
            raise Error(ERR_UNSUPPORTED)
        var cov_off = data.u16(2)
        if not cov_off:
            raise err^
        var sub = req_subtable(data, Int(cov_off.value()), tag)
        var coverage: Coverage
        try:
            coverage = Coverage.parse(sub^)
        except:
            raise err^
        var count = data.u16(4)
        if not count:
            raise err^
        var n = Int(count.value())
        var offsets = u16_array_at(data, 6, n, tag)
        return MultipleSubst(data.copy(), coverage^, offsets^, n)

    def coverage(self) -> Coverage:
        return self.coverage_.copy()

    def sequence_count(self) -> Int:
        return self.count

    def sequence(self, index: Int) raises -> GlyphArray:
        return parse_glyph_list_at(self.data.copy(), self.offsets.copy(), self.count, index)


struct AlternateSubst(AuditSubtable, Copyable, Movable):
    """`GSUB` Type 3 `AlternateSubst` Format 1 subtable."""

    var data: Bytes
    var coverage_: Coverage
    var offsets: Bytes
    var count: Int

    def __init__(out self, var data: Bytes, var coverage: Coverage, var offsets: Bytes, count: Int):
        self.data = data^
        self.coverage_ = coverage^
        self.offsets = offsets^
        self.count = count

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> AlternateSubst:
        var err = invalid_table(tag)
        var fmt = data.u16(0)
        if not fmt:
            raise err^
        if fmt.value() != 1:
            raise Error(ERR_UNSUPPORTED)
        var cov_off = data.u16(2)
        if not cov_off:
            raise err^
        var sub = req_subtable(data, Int(cov_off.value()), tag)
        var coverage: Coverage
        try:
            coverage = Coverage.parse(sub^)
        except:
            raise err^
        var count = data.u16(4)
        if not count:
            raise err^
        var n = Int(count.value())
        var offsets = u16_array_at(data, 6, n, tag)
        return AlternateSubst(data.copy(), coverage^, offsets^, n)

    def coverage(self) -> Coverage:
        return self.coverage_.copy()

    def alternate_set_count(self) -> Int:
        return self.count

    def alternate_set(self, index: Int) raises -> GlyphArray:
        return parse_glyph_list_at(self.data.copy(), self.offsets.copy(), self.count, index)


struct Ligature(AuditSubtable, Copyable, Movable):
    """Single ligature record (`componentCount - 1` trailing component glyph IDs)."""

    var ligature_glyph_: UInt16
    var components: GlyphArray

    def __init__(out self, ligature_glyph: UInt16, var components: GlyphArray):
        self.ligature_glyph_ = ligature_glyph
        self.components = components^

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> Ligature:
        var err = invalid_table(tag)
        var lg = data.u16(0)
        var cc = data.u16(2)
        if not lg or not cc or cc.value() == 0:
            raise err^
        var comp_count = Int(cc.value()) - 1
        var bytes = u16_array_at(data, 4, comp_count, tag)
        return Ligature(lg.value(), GlyphArray(U16Array(bytes^, comp_count)))

    def ligature_glyph(self) -> UInt16:
        return self.ligature_glyph_

    def component_glyph_ids(self) -> GlyphArray:
        return self.components.copy()


struct LigatureSet(AuditSubtable, Copyable, Movable):
    """Set of `Ligature` entries beginning with one covered glyph."""

    var ligs: Offset16Array[Ligature]

    def __init__(out self, var ligs: Offset16Array[Ligature]):
        self.ligs = ligs^

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> LigatureSet:
        var count = data.u16(0)
        if not count:
            raise invalid_table(tag)
        var n = Int(count.value())
        var offsets = u16_array_at(data, 2, n, tag)
        return LigatureSet(Offset16Array[Ligature](data.copy(), offsets^, n, tag))

    def ligatures(self) -> Offset16Array[Ligature]:
        return self.ligs.copy()


struct LigatureSubst(AuditSubtable, Copyable, Movable):
    """`GSUB` Type 4 `LigatureSubst` Format 1 subtable."""

    var coverage_: Coverage
    var sets: Offset16Array[LigatureSet]

    def __init__(out self, var coverage: Coverage, var sets: Offset16Array[LigatureSet]):
        self.coverage_ = coverage^
        self.sets = sets^

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> LigatureSubst:
        var err = invalid_table(tag)
        var fmt = data.u16(0)
        if not fmt:
            raise err^
        if fmt.value() != 1:
            raise Error(ERR_UNSUPPORTED)
        var cov_off = data.u16(2)
        if not cov_off:
            raise err^
        var sub = req_subtable(data, Int(cov_off.value()), tag)
        var coverage: Coverage
        try:
            coverage = Coverage.parse(sub^)
        except:
            raise err^
        var count = data.u16(4)
        if not count:
            raise err^
        var n = Int(count.value())
        var offsets = u16_array_at(data, 6, n, tag)
        return LigatureSubst(coverage^, Offset16Array[LigatureSet](data.copy(), offsets^, n, tag))

    def coverage(self) -> Coverage:
        return self.coverage_.copy()

    def ligature_sets(self) -> Offset16Array[LigatureSet]:
        return self.sets.copy()


struct ReverseChainSingleSubst(AuditSubtable, Copyable, Movable):
    """`GSUB` Type 8 `ReverseChainSingleSubst` Format 1 subtable."""

    var coverage_: Coverage
    var backtrack: Offset16Array[Coverage]
    var lookahead: Offset16Array[Coverage]
    var substitutes: GlyphArray

    def __init__(
        out self,
        var coverage: Coverage,
        var backtrack: Offset16Array[Coverage],
        var lookahead: Offset16Array[Coverage],
        var substitutes: GlyphArray,
    ):
        self.coverage_ = coverage^
        self.backtrack = backtrack^
        self.lookahead = lookahead^
        self.substitutes = substitutes^

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> ReverseChainSingleSubst:
        var err = invalid_table(tag)
        var cur = Cursor(data.copy())
        var fmt = cur.read_u16()
        if not fmt:
            raise err^
        if fmt.value() != 1:
            raise Error(ERR_UNSUPPORTED)
        var cov_off = cur.read_u16()
        if not cov_off:
            raise err^
        var sub = req_subtable(data, Int(cov_off.value()), tag)
        var coverage: Coverage
        try:
            coverage = Coverage.parse(sub^)
        except:
            raise err^
        var bc = cur.read_u16()
        if not bc:
            raise err^
        var backtrack = read_offset16_array[Coverage](data.copy(), cur, Int(bc.value()), tag)
        var lc = cur.read_u16()
        if not lc:
            raise err^
        var lookahead = read_offset16_array[Coverage](data.copy(), cur, Int(lc.value()), tag)
        var sc = cur.read_u16()
        if not sc:
            raise err^
        var substitutes = read_glyph_array(cur, Int(sc.value()), tag)
        return ReverseChainSingleSubst(coverage^, backtrack^, lookahead^, substitutes^)

    def coverage(self) -> Coverage:
        return self.coverage_.copy()

    def backtrack_coverages(self) -> Offset16Array[Coverage]:
        return self.backtrack.copy()

    def lookahead_coverages(self) -> Offset16Array[Coverage]:
        return self.lookahead.copy()

    def substitute_glyph_ids(self) -> GlyphArray:
        return self.substitutes.copy()
