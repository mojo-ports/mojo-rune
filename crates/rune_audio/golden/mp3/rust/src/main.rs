// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Prints the same lines as golden/mp3/mp3_golden.mojo. Run from the repository root:
//   CARGO_TARGET_DIR=<scratch> cargo run --release --manifest-path crates/rune_audio/golden/mp3/rust/Cargo.toml
// `requantize` is run from a stand-in requant_stereo.rs (see that file); the `mp3` module stands in
// for the crate's `mp3` module with only the fields requantize reads.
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
        pub(super) global_gain: u8,
        pub(super) block_type: BlockType,
        pub(super) subblock_gain: [u8; 3],
        pub(super) preflag: bool,
        pub(super) scalefac_scale: bool,
        pub(super) scalefacs: [u8; 39],
        pub(super) rzero: usize,
    }

    fn gen(n: usize, seed: usize) -> Vec<f32> {
        (0..n)
            .map(|i| {
                let k = (i * 2654435761 + seed * 40503) % 1000;
                k as f32 / 500.0 - 1.0
            })
            .collect()
    }

    pub(super) fn golden_main() {
        let kinds = [
            BlockType::Long,
            BlockType::Start,
            BlockType::Short { is_mixed: false },
            BlockType::Short { is_mixed: true },
            BlockType::End,
        ];
        let rzeros = [0usize, 100, 300, 576];
        let mut case_id = 0usize;
        for sr in 0..9usize {
            for kind in kinds.iter() {
                for rz in rzeros.iter() {
                    let header = header::FrameHeader { sample_rate_idx: sr };
                    let mut ch = GranuleChannel {
                        global_gain: (120 + case_id % 60) as u8,
                        block_type: *kind,
                        subblock_gain: [
                            (case_id % 8) as u8,
                            ((case_id / 8) % 8) as u8,
                            ((case_id / 64) % 8) as u8,
                        ],
                        preflag: case_id % 2 == 1,
                        scalefac_scale: case_id % 3 == 0,
                        scalefacs: [0u8; 39],
                        rzero: *rz,
                    };
                    for i in 0..39usize {
                        ch.scalefacs[i] = ((i * 5 + case_id) % 16) as u8;
                    }
                    let mut buf = [0f32; 576];
                    let v = gen(576, case_id * 7 + 1);
                    buf.copy_from_slice(&v);
                    requant_stereo::requantize(&header, &ch, &mut buf);
                    let bits: Vec<String> = buf.iter().map(|x| x.to_bits().to_string()).collect();
                    println!("req {}: {}", case_id, bits.join(" "));
                    case_id += 1;
                }
            }
        }
    }
}

fn main() {
    mp3::golden_main();
}
