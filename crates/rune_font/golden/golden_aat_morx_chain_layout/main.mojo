from std.sys import argv

from rune_font.aat_morx_chain_layout import aat_morx_chain_layout


def main() raises:
    with open(argv()[1],"r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length()==0:continue
            var p=String(line).split("|")
            var result=aat_morx_chain_layout(UInt32(Int(String(p[0]))),UInt32(Int(String(p[1]))))
            if result:
                var l=result.value()
                print(String(l.feature_offset)+" "+String(l.feature_length)+" "+String(l.first_subtable_offset))
            else:print("-")
