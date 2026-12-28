from std.sys import argv
from rune_font.aat_morx_feature_decision import aat_morx_chain_feature_decision
from rune_font.aat_chain_flags import AatFeatureSelection

def hexv(ch: UInt8) -> UInt8:
    if ch >= UInt8(ord('0')) and ch <= UInt8(ord('9')): return ch - UInt8(ord('0'))
    if ch >= UInt8(ord('a')) and ch <= UInt8(ord('f')): return ch - UInt8(ord('a')) + 10
    return ch - UInt8(ord('A')) + 10

def hex32(s: String) -> UInt32:
    var out=UInt32(0)
    for ch in s.as_bytes(): out=(out<<4)|UInt32(hexv(ch))
    return out

def main() raises:
    with open(argv()[1], "r") as input_file:
        for line in input_file.read().split("\n"):
            if line.byte_length()==0: continue
            var p=String(line).split("|")
            var hex=String(p[0]);var chain=List[UInt8]()
            for i in range(0,hex.byte_length(),2):chain.append((hexv(hex.as_bytes()[i])<<4)|hexv(hex.as_bytes()[i+1]))
            var selectors=List[AatFeatureSelection]()
            if String(p[1])!="-":
                for item in String(p[1]).split(";"):
                    var v=String(item).split(",")
                    selectors.append(AatFeatureSelection(UInt16(Int(String(v[0]))),UInt16(Int(String(v[1]))),String(v[2])=="1"))
            var result=aat_morx_chain_feature_decision(
                Span(chain),Span(selectors),hex32(String(p[2])),hex32(String(p[3])),
                String(p[4])=="1",String(p[5])=="1",
            )
            if not result: print("ERR")
            else: print(String(result.value().active_flags)+"|"+String(Int(result.value().subtable_eligible))+"|"+String(Int(result.value().reverse_glyphs)))
