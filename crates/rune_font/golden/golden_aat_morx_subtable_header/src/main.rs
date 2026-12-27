use std::io::{self,BufRead};
fn u32_at(data:&[u8],o:usize)->Option<u32>{Some(u32::from_be_bytes(data.get(o..o.checked_add(4)?)?.try_into().ok()?))}
fn slice_at(data:&[u8],o:usize,n:usize)->Option<&[u8]>{data.get(o..o.checked_add(n)?)}
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?;let mut p=line.split('|');
        let hex=p.next().unwrap();let offset:usize=p.next().unwrap().parse().unwrap();
        let data:Vec<u8>=hex.as_bytes().chunks_exact(2).map(|b|u8::from_str_radix(std::str::from_utf8(b).unwrap(),16).unwrap()).collect();
        let header=(||{
            let len=u32_at(&data,offset)? as usize;
            let coverage=u32_at(&data,offset+4)?;
            let flags=u32_at(&data,offset+8)?;
            if len<12{return None;}
            slice_at(&data,offset,len)?;
            Some((len,coverage,flags))
        })();
        if let Some((len,cov,flags))=header{println!("{} {} {}",len,cov,flags)}else{println!("-")}
    }
    Ok(())
}
