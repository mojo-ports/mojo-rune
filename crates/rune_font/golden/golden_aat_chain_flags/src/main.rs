use std::io::{self,BufRead};
#[derive(Clone,Copy)] struct FeatureSelector { feature_type:u16,selector:u16,is_exclusive:bool }
fn u16_at(data:&[u8],o:usize)->Option<u16>{Some(u16::from_be_bytes(data.get(o..o.checked_add(2)?)?.try_into().ok()?))}
fn u32_at(data:&[u8],o:usize)->Option<u32>{Some(u32::from_be_bytes(data.get(o..o.checked_add(4)?)?.try_into().ok()?))}
include!(concat!(env!("CHAIN_FLAGS_ORACLE_DIR"),"/resolve_chain_flags.rs"));
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?; let mut p=line.split('|');
        let default=u32::from_str_radix(p.next().unwrap(),16).unwrap();
        let entries:Vec<u8>=p.next().unwrap().split(',').filter(|s|!s.is_empty()).map(|s|s.parse().unwrap()).collect();
        let selectors:Vec<FeatureSelector>=p.next().unwrap().split(';').filter(|s|!s.is_empty()).map(|row|{
            let v:Vec<&str>=row.split(',').collect();
            FeatureSelector{feature_type:v[0].parse().unwrap(),selector:v[1].parse().unwrap(),is_exclusive:v[2]=="1"}
        }).collect();
        println!("{:08x}",resolve_chain_flags(default,&entries,&selectors));
    }
    Ok(())
}
