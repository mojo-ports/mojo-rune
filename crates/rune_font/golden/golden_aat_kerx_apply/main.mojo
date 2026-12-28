from std.sys import argv

from rune_font.aat_kerx_f1_apply import AatKerxF1Glyph
from rune_font.aat_kerx_apply import aat_kerx_apply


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
            var data = List[UInt8]()
            for i in range(0, hex.byte_length(), 2):
                data.append((_hex_value(hex.as_bytes()[i]) << 4) | _hex_value(hex.as_bytes()[i + 1]))
            var enabled = List[UInt32]()
            for item in String(p[3]).split(","):
                if item.byte_length() > 0:
                    enabled.append(UInt32(Int(String(item))))
            var glyphs = List[AatKerxF1Glyph]()
            for row in String(p[4]).split(";"):
                if row.byte_length() == 0:
                    continue
                var fields = String(row).split(",")
                glyphs.append(AatKerxF1Glyph(
                    UInt16(Int(String(fields[0]))), UInt32(Int(String(fields[1]))),
                    Float32(Int(String(fields[2]))), Float32(Int(String(fields[3]))), Float32(Int(String(fields[4]))),
                    UInt8(Int(String(fields[5]))), Int32(Int(String(fields[6]))),
                ))
            var budget = UInt32(Int(String(p[2])))
            var ankr = List[UInt8]()
            aat_kerx_apply(Span(data), Span(ankr), String(p[1]) == "1", Span(enabled), glyphs, budget)
            var out = String()
            for i in range(len(glyphs)):
                if i > 0:
                    out += ";"
                var g = glyphs[i]
                out += String(g.gid) + ":" + String(g.cluster) + ":" + String(Int(g.x_advance)) + ":" + String(Int(g.x_offset)) + ":" + String(Int(g.y_offset)) + ":" + String(g.attach_type) + ":" + String(g.attach_chain)
            print(String(budget) + "|" + out)
