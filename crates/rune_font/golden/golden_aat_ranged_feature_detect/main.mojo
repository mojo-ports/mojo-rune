from std.sys import argv

from rune_font.aat_ranged_feature_detect import aat_has_ranged_feature


def main() raises:
    with open(argv()[1],"r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length()==0:continue
            var tags=List[String]()
            var globals=List[Bool]()
            for item in String(line).split(";"):
                var parts=item.split(",")
                tags.append(String(parts[0]))
                globals.append(Int(String(parts[1]))!=0)
            print(String(Int(aat_has_ranged_feature(tags,globals))))
