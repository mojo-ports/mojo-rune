use std::cmp::Ordering;
use std::io::{self, BufRead};
#[derive(Clone, Copy)] struct GlyphId(u16);
struct Ankr<'a> { lookup: &'a [u8], glyph_data: &'a [u8] }
#[derive(Clone, Copy)] enum FontError { InvalidTable(u32), UnsupportedFormat }
const TAG_ANKR: u32 = 0x616e_6b72;
fn u16_at(d: &[u8], o: usize) -> Option<u16> { Some(u16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?)) }
fn u32_at(d: &[u8], o: usize) -> Option<u32> { Some(u32::from_be_bytes(d.get(o..o.checked_add(4)?)?.try_into().ok()?)) }
fn i16_at(d: &[u8], o: usize) -> Option<i16> { Some(i16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?)) }
fn slice_at(d: &[u8], o: usize, n: usize) -> Option<&[u8]> { d.get(o..o.checked_add(n)?) }
fn tail_at(d: &[u8], o: usize) -> Option<&[u8]> { d.get(o..) }
const DELETED_GLYPH: u16 = 0xFFFF;
include!(concat!(env!("ANKR_TABLE_ORACLE_DIR"), "/lookup.rs"));
include!(concat!(env!("ANKR_TABLE_ORACLE_DIR"), "/ankr_impl.rs"));
fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?; let mut p = line.split('|'); let hex = p.next().unwrap(); let gid: u16 = p.next().unwrap().parse().unwrap(); let point: u16 = p.next().unwrap().parse().unwrap();
        let data: Vec<u8> = hex.as_bytes().chunks_exact(2).map(|b| u8::from_str_radix(std::str::from_utf8(b).unwrap(), 16).unwrap()).collect();
        match Ankr::parse(&data).ok().and_then(|a| a.anchor(GlyphId(gid), point)) { Some((x,y)) => println!("{x}:{y}"), None => println!("-") }
    }
    Ok(())
}
