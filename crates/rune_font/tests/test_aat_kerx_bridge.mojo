"""Synthetic end-to-end exercise of the production kerx-to-GlyphInfo bridge."""
from std.testing import assert_equal, assert_true, TestSuite
from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan


def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF))
    out.append(UInt8(value & 0xFF))


def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16)
    pu16(out, value)


def pi16(mut out: List[UInt8], value: Int):
    pu16(out, value & 0xFFFF)


def append_bytes(mut out: List[UInt8], src: List[UInt8]):
    for byte in src:
        out.append(byte)


def ptag(mut out: List[UInt8], tag: Tag):
    pu32(out, Int(tag.to_u32()))


def build_sfnt(mut tags: List[Tag], mut blobs: List[List[UInt8]]) -> List[UInt8]:
    for i in range(1, len(tags)):
        var j = i
        while j > 0 and tags[j].to_u32() < tags[j - 1].to_u32():
            var tag = tags[j]
            tags[j] = tags[j - 1]
            tags[j - 1] = tag
            var blob = blobs[j].copy()
            blobs[j] = blobs[j - 1].copy()
            blobs[j - 1] = blob^
            j -= 1
    var out = List[UInt8]()
    pu32(out, 0x00010000)
    pu16(out, len(tags))
    for _ in range(3):
        pu16(out, 0)
    var offset = 12 + len(tags) * 16
    for i in range(len(tags)):
        ptag(out, tags[i])
        pu32(out, 0)
        pu32(out, offset)
        pu32(out, len(blobs[i]))
        offset += (len(blobs[i]) + 3) & ~3
    for blob in blobs:
        append_bytes(out, blob)
        while len(out) % 4 != 0:
            out.append(0)
    return out^


def make_font() -> List[UInt8]:
    var head = List[UInt8](length=54, fill=0)
    head[18] = 3
    head[19] = 232
    var hhea = List[UInt8](length=36, fill=0)
    hhea[34] = 0
    hhea[35] = 4
    var maxp = List[UInt8]()
    pu32(maxp, 0x00010000)
    pu16(maxp, 4)
    var hmtx = List[UInt8]()
    for advance in [0, 500, 500, 500]:
        pu16(hmtx, advance)
        pu16(hmtx, 0)
    var cmap_sub = List[UInt8]()
    pu16(cmap_sub, 12)
    pu16(cmap_sub, 0)
    pu32(cmap_sub, 40)
    pu32(cmap_sub, 0)
    pu32(cmap_sub, 2)
    pu32(cmap_sub, 0x61)
    pu32(cmap_sub, 0x61)
    pu32(cmap_sub, 2)
    pu32(cmap_sub, 0x62)
    pu32(cmap_sub, 0x62)
    pu32(cmap_sub, 3)
    var cmap = List[UInt8]()
    pu16(cmap, 0)
    pu16(cmap, 1)
    pu16(cmap, 3)
    pu16(cmap, 10)
    pu32(cmap, 12)
    append_bytes(cmap, cmap_sub)
    var kerx = List[UInt8]()
    pu16(kerx, 2)
    pu16(kerx, 0)
    pu32(kerx, 1)
    pu32(kerx, 34)
    pu32(kerx, 0)
    pu32(kerx, 0)
    pu32(kerx, 1)
    pu32(kerx, 0)
    pu32(kerx, 0)
    pu32(kerx, 0)
    pu16(kerx, 2)
    pu16(kerx, 3)
    pi16(kerx, -45)
    var tags = List[Tag]()
    var blobs = List[List[UInt8]]()
    tags.append(Tag.new("head")); blobs.append(head^)
    tags.append(Tag.new("hhea")); blobs.append(hhea^)
    tags.append(Tag.new("maxp")); blobs.append(maxp^)
    tags.append(Tag.new("hmtx")); blobs.append(hmtx^)
    tags.append(Tag.new("cmap")); blobs.append(cmap^)
    tags.append(Tag.new("kerx")); blobs.append(kerx^)
    return build_sfnt(tags, blobs)


def test_shape_plan_applies_kerx_to_production_glyph_info() raises:
    var bytes = make_font()
    var font = FontRef(bytes^)
    var plan = ShapePlan(font, Tag.new("latn"), Direction.Ltr)
    assert_true(plan.use_kerx)
    var shaped = plan.shape(font, "ab")
    assert_equal(len(shaped), 2)
    assert_equal(Int(shaped[0].gid), 2)
    assert_equal(Int(shaped[1].gid), 3)
    assert_equal(Int(shaped[0].x_advance), 455)
    assert_equal(Int(shaped[1].x_advance), 500)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
