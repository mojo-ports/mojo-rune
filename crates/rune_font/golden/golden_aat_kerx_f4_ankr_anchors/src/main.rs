use std::cmp::Ordering;
use std::io::{self, BufRead};
#[derive(Clone, Copy)] struct GlyphId(u16);
struct Ankr<'a> { lookup: &'a [u8], glyph_data: &'a [u8] }
struct FontRef<'a>(std::marker::PhantomData<&'a ()>);
struct F2Dot14;
struct GlyphScratch;
fn u16_at(d: &[u8], o: usize) -> Option<u16> { Some(u16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?)) }
fn u32_at(d: &[u8], o: usize) -> Option<u32> { Some(u32::from_be_bytes(d.get(o..o.checked_add(4)?)?.try_into().ok()?)) }
fn i16_at(d: &[u8], o: usize) -> Option<i16> { Some(i16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?)) }
fn slice_at(d: &[u8], o: usize, n: usize) -> Option<&[u8]> { d.get(o..o.checked_add(n)?) }
fn tail_at(d: &[u8], o: usize) -> Option<&[u8]> { d.get(o..) }
const DELETED_GLYPH: u16 = 0xFFFF;
fn glyf_control_point(_: &FontRef<'_>, _: GlyphId, _: u16, _: &[F2Dot14], _: &mut GlyphScratch) -> Option<(f32, f32)> { None }
include!(concat!(env!("KERX_F4_ANKR_ORACLE_DIR"), "/lookup.rs"));
include!(concat!(env!("KERX_F4_ANKR_ORACLE_DIR"), "/ankr_anchor.rs"));
include!(concat!(env!("KERX_F4_ANKR_ORACLE_DIR"), "/resolve_f4_anchors.rs"));
fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?; let mut p = line.split('|');
        let ankr_data: Vec<u8> = p.next().unwrap().as_bytes().chunks_exact(2).map(|b| u8::from_str_radix(std::str::from_utf8(b).unwrap(), 16).unwrap()).collect();
        let action_data: Vec<u8> = p.next().unwrap().as_bytes().chunks_exact(2).map(|b| u8::from_str_radix(std::str::from_utf8(b).unwrap(), 16).unwrap()).collect();
        let idx: usize = p.next().unwrap().parse().unwrap(); let mark: u16 = p.next().unwrap().parse().unwrap(); let curr: u16 = p.next().unwrap().parse().unwrap();
        let lookup_off = u32_at(&ankr_data, 4).unwrap_or(usize::MAX as u32) as usize;
        let glyph_off = u32_at(&ankr_data, 8).unwrap_or(usize::MAX as u32) as usize;
        let valid = ankr_data.len() >= 12 && u16_at(&ankr_data, 0) == Some(0) && lookup_off <= ankr_data.len() && glyph_off <= ankr_data.len();
        let ankr = if valid { Some(Ankr { lookup: &ankr_data[lookup_off..], glyph_data: &ankr_data[glyph_off..] }) } else { None };
        let font = FontRef(std::marker::PhantomData); let mut scratch = GlyphScratch;
        match resolve_f4_anchors(1, &action_data, idx, &font, ankr.as_ref(), &[], GlyphId(mark), GlyphId(curr), &mut scratch) {
            Some(((mx, my), (cx, cy))) => println!("{}:{}:{}:{}", mx as i32, my as i32, cx as i32, cy as i32),
            None => println!("-"),
        }
    }
    Ok(())
}
