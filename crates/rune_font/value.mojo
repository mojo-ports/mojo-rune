# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/value.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""GPOS value records, anchors, mark records and attachment-chain resolution."""
from rune_font.be import *
from rune_font.view import View
from rune_font.hvar import ItemVariationStore
from rune_font.otl import GlyphInfo, ATTACH_NONE, ATTACH_CURSIVE, ATTACH_MARK, popcount16, value_record_size

comptime VF_X_PLACEMENT: UInt16 = 0x0001
comptime VF_Y_PLACEMENT: UInt16 = 0x0002
comptime VF_X_ADVANCE: UInt16 = 0x0004
comptime VF_Y_ADVANCE: UInt16 = 0x0008
comptime VF_X_PLA_DEVICE: UInt16 = 0x0010
comptime VF_Y_PLA_DEVICE: UInt16 = 0x0020
comptime VF_X_ADV_DEVICE: UInt16 = 0x0040
comptime VF_Y_ADV_DEVICE: UInt16 = 0x0080
comptime VARIATION_INDEX_FORMAT: UInt16 = 0x8000


@fieldwise_init
struct ValueDelta(Copyable, ImplicitlyCopyable):
    var x_pla: Float32
    var y_pla: Float32
    var x_adv: Float32
    var y_adv: Float32

    @staticmethod
    def zero() -> ValueDelta:
        return ValueDelta(0.0, 0.0, 0.0, 0.0)

    def apply(self, mut glyph: GlyphInfo):
        glyph.x_offset += self.x_pla
        glyph.y_offset += self.y_pla
        glyph.x_advance += self.x_adv
        glyph.y_advance += self.y_adv


def device_delta(
    d: List[UInt8], parent: View, offset: UInt16, ivs: Optional[ItemVariationStore], coords: List[Int16]
) -> Float32:
    if offset == 0 or len(coords) == 0:
        return 0.0
    if not ivs:
        return 0.0
    var dev = parent.tail(Int(offset))
    if not dev:
        return 0.0
    var dv = dev.value()
    var fmt = dv.u16(d, 4)
    if not fmt or fmt.value() != VARIATION_INDEX_FORMAT:
        return 0.0
    var outer = dv.u16(d, 0)
    var inner = dv.u16(d, 2)
    if not outer or not inner:
        return 0.0
    return ivs.value().compute_delta(outer.value(), inner.value(), coords)


def read_value_record(
    d: List[UInt8],
    parent: View,
    rec: View,
    off0: Int,
    fmt: UInt16,
    ivs: Optional[ItemVariationStore],
    coords: List[Int16],
) -> ValueDelta:
    var out = ValueDelta.zero()
    if fmt == 0:
        return out
    var off = off0
    if (fmt & VF_X_PLACEMENT) != 0:
        out.x_pla = Float32(Int(rec.i16(d, off).or_else(0)))
        off += 2
    if (fmt & VF_Y_PLACEMENT) != 0:
        out.y_pla = Float32(Int(rec.i16(d, off).or_else(0)))
        off += 2
    if (fmt & VF_X_ADVANCE) != 0:
        out.x_adv = Float32(Int(rec.i16(d, off).or_else(0)))
        off += 2
    if (fmt & VF_Y_ADVANCE) != 0:
        out.y_adv = Float32(Int(rec.i16(d, off).or_else(0)))
        off += 2
    if (fmt & VF_X_PLA_DEVICE) != 0:
        out.x_pla += device_delta(d, parent, rec.u16(d, off).or_else(0), ivs, coords)
        off += 2
    if (fmt & VF_Y_PLA_DEVICE) != 0:
        out.y_pla += device_delta(d, parent, rec.u16(d, off).or_else(0), ivs, coords)
        off += 2
    if (fmt & VF_X_ADV_DEVICE) != 0:
        out.x_adv += device_delta(d, parent, rec.u16(d, off).or_else(0), ivs, coords)
        off += 2
    if (fmt & VF_Y_ADV_DEVICE) != 0:
        out.y_adv += device_delta(d, parent, rec.u16(d, off).or_else(0), ivs, coords)
    return out


def read_anchor(
    d: List[UInt8], parent: View, offset: UInt16, ivs: Optional[ItemVariationStore], coords: List[Int16]
) -> Optional[Tuple[Float32, Float32]]:
    if offset == 0:
        return None
    var anchor = parent.tail(Int(offset))
    if not anchor:
        return None
    var a = anchor.value()
    var fmt = a.u16(d, 0)
    var xi = a.i16(d, 2)
    var yi = a.i16(d, 4)
    if not fmt or not xi or not yi:
        return None
    var x = Float32(Int(xi.value()))
    var y = Float32(Int(yi.value()))
    if fmt.value() == 1:
        pass
    elif fmt.value() == 2:
        if not a.u16(d, 6):
            return None
    elif fmt.value() == 3:
        var xd = a.u16(d, 6)
        var yd = a.u16(d, 8)
        if not xd or not yd:
            return None
        x += device_delta(d, a, xd.value(), ivs, coords)
        y += device_delta(d, a, yd.value(), ivs, coords)
    else:
        return None
    return Optional[Tuple[Float32, Float32]]((x, y))


def read_mark_record(
    d: List[UInt8], mark_array: View, cov_idx: Int, ivs: Optional[ItemVariationStore], coords: List[Int16]
) -> Optional[Tuple[Int, Tuple[Float32, Float32]]]:
    var count = mark_array.u16(d, 0)
    if not count:
        return None
    if cov_idx >= Int(count.value()):
        return None
    var base = 2 + cov_idx * 4
    var cls = mark_array.u16(d, base)
    var anchor_off = mark_array.u16(d, base + 2)
    if not cls or not anchor_off:
        return None
    var anchor = read_anchor(d, mark_array, anchor_off.value(), ivs, coords)
    if not anchor:
        return None
    return Optional[Tuple[Int, Tuple[Float32, Float32]]]((Int(cls.value()), anchor.value()))


@fieldwise_init
struct StackEntry(Copyable, ImplicitlyCopyable):
    var cur: UInt32
    var parent: UInt32
    var chain: Int32


def reverse_cursive_minor_offset(
    mut glyphs: List[GlyphInfo], start: Int, new_parent: Int, mut stack: List[StackEntry], mut budget: Int
) -> Bool:
    """Reverses an existing cursive attachment chain so it hangs off `new_parent`."""
    stack.clear()
    var cur = start
    var aborted = False
    while cur < len(glyphs) and glyphs[cur].attach_type == ATTACH_CURSIVE:
        var chain = glyphs[cur].attach_chain
        if chain == 0:
            break
        if budget == 0:
            aborted = True
            break
        budget -= 1
        var j = cur + Int(chain)
        if j < 0:
            glyphs[cur].attach_chain = 0
            break
        if chain == Int32.min_finite or j >= len(glyphs) or j == new_parent:
            glyphs[cur].attach_chain = 0
            break
        glyphs[cur].attach_chain = 0
        stack.append(StackEntry(UInt32(cur), UInt32(j), chain))
        cur = j
    if aborted:
        while len(stack) > 0:
            var e = stack.pop()
            glyphs[Int(e.cur)].attach_chain = e.chain
        return False
    while len(stack) > 0:
        var e = stack.pop()
        var c = Int(e.cur)
        var j = Int(e.parent)
        glyphs[j].y_offset = -glyphs[c].y_offset
        glyphs[j].attach_chain = -e.chain
        glyphs[j].attach_type = ATTACH_CURSIVE
    return True


def resolve_attachments(mut glyphs: List[GlyphInfo], is_rtl: Bool):
    """Resolves deferred cursive and mark attachment chains in visual glyph order."""
    var any_attached = False
    for g in glyphs:
        if g.attach_type != ATTACH_NONE:
            any_attached = True
            break
    if not any_attached:
        return
    var px = List[Float64]()
    var py = List[Float64]()
    var sx: Float64 = 0.0
    var sy: Float64 = 0.0
    px.append(0.0)
    py.append(0.0)
    for i in range(len(glyphs)):
        sx += Float64(glyphs[i].x_advance)
        sy += Float64(glyphs[i].y_advance)
        px.append(sx)
        py.append(sy)
    var stack = List[StackEntry]()
    if is_rtl:
        var i = len(glyphs)
        while i > 0:
            i -= 1
            if glyphs[i].attach_type != ATTACH_NONE:
                _resolve_one(glyphs, i, px, py, stack)
    else:
        for i in range(len(glyphs)):
            if glyphs[i].attach_type != ATTACH_NONE:
                _resolve_one(glyphs, i, px, py, stack)


def _resolve_one(
    mut glyphs: List[GlyphInfo], start: Int, px: List[Float64], py: List[Float64], mut stack: List[StackEntry]
):
    stack.clear()
    var cur = start
    while glyphs[cur].attach_type != ATTACH_NONE:
        var kind = glyphs[cur].attach_type
        var chain = glyphs[cur].attach_chain
        glyphs[cur].attach_type = ATTACH_NONE
        glyphs[cur].attach_chain = 0
        var parent = cur + Int(chain)
        if parent < 0:
            break
        if parent >= len(glyphs) or parent == cur:
            break
        stack.append(StackEntry(UInt32(cur), UInt32(parent), Int32(Int(kind))))
        cur = parent
    while len(stack) > 0:
        var e = stack.pop()
        var c = Int(e.cur)
        var p = Int(e.parent)
        var kind = UInt8(Int(e.chain))
        if kind == ATTACH_CURSIVE:
            glyphs[c].y_offset += glyphs[p].y_offset
        elif kind == ATTACH_MARK:
            glyphs[c].x_offset += glyphs[p].x_offset
            glyphs[c].y_offset += glyphs[p].y_offset
            if p < c:
                var ax = Float32(px[c] - px[p])
                var ay = Float32(py[c] - py[p])
                glyphs[c].x_offset -= ax
                glyphs[c].y_offset -= ay
            else:
                var ax = Float32(px[p] - px[c])
                var ay = Float32(py[p] - py[c])
                glyphs[c].x_offset += ax
                glyphs[c].y_offset += ay
