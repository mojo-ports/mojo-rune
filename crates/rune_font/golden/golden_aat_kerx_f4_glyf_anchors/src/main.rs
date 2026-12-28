use std::io::{self, BufRead};
#[derive(Clone, Copy)] struct GlyphId(u16);
struct FontRef<'a>(std::marker::PhantomData<&'a ()>);
struct Ankr<'a>(std::marker::PhantomData<&'a ()>);
impl Ankr<'_> { fn anchor(&self, _: GlyphId, _: u16) -> Option<(i16, i16)> { None } }
struct F2Dot14;
struct GlyphScratch { mark_gid: u16, curr_gid: u16, mark: Vec<(f32, f32)>, curr: Vec<(f32, f32)> }
fn u16_at(d: &[u8], o: usize) -> Option<u16> { Some(u16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?)) }
fn i16_at(d: &[u8], o: usize) -> Option<i16> { Some(i16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?)) }
fn glyf_control_point(_: &FontRef<'_>, gid: GlyphId, index: u16, _: &[F2Dot14], scratch: &mut GlyphScratch) -> Option<(f32, f32)> {
    if gid.0 == scratch.mark_gid { scratch.mark.get(index as usize).copied() } else if gid.0 == scratch.curr_gid { scratch.curr.get(index as usize).copied() } else { None }
}
include!(concat!(env!("KERX_F4_GLYF_ORACLE_DIR"), "/resolve_f4_anchors.rs"));
fn parse_points(s: &str) -> Vec<(f32, f32)> { s.split(';').filter(|p| !p.is_empty()).map(|p| { let mut q = p.split(','); (q.next().unwrap().parse().unwrap(), q.next().unwrap().parse().unwrap()) }).collect() }
fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?; let mut p = line.split('|'); let hex = p.next().unwrap(); let idx: usize = p.next().unwrap().parse().unwrap();
        let mark_gid: u16 = p.next().unwrap().parse().unwrap(); let curr_gid: u16 = p.next().unwrap().parse().unwrap();
        let mark = parse_points(p.next().unwrap()); let curr = parse_points(p.next().unwrap());
        let actions: Vec<u8> = hex.as_bytes().chunks_exact(2).map(|b| u8::from_str_radix(std::str::from_utf8(b).unwrap(), 16).unwrap()).collect();
        let font = FontRef(std::marker::PhantomData); let mut scratch = GlyphScratch { mark_gid, curr_gid, mark, curr };
        match resolve_f4_anchors(0, &actions, idx, &font, None, &[], GlyphId(mark_gid), GlyphId(curr_gid), &mut scratch) {
            Some(((mx, my), (cx, cy))) => println!("{}:{}:{}:{}", mx as i32, my as i32, cx as i32, cy as i32),
            None => println!("-"),
        }
    }
    Ok(())
}
