// Golden driver for catalog/mod.mojo (tag parents, fallback chains, RTL fallback), packed_keys.mojo and
// codegen/mod.mojo. Prints the same lines as ../driver.mojo. The upstream files are symlinked into src/
// (read only); `format.rs` is a stub. Run: cargo run --quiet | grep -v '^cargo:rerun' > ../rust.txt (codegen prints cargo directives).
#![allow(dead_code)]

mod catalog;
mod codegen;
mod decimal;
mod format;
mod icu;
mod packed_keys;

use decimal::Decimal;
pub use format::PluralCategory;

use std::fs;
use std::path::Path;

fn esc(s: &str) -> String {
    s.chars().map(|c| if c.is_ascii() && !c.is_control() { c.to_string() } else { format!("\\u{{{:x}}}", c as u32) }).collect()
}

fn hex(b: &[u8]) -> String { b.iter().map(|x| format!("{x:02x}")).collect() }

fn dump(out: &Path) {
    let mut names: Vec<String> = vec![];
    for e in fs::read_dir(out).unwrap() {
        let e = e.unwrap();
        if e.path().is_file() { names.push(e.file_name().into_string().unwrap()); }
    }
    names.sort();
    let mut blobs: Vec<String> = vec![];
    for e in fs::read_dir(out.join("i18n")).unwrap() {
        blobs.push(format!("i18n/{}", e.unwrap().file_name().into_string().unwrap()));
    }
    blobs.sort();
    names.extend(blobs);
    for n in names {
        let bytes = fs::read(out.join(&n)).unwrap();
        println!("== {n} ({} bytes)", bytes.len());
        if n.ends_with(".spans") {
            println!("{}", hex(&bytes));
        } else if n.ends_with(".txt") {
            println!("{}", esc(&String::from_utf8(bytes).unwrap()));
        } else {
            println!("{}", String::from_utf8(bytes).unwrap());
        }
    }
}

fn run(name: &str, fixture: &str, options: codegen::Options) {
    let root = std::env::temp_dir().join(format!("rune-i18n-golden-{}-{}", name, std::process::id()));
    fs::remove_dir_all(&root).ok();
    fs::create_dir_all(&root).unwrap();
    let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../fixtures").join(fixture).join("src");
    println!("##### {name}");
    match codegen::generate_with(&dir, &root, options) {
        Ok(()) => dump(&root),
        Err(e) => {
            let msg = e.to_string().replace(&dir.display().to_string(), "<fx>");
            if msg.contains("No such file") { println!("error (io): {}", msg.split(": No such file").next().unwrap()); }
            else { println!("error: {msg}"); }
        }
    }
    fs::remove_dir_all(&root).ok();
}

fn main() {
    // Tag parents and fallback chains.
    for tag in ["en", "EN-us", " zh_Hant_HK ", "de-x-private", "a-b-c-d", "x", "", "en--US", "-", "zh-Hant-u-ca", "sr-Latn-RS-x-a"] {
        println!("normalize {} -> {}", esc(tag), esc(&catalog::normalize_tag(tag)));
    }
    let tags = ["en", "de", "de-AT", "zh-Hant-HK", "zh-Hant", "zh", "ar_EG", "ar", "AR-eg", "", "pt-BR-x-q-z", "fr"];
    let parents = catalog::fallback_parents(tags.iter().copied());
    println!("parents {parents:?}");
    for loc in [0usize, 1, 2, 3, 6, 11, 12, 99] {
        let chain: Vec<usize> = catalog::FallbackChain::new(&parents, loc).collect();
        println!("chain {loc} {chain:?}");
    }
    let empty: Vec<Option<usize>> = catalog::fallback_parents(std::iter::empty::<&str>()).to_vec();
    println!("empty parents {empty:?} chain {:?}", catalog::FallbackChain::new(&empty, 0).collect::<Vec<_>>());

    // packed_keys encode bytes for a few key sets.
    let sets: Vec<Vec<String>> = vec![
        vec![],
        vec!["a".into()],
        (0..40).map(|i| format!("section.group.key_{i:04}")).collect(),
        { let mut v: Vec<String> = ["", "a", "ab", "abc", "caf\u{e8}", "caf\u{e9}", "\u{1f600}", &format!("{}.alpha", "p".repeat(300)), &format!("{}.beta", "p".repeat(300))].iter().map(|s| s.to_string()).collect(); v.sort(); v },
    ];
    for (i, keys) in sets.iter().enumerate() {
        let refs: Vec<&str> = keys.iter().map(String::as_str).collect();
        let (cp, data) = packed_keys::encode(&refs).unwrap();
        println!("encode {i} cp={cp:?} data={}", hex(&data));
    }

    // resolve_rtl_fallback cases.
    {
        use std::collections::HashMap;
        let plurals = ["files"];
        let msgs: Vec<HashMap<String, String>> = vec![
            [("files.one", "en one"), ("files.other", "en other"), ("greet", "Hello")].iter().map(|(a, b)| (a.to_string(), b.to_string())).collect(),
            [("greet", "ar greet"), ("files.few", "ar few")].iter().map(|(a, b)| (a.to_string(), b.to_string())).collect(),
            HashMap::new(),
        ];
        let rtl = [false, true, true];
        for own_idx in [1usize, 2] {
            for key in ["greet", "files.one", "files.other", "files.few", "files.many", "zzz", "files.bogus"] {
                let own = |k: &str| msgs[own_idx].get(k).map(String::as_str);
                let anc: Vec<usize> = if own_idx == 2 { vec![1, 0] } else { vec![0] };
                let r = catalog::resolve_rtl_fallback(key, &plurals, &own, anc.iter().copied(), |a| rtl[a], |a, k| msgs[a].get(k).map(String::as_str));
                println!("rtl own={own_idx} {key} -> {r:?}");
            }
        }
    }

    run("basic", "basic", codegen::Options::new().with_later(false));
    run("later", "basic", codegen::Options::new().with_later(true));
    run("icu_pseudo", "basic", codegen::Options::new().with_later(false).with_icu(true).with_pseudo(codegen::Pseudo::new().always()));
    run("bad_icu", "bad_icu", codegen::Options::new().with_later(false).with_icu(true));
    run("bad_icu_off", "bad_icu", codegen::Options::new().with_later(true));
    run("empty", "empty", codegen::Options::new());
    run("bad_locale", "bad_locale", codegen::Options::new());
    run("not_object", "not_object", codegen::Options::new());
    run("only_source", "only_source", codegen::Options::new().with_later(true));
    run("only_source_embedded", "only_source", codegen::Options::new().with_later(false));
    run("pseudo_en_only", "only_source", codegen::Options::new().with_later(false).with_pseudo(codegen::Pseudo::new().with_ar_xb(false).always()));
    run("missing_dir", "nonexistent", codegen::Options::new());
}
