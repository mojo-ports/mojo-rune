from std.sys import argv

from rune_font.aat_ankr_generic_anchor import aat_ankr_generic_anchor


def _hex_value(ch: UInt8) -> UInt8:
    if ch >= UInt8(ord('0')) and ch <= UInt8(ord('9')):
        return ch - UInt8(ord('0'))
    if ch >= UInt8(ord('a')) and ch <= UInt8(ord('f')):
        return ch - UInt8(ord('a')) + 10
    return ch - UInt8(ord('A')) + 10


def _bytes(hex: String) -> List[UInt8]:
    var data = List[UInt8]()
    for index in range(0, hex.byte_length(), 2):
        data.append((_hex_value(hex.as_bytes()[index]) << 4) | _hex_value(hex.as_bytes()[index + 1]))
    return data^


def main() raises:
    with open(argv()[1], "r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length() == 0:
                continue
            var p = String(line).split("|")
            var lookup = _bytes(String(p[0]))
            var glyphs = _bytes(String(p[1]))
            var result = aat_ankr_generic_anchor(Span(lookup), Span(glyphs), UInt16(Int(String(p[2]))), UInt16(Int(String(p[3]))))
            if result:
                print(String(result.value()[0]) + ":" + String(result.value()[1]))
            else:
                print("-")
