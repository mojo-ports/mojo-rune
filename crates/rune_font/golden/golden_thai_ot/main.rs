use rune_font::{F2Dot14, FeatureSetting, Tag, golden_has_thai_ot};

fn main() {
    let dir = std::env::args().nth(1).unwrap();
    let fixtures = (1..=10)
        .map(|i| std::fs::read(format!("{dir}/{i}.bin")).unwrap())
        .collect::<Vec<_>>();
    let ccmp = Tag::new(*b"ccmp");
    let mark = Tag::new(*b"mark");
    let mkmk = Tag::new(*b"mkmk");
    let modes: [&[FeatureSetting]; 6] = [
        &[],
        &[FeatureSetting::new(ccmp, 0)],
        &[FeatureSetting::new(mark, 0)],
        &[FeatureSetting::new(mkmk, 0)],
        &[FeatureSetting::new(ccmp, 0), FeatureSetting::new(ccmp, 3)],
        &[FeatureSetting::new(mark, 1), FeatureSetting::new(mark, 0)],
    ];
    let coords: [&[F2Dot14]; 4] = [&[], &[F2Dot14(-4096)], &[F2Dot14(8192)], &[F2Dot14(12289)]];
    for i in 0..=fixtures.len() {
        let gsub = fixtures.get(i.wrapping_sub(1)).map(Vec::as_slice);
        for j in 0..=fixtures.len() {
            let gpos = fixtures.get(j.wrapping_sub(1)).map(Vec::as_slice);
            for script in [*b"latn", *b"thai", *b"DFLT", *b"lao "] {
                for language in [None, Some(Tag::new(*b"THA ")), Some(Tag::new(*b"ENG "))] {
                    for settings in modes {
                        for position in coords {
                            let result = golden_has_thai_ot(
                                gsub,
                                gpos,
                                Tag::new(script),
                                language,
                                settings,
                                position,
                            );
                            println!("{}", u8::from(result));
                        }
                    }
                }
            }
        }
    }
}
