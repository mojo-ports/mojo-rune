use std::cmp::Ordering;
use std::io::{self, BufRead};

fn u16_at(data: &[u8], offset: usize) -> Option<u16> {
    Some(u16::from_be_bytes(data.get(offset..offset.checked_add(2)?)?.try_into().ok()?))
}
fn u32_at(data: &[u8], offset: usize) -> Option<u32> {
    Some(u32::from_be_bytes(data.get(offset..offset.checked_add(4)?)?.try_into().ok()?))
}
fn slice_at(data: &[u8], offset: usize, len: usize) -> Option<&[u8]> {
    data.get(offset..offset.checked_add(len)?)
}
const DELETED_GLYPH: u16 = 0xFFFF;

include!(concat!(env!("LOOKUP_ORACLE_DIR"), "/lookup.rs"));

fn class_of(data: &[u8], n_classes: u32, gid: u16) -> u16 {
    if gid == DELETED_GLYPH { return 2; }
    lookup_u16(data, gid).filter(|&c| (c as u32) < n_classes).unwrap_or(1)
}
fn next_class(data: &[u8], n_classes: u32, glyphs: &[u16], idx: usize, emit_eot: bool) -> Option<(bool,u16)> {
    if idx >= glyphs.len() {
        emit_eot.then_some((true, 0))
    } else {
        Some((false, class_of(data, n_classes, glyphs[idx])))
    }
}

fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?;
        let mut p = line.split('|');
        let hex = p.next().unwrap();
        let n_classes: u32 = p.next().unwrap().parse().unwrap();
        let gids: Vec<u16> = p.next().unwrap().split(',').filter(|s| !s.is_empty()).map(|s| s.parse().unwrap()).collect();
        let idx: usize = p.next().unwrap().parse().unwrap();
        let emit = p.next().unwrap() == "1";
        let data: Vec<u8> = hex.as_bytes().chunks_exact(2).map(|pair| u8::from_str_radix(std::str::from_utf8(pair).unwrap(),16).unwrap()).collect();
        match next_class(&data,n_classes,&gids,idx,emit) {
            Some((eot,class)) => println!("{} {}",u8::from(eot),class),
            None => println!("-"),
        }
    }
    Ok(())
}
