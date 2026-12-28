use rune_font::{Tag, glyph_mask, tags};
use std::io::{self, BufWriter, Write};

include!(concat!(env!("HANGUL_LOOKUP_STAGE_ORACLE_DIR"), "/hangul_stage.rs"));

#[derive(Clone, Copy)]
struct LookupEntry {
    index: u16,
    value: u32,
    only_rtlm: bool,
    mask: u32,
    feat_mask: u64,
    stage: u8,
}

fn adapt(entry: LookupEntry, decision: Option<(u8, u32)>) -> Option<LookupEntry> {
    decision.map(|(stage, mask)| LookupEntry { mask, stage, ..entry })
}

fn print_entry(out: &mut impl Write, entry: Option<LookupEntry>) -> io::Result<()> {
    match entry {
        Some(entry) => writeln!(
            out,
            "{}:{}:{}:{}:{}:{}",
            entry.index,
            entry.value,
            u8::from(entry.only_rtlm),
            entry.mask,
            entry.feat_mask,
            entry.stage
        ),
        None => writeln!(out, "none"),
    }
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let cases = [
        (b"ccmp", false), (b"locl", false), (b"ljmo", false), (b"vjmo", false),
        (b"tjmo", false), (b"rlig", false), (b"rclt", false), (b"liga", false),
        (b"clig", false), (b"calt", false), (b"kern", true), (b"mark", true),
        (b"mkmk", true), (b"xxxx", false),
    ];
    for (raw, gpos) in cases {
        let tag = Tag::new(*raw);
        let entry = LookupEntry { index: 7, value: 3, only_rtlm: true, mask: 99, feat_mask: 0x1234, stage: 9 };
        let decision = if gpos { gpos_feature_stage(tag) } else { gsub_feature_stage(tag) };
        print_entry(&mut out, adapt(entry, decision))?;
    }
    let _ = glyph_mask::CALT;
    let _ = tags::CALT;
    Ok(())
}
