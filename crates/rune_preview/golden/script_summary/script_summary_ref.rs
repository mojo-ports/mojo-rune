// Rust reference for golden/script_summary: upstream rune-preview parse_action_script_json.
// Built as a scratch cargo project (path dependency on upstream/src/crates/rune-preview), not in the repo.
// Run: script_summary_ref inputs/*.json > rust_out.txt   (inputs in the same order as golden.mojo)
use rune_preview::script_summary::parse_action_script_json;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    for path in args {
        println!("== {}", path.rsplit('/').next().unwrap());
        let raw = std::fs::read_to_string(&path).expect("read");
        match parse_action_script_json(&raw) {
            Ok(steps) => {
                println!("ok {}", steps.len());
                for s in steps {
                    println!(
                        "step {} t={:?} kind={:?} target={:?} detail={:?}",
                        s.index, s.t_secs, s.kind, s.target, s.detail
                    );
                }
            }
            Err(e) => println!("err {e}"),
        }
    }
}
