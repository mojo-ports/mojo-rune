use std::io::{self, BufRead};

#[derive(Clone, Copy, Default)]
struct GlyphInfo { gid: u16, substituted: bool }
fn be16(d: &[u8], o: usize) -> Option<u16> { Some(u16::from_be_bytes(d.get(o..o + 2)?.try_into().ok()?)) }
fn be32(d: &[u8], o: usize) -> Option<u32> { Some(u32::from_be_bytes(d.get(o..o + 4)?.try_into().ok()?)) }
fn lookup8(d: &[u8], gid: u16) -> Option<u16> {
    if be16(d, 0)? != 8 { return None; }
    let first = be16(d, 2)?;
    let count = be16(d, 4)?;
    let index = gid.checked_sub(first)?;
    if index >= count { return None; }
    be16(d, 6 + usize::from(index) * 2)
}
fn class_of(d: &[u8], classes: u32, gid: u16) -> u16 {
    if gid == 0xffff { return 2; }
    lookup8(d, gid).filter(|c| u32::from(*c) < classes).unwrap_or(1)
}
fn body_valid(b: &[u8]) -> bool {
    b.len() >= 28 && be32(b, 0).is_some_and(|n| n > 0 && n <= 65536)
        && [4,8,12,16,20,24].iter().all(|o| be32(b,*o).is_some_and(|v|v as usize<=b.len()))
}

fn ligature_actions(start: u16, body: &[u8], mut stack: Vec<usize>, glyphs: &mut [GlyphInfo]) -> Vec<usize> {
    let actions_off=be32(body,16).unwrap() as usize;
    let comp_off=be32(body,20).unwrap() as usize;
    let lig_off=be32(body,24).unwrap() as usize;
    let mut cursor=stack.len(); let mut action_idx=usize::from(start); let mut lig_idx=0u32;
    let mut pending:Vec<usize>=Vec::new(); let mut stored:Vec<usize>=Vec::new();
    for _ in 0..64 {
        if cursor==0 { stack.clear(); break; }
        cursor-=1; let pos=stack[cursor]; if pos>=glyphs.len(){break;}
        let Some(action)=be32(body,actions_off.checked_add(action_idx.checked_mul(4).unwrap_or(usize::MAX)).unwrap_or(usize::MAX)) else {break;};
        action_idx=action_idx.saturating_add(1);
        let offset=((action<<2) as i32)>>2;
        let comp_idx=i64::from(glyphs[pos].gid)+i64::from(offset);
        if comp_idx<0 {break;}
        let Some(comp)=usize::try_from(comp_idx).ok().and_then(|i|i.checked_mul(2)).and_then(|o|be16(body,comp_off+o)) else {break;};
        let Some(next)=lig_idx.checked_add(u32::from(comp)) else {break;}; lig_idx=next;
        let last=action&0x80000000!=0; let store=action&0x40000000!=0;
        if last||store {
            let Some(gid)=usize::try_from(lig_idx).ok().and_then(|i|i.checked_mul(2)).and_then(|o|be16(body,lig_off+o)) else {break;};
            glyphs[pos].gid=gid; glyphs[pos].substituted=true;
            let (mut lo,mut hi)=(pos,pos);
            for &dp in &pending { glyphs[dp].gid=0xffff; lo=lo.min(dp); hi=hi.max(dp); }
            pending.clear();
            if lo<hi { let min_cluster=glyphs[lo..=hi].iter().map(|g|g.gid).min().unwrap_or(0); let _=min_cluster; }
            if stored.len()<16 {stored.push(pos);}
            stack.truncate(cursor);
        } else if pending.len()<16 {pending.push(pos);}
        if last {break;}
    }
    for &pos in stored.iter().rev() {if stack.len()<16 {stack.push(pos);}}
    stack
}

// Mirrors upstream `apply_ligature` and `run_ligature_actions` for the synthetic format-8 table.
fn apply(body: &[u8], glyphs: &mut Vec<GlyphInfo>, budget: &mut u32) {
    if !body_valid(body) { return; }
    let n=be32(body,0).unwrap(); let class_off=be32(body,4).unwrap() as usize;
    let state_off=be32(body,8).unwrap() as usize; let entry_off=be32(body,12).unwrap() as usize;
    let mut state=0u16; let mut index=0usize; let mut stack=Vec::new(); let mut eot_steps=0u8;
    while *budget>0 {
        *budget-=1; let eot=index>=glyphs.len();
        let class=if eot {0} else {class_of(&body[class_off..],n,glyphs[index].gid)};
        let Some(cell)=state_off.checked_add((usize::from(state)*n as usize+usize::from(class))*2) else {break;};
        let Some(ei)=be16(body,cell).map(usize::from) else {break;};
        let Some(off)=entry_off.checked_add(ei*6) else {break;};
        let (Some(ns),Some(flags),Some(payload))=(be16(body,off),be16(body,off+2),be16(body,off+4)) else {break;};
        if flags&0x8000!=0&&!eot {
            if stack.last().copied()!=Some(index) {
                if stack.len()==16 {stack.remove(0);}
                stack.push(index);
            }
        }
        if flags&0x2000!=0 {stack=ligature_actions(payload,body,stack,glyphs);}
        let dont=flags&0x4000!=0;
        if eot {if !dont||ns==state||eot_steps>=8 {break;}eot_steps+=1;} else if !dont {index+=1;}
        state=ns;
    }
}

fn main()->io::Result<()> {
    for line in io::stdin().lock().lines(){
        let line=line?;let mut p=line.split('|');
        let d=p.next().unwrap().as_bytes().chunks_exact(2).map(|x|u8::from_str_radix(std::str::from_utf8(x).unwrap(),16).unwrap()).collect::<Vec<_>>();
        let initial:u32=p.next().unwrap().parse().unwrap();let id_text=p.next().unwrap();
        let ids=id_text.split(',').filter(|s|!s.is_empty()&&*s!="-").map(|s|s.parse::<u16>().unwrap()).collect::<Vec<_>>();
        let mut glyphs=ids.into_iter().map(|gid|GlyphInfo{gid,substituted:false}).collect::<Vec<_>>();let mut budget=initial;let mut supported=false;
        if !glyphs.is_empty()&&budget>0&&d.len()>=8&&be16(&d,0)==Some(2)&&be32(&d,4)==Some(1){
            let clen=be32(&d,12).unwrap_or(0)as usize;
            if clen>=28&&8+clen<=d.len(){let c=&d[8..8+clen];let def=be32(c,0).unwrap_or(0);
                if be32(c,8)==Some(0)&&be32(c,12)==Some(1){let sl=be32(c,16).unwrap_or(0)as usize;let cov=be32(c,20).unwrap_or(0);let fl=be32(c,24).unwrap_or(0);
                    let skip=cov&0x80000000!=0&&cov&0x20000000==0;
                    if sl>=40&&16+sl<=c.len()&&cov&0xff==2&&!skip&&cov&0x40000000==0&&fl&def!=0&&body_valid(&c[28..16+sl]){supported=true;apply(&c[28..16+sl],&mut glyphs,&mut budget);}
                }
            }
        }
        glyphs.retain(|g|g.gid!=0xffff);
        println!("{}|{}|{}|{}",u8::from(supported),budget,glyphs.iter().map(|g|g.gid.to_string()).collect::<Vec<_>>().join(","),glyphs.iter().map(|g|u8::from(g.substituted).to_string()).collect::<Vec<_>>().join(","));
    }
    Ok(())
}
