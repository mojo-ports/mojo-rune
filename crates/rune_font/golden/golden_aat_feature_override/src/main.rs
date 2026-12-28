use rune_font::{aat::{Feat,collect_aat_selectors},Feature,Tag};
use std::io::{self,BufRead};
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?;let mut p=line.split('|');
        let tag=p.next().unwrap();let value:u32=p.next().unwrap().parse().unwrap();let hex=p.next().unwrap();
        let bytes:Vec<u8>=hex.as_bytes().chunks_exact(2).map(|b|u8::from_str_radix(std::str::from_utf8(b).unwrap(),16).unwrap()).collect();
        let feat=if bytes.is_empty(){None}else{Feat::parse(&bytes).ok()};
        let feature=Feature::new(Tag::new(tag.as_bytes().try_into().unwrap()),value);
        let mut out=Vec::new();
        collect_aat_selectors(&[feature],feat.as_ref(),&mut out).unwrap();
        if let Some(s)=out.first(){println!("{} {} {}",s.feature_type,s.selector,u8::from(s.is_exclusive))}else{println!("-")}
    }
    Ok(())
}
