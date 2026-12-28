from std.sys import argv

from rune_font.aat_morx_subtable_kind import aat_morx_subtable_kind


def main() raises:
    with open(argv()[1],"r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length()==0:continue
            var result=aat_morx_subtable_kind(UInt8(Int(String(line))))
            print(String(result.kind)+" "+String(Int(result.supported)))
