use std::io::{self,BufRead};
fn slice_at(data:&[u8],offset:usize,len:usize)->Option<&[u8]>{data.get(offset..offset.checked_add(len)?)}
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?;let mut p=line.split('|');
        let chain_len:u32=p.next().unwrap().parse().unwrap();
        let feature_count:u32=p.next().unwrap().parse().unwrap();
        let chain=vec![0u8;(chain_len as usize).min(256)];
        let result=feature_count.checked_mul(12).and_then(|feature_bytes|{
            slice_at(&chain,16,feature_bytes as usize)?;
            let sub_off=16usize.checked_add(feature_bytes as usize)?;
            Some((16usize,feature_bytes,sub_off))
        });
        if let Some((off,len,sub))=result{println!("{} {} {}",off,len,sub)}else{println!("-")}
    }
    Ok(())
}
