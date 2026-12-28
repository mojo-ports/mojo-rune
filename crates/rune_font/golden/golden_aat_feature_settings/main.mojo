from std.sys import argv
from rune_font.be import Tag
from rune_font.otl import FeatureSetting
from rune_font.aat_chain_flags import AatFeatureSelection
from rune_font.aat_feature_settings import aat_feature_settings_to_aat_selectors

def hexv(ch: UInt8) -> UInt8:
    if ch >= UInt8(ord('0')) and ch <= UInt8(ord('9')): return ch - UInt8(ord('0'))
    if ch >= UInt8(ord('a')) and ch <= UInt8(ord('f')): return ch - UInt8(ord('a')) + 10
    return ch - UInt8(ord('A')) + 10

def tag4(s: String) -> Tag:
    var value=UInt32(0)
    for i in range(4):
        value=(value<<8)|(UInt32(s.as_bytes()[i]) if i<s.byte_length() else UInt32(32))
    return Tag.from_u32(value)

def main() raises:
    with open(argv()[1], "r") as input_file:
        for line in input_file.read().split("\n"):
            if line.byte_length()==0:continue
            var p=String(line).split("|");var feat_hex=String(p[0]);var feat_data=List[UInt8]()
            if feat_hex!="-":
                for i in range(0,feat_hex.byte_length(),2):feat_data.append((hexv(feat_hex.as_bytes()[i])<<4)|hexv(feat_hex.as_bytes()[i+1]))
            var features=List[FeatureSetting]()
            if String(p[1])!="-":
                for row in String(p[1]).split(","):
                    var pair=String(row).split("=")
                    features.append(FeatureSetting(tag4(String(pair[0])),UInt32(Int(String(pair[1])))))
            var selectors=aat_feature_settings_to_aat_selectors(Span(features),Span(feat_data))
            var out=String()
            for i in range(len(selectors)):
                if i>0:out+=";"
                out+=String(selectors[i].feature_type)+","+String(selectors[i].selector)+","+String(Int(selectors[i].is_exclusive))
            print(out if len(selectors)>0 else "-")
