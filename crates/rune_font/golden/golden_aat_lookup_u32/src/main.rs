use std::cmp::Ordering;
use std::io::{self,BufRead};
const DELETED_GLYPH:u16=0xFFFF;
fn u16_at(d:&[u8],o:usize)->Option<u16>{Some(u16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?))}
fn u32_at(d:&[u8],o:usize)->Option<u32>{Some(u32::from_be_bytes(d.get(o..o.checked_add(4)?)?.try_into().ok()?))}
fn slice_at(d:&[u8],o:usize,n:usize)->Option<&[u8]>{d.get(o..o.checked_add(n)?)}
include!(concat!(env!("LOOKUP32_ORACLE_DIR"),"/lookup.rs"));
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?;let mut p=line.split('|');let hex=p.next().unwrap();let gid:u16=p.next().unwrap().parse().unwrap();
        let data:Vec<u8>=hex.as_bytes().chunks_exact(2).map(|b|u8::from_str_radix(std::str::from_utf8(b).unwrap(),16).unwrap()).collect();
        match lookup_u32(&data,gid){Some(v)=>println!("{}",v),None=>println!("-")}
    }
    Ok(())
}
