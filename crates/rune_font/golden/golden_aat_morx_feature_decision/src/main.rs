use std::io::{self,BufRead};
#[derive(Clone,Copy)]struct FeatureSelector{feature_type:u16,selector:u16,is_exclusive:bool}
fn u16_at(d:&[u8],o:usize)->Option<u16>{Some(u16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?))}
fn u32_at(d:&[u8],o:usize)->Option<u32>{Some(u32::from_be_bytes(d.get(o..o.checked_add(4)?)?.try_into().ok()?))}
include!(concat!(env!("MORX_FEATURE_ORACLE_DIR"),"/resolve_chain_flags.rs"));
fn decision(chain:&[u8],sels:&[FeatureSelector],coverage:u32,sub_flags:u32,ranged:bool,is_rtl:bool)->Option<(u32,bool,bool)>{
    let default=u32_at(chain,0)?;let chain_len=u32_at(chain,4)? as usize;let feature_count=u32_at(chain,8)? as usize;
    if chain_len<16||chain_len>chain.len(){return None}
    let feature_len=feature_count.checked_mul(12)?;let end=16usize.checked_add(feature_len)?;
    if end>chain_len{return None}
    let entries=&chain[16..end];let flags=resolve_chain_flags(default,entries,sels);
    let vertical=coverage&0x80000000!=0;let all=coverage&0x20000000!=0;
    let descending=coverage&0x40000000!=0;let logical=coverage&0x10000000!=0;
    let reverse=if logical{descending}else{is_rtl!=descending};
    let eligible=!(vertical&&!all)&&(ranged||(sub_flags&flags)!=0);
    Some((flags,eligible,reverse))
}
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){let line=line?;let mut p=line.split('|');
        let raw=p.next().unwrap().as_bytes().chunks_exact(2).map(|x|u8::from_str_radix(std::str::from_utf8(x).unwrap(),16).unwrap()).collect::<Vec<_>>();
        let sels=p.next().unwrap().split(';').filter(|s|!s.is_empty()&&*s!="-").map(|s|{let v=s.split(',').collect::<Vec<_>>();FeatureSelector{feature_type:v[0].parse().unwrap(),selector:v[1].parse().unwrap(),is_exclusive:v[2]=="1"}}).collect::<Vec<_>>();
        let coverage=u32::from_str_radix(p.next().unwrap(),16).unwrap();let sub=u32::from_str_radix(p.next().unwrap(),16).unwrap();let ranged=p.next().unwrap()=="1";let rtl=p.next().unwrap()=="1";
        match decision(&raw,&sels,coverage,sub,ranged,rtl){Some((f,e,r))=>println!("{}|{}|{}",f,u8::from(e),u8::from(r)),None=>println!("ERR")}
    }Ok(())
}
