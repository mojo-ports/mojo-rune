//! Reference driver: opens each `.lottie` archive in `archives/` with upstream rune-vector's
//! `DotLottieArchive` and prints a stable text dump to stdout.
//!
//! Usage: lottie-zip-driver [ARCHIVE_DIR]
//! Default ARCHIVE_DIR is ../archives relative to this crate.
//! Byte payloads are summarized as length and a modular checksum (h = (h*31 + b) mod 1e9+7).

use std::fs;
use std::path::PathBuf;

use rune_vector::DotLottieArchive;

fn checksum(bytes: &[u8]) -> u64 {
    let mut h: u64 = 0;
    for &b in bytes {
        h = (h * 31 + b as u64) % 1_000_000_007;
    }
    h
}

fn main() {
    let dir = match std::env::args().nth(1) {
        Some(d) => PathBuf::from(d),
        None => PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../archives"),
    };
    let mut names: Vec<String> = fs::read_dir(&dir)
        .unwrap_or_else(|e| panic!("cannot read archive directory: {e}"))
        .map(|entry| entry.expect("directory entry").file_name().to_string_lossy().into_owned())
        .filter(|name| name.ends_with(".lottie"))
        .collect();
    names.sort();

    for name in &names {
        let bytes = fs::read(dir.join(name)).expect("read archive");
        println!("file {name}");
        let archive = match DotLottieArchive::open(&bytes) {
            Err(_) => {
                println!("open ERR");
                continue;
            }
            Ok(a) => a,
        };
        println!("open ok");
        let ids = archive.animation_ids();
        println!("ids {}", ids.join(","));
        match archive.default_animation_id() {
            Some(id) => println!("default {id}"),
            None => println!("default -"),
        }
        println!("entries {}", archive.entry_names().len());
        for entry in archive.entry_names() {
            println!("entry {entry}");
        }
        for id in &ids {
            match archive.animation_json(id) {
                Ok(json) => println!("anim {id} len {} hash {}", json.len(), checksum(json)),
                Err(_) => println!("anim {id} ERR"),
            }
        }
        for path in archive.image_paths() {
            match archive.image_bytes(path) {
                Ok(Some(data)) => println!("image {path} len {} hash {}", data.len(), checksum(&data)),
                Ok(None) => println!("image {path} none"),
                Err(_) => println!("image {path} ERR"),
            }
        }
    }
    println!("total files={}", names.len());
}
