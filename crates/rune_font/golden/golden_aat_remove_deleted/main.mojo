from std.sys import argv

from rune_font.aat_remove_deleted import aat_remove_deleted_glyphs


def main() raises:
    with open(argv()[1],"r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length()==0:continue
            var glyphs=List[UInt16]()
            for item in String(line).split(","):
                glyphs.append(UInt16(Int(String(item))))
            _=aat_remove_deleted_glyphs(glyphs)
            var output=String()
            for index in range(len(glyphs)):
                if index!=0:output+=","
                output+=String(glyphs[index])
            print(output)
