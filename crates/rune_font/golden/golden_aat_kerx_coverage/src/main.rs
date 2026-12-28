use std::io::{self, BufRead};
const COV_VERTICAL: u32 = 0x8000_0000;
const COV_CROSS_STREAM: u32 = 0x4000_0000;
const COV_BACKWARDS: u32 = 0x1000_0000;
const COV_FORMAT_MASK: u32 = 0x0000_00FF;
fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?; let mut p = line.split('|'); let coverage = u32::from_str_radix(p.next().unwrap(), 16).unwrap(); let is_rtl = p.next().unwrap() == "1";
        let vertical = coverage & COV_VERTICAL != 0; let cross = coverage & COV_CROSS_STREAM != 0; let backwards = coverage & COV_BACKWARDS != 0;
        let reverse = is_rtl != backwards; let pair_ok = !vertical && !cross;
        println!("{}:{}:{}:{}:{}:{}", coverage & COV_FORMAT_MASK, u8::from(vertical), u8::from(cross), u8::from(backwards), u8::from(reverse), u8::from(pair_ok));
    }
    Ok(())
}
