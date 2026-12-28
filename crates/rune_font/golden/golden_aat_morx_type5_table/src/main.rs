include!(concat!(env!("MORX5_TABLE_ORACLE_DIR"), "/body.rs"));

fn u16_at(d:&[u8],o:usize)->Option<u16>{be16(d,o)}
fn u32_at(d:&[u8],o:usize)->Option<u32>{be32(d,o)}

fn supported_body(body:&[u8])->bool {
    body.len()>=20&&u32_at(body,0).is_some_and(|n|n>0&&n<=65536)
        &&[4,8,12,16].iter().all(|o|u32_at(body,*o).is_some_and(|v|v as usize<=body.len()))
}

fn apply_table(data:&[u8],glyphs:&mut Vec<Glyph>,max_len:usize,budget:&mut u32)->(bool,bool) {
    if data.len()<8{return(false,false)}
    let version=u16_at(data,0).unwrap_or(0);
    if version!=2&&version!=3{return(false,false)}
    let chains=u32_at(data,4).unwrap_or(0).min(64);if chains==0{return(false,false)}
    let(mut chain_off,mut active_count)=(8usize,0usize);let mut chosen=None;
    for _ in 0..chains {
        let(Some(default),Some(cl),Some(fc),Some(sc))=(u32_at(data,chain_off),u32_at(data,chain_off+4),u32_at(data,chain_off+8),u32_at(data,chain_off+12))else{return(false,false)};
        let cl=cl as usize;if cl<16||chain_off.checked_add(cl).is_none_or(|e|e>data.len()){return(false,false)}
        if fc!=0||sc>256{return(false,false)}
        let chain=&data[chain_off..chain_off+cl];let mut sub_off=16usize;
        for _ in 0..sc {
            let(Some(sl),Some(cov),Some(flags))=(u32_at(chain,sub_off),u32_at(chain,sub_off+4),u32_at(chain,sub_off+8))else{return(false,false)};
            let sl=sl as usize;if sl<12||sub_off.checked_add(sl).is_none_or(|e|e>chain.len()){return(false,false)}
            let vertical=cov&0x80000000!=0;let all=cov&0x20000000!=0;
            if !(vertical&&!all)&&flags&default!=0 {
                let descending=cov&0x40000000!=0;let logical=cov&0x10000000!=0;let reverse=if logical{descending}else{descending};
                if cov&0xff!=5||reverse{return(false,false)}
                let body=&chain[sub_off+12..sub_off+sl];if !supported_body(body){return(false,false)}
                active_count+=1;if active_count>1{return(false,false)};chosen=Some(body);
            }
            sub_off+=sl;
        }
        chain_off+=cl;
    }
    if active_count!=1{return(false,false)}
    let failed=if glyphs.is_empty()||*budget==0{false}else{apply(chosen.unwrap(),glyphs,max_len,budget)};
    (true,failed)
}

fn main()->io::Result<()> {
    for line in io::stdin().lock().lines(){let line=line?;let mut p=line.split('|');
        let data=p.next().unwrap().as_bytes().chunks_exact(2).map(|x|u8::from_str_radix(std::str::from_utf8(x).unwrap(),16).unwrap()).collect::<Vec<_>>();
        let mut budget=p.next().unwrap().parse::<u32>().unwrap();let max_len=p.next().unwrap().parse::<usize>().unwrap();let txt=p.next().unwrap();
        let ids=txt.split(',').filter(|s|!s.is_empty()&&*s!="-").map(|s|s.parse::<u16>().unwrap()).collect::<Vec<_>>();
        let mut glyphs=ids.into_iter().enumerate().map(|(i,gid)|Glyph{gid,cluster:i as u32,..Glyph::default()}).collect::<Vec<_>>();
        let(ok,failed)=apply_table(&data,&mut glyphs,max_len,&mut budget);
        println!("{}|{}|{}|{}|{}|{}",u8::from(ok),u8::from(failed),budget,
            glyphs.iter().map(|g|g.gid.to_string()).collect::<Vec<_>>().join(","),
            glyphs.iter().map(|g|g.cluster.to_string()).collect::<Vec<_>>().join(","),
            glyphs.iter().map(|g|u8::from(g.substituted).to_string()).collect::<Vec<_>>().join(","));
    }Ok(())
}
