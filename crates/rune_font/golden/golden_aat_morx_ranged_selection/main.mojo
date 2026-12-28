from std.sys import argv
from rune_font.be import Tag
from rune_font.shape_ranged import Feature
from rune_font.aat_morx_ranged_selection import aat_morx_select_chain_for_cluster

def hexv(ch: UInt8) -> UInt8:
    if ch >= UInt8(ord('0')) and ch <= UInt8(ord('9')): return ch - UInt8(ord('0'))
    if ch >= UInt8(ord('a')) and ch <= UInt8(ord('f')): return ch - UInt8(ord('a')) + 10
    return ch - UInt8(ord('A')) + 10

def tag4(s: String) -> Tag:
    var value=UInt32(0)
    for i in range(4):value=(value<<8)|(UInt32(s.as_bytes()[i]) if i<s.byte_length() else UInt32(32))
    return Tag.from_u32(value)

def main() raises:
    with open(argv()[1],"r") as input_file:
        for line in input_file.read().split("\n"):
            if line.byte_length()==0:continue
            var p=String(line).split("|");var feat_hex=String(p[0]);var feat=List[UInt8]()
            if feat_hex!="-":
                for i in range(0,feat_hex.byte_length(),2):feat.append((hexv(feat_hex.as_bytes()[i])<<4)|hexv(feat_hex.as_bytes()[i+1]))
            var features=List[Feature]()
            if String(p[1])!="-":
                for row in String(p[1]).split(";"):
                    var pair=String(row).split("@");var setting=String(pair[0]).split("=");var range=String(pair[1]).split(":")
                    var end=0x7FFFFFFFFFFFFFFF if String(range[1])=="max" else Int(String(range[1]))
                    features.append(Feature.with_range(tag4(String(setting[0])),UInt32(Int(String(setting[1]))),Int(String(range[0])),end))
            var chain_hex=String(p[2]);var chain=List[UInt8]()
            for i in range(0,chain_hex.byte_length(),2):chain.append((hexv(chain_hex.as_bytes()[i])<<4)|hexv(chain_hex.as_bytes()[i+1]))
            var result=aat_morx_select_chain_for_cluster(Span(chain),Span(features),Span(feat),UInt32(Int(String(p[3]))),String(p[4])=="1")
            if not result:print("ERR")
            else:
                var out=String(String(result.value().active_flags)+"|")
                for i in range(len(result.value().subtables)):
                    if i>0:out+=";"
                    var sub=result.value().subtables[i]
                    out+=String(sub.subtable_type)+","+String(Int(sub.eligible))+","+String(Int(sub.reverse_glyphs))
                print(out)
