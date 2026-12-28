"""ShapePlan executes exclusive ranged morx selectors on their cluster slots."""
from std.testing import assert_equal, assert_true, TestSuite

from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan
from rune_font.shape_cluster import BufferClusterLevel
from rune_font.shape_ranged import Feature


def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF)); out.append(UInt8(value & 0xFF))


def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16); pu16(out, value)


def type4_subtable(flags: Int, replacement: Int) -> List[UInt8]:
    var body = List[UInt8]()
    pu16(body, 8); pu16(body, 1); pu16(body, 1); pu16(body, replacement)
    var subtable = List[UInt8]()
    pu32(subtable, 12 + len(body)); pu32(subtable, 0x20000004); pu32(subtable, flags)
    for byte in body: subtable.append(byte)
    return subtable^


def ranged_morx() -> List[UInt8]:
    var chain = List[UInt8]()
    pu32(chain, 1); pu32(chain, 80); pu32(chain, 2); pu32(chain, 2)
    pu16(chain, 6); pu16(chain, 0); pu32(chain, 2); pu32(chain, 0xFFFFFFFD)
    pu16(chain, 6); pu16(chain, 1); pu32(chain, 4); pu32(chain, 0xFFFFFFFB)
    var first = type4_subtable(2, 2)
    var second = type4_subtable(4, 3)
    for byte in first: chain.append(byte)
    for byte in second: chain.append(byte)
    var morx = List[UInt8]()
    pu16(morx, 2); pu16(morx, 0); pu32(morx, 1)
    for byte in chain: morx.append(byte)
    return morx^


def exclusive_feat() -> List[UInt8]:
    var feat = List[UInt8]()
    pu32(feat, 0x00010000); pu16(feat, 1); pu16(feat, 0); pu32(feat, 0)
    pu16(feat, 6); pu16(feat, 0); pu32(feat, 24); pu16(feat, 0x8000); pu16(feat, 0)
    return feat^


def make_font() -> List[UInt8]:
    var head = List[UInt8](length=54, fill=0); head[18] = 3; head[19] = 232
    var hhea = List[UInt8](length=36, fill=0); hhea[34] = 0; hhea[35] = 4
    var maxp = List[UInt8](); pu32(maxp, 0x00010000); pu16(maxp, 4)
    var hmtx = List[UInt8]()
    for _ in range(4): pu16(hmtx, 500); pu16(hmtx, 0)
    var cmap_sub = List[UInt8]()
    pu16(cmap_sub, 12); pu16(cmap_sub, 0); pu32(cmap_sub, 40); pu32(cmap_sub, 0); pu32(cmap_sub, 2)
    pu32(cmap_sub, 0x61); pu32(cmap_sub, 0x61); pu32(cmap_sub, 1)
    pu32(cmap_sub, 0x62); pu32(cmap_sub, 0x62); pu32(cmap_sub, 1)
    var cmap = List[UInt8]()
    pu16(cmap, 0); pu16(cmap, 1); pu16(cmap, 3); pu16(cmap, 10); pu32(cmap, 12)
    for byte in cmap_sub: cmap.append(byte)
    var tags: List[Tag] = [
        Tag.new("head"), Tag.new("hhea"), Tag.new("maxp"), Tag.new("hmtx"),
        Tag.new("cmap"), Tag.new("feat"), Tag.new("morx"),
    ]
    var blobs = List[List[UInt8]]()
    blobs.append(head^); blobs.append(hhea^); blobs.append(maxp^); blobs.append(hmtx^)
    blobs.append(cmap^); blobs.append(exclusive_feat()); blobs.append(ranged_morx())
    for index in range(1, len(tags)):
        var cursor = index
        while cursor > 0 and tags[cursor].to_u32() < tags[cursor - 1].to_u32():
            var old_tag = tags[cursor]; tags[cursor] = tags[cursor - 1]; tags[cursor - 1] = old_tag
            var old_blob = blobs[cursor].copy(); blobs[cursor] = blobs[cursor - 1].copy(); blobs[cursor - 1] = old_blob^
            cursor -= 1
    var out = List[UInt8]()
    pu32(out, 0x00010000); pu16(out, len(tags)); pu16(out, 0); pu16(out, 0); pu16(out, 0)
    var offset = 12 + len(tags) * 16
    for index in range(len(tags)):
        pu32(out, Int(tags[index].to_u32())); pu32(out, 0); pu32(out, offset); pu32(out, len(blobs[index]))
        offset += (len(blobs[index]) + 3) & ~3
    for blob in blobs:
        for byte in blob: out.append(byte)
        while len(out) % 4 != 0: out.append(0)
    return out^


def ranged_features() -> List[Feature]:
    var features = List[Feature]()
    features.append(Feature.with_range(Tag.new("tnum"), 1, 0, 1))
    features.append(Feature.with_range(Tag.new("pnum"), 1, 1, 2))
    return features^


def test_shape_plan_replays_ranged_exclusive_selector_per_cluster() raises:
    var bytes = make_font()
    var font = FontRef(bytes^)
    var features = ranged_features()
    var plan = ShapePlan(font, Tag.new("latn"), Direction.Ltr, raw_features=features)
    assert_true(plan.use_morx_selected)
    assert_true(plan.use_morx_dispatch)
    assert_true(plan.has_ranged_morx_features)
    var chars: List[UInt32] = [UInt32(0x61), UInt32(0x62)]
    var clusters: List[UInt32] = [UInt32(0), UInt32(1)]
    var shaped = plan.shape_chars(
        font, chars, clusters, BufferClusterLevel.MonotoneCharacters,
        List[UInt32](), List[UInt32](), features, 1.0,
    )
    assert_equal(len(shaped), 2)
    assert_equal(Int(shaped[0].gid), 2)
    assert_equal(Int(shaped[0].cluster), 0)
    assert_equal(Int(shaped[1].gid), 3)
    assert_equal(Int(shaped[1].cluster), 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
