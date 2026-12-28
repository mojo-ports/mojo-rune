from std.sys import argv

from rune_font.aat_feature_override import aat_feature_selector_with_feat


def _hex_value(ch:UInt8)->UInt8:
    if ch>=UInt8(ord('0')) and ch<=UInt8(ord('9')):return ch-UInt8(ord('0'))
    if ch>=UInt8(ord('a')) and ch<=UInt8(ord('f')):return ch-UInt8(ord('a'))+10
    return ch-UInt8(ord('A'))+10


def main() raises:
    with open(argv()[1],"r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length()==0:continue
            var p=String(line).split("|")
            var tag=String(p[0]);var value=UInt32(Int(String(p[1])))
            var hex=String(p[2]);var feat=List[UInt8]()
            for i in range(0,hex.byte_length(),2):feat.append((_hex_value(hex.as_bytes()[i])<<4)|_hex_value(hex.as_bytes()[i+1]))
            var result=aat_feature_selector_with_feat(tag,value,Span(feat))
            if result:
                var s=result.value()
                print(String(s.feature_type)+" "+String(s.selector)+" "+String(Int(s.is_exclusive)))
            else:print("-")
