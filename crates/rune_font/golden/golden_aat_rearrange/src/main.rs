use std::io::{self, BufRead};

#[derive(Clone, Copy, Default)]
struct GlyphInfo { gid: u16 }
fn merge_cluster_range(_: &mut [GlyphInfo], _: usize, _: usize) {}
const MAX_CONTEXT_LENGTH: usize = 64;
include!(concat!(env!("REARRANGE_ORACLE_DIR"), "/rearrange.rs"));

fn main()->io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line=line?;
        let mut p=line.split('|');
        let verb:usize=p.next().unwrap().parse().unwrap();
        let start:usize=p.next().unwrap().parse().unwrap();
        let end:usize=p.next().unwrap().parse().unwrap();
        let ids:Vec<u16>=p.next().unwrap().split(',').filter(|s|!s.is_empty()).map(|s|s.parse().unwrap()).collect();
        let mut glyphs:Vec<GlyphInfo>=ids.into_iter().map(|gid|GlyphInfo{gid}).collect();
        rearrange_span(&mut glyphs,start,end,verb);
        println!("{}",glyphs.iter().map(|g|g.gid.to_string()).collect::<Vec<_>>().join(","));
    }
    Ok(())
}
