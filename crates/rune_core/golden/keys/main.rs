// Golden reference: prints keys.rs chord-bit helpers (fold, held, primary_alone_on) for the
// Mojo port to match. Built from the upstream sources by run.sh.
#![allow(dead_code, unused)]
#[path = "../../../../upstream/src/crates/rune-core/src/keys.rs"]
mod keys;
#[path = "../../../../upstream/src/crates/rune-core/src/wipe.rs"]
mod wipe;

use keys::{KeyPlatform, Mods, fold, held, primary_alone_on};

fn pname(p: KeyPlatform) -> &'static str {
    match p {
        KeyPlatform::Mac => "mac",
        KeyPlatform::Windows => "windows",
        KeyPlatform::Linux => "linux",
    }
}

fn main() {
    let platforms = [KeyPlatform::Mac, KeyPlatform::Windows, KeyPlatform::Linux];
    for p in platforms {
        for bits in 0u8..64 {
            println!("fold {} {} {}", pname(p), bits, fold(bits, p));
        }
    }
    for p in platforms {
        for m in 0u8..32 {
            let mods = Mods {
                shift: m & 1 != 0,
                cmd: m & 2 != 0,
                alt: m & 4 != 0,
                ctrl: m & 8 != 0,
                logo: m & 16 != 0,
                ..Mods::NONE
            };
            println!(
                "held {} {} {} primary_alone {}",
                pname(p),
                m,
                held(mods, p),
                primary_alone_on(mods, p)
            );
        }
    }
}
