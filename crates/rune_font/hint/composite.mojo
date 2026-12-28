# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/composite.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Composite glyph component parsing and transform helpers for hinted loading.

Deviations:
- Rust `impl HintLoader { fn load_composite }` recurses into `load_glyph`. Mojo has no import
  cycles, so the recursive driver `load_composite` lives in `glyph.mojo`; this file holds the
  component record, the flag-driven parser, the instructions reader, and the alpha-max-beta-min
  `hypot_16` helper.
- `HintCompOffset` (an enum) is two fields: `is_xy` selects the XY offset (`dx`, `dy`, `round`) or
  the matched-points offset (`parent`, `child`).
- Rust `Cursor` reads with `?`; the Mojo `Cursor` sets a sticky `fail` flag, checked after the
  component loop. The error is the same `InvalidTable(GLYF)`.
"""
from rune_font.be import *
from rune_font.glyf import MAX_COMPOSITE_COMPONENTS
from rune_font.hint.math import *
from rune_font.hint.zone import TOUCH_BOTH

comptime ARG_1_AND_2_ARE_WORDS: UInt16 = 0x0001
comptime ARGS_ARE_XY_VALUES: UInt16 = 0x0002
comptime ROUND_XY_TO_GRID: UInt16 = 0x0004
comptime WE_HAVE_A_SCALE: UInt16 = 0x0008
comptime MORE_COMPONENTS: UInt16 = 0x0020
comptime WE_HAVE_AN_X_AND_Y_SCALE: UInt16 = 0x0040
comptime WE_HAVE_A_TWO_BY_TWO: UInt16 = 0x0080
comptime WE_HAVE_INSTRUCTIONS: UInt16 = 0x0100
comptime USE_MY_METRICS: UInt16 = 0x0200
comptime SCALED_COMPONENT_OFFSET: UInt16 = 0x0800
comptime UNSCALED_COMPONENT_OFFSET: UInt16 = 0x1000


@fieldwise_init
struct HintComponent(Copyable, ImplicitlyCopyable):
    var gid: UInt16
    var is_xy: Bool
    var dx: Int32
    var dy: Int32
    var round: Bool
    var parent: Int
    var child: Int
    var xx: Int32
    var yx: Int32
    var xy: Int32
    var yy: Int32
    var have_xform: Bool
    var scaled_offset: Bool
    var use_my_metrics: Bool


def read_bytes_checked(data: List[UInt8], mut cur: Cursor, count: Int) -> List[UInt8]:
    """Reads `count` bytes; sets `cur.fail` (and returns empty) when the data is short."""
    var out = List[UInt8]()
    if cur.fail or count < 0 or cur.offset + count > len(data):
        cur.fail = True
        return out^
    for k in range(count):
        out.append(data[cur.offset + k])
    cur.offset += count
    return out^


def read_i8_value(data: List[UInt8], mut cur: Cursor) -> Int32:
    return Int32(Int(cur.i8(data)))


def parse_components(
    data: List[UInt8],
    mut cur: Cursor,
    mut components: List[HintComponent],
    mut visited: Int,
    mut have_instructions: Bool,
) raises:
    """Reads the component records of one composite glyph (until `MORE_COMPONENTS` is clear)."""
    while True:
        visited += 1
        if visited > MAX_COMPOSITE_COMPONENTS:
            raise invalid_table(GLYF)
        var flags = cur.u16(data)
        var comp_gid = cur.u16(data)
        var round_xy = (flags & ROUND_XY_TO_GRID) != 0
        var is_xy = (flags & ARGS_ARE_XY_VALUES) != 0
        var is_words = (flags & ARG_1_AND_2_ARE_WORDS) != 0
        var dx: Int32 = 0
        var dy: Int32 = 0
        var parent = 0
        var child = 0
        if is_xy and is_words:
            dx = Int32(Int(cur.i16(data)))
            dy = Int32(Int(cur.i16(data)))
        elif is_xy:
            dx = read_i8_value(data, cur)
            dy = read_i8_value(data, cur)
        elif is_words:
            parent = Int(cur.u16(data))
            child = Int(cur.u16(data))
        else:
            parent = Int(cur.u8(data))
            child = Int(cur.u8(data))
        var xx: Int32 = 1 << 16
        var yx: Int32 = 0
        var xy: Int32 = 0
        var yy: Int32 = 1 << 16
        var have_xform = False
        if (flags & WE_HAVE_A_SCALE) != 0:
            var s = Int32(Int(cur.i16(data))) << 2
            xx = s
            yy = s
            have_xform = True
        elif (flags & WE_HAVE_AN_X_AND_Y_SCALE) != 0:
            xx = Int32(Int(cur.i16(data))) << 2
            yy = Int32(Int(cur.i16(data))) << 2
            have_xform = True
        elif (flags & WE_HAVE_A_TWO_BY_TWO) != 0:
            xx = Int32(Int(cur.i16(data))) << 2
            yx = Int32(Int(cur.i16(data))) << 2
            xy = Int32(Int(cur.i16(data))) << 2
            yy = Int32(Int(cur.i16(data))) << 2
            have_xform = True
        have_instructions = have_instructions or ((flags & WE_HAVE_INSTRUCTIONS) != 0)
        var scaled_offset = (flags & (SCALED_COMPONENT_OFFSET | UNSCALED_COMPONENT_OFFSET)) == SCALED_COMPONENT_OFFSET
        components.append(
            HintComponent(
                comp_gid,
                is_xy,
                dx,
                dy,
                round_xy,
                parent,
                child,
                xx,
                yx,
                xy,
                yy,
                have_xform,
                scaled_offset,
                (flags & USE_MY_METRICS) != 0,
            )
        )
        if cur.fail:
            raise invalid_table(GLYF)
        if (flags & MORE_COMPONENTS) == 0:
            break


def read_composite_instructions(
    data: List[UInt8], mut cur: Cursor, have_instructions: Bool
) raises -> List[UInt8]:
    """Reads the trailing `instructions` of a composite when `WE_HAVE_INSTRUCTIONS` was seen."""
    if have_instructions and cur.remaining(data) >= 2:
        var len = Int(cur.u16(data))
        if cur.fail:
            raise invalid_table(GLYF)
        var ins = read_bytes_checked(data, cur, len)
        if cur.fail:
            raise invalid_table(GLYF)
        return ins^
    return List[UInt8]()


def hypot_16(a: Int32, b: Int32) -> Int32:
    """FreeType's alpha-max-beta-min approximation for `SCALED_COMPONENT_OFFSET` in 16.16."""
    var aa = a
    if aa < 0:
        aa = wneg(aa)
    var bb = b
    if bb < 0:
        bb = wneg(bb)
    if aa > bb:
        return wadd(aa, wrap32(Int64(wmul(bb, 3)) >> 3))
    return wadd(bb, wrap32(Int64(wmul(aa, 3)) >> 3))
