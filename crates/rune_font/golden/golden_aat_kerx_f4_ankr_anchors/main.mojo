from std.sys import argv

from rune_font.aat_kerx_f4_ankr_anchors import aat_kerx_f4_ankr_anchors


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
            var ankr = _bytes(String(p[0]))
            var actions = _bytes(String(p[1]))
            var result = aat_kerx_f4_ankr_anchors(Span(actions), UInt32(Int(String(p[2]))), Span(ankr), UInt16(Int(String(p[3]))), UInt16(Int(String(p[4]))))
            if result:
                var value = result.value()
                print(String(value[0]) + ":" + String(value[1]) + ":" + String(value[2]) + ":" + String(value[3]))
            else:
                print("-")
