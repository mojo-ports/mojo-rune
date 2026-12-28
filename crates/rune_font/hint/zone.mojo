# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/zone.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Twilight and glyph point zones, `FDEF`/`IDEF` definition tables, touch flags.

Deviations:
- `ZoneId`, `CoordAxis`, `ProgramKind` are Int codes (`ZONE_*`, `AXIS_*`, `PROG_*`).
- `DefTable::Ref` / `DefTable::Mut` become plain `List[FuncDef]` arguments; `allocate` and `set`
  take `is_mut` and raise `HE_DEFINITION_IN_GLYPH` when it is False (the Rust `Ref` arm).
- Rust `&mut Point26` accessors become checked index helpers plus direct list element writes.
- `allocated_bytes` (scratch accounting only) is not ported.
"""
from rune_font.hint.error import *
from rune_font.hint.math import Point26, PointI32

comptime ON_CURVE: UInt8 = 0x01
comptime TOUCH_X: UInt8 = 0x02
comptime TOUCH_Y: UInt8 = 0x04
comptime TOUCH_BOTH: UInt8 = TOUCH_X | TOUCH_Y

comptime ZONE_TWILIGHT = 0
comptime ZONE_GLYPH = 1

comptime AXIS_BOTH = 0
comptime AXIS_X = 1
comptime AXIS_Y = 2

comptime PROG_FONT = 0
comptime PROG_PREP = 1
comptime PROG_GLYPH = 2


def zone_id_from_i32(value: Int32) raises HintError -> Int:
    if value == 0:
        return ZONE_TWILIGHT
    if value == 1:
        return ZONE_GLYPH
    raise HintError(HE_INVALID_ZONE, Int(value))


def axis_touch_mask(axis: Int) -> UInt8:
    if axis == AXIS_X:
        return TOUCH_X
    if axis == AXIS_Y:
        return TOUCH_Y
    return TOUCH_BOTH


@fieldwise_init
struct FuncDef(Copyable, ImplicitlyCopyable):
    var start: UInt32
    var end: UInt32
    var key: Int32
    var program: Int
    var active: Bool


def func_def_empty() -> FuncDef:
    return FuncDef(0, 0, 0, PROG_FONT, False)


def def_get(defs: List[FuncDef], key: Int32) raises HintError -> FuncDef:
    """`DefTable::get`: direct index when `key` fits, else a reverse scan for an active match."""
    var r = def_get_counted(defs, key)
    return r[0]


def def_lookup(defs: List[FuncDef], key: Int32) -> Tuple[Bool, FuncDef, Int]:
    """Non-raising `get_counted`: (found, definition, slots inspected)."""
    var steps = 0
    if key >= 0 and Int(key) < len(defs):
        steps = 1
        var d = defs[Int(key)]
        if d.active and d.key == key:
            return (True, d, 1)
    var i = len(defs) - 1
    while i >= 0:
        steps += 1
        var d = defs[i]
        if d.active and d.key == key:
            return (True, d, steps)
        i -= 1
    return (False, func_def_empty(), steps)


def def_get_counted(defs: List[FuncDef], key: Int32) raises HintError -> Tuple[FuncDef, Int]:
    """`DefTable::get_counted`: returns the definition and the number of slots inspected."""
    var r = def_lookup(defs, key)
    if not r[0]:
        raise HintError(HE_INVALID_DEFINITION, Int(key))
    return (r[1], r[2])


def def_allocate(mut defs: List[FuncDef], key: Int32, is_mut: Bool) raises HintError -> Int:
    """`DefTable::allocate_index`: reuses or claims a slot for `key` and returns its index."""
    if not is_mut:
        raise HintError(HE_DEFINITION_IN_GLYPH, 0)
    var direct = False
    if key >= 0 and Int(key) < len(defs):
        direct = (not defs[Int(key)].active) or defs[Int(key)].key == key
    var ix: Int
    if direct:
        ix = Int(key)
    else:
        var slot = -1
        var i = len(defs) - 1
        while i >= 0:
            if defs[i].active:
                if defs[i].key == key:
                    slot = i
                    break
            elif slot < 0:
                slot = i
            i -= 1
        if slot < 0:
            raise HintError(HE_TOO_MANY_DEFINITIONS, 0)
        ix = slot
    defs[ix] = FuncDef(0, 0, key, PROG_FONT, False)
    return ix


def def_set(mut defs: List[FuncDef], index: Int, d: FuncDef, is_mut: Bool) raises HintError:
    """`DefTable::set`."""
    if not is_mut:
        raise HintError(HE_DEFINITION_IN_GLYPH, 0)
    if index < 0 or index >= len(defs):
        raise HintError(HE_TOO_MANY_DEFINITIONS, 0)
    defs[index] = d


@fieldwise_init
struct Zone(Copyable):
    """Point zone: original and current coordinates, unscaled points, tags, contour ends."""
    var orig: List[Point26]
    var cur: List[Point26]
    var unscaled: List[PointI32]
    var tags: List[UInt8]
    var contours: List[UInt16]

    @staticmethod
    def new() -> Zone:
        return Zone(List[Point26](), List[Point26](), List[PointI32](), List[UInt8](), List[UInt16]())

    def resize_zero(mut self, length: Int):
        """Resizes `orig`, `cur`, `unscaled`, `tags` to `length` zeros; clears `contours`."""
        self.orig = List[Point26](length=length, fill=Point26(0, 0))
        self.cur = List[Point26](length=length, fill=Point26(0, 0))
        self.unscaled = List[PointI32](length=length, fill=PointI32(0, 0))
        self.tags = List[UInt8](length=length, fill=0)
        self.contours = List[UInt16]()

    def len(self) -> Int:
        return len(self.cur)

    def is_empty(self) -> Bool:
        return len(self.cur) == 0

    def check_point(self, index: Int) raises HintError:
        if index < 0 or index >= len(self.cur):
            raise HintError(HE_INVALID_POINT_INDEX, index)

    def point(self, index: Int) raises HintError -> Point26:
        if index < 0 or index >= len(self.cur):
            raise HintError(HE_INVALID_POINT_INDEX, index)
        return self.cur[index]

    def original(self, index: Int) raises HintError -> Point26:
        if index < 0 or index >= len(self.orig):
            raise HintError(HE_INVALID_POINT_INDEX, index)
        return self.orig[index]

    def unscaled_point(self, index: Int) -> PointI32:
        if index < 0 or index >= len(self.unscaled):
            return PointI32(0, 0)
        return self.unscaled[index]

    def contour(self, index: Int) raises HintError -> UInt16:
        if index < 0 or index >= len(self.contours):
            raise HintError(HE_INVALID_CONTOUR_INDEX, index)
        return self.contours[index]

    def _tag_check(self, index: Int) raises HintError:
        if index < 0 or index >= len(self.tags):
            raise HintError(HE_INVALID_POINT_INDEX, index)

    def touch(mut self, index: Int, axis: Int) raises HintError:
        self._tag_check(index)
        self.tags[index] = self.tags[index] | axis_touch_mask(axis)

    def untouch(mut self, index: Int, axis: Int) raises HintError:
        self._tag_check(index)
        self.tags[index] = self.tags[index] & ~axis_touch_mask(axis)

    def is_touched(self, index: Int, axis: Int) raises HintError -> Bool:
        self._tag_check(index)
        return (self.tags[index] & axis_touch_mask(axis)) != 0

    def flip_on_curve(mut self, index: Int) raises HintError:
        self._tag_check(index)
        self.tags[index] = self.tags[index] ^ ON_CURVE

    def set_on_curve(mut self, start: Int, end: Int, on: Bool) raises HintError:
        if start < 0 or end < start or end > len(self.tags):
            raise HintError(HE_INVALID_POINT_INDEX, start)
        for i in range(start, end):
            if on:
                self.tags[i] = self.tags[i] | ON_CURVE
            else:
                self.tags[i] = self.tags[i] & ~ON_CURVE
