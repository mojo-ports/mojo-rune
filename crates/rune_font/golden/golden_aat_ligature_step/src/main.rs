use std::io::{self,BufRead};
fn u16_at(d:&[u8],o:usize)->Option<u16>{Some(u16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?))}
fn u32_at(d:&[u8],o:usize)->Option<u32>{Some(u32::from_be_bytes(d.get(o..o.checked_add(4)?)?.try_into().ok()?))}
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?;let mut p=line.split('|');
        let actions:Vec<u8>=p.next().unwrap().split(',').filter(|s|!s.is_empty()).map(|s|u8::from_str_radix(s,16).unwrap()).collect();
        let action_index:usize=p.next().unwrap().parse().unwrap();
        let gid:u16=p.next().unwrap().parse().unwrap();
        let components:Vec<u8>=p.next().unwrap().split(',').filter(|s|!s.is_empty()).map(|s|s.parse().unwrap()).collect();
        let ligatures:Vec<u8>=p.next().unwrap().split(',').filter(|s|!s.is_empty()).map(|s|s.parse().unwrap()).collect();
        let current:u32=p.next().unwrap().parse().unwrap();
        let result=(||{
            let action=u32_at(&actions,action_index.checked_mul(4)?)?;
            let offset=((action<<2) as i32)>>2;
            let comp_idx=(gid as i64)+(offset as i64);
            if comp_idx<0{return None;}
            let comp_val=u16_at(&components,(comp_idx as usize).checked_mul(2)?)? as u32;
            let next=current.checked_add(comp_val)?;
            let is_last=action&0x80000000!=0;
            let is_store=action&0x40000000!=0;
            let lig=if is_last||is_store{Some(u16_at(&ligatures,(next as usize).checked_mul(2)?)?)}else{None};
            Some((next,lig,is_last,is_store))
        })();
        if let Some((next,lig,last,store))=result{println!("{} {} {} {} {}",next,u8::from(lig.is_some()),lig.unwrap_or(0),u8::from(last),u8::from(store))}else{println!("-")}
    }
    Ok(())
}
