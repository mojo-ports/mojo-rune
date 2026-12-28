# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded execution for complete, featureless morx type-0-only chains."""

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

comptime MORX0_MAX_CHAINS = 64
comptime MORX0_MAX_SUBTABLES = 256
comptime MORX0_SET_MARK_FIRST = UInt16(0x8000)
comptime MORX0_DONT_ADVANCE = UInt16(0x4000)
comptime MORX0_SET_MARK_LAST = UInt16(0x2000)


def aat_morx_type0_table_supported(data: Span[UInt8, _], is_rtl: Bool) -> Bool:
    var header = parse_aat_morx_header(data)
    if not header or header.value().chain_count == 0 or header.value().chain_count > MORX0_MAX_CHAINS:
        return False
    var chain_offset = UInt32(8)
    var saw_active = False
    for _ in range(Int(header.value().chain_count)):
        var chain_header = parse_aat_morx_chain_header(data, chain_offset)
        if not chain_header:
            return False
        var ch = chain_header.value()
        if ch.feature_count != 0 or ch.subtable_count > MORX0_MAX_SUBTABLES:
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
            if coverage.subtable_type != 0 or coverage.reverse_glyphs:
                return False
            var body_start = Int(sub.value().offset) + 12
            var body_end = Int(sub.value().offset + sub.value().length)
            if not aat_stx_valid(chain[body_start:body_end], 4):
                return False
            saw_active = True
        chain_offset = UInt32(chain_end)
    return saw_active


def _morx0_rearrange(mut glyphs: List[GlyphInfo], start: Int, end: Int, verb: UInt16):
    var left_count = 0
    var right_count = 0
    var reverse_left = False
    var reverse_right = False
    match Int(verb & UInt16(0x000F)):
        case 1: left_count = 1
        case 2: right_count = 1
        case 3: left_count = 1; right_count = 1
        case 4: left_count = 2
        case 5: left_count = 2; reverse_left = True
        case 6: right_count = 2
        case 7: right_count = 2; reverse_right = True
        case 8: left_count = 1; right_count = 2
        case 9: left_count = 1; right_count = 2; reverse_right = True
        case 10: left_count = 2; right_count = 1
        case 11: left_count = 2; right_count = 1; reverse_left = True
        case 12: left_count = 2; right_count = 2
        case 13: left_count = 2; right_count = 2; reverse_left = True
        case 14: left_count = 2; right_count = 2; reverse_right = True
        case 15: left_count = 2; right_count = 2; reverse_left = True; reverse_right = True
        case _: pass
    var span_len = end - start
    if span_len < left_count + right_count or span_len > 64 or (left_count == 0 and right_count == 0):
        return
    var original = List[GlyphInfo]()
    for i in range(start, end):
        original.append(glyphs[i])
    var out_index = 0
    for i in range(span_len - right_count, span_len):
        var source = i
        if reverse_right:
            source = span_len - 1 - (i - (span_len - right_count))
        glyphs[start + out_index] = original[source]
        out_index += 1
    for i in range(left_count, span_len - right_count):
        glyphs[start + out_index] = original[i]
        out_index += 1
    for i in range(left_count):
        var source = i
        if reverse_left:
            source = left_count - 1 - i
        glyphs[start + out_index] = original[source]
        out_index += 1
    merge_cluster_range(glyphs, start, end)


def _morx0_apply_subtable(
    body: Span[UInt8, _], mut glyphs: List[GlyphInfo], mut budget: UInt32,
    emit_eot: Bool = True,
):
    if len(glyphs) == 0 or not aat_stx_valid(body, 4):
        return
    var classes = UInt32((UInt32(body[0]) << 24) | (UInt32(body[1]) << 16) | (UInt32(body[2]) << 8) | UInt32(body[3]))
    var class_offset = Int((UInt32(body[4]) << 24) | (UInt32(body[5]) << 16) | (UInt32(body[6]) << 8) | UInt32(body[7]))
    var state = UInt16(0)
    var index = UInt32(0)
    var mark_start = -1
    var mark_end = -1
    var eot_steps = UInt8(0)
    var class_table = body[class_offset:]
    while budget > 0:
        budget -= 1
        var is_eot = index >= UInt32(len(glyphs))
        if is_eot and not emit_eot:
            break
        var class_id = UInt16(0)
        if not is_eot:
            class_id = aat_class_of(class_table, classes, glyphs[Int(index)].gid)
        var entry = aat_stx_entry_view(body, 4, state, class_id)
        if not entry:
            break
        var step = entry.value()
        var flags = step.flags
        if (flags & MORX0_SET_MARK_FIRST) != 0 and not is_eot:
            mark_start = Int(index)
        if (flags & MORX0_SET_MARK_LAST) != 0:
            mark_end = len(glyphs) if is_eot else Int(index) + 1
        var verb = flags & UInt16(0x000F)
        if verb != 0 and mark_start >= 0 and mark_end > mark_start and mark_end <= len(glyphs):
            _morx0_rearrange(glyphs, mark_start, mark_end, verb)
        var next = aat_advance_state(
            state, index, eot_steps, step.new_state, (flags & MORX0_DONT_ADVANCE) != 0, is_eot,
        )
        if not next.advanced:
            break
        state = next.state
        index = next.index
        eot_steps = next.eot_steps


def aat_morx_type0_apply_subtable(
    body: Span[UInt8, _], mut glyphs: List[GlyphInfo], mut budget: UInt32,
    emit_eot: Bool,
):
    _morx0_apply_subtable(body, glyphs, budget, emit_eot)


def aat_morx_apply_type0_table(
    data: Span[UInt8, _], is_rtl: Bool, mut glyphs: List[GlyphInfo], mut budget: UInt32,
) -> Bool:
    """Run the supported featureless type-0-only morx table; reject before mutating otherwise."""
    if len(glyphs) == 0 or budget == 0 or not aat_morx_type0_table_supported(data, is_rtl):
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
            _morx0_apply_subtable(chain[body_start:body_end], glyphs, budget)
        chain_offset = UInt32(chain_end)
    return True
