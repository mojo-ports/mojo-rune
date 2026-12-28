from std.sys import argv

from rune_font.aat_kerx_format6 import aat_kerx_format6_pair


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
            for index in range(0, hex.byte_length(), 2):
                data.append((_hex_value(hex.as_bytes()[index]) << 4) | _hex_value(hex.as_bytes()[index + 1]))
            var result = aat_kerx_format6_pair(Span(data), UInt32(Int(String(p[1]))), UInt16(Int(String(p[2]))), UInt16(Int(String(p[3]))))
            if result:
                print(String(result.value()))
            else:
                print("-")
