use std::io::{self, BufRead};

#[derive(Clone,Copy,Default)]
struct GlyphId(u16);
#[derive(Clone,Copy,Default)]
struct GlyphInfo { gid: GlyphId, cluster:u32, codepoint:char, mask:u32, feat_mask:u32, substituted:bool }
#[derive(Debug)]
enum FontError { ExpansionLimitExceeded }
const DELETED_GLYPH:u16=0xFFFF;
fn u16_at(data:&[u8], off:usize)->Option<u16> { Some(u16::from_be_bytes(data.get(off..off.checked_add(2)?)?.try_into().ok()?)) }
fn try_reserve(_: &mut Vec<GlyphInfo>, _: usize) -> Result<(),FontError> { Ok(()) }
include!(concat!(env!("INSERT_ORACLE_DIR"), "/insert_glyphs.rs"));

fn main()->io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line=line?;
        let mut p=line.split('|');
        let ids:Vec<u16>=p.next().unwrap().split(',').filter(|s|!s.is_empty()).map(|s|s.parse().unwrap()).collect();
        let at:usize=p.next().unwrap().parse().unwrap();
        let actions:Vec<u8>=p.next().unwrap().split(',').filter(|s|!s.is_empty()).map(|s|s.parse().unwrap()).collect();
        let action_idx:usize=p.next().unwrap().parse().unwrap();
        let count:usize=p.next().unwrap().parse().unwrap();
        let max_len:usize=p.next().unwrap().parse().unwrap();
        let mut glyphs:Vec<GlyphInfo>=ids.into_iter().map(|gid|GlyphInfo{gid:GlyphId(gid),..GlyphInfo::default()}).collect();
        let mut deleted=false;
        let status=match insert_glyphs(&mut glyphs,at,0,&actions,action_idx,count,max_len,&mut deleted) {
            Ok(true)=>1,Ok(false)=>0,Err(FontError::ExpansionLimitExceeded)=>2,
        };
        println!("{} {} {}",status,u8::from(deleted),glyphs.iter().map(|g|g.gid.0.to_string()).collect::<Vec<_>>().join(","));
    }
    Ok(())
}
