use rune_font::golden_arabic_context;
use std::io::{self, BufWriter, Write};

fn test(
    out: &mut impl Write,
    chars: &[u32],
    pre: &[u32],
    post: &[u32],
    syriac: bool,
    count: usize,
) -> io::Result<()> {
    let convert = |cps: &[u32]| {
        cps.iter()
            .map(|&cp| char::from_u32(cp).unwrap())
            .collect::<Vec<_>>()
    };
    let mut masks: Vec<_> = (0..count)
        .map(|i| 0x800010a5 | ((i as u32 % 8) << 16))
        .collect();
    golden_arabic_context(
        &convert(chars),
        &convert(pre),
        &convert(post),
        syriac,
        &mut masks,
    );
    for mask in masks {
        write!(out, "{mask} ")?;
    }
    writeln!(out, ".")
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let reps = [
        0x61, 0xa872, 0x0627, 0x0628, 0x0710, 0x0715, 0x064e, 0x200d, 0x200c, 0xe0100,
    ];
    for syriac in [false, true] {
        for a in reps {
            for b in reps {
                for c in reps {
                    for d in reps {
                        test(&mut out, &[b, c], &[a], &[d], syriac, 2)?;
                        test(&mut out, &[a, d], &[c, a], &[d, b], syriac, 2)?;
                    }
                }
            }
        }
        test(&mut out, &[], &[0x628], &[0x627], syriac, 0)?;
        test(&mut out, &[0x628, 0x627], &[0x628], &[0x627], syriac, 1)?;
        test(&mut out, &[0x200d, 0x64e], &[0x628], &[0x627], syriac, 4)?;
        let mut pre = vec![0x64e; 320];
        pre[0] = 0x628;
        let mut post = vec![0xe0100; 320];
        post[319] = 0x627;
        test(&mut out, &[0x710, 0xe0100, 0x715], &pre, &post, syriac, 3)?;
    }
    Ok(())
}
