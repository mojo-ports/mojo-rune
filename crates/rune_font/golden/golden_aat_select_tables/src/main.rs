use std::io::{self,BufRead};
include!(concat!(env!("AAT_SELECT_ORACLE_DIR"),"/select_aat_tables.rs"));
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?;let bits:u8=line.parse().unwrap();
        let (morx,kerx,gsub,gpos)=(bits&1!=0,bits&2!=0,bits&4!=0,bits&8!=0);
        let (m,k)=select_aat_tables(morx,kerx,gsub,gpos);
        println!("{} {}",u8::from(m),u8::from(k));
    }
    Ok(())
}
