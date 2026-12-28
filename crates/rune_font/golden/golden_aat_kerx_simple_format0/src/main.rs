use std::cmp::Ordering;
use std::io::{self, BufRead};
#[derive(Clone, Copy)] struct GlyphId(u16);
struct GlyphInfo { gid: GlyphId, cluster: u32, x_advance: f32, y_offset: f32 }
fn u32_at(d: &[u8], o: usize) -> Option<u32> { Some(u32::from_be_bytes(d.get(o..o.checked_add(4)?)?.try_into().ok()?)) }
fn i16_at(d: &[u8], o: usize) -> Option<i16> { Some(i16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?)) }
fn slice_at(d: &[u8], o: usize, n: usize) -> Option<&[u8]> { d.get(o..o.checked_add(n)?) }
include!(concat!(env!("KERX_SIMPLE_ORACLE_DIR"), "/lookup_format_0.rs"));
include!(concat!(env!("KERX_SIMPLE_ORACLE_DIR"), "/apply_simple.rs"));
fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?; let mut p = line.split('|');
        let hex = p.next().unwrap(); let cross = p.next().unwrap() == "1";
        let parse_u32 = |s: &str| -> Vec<u32> { s.split(',').filter(|v| !v.is_empty()).map(|v| v.parse().unwrap()).collect() };
        let parse_i32 = |s: &str| -> Vec<i32> { s.split(',').filter(|v| !v.is_empty()).map(|v| v.parse().unwrap()).collect() };
        let enabled = parse_u32(p.next().unwrap()); let ids: Vec<u16> = p.next().unwrap().split(',').filter(|v| !v.is_empty()).map(|v| v.parse().unwrap()).collect();
        let clusters = parse_u32(p.next().unwrap()); let adv = parse_i32(p.next().unwrap()); let y = parse_i32(p.next().unwrap());
        let body: Vec<u8> = hex.as_bytes().chunks_exact(2).map(|b| u8::from_str_radix(std::str::from_utf8(b).unwrap(), 16).unwrap()).collect();
        let mut glyphs: Vec<GlyphInfo> = (0..ids.len()).map(|i| GlyphInfo { gid: GlyphId(ids[i]), cluster: clusters[i], x_advance: adv[i] as f32, y_offset: y[i] as f32 }).collect();
        apply_simple(&mut glyphs, cross, &|c| enabled.contains(&c), |l, r| lookup_format_0(&body, l, r));
        let out = glyphs.iter().map(|g| format!("{}:{}", g.x_advance as i32, g.y_offset as i32)).collect::<Vec<_>>().join(",");
        println!("{out}");
    }
    Ok(())
}
