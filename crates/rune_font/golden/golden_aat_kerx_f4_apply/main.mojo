from std.sys import argv

from rune_font.aat_kerx_f1_apply import AatKerxF1Glyph
from rune_font.aat_kerx_f4_apply import aat_kerx_f4_apply
from rune_font.be import Tag
from rune_font.sfnt import FontRef


def _pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF))
    out.append(UInt8(value & 0xFF))


def _pu32(mut out: List[UInt8], value: Int):
    _pu16(out, value >> 16)
    _pu16(out, value)


def _pi16(mut out: List[UInt8], value: Int):
    _pu16(out, value & 0xFFFF)


def _append(mut out: List[UInt8], src: List[UInt8]):
    for b in src:
        out.append(b)


def _ptag(mut out: List[UInt8], tag: Tag):
    _pu32(out, Int(tag.to_u32()))


def _simple_glyph(mut out: List[UInt8], dx: Int, dy: Int):
    _pi16(out, 1)
    _pi16(out, 0); _pi16(out, 0); _pi16(out, 100); _pi16(out, 100)
    _pu16(out, 0); _pu16(out, 0)
    out.append(1)
    _pi16(out, dx); _pi16(out, dy)


def _outline_font() raises -> FontRef:
    var head = List[UInt8](length=54, fill=0)
    head[18] = 3; head[19] = 232
    var hhea = List[UInt8](length=36, fill=0)
    hhea[34] = 0; hhea[35] = 3
    var maxp = List[UInt8]()
    _pu32(maxp, 0x00010000); _pu16(maxp, 3)
    var hmtx = List[UInt8]()
    for _ in range(3):
        _pu16(hmtx, 500); _pu16(hmtx, 0)
    var loca = List[UInt8]()
    _pu16(loca, 0); _pu16(loca, 0); _pu16(loca, 10); _pu16(loca, 20)
    var glyf = List[UInt8]()
    _simple_glyph(glyf, 10, 20)
    while len(glyf) % 2 != 0:
        glyf.append(0)
    _simple_glyph(glyf, 3, 5)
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
    var data = List[UInt8]()
    _pu32(data, 0x00010000); _pu16(data, len(tags))
    _pu16(data, 0); _pu16(data, 0); _pu16(data, 0)
    var offset = 12 + len(tags) * 16
    for i in range(len(tags)):
        _ptag(data, tags[i]); _pu32(data, 0); _pu32(data, offset); _pu32(data, len(blobs[i]))
        offset += (len(blobs[i]) + 3) & ~3
    for blob in blobs:
        _append(data, blob)
        while len(data) % 4 != 0:
            data.append(0)
    return FontRef(data^)


def _hex_value(ch: UInt8) -> UInt8:
    if ch >= UInt8(ord('0')) and ch <= UInt8(ord('9')):
        return ch - UInt8(ord('0'))
    if ch >= UInt8(ord('a')) and ch <= UInt8(ord('f')):
        return ch - UInt8(ord('a')) + 10
    return ch - UInt8(ord('A')) + 10


def main() raises:
    with open(argv()[1], "r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length() == 0:
                continue
            var p = String(line).split("|")
            var hex = String(p[0])
            var body = List[UInt8]()
            for i in range(0, hex.byte_length(), 2):
                body.append((_hex_value(hex.as_bytes()[i]) << 4) | _hex_value(hex.as_bytes()[i + 1]))
            var ankr_hex = String(p[1])
            var ankr = List[UInt8]()
            for i in range(0, ankr_hex.byte_length(), 2):
                ankr.append((_hex_value(ankr_hex.as_bytes()[i]) << 4) | _hex_value(ankr_hex.as_bytes()[i + 1]))
            var glyphs = List[AatKerxF1Glyph]()
            for row in String(p[3]).split(";"):
                if row.byte_length() == 0:
                    continue
                var fields = String(row).split(",")
                glyphs.append(AatKerxF1Glyph(
                    UInt16(Int(String(fields[0]))), UInt32(Int(String(fields[1]))),
                    Float32(Int(String(fields[2]))), Float32(Int(String(fields[3]))),
                    Float32(Int(String(fields[4]))), UInt8(Int(String(fields[5]))),
                    Int32(Int(String(fields[6]))),
                ))
            var budget = UInt32(Int(String(p[2])))
            var font = _outline_font()
            aat_kerx_f4_apply(Span(body), Span(ankr), glyphs, budget, Optional[FontRef](font.copy()))
            var out = String()
            for i in range(len(glyphs)):
                if i > 0:
                    out += ";"
                var g = glyphs[i]
                out += String(g.gid) + ":" + String(g.cluster) + ":" + String(Int(g.x_advance)) + ":" + String(Int(g.x_offset)) + ":" + String(Int(g.y_offset)) + ":" + String(g.attach_type) + ":" + String(g.attach_chain)
            print(String(budget) + "|" + out)
