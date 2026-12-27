from std.sys import argv

from rune_font.aat_stx_payload import aat_stx_entry_view, aat_stx_payload_valid


def _hex_value(ch: UInt8) -> UInt8:
    if ch >= UInt8(ord('0')) and ch <= UInt8(ord('9')):
        return ch - UInt8(ord('0'))
    if ch >= UInt8(ord('a')) and ch <= UInt8(ord('f')):
        return ch - UInt8(ord('a')) + 10
    return ch - UInt8(ord('A')) + 10


def _hex_byte(value: UInt8) -> String:
    var digits = "0123456789abcdef"
    return String(digits[byte=Int(value >> 4)]) + String(digits[byte=Int(value & 15)])


def main() raises:
    with open(argv()[1], "r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length() == 0:
                continue
            var p=String(line).split("|")
            var hex=String(p[0])
            var data=List[UInt8]()
            for index in range(0,hex.byte_length(),2):
                data.append((_hex_value(hex.as_bytes()[index]) << 4) | _hex_value(hex.as_bytes()[index+1]))
            var pair=String(p[2]).split(",")
            var entry_size=Int(String(p[1]))
            var bytes=Span(data)
            var result=aat_stx_entry_view(bytes,entry_size,UInt16(Int(String(pair[0]))),UInt16(Int(String(pair[1]))))
            if not aat_stx_payload_valid(bytes,entry_size):
                print("invalid")
            elif result:
                var view=result.value()
                var output=String(view.new_state)+" "+String(view.flags)+" "
                for index in range(Int(view.payload_length)):
                    output+=_hex_byte(data[Int(view.payload_offset)+index])
                print(output)
            else:
                print("-")
