// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Prints the same lines as golden/mp3_synth/mp3_synth_golden.mojo. Run from the repository root:
//   CARGO_TARGET_DIR=<scratch> cargo run --release --manifest-path crates/rune_audio/golden/mp3_synth/rust/Cargo.toml
//
// Includes upstream mp3/synth.rs by path, inside an `mp3` module that stands in for the crate's
// `mp3` module: `BlockType`, `GranuleChannel` and `header::FrameHeader` are copied from mp3/mod.rs
// and mp3/header.rs (only the fields synth.rs reads), and `requant_stereo` is a stand-in file with the
// SFB tables and `short_or_mixed_bands` copied verbatim. `synth` items are `pub(super)`, so the golden
// entry point lives inside `mp3`.
#![allow(dead_code)]

mod mp3 {
    pub(super) mod header {
        #[derive(Clone, Copy, Debug)]
        pub(super) struct FrameHeader {
            pub(super) sample_rate_idx: usize,
        }
    }

    mod requant_stereo;

    #[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
    pub(super) enum BlockType {
        #[default]
        Long,
        Start,
        Short {
            is_mixed: bool,
        },
        End,
    }

    #[derive(Clone, Copy, Debug)]
    pub(super) struct GranuleChannel {
        pub(super) part2_3_length: u16,
        pub(super) big_values: u16,
        pub(super) global_gain: u8,
        pub(super) scalefac_compress: u16,
        pub(super) block_type: BlockType,
        pub(super) subblock_gain: [u8; 3],
        pub(super) table_select: [u8; 3],
        pub(super) region1_start: usize,
        pub(super) region2_start: usize,
        pub(super) preflag: bool,
        pub(super) scalefac_scale: bool,
        pub(super) count1_table_select: u8,
        pub(super) scalefacs: [u8; 39],
        pub(super) rzero: usize,
    }

    #[path = "../../../../../../../upstream/src/crates/rune-audio/src/mp3/synth.rs"]
    mod synth;

    use header::FrameHeader;
    use synth::{PolyphaseState, antialias, hybrid_synthesis, polyphase_synthesis, reorder};

    /// Deterministic input in [-1, 1): same integer formula as the Mojo driver.
    fn gen(n: usize, seed: usize) -> Vec<f32> {
        (0..n)
            .map(|i| (((i * 2654435761 + seed * 40503) % 1000) as f32) / 500.0f32 - 1.0f32)
            .collect()
    }

    fn line(tag: &str, case: usize, step: usize, v: &[f32]) -> String {
        let mut s = format!("{} {} {}:", tag, case, step);
        for x in v {
            s.push(' ');
            s.push_str(&x.to_bits().to_string());
        }
        s
    }

    pub fn golden_main() {
        let kinds: [(&str, BlockType); 5] = [
            ("long", BlockType::Long),
            ("start", BlockType::Start),
            ("short", BlockType::Short { is_mixed: false }),
            ("mixed", BlockType::Short { is_mixed: true }),
            ("end", BlockType::End),
        ];
        let rzeros: [usize; 4] = [0, 100, 300, 576];
        let mut case = 0usize;
        for sr in 0..9usize {
            for (_, bt) in kinds.iter() {
                for &rz in rzeros.iter() {
                    let header = FrameHeader { sample_rate_idx: sr };
                    let mut ch = GranuleChannel {
                        part2_3_length: 0,
                        big_values: 0,
                        global_gain: 0,
                        scalefac_compress: 0,
                        block_type: *bt,
                        subblock_gain: [0; 3],
                        table_select: [0; 3],
                        region1_start: 0,
                        region2_start: 0,
                        preflag: false,
                        scalefac_scale: false,
                        count1_table_select: 0,
                        scalefacs: [0; 39],
                        rzero: rz,
                    };
                    let mut state = PolyphaseState::new();
                    let mut overlap = [[0.0f32; 18]; 32];
                    let seed0 = case * 7 + 1;
                    let mut buf = [0.0f32; 576];
                    buf.copy_from_slice(&gen(576, seed0));
                    reorder(&header, &mut ch, &mut buf);
                    println!("{}", line("reorder", case, 0, &buf));
                    println!("rzero {} 0 {}", case, ch.rzero);
                    antialias(&mut ch, &mut buf);
                    println!("{}", line("antialias", case, 0, &buf));
                    println!("rzero {} 1 {}", case, ch.rzero);
                    for g in 0..2usize {
                        let mut samples = [0.0f32; 576];
                        if g == 0 {
                            samples.copy_from_slice(&buf);
                        } else {
                            samples.copy_from_slice(&gen(576, seed0 + 100 + g));
                        }
                        hybrid_synthesis(&ch, &mut overlap, &mut samples);
                        println!("{}", line("hybrid", case, g, &samples));
                        let ov_flat: Vec<f32> = overlap.iter().flat_map(|r| r.iter().copied()).collect();
                        println!("{}", line("overlap", case, g, &ov_flat));
                        let mut pcm = [0.0f32; 576];
                        polyphase_synthesis(&mut state, &samples, &mut pcm);
                        println!("{}", line("pcm", case, g, &pcm));
                    }
                    case += 1;
                }
            }
        }
    }
}

fn main() {
    mp3::golden_main();
}
