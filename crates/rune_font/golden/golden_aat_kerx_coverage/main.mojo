from std.sys import argv

from rune_font.aat_kerx_coverage import aat_kerx_coverage


def _hex_value(ch: UInt8) -> UInt32:
    if ch >= UInt8(ord('0')) and ch <= UInt8(ord('9')):
        return UInt32(ch - UInt8(ord('0')))
    if ch >= UInt8(ord('a')) and ch <= UInt8(ord('f')):
        return UInt32(ch - UInt8(ord('a')) + 10)
    return UInt32(ch - UInt8(ord('A')) + 10)


def main() raises:
    with open(argv()[1], "r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length() == 0:
                continue
            var p = String(line).split("|")
            var raw = String(p[0])
            var coverage = UInt32(0)
            for index in range(raw.byte_length()):
                coverage = (coverage << 4) | _hex_value(raw.as_bytes()[index])
            var result = aat_kerx_coverage(coverage, String(p[1]) == "1")
            print(String(result.format) + ":" + String(Int(result.vertical)) + ":" + String(Int(result.cross_stream)) + ":" + String(Int(result.backwards)) + ":" + String(Int(result.reverse_glyphs)) + ":" + String(Int(result.pair_value_eligible)))
