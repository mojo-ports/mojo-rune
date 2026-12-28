"""ShapePlan selection evidence for morx versus staged Bengali GSUB."""
from std.testing import assert_equal, assert_false, assert_true, TestSuite

from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan
from rune_font.tests.test_use_reorder_layout import make_bengali_font


def read_u32(data: List[UInt8], offset: Int) -> Int:
    return (Int(data[offset]) << 24) | (Int(data[offset + 1]) << 16) | (Int(data[offset + 2]) << 8) | Int(data[offset + 3])


def write_u16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF)); out.append(UInt8(value & 0xFF))


def write_u32(mut out: List[UInt8], value: Int):
    write_u16(out, value >> 16); write_u16(out, value)


def with_table(base: List[UInt8], tag: Tag, extra: List[UInt8]) -> List[UInt8]:
    var tags = List[Tag]()
    var blobs = List[List[UInt8]]()
    var count = (Int(base[4]) << 8) | Int(base[5])
    var replaced = False
    for index in range(count):
        var record = 12 + index * 16
        var current_tag = Tag.from_u32(UInt32(read_u32(base, record)))
        var start = read_u32(base, record + 8)
        var size = read_u32(base, record + 12)
        var blob = List[UInt8]()
        for byte_index in range(size):
            blob.append(base[start + byte_index])
        if current_tag == tag:
            tags.append(tag); blobs.append(extra.copy()); replaced = True
        else:
            tags.append(current_tag); blobs.append(blob^)
    if not replaced:
        tags.append(tag); blobs.append(extra.copy())
    for index in range(1, len(tags)):
        var cursor = index
        while cursor > 0 and tags[cursor].to_u32() < tags[cursor - 1].to_u32():
            var old_tag = tags[cursor]
            tags[cursor] = tags[cursor - 1]
            tags[cursor - 1] = old_tag
            var old_blob = blobs[cursor].copy()
            blobs[cursor] = blobs[cursor - 1].copy()
            blobs[cursor - 1] = old_blob^
            cursor -= 1
    var output = List[UInt8]()
    write_u32(output, 0x00010000); write_u16(output, len(tags))
    write_u16(output, 0); write_u16(output, 0); write_u16(output, 0)
    var offset = 12 + len(tags) * 16
    for index in range(len(tags)):
        write_u32(output, Int(tags[index].to_u32())); write_u32(output, 0)
        write_u32(output, offset); write_u32(output, len(blobs[index]))
        offset += (len(blobs[index]) + 3) & ~3
    for blob in blobs:
        for byte in blob: output.append(byte)
        while len(output) % 4 != 0: output.append(0)
    return output^


def unsupported_morx() -> List[UInt8]:
    var out = List[UInt8]()
    write_u16(out, 2); write_u16(out, 0); write_u32(out, 1)
    write_u32(out, 1); write_u32(out, 28); write_u32(out, 0); write_u32(out, 1)
    write_u32(out, 12); write_u32(out, 0x20000003); write_u32(out, 1)
    return out^


def empty_kerx() -> List[UInt8]:
    var out = List[UInt8]()
    write_u16(out, 2); write_u16(out, 0); write_u32(out, 0)
    return out^


def test_morx_selection_suppresses_staged_use_gsub_even_when_dispatch_cannot_run() raises:
    var bytes = with_table(make_bengali_font(), Tag.new("morx"), unsupported_morx())
    var font = FontRef(bytes^)
    var plan = ShapePlan(font, Tag.new("bng3"), Direction.Ltr)
    assert_true(plan.use_morx_selected)
    assert_false(plan.use_morx_dispatch)
    assert_equal(len(plan.gsub_lookups), 0)


def test_no_morx_and_kerx_only_keep_staged_use_gsub() raises:
    var bytes = make_bengali_font()
    var font = FontRef(bytes^)
    var no_aat = ShapePlan(font, Tag.new("bng3"), Direction.Ltr)
    assert_false(no_aat.use_morx_selected)
    assert_false(no_aat.use_kerx)
    assert_equal(len(no_aat.gsub_lookups), 1)
    var kerx_bytes = with_table(make_bengali_font(), Tag.new("kerx"), empty_kerx())
    var kerx_font = FontRef(kerx_bytes^)
    var kerx_only = ShapePlan(kerx_font, Tag.new("bng3"), Direction.Ltr)
    assert_false(kerx_only.use_morx_selected)
    assert_true(kerx_only.use_kerx)
    assert_equal(len(kerx_only.gsub_lookups), 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
