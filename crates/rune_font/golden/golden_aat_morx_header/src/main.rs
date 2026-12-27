use rune_font::aat::Morx;
use std::io::{self,BufRead};
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let hex=line?;
        let bytes:Vec<u8>=hex.as_bytes().chunks_exact(2).map(|b|u8::from_str_radix(std::str::from_utf8(b).unwrap(),16).unwrap()).collect();
        match Morx::parse(&bytes){
            Ok(m)=>println!("ok {} {}",m.version(),m.chain_count()),
            Err(rune_font::FontError::UnsupportedFormat)=>println!("unsupported"),
            Err(_)=>println!("invalid"),
        }
    }
    Ok(())
}
