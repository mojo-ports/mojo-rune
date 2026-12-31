# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/tabular/tables/placement.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fail-closed OpenType GPOS safety walk for tabular digits."""
from std.collections import List

from rune_font.audit.arrays import Offset16Array
from rune_font.audit.context import ChainedSequenceContext, SequenceContext
from rune_font.audit.gpos import Gpos, GposLookup, PositionSubtables
from rune_font.audit.layout import LookupFlag
from rune_font.be import Tag

from rune_text.layout.tabular.tables.context import check_chained_context, check_sequence_context
from rune_text.layout.tabular.tables.run import GlyphMatcher, RunState, collect_active_lookups


def _check_nested_single(lookups: Offset16Array[GposLookup], nested: List[Tuple[Int, UInt16]]) raises -> Bool:
    for i in range(len(nested)):
        var lookup = lookups.get(Int(nested[i][1]))
        match lookup.subtables():
            case PositionSubtables.Single(_):
                continue
            case PositionSubtables.EmptyExtension():
                continue
            case _:
                return False
    return True


def verify_gpos(gpos: Gpos, active_tags: List[Tag], state: RunState) raises -> Bool:
    var features = gpos.feature_list()
    var lookups = gpos.lookup_list()
    var active = collect_active_lookups(features, gpos.feature_variations(), active_tags)
    if not active:
        return False
    for ai in range(len(active.value())):
        var lookup = lookups.get(Int(active.value()[ai]))
        var flag = lookup.lookup_flag()
        match lookup.subtables():
            case PositionSubtables.EmptyExtension():
                continue
            case PositionSubtables.Single(_):
                continue
            case PositionSubtables.Pair(_):
                if flag.skips_base_or_ligature():
                    return False
            case PositionSubtables.Cursive(subs):
                for si in range(subs.len()):
                    var coverage = subs.get(si).coverage()
                    for pos in range(state.len()):
                        if state.pos_matches(pos, GlyphMatcher.Coverage(coverage.copy())):
                            return False
            case PositionSubtables.MarkToBase(subs):
                for si in range(subs.len()):
                    var coverage = subs.get(si).mark_coverage()
                    for pos in range(state.len()):
                        if state.pos_matches(pos, GlyphMatcher.Coverage(coverage.copy())):
                            return False
            case PositionSubtables.MarkToLig(subs):
                for si in range(subs.len()):
                    var coverage = subs.get(si).mark_coverage()
                    for pos in range(state.len()):
                        if state.pos_matches(pos, GlyphMatcher.Coverage(coverage.copy())):
                            return False
            case PositionSubtables.MarkToMark(subs):
                for si in range(subs.len()):
                    var coverage = subs.get(si).mark1_coverage()
                    for pos in range(state.len()):
                        if state.pos_matches(pos, GlyphMatcher.Coverage(coverage.copy())):
                            return False
            case PositionSubtables.Contextual(subs):
                var nested = List[Tuple[Int, UInt16]]()
                for si in range(subs.len()):
                    if not check_sequence_context(subs.get(si), flag, state, nested):
                        return False
                if not _check_nested_single(lookups, nested):
                    return False
            case PositionSubtables.ChainContextual(subs):
                var nested = List[Tuple[Int, UInt16]]()
                for si in range(subs.len()):
                    if not check_chained_context(subs.get(si), flag, state, nested):
                        return False
                if not _check_nested_single(lookups, nested):
                    return False
    return True
