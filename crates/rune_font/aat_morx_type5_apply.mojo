# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Execute one bounded morx type-5 insertion state machine."""

from rune_font.aat_stx import aat_stx_valid
from rune_font.aat_stx_payload import aat_stx_entry_view
from rune_font.aat_class_of import aat_class_of
from rune_font.aat_state_advance import aat_advance_state
from rune_font.otl import GlyphInfo

comptime MORX5_SET_MARK = UInt16(0x8000)
comptime MORX5_DONT_ADVANCE = UInt16(0x4000)
comptime MORX5_CURRENT_BEFORE = UInt16(0x0800)
comptime MORX5_MARKED_BEFORE = UInt16(0x0400)


@fieldwise_init
struct AatMorxType5Result(Copyable, ImplicitlyCopyable):
    var budget_left: UInt32
    var expansion_limit_exceeded: Bool


def _morx5_u16(data: Span[UInt8, _], offset: Int) -> Optional[UInt16]:
    if offset < 0 or offset + 2 > len(data):
        return Optional[UInt16]()
    return (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])


def _morx5_u32(data: Span[UInt8, _], offset: Int) -> Optional[UInt32]:
    if offset < 0 or offset + 4 > len(data):
        return Optional[UInt32]()
    return (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])


def _morx5_insert(
    mut glyphs: List[GlyphInfo], at: Int, template_index: Int,
    actions: Span[UInt8, _], action_index: UInt16, count: Int, max_len: UInt32,
) -> Tuple[Bool, Bool]:
    if at < 0 or at > len(glyphs) or template_index < 0 or template_index >= len(glyphs) or count < 0:
        return (False, False)
    var end = UInt64(action_index) * UInt64(2) + UInt64(count) * UInt64(2)
    if end > UInt64(len(actions)):
        return (False, False)
    if UInt64(len(glyphs)) + UInt64(count) > UInt64(max_len):
        return (False, True)
    var source = glyphs[template_index]
    var template = GlyphInfo(source.gid, source.cluster)
    template.codepoint = source.codepoint
    template.mask = source.mask
    template.feat_mask = source.feat_mask
    template.substituted = True
    for i in range(count):
        var gid = _morx5_u16(actions, Int(action_index) * 2 + i * 2)
        if not gid:
            return (False, False)
        var inserted = template.copy()
        inserted.gid = gid.value()
        glyphs.insert(at + i, inserted)
    return (True, False)


def aat_morx_type5_apply(
    body: Span[UInt8, _], mut glyphs: List[GlyphInfo], max_len: UInt32, mut budget: UInt32,
    emit_eot: Bool = True,
) -> AatMorxType5Result:
    """Apply upstream type-5 mark/current insertions to one STX body."""
    if len(glyphs) == 0 or budget == 0 or len(body) < 20 or not aat_stx_valid(body, 8):
        return AatMorxType5Result(budget, False)
    var actions_offset = _morx5_u32(body, 16)
    if not actions_offset or actions_offset.value() > UInt32(len(body)):
        return AatMorxType5Result(budget, False)
    var classes = _morx5_u32(body, 0)
    var class_offset = _morx5_u32(body, 4)
    if not classes or not class_offset:
        return AatMorxType5Result(budget, False)
    var class_table = body[Int(class_offset.value()):]
    var actions = body[Int(actions_offset.value()):]
    var state = UInt16(0)
    var index = UInt32(0)
    var mark = -1
    var eot_steps = UInt8(0)
    var expansion_error = False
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
        var current_index = _morx5_u16(body, Int(step.payload_offset))
        var mark_index = _morx5_u16(body, Int(step.payload_offset) + 2)
        if not current_index or not mark_index:
            break
        var post_mark_inserted = 0
        var mark_count = Int(step.flags & UInt16(0x001F))
        if mark_index.value() != 0xFFFF and mark_count > 0 and mark >= 0 and mark < len(glyphs):
            var before = (step.flags & MORX5_MARKED_BEFORE) != 0
            var at = mark if before else mark + 1
            var inserted = _morx5_insert(glyphs, at, mark, actions, mark_index.value(), mark_count, max_len)
            if inserted[1]:
                expansion_error = True
                break
            if inserted[0]:
                if at <= Int(index):
                    index += UInt32(mark_count)
                elif at == Int(index) + 1:
                    post_mark_inserted = mark_count
                if before:
                    mark += mark_count
        if (step.flags & MORX5_SET_MARK) != 0 and not is_eot and Int(index) < len(glyphs):
            mark = Int(index)
        var current_count = Int((step.flags >> 5) & UInt16(0x001F))
        if current_index.value() != 0xFFFF and current_count > 0 and not is_eot and Int(index) < len(glyphs):
            var before = (step.flags & MORX5_CURRENT_BEFORE) != 0
            var at = Int(index) if before else Int(index) + 1
            var inserted = _morx5_insert(glyphs, at, Int(index), actions, current_index.value(), current_count, max_len)
            if inserted[1]:
                expansion_error = True
                break
            if inserted[0]:
                if mark >= 0 and at <= mark:
                    mark += current_count
                if (step.flags & MORX5_DONT_ADVANCE) == 0:
                    index += UInt32(current_count)
                elif not before:
                    index += 1
        if not is_eot and (step.flags & MORX5_DONT_ADVANCE) == 0:
            index += UInt32(post_mark_inserted)
        var next = aat_advance_state(
            state, index, eot_steps, step.new_state, (step.flags & MORX5_DONT_ADVANCE) != 0, is_eot,
        )
        if not next.advanced:
            break
        state = next.state
        index = next.index
        eot_steps = next.eot_steps
    if expansion_error:
        return AatMorxType5Result(budget, True)
    var kept = List[GlyphInfo]()
    for glyph in glyphs:
        if glyph.gid != 0xFFFF:
            kept.append(glyph)
    glyphs = kept^
    return AatMorxType5Result(budget, expansion_error)
