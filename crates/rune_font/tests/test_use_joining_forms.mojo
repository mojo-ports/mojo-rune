# Synthetic Arabic-joining USE feature schedule and output fixture.
from std.testing import assert_equal, TestSuite
from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan


def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF)); out.append(UInt8(value & 0xFF))


def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16); pu16(out, value)


def tag_value(tag: String) -> UInt32:
    var b = tag.as_bytes()
    return (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])


def single_sub(inputs: List[Int], outputs: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    pu16(out, 2); pu16(out, 6 + 2 * len(inputs)); pu16(out, len(inputs))
    for gid in outputs:
        pu16(out, gid)
    pu16(out, 1); pu16(out, len(inputs))
    for gid in inputs:
        pu16(out, gid)
    return out^


def make_joining_gsub() -> List[UInt8]:
    var script = List[UInt8]()
    pu16(script, 1); pu32(script, Int(tag_value("adlm"))); pu16(script, 8)
    pu16(script, 4); pu16(script, 0)
    pu16(script, 0); pu16(script, 0xFFFF); pu16(script, 6)
    for index in range(6):
        pu16(script, index)

    var feature_tags: List[String] = ["calt", "fina", "init", "isol", "medi", "rlig"]
    var feature_lookup = [5, 3, 1, 0, 2, 4]
    var feature = List[UInt8]()
    pu16(feature, 6)
    for index in range(6):
        pu32(feature, Int(tag_value(feature_tags[index])))
        pu16(feature, 38 + index * 6)
    for index in range(6):
        pu16(feature, 0); pu16(feature, 1); pu16(feature, feature_lookup[index])

    var inputs: List[List[Int]] = List[List[Int]]()
    var outputs: List[List[Int]] = List[List[Int]]()
    for pair in [(1, 2), (1, 3), (1, 4), (1, 5)]:
        var a = List[Int](); var b = List[Int](); a.append(pair[0]); b.append(pair[1])
        inputs.append(a^); outputs.append(b^)
    var rlig_in = List[Int](); var rlig_out = List[Int]()
    for pair in [(2, 6), (3, 7), (4, 8), (5, 9)]:
        rlig_in.append(pair[0]); rlig_out.append(pair[1])
    inputs.append(rlig_in^); outputs.append(rlig_out^)
    var calt_in = List[Int](); var calt_out = List[Int]()
    for pair in [(6, 10), (7, 11), (8, 12), (9, 13)]:
        calt_in.append(pair[0]); calt_out.append(pair[1])
    inputs.append(calt_in^); outputs.append(calt_out^)

    var lookup_tables = List[List[UInt8]]()
    for index in range(6):
        var sub = single_sub(inputs[index], outputs[index])
        var lookup = List[UInt8]()
        pu16(lookup, 1); pu16(lookup, 0); pu16(lookup, 1); pu16(lookup, 8)
        for byte in sub:
            lookup.append(byte)
        lookup_tables.append(lookup^)
    var lookups = List[UInt8]()
    pu16(lookups, 6)
    var offset = 14
    for lookup in lookup_tables:
        pu16(lookups, offset)
        offset += len(lookup)
    for lookup in lookup_tables:
        for byte in lookup:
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


def make_joining_font() -> List[UInt8]:
    var head = List[UInt8](length=54, fill=0); head[18] = 3; head[19] = 232
    var hhea = List[UInt8](length=36, fill=0); hhea[34] = 0; hhea[35] = 14
    var maxp = List[UInt8](); pu32(maxp, 0x00010000); pu16(maxp, 14)
    var hmtx = List[UInt8]()
    for _ in range(14):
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
    blobs.append(head^); blobs.append(hhea^); blobs.append(maxp^); blobs.append(hmtx^); blobs.append(cmap^); blobs.append(make_joining_gsub())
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


def test_arabic_joining_forms_run_before_presentation_lookups() raises:
    var bytes = make_joining_font()
    var font = FontRef(bytes^)
    var plan = ShapePlan(font, Tag.new("adlm"), Direction.Rtl)
    assert_equal(len(plan.gsub_lookups), 6)
    var expected_stages = [5, 5, 5, 5, 6, 6]
    var expected_masks = [1, 64, 16, 2, 0, 0]
    for i in range(6):
        assert_equal(Int(plan.gsub_lookups[i].stage), expected_stages[i])
        assert_equal(Int(plan.gsub_lookups[i].mask), expected_masks[i])
    var single = plan.shape(font, "ب")
    assert_equal(len(single), 1)
    assert_equal(Int(single[0].gid), 10)
    var pair = plan.shape(font, "بب")
    assert_equal(len(pair), 2)
    assert_equal(Int(pair[0].gid), 13)
    assert_equal(Int(pair[1].gid), 11)
    var triple = plan.shape(font, "ببب")
    assert_equal(len(triple), 3)
    assert_equal(Int(triple[0].gid), 13)
    assert_equal(Int(triple[1].gid), 12)
    assert_equal(Int(triple[2].gid), 11)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
