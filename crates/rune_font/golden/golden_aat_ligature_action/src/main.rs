use std::io::{self,BufRead};

fn main()->io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line=line?;
        let mut p=line.split('|');
        let action_words:Vec<u32>=p.next().unwrap().split(',').filter(|s|!s.is_empty()).map(|s|u32::from_str_radix(s,16).unwrap()).collect();
        let action_index:usize=p.next().unwrap().parse().unwrap();
        let gid:u16=p.next().unwrap().parse().unwrap();
        let components:Vec<u16>=p.next().unwrap().split(',').filter(|s|!s.is_empty()).map(|s|s.parse().unwrap()).collect();
        if let Some(action)=action_words.get(action_index).copied() {
            let offset=((action<<2) as i32)>>2;
            let component_index=(gid as i64)+(offset as i64);
            if component_index>=0 {
                let byte_offset=(component_index as usize).checked_mul(2);
                if let Some(value)=byte_offset.and_then(|off|components.get(component_index as usize).copied().filter(|_|off+2<=components.len()*2)) {
                    println!("{} {} {}",value,u8::from(action&0x80000000!=0),u8::from(action&0x40000000!=0));
                    continue;
                }
            }
        }
        println!("-");
    }
    Ok(())
}
