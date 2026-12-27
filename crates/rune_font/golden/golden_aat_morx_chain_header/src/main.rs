use std::io::{self,BufRead};
fn u32_at(data:&[u8],o:usize)->Option<u32>{Some(u32::from_be_bytes(data.get(o..o.checked_add(4)?)?.try_into().ok()?))}
fn slice_at(data:&[u8],o:usize,n:usize)->Option<&[u8]>{data.get(o..o.checked_add(n)?)}
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?;let mut p=line.split('|');
        let hex=p.next().unwrap();
        let offset:usize=p.next().unwrap().parse().unwrap();
        let data:Vec<u8>=hex.as_bytes().chunks_exact(2).map(|b|u8::from_str_radix(std::str::from_utf8(b).unwrap(),16).unwrap()).collect();
        let header=(||{
            let default_flags=u32_at(&data,offset)?;
            let chain_len=u32_at(&data,offset+4)? as usize;
            let n_features=u32_at(&data,offset+8)?;
            let n_subtables=u32_at(&data,offset+12)?;
            if chain_len<16 {return None;}
            slice_at(&data,offset,chain_len)?;
            Some((default_flags,chain_len as u32,n_features,n_subtables))
        })();
        if let Some((flags,len,features,subtables))=header{println!("{} {} {} {}",flags,len,features,subtables)}else{println!("-")}
    }
    Ok(())
}
