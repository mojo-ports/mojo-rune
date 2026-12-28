// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/protocol.rs (golden printer)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
//
// Golden printer: prints parse_protocol_click, decode_args and is_valid_activation_scheme over a
// fixed list of inputs. Strings are printed as lowercase hex of their UTF-8 bytes so the text is
// exact. The Mojo driver (golden/protocol/golden.mojo) prints the same lines.
// Build and run (no cargo project needed):
//   rustc -O --edition 2024 --crate-type rlib --crate-name rune_core \
//     crates/rune_notify/golden/protocol/rune_core_shim.rs -o <dir>/librune_core.rlib
//   rustc -O --edition 2024 --extern rune_core=<dir>/librune_core.rlib \
//     crates/rune_notify/golden/protocol/rust_printer.rs -o <dir>/printer
//   <dir>/printer > rust.txt
#![allow(dead_code, unused)]

#[path = "../../../../upstream/src/crates/rune-notify/src/protocol.rs"]
mod protocol;

#[derive(Debug, Clone, PartialEq)]
pub struct Click {
    pub id: String,
    pub info: Vec<(String, String)>,
}

fn hex(s: &str) -> String {
    s.bytes().map(|b| format!("{:02x}", b)).collect()
}

fn main() {
    let urls: &[(&str, &str)] = &[
        ("myapp://notification/abc", "myapp"),
        ("MyApp://NOTIFICATION/abc/", "myapp"),
        ("myapp://notification/abc%20d?x=1&a=b%2Fc", "myapp"),
        ("myapp://notification/a?k", "myapp"),
        ("myapp://notification/a?k=v&k=u&a=z", "myapp"),
        ("myapp://notification/a?=v&=&&x", "myapp"),
        ("myapp://notification/a?k=%2", "myapp"),
        ("myapp://notification/a?k=%+1&j=%zz", "myapp"),
        ("myapp://notification/a?k=%C3%A9&j=%E2%82", "myapp"),
        ("myapp://notification/a?k=%E2%82%41", "myapp"),
        ("myapp://notification/a?k=%FF%FE", "myapp"),
        ("myapp://notification/%2e%2e", "myapp"),
        ("myapp://notification/..", "myapp"),
        ("myapp://notification/.", "myapp"),
        ("myapp://notification/a%2Fb", "myapp"),
        ("myapp://notification/a\\b", "myapp"),
        ("myapp://notification/a%5Cb", "myapp"),
        ("myapp://notification/", "myapp"),
        ("myapp://notification//", "myapp"),
        ("myapp://notification/a//", "myapp"),
        ("myapp://notification/a#frag", "myapp"),
        ("myapp://notification/a?x=#", "myapp"),
        ("myapp://notification/a%00", "myapp"),
        ("myapp://notification/a%0Ab", "myapp"),
        ("myapp://notification/a%7Fb", "myapp"),
        ("myapp://notification/a%C2%85b", "myapp"),
        ("myapp://notification/a?x=%0A", "myapp"),
        ("myapp://notification/caf%C3%A9", "myapp"),
        ("myapp://notification/a/b", "myapp"),
        ("myapp://other/a", "myapp"),
        ("myapp://notificatio/a", "myapp"),
        ("myapp:/notification/a", "myapp"),
        ("otherapp://notification/a", "myapp"),
        ("  myapp://notification/a  ", "myapp"),
        ("myapp://notification/a", "https"),
        ("myapp://notification/a", "my app"),
        ("myapp://notification/a", "m"),
        ("myapp://notification/a", "myapp.v2"),
        ("my.app://notification/a", "my.app"),
        ("myapp://notification/a", ""),
        ("myapp://notification", "myapp"),
        ("myapp://notification?x=1", "myapp"),
        ("myapp://notificationa", "myapp"),
        ("myapp://notification/a?b=2&a=1&a=0", "myapp"),
        ("myapp://notification/a?k=v%3Dw=x", "myapp"),
        ("myapp://notification/a?%6Bey=%76al", "myapp"),
        ("myapp://notification/%", "myapp"),
        ("myapp://notification/a%", "myapp"),
        ("myapp://notification/a%2", "myapp"),
        ("myapp://notification/x?", "myapp"),
        ("myapp://notification/x??", "myapp"),
    ];
    for (i, (url, scheme)) in urls.iter().enumerate() {
        let out = match protocol::parse_protocol_click(url, scheme) {
            None => "None".to_string(),
            Some(c) => {
                let info: Vec<String> =
                    c.info.iter().map(|(k, v)| format!("{}={}", hex(k), hex(v))).collect();
                format!("Some id={} info=[{}]", hex(&c.id), info.join(";"))
            }
        };
        println!("url {}: {}", i, out);
    }
    let schemes: &[&str] = &[
        "myapp", "a", "ab", "1ab", "a1", "a-b", "a+b", "a.b", "a_b", "a b", "a\u{e9}b", "HTTP",
        "https", "Javascript", "wss", "data", "about", "file", "abx", "AbOuT", "ws2", "",
    ];
    for (i, s) in schemes.iter().enumerate() {
        println!("scheme {}: {} {}", i, protocol::is_valid_scheme(s), protocol::is_valid_activation_scheme(s));
    }
    let args: &[&str] = &[
        "", "&", "a", "a=", "=", "b=2&a=1", "a=1&a=1", "a=2&a=10&a=1", "%41=%42&A=b",
        "x=a%2Bb&x=a+b", "z&y&x", "k=v=w", "k%=%%", "é=ü&e=f", "%E9=1&%C3=2",
    ];
    for (i, a) in args.iter().enumerate() {
        let pairs: Vec<String> =
            protocol::decode_args(a).iter().map(|(k, v)| format!("{}={}", hex(k), hex(v))).collect();
        println!("args {}: [{}]", i, pairs.join(";"));
    }
}
