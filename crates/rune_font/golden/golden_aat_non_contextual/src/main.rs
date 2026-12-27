use std::cmp::Ordering;
use std::io::{self,BufRead};

#[derive(Clone,Copy,Default)] struct GlyphId(u16);
#[derive(Clone,Copy,Default)] struct GlyphInfo { gid:GlyphId, substituted:bool }
const DELETED_GLYPH:u16=0xFFFF;
fn u16_at(data:&[u8],off:usize)->Option<u16>{Some(u16::from_be_bytes(data.get(off..off.checked_add(2)?)?.try_into().ok()?))}
fn slice_at(data:&[u8],off:usize,len:usize)->Option<&[u8]>{data.get(off..off.checked_add(len)?)}
include!(concat!(env!("NONCTX_ORACLE_DIR"),"/lookup.rs"));
include!(concat!(env!("NONCTX_ORACLE_DIR"),"/non_contextual.rs"));

fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?; let mut p=line.split('|');
        let glyphs:Vec<u16>=p.next().unwrap().split(',').filter(|s|!s.is_empty()).map(|s|s.parse().unwrap()).collect();
        let lookup_hex=p.next().unwrap();
        let lookup:Vec<u8>=lookup_hex.as_bytes().chunks_exact(2).map(|b|u8::from_str_radix(std::str::from_utf8(b).unwrap(),16).unwrap()).collect();
        let mut budget:usize=p.next().unwrap().parse().unwrap();
        let mut gs:Vec<GlyphInfo>=glyphs.into_iter().map(|gid|GlyphInfo{gid:GlyphId(gid),..GlyphInfo::default()}).collect();
        let mut deleted=false;
        apply_non_contextual(&lookup,&mut gs,&mut deleted,&mut budget);
        println!("{} {} {}",budget,u8::from(deleted),gs.iter().map(|g|g.gid.0.to_string()).collect::<Vec<_>>().join(","));
    }
    Ok(())
}
