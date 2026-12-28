"""Production kerx format-4 integration through the outer table dispatcher."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_font.aat_kerx_apply import aat_kerx_apply
from rune_font.aat_kerx_f4_apply import aat_kerx_f4_apply
from rune_font.aat_kerx_f1_apply import AatKerxF1Glyph
from rune_font.be import Tag
from rune_font.sfnt import FontRef
from rune_font.shape_buffer import ShaperData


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


def simple_glyph(mut out: List[UInt8], dx: Int, dy: Int):
    pi16(out, 1)
    pi16(out, 0); pi16(out, 0); pi16(out, 100); pi16(out, 100)
    pu16(out, 0); pu16(out, 0)
    out.append(1)
    pi16(out, dx); pi16(out, dy)


def make_outline_font() -> List[UInt8]:
    var head = List[UInt8](length=54, fill=0)
    head[18] = 3; head[19] = 232
    var hhea = List[UInt8](length=36, fill=0)
    hhea[34] = 0; hhea[35] = 3
    var maxp = List[UInt8]()
    pu32(maxp, 0x00010000); pu16(maxp, 3)
    var hmtx = List[UInt8]()
    for _ in range(3):
        pu16(hmtx, 500); pu16(hmtx, 0)
    var loca = List[UInt8]()
    pu16(loca, 0); pu16(loca, 0); pu16(loca, 10); pu16(loca, 20)
    var glyf = List[UInt8]()
    simple_glyph(glyf, 10, 20)
    while len(glyf) % 2 != 0:
        glyf.append(0)
    simple_glyph(glyf, 3, 5)
    while len(glyf) % 2 != 0:
        glyf.append(0)
    var tags = List[Tag]()
    var blobs = List[List[UInt8]]()
    tags.append(Tag.new("head")); blobs.append(head^)
    tags.append(Tag.new("hhea")); blobs.append(hhea^)
    tags.append(Tag.new("maxp")); blobs.append(maxp^)
    tags.append(Tag.new("hmtx")); blobs.append(hmtx^)
    tags.append(Tag.new("loca")); blobs.append(loca^)
    tags.append(Tag.new("glyf")); blobs.append(glyf^)
    return build_sfnt(tags, blobs)


def make_f4_glyf_body() -> List[UInt8]:
    var body = List[UInt8]()
    pu32(body, 3); pu32(body, 20); pu32(body, 28); pu32(body, 34)
    pu32(body, 0x00000034) # action type 0, action offset 52
    pu16(body, 0); pu16(body, 1); pu16(body, 1); pu16(body, 2)
    pu16(body, 0); pu16(body, 1); pu16(body, 2)
    pu16(body, 0); pu16(body, 0); pu16(body, 0xFFFF)
    pu16(body, 0); pu16(body, 0x8000); pu16(body, 0xFFFF)
    pu16(body, 0); pu16(body, 0); pu16(body, 0)
    pu16(body, 0); pu16(body, 0)
    return body^


def make_kerx_f4() -> List[UInt8]:
    var body = List[UInt8]()
    pu32(body, 3)  # classes
    pu32(body, 20) # class table
    pu32(body, 28) # state array
    pu32(body, 34) # entry table
    pu32(body, 0x40000034) # action type 1 (ankr), actions at body offset 52
    pu16(body, 0); pu16(body, 1); pu16(body, 1); pu16(body, 2) # class lookup
    pu16(body, 0); pu16(body, 1); pu16(body, 2) # state 0 class entries
    pu16(body, 0); pu16(body, 0); pu16(body, 0xFFFF) # EOT
    pu16(body, 0); pu16(body, 0x8000); pu16(body, 0xFFFF) # remember mark
    pu16(body, 0); pu16(body, 0); pu16(body, 0) # attach current using action 0
    pu16(body, 0); pu16(body, 0) # mark/current anchor indices
    var kerx = List[UInt8]()
    pu16(kerx, 2); pu16(kerx, 0); pu32(kerx, 1)
    pu32(kerx, 12 + len(body)); pu32(kerx, 4); pu32(kerx, 0)
    for byte in body:
        kerx.append(byte)
    return kerx^


def make_ankr() -> List[UInt8]:
    var ankr = List[UInt8]()
    pu16(ankr, 0); pu16(ankr, 0); pu32(ankr, 12); pu32(ankr, 20)
    pu16(ankr, 0); pu16(ankr, 0); pu16(ankr, 0); pu16(ankr, 8)
    pu32(ankr, 1); pi16(ankr, 10); pi16(ankr, 20)
    pu32(ankr, 1); pi16(ankr, 3); pi16(ankr, 5)
    return ankr^


def test_outer_kerx_dispatch_applies_format4_ankr_attachments() raises:
    var glyphs = List[AatKerxF1Glyph]()
    glyphs.append(AatKerxF1Glyph(1, 7, 500, 0, 0, 0, 0))
    glyphs.append(AatKerxF1Glyph(2, 9, 450, 0, 0, 0, 0))
    var enabled = List[UInt32]()
    enabled.append(7); enabled.append(9)
    var budget = UInt32(64)
    var kerx = make_kerx_f4()
    var ankr = make_ankr()
    aat_kerx_apply(Span(kerx), Span(ankr), False, Span(enabled), glyphs, budget)
    assert_equal(Int(glyphs[1].x_offset), 7)
    assert_equal(Int(glyphs[1].y_offset), 15)
    assert_equal(Int(glyphs[1].attach_type), 2)
    assert_equal(Int(glyphs[1].attach_chain), -1)


def test_format4_glyf_action_reads_outline_control_points() raises:
    var font_bytes = make_outline_font()
    var font = FontRef(font_bytes^)
    var body = make_f4_glyf_body()
    var glyphs = List[AatKerxF1Glyph]()
    glyphs.append(AatKerxF1Glyph(1, 7, 500, 0, 0, 0, 0))
    glyphs.append(AatKerxF1Glyph(2, 9, 450, 0, 0, 0, 0))
    var budget = UInt32(64)
    var ankr = List[UInt8]()
    aat_kerx_f4_apply(Span(body), Span(ankr), glyphs, budget, Optional[FontRef](font.copy()))
    assert_equal(Int(glyphs[1].x_offset), 7)
    assert_equal(Int(glyphs[1].y_offset), 15)
    assert_equal(Int(glyphs[1].attach_type), 2)
    assert_equal(Int(glyphs[1].attach_chain), -1)


def test_shaper_data_reports_only_supported_aat_headers() raises:
    var morx = List[UInt8]()
    pu16(morx, 2); pu16(morx, 0); pu32(morx, 0)
    var kerx = List[UInt8]()
    pu16(kerx, 4); pu16(kerx, 0); pu32(kerx, 0)
    var tags = List[Tag]()
    var blobs = List[List[UInt8]]()
    tags.append(Tag.new("morx")); blobs.append(morx^)
    tags.append(Tag.new("kerx")); blobs.append(kerx^)
    var bytes = build_sfnt(tags, blobs)
    var font = FontRef(bytes^)
    var data = ShaperData(font)
    assert_true(data.has_morx())
    assert_true(data.has_kerx())

    var bad_morx = List[UInt8]()
    pu16(bad_morx, 1); pu16(bad_morx, 0); pu32(bad_morx, 0)
    var bad_kerx = List[UInt8]()
    pu16(bad_kerx, 5); pu16(bad_kerx, 0); pu32(bad_kerx, 0)
    var bad_tags = List[Tag]()
    var bad_blobs = List[List[UInt8]]()
    bad_tags.append(Tag.new("morx")); bad_blobs.append(bad_morx^)
    bad_tags.append(Tag.new("kerx")); bad_blobs.append(bad_kerx^)
    var bad_bytes = build_sfnt(bad_tags, bad_blobs)
    var bad_font = FontRef(bad_bytes^)
    var bad_data = ShaperData(bad_font)
    assert_false(bad_data.has_morx())
    assert_false(bad_data.has_kerx())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
