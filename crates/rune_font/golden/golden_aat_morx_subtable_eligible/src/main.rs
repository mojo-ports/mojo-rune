use std::io::{self,BufRead};
const COV_VERTICAL:u32=0x8000_0000;
const COV_ALL_DIRECTIONS:u32=0x2000_0000;
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?;let mut p=line.split('|');
        let coverage=u32::from_str_radix(p.next().unwrap(),16).unwrap();
        let sub=u32::from_str_radix(p.next().unwrap(),16).unwrap();
        let active=u32::from_str_radix(p.next().unwrap(),16).unwrap();
        let ranged=p.next().unwrap()=="1";
        let vertical=(coverage&COV_VERTICAL)!=0;
        let all_directions=(coverage&COV_ALL_DIRECTIONS)!=0;
        let eligible=!(vertical&&!all_directions)&&(ranged||(sub&active)!=0);
        println!("{}",u8::from(eligible));
    }
    Ok(())
}
