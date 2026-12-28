"""ShapePlan coverage for the bounded morx type-0 state-machine path."""
from std.testing import assert_equal, assert_true, TestSuite
from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan

def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF)); out.append(UInt8(value & 0xFF))

def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16); pu16(out, value)

def ptag(mut out: List[UInt8], tag: Tag):
    pu32(out, Int(tag.to_u32()))

def append(mut out: List[UInt8], data: List[UInt8]):
    for byte in data: out.append(byte)

def morx_type1() -> List[UInt8]:
    var body = List[UInt8]()
    pu32(body, 3); pu32(body, 20); pu32(body, 30); pu32(body, 42); pu32(body, 66)
    pu16(body, 8); pu16(body, 1); pu16(body, 2); pu16(body, 2); pu16(body, 2)
    for index in [0, 0, 1, 0, 0, 2]: pu16(body, index)
    for value in [0, 0, 0xFFFF, 0xFFFF, 1, 0x8000, 0xFFFF, 0, 1, 0, 0, 0]:
        pu16(body, value)
    pu32(body, 4)
    pu16(body, 8); pu16(body, 1); pu16(body, 3); pu16(body, 3); pu16(body, 4); pu16(body, 5)
    var sub = List[UInt8]()
    pu32(sub, 12 + len(body)); pu32(sub, 1); pu32(sub, 1); append(sub, body)
    var chain = List[UInt8]()
    pu32(chain, 1); pu32(chain, 16 + len(sub)); pu32(chain, 0); pu32(chain, 1); append(chain, sub)
    var table = List[UInt8]()
    pu16(table, 2); pu16(table, 0); pu32(table, 1); append(table, chain)
    return table^

def make_font() -> List[UInt8]:
    var head = List[UInt8](length=54, fill=0); head[18] = 3; head[19] = 232
    var hhea = List[UInt8](length=36, fill=0); hhea[34] = 0; hhea[35] = 3
    var maxp = List[UInt8](); pu32(maxp, 0x00010000); pu16(maxp, 3)
    var hmtx = List[UInt8]()
    for advance in [0, 500, 500]: pu16(hmtx, advance); pu16(hmtx, 0)
    var cmap_sub = List[UInt8]()
    pu16(cmap_sub, 12); pu16(cmap_sub, 0); pu32(cmap_sub, 40); pu32(cmap_sub, 0); pu32(cmap_sub, 2)
    pu32(cmap_sub, 0x61); pu32(cmap_sub, 0x61); pu32(cmap_sub, 1)
    pu32(cmap_sub, 0x62); pu32(cmap_sub, 0x62); pu32(cmap_sub, 2)
    var cmap = List[UInt8]()
    pu16(cmap, 0); pu16(cmap, 1); pu16(cmap, 3); pu16(cmap, 10); pu32(cmap, 12); append(cmap, cmap_sub)
    var tags = List[Tag](); var blobs = List[List[UInt8]]()
    tags.append(Tag.new("head")); blobs.append(head^)
    tags.append(Tag.new("hhea")); blobs.append(hhea^)
    tags.append(Tag.new("maxp")); blobs.append(maxp^)
    tags.append(Tag.new("hmtx")); blobs.append(hmtx^)
    tags.append(Tag.new("cmap")); blobs.append(cmap^)
    tags.append(Tag.new("morx")); blobs.append(morx_type1())
    for i in range(1, len(tags)):
        var j = i
        while j > 0 and tags[j].to_u32() < tags[j - 1].to_u32():
            var tag = tags[j]; tags[j] = tags[j - 1]; tags[j - 1] = tag
            var blob = blobs[j].copy(); blobs[j] = blobs[j - 1].copy(); blobs[j - 1] = blob^
            j -= 1
    var out = List[UInt8]()
    pu32(out, 0x00010000); pu16(out, len(tags)); pu16(out, 0); pu16(out, 0); pu16(out, 0)
    var offset = 12 + len(tags) * 16
    for i in range(len(tags)):
        ptag(out, tags[i]); pu32(out, 0); pu32(out, offset); pu32(out, len(blobs[i]))
        offset += (len(blobs[i]) + 3) & ~3
    for blob in blobs:
        append(out, blob)
        while len(out) % 4 != 0: out.append(0)
    return out^

def test_shape_plan_applies_morx_type1_contextual_substitution() raises:
    var bytes = make_font()
    var font = FontRef(bytes^)
    var plan = ShapePlan(font, Tag.new("latn"), Direction.Ltr)
    assert_true(plan.use_morx_type1)
    assert_equal(len(plan.gsub_lookups), 0)
    var shaped = plan.shape(font, "ab")
    assert_equal(len(shaped), 2)
    assert_equal(Int(shaped[0].gid), 5)
    assert_equal(Int(shaped[1].gid), 4)

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
