use std::io::{self, BufWriter, Write};

include!(concat!(env!("MYANMAR_CATEGORY_ORACLE_DIR"), "/myanmar_category.rs"));

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    for start in (0..0x110000).step_by(256) {
        for cp in start..start + 256 {
            if let Some(ch) = char::from_u32(cp) {
                write!(out, "{:02x}", categorize(ch) as u8)?;
            }
        }
        writeln!(out)?;
    }
    Ok(())
}
