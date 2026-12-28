use std::cmp::Ordering;
use std::io::{self, BufRead};
#[derive(Clone, Copy)] struct GlyphId(u16);
fn u16_at(d: &[u8], o: usize) -> Option<u16> { Some(u16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?)) }
fn u32_at(d: &[u8], o: usize) -> Option<u32> { Some(u32::from_be_bytes(d.get(o..o.checked_add(4)?)?.try_into().ok()?)) }
fn i16_at(d: &[u8], o: usize) -> Option<i16> { Some(i16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?)) }
fn i32_at(d: &[u8], o: usize) -> Option<i32> { Some(i32::from_be_bytes(d.get(o..o.checked_add(4)?)?.try_into().ok()?)) }
fn slice_at(d: &[u8], o: usize, n: usize) -> Option<&[u8]> { d.get(o..o.checked_add(n)?) }
fn tail_at(d: &[u8], o: usize) -> Option<&[u8]> { d.get(o..) }
const DELETED_GLYPH: u16 = 0xFFFF;
const SUBTABLE_HEADER_LEN: usize = 12;
const F6_VALUES_ARE_LONG: u32 = 1;
include!(concat!(env!("KERX6_ORACLE_DIR"), "/lookup.rs"));
include!(concat!(env!("KERX6_ORACLE_DIR"), "/lookup_format_6.rs"));
fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?; let mut p = line.split('|');
        let hex = p.next().unwrap(); let tuples: u32 = p.next().unwrap().parse().unwrap();
        let left: u16 = p.next().unwrap().parse().unwrap(); let right: u16 = p.next().unwrap().parse().unwrap();
        let sub: Vec<u8> = hex.as_bytes().chunks_exact(2).map(|b| u8::from_str_radix(std::str::from_utf8(b).unwrap(), 16).unwrap()).collect();
        match lookup_format_6(&sub, tuples, GlyphId(left), GlyphId(right)) { Some(v) => println!("{v}"), None => println!("-") }
    }
    Ok(())
}
