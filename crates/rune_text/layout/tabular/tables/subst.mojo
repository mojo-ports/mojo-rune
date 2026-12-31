# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/tabular/tables/subst.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fail-closed OpenType GSUB reachability walk for tabular digits."""
from std.collections import List

from rune_font.audit.arrays import GlyphArray
from rune_font.audit.context import ChainedSequenceContext, SequenceContext
from rune_font.audit.gsub import Gsub, GsubLookup, SubstitutionSubtables
from rune_font.audit.layout import Coverage, LookupFlag
from rune_font.be import Tag

from rune_text.layout.tabular.tables.context import check_chained_context, check_sequence_context
from rune_text.layout.tabular.tables.run import GlyphMatcher, RunState, collect_active_lookups


def _flag_skips(flag: LookupFlag) -> Bool:
    return flag.skips_base_or_ligature()


def _apply_single_at(lookup: GsubLookup, mut state: RunState, pos: Int) raises -> Bool:
    var subtables = lookup.subtables()
    match subtables:
        case SubstitutionSubtables.Single(subs):
            var existing = state.pos_glyphs[pos].items()
            for si in range(subs.len()):
                var sub = subs.get(si)
                for i in range(len(existing)):
                    var mapped = sub.apply(existing[i])
                    if mapped:
                        state.add_glyph_at(pos, mapped.value())
            return True
        case _:
            return False


def verify_gsub(gsub: Gsub, active_tags: List[Tag], mut state: RunState) raises -> Bool:
    var features = gsub.feature_list()
    var lookups = gsub.lookup_list()
    var active = collect_active_lookups(features, gsub.feature_variations(), active_tags)
    if not active:
        return False
    for ai in range(len(active.value())):
        var lookup = lookups.get(Int(active.value()[ai]))
        var flag = lookup.lookup_flag()
        var subtables = lookup.subtables()
        match subtables:
            case SubstitutionSubtables.EmptyExtension():
                continue
            case SubstitutionSubtables.Single(subs):
                for si in range(subs.len()):
                    var sub = subs.get(si)
                    for pos in range(state.len()):
                        if state.digit_slot[pos]:
                            var slot = state.digit_slot[pos].value()
                            var all_mapped = True
                            var any_mapped = False
                            var next = List[UInt16]()
                            for d in range(10):
                                var gid = state.cur_digit[slot][d]
                                var mapped = sub.apply(gid)
                                if mapped:
                                    any_mapped = True
                                    state.add_glyph_at(pos, mapped.value())
                                    next.append(mapped.value())
                                else:
                                    all_mapped = False
                                    next.append(gid)
                            if any_mapped:
                                for d in range(10):
                                    if all_mapped or next[d] == state.observed_digits[slot][d]:
                                        state.cur_digit[slot][d] = next[d]
                        else:
                            var existing = state.pos_glyphs[pos].items()
                            for gi in range(len(existing)):
                                var mapped = sub.apply(existing[gi])
                                if mapped:
                                    state.add_glyph_at(pos, mapped.value())
            case SubstitutionSubtables.Multiple(subs):
                for si in range(subs.len()):
                    var sub = subs.get(si)
                    var coverage = sub.coverage()
                    for pos in range(state.len()):
                        if state.pos_matches(pos, GlyphMatcher.Coverage(coverage.copy())):
                            return False
            case SubstitutionSubtables.Alternate(subs):
                for si in range(subs.len()):
                    var sub = subs.get(si)
                    var coverage = sub.coverage()
                    for pos in range(state.len()):
                        if state.digit_slot[pos]:
                            var slot = state.digit_slot[pos].value()
                            for d in range(10):
                                var gid = state.cur_digit[slot][d]
                                var ci = coverage.get(gid)
                                if not ci:
                                    continue
                                var alts = sub.alternate_set(Int(ci.value()))
                                for ai2 in range(alts.len()):
                                    var alt = alts.get(ai2)
                                    if not alt:
                                        continue
                                    state.add_glyph_at(pos, alt.value())
                                    if alt.value() == state.observed_digits[slot][d]:
                                        state.cur_digit[slot][d] = alt.value()
                        else:
                            var existing = state.pos_glyphs[pos].items()
                            for gi in range(len(existing)):
                                var ci = coverage.get(existing[gi])
                                if not ci:
                                    continue
                                var alts = sub.alternate_set(Int(ci.value()))
                                for ai2 in range(alts.len()):
                                    var alt = alts.get(ai2)
                                    if alt:
                                        state.add_glyph_at(pos, alt.value())
            case SubstitutionSubtables.Ligature(subs):
                for si in range(subs.len()):
                    var sub = subs.get(si)
                    var coverage = sub.coverage()
                    var sets = sub.ligature_sets()
                    for pos in range(state.len()):
                        var existing = state.pos_glyphs[pos].items()
                        for gi in range(len(existing)):
                            var ci = coverage.get(existing[gi])
                            if not ci:
                                continue
                            if _flag_skips(flag):
                                return False
                            var lig_set = sets.get(Int(ci.value()))
                            var ligatures = lig_set.ligatures()
                            for li in range(ligatures.len()):
                                var lig = ligatures.get(li)
                                var comps = lig.component_glyph_ids()
                                var end = pos + 1 + comps.len()
                                if end > state.len() or not state.has_digit_in(pos, end):
                                    continue
                                var matched = True
                                for k in range(comps.len()):
                                    var comp = comps.get(k)
                                    if not comp or not state.pos_glyphs[pos + 1 + k].contains(comp.value()):
                                        matched = False
                                if matched:
                                    return False
            case SubstitutionSubtables.Contextual(subs):
                var nested = List[Tuple[Int, UInt16]]()
                for si in range(subs.len()):
                    if not check_sequence_context(subs.get(si), flag, state, nested):
                        return False
                for i in range(len(nested)):
                    var lookup = lookups.get(Int(nested[i][1]))
                    if not _apply_single_at(lookup, state, nested[i][0]):
                        return False
            case SubstitutionSubtables.ChainContextual(subs):
                var nested = List[Tuple[Int, UInt16]]()
                for si in range(subs.len()):
                    if not check_chained_context(subs.get(si), flag, state, nested):
                        return False
                for i in range(len(nested)):
                    var lookup = lookups.get(Int(nested[i][1]))
                    if not _apply_single_at(lookup, state, nested[i][0]):
                        return False
            case SubstitutionSubtables.Reverse(subs):
                for si in range(subs.len()):
                    var sub = subs.get(si)
                    var coverage = sub.coverage()
                    var back = sub.backtrack_coverages()
                    var look = sub.lookahead_coverages()
                    var substitutes = sub.substitute_glyph_ids()
                    for pos in range(state.len()):
                        if not state.pos_matches(pos, GlyphMatcher.Coverage(coverage.copy())):
                            continue
                        if _flag_skips(flag):
                            return False
                        if pos < back.len() or pos + 1 + look.len() > state.len():
                            continue
                        var matched = True
                        var symmetric = True
                        for k in range(back.len()):
                            var cov = back.get(k)
                            if not state.pos_matches(pos - 1 - k, GlyphMatcher.Coverage(cov.copy())):
                                matched = False
                            if not state.digit_symmetric_match(pos - 1 - k, GlyphMatcher.Coverage(cov.copy())):
                                symmetric = False
                        for k in range(look.len()):
                            var cov = look.get(k)
                            if not state.pos_matches(pos + 1 + k, GlyphMatcher.Coverage(cov.copy())):
                                matched = False
                            if not state.digit_symmetric_match(pos + 1 + k, GlyphMatcher.Coverage(cov.copy())):
                                symmetric = False
                        if not matched:
                            continue
                        var win_start = pos - back.len()
                        var win_end = pos + 1 + look.len()
                        if state.has_digit_in(win_start, win_end):
                            if state.digit_slot[pos] or not symmetric:
                                return False
                        var existing = state.pos_glyphs[pos].items()
                        for gi in range(len(existing)):
                            var ci = coverage.get(existing[gi])
                            if ci:
                                var replacement = substitutes.get(Int(ci.value()))
                                if not replacement:
                                    return False
                                state.add_glyph_at(pos, replacement.value())
    return True
