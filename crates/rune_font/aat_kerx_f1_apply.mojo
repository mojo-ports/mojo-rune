# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Execute one bounded kerx format-1 state machine over supplied glyph records."""

from rune_font.aat_stx import aat_stx_valid
from rune_font.aat_stx_payload import aat_stx_entry_view
from rune_font.aat_class_of import aat_class_of
from rune_font.aat_state_advance import aat_advance_state

comptime KERX_F1_PUSH = UInt16(0x8000)
comptime KERX_F1_DONT_ADVANCE = UInt16(0x4000)
comptime KERX_F1_RESET = UInt16(0x2000)
comptime KERX_F1_STACK_CAP = 8


@fieldwise_init
struct AatKerxF1Glyph(Copyable, ImplicitlyCopyable):
    var gid: UInt16
    var cluster: UInt32
    var x_advance: Float32
    var x_offset: Float32
    var y_offset: Float32
    var attach_type: UInt8
    var attach_chain: Int32


def _kerx_f1_u16(data: Span[UInt8, _], off: Int) -> Optional[UInt16]:
    if off < 0 or off + 2 > len(data):
        return Optional[UInt16]()
    return (UInt16(data[off]) << 8) | UInt16(data[off + 1])


def _kerx_f1_u32(data: Span[UInt8, _], off: Int) -> Optional[UInt32]:
    if off < 0 or off + 4 > len(data):
        return Optional[UInt32]()
    return (UInt32(data[off]) << 24) | (UInt32(data[off + 1]) << 16) | (UInt32(data[off + 2]) << 8) | UInt32(data[off + 3])


def _kerx_f1_cluster_enabled(clusters: Span[UInt32, _], cluster: UInt32) -> Bool:
    for item in clusters:
        if item == cluster:
            return True
    return False


def aat_kerx_f1_apply(
    body: Span[UInt8, _],
    tuple_count: UInt32,
    cross_stream: Bool,
    enabled_clusters: Span[UInt32, _],
    mut glyphs: List[AatKerxF1Glyph],
    mut budget: UInt32,
):
    if not aat_stx_valid(body, 6):
        return
    var n_classes = _kerx_f1_u32(body, 0)
    var class_off = _kerx_f1_u32(body, 4)
    var values_off = _kerx_f1_u32(body, 16)
    if not n_classes or not class_off or not values_off:
        return
    if class_off.value() > UInt32(len(body)) or values_off.value() > UInt32(len(body)):
        return
    var class_table = body[Int(class_off.value()):]
    var values = body[Int(values_off.value()):]
    var stride = Int(tuple_count)
    if stride == 0:
        stride = 1
    var state = UInt16(0)
    var index = UInt32(0)
    var stack = List[UInt32]()
    for _ in range(KERX_F1_STACK_CAP):
        stack.append(0)
    var depth = 0
    var eot_steps = UInt8(0)
    while budget > 0:
        budget -= 1
        var is_eot = index >= UInt32(len(glyphs))
        var class_id = UInt16(0)
        if not is_eot:
            class_id = aat_class_of(class_table, n_classes.value(), glyphs[Int(index)].gid)
        var entry = aat_stx_entry_view(body, 6, state, class_id)
        if not entry:
            break
        var step = entry.value()
        var flags = step.flags
        if (flags & KERX_F1_RESET) != 0:
            depth = 0
        if (flags & KERX_F1_PUSH) != 0 and not is_eot:
            if depth == KERX_F1_STACK_CAP:
                for i in range(KERX_F1_STACK_CAP - 1):
                    stack[i] = stack[i + 1]
                depth -= 1
            stack[depth] = index
            depth += 1
        var action_index = _kerx_f1_u16(body, Int(step.payload_offset))
        if (not action_index or action_index.value() == 0xFFFF) and depth > 0:
            action_index = Optional[UInt16](0xFFFF)
        if action_index and action_index.value() != 0xFFFF and depth > 0:
            var ai = Int(action_index.value())
            var last = False
            while not last and depth > 0:
                depth -= 1
                var pos = stack[depth]
                var off = ai * 2
                var raw = _kerx_f1_u16(values, off)
                if not raw:
                    break
                var next_ai = ai + stride
                var signed_raw = Int32(raw.value())
                if signed_raw >= 32768:
                    signed_raw -= 65536
                last = (raw.value() & 1) != 0
                var value = signed_raw & Int32(0xFFFFFFFE)
                ai = next_ai
                if pos >= UInt32(len(glyphs)) or not _kerx_f1_cluster_enabled(enabled_clusters, glyphs[Int(pos)].cluster):
                    continue
                if cross_stream:
                    if value == -32768:
                        glyphs[Int(pos)].attach_type = 0
                        glyphs[Int(pos)].attach_chain = 0
                        glyphs[Int(pos)].y_offset = 0.0
                    elif glyphs[Int(pos)].attach_type != 0:
                        glyphs[Int(pos)].y_offset += Float32(value)
                else:
                    glyphs[Int(pos)].x_advance += Float32(value)
                    glyphs[Int(pos)].x_offset += Float32(value)
        var advanced = aat_advance_state(
            state, index, eot_steps, step.new_state, (flags & KERX_F1_DONT_ADVANCE) != 0, is_eot
        )
        if not advanced.advanced:
            break
        state = advanced.state
        index = advanced.index
        eot_steps = advanced.eot_steps
