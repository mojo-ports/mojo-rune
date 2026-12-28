use std::io::{self,BufRead};
fn u16_at(data:&[u8],o:usize)->Option<u16>{Some(u16::from_be_bytes(data.get(o..o.checked_add(2)?)?.try_into().ok()?))}
fn u32_at(data:&[u8],o:usize)->Option<u32>{Some(u32::from_be_bytes(data.get(o..o.checked_add(4)?)?.try_into().ok()?))}
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?;let mut p=line.split('|');
        let hex=p.next().unwrap();let index:usize=p.next().unwrap().parse().unwrap();
        let data:Vec<u8>=hex.as_bytes().chunks_exact(2).map(|b|u8::from_str_radix(std::str::from_utf8(b).unwrap(),16).unwrap()).collect();
        let base=index.checked_mul(12);
        let record=base.and_then(|b|{
            Some((u16_at(&data,b)?,u16_at(&data,b+2)?,u32_at(&data,b+4)?,u32_at(&data,b+8)?))
        });
        if let Some((ft,setting,en,dis))=record{println!("{} {} {} {}",ft,setting,en,dis)}else{println!("-")}
    }
    Ok(())
}
