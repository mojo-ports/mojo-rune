use rune_font::{aat::{collect_aat_selectors,Feat,FeatureSelector},Feature,Tag};
use std::io::{self,BufRead};
fn u16_at(d:&[u8],o:usize)->Option<u16>{Some(u16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?))}
fn u32_at(d:&[u8],o:usize)->Option<u32>{Some(u32::from_be_bytes(d.get(o..o.checked_add(4)?)?.try_into().ok()?))}
include!(concat!(env!("MORX_CHAIN_SELECTION_ORACLE_DIR"),"/resolve_chain_flags.rs"));
fn run(chain:&[u8],features:&[Feature],feat:Option<&Feat<'_>>,ranged:bool,rtl:bool)->Option<(u32,Vec<(u8,bool,bool)>)>{
    let default=u32_at(chain,0)?;let chain_len=u32_at(chain,4)? as usize;let fc=u32_at(chain,8)? as usize;let sc=u32_at(chain,12)? as usize;
    if chain_len<16||chain_len>chain.len()||sc>256{return None}
    let feat_len=fc.checked_mul(12)?;let feat_end=16usize.checked_add(feat_len)?;if feat_end>chain_len{return None}
    let mut selectors:Vec<FeatureSelector>=Vec::new();collect_aat_selectors(features,feat,&mut selectors).ok()?;
    let active=resolve_chain_flags(default,&chain[16..feat_end],&selectors);
    let mut out=Vec::new();let mut off=feat_end;
    for _ in 0..sc{
        let len=u32_at(chain,off)? as usize;let cov=u32_at(chain,off+4)?;let flags=u32_at(chain,off+8)?;
        if len<12||off.checked_add(len)? > chain_len{return None}
        let vertical=cov&0x80000000!=0;let all=cov&0x20000000!=0;let descending=cov&0x40000000!=0;let logical=cov&0x10000000!=0;
        let reverse=if logical{descending}else{rtl!=descending};
        let eligible=!(vertical&&!all)&&(ranged||(flags&active)!=0);
        out.push(((cov&255)as u8,eligible,reverse));off+=len;
    }
    Some((active,out))
}
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){let line=line?;let mut p=line.split('|');
        let feathex=p.next().unwrap();let feat_data=if feathex=="-"{Vec::new()}else{feathex.as_bytes().chunks_exact(2).map(|x|u8::from_str_radix(std::str::from_utf8(x).unwrap(),16).unwrap()).collect::<Vec<_>>()};
        let feat=Feat::parse(&feat_data).ok();let feature_text=p.next().unwrap();
        let features=feature_text.split(',').filter(|s|!s.is_empty()&&*s!="-").map(|row|{let(a,b)=row.split_once('=').unwrap();Feature::new(Tag::new(a.as_bytes().try_into().unwrap()),b.parse().unwrap())}).collect::<Vec<_>>();
        let ch=p.next().unwrap().as_bytes().chunks_exact(2).map(|x|u8::from_str_radix(std::str::from_utf8(x).unwrap(),16).unwrap()).collect::<Vec<_>>();
        let ranged=p.next().unwrap()=="1";let rtl=p.next().unwrap()=="1";
        match run(&ch,&features,feat.as_ref(),ranged,rtl){Some((active,rows))=>println!("{}|{}",active,rows.iter().map(|(t,e,r)|format!("{},{},{}",t,u8::from(*e),u8::from(*r))).collect::<Vec<_>>().join(";")),None=>println!("ERR")}
    }Ok(())
}
