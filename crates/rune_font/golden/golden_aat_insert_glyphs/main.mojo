from std.sys import argv

from rune_font.aat_insert_glyphs import aat_insert_glyph_ids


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
            var at=Int(String(p[1]))
            var actions=List[UInt8]()
            if p[2].byte_length() != 0:
                for item in String(p[2]).split(","):
                    actions.append(UInt8(Int(String(item))))
            var action_index=Int(String(p[3]))
            var count=Int(String(p[4]))
            var max_len=Int(String(p[5]))
            var status=aat_insert_glyph_ids(glyphs,at,Span(actions),action_index,count,max_len)
            var output=String()
            var deleted=False
            for index in range(len(glyphs)):
                if index != 0: output += ","
                output += String(glyphs[index])
                if glyphs[index] == 0xFFFF: deleted=True
            print(String(status) + " " + String(Int(deleted)) + " " + output)
