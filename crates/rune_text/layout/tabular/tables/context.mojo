# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/tabular/tables/context.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fail-closed matching for OpenType contextual and chained lookups."""
from std.collections import List

from rune_font.audit.arrays import GlyphArray, Offset16Array, SeqLookupArray, U16Array
from rune_font.audit.context import ChainedSequenceContext, SequenceContext
from rune_font.audit.layout import ClassDef, Coverage, LookupFlag

from rune_text.layout.tabular.tables.run import GlyphMatcher, RunState, matcher_matches


def _append_glyphs(mut out: List[GlyphMatcher], values: GlyphArray):
    for i in range(values.len()):
        var glyph = values.get(i)
        if not glyph:
            return
        out.append(GlyphMatcher.Glyph(glyph.value()))


def _append_classes(mut out: List[GlyphMatcher], values: U16Array, class_def: ClassDef):
    for i in range(values.len()):
        var class_id = values.get(i)
        if not class_id:
            return
        out.append(GlyphMatcher.Class(class_def.copy(), class_id.value()))


def _append_coverages(mut out: List[GlyphMatcher], values: Offset16Array[Coverage]) raises:
    for i in range(values.len()):
        var coverage = values.get(i)
        out.append(GlyphMatcher.Coverage(coverage.copy()))


def _matches_seq(state: RunState, pos: Int, values: List[GlyphMatcher], direction: Int) -> Bool:
    for i in range(len(values)):
        var at = pos + direction * i
        if at < 0 or at >= state.len() or not state.pos_matches(at, values[i].copy()):
            return False
    return True


def _symmetric_seq(state: RunState, pos: Int, values: List[GlyphMatcher], direction: Int) -> Bool:
    for i in range(len(values)):
        var at = pos + direction * i
        if at < 0 or at >= state.len() or not state.digit_symmetric_match(at, values[i].copy()):
            return False
    return True


def _check_rule(
    state: RunState,
    pos: Int,
    first: GlyphMatcher,
    backtrack: List[GlyphMatcher],
    rest: List[GlyphMatcher],
    lookahead: List[GlyphMatcher],
    records: SeqLookupArray,
    mut nested_out: List[Tuple[Int, UInt16]],
) -> Bool:
    # A rule whose context runs beyond the sequence cannot match.
    var win_start = pos - len(backtrack)
    var input_len = 1 + len(rest)
    var win_end = pos + input_len + len(lookahead)
    if win_start < 0 or win_end > state.len():
        return True
    if not _matches_seq(state, pos - 1, backtrack, -1):
        return True
    if not _matches_seq(state, pos + 1, rest, 1):
        return True
    if not _matches_seq(state, pos + input_len, lookahead, 1):
        return True

    var overlaps_digit = state.has_digit_in(win_start, win_end)
    if overlaps_digit:
        if not _symmetric_seq(state, pos - 1, backtrack, -1):
            return False
        if not state.digit_symmetric_match(pos, first):
            return False
        if not _symmetric_seq(state, pos + 1, rest, 1):
            return False
        if not _symmetric_seq(state, pos + input_len, lookahead, 1):
            return False

    for i in range(records.len()):
        var record = records.get(i)
        if not record:
            return False
        var target = pos + Int(record.value().sequence_index)
        if target < 0 or target >= state.len() or state.digit_slot[target]:
            return False
        nested_out.append((target, record.value().lookup_list_index))
    return True


def _flag_skip(flag: LookupFlag) -> Bool:
    return flag.skips_base_or_ligature()


def check_sequence_context(
    ctx: SequenceContext,
    flag: LookupFlag,
    state: RunState,
    mut nested_out: List[Tuple[Int, UInt16]],
) raises -> Bool:
    match ctx:
        case SequenceContext.Format1(f1):
            var coverage = f1.coverage()
            var sets = f1.seq_rule_sets()
            for pos in range(state.len()):
                for gi in range(state.pos_glyphs[pos].len()):
                    var glyph = state.pos_glyphs[pos].get(gi)
                    var ci = coverage.get(glyph)
                    if not ci:
                        continue
                    if _flag_skip(flag):
                        return False
                    var set = sets.get(Int(ci.value()))
                    if not set:
                        continue
                    var rules = set.value().seq_rules()
                    for ri in range(rules.len()):
                        var rule = rules.get(ri)
                        var rest = List[GlyphMatcher]()
                        _append_glyphs(rest, rule.input_sequence())
                        var empty = List[GlyphMatcher]()
                        if not _check_rule(state, pos, GlyphMatcher.Glyph(glyph), empty, rest, empty, rule.seq_lookup_records(), nested_out):
                            return False
            return True
        case SequenceContext.Format2(f2):
            var coverage = f2.coverage()
            var class_def = f2.class_def()
            var sets = f2.class_seq_rule_sets()
            for pos in range(state.len()):
                var seen = List[UInt16]()
                for gi in range(state.pos_glyphs[pos].len()):
                    var glyph = state.pos_glyphs[pos].get(gi)
                    if not coverage.contains(glyph):
                        continue
                    if _flag_skip(flag):
                        return False
                    var class_id = class_def.get(glyph)
                    var duplicate = False
                    for si in range(len(seen)):
                        if seen[si] == class_id:
                            duplicate = True
                    if duplicate:
                        continue
                    seen.append(class_id)
                    var set = sets.get(Int(class_id))
                    if not set:
                        continue
                    var first = GlyphMatcher.CoveredClass(coverage.copy(), class_def.copy(), class_id)
                    var rules = set.value().class_seq_rules()
                    for ri in range(rules.len()):
                        var rule = rules.get(ri)
                        var rest = List[GlyphMatcher]()
                        _append_classes(rest, rule.input_sequence(), class_def)
                        var empty = List[GlyphMatcher]()
                        if not _check_rule(state, pos, first, empty, rest, empty, rule.seq_lookup_records(), nested_out):
                            return False
            return True
        case SequenceContext.Format3(f3):
            var coverages = f3.coverages()
            var seq = List[GlyphMatcher]()
            _append_coverages(seq, coverages)
            if len(seq) == 0:
                return False
            var first = seq[0].copy()
            var rest = List[GlyphMatcher]()
            for i in range(1, len(seq)):
                rest.append(seq[i].copy())
            for pos in range(state.len()):
                if not state.pos_matches(pos, first.copy()):
                    continue
                if _flag_skip(flag):
                    return False
                var empty = List[GlyphMatcher]()
                if not _check_rule(state, pos, first, empty, rest, empty, f3.seq_lookup_records(), nested_out):
                    return False
            return True


def check_chained_context(
    ctx: ChainedSequenceContext,
    flag: LookupFlag,
    state: RunState,
    mut nested_out: List[Tuple[Int, UInt16]],
) raises -> Bool:
    match ctx:
        case ChainedSequenceContext.Format1(f1):
            var coverage = f1.coverage()
            var sets = f1.chained_seq_rule_sets()
            for pos in range(state.len()):
                for gi in range(state.pos_glyphs[pos].len()):
                    var glyph = state.pos_glyphs[pos].get(gi)
                    var ci = coverage.get(glyph)
                    if not ci:
                        continue
                    if _flag_skip(flag):
                        return False
                    var set = sets.get(Int(ci.value()))
                    if not set:
                        continue
                    var rules = set.value().chained_seq_rules()
                    for ri in range(rules.len()):
                        var rule = rules.get(ri)
                        var back = List[GlyphMatcher]()
                        var rest = List[GlyphMatcher]()
                        var look = List[GlyphMatcher]()
                        _append_glyphs(back, rule.backtrack_sequence())
                        _append_glyphs(rest, rule.input_sequence())
                        _append_glyphs(look, rule.lookahead_sequence())
                        if not _check_rule(state, pos, GlyphMatcher.Glyph(glyph), back, rest, look, rule.seq_lookup_records(), nested_out):
                            return False
            return True
        case ChainedSequenceContext.Format2(f2):
            var coverage = f2.coverage()
            var back_def = f2.backtrack_class_def()
            var input_def = f2.input_class_def()
            var look_def = f2.lookahead_class_def()
            var sets = f2.chained_class_seq_rule_sets()
            for pos in range(state.len()):
                var seen = List[UInt16]()
                for gi in range(state.pos_glyphs[pos].len()):
                    var glyph = state.pos_glyphs[pos].get(gi)
                    if not coverage.contains(glyph):
                        continue
                    if _flag_skip(flag):
                        return False
                    var class_id = input_def.get(glyph)
                    var duplicate = False
                    for si in range(len(seen)):
                        if seen[si] == class_id:
                            duplicate = True
                    if duplicate:
                        continue
                    seen.append(class_id)
                    var set = sets.get(Int(class_id))
                    if not set:
                        continue
                    var first = GlyphMatcher.CoveredClass(coverage.copy(), input_def.copy(), class_id)
                    var rules = set.value().chained_class_seq_rules()
                    for ri in range(rules.len()):
                        var rule = rules.get(ri)
                        var back = List[GlyphMatcher]()
                        var rest = List[GlyphMatcher]()
                        var look = List[GlyphMatcher]()
                        _append_classes(back, rule.backtrack_sequence(), back_def)
                        _append_classes(rest, rule.input_sequence(), input_def)
                        _append_classes(look, rule.lookahead_sequence(), look_def)
                        if not _check_rule(state, pos, first, back, rest, look, rule.seq_lookup_records(), nested_out):
                            return False
            return True
        case ChainedSequenceContext.Format3(f3):
            var back = List[GlyphMatcher]()
            var input = List[GlyphMatcher]()
            var look = List[GlyphMatcher]()
            _append_coverages(back, f3.backtrack_coverages())
            _append_coverages(input, f3.input_coverages())
            _append_coverages(look, f3.lookahead_coverages())
            if len(input) == 0:
                return False
            var first = input[0].copy()
            var rest = List[GlyphMatcher]()
            for i in range(1, len(input)):
                rest.append(input[i].copy())
            for pos in range(state.len()):
                if not state.pos_matches(pos, first.copy()):
                    continue
                if _flag_skip(flag):
                    return False
                if not _check_rule(state, pos, first, back, rest, look, f3.seq_lookup_records(), nested_out):
                    return False
            return True
