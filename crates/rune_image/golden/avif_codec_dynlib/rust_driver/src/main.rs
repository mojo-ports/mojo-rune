#![allow(dead_code)]
mod decode {
    pub mod orient {
        #[derive(Clone, Copy, Debug, PartialEq, Eq)]
        pub enum Orientation { NoTransforms, Rotate90, Rotate180, Rotate270, FlipHorizontal, FlipVertical, Rotate90FlipH, Rotate270FlipH }
        impl Orientation {
            pub fn apply_rgba(self, w: u32, h: u32, rgba: Vec<u8>) -> Result<(u32, u32, Vec<u8>), crate::ImageError> { Ok((w, h, rgba)) }
        }
    }
}
#[derive(Debug)]
pub struct ImageError(pub String);

#[path = "../../../../../../upstream/src/crates/rune-image/src/avif/orientation.rs"]
mod avif_orientation;
#[path = "../../../../../../upstream/src/crates/rune-image/src/avif/codec/dynlib.rs"]
mod avif_dynlib;

use std::ffi::CString;

fn hex(s: &str) -> Vec<u8> {
    (0..s.len() / 2).map(|i| u8::from_str_radix(&s[2 * i..2 * i + 2], 16).unwrap()).collect()
}

fn main() {
    let path = std::env::args().nth(1).unwrap();
    let text = std::fs::read_to_string(path).unwrap();
    for line in text.lines() {
        let mut it = line.split_whitespace();
        let name = it.next().unwrap();
        let h = it.next().unwrap_or("");
        match avif_orientation::parse_orientation(&hex(h)) {
            None => println!("{name} none"),
            Some(o) => println!("{name} {:?} {:?}", o, o.to_image_orientation()),
        }
    }
    let ok = |n: &str| avif_dynlib::DynLib::open(&CString::new(n).unwrap()).is_ok();
    let sym = |lib: &str, s: &str| {
        let l = avif_dynlib::DynLib::open(&CString::new(lib).unwrap()).unwrap();
        let cs = CString::new(s).unwrap();
        let p: Option<unsafe extern "C" fn() -> i32> = unsafe { l.sym_opt(&cs) };
        p.is_some()
    };
    println!("dlopen libSystem.B.dylib {}", if ok("libSystem.B.dylib") { "ok" } else { "err" });
    println!("dlopen no_such_lib_xyz.dylib {}", if ok("no_such_lib_xyz.dylib") { "ok" } else { "err" });
    println!("sym libSystem.B.dylib getpid {}", if sym("libSystem.B.dylib", "getpid") { "some" } else { "none" });
    println!("sym libSystem.B.dylib no_such_symbol_xyz {}", if sym("libSystem.B.dylib", "no_such_symbol_xyz") { "some" } else { "none" });
}
