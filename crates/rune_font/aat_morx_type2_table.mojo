# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded execution for complete, featureless morx type-2-only chains."""

from rune_font.aat_morx_header import parse_aat_morx_header
from rune_font.aat_morx_chain_header import parse_aat_morx_chain_header
from rune_font.aat_morx_chain_subtable import aat_morx_chain_subtable
from rune_font.aat_morx_coverage import aat_morx_coverage
from rune_font.aat_morx_subtable_eligible import aat_morx_subtable_eligible
from rune_font.aat_stx import aat_stx_valid
from rune_font.aat_stx_payload import aat_stx_entry_view
from rune_font.aat_class_of import aat_class_of
from rune_font.aat_state_advance import aat_advance_state
from rune_font.gsub import merge_cluster_range
from rune_font.otl import GlyphInfo

comptime MORX2_MAX_CHAINS = 64
comptime MORX2_MAX_SUBTABLES = 256
comptime MORX2_LIG_STACK = 16
comptime MORX2_LIG_ACTIONS = 64
comptime MORX2_SET_COMPONENT = UInt16(0x8000)
comptime MORX2_DONT_ADVANCE = UInt16(0x4000)
comptime MORX2_PERFORM_ACTION = UInt16(0x2000)
comptime MORX2_ACTION_LAST = UInt32(0x80000000)
comptime MORX2_ACTION_STORE = UInt32(0x40000000)


def _morx2_u16(data: Span[UInt8, _], offset: Int) -> Optional[UInt16]:
    if offset < 0 or offset + 2 > len(data):
        return Optional[UInt16]()
    return (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])


def _morx2_u32(data: Span[UInt8, _], offset: Int) -> Optional[UInt32]:
    if offset < 0 or offset + 4 > len(data):
        return Optional[UInt32]()
    return (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])


def _morx2_valid(body: Span[UInt8, _]) -> Bool:
    if len(body) < 28 or not aat_stx_valid(body, 6):
        return False
    var actions = _morx2_u32(body, 16)
    var components = _morx2_u32(body, 20)
    var ligatures = _morx2_u32(body, 24)
    return (
        Bool(actions) and actions.value() <= UInt32(len(body))
        and Bool(components) and components.value() <= UInt32(len(body))
        and Bool(ligatures) and ligatures.value() <= UInt32(len(body))
    )


def aat_morx_type2_table_supported(data: Span[UInt8, _], is_rtl: Bool) -> Bool:
    var header = parse_aat_morx_header(data)
    if not header or header.value().chain_count == 0 or header.value().chain_count > MORX2_MAX_CHAINS:
        return False
    var chain_offset = UInt32(8)
    var saw_active = False
    for _ in range(Int(header.value().chain_count)):
        var chain_header = parse_aat_morx_chain_header(data, chain_offset)
        if not chain_header:
            return False
        var ch = chain_header.value()
        if ch.feature_count != 0 or ch.subtable_count > MORX2_MAX_SUBTABLES:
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
            if coverage.subtable_type != 2 or coverage.reverse_glyphs:
                return False
            var body_start = Int(sub.value().offset) + 12
            var body_end = Int(sub.value().offset + sub.value().length)
            if not _morx2_valid(chain[body_start:body_end]):
                return False
            saw_active = True
        chain_offset = UInt32(chain_end)
    return saw_active


def _morx2_actions(
    action_start: UInt16, body: Span[UInt8, _], actions_offset: UInt32,
    components_offset: UInt32, ligatures_offset: UInt32,
    mut stack: List[UInt32], mut glyphs: List[GlyphInfo],
):
    var cursor = len(stack)
    var lig_index = UInt32(0)
    var pending = List[UInt32]()
    var stored = List[UInt32]()
    var action_index = UInt32(action_start)
    for _ in range(MORX2_LIG_ACTIONS):
        if cursor == 0:
            stack = List[UInt32]()
            break
        cursor -= 1
        var pos = stack[cursor]
        if pos >= UInt32(len(glyphs)):
            break
        var action_pos = Int(actions_offset) + Int(action_index) * 4
        var action = _morx2_u32(body, action_pos)
        if not action:
            break
        action_index += 1
        var raw = action.value()
        var offset = Int32(raw & UInt32(0x3FFFFFFF))
        if (raw & UInt32(0x20000000)) != 0:
            offset -= Int32(0x40000000)
        var component_index = Int(glyphs[Int(pos)].gid) + Int(offset)
        if component_index < 0:
            break
        var component = _morx2_u16(body, Int(components_offset) + component_index * 2)
        if not component:
            break
        var next_lig = UInt64(lig_index) + UInt64(component.value())
        if next_lig > UInt64(0xFFFFFFFF):
            break
        lig_index = UInt32(next_lig)
        var is_last = (raw & MORX2_ACTION_LAST) != 0
        var is_store = (raw & MORX2_ACTION_STORE) != 0
        if is_last or is_store:
            var ligature = _morx2_u16(body, Int(ligatures_offset) + Int(lig_index) * 2)
            if not ligature:
                break
            glyphs[Int(pos)].gid = ligature.value()
            glyphs[Int(pos)].substituted = True
            var min_pos = pos
            var max_pos = pos
            for delete_pos in pending:
                glyphs[Int(delete_pos)].gid = 0xFFFF
                min_pos = min(min_pos, delete_pos)
                max_pos = max(max_pos, delete_pos)
            pending = List[UInt32]()
            if min_pos < max_pos:
                merge_cluster_range(glyphs, Int(min_pos), Int(max_pos) + 1)
            if len(stored) < MORX2_LIG_STACK:
                stored.append(pos)
            var trimmed = List[UInt32]()
            for i in range(cursor):
                trimmed.append(stack[i])
            stack = trimmed^
        elif len(pending) < MORX2_LIG_STACK:
            pending.append(pos)
        if is_last:
            break
    var restore = len(stored)
    while restore > 0 and len(stack) < MORX2_LIG_STACK:
        restore -= 1
        stack.append(stored[restore])


def _morx2_apply_subtable(
    body: Span[UInt8, _], mut glyphs: List[GlyphInfo], mut budget: UInt32,
    emit_eot: Bool = True,
):
    if len(glyphs) == 0 or not _morx2_valid(body):
        return
    var classes = _morx2_u32(body, 0)
    var class_offset = _morx2_u32(body, 4)
    var actions_offset = _morx2_u32(body, 16)
    var components_offset = _morx2_u32(body, 20)
    var ligatures_offset = _morx2_u32(body, 24)
    if not classes or not class_offset or not actions_offset or not components_offset or not ligatures_offset:
        return
    var class_table = body[Int(class_offset.value()):]
    var state = UInt16(0)
    var index = UInt32(0)
    var eot_steps = UInt8(0)
    var stack = List[UInt32]()
    while budget > 0:
        budget -= 1
        var is_eot = index >= UInt32(len(glyphs))
        if is_eot and not emit_eot:
            break
        var class_id = UInt16(0)
        if not is_eot:
            class_id = aat_class_of(class_table, classes.value(), glyphs[Int(index)].gid)
        var entry = aat_stx_entry_view(body, 6, state, class_id)
        if not entry:
            break
        var step = entry.value()
        if (step.flags & MORX2_SET_COMPONENT) != 0 and not is_eot:
            if len(stack) == 0 or stack[len(stack) - 1] != index:
                if len(stack) == MORX2_LIG_STACK:
                    var trimmed = List[UInt32]()
                    for i in range(1, len(stack)):
                        trimmed.append(stack[i])
                    stack = trimmed^
                stack.append(index)
        if (step.flags & MORX2_PERFORM_ACTION) != 0:
            var start_action = _morx2_u16(body, Int(step.payload_offset))
            if start_action:
                _morx2_actions(
                    start_action.value(), body, actions_offset.value(), components_offset.value(),
                    ligatures_offset.value(), stack, glyphs,
                )
        var next = aat_advance_state(
            state, index, eot_steps, step.new_state, (step.flags & MORX2_DONT_ADVANCE) != 0, is_eot,
        )
        if not next.advanced:
            break
        state = next.state
        index = next.index
        eot_steps = next.eot_steps


def aat_morx_type2_apply_subtable(
    body: Span[UInt8, _], mut glyphs: List[GlyphInfo], mut budget: UInt32,
    emit_eot: Bool,
):
    _morx2_apply_subtable(body, glyphs, budget, emit_eot)
    var kept = List[GlyphInfo]()
    for glyph in glyphs:
        if glyph.gid != 0xFFFF:
            kept.append(glyph)
    glyphs = kept^


def aat_morx_apply_type2_table(
    data: Span[UInt8, _], is_rtl: Bool, mut glyphs: List[GlyphInfo], mut budget: UInt32,
) -> Bool:
    """Run the supported featureless type-2-only morx table; reject before mutation otherwise."""
    if len(glyphs) == 0 or budget == 0 or not aat_morx_type2_table_supported(data, is_rtl):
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
            _morx2_apply_subtable(chain[body_start:body_end], glyphs, budget)
        chain_offset = UInt32(chain_end)
    var kept = List[GlyphInfo]()
    for glyph in glyphs:
        if glyph.gid != 0xFFFF:
            kept.append(glyph)
    glyphs = kept^
    return True
