from std.sys import argv
from std.memory import bitcast

from rune_font.aat_trak_tracking import aat_trak_horizontal_tracking


def _hex_value(ch: UInt8) -> UInt8:
    if ch >= UInt8(ord('0')) and ch <= UInt8(ord('9')):
        return ch - UInt8(ord('0'))
    if ch >= UInt8(ord('a')) and ch <= UInt8(ord('f')):
        return ch - UInt8(ord('a')) + 10
    return ch - UInt8(ord('A')) + 10


def _hex32(value: UInt32) -> String:
    var digits = "0123456789abcdef"
    var output = String()
    for shift in range(7, -1, -1):
        output += String(digits[byte=Int((value >> UInt32(shift * 4)) & 15)])
    return output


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
            var size = Float32(Int(String(parts[1])))
            var result = aat_trak_horizontal_tracking(Span(data), size)
            print(_hex32(bitcast[DType.uint32](result)))
