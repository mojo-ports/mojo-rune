use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy)]
struct GlyphInfo {
    codepoint: char,
}

include!(concat!(
    env!("MYANMAR_SYLLABLE_ORACLE_DIR"),
    "/myanmar_syllable.rs"
));

fn print_scan(out: &mut impl Write, chars: &[GlyphInfo], start: usize) -> io::Result<()> {
    let (end, cluster) = scan_syllable(chars, start);
    writeln!(out, "{end} {}", u8::from(cluster))
}

fn slot(cp: u32) -> GlyphInfo {
    GlyphInfo {
        codepoint: char::from_u32(cp).unwrap(),
    }
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let reps = [
        0x61, 0x1000, 0x1021, 0x1037, 0x1039, 0x200c, 0x200d, 0x1038, 0x1032, 0x1040, 0x25cc,
        0x1004, 0x102d, 0x102f, 0x1031, 0x102b, 0x103a, 0x103e, 0x103c, 0x103d, 0x103b, 0x1060,
        0x1063, 0xfe00,
    ];
    for a in reps {
        for b in reps {
            for c in reps {
                for d in reps {
                    print_scan(&mut out, &[a, b, c, d].map(slot), 0)?;
                }
            }
        }
    }

    let longer = [
        0x1004, 0x103a, 0x1039, 0x1000, 0xfe00, 0x1039, 0x1021, 0xfe00, 0x103b, 0x103a, 0x103c,
        0x103d, 0x103e, 0x1060, 0x103a, 0x1031, 0xfe00, 0x102d, 0x102f, 0x1032, 0x1037, 0x103a,
        0x102b, 0x103e, 0x1060, 0x103a, 0x102d, 0x1032, 0x1037, 0x103a, 0x1038, 0x1063, 0x1032,
        0x1037, 0x103a, 0x200d, 0x61,
    ]
    .map(slot);
    for start in 0..longer.len() + 2 {
        print_scan(&mut out, &longer, start)?;
    }

    let mut capped = vec![slot(0x1038); 520];
    capped[0] = slot(0x1000);
    for start in [0, 1, 255, 256, 257, 519, 520, 521] {
        print_scan(&mut out, &capped, start)?;
    }
    Ok(())
}
