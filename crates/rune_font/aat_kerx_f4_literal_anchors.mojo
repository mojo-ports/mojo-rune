# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Decode literal anchor coordinates from kerx format-4 action records."""


def _kerx_f4_i16(data: Span[UInt8, _], off: Int) -> Optional[Int32]:
    if off < 0 or off + 2 > len(data):
        return Optional[Int32]()
    var raw = (UInt16(data[off]) << 8) | UInt16(data[off + 1])
    var value = Int32(raw)
    if value >= 32768:
        value -= 65536
    return value


def aat_kerx_f4_literal_anchors(actions: Span[UInt8, _], action_idx: UInt32) -> Optional[Tuple[Int32, Int32, Int32, Int32]]:
    var base = UInt64(action_idx) * 8
    if base + 8 > UInt64(len(actions)):
        return Optional[Tuple[Int32, Int32, Int32, Int32]]()
    var mx = _kerx_f4_i16(actions, Int(base))
    var my = _kerx_f4_i16(actions, Int(base + 2))
    var cx = _kerx_f4_i16(actions, Int(base + 4))
    var cy = _kerx_f4_i16(actions, Int(base + 6))
    if not mx or not my or not cx or not cy:
        return Optional[Tuple[Int32, Int32, Int32, Int32]]()
    return Tuple(mx.value(), my.value(), cx.value(), cy.value())
