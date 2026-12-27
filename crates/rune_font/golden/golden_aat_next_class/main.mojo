from std.sys import argv

from rune_font.aat_next_class import aat_next_class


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
            var table = List[UInt8]()
            for index in range(0, hex.byte_length(), 2):
                table.append((_hex_value(hex.as_bytes()[index]) << 4) | _hex_value(hex.as_bytes()[index + 1]))
            var n_classes = UInt32(Int(String(p[1])))
            var glyphs = List[UInt16]()
            if p[2].byte_length() != 0:
                for gid in String(p[2]).split(","):
                    glyphs.append(UInt16(Int(String(gid))))
            var idx = UInt32(Int(String(p[3])))
            var emit = Int(String(p[4])) != 0
            var result = aat_next_class(Span(table), n_classes, Span(glyphs), idx, emit)
            if result:
                print(String(Int(result.value().is_eot)) + " " + String(result.value().class_id))
            else:
                print("-")
