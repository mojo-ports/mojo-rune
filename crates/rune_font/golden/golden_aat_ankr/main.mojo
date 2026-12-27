from std.sys import argv

from rune_font.aat_ankr import aat_ankr_status, aat_ankr_anchor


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
            var bytes = Span(data)
            var status = aat_ankr_status(bytes)
            if status == 1:
                print("invalid")
            elif status == 2:
                print("unsupported")
            else:
                var result = aat_ankr_anchor(bytes, gid, point)
                if result:
                    print(String(result.value()[0]) + " " + String(result.value()[1]))
                else:
                    print("-")
