use std::io::{self,BufRead};
const DELETED_GLYPH:u16=0xFFFF;
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?;let mut glyphs:Vec<u16>=line.split(',').filter(|s|!s.is_empty()).map(|s|s.parse().unwrap()).collect();
        glyphs.retain(|g|g!=&DELETED_GLYPH);
        println!("{}",glyphs.iter().map(|g|g.to_string()).collect::<Vec<_>>().join(","));
    }
    Ok(())
}
