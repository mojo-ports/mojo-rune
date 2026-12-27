use std::io::{self, BufRead};

fn u16_at(data: &[u8], offset: usize) -> Option<u16> {
    Some(u16::from_be_bytes(data.get(offset..offset.checked_add(2)?)?.try_into().ok()?))
}
fn u32_at(data: &[u8], offset: usize) -> Option<u32> {
    Some(u32::from_be_bytes(data.get(offset..offset.checked_add(4)?)?.try_into().ok()?))
}
fn tail_at(data: &[u8], offset: usize) -> Option<&[u8]> { data.get(offset..) }
fn slice_at(data: &[u8], offset: usize, len: usize) -> Option<&[u8]> {
    data.get(offset..offset.checked_add(len)?)
}
fn lookup_u16(data: &[u8], gid: u16) -> Option<u16> {
    if u16_at(data, 0)? != 0 { return None; }
    u16_at(data, 2usize.checked_add((gid as usize).checked_mul(2)?)?)
}
const MAX_CLASSES: u32 = 65_536;
const DELETED_GLYPH: u16 = 0xFFFF;
const CLASS_DEL: u16 = 2;
const CLASS_OOB: u16 = 1;

include!(concat!(env!("STX_ORACLE_DIR"), "/stx_header.rs"));

fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?;
        let mut parts = line.split('|');
        let hex = parts.next().unwrap();
        let entry_size: usize = parts.next().unwrap().parse().unwrap();
        let state_class = parts.next().unwrap();
        let (state, class) = state_class.split_once(',').unwrap();
        let state: u16 = state.parse().unwrap();
        let class: u16 = class.parse().unwrap();
        let data: Vec<u8> = hex.as_bytes().chunks_exact(2).map(|pair| {
            u8::from_str_radix(std::str::from_utf8(pair).unwrap(), 16).unwrap()
        }).collect();
        match StxHeader::parse(&data, entry_size) {
            Some(stx) => match stx.entry(state, class) {
                Some((new_state, flags, _)) => println!("ok {} {} {}", stx.class_of(0), new_state, flags),
                None => println!("ok {} -", stx.class_of(0)),
            },
            None => println!("invalid"),
        }
    }
    Ok(())
}
