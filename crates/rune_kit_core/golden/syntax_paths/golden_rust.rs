// Golden printer for the syntax/paths port (step 138.6). Includes the upstream paths.rs unchanged and prints
// lang_for_path for every stdin line (index, tab, result). Output is compared byte for byte with golden.mojo.
// Built and run by run.sh in this directory.

#[path = "../../../../upstream/src/crates/rune-kit-core/src/syntax/paths.rs"]
#[allow(dead_code)]
mod paths;

use std::io::BufRead;

fn main() {
    let stdin = std::io::stdin();
    for (i, line) in stdin.lock().lines().enumerate() {
        let line = line.expect("stdin line");
        match paths::lang_for_path(&line) {
            Some(v) => println!("{i}\tSome({v:?})"),
            None => println!("{i}\tNone"),
        }
    }
}
