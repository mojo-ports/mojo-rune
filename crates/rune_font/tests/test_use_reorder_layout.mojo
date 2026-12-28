from std.testing import assert_equal, TestSuite
from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan, populate_glyphs
from rune_font.shape_cluster import BufferClusterLevel
from rune_font.context import OuterContext
from rune_font.shape_ranged import Feature
from rune_font.use_reorder_layout import reorder_use_layout_slots


def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF))
    out.append(UInt8(value & 0xFF))


def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16)
    pu16(out, value)


def make_font() -> List[UInt8]:
    var head = List[UInt8](length=54, fill=0)
    head[18] = 3
    head[19] = 232
    var hhea = List[UInt8](length=36, fill=0)
    hhea[34] = 0
    hhea[35] = 3
    var maxp = List[UInt8]()
    pu32(maxp, 0x00010000)
    pu16(maxp, 3)
    var hmtx = List[UInt8]()
    for advance in [0, 500, 500]:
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
    pu32(cmap_sub, 1)
    pu32(cmap_sub, 0x62)
    pu32(cmap_sub, 0x62)
    pu32(cmap_sub, 2)
    var cmap = List[UInt8]()
    pu16(cmap, 0)
    pu16(cmap, 1)
    pu16(cmap, 3)
    pu16(cmap, 10)
    pu32(cmap, 12)
    for byte in cmap_sub:
        cmap.append(byte)
    var tags: List[Tag] = [Tag.new("head"), Tag.new("hhea"), Tag.new("maxp"), Tag.new("hmtx"), Tag.new("cmap")]
    var blobs = List[List[UInt8]]()
    blobs.append(head^)
    blobs.append(hhea^)
    blobs.append(maxp^)
    blobs.append(hmtx^)
    blobs.append(cmap^)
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
    pu16(out, 0)
    pu16(out, 0)
    pu16(out, 0)
    var offset = 12 + len(tags) * 16
    for i in range(len(tags)):
        pu32(out, Int(tags[i].to_u32()))
        pu32(out, 0)
        pu32(out, offset)
        pu32(out, len(blobs[i]))
        offset += (len(blobs[i]) + 3) & ~3
    for blob in blobs:
        for byte in blob:
            out.append(byte)
        while len(out) % 4 != 0:
            out.append(0)
    return out^


def make_bengali_font() -> List[UInt8]:
    var head = List[UInt8](length=54, fill=0)
    head[18] = 3
    head[19] = 232
    var hhea = List[UInt8](length=36, fill=0)
    hhea[34] = 0
    hhea[35] = 5
    var maxp = List[UInt8]()
    pu32(maxp, 0x00010000)
    pu16(maxp, 5)
    var hmtx = List[UInt8]()
    for advance in [0, 500, 500, 500, 500]:
        pu16(hmtx, advance)
        pu16(hmtx, 0)
    var cmap_sub = List[UInt8]()
    pu16(cmap_sub, 12)
    pu16(cmap_sub, 0)
    pu32(cmap_sub, 52)
    pu32(cmap_sub, 0)
    pu32(cmap_sub, 3)
    for pair in [(0x0985, 1), (0x09BE, 2), (0x25CC, 3)]:
        pu32(cmap_sub, pair[0])
        pu32(cmap_sub, pair[0])
        pu32(cmap_sub, pair[1])
    var cmap = List[UInt8]()
    pu16(cmap, 0)
    pu16(cmap, 1)
    pu16(cmap, 3)
    pu16(cmap, 10)
    pu32(cmap, 12)
    for byte in cmap_sub:
        cmap.append(byte)
    var tags: List[Tag] = [Tag.new("head"), Tag.new("hhea"), Tag.new("maxp"), Tag.new("hmtx"), Tag.new("cmap"), Tag.new("GSUB")]
    var blobs = List[List[UInt8]]()
    blobs.append(head^)
    blobs.append(hhea^)
    blobs.append(maxp^)
    blobs.append(hmtx^)
    blobs.append(cmap^)
    blobs.append(make_bengali_pref_gsub())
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
    pu16(out, 0)
    pu16(out, 0)
    pu16(out, 0)
    var offset = 12 + len(tags) * 16
    for i in range(len(tags)):
        pu32(out, Int(tags[i].to_u32()))
        pu32(out, 0)
        pu32(out, offset)
        pu32(out, len(blobs[i]))
        offset += (len(blobs[i]) + 3) & ~3
    for blob in blobs:
        for byte in blob:
            out.append(byte)
        while len(out) % 4 != 0:
            out.append(0)
    return out^


def make_bengali_pref_gsub() -> List[UInt8]:
    var out = List[UInt8]()
    pu16(out, 1)
    pu16(out, 0)
    pu16(out, 10)
    pu16(out, 30)
    pu16(out, 44)
    pu16(out, 1)
    pu32(out, Int(Tag.new("bng3").to_u32()))
    pu16(out, 8)
    pu16(out, 4)
    pu16(out, 0)
    pu16(out, 0)
    pu16(out, 0xFFFF)
    pu16(out, 1)
    pu16(out, 0)
    pu16(out, 1)
    pu32(out, Int(Tag.new("pref").to_u32()))
    pu16(out, 8)
    pu16(out, 0)
    pu16(out, 1)
    pu16(out, 0)
    pu16(out, 1)
    pu16(out, 4)
    pu16(out, 1)
    pu16(out, 0)
    pu16(out, 1)
    pu16(out, 8)
    pu16(out, 2)
    pu16(out, 8)
    pu16(out, 1)
    pu16(out, 4)
    pu16(out, 1)
    pu16(out, 1)
    pu16(out, 1)
    return out^


def test_reorder_on_real_plan_slots_then_finish_shape_plan_flow() raises:
    var bytes = make_font()
    var font = FontRef(bytes^)
    var plan = ShapePlan(font, Tag.new("dev3"), Direction.Ltr)
    var slots = populate_glyphs("ab", plan.cmap, False)
    slots[0].cluster = 10
    slots[0].indic_cat = 1
    slots[0].syllable = 0x13
    slots[1].cluster = 7
    slots[1].indic_cat = 22
    slots[1].syllable = 0x13
    reorder_use_layout_slots(slots)
    assert_equal(Int(slots[0].gid), 2)
    assert_equal(Int(slots[0].cluster), 7)
    assert_equal(Int(slots[1].gid), 1)
    assert_equal(Int(slots[1].cluster), 7)

    var shaped = plan.shape_slots(
        font, slots^, BufferClusterLevel.MonotoneCharacters, OuterContext(), List[Feature](), 1.0,
    )
    assert_equal(len(shaped), 2)
    assert_equal(Int(shaped[0].gid), 2)
    assert_equal(Int(shaped[0].cluster), 7)
    assert_equal(Int(shaped[1].gid), 1)
    assert_equal(Int(shaped[1].cluster), 7)


def test_bengali_use_vowel_constraint_runs_through_shape_plan() raises:
    var bytes = make_bengali_font()
    var font = FontRef(bytes^)
    var plan = ShapePlan(font, Tag.new("bng3"), Direction.Ltr)
    assert_equal(Bool(plan.gsub), True)
    assert_equal(plan.script.to_string(), "bng3")
    assert_equal(len(plan.gsub_lookups), 1)
    assert_equal(Int(plan.gsub_lookups[0].stage), 3)
    var shaped = plan.shape(font, "অা")
    assert_equal(len(shaped), 3)
    assert_equal(Int(shaped[0].gid), 4)
    assert_equal(Int(shaped[1].gid), 3)
    assert_equal(Int(shaped[2].gid), 2)
    assert_equal(Int(shaped[0].cluster), 0)
    assert_equal(Int(shaped[1].cluster), 3)
    assert_equal(Int(shaped[2].cluster), 3)
    var single = plan.shape(font, "অ")
    assert_equal(len(single), 1)
    assert_equal(Int(single[0].gid), 4)
    var mark = plan.shape(font, "া")
    assert_equal(len(mark), 2)
    assert_equal(Int(mark[0].gid), 3)
    assert_equal(Int(mark[1].gid), 2)
    var reordered = plan.shape(font, "াঅ")
    assert_equal(len(reordered), 3)
    assert_equal(Int(reordered[0].gid), 3)
    assert_equal(Int(reordered[1].gid), 2)
    assert_equal(Int(reordered[2].gid), 4)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
