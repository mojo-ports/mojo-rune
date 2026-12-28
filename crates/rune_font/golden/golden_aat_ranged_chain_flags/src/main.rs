use std::io::{self,BufRead};
#[derive(Clone,Copy)]struct FeatureSelector{feature_type:u16,selector:u16,is_exclusive:bool}
#[derive(Clone,Copy)]struct Feature{start:u32,end:u32,selector:FeatureSelector}
fn u16_at(d:&[u8],o:usize)->Option<u16>{Some(u16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?))}
fn u32_at(d:&[u8],o:usize)->Option<u32>{Some(u32::from_be_bytes(d.get(o..o.checked_add(4)?)?.try_into().ok()?))}
include!(concat!(env!("RANGED_FLAGS_ORACLE_DIR"),"/resolve_chain_flags.rs"));
fn resolve_cluster_chain_flags(mut flags:u32,entries:&[u8],features:&[Feature],cluster:u32)->u32{
    for f in features{
        if f.start<=cluster&&cluster<f.end{
            flags=resolve_chain_flags(flags,entries,std::slice::from_ref(&f.selector));
        }
    }
    flags
}
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?;let mut p=line.split('|');
        let default=u32::from_str_radix(p.next().unwrap(),16).unwrap();
        let entries:Vec<u8>=p.next().unwrap().split(',').filter(|s|!s.is_empty()).map(|s|s.parse().unwrap()).collect();
        let cluster:u32=p.next().unwrap().parse().unwrap();
        let features:Vec<Feature>=p.next().unwrap().split(';').filter(|s|!s.is_empty()).map(|r|{
            let v:Vec<&str>=r.split(',').collect();Feature{start:v[0].parse().unwrap(),end:v[1].parse().unwrap(),selector:FeatureSelector{feature_type:v[2].parse().unwrap(),selector:v[3].parse().unwrap(),is_exclusive:v[4]=="1"}}
        }).collect();
        println!("{:08x}",resolve_cluster_chain_flags(default,&entries,&features,cluster));
    }
    Ok(())
}
