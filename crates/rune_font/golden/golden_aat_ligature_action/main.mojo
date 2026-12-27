from std.sys import argv

from rune_font.aat_ligature_action import aat_ligature_action_at


def _hex_u32(text: String) -> UInt32:
    var value: UInt32 = 0
    for index in range(text.byte_length()):
        var ch = text.as_bytes()[index]
        var digit: UInt32 = UInt32(ch - UInt8(ord('0'))) if ch <= UInt8(ord('9')) else UInt32(ch - UInt8(ord('a')) + 10)
        value = (value << 4) | digit
    return value


def main() raises:
    with open(argv()[1], "r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length() == 0:
                continue
            var p=String(line).split("|")
            var words=List[UInt32]()
            if p[0].byte_length() != 0:
                for item in String(p[0]).split(","):
                    words.append(_hex_u32(String(item)))
            var action_data=List[UInt8]()
            for word in words:
                action_data.append(UInt8(word >> 24))
                action_data.append(UInt8((word >> 16) & 255))
                action_data.append(UInt8((word >> 8) & 255))
                action_data.append(UInt8(word & 255))
            var action_index=Int(String(p[1]))
            var gid=UInt16(Int(String(p[2])))
            var components=List[UInt8]()
            if p[3].byte_length() != 0:
                for item in String(p[3]).split(","):
                    var value=UInt16(Int(String(item)))
                    components.append(UInt8(value >> 8))
                    components.append(UInt8(value & 255))
            var result=aat_ligature_action_at(Span(action_data),action_index,gid,Span(components))
            if result:
                print(String(result.value().component_value)+" "+String(Int(result.value().is_last))+" "+String(Int(result.value().is_store)))
            else:
                print("-")
