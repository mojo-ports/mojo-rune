use std::io::{self, BufRead, BufWriter, Write};

include!(concat!(env!("USE_ORACLE_DIR"), "/use_stage.rs"));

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
        let tag = Tag(line.as_bytes().try_into().unwrap());
        write!(
            out,
            "{} {} ",
            u8::from(is_use_script(tag)),
            u8::from(has_arabic_joining(tag))
        )?;
        write_stage(&mut out, gsub_feature_stage(tag, false))?;
        write_stage(&mut out, gsub_feature_stage(tag, true))?;
        write_stage(&mut out, gpos_feature_stage(tag))?;
        writeln!(out, ".")?;
    }
    Ok(())
}
