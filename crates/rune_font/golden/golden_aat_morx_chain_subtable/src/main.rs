use std::io::{self,BufRead};
fn u32_at(d:&[u8],o:usize)->Option<u32>{Some(u32::from_be_bytes(d.get(o..o.checked_add(4)?)?.try_into().ok()?))}
fn slice_at(d:&[u8],o:usize,n:usize)->Option<&[u8]>{d.get(o..o.checked_add(n)?)}
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?;let mut p=line.split('|');
        let hex=p.next().unwrap();let target:usize=p.next().unwrap().parse().unwrap();
        let d:Vec<u8>=hex.as_bytes().chunks_exact(2).map(|b|u8::from_str_radix(std::str::from_utf8(b).unwrap(),16).unwrap()).collect();
        let result=(||{
            let chain_len=u32_at(&d,4)? as usize;
            let n_features=u32_at(&d,8)? as usize;
            let n_subtables=u32_at(&d,12)?;
            if chain_len<16||chain_len>d.len()||target>=n_subtables as usize{return None;}
            let feature_bytes=n_features.checked_mul(12)?;
            let mut off=16usize.checked_add(feature_bytes)?;
            slice_at(&d,0,chain_len)?;
            if off>chain_len{return None;}
            for i in 0..=target{
                let len=u32_at(&d,off)? as usize;
                let coverage=u32_at(&d,off+4)?;
                let flags=u32_at(&d,off+8)?;
                if len<12||off.checked_add(len)?>chain_len||slice_at(&d,off,len).is_none(){return None;}
                if i==target{return Some((off,len,coverage,flags));}
                off=off.checked_add(len)?;
            }
            None
        })();
        if let Some((o,l,c,f))=result{println!("{} {} {} {}",o,l,c,f)}else{println!("-")}
    }
    Ok(())
}
