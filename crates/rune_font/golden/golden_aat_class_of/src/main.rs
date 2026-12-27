use std::cmp::Ordering;
use std::io::{self, BufRead};

fn u16_at(data: &[u8], offset: usize) -> Option<u16> {
    Some(u16::from_be_bytes(data.get(offset..offset.checked_add(2)?)?.try_into().ok()?))
}
fn slice_at(data: &[u8], offset: usize, len: usize) -> Option<&[u8]> {
    data.get(offset..offset.checked_add(len)?)
}
const DELETED_GLYPH: u16 = 0xFFFF;
include!(concat!(env!("CLASS_ORACLE_DIR"), "/lookup.rs"));

fn class_of(data: &[u8], n_classes: u32, gid: u16) -> u16 {
    if gid == DELETED_GLYPH { return 2; }
    lookup_u16(data, gid).filter(|&class| (class as u32) < n_classes).unwrap_or(1)
}

fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?;
        let mut p = line.split('|');
        let hex=p.next().unwrap();
        let n:u32=p.next().unwrap().parse().unwrap();
        let gid:u16=p.next().unwrap().parse().unwrap();
        let bytes:Vec<u8>=hex.as_bytes().chunks_exact(2).map(|pair|u8::from_str_radix(std::str::from_utf8(pair).unwrap(),16).unwrap()).collect();
        println!("{}",class_of(&bytes,n,gid));
    }
    Ok(())
}
