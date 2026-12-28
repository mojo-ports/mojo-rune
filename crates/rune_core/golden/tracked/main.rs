// Golden reference: prints Tracked behaviour (ids, versions, scopes, tokens, pause) for the Mojo
// port to match. run.sh builds it from symlinks to upstream tracked.rs and tracked/slab.rs, with
// deps_stub.rs standing in for tracked/deps.rs (port part 57.21).
#![allow(dead_code, unused)]
mod sync {
    pub fn lock_unpoisoned<T>(m: &std::sync::Mutex<T>) -> std::sync::MutexGuard<'_, T> {
        m.lock().unwrap_or_else(|e| e.into_inner())
    }
}
mod tls {
    pub use std::thread_local;
}
mod sort {
    pub fn small_sort_unstable_by<T, F: Fn(&T, &T) -> bool>(v: &mut Vec<T>, lt: F) {
        v.sort_unstable_by(|a, b| {
            if lt(a, b) { std::cmp::Ordering::Less } else if lt(b, a) { std::cmp::Ordering::Greater } else { std::cmp::Ordering::Equal }
        });
    }
}
mod tracked;

use tracked::{begin, end_generational, is_recording, pause, resume, shrink_tracked_slab, Tracked, TrackedToken};

fn fmt_pairs(pairs: &[(u64, u64)]) -> String {
    let parts: Vec<String> = pairs.iter().map(|(k, v)| format!("{k}:{v}")).collect();
    format!("[{}]", parts.join(","))
}

fn rnd(seed: &mut u64, m: u64) -> u64 {
    *seed = (*seed * 1103515245 + 12345) % 2147483648;
    (*seed >> 16) % m
}

fn main() {
    let mut seed: u64 = 1;
    let mut slots: Vec<Option<Tracked<u32>>> = (0..8).map(|_| None).collect();
    let mut tokens: Vec<Option<TrackedToken>> = vec![None; 8];
    for step in 0..2000u32 {
        let op = rnd(&mut seed, 9);
        let i = rnd(&mut seed, 8) as usize;
        let v = rnd(&mut seed, 100) as u32;
        let j = rnd(&mut seed, 8) as usize;
        match op {
            0 => {
                slots[i] = Some(Tracked::new(v));
                let t = slots[i].as_ref().unwrap();
                println!("{step} new {i} id={} ver={}", Tracked::id(t), Tracked::version(t));
            }
            1 => match slots[i].as_mut() {
                Some(t) => {
                    let c = Tracked::set(t, v);
                    println!("{step} set {i} {c} ver={}", Tracked::version(t));
                }
                None => println!("{step} none set {i}"),
            },
            2 => {
                begin();
                let mut x = String::from("-");
                if let Some(t) = slots[i].as_ref() {
                    x = format!("{}", **t);
                }
                if let Some(u) = slots[j].as_ref() {
                    x.push_str(&format!(" {}", **u));
                }
                let pairs = end_generational();
                println!("{step} scope {i} {j} x={x} {}", fmt_pairs(&pairs));
            }
            3 => match slots[i].as_ref() {
                Some(t) => {
                    Tracked::touch(t);
                    println!("{step} touch {i} ver={}", Tracked::version(t));
                }
                None => println!("{step} none touch {i}"),
            },
            4 => match slots[i].as_mut() {
                Some(t) => {
                    **t = v;
                    println!("{step} write {i} ver={}", Tracked::version(t));
                }
                None => println!("{step} none write {i}"),
            },
            5 => match slots[i].take() {
                Some(t) => {
                    tokens[i] = Some(Tracked::token(&t));
                    drop(t);
                    println!("{step} drop {i}");
                }
                None => println!("{step} none drop {i}"),
            },
            6 => match tokens[i] {
                Some(tk) => {
                    begin();
                    tk.record();
                    let pairs = end_generational();
                    println!("{step} tok {i} id={} ver={} rec={}", tk.id(), tk.version(), fmt_pairs(&pairs));
                }
                None => println!("{step} none tok {i}"),
            },
            7 => {
                begin();
                let r = pause();
                let inside = is_recording();
                if let Some(t) = slots[i].as_ref() {
                    let _quiet: u32 = *Tracked::untracked(t);
                }
                resume(r);
                if let Some(u) = slots[j].as_ref() {
                    let _seen: u32 = **u;
                }
                let pairs = end_generational();
                println!("{step} pause {i} {j} inside={inside} {}", fmt_pairs(&pairs));
            }
            _ => {
                shrink_tracked_slab();
                println!("{step} shrink");
            }
        }
    }
}
