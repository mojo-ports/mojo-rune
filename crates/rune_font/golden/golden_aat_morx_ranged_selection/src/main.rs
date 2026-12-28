use rune_font::{aat::{collect_aat_selectors,Feat,FeatureSelector},Feature,Tag};
use std::io::{self,BufRead};
fn u16_at(d:&[u8],o:usize)->Option<u16>{Some(u16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?))}
fn u32_at(d:&[u8],o:usize)->Option<u32>{Some(u32::from_be_bytes(d.get(o..o.checked_add(4)?)?.try_into().ok()?))}
include!(concat!(env!("MORX_RANGED_ORACLE_DIR"),"/resolve_chain_flags.rs"));
fn run(chain:&[u8],features:&[Feature],feat:Option<&Feat<'_>>,cluster:usize,rtl:bool)->Option<(u32,Vec<(u8,bool,bool)>)>{
    let default=u32_at(chain,0)?;let chain_len=u32_at(chain,4)? as usize;let fc=u32_at(chain,8)? as usize;let sc=u32_at(chain,12)? as usize;
    if chain_len<16||chain_len>chain.len()||sc>256{return None}
    let fend=16usize.checked_add(fc.checked_mul(12)?)?;if fend>chain_len{return None}
    let entries=&chain[16..fend];let mut active=default;
    for feature in features {
        if feature.start==0&&feature.end==usize::MAX || (feature.start<=cluster&&cluster<feature.end) {
            let global=Feature::new(feature.tag,feature.value);
            let mut selectors:Vec<FeatureSelector>=Vec::new();collect_aat_selectors(std::slice::from_ref(&global),feat,&mut selectors).ok()?;
            if !selectors.is_empty(){active=resolve_chain_flags(active,entries,&selectors);}
        }
    }
    let mut out=Vec::new();let mut off=fend;
    for _ in 0..sc {
        let len=u32_at(chain,off)? as usize;let cov=u32_at(chain,off+4)?;let flags=u32_at(chain,off+8)?;
        if len<12||off.checked_add(len)?>chain_len{return None}
        let vertical=cov&0x80000000!=0;let all=cov&0x20000000!=0;let descending=cov&0x40000000!=0;let logical=cov&0x10000000!=0;
        let reverse=if logical{descending}else{rtl!=descending};
        out.push(((cov&255)as u8,!(vertical&&!all)&&(flags&active)!=0,reverse));off+=len;
    }
    Some((active,out))
}
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){let line=line?;let mut p=line.split('|');
        let fh=p.next().unwrap();let fb=if fh=="-"{Vec::new()}else{fh.as_bytes().chunks_exact(2).map(|x|u8::from_str_radix(std::str::from_utf8(x).unwrap(),16).unwrap()).collect::<Vec<_>>()};let feat=Feat::parse(&fb).ok();
        let fs=p.next().unwrap();let features=fs.split(';').filter(|s|!s.is_empty()&&*s!="-").map(|row|{let parts=row.split('@').collect::<Vec<_>>();let(tag,val)=parts[0].split_once('=').unwrap();let range=parts[1].split(':').collect::<Vec<_>>();let start=range[0].parse::<usize>().unwrap();let end=if range[1]=="max"{usize::MAX}else{range[1].parse().unwrap()};Feature::with_range(Tag::new(tag.as_bytes().try_into().unwrap()),val.parse().unwrap(),start,end)}).collect::<Vec<_>>();
        let ch=p.next().unwrap().as_bytes().chunks_exact(2).map(|x|u8::from_str_radix(std::str::from_utf8(x).unwrap(),16).unwrap()).collect::<Vec<_>>();let cluster=p.next().unwrap().parse::<usize>().unwrap();let rtl=p.next().unwrap()=="1";
        match run(&ch,&features,feat.as_ref(),cluster,rtl){Some((a,rows))=>println!("{}|{}",a,rows.iter().map(|(t,e,r)|format!("{},{},{}",t,u8::from(*e),u8::from(*r))).collect::<Vec<_>>().join(";")),None=>println!("ERR")}
    }Ok(())
}
