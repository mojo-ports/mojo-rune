// Golden reference: runs upstream runtime/elements/inspect.rs and text_hit.rs over the cases in
// cases.txt and prints one line per case. The Mojo port prints the same lines (floats as 8-digit
// hex bit patterns). Build and run: see run.sh, which places the upstream files (symlinks) under
// runtime/elements/ and builds rune_layout_stub.rs as the `rune_layout` rlib.
#![allow(dead_code)]

mod runtime {
    pub mod elements {
        #[path = "inspect.rs"]
        pub mod inspect;
        #[path = "text_hit.rs"]
        pub mod text_hit;
    }
}

mod driver;

fn main() {
    let path = std::env::args().nth(1).expect("cases file");
    driver::run(&path);
}
