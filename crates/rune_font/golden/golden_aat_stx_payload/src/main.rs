use std::io::{self, BufRead};

fn u16_at(data: &[u8], offset: usize) -> Option<u16> {
    Some(u16::from_be_bytes(data.get(offset..offset.checked_add(2)?)?.try_into().ok()?))
}
fn u32_at(data: &[u8], offset: usize) -> Option<u32> {
    Some(u32::from_be_bytes(data.get(offset..offset.checked_add(4)?)?.try_into().ok()?))
}
fn tail_at(data: &[u8], offset: usize) -> Option<&[u8]> { data.get(offset..) }
fn slice_at(data: &[u8], offset: usize, len: usize) -> Option<&[u8]> { data.get(offset..offset.checked_add(len)?) }
fn lookup_u16(_: &[u8], _: u16) -> Option<u16> { None }
const MAX_CLASSES:u32=65_536;
const DELETED_GLYPH:u16=0xFFFF;
const CLASS_DEL:u16=2;
const CLASS_OOB:u16=1;
include!(concat!(env!("STX_PAYLOAD_ORACLE_DIR"), "/stx_header.rs"));

fn main()->io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line=line?;
        let mut p=line.split('|');
        let hex=p.next().unwrap();
        let size:usize=p.next().unwrap().parse().unwrap();
        let pair=p.next().unwrap();
        let (state,class)=pair.split_once(',').unwrap();
        let state:u16=state.parse().unwrap();
        let class:u16=class.parse().unwrap();
        let data:Vec<u8>=hex.as_bytes().chunks_exact(2).map(|b|u8::from_str_radix(std::str::from_utf8(b).unwrap(),16).unwrap()).collect();
        if let Some(stx)=StxHeader::parse(&data,size) {
            if let Some((next,flags,payload))=stx.entry(state,class) {
                print!("{} {} ",next,flags);
                for byte in payload { print!("{:02x}",byte); }
                println!();
            } else { println!("-"); }
        } else { println!("invalid"); }
    }
    Ok(())
}
