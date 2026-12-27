from std.sys import argv

from rune_font.aat_feat_table import feat_table_status, feat_is_exclusive, feat_default_setting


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
            var sections = line.split("|")
            var hex = String(sections[0])
            var data = List[UInt8]()
            for index in range(0, hex.byte_length(), 2):
                data.append((_hex_value(hex.as_bytes()[index]) << 4) | _hex_value(hex.as_bytes()[index + 1]))
            var bytes = Span(data)
            var status = feat_table_status(bytes)
            if status == 1:
                print("invalid")
            elif status == 2:
                print("unsupported")
            else:
                var output = String("ok")
                for query in String(sections[1]).split(","):
                    var id = UInt16(Int(String(query)))
                    var default = feat_default_setting(bytes, id)
                    output += " " + String(id) + ":" + String(Int(feat_is_exclusive(bytes, id))) + ":"
                    if default:
                        output += String(default.value())
                    else:
                        output += "-"
                print(output)
