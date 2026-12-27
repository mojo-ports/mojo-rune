use rune_font::{Tag, glyph_mask, tags};
use std::io::{self, BufRead, BufWriter, Write};

include!(concat!(env!("ARABIC_STAGE_ORACLE_DIR"), "/arabic_stage.rs"));

fn write_stage(out: &mut impl Write, stage: Option<(u8, u32)>) -> io::Result<()> {
    match stage {
        Some((stage, mask)) => write!(out, "{stage} {mask} "),
        None => write!(out, "- "),
    }
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    for line in io::stdin().lock().lines() {
        let line = line?;
        let tag = Tag::new(line.as_bytes().try_into().unwrap());
        for syriac in [false, true] {
            for rtl in [false, true] {
                write_stage(&mut out, gsub_feature_stage(tag, syriac, rtl))?;
            }
        }
        write_stage(&mut out, gpos_feature_stage(tag))?;
        writeln!(out, ".")?;
    }
    Ok(())
}
