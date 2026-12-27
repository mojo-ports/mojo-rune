from std.sys import argv

from rune_font.aat_morx_coverage import aat_morx_coverage


def _parse_hex32(text: String) -> UInt32:
    var value:UInt32=0
    for index in range(text.byte_length()):
        var ch=text.as_bytes()[index]
        var digit=UInt32(ch-UInt8(ord('0'))) if ch<=UInt8(ord('9')) else UInt32(ch-UInt8(ord('a'))+10)
        value=(value<<4)|digit
    return value


def main() raises:
    with open(argv()[1],"r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length()==0:continue
            var p=String(line).split("|")
            var result=aat_morx_coverage(_parse_hex32(String(p[0])),Int(String(p[1]))!=0)
            print(String(result.subtable_type)+" "+String(Int(result.vertical))+" "+String(Int(result.skip_for_direction))+" "+String(Int(result.reverse_glyphs)))
