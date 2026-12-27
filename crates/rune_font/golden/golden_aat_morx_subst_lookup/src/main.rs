use std::cmp::Ordering;
use std::io::{self,BufRead};
fn u16_at(data:&[u8],o:usize)->Option<u16>{Some(u16::from_be_bytes(data.get(o..o.checked_add(2)?)?.try_into().ok()?))}
fn u32_at(data:&[u8],o:usize)->Option<u32>{Some(u32::from_be_bytes(data.get(o..o.checked_add(4)?)?.try_into().ok()?))}
fn slice_at(data:&[u8],o:usize,n:usize)->Option<&[u8]>{data.get(o..o.checked_add(n)?)}
fn tail_at(data:&[u8],o:usize)->Option<&[u8]>{data.get(o..)}
const DELETED_GLYPH:u16=0xFFFF;
include!(concat!(env!("SUBST_ORACLE_DIR"),"/lookup.rs"));
include!(concat!(env!("SUBST_ORACLE_DIR"),"/lookup_subst_table.rs"));

fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?; let mut p=line.split('|');
        let hex=p.next().unwrap(); let ti:u16=p.next().unwrap().parse().unwrap(); let gid:u16=p.next().unwrap().parse().unwrap();
        let data:Vec<u8>=hex.as_bytes().chunks_exact(2).map(|b|u8::from_str_radix(std::str::from_utf8(b).unwrap(),16).unwrap()).collect();
        match lookup_subst_table(&data,ti,gid){Some(v)=>println!("{}",v),None=>println!("-")}
    }
    Ok(())
}
