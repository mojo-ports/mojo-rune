//! Reference driver: parses each Lottie JSON file in the corpus with upstream rune-vector,
//! samples the lowered scene at frames 0..30 and prints a stable text dump to stdout.
//!
//! Usage: lottie-corpus-driver [CORPUS_DIR]
//! Default CORPUS_DIR is ../corpus relative to this crate.
//!
//! Reference build: use the release profile. Regenerate the expected file with
//!   CARGO_TARGET_DIR=<scratch> cargo run --release --locked > ../expected/lottie_corpus_expected.txt
//! Debug calls `sinf`/`cosf` for `f32::sin_cos`, and release calls the combined `__sincosf_stret`
//! (LLVM merges the pair at -O). The two builds differ by 1 ulp on about 50 lines of the dump.
//! Shipping Rust is the release build, so release is the reference.

use std::fs;
use std::path::PathBuf;

use rune_vector::lottie::LottieAnimation;

const FRAMES: u32 = 30;

fn main() {
    let dir = match std::env::args().nth(1) {
        Some(d) => PathBuf::from(d),
        None => PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../corpus"),
    };

    let mut names: Vec<String> = fs::read_dir(&dir)
        .unwrap_or_else(|e| panic!("cannot read corpus directory: {e}"))
        .map(|entry| entry.expect("directory entry").file_name().to_string_lossy().into_owned())
        .filter(|name| name.starts_with("lottie_") && name.ends_with(".json"))
        .collect();
    names.sort();

    let mut failures = 0usize;
    for name in &names {
        let bytes = fs::read(dir.join(name)).expect("read corpus file");
        match LottieAnimation::from_json_slice(&bytes) {
            Err(err) => {
                failures += 1;
                println!("file {name} ERROR {err:?}");
            }
            Ok(anim) => {
                let fr = anim.frame_rate();
                let in_frame = anim.in_frame();
                println!(
                    "file {name} fr={fr:?} ip={in_frame:?} op={:?} warnings={}",
                    anim.out_frame(),
                    anim.warnings().len()
                );
                let scene = anim.scene();
                for frame in 0..FRAMES {
                    let t = (in_frame + frame as f64) / fr;
                    let shape = scene.sample_shape(t);
                    println!("frame {frame} t={t:?} {shape:?}");
                }
            }
        }
    }
    println!("total files={} failures={failures}", names.len());
    if failures > 0 {
        std::process::exit(1);
    }
}
