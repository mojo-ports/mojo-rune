from std.sys import argv

from rune_font.aat_stx import aat_stx_valid, aat_stx_entry


def _hex_value(ch: UInt8) -> UInt8:
    if ch >= UInt8(ord('0')) and ch <= UInt8(ord('9')):
        return ch - UInt8(ord('0'))
    if ch >= UInt8(ord('a')) and ch <= UInt8(ord('f')):
        return ch - UInt8(ord('a')) + 10
    return ch - UInt8(ord('A')) + 10


def _u16(data: Span[UInt8, _], offset: Int) -> UInt16:
    return (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])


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
            var entry_size = Int(String(parts[1]))
            var query = String(parts[2]).split(",")
            var state = UInt16(Int(String(query[0])))
            var class_id = UInt16(Int(String(query[1])))
            var bytes = Span(data)
            if not aat_stx_valid(bytes, entry_size):
                print("invalid")
            else:
                var class_base = Int((UInt32(data[4]) << 24) | (UInt32(data[5]) << 16) | (UInt32(data[6]) << 8) | UInt32(data[7]))
                var n_classes = (UInt32(data[0]) << 24) | (UInt32(data[1]) << 16) | (UInt32(data[2]) << 8) | UInt32(data[3])
                var class_value = UInt16(1)
                if class_base + 2 <= len(data) and n_classes > 1:
                    class_value = _u16(bytes, class_base + 2)
                    if UInt32(class_value) >= n_classes:
                        class_value = 1
                var result = aat_stx_entry(bytes, entry_size, state, class_id)
                if result:
                    print("ok " + String(class_value) + " " + String(result.value()[0]) + " " + String(result.value()[1]))
                else:
                    print("ok " + String(class_value) + " -")
