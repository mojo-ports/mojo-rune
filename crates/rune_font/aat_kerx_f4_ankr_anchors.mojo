# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resolve kerx format-4 action records through an ankr table."""

from rune_font.aat_ankr import aat_ankr_status
from rune_font.aat_ankr_generic_table import aat_ankr_generic_table_anchor


def _kerx_f4a_u16(data: Span[UInt8, _], off: Int) -> Optional[UInt16]:
    if off < 0 or off + 2 > len(data):
        return Optional[UInt16]()
    return (UInt16(data[off]) << 8) | UInt16(data[off + 1])


def aat_kerx_f4_ankr_anchors(
    actions: Span[UInt8, _], action_idx: UInt32, ankr_data: Span[UInt8, _], mark_gid: UInt16, curr_gid: UInt16
) -> Optional[Tuple[Int32, Int32, Int32, Int32]]:
    var base = UInt64(action_idx) * 4
    if base + 4 > UInt64(len(actions)) or aat_ankr_status(ankr_data) != 0:
        return Optional[Tuple[Int32, Int32, Int32, Int32]]()
    var mark_idx = _kerx_f4a_u16(actions, Int(base))
    var curr_idx = _kerx_f4a_u16(actions, Int(base + 2))
    if not mark_idx or not curr_idx:
        return Optional[Tuple[Int32, Int32, Int32, Int32]]()
    var mark = aat_ankr_generic_table_anchor(ankr_data, mark_gid, mark_idx.value())
    var curr = aat_ankr_generic_table_anchor(ankr_data, curr_gid, curr_idx.value())
    var mx: Int32 = 0
    var my: Int32 = 0
    var cx: Int32 = 0
    var cy: Int32 = 0
    if mark:
        mx = Int32(mark.value()[0])
        my = Int32(mark.value()[1])
    if curr:
        cx = Int32(curr.value()[0])
        cy = Int32(curr.value()[1])
    return Tuple(mx, my, cx, cy)
