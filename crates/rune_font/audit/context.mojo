# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/audit/context.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""OpenType `SequenceContext` (formats 1-3) and `ChainedSequenceContext` (formats 1-3) audit views.

Deviations (correctness-preserving): `Result` is `raise`; `Cursor::read_u16().map_err(|_| err)`
is `_cur_u16(cur, tag)`; accessors are methods with the Rust names; the `SequenceLookupRecord`
struct lives in `slice.mojo` (see there). Rust `Cursor` is `audit.slice.Cursor`.
"""
from rune_font.be import Tag, ERR_UNSUPPORTED, invalid_table, u16_at
from rune_font.audit.slice import AuditSubtable, Bytes, Cursor, SequenceLookupRecord
from rune_font.audit.arrays import (
    Offset16Array,
    OptOffset16Array,
    SeqLookupArray,
    GlyphArray,
    U16Array,
    read_glyph_array,
    read_offset16_array,
    read_seq_lookup_array,
    read_u16_array,
    req_subtable,
    u16_array_at,
)
from rune_font.audit.layout import Coverage, ClassDef


def _cur_u16(mut cur: Cursor, tag: Tag) raises -> UInt16:
    var v = cur.read_u16()
    if not v:
        raise invalid_table(tag)
    return v.value()


def _header_u16(data: Bytes, off: Int, tag: Tag) raises -> UInt16:
    var v = data.u16(off)
    if not v:
        raise invalid_table(tag)
    return v.value()


def _coverage_at(data: Bytes, offset: UInt16, tag: Tag) raises -> Coverage:
    var sub = req_subtable(data, Int(offset), tag)
    try:
        return Coverage.parse(sub^)
    except:
        raise invalid_table(tag)


# ---------------------------------------------------------------------------
# SequenceContext
# ---------------------------------------------------------------------------


union SequenceContext(AuditSubtable, Copyable, Movable):
    """`SequenceContext` subtable (GSUB type 5 / GPOS type 7), formats 1 through 3."""

    case Format1(SequenceContextFormat1)
    case Format2(SequenceContextFormat2)
    case Format3(SequenceContextFormat3)

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> SequenceContext:
        return parse_sequence_context(data.copy(), tag)


def parse_sequence_context(data: Bytes, tag: Tag) raises -> SequenceContext:
    var fmt = data.u16(0)
    if not fmt:
        raise invalid_table(tag)
    var f = fmt.value()
    if f == 1:
        return SequenceContext.Format1(SequenceContextFormat1.parse(data, tag))
    if f == 2:
        return SequenceContext.Format2(SequenceContextFormat2.parse(data, tag))
    if f == 3:
        return SequenceContext.Format3(SequenceContextFormat3.parse(data, tag))
    raise Error(ERR_UNSUPPORTED)


struct SequenceContextFormat1(Copyable):
    """`SequenceContext` Format 1 (simple glyph contexts)."""

    var coverage_: Coverage
    var rule_sets: OptOffset16Array[SequenceRuleSet]

    def __init__(out self, var coverage: Coverage, var rule_sets: OptOffset16Array[SequenceRuleSet]):
        self.coverage_ = coverage^
        self.rule_sets = rule_sets^

    @staticmethod
    def parse(data: Bytes, tag: Tag) raises -> SequenceContextFormat1:
        var err = invalid_table(tag)
        var cov_off = data.u16(2)
        var count = data.u16(4)
        if not cov_off or not count:
            raise err^
        var coverage = _coverage_at(data, cov_off.value(), tag)
        var offsets = u16_array_at(data, 6, Int(count.value()), tag)
        return SequenceContextFormat1(
            coverage^,
            OptOffset16Array[SequenceRuleSet](data.copy(), offsets^, Int(count.value()), tag),
        )

    def coverage(self) -> Coverage:
        return self.coverage_.copy()

    def seq_rule_sets(self) -> OptOffset16Array[SequenceRuleSet]:
        return self.rule_sets.copy()


struct SequenceRuleSet(AuditSubtable, Copyable, Movable):
    """Set of `SequenceRule` entries for one initial glyph in `SequenceContextFormat1`."""

    var rules: Offset16Array[SequenceRule]

    def __init__(out self, var rules: Offset16Array[SequenceRule]):
        self.rules = rules^

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> SequenceRuleSet:
        var count = data.u16(0)
        if not count:
            raise invalid_table(tag)
        var c = Int(count.value())
        var offsets = u16_array_at(data, 2, c, tag)
        return SequenceRuleSet(Offset16Array[SequenceRule](data.copy(), offsets^, c, tag))

    def seq_rules(self) -> Offset16Array[SequenceRule]:
        return self.rules.copy()


struct SequenceRule(AuditSubtable, Copyable, Movable):
    """Single glyph-sequence rule (`glyphCount - 1` trailing glyphs plus nested lookups)."""

    var input_sequence_: GlyphArray
    var lookups: SeqLookupArray

    def __init__(out self, var input_sequence: GlyphArray, var lookups: SeqLookupArray):
        self.input_sequence_ = input_sequence^
        self.lookups = lookups^

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> SequenceRule:
        var cur = Cursor(data.copy())
        var glyph_count = _cur_u16(cur, tag)
        if glyph_count == 0:
            raise invalid_table(tag)
        var rest = Int(glyph_count) - 1
        var lookup_count = _cur_u16(cur, tag)
        var input_sequence = read_glyph_array(cur, rest, tag)
        var lookups = read_seq_lookup_array(cur, Int(lookup_count), tag)
        return SequenceRule(input_sequence^, lookups^)

    def input_sequence(self) -> GlyphArray:
        return self.input_sequence_.copy()

    def seq_lookup_records(self) -> SeqLookupArray:
        return self.lookups.copy()


struct SequenceContextFormat2(Copyable):
    """`SequenceContext` Format 2 (class-based glyph contexts)."""

    var coverage_: Coverage
    var class_def_: ClassDef
    var rule_sets: OptOffset16Array[ClassSequenceRuleSet]

    def __init__(
        out self,
        var coverage: Coverage,
        var class_def: ClassDef,
        var rule_sets: OptOffset16Array[ClassSequenceRuleSet],
    ):
        self.coverage_ = coverage^
        self.class_def_ = class_def^
        self.rule_sets = rule_sets^

    @staticmethod
    def parse(data: Bytes, tag: Tag) raises -> SequenceContextFormat2:
        var err = invalid_table(tag)
        var cov_off = data.u16(2)
        var cd_off = data.u16(4)
        var count = data.u16(6)
        if not cov_off or not cd_off or not count:
            raise err^
        var coverage = _coverage_at(data, cov_off.value(), tag)
        var cd_sub = req_subtable(data, Int(cd_off.value()), tag)
        var class_def: ClassDef
        try:
            class_def = ClassDef.parse(cd_sub^)
        except:
            raise err^
        var offsets = u16_array_at(data, 8, Int(count.value()), tag)
        return SequenceContextFormat2(
            coverage^,
            class_def^,
            OptOffset16Array[ClassSequenceRuleSet](data.copy(), offsets^, Int(count.value()), tag),
        )

    def coverage(self) -> Coverage:
        return self.coverage_.copy()

    def class_def(self) -> ClassDef:
        return self.class_def_.copy()

    def class_seq_rule_sets(self) -> OptOffset16Array[ClassSequenceRuleSet]:
        return self.rule_sets.copy()


struct ClassSequenceRuleSet(AuditSubtable, Copyable, Movable):
    """Set of `ClassSequenceRule` entries for one initial glyph class."""

    var rules: Offset16Array[ClassSequenceRule]

    def __init__(out self, var rules: Offset16Array[ClassSequenceRule]):
        self.rules = rules^

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> ClassSequenceRuleSet:
        var count = data.u16(0)
        if not count:
            raise invalid_table(tag)
        var c = Int(count.value())
        var offsets = u16_array_at(data, 2, c, tag)
        return ClassSequenceRuleSet(Offset16Array[ClassSequenceRule](data.copy(), offsets^, c, tag))

    def class_seq_rules(self) -> Offset16Array[ClassSequenceRule]:
        return self.rules.copy()


struct ClassSequenceRule(AuditSubtable, Copyable, Movable):
    """Single class-sequence rule (`glyphCount - 1` trailing class values plus nested lookups)."""

    var input_sequence_: U16Array
    var lookups: SeqLookupArray

    def __init__(out self, var input_sequence: U16Array, var lookups: SeqLookupArray):
        self.input_sequence_ = input_sequence^
        self.lookups = lookups^

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> ClassSequenceRule:
        var cur = Cursor(data.copy())
        var glyph_count = _cur_u16(cur, tag)
        if glyph_count == 0:
            raise invalid_table(tag)
        var rest = Int(glyph_count) - 1
        var lookup_count = _cur_u16(cur, tag)
        var input_sequence = read_u16_array(cur, rest, tag)
        var lookups = read_seq_lookup_array(cur, Int(lookup_count), tag)
        return ClassSequenceRule(input_sequence^, lookups^)

    def input_sequence(self) -> U16Array:
        return self.input_sequence_.copy()

    def seq_lookup_records(self) -> SeqLookupArray:
        return self.lookups.copy()


struct SequenceContextFormat3(Copyable):
    """`SequenceContext` Format 3 (coverage-based glyph contexts)."""

    var coverages_: Offset16Array[Coverage]
    var lookups: SeqLookupArray

    def __init__(out self, var coverages: Offset16Array[Coverage], var lookups: SeqLookupArray):
        self.coverages_ = coverages^
        self.lookups = lookups^

    @staticmethod
    def parse(data: Bytes, tag: Tag) raises -> SequenceContextFormat3:
        var cur = Cursor(data.copy())
        if not cur.skip(2):
            raise invalid_table(tag)
        var glyph_count = _cur_u16(cur, tag)
        var lookup_count = _cur_u16(cur, tag)
        var coverages = read_offset16_array[Coverage](data.copy(), cur, Int(glyph_count), tag)
        var lookups = read_seq_lookup_array(cur, Int(lookup_count), tag)
        return SequenceContextFormat3(coverages^, lookups^)

    def coverages(self) -> Offset16Array[Coverage]:
        return self.coverages_.copy()

    def seq_lookup_records(self) -> SeqLookupArray:
        return self.lookups.copy()


# ---------------------------------------------------------------------------
# ChainedSequenceContext
# ---------------------------------------------------------------------------


union ChainedSequenceContext(AuditSubtable, Copyable, Movable):
    """`ChainedSequenceContext` subtable (GSUB type 6 / GPOS type 8), formats 1 through 3."""

    case Format1(ChainedSequenceContextFormat1)
    case Format2(ChainedSequenceContextFormat2)
    case Format3(ChainedSequenceContextFormat3)

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> ChainedSequenceContext:
        return parse_chained_sequence_context(data.copy(), tag)


def parse_chained_sequence_context(data: Bytes, tag: Tag) raises -> ChainedSequenceContext:
    var fmt = data.u16(0)
    if not fmt:
        raise invalid_table(tag)
    var f = fmt.value()
    if f == 1:
        return ChainedSequenceContext.Format1(ChainedSequenceContextFormat1.parse(data, tag))
    if f == 2:
        return ChainedSequenceContext.Format2(ChainedSequenceContextFormat2.parse(data, tag))
    if f == 3:
        return ChainedSequenceContext.Format3(ChainedSequenceContextFormat3.parse(data, tag))
    raise Error(ERR_UNSUPPORTED)


struct ChainedSequenceContextFormat1(Copyable):
    """`ChainedSequenceContext` Format 1 (simple glyph contexts)."""

    var coverage_: Coverage
    var rule_sets: OptOffset16Array[ChainedSequenceRuleSet]

    def __init__(
        out self,
        var coverage: Coverage,
        var rule_sets: OptOffset16Array[ChainedSequenceRuleSet],
    ):
        self.coverage_ = coverage^
        self.rule_sets = rule_sets^

    @staticmethod
    def parse(data: Bytes, tag: Tag) raises -> ChainedSequenceContextFormat1:
        var err = invalid_table(tag)
        var cov_off = data.u16(2)
        var count = data.u16(4)
        if not cov_off or not count:
            raise err^
        var coverage = _coverage_at(data, cov_off.value(), tag)
        var offsets = u16_array_at(data, 6, Int(count.value()), tag)
        return ChainedSequenceContextFormat1(
            coverage^,
            OptOffset16Array[ChainedSequenceRuleSet](data.copy(), offsets^, Int(count.value()), tag),
        )

    def coverage(self) -> Coverage:
        return self.coverage_.copy()

    def chained_seq_rule_sets(self) -> OptOffset16Array[ChainedSequenceRuleSet]:
        return self.rule_sets.copy()


struct ChainedSequenceRuleSet(AuditSubtable, Copyable, Movable):
    """Set of `ChainedSequenceRule` entries for one initial glyph."""

    var rules: Offset16Array[ChainedSequenceRule]

    def __init__(out self, var rules: Offset16Array[ChainedSequenceRule]):
        self.rules = rules^

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> ChainedSequenceRuleSet:
        var count = data.u16(0)
        if not count:
            raise invalid_table(tag)
        var c = Int(count.value())
        var offsets = u16_array_at(data, 2, c, tag)
        return ChainedSequenceRuleSet(Offset16Array[ChainedSequenceRule](data.copy(), offsets^, c, tag))

    def chained_seq_rules(self) -> Offset16Array[ChainedSequenceRule]:
        return self.rules.copy()


struct ChainedSequenceRule(AuditSubtable, Copyable, Movable):
    """Single chained glyph-sequence rule."""

    var backtrack_: GlyphArray
    var input_: GlyphArray
    var lookahead_: GlyphArray
    var lookups: SeqLookupArray

    def __init__(
        out self,
        var backtrack: GlyphArray,
        var input: GlyphArray,
        var lookahead: GlyphArray,
        var lookups: SeqLookupArray,
    ):
        self.backtrack_ = backtrack^
        self.input_ = input^
        self.lookahead_ = lookahead^
        self.lookups = lookups^

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> ChainedSequenceRule:
        var cur = Cursor(data.copy())
        var bc = _cur_u16(cur, tag)
        var backtrack = read_glyph_array(cur, Int(bc), tag)
        var ic_raw = _cur_u16(cur, tag)
        if ic_raw == 0:
            raise invalid_table(tag)
        var input = read_glyph_array(cur, Int(ic_raw) - 1, tag)
        var lc = _cur_u16(cur, tag)
        var lookahead = read_glyph_array(cur, Int(lc), tag)
        var sc = _cur_u16(cur, tag)
        var lookups = read_seq_lookup_array(cur, Int(sc), tag)
        return ChainedSequenceRule(backtrack^, input^, lookahead^, lookups^)

    def backtrack_sequence(self) -> GlyphArray:
        return self.backtrack_.copy()

    def input_sequence(self) -> GlyphArray:
        return self.input_.copy()

    def lookahead_sequence(self) -> GlyphArray:
        return self.lookahead_.copy()

    def seq_lookup_records(self) -> SeqLookupArray:
        return self.lookups.copy()


struct ChainedSequenceContextFormat2(Copyable):
    """`ChainedSequenceContext` Format 2 (class-based glyph contexts)."""

    var coverage_: Coverage
    var backtrack_cd: ClassDef
    var input_cd: ClassDef
    var lookahead_cd: ClassDef
    var rule_sets: OptOffset16Array[ChainedClassSequenceRuleSet]

    def __init__(
        out self,
        var coverage: Coverage,
        var backtrack_cd: ClassDef,
        var input_cd: ClassDef,
        var lookahead_cd: ClassDef,
        var rule_sets: OptOffset16Array[ChainedClassSequenceRuleSet],
    ):
        self.coverage_ = coverage^
        self.backtrack_cd = backtrack_cd^
        self.input_cd = input_cd^
        self.lookahead_cd = lookahead_cd^
        self.rule_sets = rule_sets^

    @staticmethod
    def parse(data: Bytes, tag: Tag) raises -> ChainedSequenceContextFormat2:
        var err = invalid_table(tag)
        var coverage = _coverage_at(data, _header_u16(data, 2, tag), tag)
        var bt_sub = req_subtable(data, Int(_header_u16(data, 4, tag)), tag)
        var backtrack_cd: ClassDef
        var input_sub = req_subtable(data, Int(_header_u16(data, 6, tag)), tag)
        var input_cd: ClassDef
        var la_sub = req_subtable(data, Int(_header_u16(data, 8, tag)), tag)
        var lookahead_cd: ClassDef
        try:
            backtrack_cd = ClassDef.parse(bt_sub^)
            input_cd = ClassDef.parse(input_sub^)
            lookahead_cd = ClassDef.parse(la_sub^)
        except:
            raise err^
        var count = Int(_header_u16(data, 10, tag))
        var offsets = u16_array_at(data, 12, count, tag)
        return ChainedSequenceContextFormat2(
            coverage^,
            backtrack_cd^,
            input_cd^,
            lookahead_cd^,
            OptOffset16Array[ChainedClassSequenceRuleSet](data.copy(), offsets^, count, tag),
        )

    def coverage(self) -> Coverage:
        return self.coverage_.copy()

    def backtrack_class_def(self) -> ClassDef:
        return self.backtrack_cd.copy()

    def input_class_def(self) -> ClassDef:
        return self.input_cd.copy()

    def lookahead_class_def(self) -> ClassDef:
        return self.lookahead_cd.copy()

    def chained_class_seq_rule_sets(self) -> OptOffset16Array[ChainedClassSequenceRuleSet]:
        return self.rule_sets.copy()


struct ChainedClassSequenceRuleSet(AuditSubtable, Copyable, Movable):
    """Set of `ChainedClassSequenceRule` entries for one initial glyph class."""

    var rules: Offset16Array[ChainedClassSequenceRule]

    def __init__(out self, var rules: Offset16Array[ChainedClassSequenceRule]):
        self.rules = rules^

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> ChainedClassSequenceRuleSet:
        var count = data.u16(0)
        if not count:
            raise invalid_table(tag)
        var c = Int(count.value())
        var offsets = u16_array_at(data, 2, c, tag)
        return ChainedClassSequenceRuleSet(
            Offset16Array[ChainedClassSequenceRule](data.copy(), offsets^, c, tag)
        )

    def chained_class_seq_rules(self) -> Offset16Array[ChainedClassSequenceRule]:
        return self.rules.copy()


struct ChainedClassSequenceRule(AuditSubtable, Copyable, Movable):
    """Single chained class-sequence rule."""

    var backtrack_: U16Array
    var input_: U16Array
    var lookahead_: U16Array
    var lookups: SeqLookupArray

    def __init__(
        out self,
        var backtrack: U16Array,
        var input: U16Array,
        var lookahead: U16Array,
        var lookups: SeqLookupArray,
    ):
        self.backtrack_ = backtrack^
        self.input_ = input^
        self.lookahead_ = lookahead^
        self.lookups = lookups^

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> ChainedClassSequenceRule:
        var cur = Cursor(data.copy())
        var bc = _cur_u16(cur, tag)
        var backtrack = read_u16_array(cur, Int(bc), tag)
        var ic_raw = _cur_u16(cur, tag)
        if ic_raw == 0:
            raise invalid_table(tag)
        var input = read_u16_array(cur, Int(ic_raw) - 1, tag)
        var lc = _cur_u16(cur, tag)
        var lookahead = read_u16_array(cur, Int(lc), tag)
        var sc = _cur_u16(cur, tag)
        var lookups = read_seq_lookup_array(cur, Int(sc), tag)
        return ChainedClassSequenceRule(backtrack^, input^, lookahead^, lookups^)

    def backtrack_sequence(self) -> U16Array:
        return self.backtrack_.copy()

    def input_sequence(self) -> U16Array:
        return self.input_.copy()

    def lookahead_sequence(self) -> U16Array:
        return self.lookahead_.copy()

    def seq_lookup_records(self) -> SeqLookupArray:
        return self.lookups.copy()


struct ChainedSequenceContextFormat3(Copyable):
    """`ChainedSequenceContext` Format 3 (coverage-based glyph contexts)."""

    var backtrack_: Offset16Array[Coverage]
    var input_: Offset16Array[Coverage]
    var lookahead_: Offset16Array[Coverage]
    var lookups: SeqLookupArray

    def __init__(
        out self,
        var backtrack: Offset16Array[Coverage],
        var input: Offset16Array[Coverage],
        var lookahead: Offset16Array[Coverage],
        var lookups: SeqLookupArray,
    ):
        self.backtrack_ = backtrack^
        self.input_ = input^
        self.lookahead_ = lookahead^
        self.lookups = lookups^

    @staticmethod
    def parse(data: Bytes, tag: Tag) raises -> ChainedSequenceContextFormat3:
        var cur = Cursor(data.copy())
        if not cur.skip(2):
            raise invalid_table(tag)
        var bc = _cur_u16(cur, tag)
        var backtrack = read_offset16_array[Coverage](data.copy(), cur, Int(bc), tag)
        var ic = _cur_u16(cur, tag)
        var input = read_offset16_array[Coverage](data.copy(), cur, Int(ic), tag)
        var lc = _cur_u16(cur, tag)
        var lookahead = read_offset16_array[Coverage](data.copy(), cur, Int(lc), tag)
        var sc = _cur_u16(cur, tag)
        var lookups = read_seq_lookup_array(cur, Int(sc), tag)
        return ChainedSequenceContextFormat3(backtrack^, input^, lookahead^, lookups^)

    def backtrack_coverages(self) -> Offset16Array[Coverage]:
        return self.backtrack_.copy()

    def input_coverages(self) -> Offset16Array[Coverage]:
        return self.input_.copy()

    def lookahead_coverages(self) -> Offset16Array[Coverage]:
        return self.lookahead_.copy()

    def seq_lookup_records(self) -> SeqLookupArray:
        return self.lookups.copy()
