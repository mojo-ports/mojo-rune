use std::cmp::Ordering;
use std::io::{self, BufRead};
#[derive(Clone, Copy)] struct GlyphId(u16);
struct GlyphInfo { gid: GlyphId, cluster: u32, x_advance: f32, x_offset: f32, y_offset: f32, attach_type: u8, attach_chain: i32 }
fn u16_at(d: &[u8], o: usize) -> Option<u16> { Some(u16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?)) }
fn u32_at(d: &[u8], o: usize) -> Option<u32> { Some(u32::from_be_bytes(d.get(o..o.checked_add(4)?)?.try_into().ok()?)) }
fn i16_at(d: &[u8], o: usize) -> Option<i16> { Some(i16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?)) }
fn slice_at(d: &[u8], o: usize, n: usize) -> Option<&[u8]> { d.get(o..o.checked_add(n)?) }
fn tail_at(d: &[u8], o: usize) -> Option<&[u8]> { d.get(o..) }
const DELETED_GLYPH: u16 = 0xFFFF;
const STATE_SOT: u16 = 0;
const CLASS_EOT: u16 = 0;
const CLASS_OOB: u16 = 1;
const CLASS_DEL: u16 = 2;
const MAX_CLASSES: u32 = 65_536;
const F1_PUSH: u16 = 0x8000;
const F1_DONT_ADVANCE: u16 = 0x4000;
const F1_RESET: u16 = 0x2000;
const F1_STACK_CAP: usize = 8;
const MAX_EOT_DONT_ADVANCE: u8 = 8;
const ATTACH_NONE: u8 = 0;
include!(concat!(env!("KERX_F1_APPLY_ORACLE_DIR"), "/stx_impl.rs"));
include!(concat!(env!("KERX_F1_APPLY_ORACLE_DIR"), "/lookup.rs"));
include!(concat!(env!("KERX_F1_APPLY_ORACLE_DIR"), "/advance.rs"));
include!(concat!(env!("KERX_F1_APPLY_ORACLE_DIR"), "/apply_format_1.rs"));
fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?; let mut p = line.split('|');
        let hex = p.next().unwrap(); let tuple_count: u32 = p.next().unwrap().parse().unwrap(); let cross = p.next().unwrap() == "1"; let mut budget: usize = p.next().unwrap().parse().unwrap();
        let enabled: Vec<u32> = p.next().unwrap().split(',').filter(|s| !s.is_empty()).map(|s| s.parse().unwrap()).collect();
        let body: Vec<u8> = hex.as_bytes().chunks_exact(2).map(|b| u8::from_str_radix(std::str::from_utf8(b).unwrap(), 16).unwrap()).collect();
        let mut glyphs = Vec::new();
        for row in p.next().unwrap().split(';').filter(|s| !s.is_empty()) {
            let v: Vec<i32> = row.split(',').map(|s| s.parse().unwrap()).collect();
            glyphs.push(GlyphInfo { gid: GlyphId(v[0] as u16), cluster: v[1] as u32, x_advance: v[2] as f32, x_offset: v[3] as f32, y_offset: v[4] as f32, attach_type: v[5] as u8, attach_chain: v[6] });
        }
        apply_format_1(&body, tuple_count, cross, &|c| enabled.contains(&c), &mut glyphs, &mut budget);
        let out = glyphs.iter().map(|g| format!("{}:{}:{}:{}:{}:{}:{}", g.gid.0, g.cluster, g.x_advance as i32, g.x_offset as i32, g.y_offset as i32, g.attach_type, g.attach_chain)).collect::<Vec<_>>().join(";");
        println!("{budget}|{out}");
    }
    Ok(())
}
