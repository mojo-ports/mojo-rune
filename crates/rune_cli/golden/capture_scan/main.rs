// Golden reference: runs upstream capture/scan.rs (JsonCursor) over the cases in cases.txt and
// prints one line per case. The Mojo port prints the same lines (floats as bit patterns, strings
// as hex). Build: see run.sh, which places scan.rs (symlink) and driver.rs under capture/.
#![allow(dead_code)]

mod capture {
    #[path = "scan.rs"]
    pub mod scan;
    pub mod driver;
}

fn main() {
    let path = std::env::args().nth(1).expect("cases file");
    capture::driver::run(&path);
}
