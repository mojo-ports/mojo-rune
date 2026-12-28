from std.sys import argv
from std.memory import bitcast
from rune_font.aat_morx_order import aat_morx_begin_subtable_order, aat_morx_restore_subtable_order
from rune_font.otl import GlyphInfo

def hexv(ch: UInt8) -> UInt8:
    if ch >= UInt8(ord('0')) and ch <= UInt8(ord('9')): return ch - UInt8(ord('0'))
    if ch >= UInt8(ord('a')) and ch <= UInt8(ord('f')): return ch - UInt8(ord('a')) + 10
    return ch - UInt8(ord('A')) + 10

def main() raises:
    with open(argv()[1],"r") as input_file:
        for line in input_file.read().split("\n"):
            if line.byte_length()==0:continue
            var p=String(line).split("|");var coverage=UInt32(0)
            for ch in String(p[0]).as_bytes():coverage=(coverage<<4)|UInt32(hexv(ch))
            var is_rtl=String(p[1])=="1";var glyphs=List[GlyphInfo]()
            if String(p[2])!="-":
                var index=0
                for item in String(p[2]).split(","):
                    var g=GlyphInfo(UInt16(Int(String(item))),UInt32(100+index))
                    g.codepoint=UInt32(200+index);g.mask=UInt32(300+index);g.feat_mask=UInt64(400+index)
                    g.x_advance=Float32(1+index);g.y_advance=Float32(2+index);g.x_offset=Float32(3+index);g.y_offset=Float32(4+index)
                    g.lig_id=UInt16(10+index);g.lig_comp=UInt8(20+index);g.lig_num_comps=UInt8(30+index)
                    g.syllable=UInt8(40+index);g.indic_cat=UInt8(50+index);g.indic_pos=UInt8(60+index)
                    g.allow_rtlm=index%2==0;g.substituted=False;g.hidden_ignorable=index%2==1
                    g.attach_type=UInt8(70+index);g.gdef_class=UInt8(80+index);g.attach_chain=Int32(90+index)
                    glyphs.append(g);index+=1
            var order=aat_morx_begin_subtable_order(glyphs,coverage,is_rtl)
            if order.direction_eligible and len(glyphs)>0:
                glyphs[0].gid+=100;glyphs[0].substituted=True
            aat_morx_restore_subtable_order(glyphs,order)
            var encoded=String()
            for i in range(len(glyphs)):
                if i>0:encoded+=";"
                var g=glyphs[i]
                encoded+=String(g.gid)+","+String(g.cluster)+","+String(g.codepoint)+","+String(g.mask)+","+String(g.feat_mask)
                encoded+=","+String(bitcast[DType.uint32](g.x_advance))+","+String(bitcast[DType.uint32](g.y_advance))
                encoded+=","+String(bitcast[DType.uint32](g.x_offset))+","+String(bitcast[DType.uint32](g.y_offset))
                encoded+=","+String(g.lig_id)+","+String(g.lig_comp)+","+String(g.lig_num_comps)+","+String(g.syllable)
                encoded+=","+String(g.indic_cat)+","+String(g.indic_pos)+","+String(Int(g.allow_rtlm))+","+String(Int(g.substituted))
                encoded+=","+String(Int(g.hidden_ignorable))+","+String(g.attach_type)+","+String(g.gdef_class)+","+String(g.attach_chain)
            print(String(Int(order.direction_eligible))+"|"+String(Int(order.direction_eligible and order.reversed))+"|"+encoded)
