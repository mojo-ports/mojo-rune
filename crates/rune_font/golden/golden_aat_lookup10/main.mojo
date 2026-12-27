from std.sys import argv

from rune_font.aat_lookup_format10 import aat_lookup_format10_u16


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
            var parts = line.split("|")
            var hex = String(parts[0])
            var data = List[UInt8]()
            for index in range(0, hex.byte_length(), 2):
                data.append((_hex_value(hex.as_bytes()[index]) << 4) | _hex_value(hex.as_bytes()[index + 1]))
            var query = String(parts[1]).split(",")
            var gid = UInt16(Int(String(query[0])))
            var point = UInt16(Int(String(query[1])))
            if len(data) < 12:
                print("invalid")
                continue
            if (UInt16(data[0]) << 8) | UInt16(data[1]) != 0:
                print("unsupported")
                continue
            var lookup = aat_lookup_format10_u16(Span(data[12:]), gid)
            if lookup:
                var glyph_base = Int((UInt32(data[8]) << 24) | (UInt32(data[9]) << 16) | (UInt32(data[10]) << 8) | UInt32(data[11])) + Int(lookup.value())
                if glyph_base + 4 <= len(data):
                    var count = (UInt32(data[glyph_base]) << 24) | (UInt32(data[glyph_base + 1]) << 16) | (UInt32(data[glyph_base + 2]) << 8) | UInt32(data[glyph_base + 3])
                    if UInt32(point) < count and glyph_base + 8 + Int(point) * 4 <= len(data):
                        var at = glyph_base + 4 + Int(point) * 4
                        var x = Int16((UInt16(data[at]) << 8) | UInt16(data[at + 1]))
                        var y = Int16((UInt16(data[at + 2]) << 8) | UInt16(data[at + 3]))
                        print(String(x) + " " + String(y))
                    else:
                        print("-")
                else:
                    print("-")
            else:
                print("-")
