use std::io::{self, BufRead};

#[derive(Clone,Default)]
struct Glyph { gid:u16, cluster:u32, codepoint:u32, mask:u32, feat_mask:u64, substituted:bool }
fn be16(d:&[u8],o:usize)->Option<u16>{Some(u16::from_be_bytes(d.get(o..o+2)?.try_into().ok()?))}
fn be32(d:&[u8],o:usize)->Option<u32>{Some(u32::from_be_bytes(d.get(o..o+4)?.try_into().ok()?))}
fn lookup8(d:&[u8],gid:u16)->Option<u16>{if be16(d,0)?!=8{return None}let first=be16(d,2)?;let count=be16(d,4)?;let i=gid.checked_sub(first)?;if i>=count{return None}be16(d,6+usize::from(i)*2)}
fn class_of(d:&[u8],n:u32,gid:u16)->u16{if gid==0xffff{return 2}lookup8(d,gid).filter(|v|u32::from(*v)<n).unwrap_or(1)}

fn insert(glyphs:&mut Vec<Glyph>,at:usize,template_idx:usize,actions:&[u8],action_idx:u16,count:usize,max_len:usize)->Result<bool,()> {
    let Some(byte_off)=usize::from(action_idx).checked_mul(2) else{return Ok(false)};
    let Some(byte_len)=count.checked_mul(2) else{return Ok(false)};
    let Some(end)=byte_off.checked_add(byte_len) else{return Ok(false)};
    let Some(raw)=actions.get(byte_off..end) else{return Ok(false)};
    let Some(new_len)=glyphs.len().checked_add(count) else{return Err(())};
    if new_len>max_len{return Err(())}
    let src=&glyphs[template_idx];
    let template=Glyph{cluster:src.cluster,codepoint:src.codepoint,mask:src.mask,feat_mask:src.feat_mask,substituted:true,..Glyph::default()};
    for i in 0..count {let gid=be16(raw,i*2).unwrap_or(0);let mut g=template.clone();g.gid=gid;glyphs.insert(at+i,g);}
    Ok(true)
}

// Mirrors upstream `apply_insertion` and `insert_glyphs` over a format-8 class fixture.
fn apply(body:&[u8],glyphs:&mut Vec<Glyph>,max_len:usize,budget:&mut u32)->bool {
    if body.len()<20||glyphs.is_empty()||*budget==0{return false}
    let Some(n)=be32(body,0).filter(|v|*v>0&&*v<=65536) else{return false};
    let Some(class_off)=be32(body,4).map(|v|v as usize).filter(|v|*v<=body.len()) else{return false};
    let Some(state_off)=be32(body,8).map(|v|v as usize).filter(|v|*v<=body.len()) else{return false};
    let Some(entry_off)=be32(body,12).map(|v|v as usize).filter(|v|*v<=body.len()) else{return false};
    let Some(actions_off)=be32(body,16).map(|v|v as usize).filter(|v|*v<=body.len()) else{return false};
    let actions=&body[actions_off..];let mut state=0u16;let mut idx=0usize;let mut mark=None;let mut eot_steps=0u8;
    while *budget>0 {
        *budget-=1;let eot=idx>=glyphs.len();let class=if eot{0}else{class_of(&body[class_off..],n,glyphs[idx].gid)};
        let Some(cell)=state_off.checked_add((usize::from(state)*n as usize+usize::from(class))*2) else{break};
        let Some(entry_index)=be16(body,cell).map(usize::from) else{break};let Some(off)=entry_off.checked_add(entry_index*8) else{break};
        let (Some(ns),Some(flags),Some(curr),Some(mark_idx))=(be16(body,off),be16(body,off+2),be16(body,off+4),be16(body,off+6)) else{break};
        let mut post_mark=0usize;let mark_count=usize::from(flags&31);
        if mark_idx!=0xffff&&mark_count>0 {if let Some(m)=mark.filter(|m|*m<glyphs.len()){
            let before=flags&0x0400!=0;let at=if before{m}else{m+1};
            match insert(glyphs,at,m,actions,mark_idx,mark_count,max_len){Ok(true)=>{if at<=idx{idx+=mark_count}else if at==idx+1{post_mark=mark_count}if before{mark=Some(m+mark_count)}},Ok(false)=>{},Err(())=>return true}
        }}
        if flags&0x8000!=0&&!eot&&idx<glyphs.len(){mark=Some(idx)}
        let curr_count=usize::from((flags>>5)&31);
        if curr!=0xffff&&curr_count>0&&!eot&&idx<glyphs.len(){
            let before=flags&0x0800!=0;let at=if before{idx}else{idx+1};
            match insert(glyphs,at,idx,actions,curr,curr_count,max_len){Ok(true)=>{if let Some(m)=mark{if at<=m{mark=Some(m+curr_count)}}if flags&0x4000==0{idx+=curr_count}else if !before{idx+=1}},Ok(false)=>{},Err(())=>return true}
        }
        if !eot&&flags&0x4000==0{idx+=post_mark}
        let dont=flags&0x4000!=0;
        if eot{if !dont||ns==state||eot_steps>=8{break}eot_steps+=1}else if !dont{idx+=1}
        state=ns;
    }
    glyphs.retain(|g|g.gid!=0xffff);false
}

fn main()->io::Result<()> {
    for line in io::stdin().lock().lines(){let line=line?;let mut p=line.split('|');
        let body=p.next().unwrap().as_bytes().chunks_exact(2).map(|x|u8::from_str_radix(std::str::from_utf8(x).unwrap(),16).unwrap()).collect::<Vec<_>>();
        let mut budget=p.next().unwrap().parse::<u32>().unwrap();let cap=p.next().unwrap().parse::<usize>().unwrap();let txt=p.next().unwrap();
        let ids=txt.split(',').filter(|s|!s.is_empty()&&*s!="-").map(|s|s.parse::<u16>().unwrap()).collect::<Vec<_>>();
        let mut glyphs=ids.into_iter().enumerate().map(|(i,gid)|Glyph{gid,cluster:i as u32,..Glyph::default()}).collect::<Vec<_>>();
        let failed=apply(&body,&mut glyphs,cap,&mut budget);
        println!("{}|{}|{}|{}|{}",u8::from(failed),budget,
            glyphs.iter().map(|g|g.gid.to_string()).collect::<Vec<_>>().join(","),
            glyphs.iter().map(|g|g.cluster.to_string()).collect::<Vec<_>>().join(","),
            glyphs.iter().map(|g|u8::from(g.substituted).to_string()).collect::<Vec<_>>().join(","));
    }Ok(())
}
