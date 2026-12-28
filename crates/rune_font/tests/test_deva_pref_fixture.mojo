# Minimal synthetic Devanagari font used by the Rust/Mojo pre-base diagnostic.
from std.testing import assert_equal, TestSuite
from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan


def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF)); out.append(UInt8(value & 0xFF))


def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16); pu16(out, value)


def make_pref_gsub() -> List[UInt8]:
    var script = List[UInt8]()
    pu16(script, 1); pu32(script, Int(Tag.new("deva").to_u32())); pu16(script, 8)
    pu16(script, 4); pu16(script, 0)
    pu16(script, 0); pu16(script, 0xFFFF); pu16(script, 2); pu16(script, 0); pu16(script, 1)
    var feature = List[UInt8]()
    pu16(feature, 2)
    pu32(feature, Int(Tag.new("pref").to_u32())); pu16(feature, 14)
    pu32(feature, Int(Tag.new("rlig").to_u32())); pu16(feature, 20)
    pu16(feature, 0); pu16(feature, 1); pu16(feature, 0)
    pu16(feature, 0); pu16(feature, 1); pu16(feature, 1)
    var lookups = List[UInt8]()
    pu16(lookups, 2); pu16(lookups, 6); pu16(lookups, 28)
    for pair in [(2, 4), (1, 3)]:
        pu16(lookups, 1); pu16(lookups, 0); pu16(lookups, 1); pu16(lookups, 8)
        pu16(lookups, 2); pu16(lookups, 8); pu16(lookups, 1); pu16(lookups, pair[1])
        pu16(lookups, 1); pu16(lookups, 1); pu16(lookups, pair[0])
    var out = List[UInt8]()
    pu16(out, 1); pu16(out, 0); pu16(out, 10); pu16(out, 32); pu16(out, 58)
    for byte in script:
        out.append(byte)
    for byte in feature:
        out.append(byte)
    for byte in lookups:
        out.append(byte)
    return out^


def make_deva_pref_font() -> List[UInt8]:
    var head = List[UInt8](length=54, fill=0); head[18] = 3; head[19] = 232
    var hhea = List[UInt8](length=36, fill=0); hhea[34] = 0; hhea[35] = 4
    var maxp = List[UInt8](); pu32(maxp, 0x00010000); pu16(maxp, 4)
    var hmtx = List[UInt8]()
    for _ in range(4):
        pu16(hmtx, 500); pu16(hmtx, 0)
    var cmap_sub = List[UInt8]()
    pu16(cmap_sub, 12); pu16(cmap_sub, 0); pu32(cmap_sub, 40); pu32(cmap_sub, 0); pu32(cmap_sub, 2)
    pu32(cmap_sub, 0x0915); pu32(cmap_sub, 0x0915); pu32(cmap_sub, 1)
    pu32(cmap_sub, 0x093F); pu32(cmap_sub, 0x093F); pu32(cmap_sub, 2)
    var cmap = List[UInt8]()
    pu16(cmap, 0); pu16(cmap, 1); pu16(cmap, 3); pu16(cmap, 10); pu32(cmap, 12)
    for byte in cmap_sub:
        cmap.append(byte)
    var tags: List[Tag] = [Tag.new("head"), Tag.new("hhea"), Tag.new("maxp"), Tag.new("hmtx"), Tag.new("cmap"), Tag.new("GSUB")]
    var blobs = List[List[UInt8]]()
    blobs.append(head^); blobs.append(hhea^); blobs.append(maxp^); blobs.append(hmtx^); blobs.append(cmap^); blobs.append(make_pref_gsub())
    for i in range(1, len(tags)):
        var j = i
        while j > 0 and tags[j].to_u32() < tags[j - 1].to_u32():
            var tag = tags[j]; tags[j] = tags[j - 1]; tags[j - 1] = tag
            var blob = blobs[j].copy(); blobs[j] = blobs[j - 1].copy(); blobs[j - 1] = blob^
            j -= 1
    var out = List[UInt8](); pu32(out, 0x00010000); pu16(out, len(tags)); pu16(out, 0); pu16(out, 0); pu16(out, 0)
    var offset = 12 + len(tags) * 16
    for i in range(len(tags)):
        pu32(out, Int(tags[i].to_u32())); pu32(out, 0); pu32(out, offset); pu32(out, len(blobs[i]))
        offset += (len(blobs[i]) + 3) & ~3
    for blob in blobs:
        for byte in blob:
            out.append(byte)
        while len(out) % 4 != 0:
            out.append(0)
    return out^


def test_deva_pref_plan_and_prebase_reorder_match_rust_oracle() raises:
    var bytes = make_deva_pref_font()
    var font = FontRef(bytes^)
    var plan = ShapePlan(font, Tag.new("deva"), Direction.Ltr)
    assert_equal(len(plan.gsub_lookups), 2)
    assert_equal(Int(plan.gsub_lookups[0].stage), 5)
    assert_equal(Int(plan.gsub_lookups[0].mask), 1 << 13)
    assert_equal(Int(plan.gsub_lookups[1].stage), 13)
    assert_equal(Int(plan.gsub_lookups[1].mask), 0)
    var shaped = plan.shape(font, "कि")
    assert_equal(len(shaped), 2)
    assert_equal(Int(shaped[0].gid), 2)
    assert_equal(Int(shaped[0].cluster), 0)
    assert_equal(Int(shaped[1].gid), 3)
    assert_equal(Int(shaped[1].cluster), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
