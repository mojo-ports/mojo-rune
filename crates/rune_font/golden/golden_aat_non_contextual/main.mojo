from std.sys import argv

from rune_font.aat_non_contextual import aat_apply_non_contextual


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
            var p=String(line).split("|")
            var glyphs=List[UInt16]()
            if p[0].byte_length() != 0:
                for item in String(p[0]).split(","):
                    glyphs.append(UInt16(Int(String(item))))
            var hex=String(p[1])
            var table=List[UInt8]()
            for index in range(0,hex.byte_length(),2):
                table.append((_hex_value(hex.as_bytes()[index]) << 4) | _hex_value(hex.as_bytes()[index+1]))
            var budget=UInt32(Int(String(p[2])))
            var result=aat_apply_non_contextual(Span(glyphs),Span(table),budget)
            var output=String()
            for index in range(len(glyphs)):
                if index != 0: output+=","
                output+=String(glyphs[index])
            print(String(result.budget_left)+" "+String(Int(result.has_deleted))+" "+output)
