use std::cmp::Ordering;
use std::io::{self, BufRead};
#[derive(Clone, Copy)] struct GlyphId(u16);
struct GlyphInfo { gid: GlyphId, cluster: u32, x_advance: f32, x_offset: f32, y_offset: f32, attach_type: u8, attach_chain: i32 }
struct FontRef<'a>(std::marker::PhantomData<&'a ()>);
struct Ankr<'a> { lookup: &'a [u8], glyph_data: &'a [u8] }
struct GlyphScratch;
struct F2Dot14;
fn glyf_control_point(_: &FontRef<'_>, gid: GlyphId, point: u16, _: &[F2Dot14], _: &mut GlyphScratch) -> Option<(f32, f32)> {
    if point != 0 { return None; }
    match gid.0 { 1 => Some((10.0, 20.0)), 2 => Some((3.0, 5.0)), _ => None }
}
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
const MAX_EOT_DONT_ADVANCE: u8 = 8;
const F4_MARK: u16 = 0x8000;
const F4_DONT_ADVANCE: u16 = 0x4000;
const F4_ACTION_OFFSET_MASK: u32 = 0x00FF_FFFF;
const ATTACH_MARK: u8 = 2;
include!(concat!(env!("KERX_F4_APPLY_ORACLE_DIR"), "/stx_impl.rs"));
include!(concat!(env!("KERX_F4_APPLY_ORACLE_DIR"), "/lookup.rs"));
include!(concat!(env!("KERX_F4_APPLY_ORACLE_DIR"), "/advance.rs"));
include!(concat!(env!("KERX_F4_APPLY_ORACLE_DIR"), "/ankr_anchor.rs"));
include!(concat!(env!("KERX_F4_APPLY_ORACLE_DIR"), "/resolve_f4_anchors.rs"));
include!(concat!(env!("KERX_F4_APPLY_ORACLE_DIR"), "/apply_format_4.rs"));
fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?; let mut p = line.split('|');
        let hex = p.next().unwrap(); let ankr_hex = p.next().unwrap(); let mut budget: usize = p.next().unwrap().parse().unwrap();
        let body: Vec<u8> = hex.as_bytes().chunks_exact(2).map(|b| u8::from_str_radix(std::str::from_utf8(b).unwrap(), 16).unwrap()).collect();
        let ankr_data: Vec<u8> = ankr_hex.as_bytes().chunks_exact(2).map(|b| u8::from_str_radix(std::str::from_utf8(b).unwrap(), 16).unwrap()).collect();
        let mut glyphs = Vec::new();
        for row in p.next().unwrap().split(';').filter(|s| !s.is_empty()) {
            let v: Vec<i32> = row.split(',').map(|s| s.parse().unwrap()).collect();
            glyphs.push(GlyphInfo { gid: GlyphId(v[0] as u16), cluster: v[1] as u32, x_advance: v[2] as f32, x_offset: v[3] as f32, y_offset: v[4] as f32, attach_type: v[5] as u8, attach_chain: v[6] });
        }
        let font = FontRef(std::marker::PhantomData); let mut scratch = GlyphScratch;
        let ankr = if ankr_data.len() >= 12 {
            let lookup_off = u32_at(&ankr_data, 4).unwrap_or(usize::MAX as u32) as usize;
            let glyph_off = u32_at(&ankr_data, 8).unwrap_or(usize::MAX as u32) as usize;
            if lookup_off <= ankr_data.len() && glyph_off <= ankr_data.len() { Some(Ankr { lookup: &ankr_data[lookup_off..], glyph_data: &ankr_data[glyph_off..] }) } else { None }
        } else { None };
        apply_format_4(&body, &font, ankr.as_ref(), &[], &mut glyphs, &mut scratch, &mut budget);
        let out = glyphs.iter().map(|g| format!("{}:{}:{}:{}:{}:{}:{}",g.gid.0,g.cluster,g.x_advance as i32,g.x_offset as i32,g.y_offset as i32,g.attach_type,g.attach_chain)).collect::<Vec<_>>().join(";");
        println!("{budget}|{out}");
    }
    Ok(())
}
