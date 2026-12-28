use rune_font::{Cmap, GoldenUseSlot, Tag, golden_use_preprocess};
use std::io::{self, BufWriter, Write};

fn test(
    out: &mut impl Write,
    tag: [u8; 4],
    cmap: &Cmap<'_>,
    cps: &[u32],
    reverse: bool,
    limit: usize,
) -> io::Result<()> {
    let mut glyphs: Vec<_> = cps
        .iter()
        .enumerate()
        .map(|(i, &cp)| GoldenUseSlot {
            cp,
            gid: 500 + i as u16,
            cluster: if reverse {
                (cps.len() - i / 2) as u32
            } else {
                i as u32
            },
            mask: 0x8000f000 | (1 << (i % 7)),
            allow_rtlm: i % 2 != 0,
            feat_mask: 900 + i as u64,
            category: 97,
        })
        .collect();
    let mut scratch = vec![GoldenUseSlot {
        cp: 0x78,
        gid: 111,
        cluster: 444,
        mask: 0x127,
        feat_mask: 92,
        allow_rtlm: true,
        category: 19,
    }];
    let pre = if reverse {
        [0x1820, 0x1828]
    } else {
        [0x0628, 0x064e]
    };
    let post = if reverse {
        [0x180b, 0x1820]
    } else {
        [0xe0100, 0x0627]
    };
    let ok = golden_use_preprocess(
        Tag::new(tag),
        cmap,
        &pre,
        &post,
        &mut glyphs,
        &mut scratch,
        limit,
    );
    write!(out, "{} ", u8::from(ok))?;
    for slots in [&glyphs, &scratch] {
        for slot in slots {
            write!(
                out,
                "{}:{}:{}:{}:{}:{}:{} ",
                slot.cp,
                slot.gid,
                slot.cluster,
                slot.mask,
                u8::from(slot.allow_rtlm),
                slot.feat_mask,
                slot.category
            )?;
        }
        write!(out, "|")?;
    }
    writeln!(out)
}

fn test_boundary_context(
    out: &mut impl Write,
    tag: [u8; 4],
    cmap: &Cmap<'_>,
    pre: &[u32],
    cps: &[u32],
    post: &[u32],
) -> io::Result<()> {
    let mut glyphs: Vec<_> = cps
        .iter()
        .enumerate()
        .map(|(i, &cp)| GoldenUseSlot {
            cp,
            gid: 500 + i as u16,
            cluster: i as u32,
            mask: 0x8000_f000 | (1 << (i % 7)),
            allow_rtlm: false,
            feat_mask: 900 + i as u64,
            category: 97,
        })
        .collect();
    let mut scratch = Vec::new();
    let ok = golden_use_preprocess(
        Tag::new(tag), cmap, pre, post, &mut glyphs, &mut scratch, 16,
    );
    write!(out, "{} ", u8::from(ok))?;
    for slots in [&glyphs, &scratch] {
        for slot in slots {
            write!(out, "{}:{}:{}:{}:{}:{}:{} ", slot.cp, slot.gid, slot.cluster,
                slot.mask, u8::from(slot.allow_rtlm), slot.feat_mask, slot.category)?;
        }
        write!(out, "|")?;
    }
    writeln!(out)
}

fn main() -> io::Result<()> {
    let dir = std::env::args().nth(1).unwrap();
    let maps: Vec<_> = (0..5)
        .map(|i| std::fs::read(format!("{dir}/{i}.bin")).unwrap())
        .collect();
    let maps: Vec<_> = maps.iter().map(|data| Cmap::parse(data).unwrap()).collect();
    let mut out = BufWriter::new(io::stdout().lock());
    let reps = [
        0x61, 0x0905, 0x0945, 0x0344, 0x0f73, 0x0628, 0x1820, 0x180b, 0x180f, 0x200d,
    ];
    for tag in [*b"dev3", *b"mong", *b"adlm", *b"tibt", *b"bng3"] {
        for a in reps {
            for b in reps {
                for c in reps {
                    for (mode, cmap) in maps.iter().enumerate() {
                        for limit in [2, 3, 8] {
                            test(&mut out, tag, cmap, &[a, b, c], mode % 2 == 1, limit)?;
                        }
                    }
                }
            }
        }
    }
    test(
        &mut out,
        *b"dev3",
        &maps[3],
        &[0x0930, 0x094d, 0x0907, 0x0f73],
        true,
        4,
    )?;
    test(
        &mut out,
        *b"bng3",
        &maps[3],
        &[0x0985, 0x09be, 0x09cb],
        true,
        9,
    )?;
    test(&mut out, *b"mong", &maps[3], &[], true, 0)
        ?;
    test_boundary_context(&mut out, *b"adlm", &maps[3], &[0x0628], &[0x0628], &[])?;
    test_boundary_context(&mut out, *b"adlm", &maps[3], &[], &[0x0628], &[0x0627])?;
    test_boundary_context(&mut out, *b"mong", &maps[3], &[0x0628], &[0x0628], &[0x0627])
}
