# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/use_shaper/table.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unicode Universal Shaping Engine categories used by OpenType syllable shaping."""

from rune_unicode.tabread import rd
from rune_font.use_data import STAGE0, STAGE1, STAGE2, STAGE3, LEAVES

# Size of the packed source data before hexadecimal encoding.

comptime USE_TABLE_BYTES = 5199
comptime MAX_TABLE_CP: UInt32 = 0xE1000

# HarfBuzz USE category discriminants.
comptime O: UInt8 = 0
comptime B: UInt8 = 1
comptime N: UInt8 = 4
comptime GB: UInt8 = 5
comptime CGJ: UInt8 = 6
comptime SUB: UInt8 = 11
comptime H: UInt8 = 12
comptime HN: UInt8 = 13
comptime ZWNJ: UInt8 = 14
comptime WJ: UInt8 = 16
comptime R: UInt8 = 18
comptime V_PRE: UInt8 = 22
comptime VM_PRE: UInt8 = 23
comptime F_ABV: UInt8 = 24
comptime F_BLW: UInt8 = 25
comptime F_PST: UInt8 = 26
comptime M_ABV: UInt8 = 27
comptime M_BLW: UInt8 = 28
comptime M_PST: UInt8 = 29
comptime M_PRE: UInt8 = 30
comptime CM_ABV: UInt8 = 31
comptime CM_BLW: UInt8 = 32
comptime V_ABV: UInt8 = 33
comptime V_BLW: UInt8 = 34
comptime V_PST: UInt8 = 35
comptime VM_ABV: UInt8 = 37
comptime VM_BLW: UInt8 = 38
comptime VM_PST: UInt8 = 39
comptime SM_ABV: UInt8 = 41
comptime SM_BLW: UInt8 = 42
comptime CS: UInt8 = 43
comptime IS: UInt8 = 44
comptime FM_ABV: UInt8 = 45
comptime FM_BLW: UInt8 = 46
comptime FM_PST: UInt8 = 47
comptime SK: UInt8 = 48
comptime G: UInt8 = 49
comptime J: UInt8 = 50
comptime SB: UInt8 = 51
comptime SE: UInt8 = 52
comptime HVM: UInt8 = 53
comptime HM: UInt8 = 54
comptime HR: UInt8 = 55
comptime RK: UInt8 = 56


def use_category(cp: UInt32) -> UInt8:
    """Return the USE category code for a Unicode code point."""
    if cp >= MAX_TABLE_CP:
        return O
    var value = Int(cp)
    var i0 = Int(rd(STAGE0.as_bytes(), value >> 12, 1))
    var i1 = Int(rd(STAGE1.as_bytes(), (i0 << 5) | ((value >> 7) & 31), 1))
    var i2 = Int(rd(STAGE2.as_bytes(), (i1 << 3) | ((value >> 4) & 7), 2))
    var i3 = Int(rd(STAGE3.as_bytes(), (i2 << 3) | ((value >> 1) & 7), 1))
    return UInt8(rd(LEAVES.as_bytes(), (i3 << 1) | (value & 1), 1))
