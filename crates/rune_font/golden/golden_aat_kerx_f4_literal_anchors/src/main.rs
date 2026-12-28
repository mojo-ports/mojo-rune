use std::io::{self, BufRead};
#[derive(Clone, Copy)] struct GlyphId(u16);
struct FontRef<'a>(std::marker::PhantomData<&'a ()>);
struct Ankr<'a>(std::marker::PhantomData<&'a ()>);
impl Ankr<'_> { fn anchor(&self, _: GlyphId, _: u16) -> Option<(i16, i16)> { None } }
struct F2Dot14;
struct GlyphScratch;
fn u16_at(d: &[u8], o: usize) -> Option<u16> { Some(u16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?)) }
fn i16_at(d: &[u8], o: usize) -> Option<i16> { Some(i16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?)) }
fn glyf_control_point(_: &FontRef<'_>, _: GlyphId, _: u16, _: &[F2Dot14], _: &mut GlyphScratch) -> Option<(f32, f32)> { None }
include!(concat!(env!("KERX_F4_ORACLE_DIR"), "/resolve_f4_anchors.rs"));
fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?; let mut p = line.split('|'); let hex = p.next().unwrap(); let idx: usize = p.next().unwrap().parse().unwrap();
        let actions: Vec<u8> = hex.as_bytes().chunks_exact(2).map(|b| u8::from_str_radix(std::str::from_utf8(b).unwrap(), 16).unwrap()).collect();
        let font = FontRef(std::marker::PhantomData); let mut scratch = GlyphScratch;
        match resolve_f4_anchors(2, &actions, idx, &font, None, &[], GlyphId(0), GlyphId(1), &mut scratch) {
            Some(((mx, my), (cx, cy))) => println!("{}:{}:{}:{}", mx as i32, my as i32, cx as i32, cy as i32),
            None => println!("-"),
        }
    }
    Ok(())
}
