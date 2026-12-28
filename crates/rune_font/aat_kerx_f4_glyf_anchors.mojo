# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resolve kerx format-4 glyf-point actions from supplied outline points."""


def _kerx_f4g_u16(data: Span[UInt8, _], off: Int) -> Optional[UInt16]:
    if off < 0 or off + 2 > len(data):
        return Optional[UInt16]()
    return (UInt16(data[off]) << 8) | UInt16(data[off + 1])


def aat_kerx_f4_glyf_anchors(
    actions: Span[UInt8, _],
    action_idx: UInt32,
    mark_x: Span[Float32, _],
    mark_y: Span[Float32, _],
    curr_x: Span[Float32, _],
    curr_y: Span[Float32, _],
) -> Optional[Tuple[Float32, Float32, Float32, Float32]]:
    var base = UInt64(action_idx) * 4
    if base + 4 > UInt64(len(actions)):
        return Optional[Tuple[Float32, Float32, Float32, Float32]]()
    var mark_idx = _kerx_f4g_u16(actions, Int(base))
    var curr_idx = _kerx_f4g_u16(actions, Int(base + 2))
    if not mark_idx or not curr_idx:
        return Optional[Tuple[Float32, Float32, Float32, Float32]]()
    var mi = Int(mark_idx.value())
    var ci = Int(curr_idx.value())
    if mi >= len(mark_x) or mi >= len(mark_y) or ci >= len(curr_x) or ci >= len(curr_y):
        return Optional[Tuple[Float32, Float32, Float32, Float32]]()
    return Tuple(mark_x[mi], mark_y[mi], curr_x[ci], curr_y[ci])
