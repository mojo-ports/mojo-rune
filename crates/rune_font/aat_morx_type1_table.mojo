# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded execution for complete, featureless morx type-1-only chains."""

from rune_font.aat_morx_header import parse_aat_morx_header
from rune_font.aat_morx_chain_header import parse_aat_morx_chain_header
from rune_font.aat_morx_chain_subtable import aat_morx_chain_subtable
from rune_font.aat_morx_coverage import aat_morx_coverage
from rune_font.aat_morx_subtable_eligible import aat_morx_subtable_eligible
from rune_font.aat_stx import aat_stx_valid
from rune_font.aat_stx_payload import aat_stx_entry_view
from rune_font.aat_class_of import aat_class_of
from rune_font.aat_state_advance import aat_advance_state
from rune_font.aat_morx_subst_lookup import aat_morx_subst_lookup
from rune_font.otl import GlyphInfo

comptime MORX1_MAX_CHAINS = 64
comptime MORX1_MAX_SUBTABLES = 256
comptime MORX1_SET_MARK = UInt16(0x8000)
comptime MORX1_DONT_ADVANCE = UInt16(0x4000)


def _morx1_u32(data: Span[UInt8, _], offset: Int) -> Optional[UInt32]:
    if offset < 0 or offset + 4 > len(data):
        return Optional[UInt32]()
    return (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])


def _morx1_valid(body: Span[UInt8, _]) -> Bool:
    if len(body) < 20 or not aat_stx_valid(body, 8):
        return False
    var subst_offset = _morx1_u32(body, 16)
    return Bool(subst_offset) and subst_offset.value() <= UInt32(len(body))


def aat_morx_type1_table_supported(data: Span[UInt8, _], is_rtl: Bool) -> Bool:
    var header = parse_aat_morx_header(data)
    if not header or header.value().chain_count == 0 or header.value().chain_count > MORX1_MAX_CHAINS:
        return False
    var chain_offset = UInt32(8)
    var saw_active = False
    for _ in range(Int(header.value().chain_count)):
        var chain_header = parse_aat_morx_chain_header(data, chain_offset)
        if not chain_header:
            return False
        var ch = chain_header.value()
        if ch.feature_count != 0 or ch.subtable_count > MORX1_MAX_SUBTABLES:
            return False
        var chain_end = UInt64(chain_offset) + UInt64(ch.chain_length)
        if chain_end > UInt64(len(data)) or chain_end > UInt64(0xFFFFFFFF):
            return False
        var chain = data[Int(chain_offset):Int(chain_end)]
        for index in range(Int(ch.subtable_count)):
            var sub = aat_morx_chain_subtable(chain, UInt32(index))
            if not sub:
                return False
            if not aat_morx_subtable_eligible(sub.value().coverage, sub.value().flags, ch.default_flags, False):
                continue
            var coverage = aat_morx_coverage(sub.value().coverage, is_rtl)
            if coverage.skip_for_direction:
                continue
            if coverage.subtable_type != 1 or coverage.reverse_glyphs:
                return False
            var body_start = Int(sub.value().offset) + 12
            var body_end = Int(sub.value().offset + sub.value().length)
            if not _morx1_valid(chain[body_start:body_end]):
                return False
            saw_active = True
        chain_offset = UInt32(chain_end)
    return saw_active


def _morx1_apply_subtable(
    body: Span[UInt8, _], mut glyphs: List[GlyphInfo], mut budget: UInt32,
    emit_eot: Bool = True,
):
    if len(glyphs) == 0 or not _morx1_valid(body):
        return
    var classes = _morx1_u32(body, 0)
    var class_offset = _morx1_u32(body, 4)
    var subst_offset = _morx1_u32(body, 16)
    if not classes or not class_offset or not subst_offset:
        return
    var class_table = body[Int(class_offset.value()):]
    var subst_tables = body[Int(subst_offset.value()):]
    var state = UInt16(0)
    var index = UInt32(0)
    var mark = -1
    var eot_steps = UInt8(0)
    while budget > 0:
        budget -= 1
        var is_eot = index >= UInt32(len(glyphs))
        if is_eot and not emit_eot:
            break
        var class_id = UInt16(0)
        if not is_eot:
            class_id = aat_class_of(class_table, classes.value(), glyphs[Int(index)].gid)
        var entry = aat_stx_entry_view(body, 8, state, class_id)
        if not entry:
            break
        var step = entry.value()
        var mark_index = _morx1_u16(body, Int(step.payload_offset))
        var current_index = _morx1_u16(body, Int(step.payload_offset) + 2)
        if not mark_index or not current_index:
            break
        if mark_index.value() != 0xFFFF and mark >= 0 and mark < len(glyphs):
            var replacement = aat_morx_subst_lookup(subst_tables, mark_index.value(), glyphs[mark].gid)
            if replacement:
                glyphs[mark].gid = replacement.value()
                glyphs[mark].substituted = True
        if current_index.value() != 0xFFFF and not is_eot:
            var replacement = aat_morx_subst_lookup(subst_tables, current_index.value(), glyphs[Int(index)].gid)
            if replacement:
                glyphs[Int(index)].gid = replacement.value()
                glyphs[Int(index)].substituted = True
        if (step.flags & MORX1_SET_MARK) != 0 and not is_eot:
            mark = Int(index)
        var next = aat_advance_state(
            state, index, eot_steps, step.new_state, (step.flags & MORX1_DONT_ADVANCE) != 0, is_eot,
        )
        if not next.advanced:
            break
        state = next.state
        index = next.index
        eot_steps = next.eot_steps


def aat_morx_type1_apply_subtable(
    body: Span[UInt8, _], mut glyphs: List[GlyphInfo], mut budget: UInt32,
    emit_eot: Bool,
):
    _morx1_apply_subtable(body, glyphs, budget, emit_eot)
    var kept = List[GlyphInfo]()
    for glyph in glyphs:
        if glyph.gid != 0xFFFF:
            kept.append(glyph)
    glyphs = kept^


def _morx1_u16(data: Span[UInt8, _], offset: Int) -> Optional[UInt16]:
    if offset < 0 or offset + 2 > len(data):
        return Optional[UInt16]()
    return (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])


def aat_morx_apply_type1_table(
    data: Span[UInt8, _], is_rtl: Bool, mut glyphs: List[GlyphInfo], mut budget: UInt32,
) -> Bool:
    """Run the supported featureless type-1-only morx table; reject before mutation otherwise."""
    if len(glyphs) == 0 or budget == 0 or not aat_morx_type1_table_supported(data, is_rtl):
        return False
    var header = parse_aat_morx_header(data)
    if not header:
        return False
    var chain_offset = UInt32(8)
    for _ in range(Int(header.value().chain_count)):
        var chain_header = parse_aat_morx_chain_header(data, chain_offset)
        if not chain_header:
            return False
        var ch = chain_header.value()
        var chain_end = UInt64(chain_offset) + UInt64(ch.chain_length)
        var chain = data[Int(chain_offset):Int(chain_end)]
        for index in range(Int(ch.subtable_count)):
            var sub = aat_morx_chain_subtable(chain, UInt32(index))
            if not sub:
                return False
            if not aat_morx_subtable_eligible(sub.value().coverage, sub.value().flags, ch.default_flags, False):
                continue
            var coverage = aat_morx_coverage(sub.value().coverage, is_rtl)
            if coverage.skip_for_direction:
                continue
            var body_start = Int(sub.value().offset) + 12
            var body_end = Int(sub.value().offset + sub.value().length)
            _morx1_apply_subtable(chain[body_start:body_end], glyphs, budget)
        chain_offset = UInt32(chain_end)
    var kept = List[GlyphInfo]()
    for glyph in glyphs:
        if glyph.gid != 0xFFFF:
            kept.append(glyph)
    glyphs = kept^
    return True
