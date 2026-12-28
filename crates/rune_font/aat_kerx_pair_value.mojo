# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Read horizontal scalar kerning across supported kerx pair subtables."""

from rune_font.aat_kerx_header import parse_aat_kerx_header
from rune_font.aat_kerx_subtable_header import aat_kerx_subtable_header
from rune_font.aat_kerx_coverage import aat_kerx_coverage
from rune_font.aat_kerx_format0 import aat_kerx_format0_pair
from rune_font.aat_kerx_format2 import aat_kerx_format2_pair
from rune_font.aat_kerx_format6 import aat_kerx_format6_pair


def _kerx_pair_saturating_add(a: Int32, b: Int32) -> Int32:
    var sum = Int64(a) + Int64(b)
    if sum > 2147483647:
        return Int32(2147483647)
    if sum < -2147483648:
        return Int32(-2147483648)
    return Int32(sum)


def aat_kerx_pair_value(data: Span[UInt8, _], left: UInt16, right: UInt16) -> Optional[Int32]:
    var header = parse_aat_kerx_header(data)
    if not header:
        return Optional[Int32]()
    var off = 8
    var total: Int32 = 0
    var count = Int(header.value().subtable_count)
    if count > 256:
        count = 256
    for _ in range(count):
        var parsed = aat_kerx_subtable_header(data, off)
        if not parsed:
            break
        var h = parsed.value()
        var cov = aat_kerx_coverage(h[1], False)
        if not cov.pair_value_eligible:
            off = h[3]
            continue
        var sub = data[off:h[3]]
        var value = Optional[Int32]()
        if cov.format == 0 and h[2] == 0:
            value = aat_kerx_format0_pair(sub[12:], left, right)
        elif cov.format == 2 and h[2] == 0:
            value = aat_kerx_format2_pair(sub, left, right)
        elif cov.format == 6:
            value = aat_kerx_format6_pair(sub, h[2], left, right)
        if value:
            total = _kerx_pair_saturating_add(total, value.value())
        off = h[3]
    return total
