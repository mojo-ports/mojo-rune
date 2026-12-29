"""Production ShapePlan exercise for a minimal complete morx type-4 chain."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_font.be import Tag, round_f32_to_i32
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan
from rune_font.otl import FeatureSetting


def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF))
    out.append(UInt8(value & 0xFF))


def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16)
    pu16(out, value)


def ptag(mut out: List[UInt8], tag: Tag):
    pu32(out, Int(tag.to_u32()))


def append(mut out: List[UInt8], data: List[UInt8]):
    for byte in data:
        out.append(byte)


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
    pu32(out, 0x00010000); pu16(out, len(tags)); pu16(out, 0); pu16(out, 0); pu16(out, 0)
    var offset = 12 + len(tags) * 16
    for i in range(len(tags)):
        ptag(out, tags[i]); pu32(out, 0); pu32(out, offset); pu32(out, len(blobs[i]))
        offset += (len(blobs[i]) + 3) & ~3
    for blob in blobs:
        append(out, blob)
        while len(out) % 4 != 0:
            out.append(0)
    return out^


def make_gsub() -> List[UInt8]:
    var out = List[UInt8]()
    pu16(out, 1); pu16(out, 0); pu16(out, 10); pu16(out, 30); pu16(out, 44)
    pu16(out, 1); ptag(out, Tag.new("latn")); pu16(out, 8)
    pu16(out, 4); pu16(out, 0)
    pu16(out, 0); pu16(out, 0xFFFF); pu16(out, 1); pu16(out, 0)
    pu16(out, 1); ptag(out, Tag.new("liga")); pu16(out, 8)
    pu16(out, 0); pu16(out, 1); pu16(out, 0)
    pu16(out, 1); pu16(out, 4)
    pu16(out, 1); pu16(out, 0); pu16(out, 1); pu16(out, 8)
    pu16(out, 2); pu16(out, 8); pu16(out, 1); pu16(out, 2)
    pu16(out, 1); pu16(out, 1); pu16(out, 1)
    return out^


def make_font(morx_kind: Int = 4, with_gsub: Bool = False) -> List[UInt8]:
    var head = List[UInt8](length=54, fill=0)
    head[18] = 3; head[19] = 232
    var hhea = List[UInt8](length=36, fill=0)
    hhea[34] = 0; hhea[35] = 4
    var maxp = List[UInt8]()
    pu32(maxp, 0x00010000); pu16(maxp, 4)
    var hmtx = List[UInt8]()
    for advance in [300, 500, 500, 500]:
        pu16(hmtx, advance); pu16(hmtx, 0)
    var cmap_sub = List[UInt8]()
    pu16(cmap_sub, 12); pu16(cmap_sub, 0); pu32(cmap_sub, 40); pu32(cmap_sub, 0); pu32(cmap_sub, 2)
    pu32(cmap_sub, 0x20); pu32(cmap_sub, 0x20); pu32(cmap_sub, 3)
    pu32(cmap_sub, 0x61); pu32(cmap_sub, 0x61); pu32(cmap_sub, 1)
    var cmap = List[UInt8]()
    pu16(cmap, 0); pu16(cmap, 1); pu16(cmap, 3); pu16(cmap, 10); pu32(cmap, 12)
    append(cmap, cmap_sub)
    var lookup = List[UInt8]()
    pu16(lookup, 0); pu16(lookup, 0); pu16(lookup, 2); pu16(lookup, 0)
    var morx = List[UInt8]()
    pu16(morx, 2); pu16(morx, 0); pu32(morx, 1)
    pu32(morx, 1); pu32(morx, 16 + 12 + len(lookup)); pu32(morx, 0); pu32(morx, 1)
    pu32(morx, 12 + len(lookup)); pu32(morx, morx_kind); pu32(morx, 1)
    append(morx, lookup)
    var tags = List[Tag]()
    var blobs = List[List[UInt8]]()
    tags.append(Tag.new("head")); blobs.append(head^)
    tags.append(Tag.new("hhea")); blobs.append(hhea^)
    tags.append(Tag.new("maxp")); blobs.append(maxp^)
    tags.append(Tag.new("hmtx")); blobs.append(hmtx^)
    tags.append(Tag.new("cmap")); blobs.append(cmap^)
    tags.append(Tag.new("morx")); blobs.append(morx^)
    if with_gsub:
        tags.append(Tag.new("GSUB")); blobs.append(make_gsub())
    return build_sfnt(tags, blobs)


def test_shape_plan_uses_complete_morx_type4_without_gsub() raises:
    var bytes = make_font()
    var font = FontRef(bytes^)
    var plan = ShapePlan(font, Tag.new("latn"), Direction.Ltr)
    assert_true(plan.use_morx_type4)
    assert_equal(len(plan.gsub_lookups), 0)
    var shaped = plan.shape(font, "a")
    assert_equal(len(shaped), 1)
    assert_equal(Int(shaped[0].gid), 2)


def test_valid_morx_header_selects_morx_over_gsub() raises:
    """Port-only test, checked against upstream `select_aat_tables` (ot/aat/mod.rs:59-70).

    A morx table with a valid v2/v3 header always wins over GSUB, even when its subtable type is
    unsupported. This font has a type-1 subtable with an 8-byte body. Upstream `apply_contextual`
    returns without change on that body (morx.rs:368-381), so 'a' keeps its cmap glyph 1 and GSUB
    is not applied. Also see ot/aat/morx.rs `Morx::parse` and ot/shaper.rs:326-329.
    """
    var bytes = make_font(1, True)
    var font = FontRef(bytes^)
    var features = List[FeatureSetting]()
    features.append(FeatureSetting(Tag.new("liga"), 1))
    var plan = ShapePlan(font, Tag.new("latn"), Direction.Ltr, features)
    assert_false(plan.use_morx_type4)
    assert_true(plan.use_morx_selected)
    assert_equal(len(plan.gsub_lookups), 0)
    var shaped = plan.shape(font, "a")
    assert_equal(len(shaped), 1)
    assert_equal(Int(shaped[0].gid), 1)


def test_identity_non_contextual_mapping_marks_default_ignorable_substituted() raises:
    var bytes = make_font()
    var font = FontRef(bytes^)
    var plan = ShapePlan(font, Tag.new("arab"), Direction.Rtl)
    var shaped = plan.shape(font, "‏")
    assert_equal(len(shaped), 1)
    assert_equal(Int(shaped[0].gid), 0)
    assert_equal(Int(round_f32_to_i32(shaped[0].x_advance)), 300)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
