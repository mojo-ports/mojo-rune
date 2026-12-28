# Isolated RTL USE stage-0 GSUB fixture.
from std.testing import assert_equal, TestSuite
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


def tag_value(tag: String) -> UInt32:
    var bytes = tag.as_bytes()
    return (UInt32(bytes[0]) << 24) | (UInt32(bytes[1]) << 16) | (UInt32(bytes[2]) << 8) | UInt32(bytes[3])


def single_sub(input_gid: Int, output_gid: Int) -> List[UInt8]:
    var out = List[UInt8]()
    pu16(out, 2); pu16(out, 8); pu16(out, 1); pu16(out, output_gid)
    pu16(out, 1); pu16(out, 1); pu16(out, input_gid)
    return out^


def make_rtl_stage_gsub() -> List[UInt8]:
    var script = List[UInt8]()
    pu16(script, 1); pu32(script, Int(tag_value("adlm"))); pu16(script, 8)
    pu16(script, 4); pu16(script, 0)
    pu16(script, 0); pu16(script, 0xFFFF); pu16(script, 2); pu16(script, 0); pu16(script, 1)

    var feature = List[UInt8]()
    pu16(feature, 2)
    pu32(feature, Int(tag_value("rtla"))); pu16(feature, 14)
    pu32(feature, Int(tag_value("rtlm"))); pu16(feature, 20)
    for lookup_index in [0, 1]:
        pu16(feature, 0); pu16(feature, 1); pu16(feature, lookup_index)

    var lookups = List[UInt8]()
    pu16(lookups, 2); pu16(lookups, 6); pu16(lookups, 28)
    for pair in [(1, 2), (2, 3)]:
        pu16(lookups, 1); pu16(lookups, 0); pu16(lookups, 1); pu16(lookups, 8)
        var sub = single_sub(pair[0], pair[1])
        for byte in sub:
            lookups.append(byte)

    var out = List[UInt8]()
    pu16(out, 1); pu16(out, 0); pu16(out, 10)
    pu16(out, 10 + len(script)); pu16(out, 10 + len(script) + len(feature))
    for byte in script:
        out.append(byte)
    for byte in feature:
        out.append(byte)
    for byte in lookups:
        out.append(byte)
    return out^


def make_use_rtl_stage_font() -> List[UInt8]:
    var head = List[UInt8](length=54, fill=0)
    head[18] = 3; head[19] = 232
    var hhea = List[UInt8](length=36, fill=0)
    hhea[34] = 0; hhea[35] = 4
    var maxp = List[UInt8]()
    pu32(maxp, 0x00010000); pu16(maxp, 4)
    var hmtx = List[UInt8]()
    for _ in range(4):
        pu16(hmtx, 500); pu16(hmtx, 0)
    var cmap_sub = List[UInt8]()
    pu16(cmap_sub, 12); pu16(cmap_sub, 0); pu32(cmap_sub, 28); pu32(cmap_sub, 0); pu32(cmap_sub, 1)
    pu32(cmap_sub, 0x0628); pu32(cmap_sub, 0x0628); pu32(cmap_sub, 1)
    var cmap = List[UInt8]()
    pu16(cmap, 0); pu16(cmap, 1); pu16(cmap, 3); pu16(cmap, 10); pu32(cmap, 12)
    for byte in cmap_sub:
        cmap.append(byte)

    var tags: List[Tag] = [Tag.new("head"), Tag.new("hhea"), Tag.new("maxp"), Tag.new("hmtx"), Tag.new("cmap"), Tag.new("GSUB")]
    var blobs = List[List[UInt8]]()
    blobs.append(head^); blobs.append(hhea^); blobs.append(maxp^); blobs.append(hmtx^); blobs.append(cmap^)
    blobs.append(make_rtl_stage_gsub())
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
        pu32(out, Int(tags[i].to_u32())); pu32(out, 0); pu32(out, offset); pu32(out, len(blobs[i]))
        offset += (len(blobs[i]) + 3) & ~3
    for blob in blobs:
        for byte in blob:
            out.append(byte)
        while len(out) % 4 != 0:
            out.append(0)
    return out^


def test_rtl_use_features_are_collected_and_executed_at_stage_zero() raises:
    var bytes = make_use_rtl_stage_font()
    var font = FontRef(bytes^)
    var plan = ShapePlan(font, Tag.new("adlm"), Direction.Rtl)
    assert_equal(len(plan.gsub_lookups), 2)
    assert_equal(Int(plan.gsub_lookups[0].stage), 0)
    assert_equal(Int(plan.gsub_lookups[0].only_rtlm), 0)
    assert_equal(Int(plan.gsub_lookups[1].stage), 0)
    assert_equal(Int(plan.gsub_lookups[1].only_rtlm), 1)
    var shaped = plan.shape(font, "ب")
    assert_equal(len(shaped), 1)
    assert_equal(Int(shaped[0].gid), 3)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
