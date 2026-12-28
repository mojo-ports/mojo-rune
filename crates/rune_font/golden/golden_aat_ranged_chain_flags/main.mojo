from std.sys import argv

from rune_font.aat_chain_flags import AatFeatureSelection
from rune_font.aat_ranged_chain_flags import AatRangedSelection, aat_resolve_ranged_chain_flags


def _hex32(value: UInt32) -> String:
    var digits="0123456789abcdef";var out=String()
    for shift in range(7,-1,-1):out+=String(digits[byte=Int((value>>UInt32(shift*4))&15)])
    return out
def _parse_hex32(text:String)->UInt32:
    var v:UInt32=0
    for i in range(text.byte_length()):
        var c=text.as_bytes()[i]
        var d=UInt32(c-UInt8(ord('0'))) if c<=UInt8(ord('9')) else UInt32(c-UInt8(ord('a'))+10)
        v=(v<<4)|d
    return v

def main() raises:
    with open(argv()[1],"r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length()==0:continue
            var p=String(line).split("|")
            var default=_parse_hex32(String(p[0]))
            var entries=List[UInt8]()
            if p[1].byte_length()!=0:
                for x in String(p[1]).split(","):entries.append(UInt8(Int(String(x))))
            var cluster=UInt32(Int(String(p[2])))
            var selections=List[AatRangedSelection]()
            if p[3].byte_length()!=0:
                for row in String(p[3]).split(";"):
                    var v=row.split(",")
                    selections.append(AatRangedSelection(UInt32(Int(String(v[0]))),UInt32(Int(String(v[1]))),AatFeatureSelection(UInt16(Int(String(v[2]))),UInt16(Int(String(v[3]))),Int(String(v[4]))!=0)))
            print(_hex32(aat_resolve_ranged_chain_flags(default,Span(entries),Span(selections),cluster)))
