from std.sys import argv

from rune_font.aat_chain_flags import aat_resolve_chain_flags, AatFeatureSelection


def _hex32(value: UInt32) -> String:
    var digits="0123456789abcdef"
    var output=String()
    for shift in range(7,-1,-1):
        output+=String(digits[byte=Int((value >> UInt32(shift*4)) & 15)])
    return output


def _parse_hex32(text: String) -> UInt32:
    var value: UInt32 = 0
    for index in range(text.byte_length()):
        var ch=text.as_bytes()[index]
        var digit=UInt32(ch-UInt8(ord('0'))) if ch<=UInt8(ord('9')) else UInt32(ch-UInt8(ord('a'))+10)
        value=(value<<4)|digit
    return value


def main() raises:
    with open(argv()[1],"r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length()==0: continue
            var p=String(line).split("|")
            var default=_parse_hex32(String(p[0]))
            var entries=List[UInt8]()
            if p[1].byte_length()!=0:
                for item in String(p[1]).split(","): entries.append(UInt8(Int(String(item))))
            var selectors=List[AatFeatureSelection]()
            if p[2].byte_length()!=0:
                for row in String(p[2]).split(";"):
                    var v=row.split(",")
                    selectors.append(AatFeatureSelection(UInt16(Int(String(v[0]))),UInt16(Int(String(v[1]))),Int(String(v[2]))!=0))
            print(_hex32(aat_resolve_chain_flags(default,Span(entries),Span(selectors))))
