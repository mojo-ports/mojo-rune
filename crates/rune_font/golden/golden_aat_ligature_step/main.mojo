from std.sys import argv

from rune_font.aat_ligature_step import aat_ligature_step


def _hex_byte(text:String)->UInt8:
    var value:UInt8=0
    for i in range(text.byte_length()):
        var c=text.as_bytes()[i]
        var d=UInt8(c-UInt8(ord('0'))) if c<=UInt8(ord('9')) else UInt8(c-UInt8(ord('a'))+10)
        value=(value<<4)|d
    return value


def main() raises:
    with open(argv()[1],"r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length()==0:continue
            var p=String(line).split("|")
            var actions=List[UInt8]()
            if p[0].byte_length()!=0:
                for item in String(p[0]).split(","):actions.append(_hex_byte(String(item)))
            var idx=Int(String(p[1]));var gid=UInt16(Int(String(p[2])))
            var components=List[UInt8]()
            if p[3].byte_length()!=0:
                for item in String(p[3]).split(","):components.append(UInt8(Int(String(item))))
            var ligatures=List[UInt8]()
            if p[4].byte_length()!=0:
                for item in String(p[4]).split(","):ligatures.append(UInt8(Int(String(item))))
            var current=UInt32(Int(String(p[5])))
            var result=aat_ligature_step(Span(actions),idx,gid,Span(components),Span(ligatures),current)
            if result:
                var r=result.value()
                print(String(r.ligature_index)+" "+String(Int(r.has_ligature_glyph))+" "+String(r.ligature_glyph)+" "+String(Int(r.is_last))+" "+String(Int(r.is_store)))
            else:print("-")
