// Copies upstream remote/url.rs and remote/url/host.rs into OUT_DIR for an inline `url` module
// in src/main.rs. Changes to the copies: `//!` module docs become `//` comments (an include! cannot
// carry inner doc comments), and url.rs's out-of-line `mod host;` is dropped because host.rs is
// included inline next to it. The upstream files themselves are not modified.
use std::{env, fs, path::PathBuf};

fn copy(src: &PathBuf, dst: PathBuf, drop_mod_host: bool) {
    println!("cargo:rerun-if-changed={}", src.display());
    let text = fs::read_to_string(src).expect("read upstream file");
    let out: Vec<String> = text
        .lines()
        .filter(|l| !(drop_mod_host && l.trim() == "mod host;"))
        .map(|l| match l.strip_prefix("//!") {
            Some(rest) => format!("//{rest}"),
            None => l.to_string(),
        })
        .collect();
    fs::write(dst, out.join("\n")).expect("write copy");
}

fn main() {
    let manifest = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let remote = manifest.join("../../../../upstream/src/crates/rune-media-av/src/remote");
    let out_dir = PathBuf::from(env::var("OUT_DIR").unwrap());
    copy(&remote.join("url.rs"), out_dir.join("url.rs"), true);
    copy(&remote.join("url/host.rs"), out_dir.join("host.rs"), false);
}
