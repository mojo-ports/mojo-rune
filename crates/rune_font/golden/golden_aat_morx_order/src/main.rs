use std::io::{self,BufRead};
#[derive(Clone)]
struct GlyphInfo {
    gid:u16,cluster:u32,codepoint:u32,mask:u32,feat_mask:u64,
    x_advance:f32,y_advance:f32,x_offset:f32,y_offset:f32,
    lig_id:u16,lig_comp:u8,lig_num_comps:u8,syllable:u8,indic_cat:u8,indic_pos:u8,
    allow_rtlm:bool,substituted:bool,hidden_ignorable:bool,attach_type:u8,gdef_class:u8,attach_chain:i32,
}
fn output(g:&[GlyphInfo])->String{g.iter().map(|x|format!("{},{},{},{},{},{},{},{},{},{},{},{},{},{},{},{},{},{},{},{},{}",x.gid,x.cluster,x.codepoint,x.mask,x.feat_mask,x.x_advance.to_bits(),x.y_advance.to_bits(),x.x_offset.to_bits(),x.y_offset.to_bits(),x.lig_id,x.lig_comp,x.lig_num_comps,x.syllable,x.indic_cat,x.indic_pos,u8::from(x.allow_rtlm),u8::from(x.substituted),u8::from(x.hidden_ignorable),x.attach_type,x.gdef_class,x.attach_chain)).collect::<Vec<_>>().join(";")}
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){let line=line?;let mut p=line.split('|');let coverage=u32::from_str_radix(p.next().unwrap(),16).unwrap();let rtl=p.next().unwrap()=="1";let text=p.next().unwrap();
        let gids=text.split(',').filter(|s|!s.is_empty()&&*s!="-").map(|s|s.parse::<u16>().unwrap()).collect::<Vec<_>>();
        let mut glyphs=gids.into_iter().enumerate().map(|(i,gid)|GlyphInfo{gid,cluster:100+i as u32,codepoint:200+i as u32,mask:300+i as u32,feat_mask:400+i as u64,x_advance:1.0+i as f32,y_advance:2.0+i as f32,x_offset:3.0+i as f32,y_offset:4.0+i as f32,lig_id:10+i as u16,lig_comp:20+i as u8,lig_num_comps:30+i as u8,syllable:40+i as u8,indic_cat:50+i as u8,indic_pos:60+i as u8,allow_rtlm:i%2==0,substituted:false,hidden_ignorable:i%2==1,attach_type:70+i as u8,gdef_class:80+i as u8,attach_chain:90+i as i32}).collect::<Vec<_>>();
        let vertical=coverage&0x80000000!=0;let all=coverage&0x20000000!=0;let descending=coverage&0x40000000!=0;let logical=coverage&0x10000000!=0;
        let reverse=if logical{descending}else{rtl!=descending};let should=!(vertical&&!all);
        if should&&reverse{glyphs.reverse()}
        if should&&!glyphs.is_empty(){glyphs[0].gid=glyphs[0].gid.wrapping_add(100);glyphs[0].substituted=true;}
        if should&&reverse{glyphs.reverse()}
        println!("{}|{}|{}",u8::from(should),u8::from(should&&reverse),output(&glyphs));
    }Ok(())
}
