// Rust reference for golden/codec_read: upstream rune-preview from_json_str + to_json_pretty.
// Built as a scratch cargo project (path dependency on upstream/src/crates/rune-preview), not in the repo.
// Run: codec_ref inputs/err_*.json inputs/viewport_actions.json > rust_out.txt
use rune_preview::manifest::PreviewManifest;
fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    for path in args {
        println!("== {}", path.rsplit('/').next().unwrap());
        let raw = std::fs::read_to_string(&path).expect("read");
        match PreviewManifest::from_json_str(&raw) {
            Ok(m) => print!("OK\n{}", m.to_json_pretty().expect("pretty")),
            Err(e) => println!("ERR {e}"),
        }
    }
}
