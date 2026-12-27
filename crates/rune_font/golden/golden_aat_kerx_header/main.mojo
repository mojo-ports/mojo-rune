from std.sys import argv

from rune_font.aat_kerx_header import parse_aat_kerx_header, AatKerxHeader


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
            var hex = String(line)
            var data = List[UInt8]()
            for index in range(0, hex.byte_length(), 2):
                data.append((_hex_value(hex.as_bytes()[index]) << 4) | _hex_value(hex.as_bytes()[index + 1]))
            var result = parse_aat_kerx_header(Span(data))
            if result:
                var header = result.value()
                print("ok " + String(header.version) + " " + String(header.subtable_count))
            elif len(data) < 8:
                print("invalid")
            else:
                print("unsupported")
