use std::io::{self,BufRead};
const COV_VERTICAL:u32=0x8000_0000;
const COV_DESCENDING:u32=0x4000_0000;
const COV_ALL_DIRECTIONS:u32=0x2000_0000;
const COV_LOGICAL:u32=0x1000_0000;
const COV_TYPE_MASK:u32=0x0000_00ff;
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?;let mut p=line.split('|');
        let coverage=u32::from_str_radix(p.next().unwrap(),16).unwrap();
        let is_rtl=p.next().unwrap()=="1";
        let vertical=(coverage&COV_VERTICAL)!=0;
        let all_directions=(coverage&COV_ALL_DIRECTIONS)!=0;
        let descending=(coverage&COV_DESCENDING)!=0;
        let logical=(coverage&COV_LOGICAL)!=0;
        let reverse=if logical{descending}else{is_rtl!=descending};
        println!("{} {} {} {}",coverage&COV_TYPE_MASK,u8::from(vertical),u8::from(vertical&&!all_directions),u8::from(reverse));
    }
    Ok(())
}
