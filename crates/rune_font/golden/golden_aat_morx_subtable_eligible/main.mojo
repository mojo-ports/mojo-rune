from std.sys import argv

from rune_font.aat_morx_subtable_eligible import aat_morx_subtable_eligible


def _hex32(text:String)->UInt32:
    var value:UInt32=0
    for i in range(text.byte_length()):
        var c=text.as_bytes()[i]
        var d=UInt32(c-UInt8(ord('0'))) if c<=UInt8(ord('9')) else UInt32(c-UInt8(ord('a'))+10)
        value=(value<<4)|d
    return value

def main() raises:
    with open(argv()[1],"r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length()==0:continue
            var p=String(line).split("|")
            var eligible=aat_morx_subtable_eligible(_hex32(String(p[0])),_hex32(String(p[1])),_hex32(String(p[2])),Int(String(p[3]))!=0)
            print(String(Int(eligible)))
