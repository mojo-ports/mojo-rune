from std.sys import argv

from rune_font.aat_kerx_flip_glyphs import aat_kerx_flip_glyphs


def main() raises:
    with open(argv()[1], "r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length() == 0:
                continue
            var parts = String(line).split("|")
            var ids = List[UInt16]()
            var chains = List[Int32]()
            for item in String(parts[0]).split(","):
                if item.byte_length() > 0:
                    ids.append(UInt16(Int(String(item))))
            for item in String(parts[1]).split(","):
                if item.byte_length() > 0:
                    chains.append(Int32(Int(String(item))))
            var result = aat_kerx_flip_glyphs(Span(ids), Span(chains))
            var out = String()
            for index in range(len(result[0])):
                if index > 0:
                    out += ","
                out += String(result[0][index]) + ":" + String(result[1][index])
            print(out)
