// Golden driver for cldr/lang_subtags.mojo and codegen/sha256.mojo. Prints the same lines as driver.mojo.
// Run: cargo run --quiet > rust.txt; pixi run mojo run ... driver.mojo > mojo.txt; diff rust.txt mojo.txt
// The upstream files are included by path (read only); their items are pub(super)/pub(crate), visible here.
#![allow(dead_code)]

#[path = "../../../../../../upstream/src/crates/rune-i18n/src/cldr/lang_subtags.rs"]
mod lang_subtags;

#[path = "../../../../../../upstream/src/crates/rune-i18n/src/codegen/sha256.rs"]
mod sha256;

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{:02x}", b)).collect()
}

fn join<T: std::fmt::Display>(vals: impl Iterator<Item = T>) -> String {
    vals.map(|v| v.to_string()).collect::<Vec<_>>().join(" ")
}

fn main() {
    println!("L_COUNT {}", lang_subtags::L_COUNT);
    println!("L_DATA_LEN {}", lang_subtags::L_DATA.len());
    println!("L_DATA {}", hex(lang_subtags::L_DATA));
    println!("L_PAIR_SCRIPT {}", join(lang_subtags::L_PAIR_SCRIPT.iter()));
    println!("L_PAIR_REGION {}", join(lang_subtags::L_PAIR_REGION.iter()));

    let lens = [0usize, 1, 3, 55, 56, 63, 64, 65, 119, 120, 127, 128, 129, 1000, 4096];
    for &n in &lens {
        let data: Vec<u8> = (0..n).map(|i| ((i * 7 + n) & 255) as u8).collect();
        println!("sha256 len={} {}", n, hex(&sha256::sha256(&data)));
        println!("sha256_16 len={} {}", n, sha256::sha256_16(&data));
    }
}
