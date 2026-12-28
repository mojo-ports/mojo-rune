use std::cmp::Ordering;
use std::io::{self, BufRead};
#[derive(Clone, Copy)] struct GlyphId(u16);
#[derive(Clone, Copy)] struct GlyphInfo { gid: GlyphId, substituted: bool }
const DELETED_GLYPH: u16 = 0xFFFF;
fn u16_at(d: &[u8], o: usize) -> Option<u16> { Some(u16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?)) }
fn u32_at(d: &[u8], o: usize) -> Option<u32> { Some(u32::from_be_bytes(d.get(o..o.checked_add(4)?)?.try_into().ok()?)) }
fn slice_at(d: &[u8], o: usize, n: usize) -> Option<&[u8]> { d.get(o..o.checked_add(n)?) }
fn tail_at(d: &[u8], o: usize) -> Option<&[u8]> { d.get(o..) }
include!(concat!(env!("MORX_TYPE4_ORACLE_DIR"), "/lookup_u16.rs"));
include!(concat!(env!("MORX_TYPE4_ORACLE_DIR"), "/apply_non_contextual.rs"));

fn apply_type4_table(data: &[u8], glyphs: &mut Vec<GlyphInfo>, budget: &mut usize) -> bool {
    if glyphs.is_empty() || *budget == 0 { return false; }
    let Some(count) = u32_at(data, 4) else { return false; };
    if u16_at(data, 0) != Some(2) || count == 0 || count > 64 { return false; }
    let mut off = 8usize;
    let mut saw_active = false;
    for _ in 0..count {
        let (Some(default_flags), Some(chain_len), Some(feature_count), Some(sub_count)) =
            (u32_at(data, off), u32_at(data, off + 4), u32_at(data, off + 8), u32_at(data, off + 12)) else { return false; };
        if chain_len < 16 || feature_count != 0 || sub_count > 256 { return false; }
        let Some(chain) = slice_at(data, off, chain_len as usize) else { return false; };
        let mut sub_off = 16usize;
        for _ in 0..sub_count {
            let (Some(len), Some(cov), Some(flags)) = (u32_at(chain, sub_off), u32_at(chain, sub_off + 4), u32_at(chain, sub_off + 8)) else { return false; };
            if len < 12 || sub_off + len as usize > chain.len() { return false; }
            if (cov & 0x8000_0000 != 0) && (cov & 0x2000_0000 == 0) { sub_off += len as usize; continue; }
            if flags & default_flags != 0 {
                if cov & 0xFF != 4 { return false; }
                saw_active = true;
            }
            sub_off += len as usize;
        }
        off += chain_len as usize;
    }
    if !saw_active { return false; }
    off = 8;
    for _ in 0..count {
        let default_flags = u32_at(data, off).unwrap();
        let chain_len = u32_at(data, off + 4).unwrap() as usize;
        let sub_count = u32_at(data, off + 12).unwrap();
        let chain = slice_at(data, off, chain_len).unwrap();
        let mut sub_off = 16usize;
        for _ in 0..sub_count {
            let len = u32_at(chain, sub_off).unwrap() as usize;
            let cov = u32_at(chain, sub_off + 4).unwrap();
            let flags = u32_at(chain, sub_off + 8).unwrap();
            if !((cov & 0x8000_0000 != 0) && (cov & 0x2000_0000 == 0)) && flags & default_flags != 0 {
                let mut deleted = false;
                apply_non_contextual(&chain[sub_off + 12..sub_off + len], glyphs, &mut deleted, budget);
            }
            sub_off += len;
        }
        off += chain_len;
    }
    glyphs.retain(|g| g.gid.0 != DELETED_GLYPH);
    true
}

fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?; let mut p = line.split('|'); let hex = p.next().unwrap();
        let mut budget: usize = p.next().unwrap().parse().unwrap();
        let data: Vec<u8> = hex.as_bytes().chunks_exact(2).map(|b| u8::from_str_radix(std::str::from_utf8(b).unwrap(), 16).unwrap()).collect();
        let mut glyphs: Vec<GlyphInfo> = p.next().unwrap().split(',').filter(|s| !s.is_empty() && *s != "-").map(|s| GlyphInfo { gid: GlyphId(s.parse().unwrap()), substituted: false }).collect();
        let supported = apply_type4_table(&data, &mut glyphs, &mut budget);
        println!("{}|{}|{}|{}", u8::from(supported), budget, glyphs.iter().map(|g| g.gid.0.to_string()).collect::<Vec<_>>().join(","), glyphs.iter().map(|g| u8::from(g.substituted).to_string()).collect::<Vec<_>>().join(","));
    }
    Ok(())
}
