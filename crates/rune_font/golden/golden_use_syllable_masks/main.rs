use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy)]
struct GlyphInfo {
    syllable: u8,
    indic_cat: u8,
    mask: u32,
    substituted: bool,
}

include!(concat!(
    env!("USE_SYLLABLE_MASKS_ORACLE_DIR"),
    "/use_syllable_masks.rs"
));

fn print_slots(out: &mut impl Write, glyphs: &[GlyphInfo]) -> io::Result<()> {
    for g in glyphs {
        write!(
            out,
            "{}:{}:{}:{} ",
            g.syllable,
            g.indic_cat,
            g.mask,
            u8::from(g.substituted)
        )?;
    }
    write!(out, "|")
}

fn test(
    out: &mut impl Write,
    kinds: &[u8],
    mode: usize,
    active: u32,
    has_rphf: bool,
) -> io::Result<()> {
    let mut glyphs = Vec::new();
    for (index, &kind) in kinds.iter().enumerate() {
        let count = 1 + (index + mode) % 5;
        let serial = if mode == 3 {
            (index / 2 + 1) as u8
        } else {
            (index + 1) as u8
        };
        for offset in 0..count {
            glyphs.push(GlyphInfo {
                syllable: (serial << 4) | kind,
                indic_cat: if (index + offset + mode) % 4 == 0 {
                    cat::R
                } else {
                    1
                },
                mask: 0x8000_0053 | (1 << (index + 16)),
                substituted: (index * 2 + offset + mode) % 4 == 1,
            });
        }
    }
    setup_rphf_mask(&mut glyphs, has_rphf);
    setup_topographical_masks(&mut glyphs, active);
    print_slots(out, &glyphs)?;
    record_rphf(&mut glyphs, has_rphf);
    print_slots(out, &glyphs)?;
    record_pref(&mut glyphs);
    print_slots(out, &glyphs)?;
    clear_substitution_flags(&mut glyphs);
    print_slots(out, &glyphs)?;
    writeln!(out)
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    for a in [1, 3, 7, 8, 9] {
        for b in [1, 3, 7, 8, 9] {
            for c in [1, 3, 7, 8, 9] {
                for d in [1, 3, 7, 8, 9] {
                    for mode in 0..4 {
                        for active in [0, 0x53, 0x42, 0x10, 0x80000053] {
                            for has_rphf in [false, true] {
                                test(&mut out, &[a, b, c, d], mode, active, has_rphf)?;
                            }
                        }
                    }
                }
            }
        }
    }
    test(&mut out, &[], 0, 0x53, true)
}
