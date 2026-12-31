# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/tabular/tables/mod.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Public fail-closed OpenType table verifier for a single tabular run."""
from std.collections import List, Optional

from rune_core.tok import TextStyle
from rune_font.audit.gsub import Gsub
from rune_font.audit.gpos import Gpos
from rune_font.audit.kern import new_kern_subtables
from rune_font.audit.mod import Gdef
from rune_font.audit.slice import Bytes
from rune_font.be import Tag
from rune_font.sfnt import FontRef

from rune_text.layout.tabular.tables.placement import verify_gpos
from rune_text.layout.tabular.tables.run import RunState, active_feature_tags
from rune_text.layout.tabular.tables.subst import verify_gsub


def verify_run_tables(
    font_data: List[UInt8],
    font_index: UInt32,
    run_mask: List[UInt8],
    style: TextStyle,
    family_defaults: List[Tuple[Tag, UInt16]],
    observed_digits: List[List[UInt32]],
    observed_fixed: List[Tuple[Int, UInt32]],
) -> Bool:
    try:
        var font = FontRef(font_data.copy(), font_index)
        # AAT state-machine tables are not bounded by OpenType lookup structure.
        if font.table_record(Tag.new("morx")) or font.table_record(Tag.new("mort")) or font.table_record(Tag.new("kerx")):
            return False
        var kern = font.kern()
        if kern:
            var subtables = new_kern_subtables(
                Bytes(kern.value().data.copy()), kern.value().is_aat, kern.value().n_tables
            )
            while True:
                var sub = subtables.next()
                if not sub:
                    break
                if sub.value().is_state_machine() or sub.value().is_cross_stream():
                    return False

        var state_opt = RunState.new(font.copy(), run_mask.copy(), observed_digits.copy(), observed_fixed.copy())
        if not state_opt:
            return False
        var state = state_opt.take()

        var gdef = Gdef.from_font(font.copy())
        if gdef:
            var class_def = gdef.value().glyph_class_def()
            if class_def:
                for pos in range(state.len()):
                    for gi in range(state.pos_glyphs[pos].len()):
                        if class_def.value().get(state.pos_glyphs[pos].get(gi)) == 3:
                            return False

        var active_tags = active_feature_tags(style, family_defaults)
        var gsub = Gsub.from_font(font.copy())
        if gsub:
            if not verify_gsub(gsub.value().copy(), active_tags.copy(), state):
                return False
            if gdef:
                var class_def = gdef.value().glyph_class_def()
                if class_def:
                    for pos in range(state.len()):
                        for gi in range(state.pos_glyphs[pos].len()):
                            if class_def.value().get(state.pos_glyphs[pos].get(gi)) == 3:
                                return False
        if not state.observed_accounted_for():
            return False

        var final_digits = List[List[UInt16]]()
        for i in range(len(state.observed_digits)):
            final_digits.append(state.observed_digits[i].copy())
        state.cur_digit = final_digits^
        var gpos = Gpos.from_font(font.copy())
        if gpos and not verify_gpos(gpos.value().copy(), active_tags.copy(), state):
            return False
        return True
    except:
        return False
