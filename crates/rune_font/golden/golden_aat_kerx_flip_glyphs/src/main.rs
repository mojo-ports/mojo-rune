use std::io::{self, BufRead};
#[derive(Clone, Copy)] struct GlyphInfo { gid: u16, attach_chain: i32 }
include!(concat!(env!("KERX_FLIP_ORACLE_DIR"), "/flip_glyphs.rs"));
fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?; let mut parts = line.split('|');
        let ids: Vec<u16> = parts.next().unwrap().split(',').filter(|s| !s.is_empty()).map(|s| s.parse().unwrap()).collect();
        let chains: Vec<i32> = parts.next().unwrap().split(',').filter(|s| !s.is_empty()).map(|s| s.parse().unwrap()).collect();
        let mut glyphs: Vec<GlyphInfo> = ids.into_iter().zip(chains).map(|(gid, attach_chain)| GlyphInfo { gid, attach_chain }).collect();
        flip_glyphs(&mut glyphs);
        let out = glyphs.iter().map(|g| format!("{}:{}", g.gid, g.attach_chain)).collect::<Vec<_>>().join(",");
        println!("{out}");
    }
    Ok(())
}
