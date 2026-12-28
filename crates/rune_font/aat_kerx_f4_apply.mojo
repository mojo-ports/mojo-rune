# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Run kerx format-4 state transitions for literal-coordinate actions."""

from rune_font.aat_stx import aat_stx_valid
from rune_font.aat_stx_payload import aat_stx_entry_view
from rune_font.aat_class_of import aat_class_of
from rune_font.aat_state_advance import aat_advance_state
from rune_font.aat_kerx_f1_apply import AatKerxF1Glyph
from rune_font.aat_kerx_f4_literal_anchors import aat_kerx_f4_literal_anchors
from rune_font.aat_kerx_f4_ankr_anchors import aat_kerx_f4_ankr_anchors
from rune_font.otl import ATTACH_MARK
from rune_font.sfnt import FontRef
from rune_font.glyf import GlyphScratch, outline_glyf_glyph
from rune_font.shape_fallback import NullOutlineSink

comptime KERX_F4_MARK = UInt16(0x8000)
comptime KERX_F4_DONT_ADVANCE = UInt16(0x4000)
comptime KERX_F4_ACTION_OFFSET_MASK = UInt32(0x00FFFFFF)


def _kerx_f4_apply_u16(data: Span[UInt8, _], off: Int) -> Optional[UInt16]:
    if off < 0 or off + 2 > len(data):
        return Optional[UInt16]()
    return (UInt16(data[off]) << 8) | UInt16(data[off + 1])


def _kerx_f4_apply_u32(data: Span[UInt8, _], off: Int) -> Optional[UInt32]:
    if off < 0 or off + 4 > len(data):
        return Optional[UInt32]()
    return (UInt32(data[off]) << 24) | (UInt32(data[off + 1]) << 16) | (UInt32(data[off + 2]) << 8) | UInt32(data[off + 3])


def _kerx_f4_control_point(
    font: FontRef, gid: UInt16, point_index: UInt16, coords: List[Int16], mut scratch: GlyphScratch,
) -> Optional[Tuple[Float32, Float32]]:
    var sink = NullOutlineSink()
    try:
        _ = outline_glyf_glyph(font, gid, coords, scratch, sink)
    except:
        return Optional[Tuple[Float32, Float32]]()
    if Int(point_index) >= len(scratch.points):
        return Optional[Tuple[Float32, Float32]]()
    return Tuple(scratch.points[Int(point_index)].x, scratch.points[Int(point_index)].y)


def aat_kerx_f4_apply(
    body: Span[UInt8, _], ankr_data: Span[UInt8, _], mut glyphs: List[AatKerxF1Glyph], mut budget: UInt32,
    font: Optional[FontRef] = None, coords: List[Int16] = List[Int16](),
):
    """Apply format-4 glyf-point, ankr, and literal-coordinate action records."""
    if len(glyphs) == 0 or not aat_stx_valid(body, 6):
        return
    var n_classes = _kerx_f4_apply_u32(body, 0)
    var class_off = _kerx_f4_apply_u32(body, 4)
    var f4_flags = _kerx_f4_apply_u32(body, 16)
    if not n_classes or not class_off or not f4_flags:
        return
    var action_type = f4_flags.value() >> 30
    if action_type > 2:
        return
    var action_off = Int(f4_flags.value() & KERX_F4_ACTION_OFFSET_MASK)
    if action_off > len(body):
        return
    var actions = body[action_off:]
    var state = UInt16(0)
    var index = UInt32(0)
    var mark = Optional[UInt32]()
    var eot_steps = UInt8(0)
    var scratch = GlyphScratch()
    while budget > 0:
        budget -= 1
        var is_eot = index >= UInt32(len(glyphs))
        var class_id = UInt16(0)
        if not is_eot:
            class_id = aat_class_of(body[Int(class_off.value()):], n_classes.value(), glyphs[Int(index)].gid)
        var entry = aat_stx_entry_view(body, 6, state, class_id)
        if not entry:
            break
        var e = entry.value()
        var action_idx = _kerx_f4_apply_u16(body, Int(e.payload_offset))
        if action_idx and action_idx.value() != 0xFFFF and not is_eot and mark:
            var mark_idx = mark.value()
            if mark_idx < UInt32(len(glyphs)):
                var dx = Optional[Float32]()
                var dy = Optional[Float32]()
                if action_type == 0 and font:
                    var action_base = Int(action_idx.value()) * 4
                    var mark_point = _kerx_f4_apply_u16(actions, action_base)
                    var curr_point = _kerx_f4_apply_u16(actions, action_base + 2)
                    if mark_point and curr_point:
                        var ma = _kerx_f4_control_point(
                            font.value(), glyphs[Int(mark_idx)].gid, mark_point.value(), coords, scratch,
                        )
                        var ca = _kerx_f4_control_point(
                            font.value(), glyphs[Int(index)].gid, curr_point.value(), coords, scratch,
                        )
                        if ma and ca:
                            dx = Optional[Float32](ma.value()[0] - ca.value()[0])
                            dy = Optional[Float32](ma.value()[1] - ca.value()[1])
                elif action_type == 1:
                    var anchors = aat_kerx_f4_ankr_anchors(
                        actions, UInt32(action_idx.value()), ankr_data,
                        glyphs[Int(mark_idx)].gid, glyphs[Int(index)].gid,
                    )
                    if anchors:
                        dx = Optional[Float32](Float32(anchors.value()[0] - anchors.value()[2]))
                        dy = Optional[Float32](Float32(anchors.value()[1] - anchors.value()[3]))
                else:
                    var anchors = aat_kerx_f4_literal_anchors(actions, UInt32(action_idx.value()))
                    if anchors:
                        dx = Optional[Float32](Float32(anchors.value()[0] - anchors.value()[2]))
                        dy = Optional[Float32](Float32(anchors.value()[1] - anchors.value()[3]))
                if dx and dy:
                    glyphs[Int(index)].x_offset = dx.value()
                    glyphs[Int(index)].y_offset = dy.value()
                    glyphs[Int(index)].attach_type = ATTACH_MARK
                    glyphs[Int(index)].attach_chain = Int32(mark_idx) - Int32(index)
        if (e.flags & KERX_F4_MARK) != 0 and not is_eot:
            mark = Optional[UInt32](index)
        var next = aat_advance_state(
            state, index, eot_steps, e.new_state, (e.flags & KERX_F4_DONT_ADVANCE) != 0, is_eot,
        )
        if not next.advanced:
            break
        state = next.state
        index = next.index
        eot_steps = next.eot_steps
