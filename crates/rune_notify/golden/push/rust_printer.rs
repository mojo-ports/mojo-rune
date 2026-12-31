// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/push.rs (golden printer)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
//
// Golden printer: prints the pure helpers of push.rs (base64url, VAPID key, endpoint validation,
// subscription build, JSON serialization, JS error classification, key match and support check)
// over a fixed list of inputs and 1000 generated cases per group. Inputs come from a 31-bit LCG
// (seed 1) that the Mojo driver (golden/push/golden.mojo) reproduces step for step, so both
// programs print the same lines. Strings are printed as lowercase hex of their UTF-8 bytes.
// Build and run (no cargo project needed; --cfg test enables the helpers that are otherwise
// compiled only for wasm32):
//   rustc -O --edition 2024 --cfg test crates/rune_notify/golden/push/rust_printer.rs -o <dir>/printer
//   <dir>/printer > rust.txt
// Stand-ins: push.rs reaches Permission, caught and web_format::is_available only through crate::
// paths. The bodies below match upstream: permission.rs (variant list), dispatch.rs (caught) and
// web_format.rs (is_available). The browser entry points are not compiled here.
#![allow(dead_code, unused)]

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Permission {
    Allowed,
    Provisional,
    NotDetermined,
    Denied,
    Unavailable,
}

pub(crate) fn caught<T>(what: &str, on_panic: T, f: impl FnOnce() -> T) -> T {
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(f)) {
        Ok(value) => value,
        Err(_) => {
            eprintln!("rune-notify: {what} panicked");
            on_panic
        }
    }
}

mod web_format {
    pub(crate) const fn is_available(
        has_window: bool,
        is_secure_context: Option<bool>,
        has_notification_ctor: bool,
    ) -> bool {
        has_window && matches!(is_secure_context, Some(true)) && has_notification_ctor
    }
}

#[path = "../../../../upstream/src/crates/rune-notify/src/push.rs"]
mod push;

use push::*;

struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0
    }
    fn below(&mut self, n: usize) -> usize {
        (self.next() % n as u64) as usize
    }
}

const N: usize = 1000;
const B64_FULL: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_=+/ ";
const B64_ALPHA: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
const JSON_POOL: &[u8] = b"\"\\\n\r\t aZ09/~_-{}:,[]!";
const SCHEMES: &[&str] = &[
    "https://", "HTTPS://", "Https://", "http://", "https:/", "https:", "", "ftp://",
    "https://https://",
];
const HOSTS: &[&str] = &[
    "example.com",
    "push.example.org:443",
    "[::1]",
    "[::1]:8080",
    "[2001:db8::1]",
    "[::ffff:1.2.3.4]",
    "[1::2::3]",
    "[1:2:3:4:5:6:7:8]",
    "[1:2:3:4:5:6:7:8:9]",
    "[1:2:3:4:5:6:7::]",
    "[::]",
    "[1:2:3:4:5:6:1.2.3.4]",
    "[1:2:3:4:5:6:1.2.3.256]",
    "[::1",
    "[::1]x",
    "[::1]:",
    "[::1]:0",
    "[::1]:65535",
    "[::1]:65536",
    "[g::1]",
    "1.2.3.4",
    "01.2.3.4",
    "1.2.3",
    "1.2.3.4.5",
    "256.1.1.1",
    "a@b.com",
    "@host",
    "",
    "host:",
    ":443",
    "host:0",
    "host:65535",
    "host:65536",
    "host:12a",
    "host:+1",
    "a:b:c",
    "h_st.example",
    "bad host",
    "x.example:8443",
    "[::1]:99999",
];
const PATHS: &[&str] = &["", "/", "/a?b#c", "?q", "#f", "/p q", "@x", "/%20"];
const NAMES: [Option<&str>; 10] = [
    None,
    Some(""),
    Some(" "),
    Some("NotAllowedError"),
    Some(" NotAllowedError"),
    Some("NotSupportedError"),
    Some("TypeError"),
    Some("NotAllowedError "),
    Some("Abort\t"),
    Some("a b"),
];
const MESSAGES: [Option<&str>; 8] = [
    None,
    Some(""),
    Some("  "),
    Some("boom"),
    Some(" msg with spaces "),
    Some("a\nb"),
    Some("\t"),
    Some("Error: x"),
];

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{:02x}", x)).collect()
}

fn hs(s: &str) -> String {
    hex(s.as_bytes())
}

fn b(v: bool) -> &'static str {
    if v { "true" } else { "false" }
}

fn gen_b64(rng: &mut Rng) -> String {
    let pool = if rng.below(2) == 0 { B64_FULL } else { B64_ALPHA };
    let len = rng.below(13);
    let mut v: Vec<u8> = Vec::new();
    for _ in 0..len {
        let idx = rng.below(pool.len());
        v.push(pool[idx]);
    }
    String::from_utf8(v).unwrap()
}

fn gen_opt_b64(rng: &mut Rng) -> Option<String> {
    match rng.below(3) {
        0 => None,
        1 => Some(gen_b64(rng)),
        _ => Some(String::new()),
    }
}

fn gen_opt_bytes(rng: &mut Rng) -> Option<Vec<u8>> {
    match rng.below(3) {
        0 => None,
        _ => {
            let len = rng.below(9);
            let mut v: Vec<u8> = Vec::new();
            for _ in 0..len {
                v.push(rng.below(256) as u8);
            }
            Some(v)
        }
    }
}

fn gen_endpoint(rng: &mut Rng) -> String {
    if rng.below(2) == 0 {
        let s = SCHEMES[rng.below(SCHEMES.len())];
        let h = HOSTS[rng.below(HOSTS.len())];
        let p = PATHS[rng.below(PATHS.len())];
        format!("{s}{h}{p}")
    } else {
        let mut v: Vec<u8> = Vec::new();
        if rng.below(2) == 0 {
            v.extend_from_slice(b"https://");
        }
        let len = rng.below(25);
        for _ in 0..len {
            v.push(9 + rng.below(119) as u8);
        }
        String::from_utf8(v).unwrap()
    }
}

fn gen_json_str(rng: &mut Rng) -> String {
    let len = rng.below(12);
    let mut v: Vec<u8> = Vec::new();
    for _ in 0..len {
        match rng.below(4) {
            0 => {
                let idx = rng.below(JSON_POOL.len());
                v.push(JSON_POOL[idx]);
            }
            1 => v.push(rng.below(32) as u8),
            2 => {
                if rng.below(2) == 0 {
                    v.extend_from_slice("é".as_bytes());
                } else {
                    v.extend_from_slice("中".as_bytes());
                }
            }
            _ => v.push(b'a' + rng.below(26) as u8),
        }
    }
    String::from_utf8(v).unwrap()
}

fn res_bytes(r: Result<Vec<u8>, &'static str>) -> String {
    match r {
        Ok(v) => format!("Ok {}", hex(&v)),
        Err(m) => format!("Err {m}"),
    }
}

fn res_str_msg(r: Result<String, &'static str>) -> String {
    match r {
        Ok(v) => format!("Ok {}", hs(&v)),
        Err(m) => format!("Err {m}"),
    }
}

fn res_str_err(r: Result<String, PushError>) -> String {
    match r {
        Ok(v) => format!("Ok {}", hs(&v)),
        Err(e) => format!("Err {e}"),
    }
}

fn res_vapid(r: Result<[u8; VAPID_PUBLIC_KEY_LEN], PushError>) -> String {
    match r {
        Ok(v) => format!("Ok {}", hex(&v)),
        Err(e) => format!("Err {e}"),
    }
}

fn p256(x_hex: &str, y_hex: &str) -> Vec<u8> {
    let mut out = vec![4u8];
    for i in 0..32 {
        out.push(u8::from_str_radix(&x_hex[i * 2..i * 2 + 2], 16).unwrap());
    }
    for i in 0..32 {
        out.push(u8::from_str_radix(&y_hex[i * 2..i * 2 + 2], 16).unwrap());
    }
    out
}

fn main() {
    // Permission codes for classify_permission_for_push.
    let perms = [
        ("Allowed", Permission::Allowed),
        ("Provisional", Permission::Provisional),
        ("NotDetermined", Permission::NotDetermined),
        ("Denied", Permission::Denied),
        ("Unavailable", Permission::Unavailable),
    ];
    for (name, p) in perms {
        match classify_permission_for_push(p) {
            Ok(()) => println!("perm {name} Ok"),
            Err(e) => println!("perm {name} Err {e}"),
        }
    }

    // is_push_supported over all 96 combinations (secure: 0 = None, 1 = Some(false), 2 = Some(true)).
    let mut idx = 0;
    for w in [false, true] {
        for s in [None, Some(false), Some(true)] {
            for n in [false, true] {
                for sw in [false, true] {
                    for pm in [false, true] {
                        println!("supported {idx} {}", b(is_push_supported(w, s, n, sw, pm)));
                        idx += 1;
                    }
                }
            }
        }
    }

    // Fixed VAPID keys: G, 2G, -G, and G with y + 1 (off the curve).
    let gx = "6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296";
    let gy = "4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5";
    let g2x = "7cf27b188d034f7e8a52380304b51ac3c08969e277f21b35a60b48fc47669978";
    let g2y = "07775510db8ed040293d9ac69f7430dbba7dade63ce982299e04b79d227873d1";
    let neg_gy = "b01cbd1c01e58065711814b583f061e9d431cca994cea1313449bf97c840ae0a";
    let gy1 = "4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f6";
    let fixed = [
        ("G", p256(gx, gy)),
        ("2G", p256(g2x, g2y)),
        ("-G", p256(gx, neg_gy)),
        ("G1", p256(gx, gy1)),
    ];
    for (label, raw) in fixed {
        let key = encode_base64url(&raw);
        println!("vapid {label} {key} {}", res_vapid(decode_vapid_public_key(&key)));
    }

    let mut rng = Rng(1);
    for _ in 0..N {
        // Base64url encode, then decode of the encoding.
        let len = rng.below(41);
        let mut raw: Vec<u8> = Vec::new();
        for _ in 0..len {
            raw.push(rng.below(256) as u8);
        }
        let enc = encode_base64url(&raw);
        println!("enc {} {}", hex(&raw), enc);
        println!("encdec {}", res_bytes(decode_base64url(&enc)));

        // Decode and normalize of generated text.
        let s = gen_b64(&mut rng);
        println!("dec {} {}", hs(&s), res_bytes(decode_base64url(&s)));
        println!("norm {} {}", hs(&s), res_str_msg(normalize_subscription_key(&s)));

        // VAPID key from random bytes, sometimes padded.
        let klen = if rng.below(3) == 0 { 65 } else { rng.below(71) };
        let mut kb: Vec<u8> = Vec::new();
        for _ in 0..klen {
            kb.push(rng.below(256) as u8);
        }
        if klen > 0 {
            if rng.below(2) == 0 {
                kb[0] = 4;
            }
        }
        let mut key = encode_base64url(&kb);
        if rng.below(4) == 0 {
            let pad = (4 - key.len() % 4) % 4;
            for _ in 0..pad {
                key.push('=');
            }
        }
        println!("vapid {key} {}", res_vapid(decode_vapid_public_key(&key)));

        // Endpoint validation.
        let ep = gen_endpoint(&mut rng);
        println!("ep {} {}", hs(&ep), res_str_err(validate_endpoint(&ep)));

        // JSON serialization with escapes.
        let e1 = gen_json_str(&mut rng);
        let p1 = gen_json_str(&mut rng);
        let a1 = gen_json_str(&mut rng);
        let sub = PushSubscription { endpoint: e1, p256dh: p1, auth: a1 };
        println!("json {}", hs(&sub.to_json()));

        // JS error formatting and classification.
        let ni = rng.below(NAMES.len());
        let mi = rng.below(MESSAGES.len());
        let name = NAMES[ni];
        let message = MESSAGES[mi];
        println!("fmt {}", hs(&format_js_error(name, message)));
        println!("cls {}", hs(&classify_js_subscribe_error(name, message).to_string()));

        // Key match against an existing applicationServerKey.
        let mut req = [0u8; 65];
        for x in req.iter_mut() {
            *x = rng.below(256) as u8;
        }
        let kind = rng.below(4);
        let existing: Option<Vec<u8>> = match kind {
            0 => None,
            1 => Some(req.to_vec()),
            2 => {
                let l = 64 + rng.below(3);
                let mut v: Vec<u8> = Vec::new();
                for _ in 0..l {
                    v.push(rng.below(256) as u8);
                }
                Some(v)
            }
            _ => {
                let mut v = req.to_vec();
                v[64] ^= 1;
                Some(v)
            }
        };
        println!("keys {}", b(keys_match(existing.as_deref(), &req)));

        // Subscription build from endpoint, JSON keys and raw key bytes.
        let ep_opt = if rng.below(8) == 0 { None } else { Some(gen_endpoint(&mut rng)) };
        let pj = gen_opt_b64(&mut rng);
        let aj = gen_opt_b64(&mut rng);
        let pb = gen_opt_bytes(&mut rng);
        let ab = gen_opt_bytes(&mut rng);
        match build_subscription(
            ep_opt.as_deref(),
            pj.as_deref(),
            aj.as_deref(),
            pb.as_deref(),
            ab.as_deref(),
        ) {
            Ok(s) => println!("build Ok {} {} {}", hs(&s.endpoint), hs(&s.p256dh), hs(&s.auth)),
            Err(e) => println!("build Err {e}"),
        }
    }
}
