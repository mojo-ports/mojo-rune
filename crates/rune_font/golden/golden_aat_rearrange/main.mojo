from std.sys import argv

from rune_font.aat_rearrange import aat_rearrange_glyph_ids


def main() raises:
    with open(argv()[1], "r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length() == 0:
                continue
            var p=String(line).split("|")
            var verb=UInt8(Int(String(p[0])))
            var start=Int(String(p[1]))
            var end=Int(String(p[2]))
            var glyphs=List[UInt16]()
            if p[3].byte_length() != 0:
                for item in String(p[3]).split(","):
                    glyphs.append(UInt16(Int(String(item))))
            aat_rearrange_glyph_ids(Span(glyphs),start,end,verb)
            var output=String()
            for index in range(len(glyphs)):
                if index != 0: output += ","
                output += String(glyphs[index])
            print(output)
